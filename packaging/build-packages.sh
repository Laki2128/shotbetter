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
# Build the release artifacts:
#   - Debian package
#   - RPM package
#   - portable binary tarball
#   - source tarball
#   - build environment tarball
#
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
ENVDIR="${SHOTBETTER_BUILDENV:-$ROOT/../shotbetter-buildenv}"
SYSROOT="$ENVDIR/sysroot"
DIST="$ROOT/dist"
STAGE="$DIST/stage"
# Release builds set SHOTBETTER_VERSION from the pushed tag.  The application
# version (compiled in by the Makefile) follows VERSION from the environment.
VERSION="${SHOTBETTER_VERSION:-$(sed -n 's/^VERSION *[?:]*= *//p' "$ROOT/Makefile" | head -1)}"
RELEASE="${SHOTBETTER_RELEASE:-1}"
export VERSION
ARCH="$(uname -m)"
DEB_ARCH="$(dpkg --print-architecture 2>/dev/null || echo "$ARCH")"
MAINTAINER="laki <mail@lakiweb.net>"
HOMEPAGE="https://github.com/Laki2128/shotbetter"

say() {
    printf '\n==> %s\n' "$*"
}

require_buildenv() {
    if [ ! -x "$ENVDIR/valac" ] || [ ! -d "$SYSROOT" ]; then
        echo "error: build environment missing at $ENVDIR" >&2
        exit 1
    fi
}

require_buildenv

say "Building Shotbetter $VERSION"
PREFIX=/usr "$ROOT/build.sh" clean >/dev/null
PREFIX=/usr "$ROOT/build.sh"

say "Staging installation"
rm -rf "$DIST"
mkdir -p "$STAGE"
make -C "$ROOT" install \
    DESTDIR="$STAGE" \
    PREFIX=/usr \
    DISABLE_ICON_UPDATE=1 \
    DISABLE_DESKTOP_UPDATE=1 \
    >/dev/null

# The old libgee 0.6 ABI is not available on current distributions.  Ship it
# privately; both binaries have an $ORIGIN/../lib/shotbetter runpath.
mkdir -p "$STAGE/usr/lib/shotbetter"
cp -L "$SYSROOT/lib/libgee.so.2" "$STAGE/usr/lib/shotbetter/libgee.so.2"
chmod 755 "$STAGE/usr/lib/shotbetter/libgee.so.2"

# Documentation
mkdir -p "$STAGE/usr/share/doc/shotbetter"
cp "$ROOT/README.md" "$ROOT/BUILDING.md" "$ROOT/NOTICE" "$ROOT/COPYING" \
    "$ROOT/COPYING.CC-BY-SA-3.0" "$STAGE/usr/share/doc/shotbetter/"

strip_binaries() {
    for file in "$STAGE/usr/bin/shotbetter" \
                "$STAGE/usr/bin/shotbetter-video-thumbnailer" \
                "$STAGE/usr/lib/shotbetter/libgee.so.2"; do
        [ -e "$file" ] || continue
        strip --strip-unneeded "$file" 2>/dev/null || true
    done
}
strip_binaries

installed_size="$(du -sk "$STAGE/usr" | cut -f1)"

# Debian package names move between releases (the t64 transition renamed many
# of them).  Ask dpkg which package owns each library the binaries link, so a
# package built on an older system gets that system's names.
compute_deb_depends() {
    local -a packages=()
    local binary soname path real pkg

    for binary in "$STAGE/usr/bin/shotbetter" \
                  "$STAGE/usr/bin/shotbetter-video-thumbnailer"; do
        [ -e "$binary" ] || continue
        # Ask dpkg about direct NEEDED libraries only; transitive packages
        # come in through their own dependencies and would bloat the list.
        while read -r soname; do
            [ -n "$soname" ] || continue
            path="$(LD_LIBRARY_PATH="$STAGE/usr/lib/shotbetter" \
                ldd "$binary" 2>/dev/null | awk -v s="$soname" '$1==s { print $3 }')"
            [ -n "$path" ] || continue
            real="$(readlink -f "$path" 2>/dev/null)" || continue
            pkg="$(dpkg-query -S "$real" 2>/dev/null | head -1 | cut -d: -f1)"
            [ -n "$pkg" ] || continue
            case "$pkg" in
                libc6|libgcc-s1|libstdc++6)
                    # Essential base packages; apt always has them.
                    ;;
                *)
                    packages+=("$pkg")
                    ;;
            esac
        done < <(readelf -d "$binary" 2>/dev/null \
            | awk '/NEEDED/ { gsub(/\[|\]/, "", $NF); print $NF }')
    done

    if [ "${#packages[@]}" -eq 0 ]; then
        return 1
    fi

    printf '%s\n' "${packages[@]}" | sort -u | paste -sd, - | sed 's/,/, /g'
}

