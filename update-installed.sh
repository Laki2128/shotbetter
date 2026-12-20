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
# Update the Shotbetter copy installed on this machine from the current build.
#
# Usage:
#   ./update-installed.sh          # use the current build, rebuilding if stale
#   ./update-installed.sh --build  # force a rebuild first
#
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
FORCE_BUILD=0

for arg in "$@"; do
    case "$arg" in
        --build)
            FORCE_BUILD=1
            ;;
        -h|--help)
            sed -n '2,8p' "$0"
            exit 0
            ;;
        *)
            echo "error: unknown option '$arg'" >&2
            exit 2
            ;;
    esac
done

# Only instances owned by the invoking user (or by root) block the update.
# An instance running in another user's session holds the old executable open
# on Linux and cannot be closed from here, so warn about it instead of failing.
CURRENT_UID="$(id -u)"
if [ "$CURRENT_UID" -eq 0 ] && [ -n "${SUDO_USER:-}" ]; then
    CURRENT_UID="$(id -u "$SUDO_USER")"
fi

BLOCKING=0
OTHER_INSTANCES=""
for pid in $(pgrep -x shotbetter 2>/dev/null || true); do
    owner_uid="$(stat -c %u "/proc/$pid" 2>/dev/null || echo "$CURRENT_UID")"
    if [ "$owner_uid" = "$CURRENT_UID" ] || [ "$CURRENT_UID" -eq 0 ]; then
        BLOCKING=1
    else
        owner="$(stat -c %U "/proc/$pid" 2>/dev/null || echo "uid $owner_uid")"
        OTHER_INSTANCES="$OTHER_INSTANCES $owner (pid $pid)"
    fi
done

if [ "$BLOCKING" -eq 1 ]; then
    echo "error: Shotbetter is running. Close it before updating." >&2
    exit 1
fi

if [ -n "$OTHER_INSTANCES" ]; then
    echo "warning: Shotbetter is running for another user:$OTHER_INSTANCES" >&2
    echo "         Continuing; that instance keeps the old binary until restarted." >&2
fi

needs_build() {
    local vapi="$ROOT/sdk/shotbetter-plugin-dev-1.0.vapi"

    [ ! -x "$ROOT/shotbetter" ] && return 0

    [ -n "$(find "$ROOT/src" "$ROOT/ui" -type f \
        \( -name '*.vala' -o -name '*.ui' -o -name '*.glade' -o -name '*.mk' \) \
        -newer "$ROOT/shotbetter" -print -quit 2>/dev/null)" ] \
        || [ "$ROOT/Makefile" -nt "$ROOT/shotbetter" ] && return 0

    # The plugin SDK is built by `make all` and is a prerequisite of
    # `make install`, so a stale SDK would be rebuilt during the root install
    # step.  Treat it as part of the build when checking freshness.
    [ ! -f "$vapi" ] && return 0
    [ -n "$(find "$ROOT/src/plugins" -type f \
        \( -name '*.vala' -o -name '*.mk' \) -newer "$vapi" -print -quit 2>/dev/null)" ] \
        && return 0
    [ "$ROOT/Makefile" -nt "$vapi" ] && return 0

    return 1
}

if [ "$FORCE_BUILD" -eq 1 ] || needs_build; then
    echo "Building Shotbetter..."
    "$ROOT/build.sh" all
fi

if [ ! -x "$ROOT/shotbetter" ]; then
    echo "error: build did not produce $ROOT/shotbetter" >&2
    exit 1
fi

SUDO=""
if [ "$(id -u)" -ne 0 ]; then
    SUDO="sudo"
fi

# `make install` can still rebuild the plugin SDK when a generated file is
# older than its sources.  Give it the same legacy toolchain environment as
# build.sh so the rebuild finds valac instead of a system compiler.
. "$ROOT/buildenv.sh"
shotbetter_setup_buildenv "$ROOT" || exit 1

echo "Installing to /usr..."
$SUDO env PATH="$PATH" PKG_CONFIG_PATH="${PKG_CONFIG_PATH:-}" \
    CFLAGS="$CFLAGS" LDFLAGS="$LDFLAGS" \
    make -C "$ROOT" install PREFIX=/usr VALAC="$VALAC"

# The old libgee ABI is shipped privately next to the binary.
if [ -f "$ROOT/lib/shotbetter/libgee.so.2" ]; then
    $SUDO install -Dm755 "$ROOT/lib/shotbetter/libgee.so.2" \
        /usr/lib/shotbetter/libgee.so.2
fi

# Keep a pre-existing user-local installation in sync as well.  Otherwise
# ~/.local/bin/shotbetter would shadow /usr/bin/shotbetter with old code.
if [ -x "$HOME/.local/bin/shotbetter" ]; then
    echo "Updating user-local copy in $HOME/.local..."
    install -Dm755 "$ROOT/shotbetter" "$HOME/.local/bin/shotbetter"

    if [ -x "$ROOT/thumbnailer/shotbetter-video-thumbnailer" ]; then
        install -Dm755 "$ROOT/thumbnailer/shotbetter-video-thumbnailer" \
            "$HOME/.local/bin/shotbetter-video-thumbnailer"
    fi

    mkdir -p "$HOME/.local/share/shotbetter"
    rm -rf "$HOME/.local/share/shotbetter/ui" "$HOME/.local/share/shotbetter/icons"
    cp -a "$ROOT/ui" "$HOME/.local/share/shotbetter/ui"
    cp -a "$ROOT/icons" "$HOME/.local/share/shotbetter/icons"

    # Plugins now come from the in-application store and live in the user
    # plugin directory.  Remove old system-style bundled copies from a
    # previous install so they cannot shadow store versions.
    rm -rf "$HOME/.local/lib/shotbetter/plugins/builtin"

    if [ -f "$ROOT/lib/shotbetter/libgee.so.2" ]; then
        install -Dm755 "$ROOT/lib/shotbetter/libgee.so.2" \
            "$HOME/.local/lib/shotbetter/libgee.so.2"
    fi
fi

echo
echo "Installed: $(command -v shotbetter)"
echo "Version:   $(shotbetter --version 2>/dev/null | tail -n 1)"
