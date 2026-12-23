#!/bin/bash
# Puts PostgreSQL into the app (Resources/postgres): the one scripts/build-postgres.sh builds from the official source
# (pinned version and checksum, system libraries only, no Homebrew). The first build compiles it (a few minutes, needs
# the network); later builds reuse it. Only what the app runs is copied: the tools it uses, libpq, the server's modules
# (PL/pgSQL among them) and the share files. Everything is signed.
set -euo pipefail
export PATH="/usr/bin:/bin:/usr/sbin:/sbin:$PATH"
SRC="$("$SRCROOT/scripts/build-postgres.sh")"
DEST="$TARGET_BUILD_DIR/$UNLOCALIZED_RESOURCES_FOLDER_PATH/postgres"
STAMP="$DEST/.from"
WANT="$SRC $(shasum "$0" | cut -d' ' -f1)" # a new Postgres, or a change to this script, bundles again
if [ -f "$STAMP" ] && [ "$(cat "$STAMP")" = "$WANT" ] && [ -z "${FORCE_BUNDLE:-}" ]; then exit 0; fi
rm -rf "$DEST"
mkdir -p "$DEST/bin" "$DEST/lib"
for t in postgres initdb pg_ctl psql createdb pg_dump pg_restore; do cp "$SRC/bin/$t" "$DEST/bin/"; done
cp -a "$SRC"/lib/*.dylib "$DEST/lib/" # libpq and the server's modules (PL/pgSQL, encodings, ...)
cp -R "$SRC/share" "$DEST/share"
# The hardened runtime (library validation) only lets binaries load libraries with the same Team ID, which an ad hoc
# development signature does not have: use it only with a real identity.
RUNTIME=()
[ "${CODE_SIGN_IDENTITY:--}" != "-" ] && RUNTIME=(--options runtime --timestamp)
find "$DEST" -type f \( -name "*.dylib" -o -path "*/bin/*" \) -exec codesign --force --sign "${CODE_SIGN_IDENTITY:--}" ${RUNTIME[@]+"${RUNTIME[@]}"} {} \;
echo "$WANT" >"$STAMP"
