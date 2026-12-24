#!/bin/bash
# Builds the iPhone app for the App Store: src/app/iOS/build/release/Moneyrill.ipa, to upload with Apple's Transporter app.
#   ./src/app/scripts/release-ios.sh            the .ipa
#   ./src/app/scripts/release-ios.sh --upload   sends it to App Store Connect instead (it then appears in TestFlight)
# Needs APP_BUNDLE_ID and DEVELOPMENT_TEAM in src/app/iOS/Local.xcconfig, and either an Apple account signed in to Xcode or an App
# Store Connect API key with the Admin role: ASC_KEY_FILE (the .p8 file), ASC_KEY_ID and ASC_ISSUER_ID.
# APP_VERSION (0.2.0) sets the version; the build number is the UTC time, so each upload is newer than the last.
set -euo pipefail
cd "$(dirname "$0")/../iOS"
PATH="/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin:$PATH"
destination=export
[ "${1:-}" = "--upload" ] && destination=upload
setting() { sed -n "s/^$1 *= *//p" Local.xcconfig 2>/dev/null | tail -1; }
team="$(setting DEVELOPMENT_TEAM)"
if [ -z "$team" ] || [ -z "$(setting APP_BUNDLE_ID)" ]; then
  echo "Set APP_BUNDLE_ID and DEVELOPMENT_TEAM in src/app/iOS/Local.xcconfig (see Config.xcconfig)." >&2
  exit 1
fi
account=()
if [ -n "${ASC_KEY_FILE:-}" ]; then
  account=(-authenticationKeyPath "$ASC_KEY_FILE" -authenticationKeyID "$ASC_KEY_ID" -authenticationKeyIssuerID "$ASC_ISSUER_ID")
fi
version=()
[ -n "${APP_VERSION:-}" ] && version=("MARKETING_VERSION=$APP_VERSION")
build="$(date -u +%Y%m%d).$((10#$(date -u +%H%M)))"
out="$PWD/build/release"
rm -rf "$out"
mkdir -p "$out"

echo "== Archive (build $build)"
xcodegen generate --quiet
# Not signed yet: the export signs it for distribution. Signing here would make a new development certificate on every
# fresh machine, and Apple allows only a few.
xcodebuild -project Moneyrill.xcodeproj -scheme Moneyrill -configuration Release -destination 'generic/platform=iOS' \
  -archivePath "$out/Moneyrill.xcarchive" -derivedDataPath "$out/dd" -quiet \
  CODE_SIGNING_ALLOWED=NO CURRENT_PROJECT_VERSION="$build" ${version[@]+"${version[@]}"} archive

echo "== Sign for the App Store and $destination"
cat >"$out/options.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
  <key>method</key><string>app-store-connect</string>
  <key>destination</key><string>$destination</string>
  <key>signingStyle</key><string>automatic</string>
  <key>teamID</key><string>$team</string>
  <key>manageAppVersionAndBuildNumber</key><false/>
</dict></plist>
PLIST
xcodebuild -exportArchive -archivePath "$out/Moneyrill.xcarchive" -exportPath "$out/export" \
  -exportOptionsPlist "$out/options.plist" -allowProvisioningUpdates ${account[@]+"${account[@]}"} >"$out/export.log" 2>&1 \
  || { grep -iE "error|not been given" "$out/export.log" | head -20 >&2; exit 1; }
if [ "$destination" = upload ]; then
  echo "Uploaded. App Store Connect processes it for a few minutes, then it is in TestFlight."
else
  mv "$out"/export/*.ipa "$out/Moneyrill.ipa"
  mkdir "$out/check"
  unzip -q "$out/Moneyrill.ipa" -d "$out/check"
  codesign --verify --deep --strict "$out"/check/Payload/*.app
  signature="$(codesign -dvv "$out"/check/Payload/*.app 2>&1)" # not piped to grep -q, which would stop it (pipefail)
  [[ "$signature" == *"Authority=Apple Distribution"* ]] || { echo "The app is not signed for distribution." >&2; exit 1; }
  rm -rf "$out/check"
  echo "Ready: $out/Moneyrill.ipa"
fi
