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
