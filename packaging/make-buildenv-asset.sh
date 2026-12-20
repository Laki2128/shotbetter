#!/usr/bin/env bash
#
# Package ../shotbetter-buildenv as the pinned toolchain asset used by the
# GitHub-hosted release workflow.  The result is deterministic for a given
# directory tree.  Upload it once as the asset buildenv-v1 on the GitHub
# repository; the release workflow verifies packaging/buildenv.sha256.
#
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
ENVDIR="${SHOTBETTER_BUILDENV:-$ROOT/../shotbetter-buildenv}"
NAME="shotbetter-buildenv-debian13-x86_64"
OUT="$ROOT/dist/$NAME.tar.xz"
SUM="$ROOT/packaging/buildenv.sha256"

if [ ! -x "$ENVDIR/valac" ] || [ ! -d "$ENVDIR/sysroot" ]; then
    echo "error: build environment missing at $ENVDIR" >&2
    exit 1
fi

mkdir -p "$ROOT/dist"
tar -C "$(dirname "$ENVDIR")" \
    --sort=name \
    --mtime='UTC 2026-01-01' \
    --owner=0 --group=0 --numeric-owner \
    -cJf "$OUT" "$(basename "$ENVDIR")"

(cd "$ROOT/dist" && sha256sum "$NAME.tar.xz" > "$ROOT/packaging/buildenv.sha256")
echo "Wrote $OUT"
cat "$SUM"
