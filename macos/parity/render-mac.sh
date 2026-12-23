#!/bin/bash
# One page of a throwaway demo copy of the Debug Mac app, drawn into a PNG without the screen (works while the Mac
# is locked). Its own support folder and Keychain service, removed afterwards; never the installed app's data.
#   macos/parity/render-mac.sh <Section> <out.png> [WxH]
# Build first: (cd macos && xcodebuild -project Moneyrill.xcodeproj -scheme Moneyrill -configuration Debug \
#   -derivedDataPath "${DERIVED_DATA:-/tmp/moneyrill-parity-dd}" build)
# Other MONEYRILL_* variables (MONEYRILL_OPEN_ACCOUNT, MONEYRILL_SETTINGS_PAGE…) pass through to the app.
set -u
SECTION="$1"; OUT="$2"; SIZE="${3:-1500x950}"
DD=${DERIVED_DATA:-/tmp/moneyrill-parity-dd}
APP=$DD/Build/Products/Debug/Moneyrill.app
if pgrep -f "$DD.*Moneyrill.app/Contents/MacOS" >/dev/null; then echo "another render is running" >&2; exit 1; fi
D=$(mktemp -d /tmp/moneyrill-render.XXXX)
rm -f "$OUT"
MONEYRILL_SUPPORT_DIR=$D MONEYRILL_KEYCHAIN_SERVICE=app.moneyrill.mac.shots MONEYRILL_SEED_DEMO=true \
  MONEYRILL_DEBUG_PASSPHRASE='render-only-throwaway-passphrase' MONEYRILL_SECTION="$SECTION" \
  MONEYRILL_SKIP_FIRSTRUN=true MONEYRILL_RENDER="$OUT" MONEYRILL_RENDER_SIZE="$SIZE" \
  "$APP/Contents/MacOS/Moneyrill" >"$D.log" 2>&1 &
PID=$!
for _ in $(seq 1 90); do kill -0 $PID 2>/dev/null || break; [ -s "$OUT" ] && { sleep 1; break; }; sleep 1; done
kill $PID 2>/dev/null; sleep 3; kill -9 $PID 2>/dev/null
# Its server and database, found by the throwaway folder (nothing else uses it).
for p in $(pgrep -f "$DD.*moneyrill-server"); do kill $p 2>/dev/null; done
for p in $(pgrep -f "postgres -D $D"); do kill -INT $p 2>/dev/null; done
sleep 3
for a in token-key-sandbox token-key-backup-sandbox; do
  security delete-generic-password -s app.moneyrill.mac.shots -a $a >/dev/null 2>&1
done
while security delete-generic-password -s app.moneyrill.mac.shots.session >/dev/null 2>&1; do :; done
defaults delete app.moneyrill.mac.copy >/dev/null 2>&1
rm -rf "$D" "$D.log"
[ -f "$OUT" ] && echo "$OUT"
