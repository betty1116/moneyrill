#!/bin/bash
# Builds a release of the Mac app: Release build, every signature checked, a DMG, then notarized and stapled.
#   src/app/scripts/release-mac.sh --dry-run     no notarization: checks everything that can be checked here. Signed ad hoc, or with
#     your own Apple Development certificate when DEV_SIGN_IDENTITY (or the first line of src/app/macOS/Local.signing, which is
#     not committed) names it: a build with a steady identity keeps its Keychain access across rebuilds, so macOS asks
#     once instead of after every rebuild.
#   src/app/scripts/release-mac.sh               the real thing, which needs (from the owner's Apple Developer account):
#     DEVELOPER_ID     "Developer ID Application: Name (TEAMID)" (in the login Keychain)
#     TEAM_ID          the 10-character team id
#     NOTARY_PROFILE   a profile saved with: xcrun notarytool store-credentials NAME --apple-id … --team-id …
#     NOTARY_KEYCHAIN  the keychain that profile is in, when it is not the login one (CI)
#   and for updates (optional; without them the app has no updater):
#     SPARKLE_FEED_URL     https address of appcast.xml
#     SPARKLE_PUBLIC_KEY   from Sparkle's generate_keys (the private key stays in the Keychain)
#     SPARKLE_BIN          folder with Sparkle's generate_appcast, to sign the update and write appcast.xml
# APP_VERSION (0.2.0) and APP_BUILD set the version and build number; without them project.yml's are used.
# Output: src/app/macOS/build/release/Moneyrill-<version>.dmg (src/app/macOS/build is not committed).
set -euo pipefail
cd "$(dirname "$0")/../macOS"
ROOT="$(cd ../../.. && pwd)"
DRY=0
[ "${1:-}" = "--dry-run" ] && DRY=1
if [ "$DRY" = 0 ]; then
  for v in DEVELOPER_ID TEAM_ID NOTARY_PROFILE; do
    [ -n "${!v:-}" ] || { echo "$v is not set (see the top of this script), or use --dry-run." >&2; exit 1; }
  done
  # Not piped to grep -q: it stops reading early, which pipefail takes for a failure.
  [[ "$(security find-identity -v -p codesigning)" == *"$DEVELOPER_ID"* ]] || { echo "The signing identity is not in the Keychain: $DEVELOPER_ID" >&2; exit 1; }
fi
IDENTITY="${DEVELOPER_ID:--}"
if [ "$DRY" = 1 ] && [ -z "${DEVELOPER_ID:-}" ]; then
  DEV_ID="${DEV_SIGN_IDENTITY:-$(head -1 Local.signing 2>/dev/null || true)}"
  if [ -n "$DEV_ID" ]; then
    # Two certificates can share a name (a renewed one): sign with the first one's hash, which is unambiguous.
    HASH="$(security find-identity -v -p codesigning | grep -F "\"$DEV_ID\"" | head -1 | awk '{print $2}')"
    [ -n "$HASH" ] || { echo "The signing identity is not in the Keychain: $DEV_ID" >&2; exit 1; }
    IDENTITY="$HASH"
    # The team is the certificate's organizational unit.
    TEAM_ID="$(security find-certificate -c "$DEV_ID" -p | openssl x509 -noout -subject -nameopt multiline | awk '/organizationalUnitName/ {print $3}')"
  fi
fi

echo "== Web UI"
(cd "$ROOT" && npm run build >/dev/null)

echo "== Release build"
NUMBERS=()
[ -n "${APP_VERSION:-}" ] && NUMBERS+=("MARKETING_VERSION=$APP_VERSION")
[ -n "${APP_BUILD:-}" ] && NUMBERS+=("CURRENT_PROJECT_VERSION=$APP_BUILD")
command -v xcodegen >/dev/null && xcodegen generate >/dev/null
OUT="$PWD/build/release"
rm -rf "$OUT"
mkdir -p "$OUT"
xcodebuild -project Moneyrill.xcodeproj -scheme Moneyrill -configuration Release -derivedDataPath "$OUT/dd" \
  CODE_SIGN_IDENTITY="$IDENTITY" DEVELOPMENT_TEAM="${TEAM_ID:-}" OTHER_CODE_SIGN_FLAGS="--timestamp" \
  CODE_SIGN_STYLE="$([ "$IDENTITY" = "-" ] && echo Automatic || echo Manual)" \
  ENABLE_HARDENED_RUNTIME="$([ "$DRY" = 0 ] && echo YES || echo NO)" \
  CODE_SIGN_INJECT_BASE_ENTITLEMENTS="$([ "$DRY" = 0 ] && echo NO || echo YES)" \
  SPARKLE_FEED_URL="${SPARKLE_FEED_URL:-}" SPARKLE_PUBLIC_KEY="${SPARKLE_PUBLIC_KEY:-}" \
  ${NUMBERS[@]+"${NUMBERS[@]}"} build >"$OUT/build.log" 2>&1 \
  || { grep -E "error:" "$OUT/build.log" | head -20 >&2; exit 1; }
APP="$OUT/dd/Build/Products/Release/Moneyrill.app"
VERSION="$(/usr/libexec/PlistBuddy -c 'Print CFBundleShortVersionString' "$APP/Contents/Info.plist")"

