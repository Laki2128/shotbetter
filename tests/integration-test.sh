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
# Integration tests that drive the real Shotbetter binary.
#
# Covers the schema upgrade path (a version-12 fixture upgraded to the current
# schema) and a real import (one PNG through --import, including thumbnails).
#
# Requires a built ./shotbetter and either a DISPLAY or xvfb-run.  The legacy
# runtime libraries from ../shotbetter-buildenv are used when present.
#
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
BIN="$ROOT/shotbetter"
ENVDIR="${SHOTBETTER_BUILDENV:-$ROOT/../shotbetter-buildenv}"

if [ ! -x "$BIN" ]; then
    echo "skip: $BIN is not built (run ./build.sh first)" >&2
    exit 0
fi

if ! command -v python3 >/dev/null 2>&1; then
    echo "skip: python3 is required for fixtures and assertions" >&2
    exit 0
fi

if [ -z "${DISPLAY:-}" ]; then
    if command -v xvfb-run >/dev/null 2>&1; then
        exec xvfb-run -a "$0" "$@"
    fi

    echo "skip: no DISPLAY and xvfb-run is not installed" >&2
    exit 0
fi

RUNTIME_LIBS=""
if [ -d "$ENVDIR/sysroot" ]; then
    RUNTIME_LIBS="$ENVDIR/sysroot/lib"
fi

TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT

fail() {
    echo "FAIL: $*" >&2
    if [ -n "${LAST_LOG:-}" ] && [ -f "$LAST_LOG" ]; then
        echo "--- last log lines ---" >&2
        tail -40 "$LAST_LOG" >&2
    fi
    exit 1
}

run_shotbetter() {
    local home="$1"
    local log="$2"
    shift 2

    LAST_LOG="$log"
    env -i \
        HOME="$home" \
        XDG_CONFIG_HOME="$home/.config" \
        XDG_CACHE_HOME="$home/.cache" \
        DISPLAY="$DISPLAY" \
        PATH="$PATH" \
        LD_LIBRARY_PATH="$RUNTIME_LIBS" \
        SHOTBETTER_LOG_FILE="$log" \
        timeout 120 "$BIN" "$@"
}

db_query() {
    local database="$1"
    local sql="$2"
    python3 - "$database" "$sql" <<'PY'
import sqlite3
import sys

connection = sqlite3.connect(sys.argv[1])
try:
    row = connection.execute(sys.argv[2]).fetchone()
    print("" if row is None else row[0])
finally:
    connection.close()
PY
}

db_has_column() {
    local database="$1"
    local table="$2"
    local column="$3"
    python3 - "$database" "$table" "$column" <<'PY'
import sqlite3
import sys

connection = sqlite3.connect(sys.argv[1])
try:
    columns = [row[1] for row in connection.execute("PRAGMA table_info(%s)" % sys.argv[2])]
    print("yes" if sys.argv[3] in columns else "no")
finally:
    connection.close()
PY
}

db_has_table() {
    local database="$1"
    local table="$2"
    python3 - "$database" "$table" <<'PY'
import sqlite3
import sys

connection = sqlite3.connect(sys.argv[1])
try:
    row = connection.execute(
        "SELECT COUNT(*) FROM sqlite_master WHERE type='table' AND name=?", (sys.argv[2],)
    ).fetchone()
    print("yes" if row and row[0] else "no")
finally:
    connection.close()
PY
}

# ---------------------------------------------------------------- migration --

MIGRATION="$TMP/migration"
mkdir -p "$MIGRATION/home/Pictures" "$MIGRATION/data/data" "$MIGRATION/empty"
cp "$ROOT/icons/all-rejected.png" "$MIGRATION/home/Pictures/old.png"

python3 "$ROOT/tests/fixtures/make-old-v12.py" \
    "$MIGRATION/data/data/photo.db" "$MIGRATION/home/Pictures/old.png"

echo "Running migration test (schema 12 -> current) ..."
if ! run_shotbetter "$MIGRATION/home" "$MIGRATION/log.txt" \
        --datadir="$MIGRATION/data" --import="$MIGRATION/empty"; then
    fail "Shotbetter exited non-zero during the migration test"
fi

MIGRATED_DB="$MIGRATION/data/data/photo.db"
[ "$(db_query "$MIGRATED_DB" "SELECT schema_version FROM VersionTable ORDER BY schema_version DESC LIMIT 1")" = "21" ] \
    || fail "schema version was not upgraded to 21"
[ "$(db_has_column "$MIGRATED_DB" FaceDetectionTable quality)" = "yes" ] \
    || fail "FaceDetectionTable.quality was not added"
for column in gps_latitude gps_longitude gps_scanned camera_make camera_model camera_key camera_scanned; do
    [ "$(db_has_column "$MIGRATED_DB" PhotoTable "$column")" = "yes" ] \
        || fail "PhotoTable.$column was not added"
done
[ "$(db_query "$MIGRATED_DB" "SELECT COUNT(*) FROM sqlite_master WHERE type='index' AND name='PhotoCameraKeyIndex'")" = "1" ] \
    || fail "PhotoCameraKeyIndex was not created"
