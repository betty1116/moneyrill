#!/bin/sh
# Encrypted, verified, rotated database backup.
# Usage: backup.sh [production|staging]   (default: production)
# Keep: BACKUP_KEEP=14 (newest N per environment). Also used by deploy.sh and the daily schedule.
# The server copies its database while it runs and encrypts the copy itself (make-backup): nothing unencrypted leaves the
# container. An installation that has not moved to SQLite yet gets a PostgreSQL dump (.dump.enc) as before; the two kinds
# are counted apart, so the last dumps from before the move are never rotated away.
set -eu
cd "$(dirname "$0")/.."
PATH="$HOME/.orbstack/bin:/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin:$PATH"
umask 077
environment="${1:-production}"
case "$environment" in staging | production) ;; *) echo 'Usage: backup.sh [production|staging]' >&2; exit 1 ;; esac
keep="${BACKUP_KEEP:-14}"
keyfile=secrets/backup.key
. ./scripts/instance.sh
. ./scripts/postgres.sh
mkdir -p backups/encrypted
if [ ! -s "$keyfile" ]; then openssl rand -hex 32 > "$keyfile"; fi

stamp="$(date +%Y%m%d-%H%M%S)"
if on_postgres "$environment"; then
  suffix=dump.enc
  final="backups/encrypted/$environment-$stamp.$suffix"
  pg_backup "$environment" "$final" "$keyfile" || { echo 'The backup failed or did not verify; it was discarded.' >&2; exit 1; }
else
  suffix=db.enc
  final="backups/encrypted/$environment-$stamp.$suffix"
  tmp="backups/encrypted/.$environment-$stamp.tmp"
  trap 'rm -f "$tmp"' EXIT
  app_compose "$environment" exec -T app /moneyrill-server make-backup < "$keyfile" > "$tmp" || { echo 'The backup failed; it was discarded.' >&2; exit 1; }
  # Verify: it must decrypt and be an undamaged Moneyrill database.
  image="$(docker container inspect --format '{{.Image}}' "$(instance_name "$environment")-$environment-app-1")"
  on_backup "$image" "$keyfile" "$environment" check-backup < "$tmp" >/dev/null || { echo 'Backup verification failed; backup discarded.' >&2; exit 1; }
  mv "$tmp" "$final"
fi

# Rotate: keep the newest $keep of this kind for this environment.
ls -1t backups/encrypted/"$environment"-*."$suffix" 2>/dev/null | tail -n +"$((keep+1))" | while read -r old; do rm -f "$old"; done

printf '%s Encrypted backup verified: %s (%s)\n' "$(date '+%Y-%m-%d %H:%M:%S')" "$final" "$(du -h "$final" | cut -f1)"
printf '%s\n' "Keep a separate copy of $keyfile and secrets/$([ "$environment" = production ] && echo production.key || echo token.key); neither is in the database backup."
