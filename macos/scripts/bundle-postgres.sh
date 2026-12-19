#!/bin/bash
# Copies a Homebrew PostgreSQL 17 into the app (Resources/postgres) so the app needs no installed database:
# the tools it uses, every non-system library they load, the server's modules and share files. Install names are
# rewritten to relative paths and everything is signed. Release builds should use a PostgreSQL built for this
# (see macos/README.md); this makes the same layout from the Homebrew one.
# TODO: this only works on a machine with Homebrew's postgresql@17 (without it the build warns and the app cannot start its
# database). Replace it with a PostgreSQL built from source for the app, pinned and built by CI (see TODO.md).
set -euo pipefail
export PATH="/opt/homebrew/bin:/usr/local/bin:$PATH"
SRC="$(brew --prefix postgresql@17 2>/dev/null || true)"
[ -x "$SRC/bin/pg_ctl" ] || { echo "warning: postgresql@17 is not installed (brew install postgresql@17): the app will look for it at run time" >&2; exit 0; }
CELLAR="$(cd "$SRC" && pwd -P)"                       # .../Cellar/postgresql@17/17.x
PREFIX="$(cd "$CELLAR/../../.." && pwd -P)"           # /opt/homebrew
DEST="$TARGET_BUILD_DIR/$UNLOCALIZED_RESOURCES_FOLDER_PATH/postgres"
STAMP="$DEST/.from"
WANT="$CELLAR $(shasum "$0" | cut -d" " -f1)" # a new Postgres, or a change to this script, bundles again
if [ -f "$STAMP" ] && [ "$(cat "$STAMP")" = "$WANT" ] && [ -z "${FORCE_BUNDLE:-}" ]; then exit 0; fi
rm -rf "$DEST"
# The server finds its share and lib folders relative to its own bin folder, using the layout it was built with.
BIN="$DEST/Cellar/postgresql@17/$(basename "$CELLAR")/bin"
SHARE="$DEST/share/postgresql@17"; LIB="$DEST/lib/postgresql@17"; LIBS="$DEST/libs"
mkdir -p "$BIN" "$SHARE" "$LIB" "$LIBS"
for t in postgres initdb pg_ctl psql createdb pg_dump pg_restore; do cp "$CELLAR/bin/$t" "$BIN/$t"; done
cp -R "$CELLAR/share/postgresql/." "$SHARE/"
cp "$CELLAR"/lib/postgresql/*.dylib "$LIB/"
python3 - "$BIN" "$LIB" "$LIBS" "$CELLAR" <<'PY'
import os, shutil, subprocess, sys
bin_, lib, libs, cellar = sys.argv[1:]
SYSTEM = ("/usr/lib/", "/System/")
def listing(path):
    """(own id, [dependency paths]) of a Mach-O file."""
    out = subprocess.check_output(["otool", "-L", path], text=True).splitlines()[1:]
    names = [l.split()[0] for l in out]
    if path.endswith(".dylib"): return names[0], names[1:]
    return None, names
copied = {}  # name in libs -> where it came from
def locate(dep, origin_dir):
    """Where a dependency really is: Homebrew's opt path, a Cellar path of this install, or next to the file that needs it."""
    if dep.startswith("@loader_path/"): dep = os.path.join(origin_dir, dep[len("@loader_path/"):])
    if dep.startswith("/opt/homebrew/Cellar/postgresql@17/"):
        dep = os.path.join(cellar, dep.split("/", 6)[6])
    return os.path.realpath(dep)
def rewrite(path, origin_dir, prefix):
    """Copy every non-system dependency into libs and point the file at it with a relative path."""
    _, dependencies = listing(path)
    for dep in dependencies:
        if dep.startswith(SYSTEM): continue
        name = os.path.basename(dep)
        if name not in copied:
            src = locate(dep, origin_dir)
            dst = os.path.join(libs, name)
            shutil.copy2(src, dst); os.chmod(dst, 0o755)
            copied[name] = src
            subprocess.check_call(["install_name_tool", "-id", "@loader_path/" + name, dst], stderr=subprocess.DEVNULL)
            rewrite(dst, os.path.dirname(src), "@loader_path/")
        if prefix + name != dep:
            subprocess.check_call(["install_name_tool", "-change", dep, prefix + name, path], stderr=subprocess.DEVNULL)
for t in os.listdir(bin_): rewrite(os.path.join(bin_, t), os.path.join(cellar, "bin"), "@loader_path/../../../../libs/")
for m in os.listdir(lib): rewrite(os.path.join(lib, m), os.path.join(cellar, "lib/postgresql"), "@loader_path/../../libs/")
PY
# The hardened runtime (library validation) only lets binaries load libraries with the same Team ID, which an ad hoc
# development signature does not have: use it only with a real identity.
RUNTIME=(); [ "${CODE_SIGN_IDENTITY:--}" != "-" ] && RUNTIME=(--options runtime)
find "$DEST" \( -name "*.dylib" -o -path "*/bin/*" \) -type f -exec codesign --force --sign "${CODE_SIGN_IDENTITY:--}" ${RUNTIME[@]+"${RUNTIME[@]}"} {} \;
echo "$WANT" > "$STAMP"
