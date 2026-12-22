#!/bin/bash
# The setup guide of a throwaway copy of the Debug Mac app, drawn into a PNG (see render-mac.sh). Keeps its folder, so a
# second run is a relaunch:
#   macos/parity/render-setup.sh <folder> <out.png>      (then: render-setup.sh --clean <folder>)
# Other variables pass through: MONEYRILL_SETUP_STEP=backupKey, MONEYRILL_CLICKS="250,400", MONEYRILL_DEBUG_PASSPHRASE.
set -u
DD=${DERIVED_DATA:-/tmp/moneyrill-parity-dd}
SERVICE=app.moneyrill.mac.shots
if [ "$1" = --clean ]; then
  for a in token-key-{sandbox,production} token-key-backup-{sandbox,production} plaid-{client-id,secret}-production; do
    security delete-generic-password -s $SERVICE -a $a >/dev/null 2>&1
  done
  # Items made by one build make macOS ask when another build reads them: clean up after every rebuild.
  while security delete-generic-password -s $SERVICE.session >/dev/null 2>&1; do :; done
  defaults delete app.moneyrill.mac.copy >/dev/null 2>&1
  case "$2" in */moneyrill-setup.*) rm -rf "$2" ;; *) echo "not a folder this script made: $2" >&2; exit 1 ;; esac
  exit 0
fi
D="$1"; OUT="$2"
case "$D" in */moneyrill-setup.*) mkdir -p "$D" ;; *) echo "name the folder …/moneyrill-setup.<something>" >&2; exit 1 ;; esac
if pgrep -f "$DD.*Moneyrill.app/Contents/MacOS" >/dev/null; then echo "another render is running" >&2; exit 1; fi
rm -f "$OUT"
MONEYRILL_SUPPORT_DIR=$D MONEYRILL_KEYCHAIN_SERVICE=$SERVICE MONEYRILL_RENDER="$OUT" \
  MONEYRILL_RENDER_SIZE="${SIZE:-1000x700}" "$DD/Build/Products/Debug/Moneyrill.app/Contents/MacOS/Moneyrill" >"$D/app.log" 2>&1 &
PID=$!
for _ in $(seq 1 60); do kill -0 $PID 2>/dev/null || break; [ -s "$OUT" ] && { sleep 1; break; }; sleep 1; done
kill $PID 2>/dev/null; sleep 2; kill -9 $PID 2>/dev/null
for p in $(pgrep -f "$DD.*moneyrill-server"); do kill $p 2>/dev/null; done
for p in $(pgrep -f "postgres -D $D"); do kill -INT $p 2>/dev/null; done
sleep 1
[ -f "$OUT" ] && echo "$OUT"
