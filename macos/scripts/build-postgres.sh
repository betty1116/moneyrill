#!/bin/bash
# Builds the PostgreSQL the Mac app carries, from the official source, pinned by version and checksum:
#   macos/scripts/build-postgres.sh        (prints the install folder; a finished build is reused)
# Only system libraries: no ICU (the app uses libc locales), no OpenSSL (Postgres listens on a Unix socket only), no
# readline (psql is only used by the app). Library paths are made relative, so the folder works wherever the app is.
# Output: ~/Library/Caches/Moneyrill/postgres-<version>-<arch> (or $PG_BUILD_DIR). Update by changing VERSION and SHA256
# (from https://ftp.postgresql.org/pub/source/v<version>/postgresql-<version>.tar.bz2.sha256).
set -euo pipefail
VERSION=17.12
SHA256=9cf136a703d8ee2f83465c43be4e9e8e7930c82b0bfba13be7e2537be769ac55
ARCH="${ARCH:-$(uname -m)}"
OUT="${PG_BUILD_DIR:-$HOME/Library/Caches/Moneyrill/postgres-$VERSION-$ARCH}"
if [ -f "$OUT/.built" ] && [ -z "${FORCE:-}" ]; then echo "$OUT"; exit 0; fi

work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT
echo "Downloading PostgreSQL $VERSION..." >&2
curl -fsSL -o "$work/src.tar.bz2" "https://ftp.postgresql.org/pub/source/v$VERSION/postgresql-$VERSION.tar.bz2"
echo "$SHA256  $work/src.tar.bz2" | shasum -a 256 -c - >&2
tar -xjf "$work/src.tar.bz2" -C "$work"
cd "$work/postgresql-$VERSION"

rm -rf "$OUT"
export MACOSX_DEPLOYMENT_TARGET=14.0
echo "Configuring and building ($ARCH)..." >&2
./configure --prefix="$OUT" --without-icu --without-readline --without-openssl --without-lz4 --without-zstd \
  --without-gssapi --without-ldap --without-perl --without-python --without-tcl --disable-nls \
  CFLAGS="-O2 -arch $ARCH" LDFLAGS="-arch $ARCH -Wl,-headerpad_max_install_names" >"$work/configure.log" 2>&1 \
  || { tail -30 "$work/configure.log" >&2; exit 1; }
make -j"$(sysctl -n hw.ncpu)" >"$work/make.log" 2>&1 || { tail -30 "$work/make.log" >&2; exit 1; }
make install >"$work/install.log" 2>&1 || { tail -30 "$work/install.log" >&2; exit 1; }

# Relative library paths: a binary finds libpq next to it, wherever the folder is copied. (With "postgres" in the
# install path, PostgreSQL puts the server's modules straight into lib/, next to libpq.)
fix() { # file, prefix to its lib folder
  otool -L "$1" | tail -n +2 | awk '{print $1}' | while read -r dep; do
    case "$dep" in "$OUT"/lib/*) install_name_tool -change "$dep" "$2/$(basename "$dep")" "$1" ;; esac
  done
}
for f in "$OUT"/bin/*; do fix "$f" "@loader_path/../lib"; done
for f in "$OUT"/lib/*.dylib; do
  [ -L "$f" ] && continue
  install_name_tool -id "@loader_path/$(basename "$f")" "$f"
  fix "$f" "@loader_path"
done

# Nothing may point outside the folder except the system.
bad="$(for f in "$OUT"/bin/* "$OUT"/lib/*.dylib; do [ -L "$f" ] || otool -L "$f" | tail -n +2 | awk '{print $1}'; done | grep -vE '^(/usr/lib/|/System/|@loader_path)' | sort -u || true)"
[ -z "$bad" ] || { echo "Absolute library paths left: $bad" >&2; exit 1; }
"$OUT/bin/postgres" --version >&2
touch "$OUT/.built"
echo "$OUT"
