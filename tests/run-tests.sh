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

echo "Compiling tests with $("$VALAC" --version | awk '{print $2}') ($GEE_PKG) ..."
COMPILE_LOG="$BUILD_DIR/compile.log"
if ! "$VALAC" \
    --pkg gio-2.0 \
    --pkg sqlite3 \
    --pkg "$GEE_PKG" \
    $GEE_DEFINE \
    -o "$BUILD_DIR/contentsearch-test" \
    "$ROOT/tests/contentsearch-test.vala" \
    "$ROOT/src/util/Util.vala" \
    "$ROOT/src/util/Float32Codec.vala" \
    "$ROOT/src/contentsearch/SearchTypes.vala" \
    "$ROOT/src/contentsearch/SearchIndex.vala" \
    "$ROOT/src/contentsearch/SearchScoring.vala" >"$COMPILE_LOG" 2>&1; then
    cat "$COMPILE_LOG" >&2
    echo "Test compilation failed." >&2
    exit 1
fi

echo "Compiling plugin store tests with $("$VALAC" --version | awk '{print $2}') ($GEE_PKG) ..."
STORE_COMPILE_LOG="$BUILD_DIR/store-compile.log"
if ! "$VALAC" \
    --pkg glib-2.0 \
    --pkg json-glib-1.0 \
    -o "$BUILD_DIR/plugin-store-test" \
    "$ROOT/tests/plugin-store-test.vala" \
    "$ROOT/src/plugins/PluginStoreIndex.vala" \
    "$ROOT/src/plugins/PluginBundle.vala" >"$STORE_COMPILE_LOG" 2>&1; then
    cat "$STORE_COMPILE_LOG" >&2
    echo "Plugin store test compilation failed." >&2
    exit 1
fi

echo "Compiling OCR naming tests with $("$VALAC" --version | awk '{print $2}') ($GEE_PKG) ..."
NAMING_COMPILE_LOG="$BUILD_DIR/ocr-naming-compile.log"
if ! "$VALAC" \
    --pkg glib-2.0 \
    -o "$BUILD_DIR/ocr-naming-test" \
    "$ROOT/tests/ocr-naming-test.vala" \
    "$ROOT/src/analysis/OcrNaming.vala" >"$NAMING_COMPILE_LOG" 2>&1; then
    cat "$NAMING_COMPILE_LOG" >&2
    echo "OCR naming test compilation failed." >&2
    exit 1
fi

echo "Compiling people crop tests with $("$VALAC" --version | awk '{print $2}') ($GEE_PKG) ..."
CROP_COMPILE_LOG="$BUILD_DIR/people-crop-compile.log"
if ! "$VALAC" \
    --pkg glib-2.0 \
    -X -lm \
    -o "$BUILD_DIR/people-crop-test" \
    "$ROOT/tests/people-crop-test.vala" \
    "$ROOT/src/people/PersonCrop.vala" >"$CROP_COMPILE_LOG" 2>&1; then
    cat "$CROP_COMPILE_LOG" >&2
    echo "People crop test compilation failed." >&2
    exit 1
fi

echo "Compiling people clustering tests with $("$VALAC" --version | awk '{print $2}') ($GEE_PKG) ..."
CLUSTERING_COMPILE_LOG="$BUILD_DIR/people-clustering-compile.log"
if ! "$VALAC" \
    --pkg glib-2.0 \
    --pkg "$GEE_PKG" \
    $GEE_DEFINE \
    -X -lm \
    -o "$BUILD_DIR/people-clustering-test" \
    "$ROOT/tests/people-clustering-test.vala" \
    "$ROOT/src/util/Util.vala" \
    "$ROOT/src/util/VectorMath.vala" \
    "$ROOT/src/people/ClusterLinkage.vala" >"$CLUSTERING_COMPILE_LOG" 2>&1; then
    cat "$CLUSTERING_COMPILE_LOG" >&2
    echo "People clustering test compilation failed." >&2
    exit 1
fi

echo "Compiling geo coordinate tests with $("$VALAC" --version | awk '{print $2}') ..."
GEO_COMPILE_LOG="$BUILD_DIR/geo-coords-compile.log"
if ! "$VALAC" \
    --pkg glib-2.0 \
    --pkg "$GEE_PKG" \
    $GEE_DEFINE \
    -o "$BUILD_DIR/geo-coords-test" \
    "$ROOT/tests/geo-coords-test.vala" \
    "$ROOT/src/util/Util.vala" >"$GEO_COMPILE_LOG" 2>&1; then
    cat "$GEO_COMPILE_LOG" >&2
    echo "Geo coordinate test compilation failed." >&2
    exit 1
