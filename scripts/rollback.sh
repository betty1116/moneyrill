#!/bin/sh
set -eu
cd "$(dirname "$0")/.."
. ./scripts/instance.sh
PRODUCTION_PORT="$(env_port production)"; export PRODUCTION_PORT
if [ ! -s .releases/previous-production-image ]; then
 printf '%s\n' 'No previous production release recorded.' >&2; exit 1
fi
./scripts/backup.sh production
previous="$(cat .releases/previous-production-image)"
current="$(cat .releases/production-image)"
# A Go image (label org.moneyrill.server=go) runs with compose.production.go.yaml, a Node image without it.
go_file=""
[ "$(docker image inspect --format '{{index .Config.Labels "org.moneyrill.server"}}' "$previous" 2>/dev/null)" = go ] && go_file="-f compose.production.go.yaml"
APP_IMAGE="$previous" docker compose --env-file .env.production -f compose.production.yaml $go_file $(grep -qE "^BIND_ADDRESS=(10|192\.168|172\.(1[6-9]|2[0-9]|3[01]))\." .env.production && printf -- "-f compose.production.lan.yaml") up -d --wait
printf '%s\n' "$previous" > .releases/production-image
printf '%s\n' "$current" > .releases/previous-production-image
printf '%s\n' 'Previous application image restored. Database retained; this requires backward-compatible migrations.'
