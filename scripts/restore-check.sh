#!/bin/sh
# Prove a backup restores: decrypt the newest backup into a throwaway container, check the database in it, and show what
# it holds next to the live one (counts only).
# Usage: restore-check.sh [production|staging] [file.db.enc]    (never changes the live database)
set -eu
cd "$(dirname "$0")/.."
PATH="$HOME/.orbstack/bin:/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin:$PATH"
environment="${1:-production}"
. ./scripts/instance.sh
file="${2:-$(ls -1t backups/encrypted/"$environment"-*.db.enc 2>/dev/null | head -1)}"
case "$file" in
  *.db.enc) ;;
  '') echo "There is no backup of a SQLite $environment yet: ./scripts/backup.sh $environment" >&2; exit 1 ;;
  *) echo "$file is a PostgreSQL backup: ./scripts/rehearse-sqlite.sh $file restores and checks one of production." >&2; exit 1 ;;
esac
image="$(docker container inspect --format '{{.Image}}' "$(instance_name "$environment")-$environment-app-1")"
printf 'Backup file: %s\n' "$file"
restored="$(on_backup "$image" secrets/backup.key "$environment" check-backup < "$file")" || { echo 'This backup does NOT restore.' >&2; exit 1; }
printf 'Restored : %s\n' "$restored"
printf 'Live     : %s\n' "$(app_compose "$environment" exec -T app /moneyrill-server check-database)"
