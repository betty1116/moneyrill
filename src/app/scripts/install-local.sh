#!/bin/bash
# Installs the Mac app from main: builds it (src/app/scripts/release-mac.sh --dry-run), quits the installed copy, tries the new
# version on copies of its data (rehearse-update.sh), and only then puts it in /Applications and opens it.
# Sign it with your own Apple Development certificate (see release-mac.sh) and macOS asks about Keychain access once.
# If the rehearsal fails, the installed app opens again, unchanged. The way back after an update is in docs/running/mac-app.md.
# APP: install somewhere else (to try it).
set -euo pipefail
cd "$(dirname "$0")/../macOS"
APP="${APP:-/Applications/Moneyrill.app}"
fail() { echo "STOPPED: $1" >&2; exit 1; }

# The app holds real data: only what was reviewed and merged.
[ -z "$(git status --porcelain)" ] || fail "uncommitted changes. Install from a clean main."
git fetch -q origin 2>/dev/null || echo "(could not reach GitHub; comparing with the main fetched last)"
[ "$(git rev-parse HEAD)" = "$(git rev-parse origin/main)" ] || fail "this is not origin/main. Merge first, then: git switch main && git pull --ff-only"

../scripts/release-mac.sh --dry-run
DMG="$(ls build/release/Moneyrill-*.dmg | head -1)"
mnt="$(mktemp -d)"
hdiutil attach -nobrowse -quiet "$DMG" -mountpoint "$mnt"
trap 'hdiutil detach -quiet "$mnt" || true' EXIT

running() { pgrep -f "^$APP/Contents/(MacOS/Moneyrill|Resources/moneyrill-server)" || true; }
pid="$(pgrep -f "^$APP/Contents/MacOS/Moneyrill" || true)"
if [ -n "$pid" ]; then
  kill $pid
  for _ in $(seq 1 25); do [ -n "$(running)" ] || break; sleep 1; done
  if [ -n "$(running)" ]; then
    kill -9 $pid 2>/dev/null || true
    for _ in $(seq 1 15); do [ -n "$(running)" ] || break; sleep 1; done # the server stops itself when its app is gone
  fi
  [ -z "$(running)" ] || fail "Moneyrill does not quit. Nothing was installed."
fi

if ! ../scripts/rehearse-update.sh "$mnt/Moneyrill.app/Contents/Resources/moneyrill-server"; then
  [ ! -d "$APP" ] || open "$APP"
  fail "nothing was installed; the app you had is unchanged."
fi

rm -rf "$APP.new"
cp -R "$mnt/Moneyrill.app" "$APP.new"
if [ -d "$APP" ]; then
  rm -rf build/previous
  mkdir -p build/previous
  mv "$APP" build/previous/Moneyrill.app
fi
mv "$APP.new" "$APP"
open "$APP"
for _ in $(seq 1 60); do
  if curl -sf -m 2 http://localhost:3043/api/health >/dev/null || curl -sf -m 2 http://localhost:3041/api/health >/dev/null; then
    echo "Installed $APP at $(git rev-parse --short HEAD); its server answers."
    exit 0
  fi
  sleep 1
done
fail "installed and opened $APP, but its server does not answer yet. Look at the app: macOS may be asking about the Keychain. To go back, see docs/running/mac-app.md."
