#!/bin/sh
# Production from Docker (PostgreSQL) into the Mac app (docs/development/OPERATIONS.md, "From Docker to the Mac app"):
#   ./scripts/docker-to-mac.sh [backup-file]     (default: the newest backups/encrypted/production-*.dump.enc)
#   ./scripts/docker-to-mac.sh --set-aside       rename the Mac app's earlier production data, so it can take the new
# The first only prepares. The backup is restored into a throwaway PostgreSQL (never the live database) and converted with
# every value compared and every bank token opened; the result is a backup the Mac app's Move in takes, encrypted with
# the same backup.key, in backups/for-mac/. If the Mac app already has production data, that is compared with it, on a
# copy. Prints counts and names, never amounts. Docker and the Mac app's data are not changed.
# MONEYRILL_HOME: the checkout that holds backups/ and secrets/ (default: this one). SUPPORT_DIR: another data folder of
# the Mac app (to try it).
set -eu
cd "$(dirname "$0")/.."
home="${MONEYRILL_HOME:-$PWD}"
mac="${SUPPORT_DIR:-$HOME/Library/Application Support/Moneyrill}/production"
PATH="$HOME/.orbstack/bin:/opt/homebrew/bin:/usr/local/bin:/usr/local/go/bin:/usr/bin:/bin:$PATH"
umask 077
stamp="$(date +%Y%m%d-%H%M%S)"

if [ "${1:-}" = --set-aside ]; then
  if [ -e "$mac/pg/postmaster.pid" ] || { [ -e "$mac/db/moneyrill.db" ] && lsof "$mac/db/moneyrill.db" >/dev/null 2>&1; }; then
    echo 'The data is in use: quit Moneyrill first (menu bar, Quit Moneyrill).' >&2; exit 1
  fi
  moved=''
  for part in pg db; do
    [ -e "$mac/$part" ] || continue
    mv "$mac/$part" "$mac/$part-before-$stamp"
    echo "Kept as $mac/$part-before-$stamp"; moved=yes
  done
  [ -n "$moved" ] || echo "There is no earlier production data in $mac."
  exit 0
fi

file="${1:-$(ls -1t "$home"/backups/encrypted/production-*.dump.enc | head -1)}"
db=moneyrill-to-mac-db
work="$(mktemp -d)"
cleanup() { docker rm -f -v "$db" >/dev/null 2>&1 || true; rm -rf "$work"; }
trap cleanup EXIT
trap 'exit 1' INT TERM
docker rm -f -v "$db" >/dev/null 2>&1 || true

echo "Restoring $(basename "$file") into a throwaway database..."
docker run -d --name "$db" -e POSTGRES_USER=copy -e POSTGRES_PASSWORD=ci-only -e POSTGRES_DB=copy \
  -p 127.0.0.1:55498:5432 postgres:17-alpine >/dev/null
# Over TCP: while the image sets itself up, it answers on its socket only.
for _ in $(seq 1 30); do docker exec "$db" pg_isready -q -h 127.0.0.1 -U copy && break; sleep 1; done
openssl enc -d -aes-256-cbc -pbkdf2 -iter 600000 -pass "file:$home/secrets/backup.key" -in "$file" |
  docker exec -i "$db" pg_restore -U copy -d copy --no-owner --no-acl --exit-on-error

go build -o "$work/server" ./server-go/cmd/moneyrill-server
echo 'Converting and comparing every value (row counts below)...'
DATABASE_URL='postgres://copy:ci-only@127.0.0.1:55498/copy?sslmode=disable' PLAID_ENV=production \
  KEY_FILE="$home/secrets/production.key" "$work/server" export-sqlite "$work/docker.db"

mkdir -p "$home/backups/for-mac"
name="$(basename "$file" .dump.enc)"
out="$home/backups/for-mac/$name.db.enc"
DATABASE_URL="sqlite:$work/docker.db" "$work/server" make-backup < "$home/secrets/backup.key" > "$work/out.db.enc"
# As the Mac app will take it: into an empty installation, with both keys.
BACKUP_KEY="$(cat "$home/secrets/backup.key")" KEY_FILE="$home/secrets/production.key" PLAID_ENV=production \
  DATABASE_URL="sqlite:$work/trial.db" "$work/server" import-backup "$work/out.db.enc" >/dev/null
mv "$work/out.db.enc" "$out"

in_use() {
  echo "Ready for Settings, Move in: $out"
  echo "The Mac app's production data is in use, so it was not compared: quit Moneyrill and run this again." >&2
  exit 1
}
earlier=''
if [ -e "$mac/db/moneyrill.db" ]; then
  if lsof "$mac/db/moneyrill.db" >/dev/null 2>&1; then in_use; fi
  mkdir -p "$work/mac"
  cp "$mac"/db/moneyrill.db* "$work/mac/"
  earlier="$work/mac/moneyrill.db"
elif [ -e "$mac/pg/PG_VERSION" ]; then
  [ ! -e "$mac/pg/postmaster.pid" ] || in_use
  mkdir -p "$work/mac/production"
  cp -Rc "$mac/pg" "$work/mac/production/pg" 2>/dev/null || cp -R "$mac/pg" "$work/mac/production/pg"
  SUPPORT_DIR="$work/mac" macos/scripts/convert-data.sh production >/dev/null
  earlier="$work/mac/production/db/moneyrill.db"
fi
echo
echo "Ready for Settings, Move in: $out"
if [ -n "$earlier" ]; then
  echo "The Mac app already has production data. That data (first copy) next to this backup (second copy):"
  python3 scripts/compare-copies.py "$earlier" "$work/docker.db" || [ $? = 3 ]
  echo 'Move in needs an empty Moneyrill: ./scripts/docker-to-mac.sh --set-aside renames the earlier data and deletes nothing.'
fi
