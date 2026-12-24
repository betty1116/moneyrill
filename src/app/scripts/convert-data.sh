#!/bin/bash
# Moves the data of a Mac app from before SQLite into the file the app uses now:
#   src/app/scripts/convert-data.sh sandbox|production
# The old PostgreSQL folder (pg) is never opened: a copy of it is, and the copy is removed again. Every value is compared
# before the new file appears, and an existing file is never overwritten. The keys stay in the Keychain, unread. Prints
# row counts only. Needs PostgreSQL 17's tools: PG_BIN, those an earlier build left in ~/Library/Caches/Moneyrill, or
# Homebrew's postgresql@17. SUPPORT_DIR: another data folder (to try it).
set -euo pipefail
cd "$(dirname "$0")/../../.."
MODE="${1:-}"
case "$MODE" in sandbox | production) ;; *) echo "Usage: convert-data.sh sandbox|production" >&2; exit 1 ;; esac
DIR="${SUPPORT_DIR:-$HOME/Library/Application Support/Moneyrill}/$MODE"
NEW="$DIR/db/moneyrill.db"
[ -f "$DIR/pg/PG_VERSION" ] || { echo "There is no earlier database in $DIR." >&2; exit 1; }
[ ! -e "$NEW" ] || { echo "$NEW is already there: nothing was done." >&2; exit 1; }
if [ -e "$DIR/pg/postmaster.pid" ]; then echo "The database is in use, or was not closed: quit Moneyrill (menu bar, Quit Moneyrill), or open and quit the earlier version once." >&2; exit 1; fi
BIN=""
for b in "${PG_BIN:-}" "$HOME"/Library/Caches/Moneyrill/postgres-17*/bin /opt/homebrew/opt/postgresql@17/bin /usr/local/opt/postgresql@17/bin; do
  if [ -n "$b" ] && [ -x "$b/pg_ctl" ]; then BIN="$b"; break; fi
done
[ -n "$BIN" ] || { echo "PostgreSQL 17's tools are missing: brew install postgresql@17, or set PG_BIN." >&2; exit 1; }
umask 077
export LC_ALL=en_US.UTF-8 # without a valid locale PostgreSQL does not start on macOS
work="$(mktemp -d "$DIR/converting.XXXXXX")"
sock="$(mktemp -d /tmp/moneyrill-convert.XXXXXX)" # a socket's path must be short
cleanup() {
  "$BIN/pg_ctl" -D "$work/pg" -m fast -w stop >/dev/null 2>&1 || true
  rm -rf "$work" "$sock"
}
trap cleanup EXIT
trap 'exit 1' INT TERM
go build -o "$work/server" ./src/server/cmd/moneyrill-server
cp -Rc "$DIR/pg" "$work/pg" 2>/dev/null || cp -R "$DIR/pg" "$work/pg"
"$BIN/pg_ctl" -D "$work/pg" -l "$work/log" -o "-c listen_addresses='' -c unix_socket_directories='$sock'" -w start >/dev/null || { tail -5 "$work/log" >&2; exit 1; }
mkdir -p "$DIR/db"
DATABASE_URL="postgres://moneyrill@/moneyrill?host=$sock" PLAID_ENV="$MODE" "$work/server" export-sqlite "$NEW" --same-keys
echo "Converted. The earlier database is untouched in $DIR/pg."
