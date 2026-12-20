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
# Build a fully self-contained runtime bundle: the application, the plugins,
# the GTK2/GStreamer/GdkPixbuf runtime, the loaders and a private glibc.
# The result runs on older distributions without installing packages or
# compiling anything.
#
# Build the staged install first with ./packaging/build-packages.sh.
#
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
DIST="$ROOT/dist"
STAGE="$DIST/stage/usr"
VERSION="${SHOTBETTER_VERSION:-$(sed -n 's/^VERSION *[?:]*= *//p' "$ROOT/Makefile" | head -1)}"
ARCH="$(uname -m)"
BUNDLE="$DIST/portable-runtime/shotbetter-$VERSION"

if [ ! -x "$STAGE/bin/shotbetter" ] || [ ! -d "$STAGE/share/shotbetter" ]; then
    echo "error: staged install missing. Run ./packaging/build-packages.sh first." >&2
    exit 1
fi

rm -rf "$DIST/portable-runtime"
mkdir -p "$BUNDLE"/bin \
    "$BUNDLE"/lib/shotbetter \
    "$BUNDLE"/lib/gdk-pixbuf-2.0/2.10.0/loaders \
    "$BUNDLE"/lib/gstreamer-1.0 \
    "$BUNDLE"/lib/gtk-2.0/2.10.0/engines \
    "$BUNDLE"/libexec \
    "$BUNDLE"/share

cp "$STAGE/bin/shotbetter" "$BUNDLE/bin/"
cp -a "$STAGE/lib/shotbetter/." "$BUNDLE/lib/shotbetter/"
cp -a "$STAGE/share/." "$BUNDLE/share/"

# Translations: the program checks a locale-langpack directory next to the
# executable and the launcher, so provide both layouts.
if [ -d "$STAGE/share/locale" ]; then
    mkdir -p "$BUNDLE/locale-langpack" "$BUNDLE/bin/locale-langpack"
    cp -a "$STAGE/share/locale/." "$BUNDLE/locale-langpack/"
    cp -a "$STAGE/share/locale/." "$BUNDLE/bin/locale-langpack/"
fi

if [ -x "$STAGE/bin/shotbetter-video-thumbnailer" ]; then
    cp "$STAGE/bin/shotbetter-video-thumbnailer" \
        "$BUNDLE/bin/shotbetter-video-thumbnailer.real"
fi

