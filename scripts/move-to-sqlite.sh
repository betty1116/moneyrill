#!/bin/sh
# Moves an installation from PostgreSQL to SQLite, once. deploy.sh runs it when you say so:
#   MOVE_TO_SQLITE=1 ./scripts/deploy.sh staging                 (or MOVE_TO_SQLITE=1 ./scripts/ship.sh --stage-only)
#   MOVE_TO_SQLITE=1 ./scripts/deploy.sh production IMAGE        (or MOVE_TO_SQLITE=1 ./scripts/ship.sh --promote-only)
# and by hand it goes back to PostgreSQL, to the data as it was at the move:
#   ./scripts/move-to-sqlite.sh staging|production --back
#
# The app stops first, so nothing changes any more. A last backup is taken, restored into a throwaway PostgreSQL and
# compared with the live database; that copy is converted into a file on a new volume, and every value is compared. Then a
# first SQLite backup is taken and rehearsed. If any step fails, the old version starts again. Nothing is ever deleted: not
# the PostgreSQL volume (its container stays too, stopped), not the last backup (backups/before-sqlite, never rotated),
# and going back renames the SQLite file. Prints counts and names, never amounts.
set -eu
cd "$(dirname "$0")/.."
PATH="$HOME/.orbstack/bin:/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin:$PATH"
umask 077
. ./scripts/instance.sh
. ./scripts/postgres.sh
environment="${1:-}"; image="${2:-}"
case "$environment" in staging | production) ;; *) image= ;; esac
[ -n "$image" ] || { sed -n '2,6p' "$0" | sed 's/^# \{0,1\}//' >&2; exit 1; }
project="$(instance_name "$environment")-$environment"
pg_image_file=".releases/$environment-postgres-image"

start_postgres() {
  old="$(cat "$pg_image_file" 2>/dev/null || true)"
  [ -n "$old" ] && docker image inspect "$old" >/dev/null 2>&1 || { echo "The PostgreSQL version's image (${old:-not recorded}) is not on this computer." >&2; return 1; }
  PG_IMAGE="$old"
  app_compose "$environment" stop app || return 1
  # Its name must be free for the next move, and deploy.sh must not start on it.
  if aside="$(app_compose "$environment" run --rm -T --no-deps app set-aside-database 2>&1)"; then
    echo "The SQLite file is kept on the volume ${project}_data as $(printf '%s\n' "$aside" | grep '^/data/')."
  elif ! printf '%s' "$aside" | grep -q 'no such file'; then
    printf '%s\n' "$aside" | tail -3 >&2; echo "The SQLite file could not be set aside: do that before the next deploy." >&2
  fi
  pg_compose "$environment" up -d --wait || return 1
  printf '%s\n' "$old" > ".releases/$environment-image"
  [ "$environment" = production ] || docker image inspect --format '{{.Id}}' "$old" > .releases/staging-image-id
  rm -f "$pg_image_file" # so that deploy.sh does not take an empty database for a moved one
}

if [ "$image" = --back ]; then
  has_volume "$(pg_volume "$environment")" || { echo "$environment has no PostgreSQL volume to go back to." >&2; exit 1; }
  ! on_postgres "$environment" || { echo "$environment already runs on PostgreSQL." >&2; exit 1; }
  # set-aside-database is a command of the SQLite version.
  [ "$(image_label "$(cat ".releases/$environment-image")" org.moneyrill.storage)" = sqlite ] || { echo "The image in .releases/$environment-image is not the SQLite version." >&2; exit 1; }
  start_postgres
  echo "$environment runs on PostgreSQL again, with the data from before the move. What was synced or edited since is only in the SQLite file."
  exit 0
fi

[ "$(image_label "$image" org.moneyrill.storage)" = sqlite ] || { echo "$image does not keep its data in SQLite." >&2; exit 1; }
has_volume "$(pg_volume "$environment")" || { echo "$environment has no PostgreSQL volume: there is nothing to move." >&2; exit 1; }
key="secrets/$([ "$environment" = production ] && echo production.key || echo token.key)"
[ -s "$key" ] || { echo "$key is missing: the bank connections could not be checked." >&2; exit 1; }
mkdir -p backups/encrypted backups/before-sqlite .releases
[ -s secrets/backup.key ] || openssl rand -hex 32 > secrets/backup.key

# The version to go back to.
old=
for candidate in "$(docker container inspect --format '{{.Config.Image}}' "$project-app-1" 2>/dev/null || true)" \
  "$(cat "$pg_image_file" 2>/dev/null || true)" "$(cat ".releases/$environment-image" 2>/dev/null || true)"; do
  if [ -n "$candidate" ] && docker image inspect "$candidate" >/dev/null 2>&1 && [ "$(image_label "$candidate" org.moneyrill.storage)" != sqlite ]; then old="$candidate"; break; fi
