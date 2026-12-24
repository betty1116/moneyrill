#!/bin/sh
# Rehearse the move of production from PostgreSQL to SQLite on a copy, before it is done for real:
#   ./scripts/rehearse-sqlite.sh [backup-file]        (default: the newest backups/encrypted/production-*.dump.enc)
# The backup is restored into a throwaway PostgreSQL (never the live database) and converted with `export-sqlite`, which
# compares every value and opens every bank token with production.key. Then today's production image runs on the
# PostgreSQL copy and this version's server on the SQLite file, and scripts/api-snapshot.py compares their answers. It
# prints row counts, hashes and names, never amounts. The saved passphrase is replaced by a throwaway one on both, and no
# Plaid keys are given, so neither server can reach a bank. Everything is removed. Fails unless there are 0 differences.
# MONEYRILL_HOME: the checkout that holds backups/ and secrets/ (default: this one). OLD_IMAGE: the image to compare with
# (default: the one in production).
set -eu
cd "$(dirname "$0")/.."
code="$PWD"
home="${MONEYRILL_HOME:-$PWD}"
PATH="$HOME/.orbstack/bin:/opt/homebrew/bin:/usr/local/bin:/usr/local/go/bin:/usr/bin:/bin:$PATH"
file="${1:-$(ls -1t "$home"/backups/encrypted/production-*.dump.enc | head -1)}"
old_image="${OLD_IMAGE:-$(cat "$home/.releases/production-image")}"
db=moneyrill-rehearsal-db; net=moneyrill-rehearsal-net; old=moneyrill-rehearsal-old
work="$(mktemp -d)"
cleanup() {
  if [ -f "$work/new.pid" ]; then
    pid="$(cat "$work/new.pid")"
    kill "$pid" >/dev/null 2>&1 || true
    sleep 2
    kill -9 "$pid" >/dev/null 2>&1 || true
  fi
  docker rm -f "$old" "$db" >/dev/null 2>&1 || true
  docker network rm "$net" >/dev/null 2>&1 || true
  rm -rf "$work"
}
trap cleanup EXIT INT TERM
cleanup; work="$(mktemp -d)"

umask 077
echo "Restoring $(basename "$file") into a throwaway database..."
docker network create "$net" >/dev/null
docker run -d --name "$db" --network "$net" -e POSTGRES_USER=rehearsal -e POSTGRES_PASSWORD=ci-only \
  -e POSTGRES_DB=postgres -p 127.0.0.1:55497:5432 postgres:17-alpine >/dev/null
for _ in $(seq 1 30); do docker exec "$db" psql -U rehearsal -d postgres -c 'SELECT 1' >/dev/null 2>&1 && break; sleep 1; done
docker exec "$db" createdb -U rehearsal copy
openssl enc -d -aes-256-cbc -pbkdf2 -iter 600000 -pass "file:$home/secrets/backup.key" -in "$file" |
  docker exec -i "$db" pg_restore -U rehearsal -d copy --no-owner --no-acl --exit-on-error

[ -f dist/index.html ] || npm run build >/dev/null # the server embeds the web UI
go build -tags embedui -o "$work/server" ./src/server/cmd/moneyrill-server
echo "Converting and comparing every value (row counts below)..."
DATABASE_URL="postgres://rehearsal:ci-only@127.0.0.1:55497/copy?sslmode=disable" PLAID_ENV=production \
  KEY_FILE="$home/secrets/production.key" "$work/server" export-sqlite "$work/copy.db"

# A throwaway passphrase for both copies, now that the real rows were compared.
forget="DELETE FROM settings WHERE key='auth_passphrase'; DELETE FROM sessions;"
docker exec "$db" psql -U rehearsal -d copy -qc "$forget"
python3 -c 'import sqlite3,sys; c=sqlite3.connect(sys.argv[1]); c.executescript(sys.argv[2]); c.close()' "$work/copy.db" "$forget"

echo "Starting $old_image on PostgreSQL and this version on SQLite..."
docker run -d --name "$old" --network "$net" -p 127.0.0.1:3081:3002 -e TZ=UTC \
  -e DATABASE_URL=postgres://rehearsal:ci-only@$db:5432/copy -e APP_ENV=production -e PLAID_ENV=production \
  -e PUBLIC_ORIGIN=http://localhost:3080 -e MARKET_DATA=false "$old_image" >/dev/null
(cd "$work" && exec env DATABASE_URL="sqlite:$work/copy.db" \
  APP_ENV=production PLAID_ENV=production HOST=127.0.0.1 PORT=3082 PUBLIC_ORIGIN=http://localhost:3080 MARKET_DATA=false \
  TOKEN_KEY=0000000000000000000000000000000000000000000000000000000000000000 ./server >server.log 2>&1) &
echo $! >"$work/new.pid" # the server itself (exec), so cleanup stops it
for port in 3081 3082; do
  for _ in $(seq 1 60); do curl -sf "http://127.0.0.1:$port/api/health" >/dev/null && break; sleep 1; done
  curl -sf "http://127.0.0.1:$port/api/health" >/dev/null || { echo "The server on $port did not start" >&2; docker logs --tail 20 "$old" >&2; tail -20 "$work/server.log" >&2; exit 1; }
done

# One throwaway passphrase for both copies (they must be signed in the same way).
pass="$(openssl rand -hex 16)"
for port in 3081 3082; do
  curl -sf -H 'Content-Type: application/json' -H "Origin: http://localhost:3080" --data "{\"passphrase\":\"$pass\"}" \
    "http://127.0.0.1:$port/api/auth/setup" >/dev/null || { echo "Could not set the throwaway passphrase on $port" >&2; exit 1; }
done

# api-snapshot keeps its baseline per port.
cd "$work"
printf '%s\n' "$pass" | python3 "$code/scripts/api-snapshot.py" 3081 baseline --passphrase-stdin --same-data
cp .api-snapshot-3081.json .api-snapshot-3082.json
printf '%s\n' "$pass" | python3 "$code/scripts/api-snapshot.py" 3082 compare --passphrase-stdin --same-data | tee result.json
echo "Where the exports differ (names only):"
printf '%s\n' "$pass" | python3 "$code/scripts/compare-export.py" 3081 3082
grep -q '"differences": 0' result.json || { echo "The two versions do not answer the same." >&2; exit 1; }
echo "Rehearsal passed: every value came across and both versions answer the same."
