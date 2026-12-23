#!/bin/sh
# Go back to the production image before the current one. The database stays as it is.
set -eu
cd "$(dirname "$0")/.."
. ./scripts/instance.sh
if [ ! -s .releases/previous-production-image ]; then
 printf '%s\n' 'No previous production release recorded.' >&2; exit 1
fi
previous="$(cat .releases/previous-production-image)"
current="$(cat .releases/production-image)"
if [ "$(image_label "$previous" org.moneyrill.storage)" != sqlite ]; then
  printf '%s\n' "The previous image ($previous) is missing, or keeps its data in PostgreSQL. Going back to PostgreSQL also goes back to the data of that day:" \
    './scripts/move-to-sqlite.sh production --back    (see "From PostgreSQL to SQLite" in docs/development/OPERATIONS.md)' >&2
  exit 1
fi
./scripts/backup.sh production
APP_IMAGE="$previous" app_compose production up -d --wait
printf '%s\n' "$previous" > .releases/production-image
printf '%s\n' "$current" > .releases/previous-production-image
printf '%s\n' 'Previous application image restored. Database retained; this requires backward-compatible migrations.'