done
[ -n "$old" ] || { echo "The image that runs $environment on PostgreSQL was not found, so there would be no way back. Nothing was changed." >&2; exit 1; }
printf '%s\n' "$old" > "$pg_image_file"

copy="$project-move-db"
export APP_IMAGE="$image"
PG_IMAGE="$old"
finish() {
  status=$?
  trap - EXIT INT TERM
  docker rm -f -v "$copy" >/dev/null 2>&1 || true
  if [ "$status" != 0 ]; then
    echo "The move did not succeed. Starting $environment on PostgreSQL again..." >&2
    if start_postgres; then echo "$environment runs as before; its data was not changed." >&2
    else echo "It did NOT start by itself. The data is safe on the volume $(pg_volume "$environment"). Try: ./scripts/move-to-sqlite.sh $environment --back" >&2; fi
  fi
  exit "$status"
}
trap finish EXIT
trap 'exit 130' INT TERM

echo "1/5 Stopping the $environment app and its sync; the PostgreSQL database stays on"
app_compose "$environment" stop app
pg_compose "$environment" stop app worker
pg_compose "$environment" up -d --wait --no-recreate db
if app_compose "$environment" run --rm -T --no-deps app check-database >/dev/null 2>&1; then
  echo "A SQLite database is there already (empty, or from a move that was cut off). It is renamed, not deleted:"
  app_compose "$environment" run --rm -T --no-deps app set-aside-database
fi

echo "2/5 The last PostgreSQL backup, restored into a throwaway database and compared with the live one"
stamp="$(date +%Y%m%d-%H%M%S)"
last="backups/before-sqlite/$environment-$stamp.dump.enc"
pg_backup "$environment" "$last" secrets/backup.key || { echo "The backup failed or did not verify." >&2; exit 1; }
docker rm -f -v "$copy" >/dev/null 2>&1 || true
docker run -d --name "$copy" --network "${project}_default" --tmpfs /var/lib/postgresql/data \
  -e POSTGRES_USER=move -e POSTGRES_PASSWORD=ci-only -e POSTGRES_DB=move postgres:17-alpine >/dev/null
for _ in $(seq 1 60); do docker exec "$copy" pg_isready -q -h 127.0.0.1 -U move && break; sleep 1; done # the server that initialises has no TCP
openssl enc -d -aes-256-cbc -pbkdf2 -iter 600000 -pass file:secrets/backup.key -in "$last" |
  docker exec -i "$copy" pg_restore -U move -d move --no-owner --no-acl --exit-on-error
# Every row with the name of its table, sorted (a restore may store rows in another order), as one checksum. pg_dump writes a random word in its \restrict lines, and warns about
# foreign keys that matter only when loading.
content='set -eo pipefail; pg_dump --data-only -U "$POSTGRES_USER" -d "$POSTGRES_DB" 2>/dev/null | grep -vE "^(--|.(un)?restrict )" | awk "/^COPY /{t=\$2} {print t, \$0}" | LC_ALL=C sort | sha256sum'
live_sum="$(pg_compose "$environment" exec -T db sh -c "$content")"
copy_sum="$(docker exec "$copy" sh -c "$content")"
[ -n "$live_sum" ] && [ "$live_sum" = "$copy_sum" ] || { echo "The restored backup differs from the live database." >&2; exit 1; }
echo "The backup holds exactly what the database holds: $last"

echo "3/5 Converting it into the new volume ${project}_data, and comparing every value (row counts below)"
app_compose "$environment" run --rm -T --no-deps -e DATABASE_URL="postgres://move:ci-only@$copy:5432/move?sslmode=disable" \
  app export-sqlite /data/moneyrill.db

echo "4/5 The first SQLite backup"
first="backups/encrypted/$environment-$stamp.db.enc"
app_compose "$environment" run --rm -T --no-deps app make-backup < secrets/backup.key > "$first.tmp" || { rm -f "$first.tmp"; exit 1; }
mv "$first.tmp" "$first"

echo "5/5 Rehearsing the new version on that backup"
result="$(on_backup "$image" secrets/backup.key "$environment" rehearsal-check < "$first" | grep '"result"' | tail -1)" || true
echo "$result"
case "$result" in *'"result":"PASS"'*) ;; *) echo "The rehearsal failed." >&2; exit 1 ;; esac

pg_compose "$environment" stop db
echo "Moved. The PostgreSQL volume $(pg_volume "$environment") and its stopped container are kept; delete them only by hand, much later."
