#!/usr/bin/env bash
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

if pgrep -x shotbetter >/dev/null 2>&1; then
    echo "error: Shotbetter is running. Close it before updating." >&2
    exit 1
fi

needs_build() {
    [ ! -x "$ROOT/shotbetter" ] && return 0

    [ -n "$(find "$ROOT/src" "$ROOT/ui" -type f \
        \( -name '*.vala' -o -name '*.ui' -o -name '*.glade' -o -name '*.mk' \) \
        -newer "$ROOT/shotbetter" -print -quit 2>/dev/null)" ] \
        || [ "$ROOT/Makefile" -nt "$ROOT/shotbetter" ]
}

if [ "$FORCE_BUILD" -eq 1 ] || needs_build; then
    echo "Building Shotbetter..."
    "$ROOT/build.sh"
fi

if [ ! -x "$ROOT/shotbetter" ]; then
    echo "error: build did not produce $ROOT/shotbetter" >&2
    exit 1
fi

SUDO=""
if [ "$(id -u)" -ne 0 ]; then
    SUDO="sudo"
fi

echo "Installing to /usr..."
$SUDO make -C "$ROOT" install PREFIX=/usr DISABLE_PLUGINS_INSTALL=1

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

    if [ -f "$ROOT/lib/shotbetter/libgee.so.2" ]; then
        install -Dm755 "$ROOT/lib/shotbetter/libgee.so.2" \
            "$HOME/.local/lib/shotbetter/libgee.so.2"
    fi
fi

echo
echo "Installed: $(command -v shotbetter)"
echo "Version:   $(shotbetter --version 2>/dev/null | tail -n 1)"
