#!/bin/sh
# Test the iOS app: the package's tests on this Mac, then a Simulator build.
#   ./src/app/scripts/test.sh        package tests and build
#   ./src/app/scripts/test.sh --smoke   also the launch and sign-in UI tests
#   ./src/app/scripts/test.sh --ui   also all the UI tests (some need the demo server: ./src/app/scripts/demo-server.sh start)
# SIMULATOR="iPhone 17" picks the device.
set -eu
cd "$(dirname "$0")/../iOS"
PATH="/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin:$PATH"
device="${SIMULATOR:-iPhone 17}"

(cd ../MoneyrillKit && swift test)
xcodegen generate --quiet
action=build
only=
[ "${1:-}" != "--smoke" ] || only="-only-testing:MoneyrillUITests/LaunchTests -only-testing:MoneyrillUITests/SignInTests"
if [ "${1:-}" = "--ui" ] || [ -n "$only" ]; then
  action=test
  if [ -r ../.demo/passphrase ]; then
    TEST_RUNNER_DEMO_PASSPHRASE="$(cat ../.demo/passphrase)"
    export TEST_RUNNER_DEMO_PASSPHRASE
  fi
fi
run() {
  xcodebuild -project Moneyrill.xcodeproj -scheme Moneyrill -destination "platform=iOS Simulator,name=$device" \
    -derivedDataPath build -collect-test-diagnostics never -quiet "$@"
}
run $only "$action"
if [ "$action" = test ] && [ -z "$only" ] && [ -r ../.demo/passphrase ]; then
  # Again with balances in the millions, which must fit on every page.
  trap '../scripts/demo-server.sh small' EXIT
  ../scripts/demo-server.sh large
  TEST_RUNNER_DEMO_LARGE=1 run -only-testing:MoneyrillUITests/LargeAmountsTests test
fi
echo "iOS: passed."
