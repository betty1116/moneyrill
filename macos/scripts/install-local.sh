#!/bin/bash
# Builds the Mac app (macos/scripts/release.sh --dry-run), quits the installed copy and puts the new one in /Applications.
# Sign it with your own Apple Development certificate (see release.sh) and macOS asks about Keychain access once.
set -euo pipefail
cd "$(dirname "$0")/.."
scripts/release.sh --dry-run
DMG="$(ls build/release/Moneyrill-*.dmg | head -1)"
APP=/Applications/Moneyrill.app
pid="$(pgrep -f "^$APP/Contents/MacOS/Moneyrill" || true)"
if [ -n "$pid" ]; then
  kill "$pid"
  for _ in $(seq 1 25); do kill -0 "$pid" 2>/dev/null || break; sleep 1; done
  kill -9 "$pid" 2>/dev/null || true
  sleep 3
fi
mnt="$(mktemp -d)"
hdiutil attach -nobrowse -quiet "$DMG" -mountpoint "$mnt"
rm -rf "$APP"
cp -R "$mnt/Moneyrill.app" /Applications/
hdiutil detach -quiet "$mnt"
open "$APP"
echo "Installed and opened $APP"
