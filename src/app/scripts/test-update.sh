#!/bin/bash
# Tries real updates with Sparkle, from a feed on this Mac: version 1.0.0 of a Debug build installs 1.1.0 over itself.
#   src/app/scripts/test-update.sh            build, then the three cases side by side (about a minute after the build)
#   src/app/scripts/test-update.sh --no-build [CASE…]   with the Debug build of the last run, only these cases
# good: a backup is made, 1.1.0 runs, and no table lost a row. nobackup: the backup fails, so nothing is installed, not even
# after quitting. badsign: an update signed with another key is refused.
# Every copy has its own bundle id, data folder and keys (files, not Keychain items), given by its Info.plist so that they survive the
# relaunch: the installed app and its data are never touched. Keys are made for the run.
set -euo pipefail
cd "$(dirname "$0")/../macOS"
ROOT="$(cd ../../.. && pwd)"
OUT="$PWD/build/update-test"
# Not in the repository: in a folder such as Desktop or Documents macOS asks before the installer may replace the app.
WORK="$(cd "${TMPDIR:-/tmp}" && pwd -P)/moneyrill-update-test"
BUILT="$OUT/dd/Build/Products/Debug/Moneyrill.app"
BIN="$OUT/dd/SourcePackages/artifacts/sparkle/Sparkle/bin"
CASES="good nobackup badsign"
BUILD=1
if [ "${1:-}" = "--no-build" ]; then BUILD=0; shift; fi
[ $# = 0 ] || CASES="$*"
mkdir -p "$OUT"

if [ "$BUILD" = 1 ]; then
  echo "== Debug build"
  [ -f "$ROOT/dist/index.html" ] || (cd "$ROOT" && npm run build >/dev/null)
  xcodegen generate --quiet
  xcodebuild -project Moneyrill.xcodeproj -scheme Moneyrill -configuration Debug -derivedDataPath "$OUT/dd" build >"$OUT/build.log" 2>&1 \
    || { grep -E "error:" "$OUT/build.log" | head -20 >&2; exit 1; }
fi
[ -d "$BUILT" ] || { echo "There is no Debug build yet: run it without --no-build." >&2; exit 1; }

id() { echo "app.moneyrill.update-test.$1"; }
pid() { pgrep -f "^$WORK/$1/Moneyrill.app/Contents/MacOS/Moneyrill" || true; }
feed_pid=""
cleanup() {
  local c p
  for c in $CASES; do p="$(pid "$c")"; [ -z "$p" ] || kill $p 2>/dev/null || true; done
  # Sparkle's installer waits for the app to quit: it goes too when a case failed.
  pkill -f "^$WORK/[a-z]*/Moneyrill.app/Contents/Frameworks/Sparkle.framework/" 2>/dev/null || true
  [ -z "$feed_pid" ] || kill "$feed_pid" 2>/dev/null || true
  sleep 3
  pkill -9 -f "$RUNNING" 2>/dev/null || true
  for c in $CASES; do
    defaults delete "$(id "$c")" >/dev/null 2>&1 || true
    rm -rf "$HOME/Library/Caches/$(id "$c")"
  done
}
# An app left from another run would be taken for the updated one.
RUNNING="^(/private)?${WORK#/private}/[a-z]*/Moneyrill.app/Contents/"
if pgrep -f "$RUNNING" >/dev/null; then echo "Another run is going on, or left an app running: pgrep -fl moneyrill-update-test" >&2; exit 1; fi
trap cleanup EXIT
trap 'exit 1' INT TERM

[ ! -d "$WORK" ] || chmod -R u+w "$WORK"
rm -rf "$WORK"
mkdir -p "$WORK/feed"
port="$(python3 -c 'import socket; s = socket.socket(); s.bind(("127.0.0.1", 0)); print(s.getsockname()[1])')"
python3 -m http.server "$port" --bind 127.0.0.1 --directory "$WORK/feed" >"$WORK/feed.log" 2>&1 &
feed_pid=$!

# Two Ed25519 keys as Sparkle keeps them: the seed and the public key, in base64. The apps know only the first.
node -e '
  const { generateKeyPairSync } = require("node:crypto"), { writeFileSync } = require("node:fs");
  for (const name of ["ours", "other"]) {
    const { publicKey, privateKey } = generateKeyPairSync("ed25519");
    const last32 = (key, type) => key.export({ format: "der", type }).subarray(-32).toString("base64");
    writeFileSync(`${process.argv[1]}/${name}.key`, last32(privateKey, "pkcs8"), { mode: 0o600 });
    writeFileSync(`${process.argv[1]}/${name}.pub`, last32(publicKey, "spki"));
  }' "$WORK"

# make CASE VERSION FOLDER: the Debug build as that version of that case's app.
make() {
  local app="$3/Moneyrill.app" plist
  mkdir -p "$3"
  cp -cR "$BUILT" "$app"
  plist="$app/Contents/Info.plist"
  /usr/libexec/PlistBuddy -c "Set CFBundleIdentifier $(id "$1")" -c "Set CFBundleShortVersionString $2" -c "Set CFBundleVersion $2" \
    -c "Set SUFeedURL http://localhost:$port/$1/appcast.xml" -c "Set SUPublicEDKey $(cat "$WORK/ours.pub")" \
    -c "Set SUEnableAutomaticChecks false" -c "Add LSEnvironment dict" \
    -c "Add LSEnvironment:MONEYRILL_SUPPORT_DIR string $WORK/$1/data" -c "Add LSEnvironment:MONEYRILL_KEYCHAIN_SERVICE string $(id "$1")" \
    -c "Add LSEnvironment:MONEYRILL_KEYCHAIN_DIR string $WORK/$1/keys" \
    -c "Add LSEnvironment:MONEYRILL_SKIP_FIRSTRUN string true" -c "Add LSEnvironment:MONEYRILL_SEED_DEMO string true" \
    -c "Add LSEnvironment:MONEYRILL_UPDATE_TEST string $WORK/$1/go" "$plist"
  codesign --force --sign - --entitlements App/Moneyrill.entitlements "$app" 2>/dev/null
}

prepare() {
  local key=ours signature
  [ "$1" != badsign ] || key=other
  make "$1" 1.0.0 "$WORK/$1"
  make "$1" 1.1.0 "$WORK/$1/new"
  mkdir -p "$WORK/feed/$1" "$WORK/$1/keys"
  hdiutil create -quiet -volname "Moneyrill $1" -srcfolder "$WORK/$1/new" -fs HFS+ -format UDZO "$WORK/feed/$1/Moneyrill-1.1.0.dmg"
  signature="$("$BIN/sign_update" --ed-key-file "$WORK/$key.key" "$WORK/feed/$1/Moneyrill-1.1.0.dmg")"
  cat >"$WORK/feed/$1/appcast.xml" <<XML
<?xml version="1.0" encoding="utf-8"?>
<rss version="2.0" xmlns:sparkle="http://www.andymatuschak.org/xml-namespaces/sparkle"><channel><title>Moneyrill</title><item>
<title>1.1.0</title><sparkle:version>1.1.0</sparkle:version><sparkle:shortVersionString>1.1.0</sparkle:shortVersionString>
<enclosure url="http://localhost:$port/$1/Moneyrill-1.1.0.dmg" type="application/octet-stream" $signature/>
</item></channel></rss>
XML
}

# until_true SECONDS COMMAND…
until_true() {
  local n=$(($1 * 2)); shift
  while [ "$n" -gt 0 ]; do if "$@" >/dev/null 2>&1; then return 0; fi; sleep 0.5; n=$((n - 1)); done
  return 1
}
listening() { grep -q '"server.listening"' "$WORK/$1/data/logs/server.log"; }
version() { /usr/libexec/PlistBuddy -c 'Print CFBundleShortVersionString' "$WORK/$1/Moneyrill.app/Contents/Info.plist"; }
backups() { find "$WORK/$1/data/sandbox/backups" -name '*.db.enc' 2>/dev/null | wc -l | tr -d ' '; }
has_backup() { [ "$(backups "$1")" -ge 1 ]; }
is_new() { [ "$(version "$1")" = 1.1.0 ] && [ -n "$(pid "$1")" ] && [ "$(pid "$1")" != "$2" ] && listening "$1" && ! grep -q "^old version" "$WORK/$1/data/logs/server.log"; }
said() { grep -q "update test: $2" "$WORK/$1/app.log"; }
gone() { [ -z "$(pid "$1")" ]; }
# Every table and its number of rows.
rows() {
  local db="$WORK/$1/data/sandbox/db/moneyrill.db" t
  for t in $(sqlite3 "$db" "SELECT name FROM sqlite_master WHERE type = 'table' AND name NOT LIKE 'sqlite_%' ORDER BY name"); do
    echo "$t $(sqlite3 "$db" "SELECT count(*) FROM \"$t\"")"
  done
}
# No table is gone or has fewer rows (the server may add some of its own).
kept() {
  rows "$1" >"$WORK/$1/after" && [ -s "$WORK/$1/after" ] || { echo "the database cannot be read"; return 1; }
  awk 'NR == FNR { after[$1] = $2; next } !($1 in after) || after[$1] < $2 { print "lost rows: " $1 " " $2 " -> " after[$1]; bad = 1 } END { exit bad }' \
    "$WORK/$1/after" "$WORK/$1/before"
}