DEB_DEPENDS="$(compute_deb_depends || true)"
if [ -z "$DEB_DEPENDS" ]; then
    DEB_DEPENDS="libgtk2.0-0 | libgtk2.0-0t64, libglib2.0-0 | libglib2.0-0t64, libgdk-pixbuf-2.0-0, libgexiv2-2, libgphoto2-6 | libgphoto2-6t64, libgstreamer1.0-0, libgstreamer-plugins-base1.0-0, libraw23 | libraw23t64, libsqlite3-0, libxml2, libexif12, libsoup-3.0-0"
fi
# The plugin store uses HTTPS through GIO; the TLS backend is a loadable
# module, so it is not visible in the linked binary dependencies.
case ",$DEB_DEPENDS," in
    *,glib-networking,*) ;;
    *) DEB_DEPENDS="$DEB_DEPENDS, glib-networking" ;;
esac
# Local plugin zip bundles are inspected and extracted with Info-ZIP.
case ",$DEB_DEPENDS," in
    *,unzip,*) ;;
    *) DEB_DEPENDS="$DEB_DEPENDS, unzip" ;;
esac

say "Building portable binary tarball"
PORTABLE="$DIST/portable/shotbetter-$VERSION"
mkdir -p "$PORTABLE"
cp -a "$STAGE/usr/bin" "$PORTABLE/bin"
mkdir -p "$PORTABLE/lib"
cp -a "$STAGE/usr/lib/shotbetter" "$PORTABLE/lib/shotbetter"
cp -a "$STAGE/usr/share" "$PORTABLE/share"
cp "$ROOT/README.md" "$ROOT/BUILDING.md" "$ROOT/NOTICE" "$ROOT/COPYING" \
    "$ROOT/COPYING.CC-BY-SA-3.0" "$PORTABLE/"
cat > "$PORTABLE/install.sh" <<'INSTALL_EOF'
#!/bin/sh
# Install this portable copy under a prefix (default: /usr/local).
set -e
HERE=$(cd "$(dirname "$0")" && pwd)
PREFIX=${1:-/usr/local}

install -d "$PREFIX/bin" "$PREFIX/lib/shotbetter" "$PREFIX/share"
install -m 755 "$HERE/bin/shotbetter" "$PREFIX/bin/shotbetter"
install -m 755 "$HERE/bin/shotbetter-video-thumbnailer" \
    "$PREFIX/bin/shotbetter-video-thumbnailer"
cp -a "$HERE/lib/shotbetter/." "$PREFIX/lib/shotbetter/"
cp -a "$HERE/share/." "$PREFIX/share/"

if command -v update-desktop-database >/dev/null 2>&1; then
    update-desktop-database -q "$PREFIX/share/applications" || true
fi
if command -v gtk-update-icon-cache >/dev/null 2>&1; then
    gtk-update-icon-cache -q -t -f "$PREFIX/share/icons/hicolor" || true
fi

echo "Installed Shotbetter to $PREFIX"
echo "Run it with: $PREFIX/bin/shotbetter"
INSTALL_EOF
chmod +x "$PORTABLE/install.sh"
tar -C "$DIST/portable" -czf "$DIST/shotbetter-$VERSION-linux-$ARCH.tar.gz" \
    "shotbetter-$VERSION"

