#!/bin/bash
# Tries a new version of the server on copies of the Mac app's databases, before it is installed (install-local.sh runs it):
#   src/app/scripts/rehearse-update.sh NEW_SERVER        NEW_SERVER: the moneyrill-server inside the new app
# Quit Moneyrill first. For sandbox and production, when they have data: copies the database, applies the new version's
# migrations to a second copy and checks that nothing was lost (src/server/internal/rehearsal). The first copy stays, as the
# way back, in <mode>/db/before-update, where the database itself is; it replaces the one of the last update. The live
# database is only read. Prints row counts, never amounts. SUPPORT_DIR: another data folder (to try it).
set -euo pipefail
SERVER="${1:-}"
[ -x "$SERVER" ] || { echo "Usage: rehearse-update.sh NEW_SERVER" >&2; exit 1; }
SUPPORT="${SUPPORT_DIR:-$HOME/Library/Application Support/Moneyrill}"
umask 077
work=""
trap '[ -z "$work" ] || rm -rf "$work"' EXIT
trap 'exit 1' INT TERM
for mode in sandbox production; do
  dir="$SUPPORT/$mode/db"
  [ -f "$dir/moneyrill.db" ] || continue
  if command -v lsof >/dev/null && lsof -t "$dir/moneyrill.db" >/dev/null 2>&1; then
    echo "The $mode database is in use: quit Moneyrill first (menu bar, Quit Moneyrill)." >&2; exit 1
  fi
  work="$(mktemp -d "$dir/rehearsing.XXXXXX")"
  mkdir "$work/keep" "$work/try"
  for f in moneyrill.db moneyrill.db-wal; do # the -wal is there after a crash, and is part of the data
    [ ! -f "$dir/$f" ] || { cp "$dir/$f" "$work/keep/"; cp "$dir/$f" "$work/try/"; }
  done
  app_env=staging; [ "$mode" = sandbox ] || app_env=production
  out="$(DATABASE_URL="sqlite:$work/try/moneyrill.db" APP_ENV="$app_env" PLAID_ENV="$mode" MARKET_DATA=off "$SERVER" rehearsal-check 2>&1)" || true
  result="$(printf '%s\n' "$out" | grep '"result"' | tail -1)" || true
  case "$result" in
    *'"result":"PASS"'*) echo "$mode: $result" ;;
    *) echo "The new version FAILED on a copy of the $mode data: ${result:-$(printf '%s' "$out" | tail -3)}" >&2; exit 1 ;;
  esac
  rm -rf "$dir/before-update"
  mv "$work/keep" "$dir/before-update"
  rm -rf "$work"; work=""
done