[ "$(db_query "$MIGRATED_DB" "SELECT COUNT(*) FROM PhotoTable")" = "1" ] \
    || fail "the existing catalogue row did not survive the migration"
[ "$(db_has_column "$MIGRATED_DB" PhotoTable ocr_text)" = "no" ] \
    || fail "PhotoTable.ocr_text was not removed"
for table in FaceDetectionTable FaceScanTable PersonTable FaceConstraintTable \
        PhotoEmbeddingTable LabelScanTable SearchRejectionTable; do
    [ "$(db_has_table "$MIGRATED_DB" "$table")" = "yes" ] \
        || fail "$table was not created by the migration"
done
echo "ok   - schema upgrade preserved rows and added new columns/tables"

echo "Running OCR preservation migration tests (schemas 18-20 -> current) ..."
for old_version in 18 19 20; do
    OCR="$TMP/ocr-$old_version"
    mkdir -p "$OCR/data/data"
    cp "$MIGRATED_DB" "$OCR/data/data/photo.db"
    python3 - "$OCR/data/data/photo.db" "$old_version" <<'PY'
import sqlite3
import sys

connection = sqlite3.connect(sys.argv[1])
try:
    version = int(sys.argv[2])
    connection.execute("UPDATE VersionTable SET schema_version=?", (version,))
    connection.execute("CREATE TABLE OcrLineTable (id INTEGER PRIMARY KEY, text TEXT)")
    connection.execute("INSERT INTO OcrLineTable (id, text) VALUES (1, 'kept')")
    connection.execute("CREATE TABLE OcrScanTable (photo_id INTEGER, engine_key TEXT)")
    connection.execute("INSERT INTO OcrScanTable VALUES (1, 'engine')")
    connection.execute("CREATE TABLE OcrFtsTable (text TEXT)")
    connection.execute("INSERT INTO OcrFtsTable VALUES ('kept')")
    connection.commit()
finally:
    connection.close()
PY
    if ! run_shotbetter "$MIGRATION/home" "$OCR/log.txt" \
            --datadir="$OCR/data" --import="$MIGRATION/empty"; then
        fail "Shotbetter exited non-zero upgrading from schema $old_version"
    fi
    OCR_DB="$OCR/data/data/photo.db"
    [ "$(db_query "$OCR_DB" "SELECT schema_version FROM VersionTable ORDER BY schema_version DESC LIMIT 1")" = "21" ] \
        || fail "schema $old_version was not upgraded to 21"
    [ "$(db_query "$OCR_DB" "SELECT text FROM OcrLineTable WHERE id=1")" = "kept" ] \
        || fail "OCR lines were dropped upgrading from schema $old_version"
    [ "$(db_query "$OCR_DB" "SELECT COUNT(*) FROM OcrScanTable WHERE engine_key='engine'")" = "1" ] \
        || fail "OCR scan ledger was dropped upgrading from schema $old_version"
    [ "$(db_has_table "$OCR_DB" OcrFtsTable)" = "yes" ] \
        || fail "OCR FTS table was dropped upgrading from schema $old_version"
done
echo "ok   - schemas 18-20 preserve OCR tables during upgrade"

# ------------------------------------------------------------------- import --

IMPORT="$TMP/import"
mkdir -p "$IMPORT/home/Pictures" "$IMPORT/data"
cp "$ROOT/icons/all-rejected.png" "$IMPORT/home/Pictures/sample.png"

echo "Running import test (--import with one PNG) ..."
if ! run_shotbetter "$IMPORT/home" "$IMPORT/log.txt" \
        --datadir="$IMPORT/data" --import="$IMPORT/home/Pictures"; then
    fail "Shotbetter exited non-zero during the import test"
fi

IMPORTED_DB="$IMPORT/data/data/photo.db"
[ "$(db_query "$IMPORTED_DB" "SELECT COUNT(*) FROM PhotoTable")" = "1" ] \
    || fail "the imported photo was not added to the catalogue"
[ "$(db_query "$IMPORTED_DB" "SELECT COUNT(*) FROM PhotoTable WHERE filename LIKE '%sample.png'")" = "1" ] \
    || fail "the catalogue did not record sample.png"

THUMBS="$(find "$IMPORT/data/thumbs" -type f 2>/dev/null | wc -l)"
[ "$THUMBS" -gt 0 ] || fail "no thumbnails were generated for the imported photo"
echo "ok   - --import added the photo and generated thumbnails"

# ------------------------------------------------------------------- people --

PEOPLE="$TMP/people"
mkdir -p "$PEOPLE/home/Pictures" "$PEOPLE/data" "$PEOPLE/empty"

echo "Running People availability fixture test ..."
if ! run_shotbetter "$PEOPLE/home" "$PEOPLE/log.txt" \
        --datadir="$PEOPLE/data" --import="$PEOPLE/empty"; then
    fail "Shotbetter exited non-zero while initialising the People fixture library"
fi
if ! python3 "$ROOT/tests/fixtures/make-people-library.py" \
        "$PEOPLE/data/data/photo.db" --verify; then
    fail "People fixture availability/count/cover verification failed"
fi
echo "ok   - People canonical counts and covers exclude offline/trashed/RAW photos"

echo "All integration tests passed."
