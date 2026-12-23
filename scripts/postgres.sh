# Sourced by the scripts, after instance.sh: what is left of PostgreSQL, for an installation that has not moved to SQLite
# yet, or went back. Delete this file, compose.postgres*.yaml and move-to-sqlite.sh once none is left.
pg_volume() { printf '%s-%s_database' "$(instance_name "$1")" "$1"; } # $1 = staging | production
has_volume() { docker volume inspect "$1" >/dev/null 2>&1; }

# Is this environment (still, or again) running on PostgreSQL? The app's container knows; without one, the volumes do.
on_postgres() {
  _app="$(instance_name "$1")-$1-app-1"
  if docker container inspect "$_app" >/dev/null 2>&1; then
    [ "$(docker container inspect --format '{{index .Config.Labels "org.moneyrill.storage"}}' "$_app")" != sqlite ]
  else
    has_volume "$(pg_volume "$1")" && ! has_volume "$(instance_name "$1")-$1_data"
  fi
}

# docker compose for the PostgreSQL version of an environment. PG_IMAGE is the image to run (else the one deployed last).
pg_compose() {
  _env="$1"; shift
  _image="${PG_IMAGE:-$(cat ".releases/$_env-postgres-image" 2>/dev/null || cat ".releases/$_env-image" 2>/dev/null || echo none)}"
  [ -z "$(lan_address "$_env")" ] || case "$_env" in
    staging) set -- -f compose.lan.yaml "$@" ;;
    production) set -- -f compose.production.lan.yaml "$@" ;;
  esac
  [ "$(image_label "$_image" org.moneyrill.server)" = go ] || set -- -f compose.postgres.node.yaml "$@"
  set -- -f compose.postgres.yaml "$@"
  if [ "$_env" = production ]; then
    PG_PLAID_ENV=production PG_TOKEN_KEY_FILE=./secrets/production.key
    set -- --env-file .env.production "$@"
  else
    PG_PLAID_ENV=sandbox PG_TOKEN_KEY_FILE=./secrets/token.key
    set -- -p "$(instance_name staging)-staging" "$@"
    export POSTGRES_PASSWORD=local-staging-only
  fi
  APP_IMAGE="$_image" PG_ENVIRONMENT="$_env" PG_PLAID_ENV="$PG_PLAID_ENV" PG_TOKEN_KEY_FILE="$PG_TOKEN_KEY_FILE" \
    PG_ENV_FILE="$(env_file "$_env")" PG_PORT="$(env_port "$_env")" \
    STAGING_PORT="$(env_port staging)" PRODUCTION_PORT="$(env_port production)" COMPOSE_IGNORE_ORPHANS=1 docker compose "$@"
}

# An encrypted dump of the live database in the new file $2, which must decrypt and be a readable archive.
pg_backup() { # $1 = staging | production, $2 = file, $3 = key file
  pg_compose "$1" exec -T db sh -c 'pg_dump -U "$POSTGRES_USER" -d "$POSTGRES_DB" -Fc' > "$2.tmp" || { rm -f "$2.tmp"; return 1; }
  openssl enc -aes-256-cbc -pbkdf2 -iter 600000 -salt -pass "file:$3" -in "$2.tmp" -out "$2" || { rm -f "$2.tmp" "$2"; return 1; }
  rm -f "$2.tmp"
  openssl enc -d -aes-256-cbc -pbkdf2 -iter 600000 -pass "file:$3" -in "$2" | pg_compose "$1" exec -T db pg_restore -l >/dev/null || { rm -f "$2"; return 1; }
}