# GdkPixbuf loaders (JPEG, PNG, TIFF, WebP, AVIF, HEIF, JPEG XL, ...).
GDK_MODULEDIR="$(pkg-config --variable=gdk_pixbuf_moduledir gdk-pixbuf-2.0)"
GDK_BINARYDIR="$(pkg-config --variable=gdk_pixbuf_binarydir gdk-pixbuf-2.0)"
cp "$GDK_MODULEDIR"/*.so "$BUNDLE/lib/gdk-pixbuf-2.0/2.10.0/loaders/"
cp "$(dirname "$GDK_BINARYDIR")/gdk-pixbuf-query-loaders" "$BUNDLE/libexec/"

# GTK2 theme engines (so the bundled GTK can draw a normal theme).
GTK_LIBDIR="$(pkg-config --variable=libdir gtk+-2.0)"
cp "$GTK_LIBDIR"/gtk-2.0/2.10.0/engines/*.so \
    "$BUNDLE/lib/gtk-2.0/2.10.0/engines/" 2>/dev/null || true

# GStreamer plugins for video playback and thumbnails.  A curated set keeps
# the bundle smaller; unknown formats still report as unsupported.
GST_PLUGINDIR="$(pkg-config --variable=pluginsdir gstreamer-1.0)"
for plugin in \
    libgstapp libgstaudioconvert libgstaudioparsers libgstaudioresample \
    libgstautodetect libgstcoreelements libgstid3demux libgstisomp4 \
    libgstlibav libgstmatroska libgstogg libgstopus libgstopusparse \
    libgstplayback libgsttheora libgsttypefindfunctions \
    libgstvideoconvertscale libgstvideoparsersbad libgstvideorate \
    libgstvolume libgstvorbis libgstvpx libgstxvimagesink \
    libgstalsa libgstpulseaudio; do
    [ -f "$GST_PLUGINDIR/$plugin.so" ] || continue
    cp "$GST_PLUGINDIR/$plugin.so" "$BUNDLE/lib/gstreamer-1.0/"
done

GST_SCANNER="$(dirname "$GST_PLUGINDIR")/gstreamer1.0/gstreamer-1.0/gst-plugin-scanner"
if [ -x "$GST_SCANNER" ]; then
    cp "$GST_SCANNER" "$BUNDLE/libexec/gst-plugin-scanner.real"
fi

# Camera drivers.  libgphoto2 loads these at runtime from CAMLIBS/IOLIBS.
for dir in /usr/lib/x86_64-linux-gnu/libgphoto2/* \
           /usr/lib/x86_64-linux-gnu/libgphoto2_port/*; do
    [ -d "$dir" ] || continue
    parent="$BUNDLE/lib/$(basename "$(dirname "$dir")")"
    mkdir -p "$parent"
    cp -a "$dir" "$parent/"
done

# Collect every shared library the bundled ELF files need.  Libraries already
# inside the bundle (libgee and the app plugins) are skipped.
LIBDIR="$BUNDLE/lib"
declare -A seen=()
queue=()
add_elf() {
    if [ -f "$1" ]; then
        queue+=("$1")
    fi
}

add_elf "$BUNDLE/bin/shotbetter"
add_elf "$BUNDLE/bin/shotbetter-video-thumbnailer.real"
for file in "$BUNDLE"/lib/gdk-pixbuf-2.0/2.10.0/loaders/*.so \
            "$BUNDLE"/lib/gtk-2.0/2.10.0/engines/*.so \
            "$BUNDLE"/lib/gstreamer-1.0/*.so \
            "$BUNDLE"/lib/libgphoto2/*/*.so \
            "$BUNDLE"/lib/libgphoto2_port/*/*.so \
            "$BUNDLE"/libexec/*; do
    add_elf "$file"
done

while [ "${#queue[@]}" -gt 0 ]; do
    elf="${queue[0]}"
    queue=("${queue[@]:1}")
    while read -r soname path; do
        [ -n "$path" ] || continue
        case "$soname" in
            ld-linux*) continue ;;
        esac
        case "$path" in
            "$BUNDLE"/*) continue ;;
        esac
        [ -n "${seen[$soname]:-}" ] && continue
        seen[$soname]=1
        cp -L "$path" "$LIBDIR/$soname"
        queue+=("$LIBDIR/$soname")
    done < <(ldd "$elf" 2>/dev/null | awk '/=> \// { print $1, $3 }')
done

# Private glibc: the dynamic loader plus NSS modules and gconv data.
cp -L /lib64/ld-linux-x86-64.so.2 "$LIBDIR/ld-linux-x86-64.so.2"
cp -a /usr/lib/x86_64-linux-gnu/gconv "$LIBDIR/gconv" 2>/dev/null || true

# NSS is dlopen'ed by glibc.  Files and DNS cover local users/homes and
# hostname lookups; keep the set small so it has no extra service deps.
queue=()
for nss in /lib/x86_64-linux-gnu/libnss_files.so.2            /lib/x86_64-linux-gnu/libnss_dns.so.2; do
    [ -f "$nss" ] || continue
    cp -L "$nss" "$LIBDIR/$(basename "$nss")"
    queue+=("$LIBDIR/$(basename "$nss")")
done

while [ "${#queue[@]}" -gt 0 ]; do
    nss="${queue[0]}"
    queue=("${queue[@]:1}")
    while read -r soname path; do
        [ -n "$path" ] || continue
        case "$soname" in ld-linux*) continue ;; esac
        case "$path" in "$BUNDLE"/*) continue ;; esac
        [ -n "${seen[$soname]:-}" ] && continue
        seen[$soname]=1
        cp -L "$path" "$LIBDIR/$soname"
        queue+=("$LIBDIR/$soname")
    done < <(ldd "$nss" 2>/dev/null | awk '/=> \// { print $1, $3 }')
done

# GdkPixbuf cache.  Paths must be absolute, so write a template and let the
# launcher expand @BUNDLE@ into the real extraction directory.
LOADER="$LIBDIR/ld-linux-x86-64.so.2"
if [ -x "$LOADER" ]; then
    if "$LOADER" --library-path "$LIBDIR:$BUNDLE/lib/shotbetter" \
            "$BUNDLE/libexec/gdk-pixbuf-query-loaders" \
            "$BUNDLE"/lib/gdk-pixbuf-2.0/2.10.0/loaders/*.so \
            > "$BUNDLE/lib/gdk-pixbuf-2.0/loaders.cache.in" 2>/dev/null; then
        sed -i "s|$BUNDLE|@BUNDLE@|g" "$BUNDLE/lib/gdk-pixbuf-2.0/loaders.cache.in"
    else
        rm -f "$BUNDLE/lib/gdk-pixbuf-2.0/loaders.cache.in"
    fi
fi

# Launcher at the bundle root; it resolves symlinks so install.sh can link it.
cat > "$BUNDLE/shotbetter" <<'LAUNCHER_EOF'
#!/bin/sh
set -e
SELF="$(readlink -f "$0")"
HERE="$(dirname "$SELF")"
LIB="$HERE/lib"
CACHE="${XDG_CACHE_HOME:-$HOME/.cache}/shotbetter-portable"
if ! mkdir -p "$CACHE" 2>/dev/null; then
    CACHE="/tmp/shotbetter-portable-$(id -u)"
    mkdir -p "$CACHE"
fi

if [ -f "$LIB/gdk-pixbuf-2.0/loaders.cache.in" ]; then
    sed "s|@BUNDLE@|$HERE|g" "$LIB/gdk-pixbuf-2.0/loaders.cache.in" \
        > "$CACHE/gdk-pixbuf-loaders.cache"
    GDK_PIXBUF_MODULE_FILE="$CACHE/gdk-pixbuf-loaders.cache"
    export GDK_PIXBUF_MODULE_FILE
fi

GCONV_PATH="$LIB/gconv"
GST_PLUGIN_PATH_1_0="$LIB/gstreamer-1.0"
GST_PLUGIN_SYSTEM_PATH_1_0="$LIB/gstreamer-1.0"
GST_PLUGIN_SCANNER_1_0="$HERE/libexec/gst-plugin-scanner"
GST_REGISTRY_1_0="$CACHE/gstreamer-registry.bin"
# Do not set GTK_DATA_PREFIX: that would hide /usr/share/themes.  GTK_PATH
# only adds our engine directory, so the system GTK2 theme is still used.
GTK_PATH="$HERE/lib:${GTK_PATH:-}"
# Avoid waiting for an accessibility bus or gvfs daemons that may not exist on
# an older machine; both can make GTK apps look frozen at startup.
NO_AT_BRIDGE=1
GIO_USE_VFS=local
GIO_USE_VOLUME_MONITOR=unix
GIO_USE_FILE_MONITOR=inotify
GTK_IM_MODULE=gtk-im-context-simple
CAMLIBS="$(echo "$LIB"/libgphoto2/*)"
IOLIBS="$(echo "$LIB"/libgphoto2_port/*)"
XDG_DATA_DIRS="$HERE/share:${XDG_DATA_DIRS:-/usr/local/share:/usr/share}"
# Do not export LD_LIBRARY_PATH here: the bundled loader already has
# --library-path, and exporting it would make every child process (browser,
# tesseract, ...) load the bundled GTK/glib.  The wrapper scripts below set it
# only for their own loader invocation.
export GCONV_PATH GST_PLUGIN_PATH_1_0 GST_PLUGIN_SYSTEM_PATH_1_0 \
    GST_PLUGIN_SCANNER_1_0 GST_REGISTRY_1_0 GTK_PATH NO_AT_BRIDGE \
    GIO_USE_VFS GIO_USE_VOLUME_MONITOR GIO_USE_FILE_MONITOR GTK_IM_MODULE \
    CAMLIBS IOLIBS XDG_DATA_DIRS

exec "$LIB/ld-linux-x86-64.so.2" \
    --library-path "$LIB:$HERE/lib/shotbetter" \
    "$HERE/bin/shotbetter" "$@"
LAUNCHER_EOF
chmod +x "$BUNDLE/shotbetter"

cat > "$BUNDLE/bin/shotbetter-video-thumbnailer" <<'THUMB_EOF'
#!/bin/sh
set -e
SELF="$(readlink -f "$0")"
HERE="$(dirname "$(dirname "$SELF")")"
LIB="$HERE/lib"
LD_LIBRARY_PATH="$LIB:$HERE/lib/shotbetter${LD_LIBRARY_PATH:+:$LD_LIBRARY_PATH}"
export LD_LIBRARY_PATH
exec "$LIB/ld-linux-x86-64.so.2" \
    --library-path "$LIB:$HERE/lib/shotbetter" \
    "$HERE/bin/shotbetter-video-thumbnailer.real" "$@"
THUMB_EOF
chmod +x "$BUNDLE/bin/shotbetter-video-thumbnailer"

cat > "$BUNDLE/libexec/gst-plugin-scanner" <<'SCANNER_EOF'
#!/bin/sh
set -e
SELF="$(readlink -f "$0")"
HERE="$(dirname "$(dirname "$SELF")")"
LIB="$HERE/lib"
LD_LIBRARY_PATH="$LIB:$HERE/lib/shotbetter${LD_LIBRARY_PATH:+:$LD_LIBRARY_PATH}"
export LD_LIBRARY_PATH
exec "$LIB/ld-linux-x86-64.so.2" \
    --library-path "$LIB:$HERE/lib/shotbetter" \
    "$HERE/libexec/gst-plugin-scanner.real" "$@"
SCANNER_EOF
chmod +x "$BUNDLE/libexec/gst-plugin-scanner"

cat > "$BUNDLE/install.sh" <<'INSTALL_EOF'
#!/bin/sh
set -e
SELF="$(readlink -f "$0")"
HERE="$(dirname "$SELF")"
PREFIX="${1:-$HOME/.local}"

mkdir -p "$PREFIX/bin"
ln -sf "$HERE/shotbetter" "$PREFIX/bin/shotbetter"

if [ -f "$HERE/share/applications/shotbetter.desktop" ]; then
    mkdir -p "$PREFIX/share/applications"
    sed -e "s|^Exec=.*|Exec=$HERE/shotbetter|" \
        -e "s|^Icon=.*|Icon=$HERE/share/icons/hicolor/scalable/apps/shotbetter.svg|" \
        "$HERE/share/applications/shotbetter.desktop" \
        > "$PREFIX/share/applications/shotbetter.desktop"
fi

echo "Linked $PREFIX/bin/shotbetter -> $HERE/shotbetter"
case ":$PATH:" in
    *":$PREFIX/bin:"*) ;;
    *) echo "Add $PREFIX/bin to your PATH to run 'shotbetter'." ;;
esac
INSTALL_EOF
chmod +x "$BUNDLE/install.sh"

cat > "$BUNDLE/README.txt" <<'README_EOF'
Shotbetter portable runtime bundle

This bundle contains the application, its plugins, GTK2, GdkPixbuf loaders,
GStreamer plugins and a private glibc, so it does not install packages or
compile anything on this machine.

Run it directly:
    ./shotbetter

Or link it into ~/.local/bin:
    ./install.sh
    ./install.sh /usr/local        # system-wide prefix

Your photo library is still kept in ~/.shotbetter (override with --datadir).
README_EOF

TARBALL="$DIST/shotbetter-$VERSION-portable-runtime-$ARCH.tar.gz"
tar -C "$DIST/portable-runtime" -czf "$TARBALL" "shotbetter-$VERSION"

echo "Wrote $BUNDLE"
BUNDLE_SIZE="$(du -sh "$BUNDLE" | cut -f1)"
echo "Uncompressed size: $BUNDLE_SIZE"
ls -lh "$TARBALL"
