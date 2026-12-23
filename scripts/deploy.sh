#!/bin/sh
set -eu
cd "$(dirname "$0")/.."
environment="${1:-staging}"
# Never publish the app beyond this computer or the private Wi-Fi/LAN.
check_bind() {
  bind="$(grep -E '^BIND_ADDRESS=' "$1" 2>/dev/null | tail -1 | cut -d= -f2 | tr -d ' "')"
  case "${bind:-127.0.0.1}" in
    127.0.0.1|10.*|192.168.*|172.1[6-9].*|172.2[0-9].*|172.3[01].*) ;;
    *) printf 'Refusing to deploy: BIND_ADDRESS=%s is not loopback or a private LAN address (never use 0.0.0.0).\n' "$bind" >&2; exit 1;;
  esac
}
case "$environment" in staging) check_bind .env;; production) check_bind .env.production;; esac
# Never start a second, empty installation beside an existing one: a changed or missing INSTANCE_NAME would otherwise
# give production a new, empty database (the old one stays in its volume). See scripts/instance.sh.
. ./scripts/instance.sh
. ./scripts/postgres.sh
check_instance() {
  expected="$(instance_name "$1")-$1_data"
  if has_volume "$expected" || has_volume "$(pg_volume "$1")"; then return 0; fi
  others="$(docker volume ls -q 2>/dev/null | grep -E -- "-$1_(data|database)\$" || true)"
  [ -z "$others" ] && return 0
  printf 'Refusing to deploy %s: it would use the new volume %s, but this computer already has %s.\nSet INSTANCE_NAME in %s to the name before "-%s_data", then deploy again.\n' \
    "$1" "$expected" "$(echo $others)" "$(env_file "$1")" "$1" >&2
  exit 1
}
case "$environment" in staging | production) check_instance "$environment";; esac
# Each environment publishes its own port (STAGING_PORT, PRODUCTION_PORT); they must differ to run side by side.
staging_port="$(env_port staging)"; production_port="$(env_port production)"
if [ "$staging_port" = "$production_port" ]; then
  printf 'Refusing to deploy: STAGING_PORT and PRODUCTION_PORT are both %s; give each environment its own port.\n' "$staging_port" >&2; exit 1
fi
export STAGING_PORT="$staging_port" PRODUCTION_PORT="$production_port" # win over the env files compose reads
# An installation from before SQLite has its data on the PostgreSQL volume: this version would start empty beside it.
# True when that volume is there and no database was moved from it, or the app last ran on PostgreSQL: then a SQLite file
# is one that a move left when it was cut off, and is out of date.
needs_move() { # environment, image
  has_volume "$(pg_volume "$1")" || return 1
  ! on_postgres "$1" || return 0
  data="$(instance_name "$1")-$1_data"
  has_volume "$data" || return 0
  if found="$(docker run --rm --network none -v "$data:/data" -e DATABASE_URL=sqlite:/data/moneyrill.db "$2" check-database 2>&1)"; then
    # One without accounts was made by starting this version by hand, unless the move brought it.
    case "$found" in *'"accounts":0,'*) [ ! -f ".releases/$1-postgres-image" ] ;; *) return 1 ;; esac
  else
    case "$found" in *'there is no database'*) return 0 ;; esac
    printf 'Refusing to deploy %s: its database (volume %s) cannot be used: %s\n' "$1" "$data" "$found" >&2; exit 1
  fi
}
# Moves it when that was asked for. Sets moved=1, or 0 when there is nothing to move.
moved=0
move_if_needed() { # environment, image
  needs_move "$1" "$2" || return 0
  if [ "${MOVE_TO_SQLITE:-}" != 1 ]; then
    printf 'Refusing to deploy %s: its data is still in PostgreSQL (volume %s) and this version keeps it in a SQLite file.\nTo move it (the old volume is kept, and it goes back by itself if anything fails), run the same command with MOVE_TO_SQLITE=1 in front.\nRead "From PostgreSQL to SQLite" in docs/development/OPERATIONS.md first.\n' "$1" "$(pg_volume "$1")" >&2
    exit 1
  fi
  ./scripts/move-to-sqlite.sh "$1" "$2"
  moved=1
}
start() { # environment, image
  APP_IMAGE="$2" app_compose "$1" up -d --wait && return 0
  if [ "$moved" = 1 ]; then
    echo "The new version did not start on the moved data; going back to PostgreSQL." >&2
    printf '%s\n' "$2" > ".releases/$1-image"
    ./scripts/move-to-sqlite.sh "$1" --back >&2
  fi
  exit 1
}
mkdir -p .releases
case "$environment" in
 staging)
  ./scripts/setup.sh staging
  revision="$(git rev-parse --short HEAD 2>/dev/null || printf development)"
  image="moneyrill-release:$revision-$(date +%Y%m%d%H%M%S)"
  commit="$revision$(git diff --quiet HEAD -- 2>/dev/null || printf -- -dirty)"
  # The Dockerfile runs the Go tests in its build stage: the build fails if they do.
  docker build --build-arg COMMIT_SHA="$commit" --build-arg BUILT_AT="$(date -u +%Y-%m-%dT%H:%M:%SZ)" -t "$image" .
  move_if_needed staging "$image"
  start staging "$image"
  printf '%s\n' "$image" > .releases/staging-image
  docker image inspect --format '{{.Id}}' "$image" > .releases/staging-image-id
  printf 'Staging ready at http://localhost:%s\nAfter validation, promote this exact image:\n./scripts/deploy.sh production %s\n' "$staging_port" "$image"
  ;;
 production)
  image="${2:-}"
  if [ -z "$image" ] || [ ! -f .releases/staging-image ] || [ "$image" != "$(cat .releases/staging-image)" ]; then
   printf '%s\n' 'Specify the image deployed to staging first; production never rebuilds source.' >&2; exit 1
  fi
  if [ "$(docker image inspect --format '{{.Id}}' "$image")" != "$(cat .releases/staging-image-id)" ]; then
   printf '%s\n' 'Staging image changed since validation; deploy to staging again.' >&2; exit 1
  fi
  if [ "$(image_label "$image" org.moneyrill.storage)" != sqlite ]; then
   printf '%s\n' 'This image is from before SQLite; deploy to staging again.' >&2; exit 1
  fi
  if [ ! -f .env.production ] || [ ! -s secrets/production.key ]; then
   printf '%s\n' 'Run ./scripts/setup.sh production and configure production credentials first.' >&2; exit 1
  fi
  # The move takes its own backup and rehearses on it.
  move_if_needed production "$image"
  if [ -f .releases/production-image ]; then
   if [ "$moved" = 1 ]; then :
   elif [ "${SKIP_REHEARSAL:-}" = 1 ]; then
    ./scripts/backup.sh production
   else
    # Backs up production, then proves this image's migrations are safe on a copy of the real data.
    ./scripts/rehearse-migrations.sh "$image"
   fi
   cp .releases/production-image .releases/previous-production-image
  fi
  start production "$image"
  printf '%s\n' "$image" > .releases/production-image
  printf 'Production ready at http://localhost:%s. Staging data was not copied.\n' "$production_port"
  ;;
 *) printf '%s\n' 'Usage: deploy.sh staging | deploy.sh production IMAGE' >&2; exit 1;;
esac