run() {
  local c="$1" old made
  fail() { echo "$c: FAILED: $1"; return 1; }
  until_true 30 has_backup "$c" || { fail "no first backup"; return 1; }
  old="$(pid "$c")"
  made="$(backups "$c")"
  rows "$c" >"$WORK/$c/before"
  [ "$(awk '{ n += $2 } END { print n + 0 }' "$WORK/$c/before")" -gt 100 ] || { fail "there is no data to lose"; return 1; }
  [ "$c" != nobackup ] || chmod 500 "$WORK/$c/data/sandbox/backups"
  echo "old version" >>"$WORK/$c/data/logs/server.log" # the new one's server starts a new log
  touch "$WORK/$c/go"
  case "$c" in
    good)
      until_true 40 is_new "$c" "$old" || { fail "1.1.0 does not run"; return 1; }
      [ "$(backups "$c")" -gt "$made" ] || { fail "no backup before the update"; return 1; } ;;
    nobackup | badsign)
      if [ "$c" = nobackup ]; then until_true 60 said "$c" "no backup" || { fail "the backup did not fail"; return 1; }
      else until_true 60 said "$c" "error" || { fail "the signature was not refused"; return 1; }; fi
      until_true 10 said "$c" over || { fail "the update is still going on"; return 1; }
      [ "$(pid "$c")" = "$old" ] || { fail "the app did not keep running"; return 1; }
      # Sparkle installs an update that is only put off once the app quits: this one must be gone.
      kill "$old"
      until_true 15 gone "$c" || { fail "the app does not quit"; return 1; }
      sleep 8
      [ "$(version "$c")" = 1.0.0 ] || { fail "it was installed after quitting"; return 1; } ;;
  esac
  kept "$c" || { fail "data is missing"; return 1; }
  echo "$c: passed ($(version "$c"), $(wc -l <"$WORK/$c/after" | tr -d ' ') tables, $(awk '{ n += $2 } END { print n }' "$WORK/$c/after") rows)"
}

echo "== Three copies"
jobs=""
for c in $CASES; do prepare "$c" & jobs="$jobs $!"; done
for j in $jobs; do wait "$j"; done
# One after the other: two starting at once could choose the same port.
for c in $CASES; do
  open -n -g --stdout "$WORK/$c/app.log" --stderr "$WORK/$c/app.err" "$WORK/$c/Moneyrill.app"
  until_true 30 listening "$c" || { echo "$c: FAILED: 1.0.0 does not start" >&2; exit 1; }
done

echo "== Updates"
jobs=""; bad=0
for c in $CASES; do run "$c" & jobs="$jobs $!"; done
for j in $jobs; do wait "$j" || bad=1; done
[ "$bad" = 0 ] || { echo "Logs: $WORK/<case>/app.log, app.err and data/logs/server.log" >&2; exit 1; }
chmod -R u+w "$WORK"
rm -rf "$WORK"
echo "Updates: passed."
