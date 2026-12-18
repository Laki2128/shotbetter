#!/usr/bin/env bash
#
# Build Shotbetter using the self-contained legacy toolchain in
# ../shotbetter-buildenv (Vala 0.56, libgee 0.6, GConf 3.2 and the old
# development headers).  Override SHOTBETTER_BUILDENV to use another location.
#
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PREFIX="${PREFIX:-/usr/local}"

. "$ROOT/buildenv.sh"
shotbetter_setup_buildenv "$ROOT" || exit 1
SYSROOT="$SHOTBETTER_SYSROOT"

# Build the application and generate its plugin SDK by default.  Pass an
# explicit make target (for example "clean" or "shotbetter") when only that is
# wanted.
target="${1:-all}"
shift || true

# "test" is a convenience alias for the unit-test target.
if [ "$target" = "test" ]; then
    target=check
fi

make -C "$ROOT" "$target" -j"$(nproc)" \
    VALAC="$VALAC" \
    CFLAGS="$CFLAGS" \
    LDFLAGS="$LDFLAGS" \
    PREFIX="$PREFIX" \
    "$@"

# Make the binary runnable from the source tree as well as from /usr.
if [ -x "$ROOT/shotbetter" ]; then
    mkdir -p "$ROOT/lib/shotbetter"
    cp -L "$SYSROOT/lib/libgee.so.2" "$ROOT/lib/shotbetter/libgee.so.2"
fi
