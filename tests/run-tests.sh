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
# Builds and runs the pure-logic test suite.
#
# Uses the legacy toolchain in ../shotbetter-buildenv when it is present and
# falls back to the system valac (with gee-0.8) otherwise, so the same script
# works locally and in CI.  Override the toolchain with SHOTBETTER_BUILDENV.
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

# The bundled toolchain ships libgee 0.6 under the legacy gee-1.0 package name;
# current distributions ship gee-0.8.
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

# Each entry is:
#   name | extra packages | defines | extra valac flags | source files
# Relative paths are resolved from the repository root.  "GEE" adds the
# gee-1.0/gee-0.8 define, and "GETTEXT" adds the GETTEXT_PACKAGE C define.
TESTS=(
    "contentsearch|gio-2.0 sqlite3 $GEE_PKG|GEE||tests/contentsearch-test.vala src/util/Util.vala src/util/Float32Codec.vala src/contentsearch/SearchTypes.vala src/contentsearch/SearchIndex.vala src/contentsearch/SearchScoring.vala"
    "plugin-store|json-glib-1.0|||tests/plugin-store-test.vala src/plugins/PluginStoreIndex.vala src/plugins/PluginBundle.vala"
    "ocr-naming||||tests/ocr-naming-test.vala src/analysis/OcrNaming.vala"
    "people-crop|||-X -lm|tests/people-crop-test.vala src/people/PersonCrop.vala"
    "people-clustering|$GEE_PKG|GEE|-X -lm|tests/people-clustering-test.vala src/util/Util.vala src/util/VectorMath.vala src/people/ClusterLinkage.vala"
    "geo-coords|$GEE_PKG|GEE||tests/geo-coords-test.vala src/util/Util.vala"
    "log-privacy||||tests/log-privacy-test.vala src/util/LogPrivacy.vala"
    "crash-report||||tests/crash-report-test.vala src/util/CrashReport.vala"
    "video-metadata|gio-2.0 $GEE_PKG|GEE||tests/video-metadata-test.vala src/MediaMetadata.vala src/VideoMetadata.vala src/util/file.vala src/util/string.vala"
    "date-boundary||||tests/date-boundary-test.vala src/util/DateBoundary.vala"
    "window-geometry||||tests/window-geometry-test.vala src/WindowGeometry.vala"
    "row-search||||tests/row-search-test.vala src/util/RowSearch.vala"
    "file-hygiene|gio-2.0 $GEE_PKG|GEE||tests/file-hygiene-test.vala src/util/file.vala src/util/string.vala"
    "import-hygiene||||tests/import-hygiene-test.vala src/util/ImportHygiene.vala"
    "analysis-generation||||tests/analysis-generation-test.vala src/analysis/GenerationTracker.vala"
    "sorted-list|gio-2.0 $GEE_PKG|GEE||tests/sorted-list-test.vala src/SortedList.vala"
    "zoom-render|||-X -lm|tests/zoom-render-test.vala src/util/ZoomRender.vala"
    "util-correctness|$GEE_PKG|GEE||tests/util-correctness-test.vala src/util/Util.vala src/util/string.vala"
    "transaction|sqlite3|||tests/transaction-test.vala src/db/TransactionManager.vala"
    "batch1-logic|sqlite3|||tests/batch1-logic-test.vala src/util/SettingsRules.vala src/util/DateAdjust.vala src/db/SchemaUpgrade.vala src/db/WalCheckpoint.vala src/analysis/OcrResultPolicy.vala"
    "batch2-logic||||tests/batch2-logic-test.vala src/util/SelectionRestore.vala"
    "keyed-ledger|gio-2.0 sqlite3 $GEE_PKG|GEE GETTEXT||tests/keyed-ledger-test.vala src/db/DatabaseTable.vala src/db/KeyedPhotoLedgerTable.vala src/db/TransactionManager.vala src/db/WalCheckpoint.vala"
    "search-query|$GEE_PKG json-glib-1.0|GEE GETTEXT||tests/search-query-test.vala src/searches/SearchQuery.vala src/util/CameraInfo.vala"
)