say "Building Debian package"
DEBROOT="$DIST/debroot"
cp -a "$STAGE" "$DEBROOT"
mkdir -p "$DEBROOT/DEBIAN"
cat > "$DEBROOT/DEBIAN/control" <<CONTROL_EOF
Package: shotbetter
Version: $VERSION-$RELEASE
Section: graphics
Priority: optional
Architecture: $DEB_ARCH
Maintainer: $MAINTAINER
Installed-Size: $installed_size
Depends: $DEB_DEPENDS
Recommends: gstreamer1.0-plugins-good, gstreamer1.0-plugins-base, gstreamer1.0-libav, adwaita-icon-theme, tesseract-ocr
Homepage: $HOMEPAGE
Description: GTK2 photo manager for the GNOME desktop
 Shotbetter is a photo manager for the GNOME desktop.  It can import
 photos from disk or a camera, organize them by event and tag, edit
 them, view slideshows, print, and export images.
 .
 This package is a fork of Shotwell 0.10.1 and keeps the GTK2 user
 interface of that release.
CONTROL_EOF

cat > "$DEBROOT/DEBIAN/postinst" <<'POSTINST_EOF'
#!/bin/sh
set -e
if command -v update-desktop-database >/dev/null 2>&1; then
    update-desktop-database -q /usr/share/applications || true
fi
if command -v gtk-update-icon-cache >/dev/null 2>&1; then
    gtk-update-icon-cache -q -t -f /usr/share/icons/hicolor || true
fi
exit 0
POSTINST_EOF
cat > "$DEBROOT/DEBIAN/postrm" <<'POSTRM_EOF'
#!/bin/sh
set -e
if command -v update-desktop-database >/dev/null 2>&1; then
    update-desktop-database -q /usr/share/applications || true
fi
if command -v gtk-update-icon-cache >/dev/null 2>&1; then
    gtk-update-icon-cache -q -t -f /usr/share/icons/hicolor || true
fi
exit 0
POSTRM_EOF
chmod 755 "$DEBROOT/DEBIAN/postinst" "$DEBROOT/DEBIAN/postrm"
dpkg-deb --build --root-owner-group "$DEBROOT" \
    "$DIST/shotbetter_${VERSION}-${RELEASE}_${DEB_ARCH}.deb" >/dev/null
rm -rf "$DEBROOT"

say "Building RPM package"
if [ -x "$SYSROOT/usr/bin/rpmbuild" ]; then
    RPMBUILD="$SYSROOT/usr/bin/rpmbuild"
    export LD_LIBRARY_PATH="$SYSROOT/usr/lib/x86_64-linux-gnu:${LD_LIBRARY_PATH:-}"
    export RPM_CONFIGDIR="$SYSROOT/usr/lib/rpm"
else
    RPMBUILD="$(command -v rpmbuild || true)"
fi

if [ -n "$RPMBUILD" ]; then
    RPMTOP="$DIST/rpmbuild"
    mkdir -p "$RPMTOP"/{BUILD,BUILDROOT,RPMS,SOURCES,SPECS,SRPMS}
    tar -C "$DIST" -czf "$RPMTOP/SOURCES/stage.tar.gz" stage

    cat > "$RPMTOP/SPECS/shotbetter.spec" <<SPEC_EOF
%global debug_package %{nil}
%global __os_install_post %{nil}
AutoReqProv: no

Name:           shotbetter
Version:        $VERSION
Release:        $RELEASE
Summary:        GTK2 photo manager for the GNOME desktop
License:        GPLv3+
URL:            $HOMEPAGE
Source0:        stage.tar.gz
BuildArch:      $ARCH

Requires: gtk2, glib2, gdk-pixbuf2, atk, cairo, cairo-gobject, pango, libgexiv2
Requires: libgphoto2, libgudev, gstreamer1, gstreamer1-plugins-base
Requires: LibRaw, sqlite-libs, libxml2, libexif, libsoup3
Requires: glib-networking
Requires: unzip

%description
Shotbetter is a photo manager for the GNOME desktop.  It can import photos
from disk or a camera, organize them by event and tag, edit them, view
slideshows, print, and export images.

This package is a fork of Shotwell 0.10.1 and keeps the GTK2 user interface
of that release.

%prep
%setup -q -c

%install
mkdir -p %{buildroot}
cp -a stage/usr %{buildroot}/

%post
if command -v update-desktop-database >/dev/null 2>&1; then
    update-desktop-database -q %{_datadir}/applications || :
fi
if command -v gtk-update-icon-cache >/dev/null 2>&1; then
    gtk-update-icon-cache -q -t -f %{_datadir}/icons/hicolor || :