fi

echo "Compiling log privacy tests with $("$VALAC" --version | awk '{print $2}') ($GEE_PKG) ..."
LOG_PRIVACY_LOG="$BUILD_DIR/log-privacy-compile.log"
if ! "$VALAC" \
    --pkg glib-2.0 \
    -o "$BUILD_DIR/log-privacy-test" \
    "$ROOT/tests/log-privacy-test.vala" \
    "$ROOT/src/util/LogPrivacy.vala" >"$LOG_PRIVACY_LOG" 2>&1; then
    cat "$LOG_PRIVACY_LOG" >&2
    echo "Log privacy test compilation failed." >&2
    exit 1
fi

echo "Compiling crash report tests with $("$VALAC" --version | awk '{print $2}') ($GEE_PKG) ..."
CRASH_REPORT_LOG="$BUILD_DIR/crash-report-compile.log"
if ! "$VALAC" \
    --pkg glib-2.0 \
    -o "$BUILD_DIR/crash-report-test" \
    "$ROOT/tests/crash-report-test.vala" \
    "$ROOT/src/util/CrashReport.vala" >"$CRASH_REPORT_LOG" 2>&1; then
    cat "$CRASH_REPORT_LOG" >&2
    echo "Crash report test compilation failed." >&2
    exit 1
fi

echo "Compiling video metadata tests with $("$VALAC" --version | awk '{print $2}') ($GEE_PKG) ..."
VIDEO_METADATA_LOG="$BUILD_DIR/video-metadata-compile.log"
if ! "$VALAC" \
    --pkg gio-2.0 \
    --pkg "$GEE_PKG" \
    $GEE_DEFINE \
    -o "$BUILD_DIR/video-metadata-test" \
    "$ROOT/tests/video-metadata-test.vala" \
    "$ROOT/src/MediaMetadata.vala" \
    "$ROOT/src/VideoMetadata.vala" \
    "$ROOT/src/util/file.vala" \
    "$ROOT/src/util/string.vala" >"$VIDEO_METADATA_LOG" 2>&1; then
    cat "$VIDEO_METADATA_LOG" >&2
    echo "Video metadata test compilation failed." >&2
    exit 1
fi

echo "Compiling date boundary tests with $("$VALAC" --version | awk '{print $2}') ..."
DATE_BOUNDARY_LOG="$BUILD_DIR/date-boundary-compile.log"
if ! "$VALAC" \
    --pkg glib-2.0 \
    -o "$BUILD_DIR/date-boundary-test" \
    "$ROOT/tests/date-boundary-test.vala" \
    "$ROOT/src/util/DateBoundary.vala" >"$DATE_BOUNDARY_LOG" 2>&1; then
    cat "$DATE_BOUNDARY_LOG" >&2
    echo "Date boundary test compilation failed." >&2
    exit 1
fi

echo "Compiling row search tests with $("$VALAC" --version | awk '{print $2}') ..."
ROW_SEARCH_LOG="$BUILD_DIR/row-search-compile.log"
if ! "$VALAC" \
    --pkg glib-2.0 \
    -o "$BUILD_DIR/row-search-test" \
    "$ROOT/tests/row-search-test.vala" \
    "$ROOT/src/util/RowSearch.vala" >"$ROW_SEARCH_LOG" 2>&1; then
    cat "$ROW_SEARCH_LOG" >&2
    echo "Row search test compilation failed." >&2
    exit 1
fi

echo "Compiling file hygiene tests with $("$VALAC" --version | awk '{print $2}') ($GEE_PKG) ..."
FILE_HYGIENE_LOG="$BUILD_DIR/file-hygiene-compile.log"
if ! "$VALAC" \
    --pkg gio-2.0 \
    --pkg "$GEE_PKG" \
    $GEE_DEFINE \
    -o "$BUILD_DIR/file-hygiene-test" \
    "$ROOT/tests/file-hygiene-test.vala" \
    "$ROOT/src/util/file.vala" \
    "$ROOT/src/util/string.vala" >"$FILE_HYGIENE_LOG" 2>&1; then
    cat "$FILE_HYGIENE_LOG" >&2
    echo "File hygiene test compilation failed." >&2
    exit 1
