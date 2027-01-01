#!/bin/sh
# Take the App Store screenshots of the iPhone app, with the demo server's made-up data.
#   ./src/app/scripts/demo-server.sh start
#   ./src/app/scripts/screenshots.sh <folder>
# DEMO_SERVER and DEMO_PASSPHRASE_FILE choose another server with made-up data.
# SCREENSHOT_DEVICE="iPhone 17 Pro Max" picks the model (1320 x 2868). The simulator is made for this and deleted after.
set -eu
[ $# = 1 ] || { echo "Usage: $0 <folder>" >&2; exit 2; }
mkdir -p "$1"
folder="$(cd "$1" && pwd)"
cd "$(dirname "$0")/../iOS"
PATH="/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin:$PATH"
secret="${DEMO_PASSPHRASE_FILE:-../.demo/passphrase}"
[ -r "$secret" ] || { echo "Start the demo server first: ./src/app/scripts/demo-server.sh start" >&2; exit 1; }

device="$(xcrun simctl create "Moneyrill screenshots" "${SCREENSHOT_DEVICE:-iPhone 17 Pro Max}")"
trap 'xcrun simctl shutdown "$device" >/dev/null 2>&1 || true; xcrun simctl delete "$device"' EXIT
xcrun simctl bootstatus "$device" -b >/dev/null
xcrun simctl status_bar "$device" override --time 9:41 --batteryState charged --batteryLevel 100 --wifiBars 3 --cellularBars 4
TEST_RUNNER_DEMO_PASSPHRASE="$(cat "$secret")"
TEST_RUNNER_SCREENSHOTS_DIR="$folder"
TEST_RUNNER_DEMO_SERVER="${DEMO_SERVER:-http://localhost:3012}"
export TEST_RUNNER_DEMO_PASSPHRASE TEST_RUNNER_SCREENSHOTS_DIR TEST_RUNNER_DEMO_SERVER
xcodegen generate --quiet
xcodebuild -project Moneyrill.xcodeproj -scheme Moneyrill -destination "id=$device" -derivedDataPath build \
  -collect-test-diagnostics never -quiet -only-testing:MoneyrillUITests/ScreenshotTests test
ls "$folder"/*.png
