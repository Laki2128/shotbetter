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
# Offline-friendly builder/installer for Shotbetter.
#
# Run this from the extracted offline bundle.  It installs the build
# dependencies with the system package manager, extracts the bundled source
# and legacy toolchain, builds on this machine (so glibc and library versions
# match), and installs the result.
#
# Usage:
#   ./install.sh                 # install for the current user in ~/.local
#   ./install.sh --system        # install system-wide in /usr (needs sudo)
#   ./install.sh --prefix DIR    # install under DIR
#   ./install.sh --skip-deps     # dependencies are already installed
#   ./install.sh -y              # don't ask the package manager for confirmation
#
set -euo pipefail

BUNDLE_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=/dev/null
. "$BUNDLE_DIR/bundle.env"

MODE=user
PREFIX="${PREFIX:-$HOME/.local}"
SKIP_DEPS=0
ASSUME_YES=""

usage() {
    sed -n '2,18p' "$0" | sed 's/^# \{0,1\}//'
}

while [ "$#" -gt 0 ]; do
    case "$1" in
        --system)
            MODE=system
            PREFIX=/usr
            ;;
        --prefix)
            [ "$#" -ge 2 ] || { echo "error: --prefix needs a directory" >&2; exit 2; }
            PREFIX="$2"
            shift
            ;;
        --skip-deps)
            SKIP_DEPS=1
            ;;
        -y|--yes)
            ASSUME_YES="-y"
            ;;
        -h|--help)
            usage
            exit 0
            ;;
        *)
            echo "error: unknown option '$1'" >&2
            usage >&2
            exit 2
            ;;
    esac
    shift
done

RUN_AS_ROOT=()
if [ "$(id -u)" -ne 0 ]; then
    if command -v sudo >/dev/null 2>&1; then
        RUN_AS_ROOT=(sudo)
    elif [ "$MODE" = system ] || [ "$SKIP_DEPS" -eq 0 ]; then
        echo "error: this needs root or sudo" >&2
        exit 1
    fi
fi

run_root() {
    "${RUN_AS_ROOT[@]}" "$@"
}

ARCH="$(uname -m)"
if [ "$ARCH" != "$BUNDLE_ARCH" ]; then
    echo "error: this bundle contains an $BUNDLE_ARCH build environment, but this" >&2
    echo "       machine is $ARCH.  Build from source with a matching toolchain." >&2
    exit 1
fi

install_deps() {
    if [ "$SKIP_DEPS" -eq 1 ]; then
        return
    fi

    echo "Installing build dependencies ..."
    if command -v apt-get >/dev/null 2>&1; then
        run_root apt-get update
        run_root apt-get install $ASSUME_YES \
            build-essential pkg-config libgtk2.0-dev libglib2.0-dev \
            libgstreamer1.0-dev libgstreamer-plugins-base1.0-dev libgexiv2-dev \
            libsqlite3-dev libexif-dev libxml2-dev libgudev-1.0-dev \
            libgphoto2-dev libraw-dev libcairo2-dev libcairo-gobject2 \
            libjson-glib-dev
    elif command -v dnf >/dev/null 2>&1; then
        run_root dnf install $ASSUME_YES \
            gcc make pkgconf gtk2-devel glib2-devel gstreamer1-devel \
            gstreamer1-plugins-base-devel libgexiv2-devel sqlite-devel \
            libexif-devel libxml2-devel libgudev-devel libgphoto2-devel \
            LibRaw-devel cairo-devel cairo-gobject-devel json-glib-devel
    elif command -v pacman >/dev/null 2>&1; then
        run_root pacman -S --needed $ASSUME_YES \
            base-devel pkgconf gtk2 glib2 gstreamer gst-plugins-base gexiv2 \
            sqlite libexif libxml2 libgudev libgphoto2 libraw cairo json-glib
    elif command -v zypper >/dev/null 2>&1; then
        run_root zypper install $ASSUME_YES \
            gcc make pkg-config gtk2-devel glib2-devel gstreamer1-devel \
            gstreamer1-plugins-base-devel gexiv2-devel sqlite3-devel \
            libexif-devel libxml2-devel libgudev-devel libgphoto2-devel \
            libraw-devel cairo-devel cairo-gobject-devel json-glib-devel
    else
        echo "error: unknown package manager. Install the dependencies listed in" >&2
        echo "       BUILDING.md, then rerun with --skip-deps." >&2
        exit 1
    fi
}

install_deps

BUILD_ROOT="${SHOTBETTER_BUILD_ROOT:-$HOME/.local/src}"
SOURCE_DIR="$BUILD_ROOT/shotbetter-$BUNDLE_VERSION"
ENV_DIR="$BUILD_ROOT/shotbetter-buildenv"
mkdir -p "$BUILD_ROOT"

echo "Extracting source and toolchain to $BUILD_ROOT ..."
rm -rf "$SOURCE_DIR" "$ENV_DIR"
tar -xzf "$BUNDLE_DIR/shotbetter-$BUNDLE_VERSION-source.tar.gz" -C "$BUILD_ROOT"
tar -xJf "$BUNDLE_DIR/shotbetter-$BUNDLE_VERSION-buildenv-$BUNDLE_ARCH.tar.xz" \
    -C "$BUILD_ROOT"

echo "Building for prefix $PREFIX (this takes a few minutes) ..."
(
    cd "$SOURCE_DIR"
    PREFIX="$PREFIX" ./build.sh all
)

echo "Installing to $PREFIX ..."
if [ "$MODE" = system ]; then
    run_root make -C "$SOURCE_DIR" install PREFIX="$PREFIX" \
        DISABLE_ICON_UPDATE=1 DISABLE_DESKTOP_UPDATE=1
    run_root install -Dm755 "$ENV_DIR/sysroot/lib/libgee.so.2" \
        "$PREFIX/lib/shotbetter/libgee.so.2"
    if command -v update-desktop-database >/dev/null 2>&1; then
        run_root update-desktop-database -q "$PREFIX/share/applications" || true
    fi
    if command -v gtk-update-icon-cache >/dev/null 2>&1; then
        run_root gtk-update-icon-cache -q -t -f "$PREFIX/share/icons/hicolor" || true
    fi
else
    make -C "$SOURCE_DIR" install PREFIX="$PREFIX" \
        DISABLE_ICON_UPDATE=1 DISABLE_DESKTOP_UPDATE=1
    install -Dm755 "$ENV_DIR/sysroot/lib/libgee.so.2" \
        "$PREFIX/lib/shotbetter/libgee.so.2"
    if command -v update-desktop-database >/dev/null 2>&1; then
        update-desktop-database -q "$PREFIX/share/applications" || true
    fi
    if command -v gtk-update-icon-cache >/dev/null 2>&1; then
        gtk-update-icon-cache -q -t -f "$PREFIX/share/icons/hicolor" || true
    fi
fi

echo
echo "Installed Shotbetter $BUNDLE_VERSION to $PREFIX"
echo "Run it with: $PREFIX/bin/shotbetter"
if [ "$PREFIX" = "$HOME/.local" ]; then
    case ":$PATH:" in
        *":$HOME/.local/bin:"*) ;;
        *)
            echo
            echo "Note: $HOME/.local/bin is not on your PATH.  Add this to your shell profile:"
            echo "  export PATH=\"\$HOME/.local/bin:\$PATH\""
            ;;
    esac
fi