fi

echo "Compiling import hygiene tests with $("$VALAC" --version | awk '{print $2}') ..."
IMPORT_HYGIENE_LOG="$BUILD_DIR/import-hygiene-compile.log"
if ! "$VALAC" \
    --pkg glib-2.0 \
    -o "$BUILD_DIR/import-hygiene-test" \
    "$ROOT/tests/import-hygiene-test.vala" \
    "$ROOT/src/util/ImportHygiene.vala" >"$IMPORT_HYGIENE_LOG" 2>&1; then
    cat "$IMPORT_HYGIENE_LOG" >&2
    echo "Import hygiene test compilation failed." >&2
    exit 1
fi

echo "Compiling analysis generation tests with $("$VALAC" --version | awk '{print $2}') ..."
ANALYSIS_GENERATION_LOG="$BUILD_DIR/analysis-generation-compile.log"
if ! "$VALAC" \
    --pkg glib-2.0 \
    -o "$BUILD_DIR/analysis-generation-test" \
    "$ROOT/tests/analysis-generation-test.vala" \
    "$ROOT/src/analysis/GenerationTracker.vala" >"$ANALYSIS_GENERATION_LOG" 2>&1; then
    cat "$ANALYSIS_GENERATION_LOG" >&2
    echo "Analysis generation test compilation failed." >&2
    exit 1
fi

echo "Compiling sorted list tests with $("$VALAC" --version | awk '{print $2}') ($GEE_PKG) ..."
SORTED_LIST_LOG="$BUILD_DIR/sorted-list-compile.log"
if ! "$VALAC" \
    --pkg glib-2.0 \
    --pkg gio-2.0 \
    --pkg "$GEE_PKG" \
    $GEE_DEFINE \
    -o "$BUILD_DIR/sorted-list-test" \
    "$ROOT/tests/sorted-list-test.vala" \
    "$ROOT/src/SortedList.vala" >"$SORTED_LIST_LOG" 2>&1; then
    cat "$SORTED_LIST_LOG" >&2
    echo "Sorted list test compilation failed." >&2
    exit 1
fi

echo "Compiling utility correctness tests with $("$VALAC" --version | awk '{print $2}') ($GEE_PKG) ..."
UTIL_CORRECTNESS_LOG="$BUILD_DIR/util-correctness-compile.log"
if ! "$VALAC" \
    --pkg glib-2.0 \
    --pkg "$GEE_PKG" \
    $GEE_DEFINE \
    -o "$BUILD_DIR/util-correctness-test" \
    "$ROOT/tests/util-correctness-test.vala" \
    "$ROOT/src/util/Util.vala" \
    "$ROOT/src/util/string.vala" >"$UTIL_CORRECTNESS_LOG" 2>&1; then
    cat "$UTIL_CORRECTNESS_LOG" >&2
    echo "Utility correctness test compilation failed." >&2
    exit 1
fi

echo "Compiling transaction tests with $("$VALAC" --version | awk '{print $2}') ..."
TRANSACTION_LOG="$BUILD_DIR/transaction-compile.log"
if ! "$VALAC" \
    --pkg glib-2.0 \
    --pkg sqlite3 \
    -o "$BUILD_DIR/transaction-test" \
    "$ROOT/tests/transaction-test.vala" \
    "$ROOT/src/db/TransactionManager.vala" >"$TRANSACTION_LOG" 2>&1; then
    cat "$TRANSACTION_LOG" >&2
    echo "Transaction test compilation failed." >&2
    exit 1
fi

echo "Compiling batch 1 state-safety tests with $("$VALAC" --version | awk '{print $2}') ..."
BATCH1_LOG="$BUILD_DIR/batch1-compile.log"
if ! "$VALAC" \
    --pkg glib-2.0 \
    --pkg sqlite3 \
    -o "$BUILD_DIR/batch1-logic-test" \
    "$ROOT/tests/batch1-logic-test.vala" \
    "$ROOT/src/util/SettingsRules.vala" \
    "$ROOT/src/util/DateAdjust.vala" \
    "$ROOT/src/util/PanGeometry.vala" \
    "$ROOT/src/db/SchemaUpgrade.vala" \
    "$ROOT/src/db/WalCheckpoint.vala" \
    "$ROOT/src/analysis/OcrResultPolicy.vala" >"$BATCH1_LOG" 2>&1; then
    cat "$BATCH1_LOG" >&2
    echo "Batch 1 test compilation failed." >&2
    exit 1
