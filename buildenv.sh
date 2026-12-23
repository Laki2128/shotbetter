#!/usr/bin/env bash
# SPDX-License-Identifier: GPL-3.0-or-later
# This program is free software: you can redistribute it and/or modify
# it under the terms of the GNU General Public License as published by
# the Free Software Foundation, either version 3 of the License, or
# (at your option) any later version.
#
# This program is distributed in the hope that it will be useful,
# but WITHOUT ANY WARRANTY; without even the implied warranty of
# MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE.  See the
# GNU General Public License for more details.
#
# You should have received a copy of the GNU General Public License
# along with this program.  If not, see <https://www.gnu.org/licenses/>.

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
        echo "Download shotbetter-buildenv-debian13-x86_64.tar.xz from the buildenv-v1" >&2
        echo "release and extract it next to this checkout, or set SHOTBETTER_BUILDENV" >&2
        echo "to an existing environment." >&2
        echo "See 'Build environment setup' in BUILDING.md for the exact commands." >&2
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
