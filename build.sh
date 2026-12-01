#!/usr/bin/env bash
#
# Build Shotbetter using the self-contained legacy toolchain in
# ../shotbetter-buildenv (Vala 0.56, libgee 0.6, GConf 3.2 and the old
# development headers).  Override SHOTBETTER_BUILDENV to use another location.
#
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ENVDIR="${SHOTBETTER_BUILDENV:-$ROOT/../shotbetter-buildenv}"
SYSROOT="$ENVDIR/sysroot"
PREFIX="${PREFIX:-/usr/local}"

if [ ! -x "$ENVDIR/valac" ] || [ ! -d "$SYSROOT" ]; then
    echo "error: build environment not found at $ENVDIR" >&2
    echo "Set SHOTBETTER_BUILDENV to the directory containing 'valac' and 'sysroot'." >&2
    exit 1
fi

# The bundled pkg-config wrapper uses the system database first and falls
# back to the old headers/libs in the build environment when needed.
export PATH="$ENVDIR:$PATH"
export PKG_CONFIG_PATH="$SYSROOT/lib/pkgconfig${PKG_CONFIG_PATH:+:$PKG_CONFIG_PATH}"

LEGACY_CFLAGS=""
LEGACY_LDFLAGS=""
if ! PKG_CONFIG_PATH="$SYSROOT/lib/pkgconfig" /usr/bin/pkg-config --exists libgphoto2 \
        || ! PKG_CONFIG_PATH="$SYSROOT/lib/pkgconfig" /usr/bin/pkg-config --exists libraw; then
    LEGACY_CFLAGS="-I$SYSROOT/usr/include"
    LEGACY_LDFLAGS="-L$SYSROOT/usr/lib/x86_64-linux-gnu"
fi

CFLAGS="-O2 -g -pipe -Isrc $LEGACY_CFLAGS -I$SYSROOT/include"
LDFLAGS="-L$SYSROOT/lib $LEGACY_LDFLAGS -lcairo-gobject -Wl,-rpath,'\$\$ORIGIN/lib/shotbetter' -Wl,-rpath,'\$\$ORIGIN/../lib/shotbetter'"

# Build the application and its bundled plugins by default.  Pass an explicit
# make target (for example "clean" or "shotbetter") when only that is wanted.
target="${1:-all}"
shift || true

# "test" is a convenience alias for the unit-test target.
if [ "$target" = "test" ]; then
    target=check
fi

make -C "$ROOT" "$target" -j"$(nproc)" \
    VALAC="$ENVDIR/valac" \
    CFLAGS="$CFLAGS" \
    LDFLAGS="$LDFLAGS" \
    PREFIX="$PREFIX" \
    "$@"

# The face helper is independent of the Vala build.  It is optional and is
# skipped with a clear message when OpenCV is not installed.
if [ "$target" = "all" ]; then
    make -C "$ROOT/faced" all
    make -C "$ROOT/labeld" all
    make -C "$ROOT/ocrd" all
elif [ "$target" = "clean" ] || [ "$target" = "distclean" ]; then
    make -C "$ROOT/faced" clean
    make -C "$ROOT/labeld" clean
    make -C "$ROOT/ocrd" clean
fi

# Make the binary runnable from the source tree as well as from /usr.
if [ -x "$ROOT/shotbetter" ]; then
    mkdir -p "$ROOT/lib/shotbetter"
    cp -L "$SYSROOT/lib/libgee.so.2" "$ROOT/lib/shotbetter/libgee.so.2"
fi
