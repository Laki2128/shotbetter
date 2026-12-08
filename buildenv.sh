#!/usr/bin/env bash
#
# Shared legacy toolchain setup for build.sh and update-installed.sh.
#
# Source this file, then call `shotbetter_setup_buildenv <source-root>`.  It
# exports PATH, PKG_CONFIG_PATH, VALAC, CFLAGS and LDFLAGS so both the build
# and a later `make install` find the self-contained Vala compiler instead of
# a missing system one.
#
# Override SHOTBETTER_BUILDENV to use another build environment directory.

shotbetter_setup_buildenv() {
    local root="$1"
    local envdir="${SHOTBETTER_BUILDENV:-$root/../shotbetter-buildenv}"
    local sysroot="$envdir/sysroot"

    if [ ! -x "$envdir/valac" ] || [ ! -d "$sysroot" ]; then
        echo "error: build environment not found at $envdir" >&2
        echo "Set SHOTBETTER_BUILDENV to the directory containing 'valac' and 'sysroot'." >&2
        return 1
    fi

    # The bundled pkg-config wrapper uses the system database first and falls
    # back to the old headers/libs in the build environment when needed.
    export PATH="$envdir:$PATH"
    export PKG_CONFIG_PATH="$sysroot/lib/pkgconfig${PKG_CONFIG_PATH:+:$PKG_CONFIG_PATH}"
    export VALAC="$envdir/valac"

    local legacy_cflags=""
    local legacy_ldflags=""
    if ! PKG_CONFIG_PATH="$sysroot/lib/pkgconfig" /usr/bin/pkg-config --exists libgphoto2 \
            || ! PKG_CONFIG_PATH="$sysroot/lib/pkgconfig" /usr/bin/pkg-config --exists libraw; then
        legacy_cflags="-I$sysroot/usr/include"
        legacy_ldflags="-L$sysroot/usr/lib/x86_64-linux-gnu"
    fi

    export CFLAGS="-O2 -g -pipe -Isrc $legacy_cflags -I$sysroot/include"
    export LDFLAGS="-L$sysroot/lib $legacy_ldflags -lcairo-gobject -Wl,-rpath,'\$\$ORIGIN/lib/shotbetter' -Wl,-rpath,'\$\$ORIGIN/../lib/shotbetter'"
    export SHOTBETTER_SYSROOT="$sysroot"
}
