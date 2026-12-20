#!/bin/bash
# Builds the Go server (with the web UI inside when dist/ exists) and puts it in the app's Resources.
set -euo pipefail
export PATH="/opt/homebrew/bin:/usr/local/bin:/usr/local/go/bin:$PATH"
ROOT="$(cd "$SRCROOT/.." && pwd)"
OUT="$TARGET_BUILD_DIR/$UNLOCALIZED_RESOURCES_FOLDER_PATH"
mkdir -p "$OUT"
cd "$ROOT"
TAGS=""
if [ -f dist/index.html ]; then TAGS="-tags embedui"; else echo "warning: dist/ is missing (run npm run build): the app would have no web UI" >&2; fi
case "${ARCHS:-arm64}" in *x86_64*) GOARCH=amd64 ;; *) GOARCH=arm64 ;; esac
GOOS=darwin GOARCH=$GOARCH CGO_ENABLED=0 go build $TAGS -trimpath -ldflags "-s -w" -o "$OUT/moneyrill-server" ./server-go/cmd/moneyrill-server
# Xcode signs the app, not other executables put into it: sign the server like the rest (notarization refuses
# unsigned code; the hardened runtime only with a real identity, as for PostgreSQL).
RUNTIME=()
[ "${CODE_SIGN_IDENTITY:--}" != "-" ] && RUNTIME=(--options runtime --timestamp)
codesign --force --sign "${CODE_SIGN_IDENTITY:--}" ${RUNTIME[@]+"${RUNTIME[@]}"} "$OUT/moneyrill-server"