compile_test() {
    local name="$1"
    local packages="$2"
    local defines="$3"
    local flags="$4"
    local source_list="$5"
    local log="$BUILD_DIR/${name}-compile.log"
    local -a vala_args=(--pkg glib-2.0)
    local -a parsed=()

    if [ -n "$packages" ]; then
        read -ra parsed <<< "$packages"
        for pkg in ${parsed[@]+"${parsed[@]}"}; do
            vala_args+=(--pkg "$pkg")
        done
    fi

    parsed=()
    if [ -n "$defines" ]; then
        read -ra parsed <<< "$defines"
        for define in ${parsed[@]+"${parsed[@]}"}; do
            case "$define" in
                GEE)
                    for token in $GEE_DEFINE; do
                        vala_args+=("$token")
                    done
                    ;;
                GETTEXT)
                    vala_args+=(-X '-DGETTEXT_PACKAGE="shotbetter"')
                    ;;
                *)
                    echo "error: unknown test define '$define'." >&2
                    exit 1
                    ;;
            esac
        done
    fi

    parsed=()
    if [ -n "$flags" ]; then
        read -ra parsed <<< "$flags"
        for flag in ${parsed[@]+"${parsed[@]}"}; do
            vala_args+=("$flag")
        done
    fi

    parsed=()
    read -ra parsed <<< "$source_list"
    local -a sources=()
    for source in ${parsed[@]+"${parsed[@]}"}; do
        sources+=("$ROOT/$source")
    done

    echo "Compiling $name tests with $("$VALAC" --version | awk '{print $2}') ($GEE_PKG) ..."
    if ! "$VALAC" "${vala_args[@]}" -o "$BUILD_DIR/${name}-test" \
        "${sources[@]}" >"$log" 2>&1; then
        cat "$log" >&2
        echo "$name test compilation failed." >&2
        exit 1
    fi
}

while IFS='|' read -r name packages defines flags sources; do
    [ -n "$name" ] || continue
    compile_test "$name" "$packages" "$defines" "$flags" "$sources"
done < <(printf '%s\n' "${TESTS[@]}")

run_test() {
    if [ -n "$RUNTIME_LIBS" ]; then
        LD_LIBRARY_PATH="$RUNTIME_LIBS${LD_LIBRARY_PATH:+:$LD_LIBRARY_PATH}" "$1"
    else
        "$1"
    fi
}

run_test_tz() {
    if [ -n "$RUNTIME_LIBS" ]; then
        LD_LIBRARY_PATH="$RUNTIME_LIBS${LD_LIBRARY_PATH:+:$LD_LIBRARY_PATH}" \
            TZ=America/New_York "$1"
    else
        TZ=America/New_York "$1"
    fi
}

echo "Running tests ..."
run_test "$BUILD_DIR/contentsearch-test"
run_test "$BUILD_DIR/plugin-store-test"
run_test "$BUILD_DIR/ocr-naming-test"
run_test "$BUILD_DIR/people-crop-test"
run_test "$BUILD_DIR/people-clustering-test"
run_test "$BUILD_DIR/geo-coords-test"
run_test "$BUILD_DIR/log-privacy-test"
run_test "$BUILD_DIR/crash-report-test"
run_test "$BUILD_DIR/video-metadata-test"
run_test_tz "$BUILD_DIR/date-boundary-test"
run_test "$BUILD_DIR/window-geometry-test"
run_test "$BUILD_DIR/row-search-test"
run_test "$BUILD_DIR/file-hygiene-test"
run_test_tz "$BUILD_DIR/import-hygiene-test"
run_test "$BUILD_DIR/analysis-generation-test"
run_test "$BUILD_DIR/sorted-list-test"
run_test "$BUILD_DIR/util-correctness-test"
run_test "$BUILD_DIR/transaction-test"
run_test "$BUILD_DIR/batch1-logic-test"
run_test "$BUILD_DIR/batch2-logic-test"
run_test "$BUILD_DIR/keyed-ledger-test"
run_test "$BUILD_DIR/search-query-test"