if [ -n "${SPARKLE_FEED_URL:-}" ]; then
  # Without these two the app would never look for an update, and nothing could tell it to.
  [ "$(/usr/libexec/PlistBuddy -c 'Print SUFeedURL' -c 'Print SUPublicEDKey' "$APP/Contents/Info.plist")" = "$SPARKLE_FEED_URL
$SPARKLE_PUBLIC_KEY" ] || { echo "The app does not have the update feed and key it was given." >&2; exit 1; }
fi

if [ "$DRY" = 0 ]; then
  # Xcode signs Sparkle's framework but not the helpers inside it, and notarization refuses those. From the inside out.
  resign() { codesign --force --timestamp --options runtime --preserve-metadata=entitlements --sign "$IDENTITY" "$@" 2>/dev/null; }
  sparkle="$APP/Contents/Frameworks/Sparkle.framework"
  for f in XPCServices/Installer.xpc XPCServices/Downloader.xpc Autoupdate Updater.app; do resign "$sparkle/Versions/B/$f"; done
  resign "$sparkle"
  resign "$APP"
fi

echo "== Signatures"
# Every executable and library inside must be signed (notarization refuses one that is not).
unsigned=0
while IFS= read -r f; do
  if file "$f" | grep -q "Mach-O"; then
    codesign --verify --strict "$f" 2>/dev/null || { echo "not signed: ${f#$APP/}" >&2; unsigned=1; }
    if [ "$DRY" = 0 ]; then
      # What notarization looks for: better to stop here than after the wait for Apple.
      about="$(codesign -dvv --entitlements - "$f" 2>&1)"
      [[ "$about" == *"Authority=$DEVELOPER_ID"* && "$about" == *"Timestamp="* && "$about" =~ flags=[^$'\n']*runtime && "$about" != *get-task-allow* ]] \
        || { echo "Apple would refuse the signature of ${f#$APP/}" >&2; unsigned=1; }
    fi
  fi
done < <(find "$APP/Contents" -type f \( -perm -u+x -o -name "*.dylib" \))
[ "$unsigned" = 0 ] || exit 1
codesign --verify --deep --strict "$APP"
if [ "$DRY" = 0 ]; then
  [[ "$(codesign -dv "$APP" 2>&1)" =~ flags=[^$'\n']*runtime ]] || { echo "The app is not signed with the hardened runtime." >&2; exit 1; }
fi
echo "every Mach-O file is signed"
# It must start: run it briefly on throwaway data and Keychain items, and look for its server.
probe="$(mktemp -d)"
MONEYRILL_SUPPORT_DIR="$probe" MONEYRILL_SKIP_FIRSTRUN=true MONEYRILL_KEYCHAIN_SERVICE=app.moneyrill.release-check "$APP/Contents/MacOS/Moneyrill" >"$probe.log" 2>&1 &
app_pid=$!
ok=0
for _ in $(seq 1 40); do
  if grep -q '"server.listening"' "$probe/logs/server.log" 2>/dev/null; then ok=1; break; fi
  kill -0 "$app_pid" 2>/dev/null || break
  sleep 1
done
kill "$app_pid" 2>/dev/null || true
sleep 6
for a in token-key-sandbox token-key-backup-sandbox; do security delete-generic-password -s app.moneyrill.release-check -a "$a" >/dev/null 2>&1 || true; done
while security delete-generic-password -s app.moneyrill.release-check.session >/dev/null 2>&1; do :; done
[ "$ok" = 1 ] || { echo "The release app did not start:" >&2; tail -5 "$probe.log" >&2; rm -rf "$probe" "$probe.log"; exit 1; }
rm -rf "$probe" "$probe.log"
defaults delete app.moneyrill.mac.copy >/dev/null 2>&1 || true
echo "the app starts and runs its server"

echo "== DMG"
stage="$OUT/dmg"
mkdir -p "$stage"
cp -R "$APP" "$stage/"
ln -s /Applications "$stage/Applications"
DMG="$OUT/Moneyrill-$VERSION.dmg"
hdiutil create -quiet -volname "Moneyrill $VERSION" -srcfolder "$stage" -fs HFS+ -format UDZO "$DMG"
codesign --force --sign "$IDENTITY" ${DEVELOPER_ID:+--timestamp} "$DMG"
rm -rf "$stage"

if [ "$DRY" = 1 ]; then
  if [ "$IDENTITY" = "-" ]; then
    echo "Dry run done: $DMG (ad hoc signed, not notarized: it opens only on this Mac, and macOS asks about Keychain access again after each rebuild)."
  else
    echo "Dry run done: $DMG (signed with $IDENTITY, not notarized: it opens only on this Mac)."
  fi
  exit 0
fi

echo "== Notarization"
xcrun notarytool submit "$DMG" --keychain-profile "$NOTARY_PROFILE" \
  ${NOTARY_KEYCHAIN:+--keychain "$NOTARY_KEYCHAIN"} --wait
xcrun stapler staple "$DMG"
spctl --assess --type open --context context:primary-signature -v "$DMG"

if [ -n "${SPARKLE_BIN:-}" ] && [ -n "${SPARKLE_FEED_URL:-}" ]; then
  echo "== Appcast"
  "$SPARKLE_BIN/generate_appcast" "$OUT"
  echo "Upload $DMG and $OUT/appcast.xml to the folder $SPARKLE_FEED_URL is in."
fi
echo "Release ready: $DMG"
