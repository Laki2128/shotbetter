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
# Build an AppImage from the portable runtime bundle.  The bundle already
# contains the application, its plugins and every runtime library, so the
# AppImage is just an AppDir plus the AppImage runtime.
#
# Build the staged install first with ./packaging/build-packages.sh.  Set
# APPIMAGETOOL to the appimagetool binary when it is not in PATH; get it from
# https://github.com/AppImage/appimagetool/releases (continuous).
#
# Usage: ./packaging/make-appimage.sh
#
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
DIST="$ROOT/dist"
VERSION="${SHOTBETTER_VERSION:-$(sed -n 's/^VERSION *[?:]*= *//p' "$ROOT/Makefile" | head -1)}"
ARCH="$(uname -m)"
BUNDLE="$DIST/portable-runtime/shotbetter-$VERSION"
APPDIR="$DIST/appimage/shotbetter.AppDir"
OUT="$DIST/shotbetter-$VERSION-$ARCH.AppImage"

if [ ! -x "$BUNDLE/shotbetter" ]; then
    echo "error: portable runtime bundle missing at $BUNDLE" >&2
    echo "Run ./packaging/build-packages.sh first." >&2
    exit 1
fi

APPIMAGETOOL="${APPIMAGETOOL:-$(command -v appimagetool || true)}"
if [ -z "$APPIMAGETOOL" ] || [ ! -x "$APPIMAGETOOL" ]; then
    echo "error: appimagetool not found." >&2
    echo "Download it with:" >&2
    echo "  curl -L -o appimagetool \\" >&2
    echo "    https://github.com/AppImage/appimagetool/releases/download/continuous/appimagetool-x86_64.AppImage" >&2
    echo "  chmod +x appimagetool" >&2
    echo "then re-run with APPIMAGETOOL=/path/to/appimagetool." >&2
    exit 1
fi

echo "==> Staging AppDir"
rm -rf "$APPDIR"
mkdir -p "$APPDIR"
cp -a "$BUNDLE/." "$APPDIR/"

# The AppDir root must carry the desktop entry and icon under the names the
# AppImage specification expects.  .DirIcon must be a PNG so file managers can
# render it without an SVG loader.
cp "$BUNDLE/share/applications/shotbetter.desktop" "$APPDIR/shotbetter.desktop"
cp "$BUNDLE/share/icons/hicolor/scalable/apps/shotbetter.svg" "$APPDIR/shotbetter.svg"
ICON_SRC="$APPDIR/shotbetter.svg"
if command -v rsvg-convert >/dev/null 2>&1; then
    rsvg-convert -w 256 -h 256 "$ICON_SRC" -o "$APPDIR/shotbetter.png"
elif command -v magick >/dev/null 2>&1; then
    magick -background none "$ICON_SRC" -resize 256x256 -depth 8 \
        "$APPDIR/shotbetter.png"
elif command -v convert >/dev/null 2>&1; then
    convert -background none "$ICON_SRC" -resize 256x256 -depth 8 \
        "$APPDIR/shotbetter.png"
else
    echo "warning: no SVG to PNG converter found; .DirIcon will be SVG" >&2
fi
if [ -f "$APPDIR/shotbetter.png" ]; then
    ln -sf shotbetter.png "$APPDIR/.DirIcon"
else
    ln -sf shotbetter.svg "$APPDIR/.DirIcon"
fi

cat > "$APPDIR/AppRun" <<'APPRUN_EOF'
#!/bin/sh
# Resolve the mount directory from our own path so this also works when the
# AppDir is run directly (extracted) instead of through the AppImage runtime.
HERE="$(dirname "$(readlink -f "$0")")"
exec "$HERE/shotbetter" "$@"
APPRUN_EOF
chmod +x "$APPDIR/AppRun"

echo "==> Building $OUT"
export ARCH="x86_64"
# appimagetool is itself an AppImage and needs FUSE to run; extraction works
# everywhere, including containers and CI runners without /dev/fuse.
export APPIMAGE_EXTRACT_AND_RUN=1
runtime_args=()
if [ -n "${APPIMAGE_RUNTIME_FILE:-}" ]; then
    runtime_args=(--runtime-file "$APPIMAGE_RUNTIME_FILE")
fi
rm -f "$OUT"
"$APPIMAGETOOL" --no-appstream "${runtime_args[@]}" "$APPDIR" "$OUT" >/dev/null

echo "Wrote $OUT"
ls -lh "$OUT"
