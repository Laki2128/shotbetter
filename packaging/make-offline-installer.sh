#!/usr/bin/env bash
#
# Bundle the source, the legacy toolchain and install.sh into one archive that
# can be copied to a machine with a different (older) distribution.
#
# Usage: ./packaging/make-offline-installer.sh
#
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
DIST="$ROOT/dist"
VERSION="${SHOTBETTER_VERSION:-$(sed -n 's/^VERSION *[?:]*= *//p' "$ROOT/Makefile" | head -1)}"
ARCH="$(uname -m)"

SOURCE="$DIST/shotbetter-$VERSION-source.tar.gz"
ENVDIR="$DIST/shotbetter-$VERSION-buildenv-$ARCH.tar.xz"

if [ ! -f "$SOURCE" ] || [ ! -f "$ENVDIR" ]; then
    echo "error: missing source or build environment archive." >&2
    echo "Run ./packaging/build-packages.sh first." >&2
    exit 1
fi

OUT="$DIST/shotbetter-$VERSION-offline-installer-$ARCH"
rm -rf "$OUT"
mkdir -p "$OUT"

cp "$ROOT/packaging/offline-install.sh" "$OUT/install.sh"
chmod +x "$OUT/install.sh"
cp "$SOURCE" "$ENVDIR" "$OUT/"

cat > "$OUT/bundle.env" <<EOF
BUNDLE_VERSION=$VERSION
BUNDLE_ARCH=$ARCH
EOF

cat > "$OUT/README.txt" <<EOF
Shotbetter $VERSION offline installer ($ARCH)

1. Extract this archive.
2. Run ./install.sh

The installer uses your distribution's package manager to install the build
dependencies, then builds Shotbetter against this machine's libraries.  That is
why it works on older distributions whose glibc and library versions differ
from the machine that produced this bundle.

Without arguments it installs into \$HOME/.local (no sudo for the install).
Use --system to install into /usr, or --prefix DIR for another location.
Run ./install.sh --help for all options.

After installation, run the shotbetter binary under the chosen prefix (by
default: \$HOME/.local/bin/shotbetter).
EOF

tar -C "$DIST" -czf "$DIST/shotbetter-$VERSION-offline-installer-$ARCH.tar.gz" \
    "shotbetter-$VERSION-offline-installer-$ARCH"

echo "Wrote $DIST/shotbetter-$VERSION-offline-installer-$ARCH.tar.gz"
ls -lh "$DIST/shotbetter-$VERSION-offline-installer-$ARCH.tar.gz"
