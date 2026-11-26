#!/usr/bin/env bash
#
# Builds and runs the pure-logic performance probes in tests/perf-test.vala.
#
# This is a sibling of run-tests.sh so the correctness suite stays fast.  It
# uses the same legacy toolchain selection.
#
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
ENVDIR="${SHOTBETTER_BUILDENV:-$ROOT/../shotbetter-buildenv}"
BUILD_DIR="$ROOT/tests/build"

if [ -x "$ENVDIR/valac" ] && [ -d "$ENVDIR/sysroot" ]; then
    VALAC="$ENVDIR/valac"
    export PATH="$ENVDIR:$PATH"
    export PKG_CONFIG_PATH="$ENVDIR/sysroot/lib/pkgconfig${PKG_CONFIG_PATH:+:$PKG_CONFIG_PATH}"
    RUNTIME_LIBS="$ENVDIR/sysroot/lib"
else
    VALAC="${VALAC:-valac}"
    RUNTIME_LIBS=""
fi

if ! command -v "$VALAC" >/dev/null 2>&1; then
    echo "error: valac not found. Set SHOTBETTER_BUILDENV or install valac." >&2
    exit 1
fi

if pkg-config --exists gee-1.0; then
    GEE_PKG=gee-1.0
    GEE_DEFINE=""
elif pkg-config --exists gee-0.8; then
    GEE_PKG=gee-0.8
    GEE_DEFINE="-D GEE_0_8"
else
    echo "error: libgee development files not found (gee-1.0 or gee-0.8)." >&2
    exit 1
fi

if ! pkg-config --exists sqlite3; then
    echo "error: sqlite3 development files not found." >&2
    exit 1
fi

mkdir -p "$BUILD_DIR"

echo "Compiling perf probes with $("$VALAC" --version | awk '{print $2}') ($GEE_PKG) ..."
COMPILE_LOG="$BUILD_DIR/perf-compile.log"
if ! "$VALAC" \
    --pkg gio-2.0 \
    --pkg sqlite3 \
    --pkg "$GEE_PKG" \
    $GEE_DEFINE \
    -X -lm \
    -o "$BUILD_DIR/perf-test" \
    "$ROOT/tests/perf-test.vala" \
    "$ROOT/src/util/Util.vala" \
    "$ROOT/src/util/Float32Codec.vala" \
    "$ROOT/src/contentsearch/SearchTypes.vala" \
    "$ROOT/src/contentsearch/SearchIndex.vala" \
    "$ROOT/src/contentsearch/SearchScoring.vala" >"$COMPILE_LOG" 2>&1; then
    cat "$COMPILE_LOG" >&2
    echo "Perf probe compilation failed." >&2
    exit 1
fi

if [ -n "$RUNTIME_LIBS" ]; then
    LD_LIBRARY_PATH="$RUNTIME_LIBS${LD_LIBRARY_PATH:+:$LD_LIBRARY_PATH}" \
        "$BUILD_DIR/perf-test" "$@"
else
    "$BUILD_DIR/perf-test" "$@"
fi
