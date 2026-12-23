# Sourced by the scripts. The name of this installation: INSTANCE_NAME in the environment file (default moneyrill).
# It names the Docker Compose projects (<name>-staging, <name>-production) and the volumes with their database
# (<name>-staging_data, ...; <name>-staging_database is the PostgreSQL one from before SQLite). Changing it on an existing
# installation points it at a new, empty database, so deploy.sh refuses when another installation's volume exists.
env_file() { case "$1" in production) echo .env.production ;; *) echo .env ;; esac; }
instance_name() { # $1 = staging | production
  v="$(grep -E '^INSTANCE_NAME=' "$(env_file "$1")" 2>/dev/null | tail -1 | cut -d= -f2 | tr -d ' "'"'")"
  v="${v:-moneyrill}"
  case "$v" in -* | *[!a-z0-9-]*) echo "INSTANCE_NAME must be lower-case letters, digits and dashes (got '$v')." >&2; exit 1 ;; esac
  printf '%s' "$v"
}
env_port() { # $1 = staging | production: the port published on this computer. STAGING_PORT / PRODUCTION_PORT from the environment's own file, else from .env
  case "$1" in production) key=PRODUCTION_PORT; default=3003 ;; *) key=STAGING_PORT; default=3002 ;; esac
  v=
  for f in "$(env_file "$1")" .env; do
    v="$(grep -E "^$key=" "$f" 2>/dev/null | tail -1 | cut -d= -f2 | tr -d ' "'"'")"
    [ -z "$v" ] || break
  done
  v="${v:-$default}"
  case "$v" in *[!0-9]*) echo "$key must be a port number from 1024 to 65535 (got '$v')." >&2; exit 1 ;; esac
  [ "$v" -ge 1024 ] && [ "$v" -le 65535 ] || { echo "$key must be a port number from 1024 to 65535 (got '$v')." >&2; exit 1; }
  printf '%s' "$v"
}
# The address published besides localhost: BIND_ADDRESS, or nothing.
lan_address() { # $1 = staging | production
  bind="$(grep -E '^BIND_ADDRESS=' "$(env_file "$1")" 2>/dev/null | tail -1 | cut -d= -f2 | tr -d ' "')"
  [ "$bind" = 127.0.0.1 ] || printf '%s' "$bind"
}
# docker compose for an environment, with its own files, port and image (APP_IMAGE, else the one deployed last).
app_compose() { # $1 = staging | production, then the arguments of docker compose
  _env="$1"; shift
  case "$_env" in
    staging) set -- -f compose.yaml $([ -z "$(lan_address staging)" ] || echo '-f compose.lan.yaml') "$@" ;;
    production) set -- --env-file .env.production -f compose.production.yaml $([ -z "$(lan_address production)" ] || echo '-f compose.production.lan.yaml') "$@" ;;
    *) echo "Choose staging or production (got '$_env')." >&2; return 1 ;;
  esac
  # An installation that moved keeps its stopped PostgreSQL containers: not a warning each time.
  APP_IMAGE="${APP_IMAGE:-$(cat ".releases/$_env-image" 2>/dev/null || echo none)}" COMPOSE_IGNORE_ORPHANS=1 \
    STAGING_PORT="$(env_port staging)" PRODUCTION_PORT="$(env_port production)" docker compose "$@"
}
image_label() { docker image inspect --format "{{index .Config.Labels \"$2\"}}" "$1" 2>/dev/null || true; } # image, label
# A command of the server on a backup read from stdin, in a container of its own: no network, the plain copy only in memory.
on_backup() { # $1 = image, $2 = key file, $3 = staging | production, $4 = check-backup | rehearsal-check
  BACKUP_KEY="$(cat "$2")" docker run --rm -i --network none --read-only --tmpfs /tmp:mode=1777 -e BACKUP_KEY \
    -e APP_ENV="$3" "$1" "$4" -
}