fi

%postun
if command -v update-desktop-database >/dev/null 2>&1; then
    update-desktop-database -q %{_datadir}/applications || :
fi
if command -v gtk-update-icon-cache >/dev/null 2>&1; then
    gtk-update-icon-cache -q -t -f %{_datadir}/icons/hicolor || :
fi

%files
%{_bindir}/shotbetter
%{_bindir}/shotbetter-video-thumbnailer
%{_datadir}/shotbetter
%{_datadir}/applications/shotbetter.desktop
%{_datadir}/applications/shotbetter-viewer.desktop
%{_datadir}/icons/hicolor/scalable/apps/shotbetter.svg
%{_datadir}/icons/hicolor/16x16/apps/shotbetter.svg
%{_datadir}/icons/hicolor/24x24/apps/shotbetter.svg
%{_datadir}/gnome/help/shotbetter
%{_datadir}/locale/*/LC_MESSAGES/shotbetter.mo
%{_datadir}/locale/*/LC_MESSAGES/shotbetter-extras.mo
%{_datadir}/doc/shotbetter
%{_prefix}/lib/shotbetter
%{_includedir}/shotbetter
%{_prefix}/lib/pkgconfig/shotbetter-plugin-dev-1.0.pc
%{_datadir}/vala/vapi/shotbetter-plugin-dev-1.0.deps
%{_datadir}/vala/vapi/shotbetter-plugin-dev-1.0.vapi
SPEC_EOF

    if ! "$RPMBUILD" --define "_topdir $RPMTOP" -bb "$RPMTOP/SPECS/shotbetter.spec" \
            >/dev/null 2>&1; then
        echo "warning: rpmbuild failed; skipping RPM package" >&2
    else
        find "$RPMTOP/RPMS" -name '*.rpm' -exec cp {} "$DIST/" \;
    fi
else
    echo "warning: rpmbuild not found; skipping RPM package" >&2
fi

say "Building source tarball"
tar -C "$ROOT" \
    --exclude=./dist \
    --exclude=./.git \
    --exclude=./tests/build \
    --exclude=./locale-langpack \
    --exclude=./src/.unitize \
    --exclude=./src/.stamp \
    --exclude='*.c' \
    --exclude='*.o' \
    --exclude='*.so' \
    --exclude='*.bak' \
    --exclude='*.log' \
    --exclude=./shotbetter \
    --exclude=./lib \
    --exclude=./thumbnailer/shotbetter-video-thumbnailer \
    --exclude='./misc/*.desktop' \
    --exclude='./misc/gschemas.compiled' \
    --exclude='./plugins/shotbetter-plugin-dev-1.0.*' \
    -czf "$DIST/shotbetter-$VERSION-source.tar.gz" \
    --transform "s,^\\.,shotbetter-$VERSION," \
    .

if [ -d "$ENVDIR" ]; then
    say "Packaging build environment (optional, large)"
    tar -C "$(dirname "$ENVDIR")" -cJf "$DIST/shotbetter-$VERSION-buildenv-$ARCH.tar.xz" \
        "$(basename "$ENVDIR")"
fi

if [ -x "$ROOT/packaging/make-offline-installer.sh" ]; then
    say "Bundling offline installer"
    "$ROOT/packaging/make-offline-installer.sh"
fi

if [ -x "$ROOT/packaging/make-portable-bundle.sh" ]; then
    say "Bundling portable runtime"
    "$ROOT/packaging/make-portable-bundle.sh"
fi

# The AppImage reuses the portable runtime bundle, so it needs appimagetool
# (not packaged by every distribution).  Skip it with a warning when the
# tool is unavailable; ./packaging/make-appimage.sh documents how to get it.
if [ -x "$ROOT/packaging/make-appimage.sh" ]; then
    say "Bundling AppImage"
    "$ROOT/packaging/make-appimage.sh" || \
        echo "warning: AppImage not built (appimagetool missing or failed)" >&2
fi

say "Done"
ls -lh "$DIST"/*.deb "$DIST"/*.rpm "$DIST"/*.AppImage \
    "$DIST"/*.tar.gz "$DIST"/*.tar.xz 2>/dev/null || true