fi

echo "Compiling batch 2 view-state tests with $("$VALAC" --version | awk '{print $2}') ..."
BATCH2_LOG="$BUILD_DIR/batch2-compile.log"
if ! "$VALAC" \
    --pkg glib-2.0 \
    -o "$BUILD_DIR/batch2-logic-test" \
    "$ROOT/tests/batch2-logic-test.vala" \
    "$ROOT/src/util/SelectionRestore.vala" >"$BATCH2_LOG" 2>&1; then
    cat "$BATCH2_LOG" >&2
    echo "Batch 2 test compilation failed." >&2
    exit 1
fi

echo "Compiling keyed ledger tests with $("$VALAC" --version | awk '{print $2}') ..."
KEYED_LEDGER_LOG="$BUILD_DIR/keyed-ledger-compile.log"
if ! "$VALAC" \
    --pkg glib-2.0 \
    --pkg gio-2.0 \
    --pkg sqlite3 \
    --pkg "$GEE_PKG" \
    $GEE_DEFINE \
    -X '-DGETTEXT_PACKAGE="shotbetter"' \
    -o "$BUILD_DIR/keyed-ledger-test" \
    "$ROOT/tests/keyed-ledger-test.vala" \
    "$ROOT/src/db/DatabaseTable.vala" \
    "$ROOT/src/db/KeyedPhotoLedgerTable.vala" \
    "$ROOT/src/db/TransactionManager.vala" \
    "$ROOT/src/db/WalCheckpoint.vala" >"$KEYED_LEDGER_LOG" 2>&1; then
    cat "$KEYED_LEDGER_LOG" >&2
    echo "Keyed ledger test compilation failed." >&2
    exit 1
fi

echo "Compiling search query tests with $("$VALAC" --version | awk '{print $2}') ($GEE_PKG) ..."
SEARCH_QUERY_LOG="$BUILD_DIR/search-query-compile.log"
if ! "$VALAC" \
    --pkg glib-2.0 \
    --pkg "$GEE_PKG" \
    --pkg json-glib-1.0 \
    $GEE_DEFINE \
    -X '-DGETTEXT_PACKAGE="shotbetter"' \
    -o "$BUILD_DIR/search-query-test" \
    "$ROOT/tests/search-query-test.vala" \
    "$ROOT/src/SearchQuery.vala" \
    "$ROOT/src/util/CameraInfo.vala" >"$SEARCH_QUERY_LOG" 2>&1; then
    cat "$SEARCH_QUERY_LOG" >&2
    echo "Search query test compilation failed."
    exit 1
fi

run_test() {
    if [ -n "$RUNTIME_LIBS" ]; then
        LD_LIBRARY_PATH="$RUNTIME_LIBS${LD_LIBRARY_PATH:+:$LD_LIBRARY_PATH}" "$1"
    else
        "$1"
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
if [ -n "$RUNTIME_LIBS" ]; then
    LD_LIBRARY_PATH="$RUNTIME_LIBS${LD_LIBRARY_PATH:+:$LD_LIBRARY_PATH}" \
        TZ=America/New_York "$BUILD_DIR/date-boundary-test"
else
    TZ=America/New_York "$BUILD_DIR/date-boundary-test"
fi
run_test "$BUILD_DIR/row-search-test"
run_test "$BUILD_DIR/file-hygiene-test"
if [ -n "$RUNTIME_LIBS" ]; then
    LD_LIBRARY_PATH="$RUNTIME_LIBS${LD_LIBRARY_PATH:+:$LD_LIBRARY_PATH}" \
        TZ=America/New_York "$BUILD_DIR/import-hygiene-test"
else
    TZ=America/New_York "$BUILD_DIR/import-hygiene-test"
fi
run_test "$BUILD_DIR/analysis-generation-test"
run_test "$BUILD_DIR/sorted-list-test"
run_test "$BUILD_DIR/util-correctness-test"
run_test "$BUILD_DIR/transaction-test"
run_test "$BUILD_DIR/batch1-logic-test"
run_test "$BUILD_DIR/batch2-logic-test"
run_test "$BUILD_DIR/keyed-ledger-test"
run_test "$BUILD_DIR/search-query-test"
