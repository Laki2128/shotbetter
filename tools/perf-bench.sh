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
# Repeatable startup/RSS benchmark for Shotbetter.
#
# Generates synthetic catalogues in throwaway directories, then launches the
# real binary with --no-startup-progress --import=<empty> and records:
#   * seconds to Gtk.main() (existing debug line)
#   * seconds to first paint (added by the startup timing probes)
#   * /usr/bin/time -v maximum resident set size
# It also runs the pure-logic probes in tests/perf-test.vala.
#
# Usage:
#   tools/perf-bench.sh                    # 5k and 50k synthetic profiles
#   tools/perf-bench.sh --photos 10000     # one custom synthetic profile
#   tools/perf-bench.sh --datadir DIR      # benchmark an existing library copy
#   tools/perf-bench.sh --keep             # keep generated directories
#   tools/perf-bench.sh --no-logic         # startup/RSS only
#
# Never point --datadir at a real library: the run opens the catalogue and may
# write to it.  Copy the library first.
#
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
BIN="$ROOT/shotbetter"
ENVDIR="${SHOTBETTER_BUILDENV:-$ROOT/../shotbetter-buildenv}"
PYTHON="${PYTHON:-python3}"

if [ ! -x "$BIN" ]; then
    echo "error: $BIN is not built; run ./build.sh all first" >&2
    exit 1
fi
if ! command -v "$PYTHON" >/dev/null 2>&1; then
    echo "error: python3 is required" >&2
    exit 1
fi

if [ -z "${DISPLAY:-}" ]; then
    if command -v xvfb-run >/dev/null 2>&1; then
        exec xvfb-run -a "$0" "$@"
    fi
    echo "error: no DISPLAY and xvfb-run is not installed" >&2
    exit 1
fi

RUNTIME_LIBS=""
if [ -d "$ENVDIR/sysroot" ]; then
    RUNTIME_LIBS="$ENVDIR/sysroot/lib"
fi

GNU_TIME=""
if [ -x /usr/bin/time ]; then
    GNU_TIME=/usr/bin/time
fi

PYTHON_BIN="$(command -v "$PYTHON")"

PROFILES=()
DATADIR=""
CUSTOM_PHOTOS=""
KEEP=0
RUN_LOGIC=1
OCR_FRACTION=0.0
EMBEDDINGS=0
FACES=0

while [ $# -gt 0 ]; do
    case "$1" in
        --photos)
            CUSTOM_PHOTOS="$2"
            shift 2
            ;;
        --datadir)
            DATADIR="$(cd "$2" && pwd)"
            shift 2
            ;;
        --keep)
            KEEP=1
            shift
            ;;
        --no-logic)
            RUN_LOGIC=0
            shift
            ;;
        --ocr-fraction)
            OCR_FRACTION="$2"
            shift 2
            ;;
        --embeddings)
            EMBEDDINGS="$2"
            shift 2
            ;;
        --faces)
            FACES="$2"
            shift 2
            ;;
        -h|--help)
            sed -n '2,25p' "$0"
            exit 0
            ;;
        *)
            echo "error: unknown argument: $1" >&2
            exit 2
            ;;
    esac
done

if [ -n "$DATADIR" ]; then
    PROFILES=("existing:$DATADIR")
elif [ -n "$CUSTOM_PHOTOS" ]; then
    PROFILES=("${CUSTOM_PHOTOS}")
else
    PROFILES=(5000 50000)
fi

TMP_ROOTS=()
cleanup() {
    if [ "$KEEP" -eq 0 ]; then
        for dir in "${TMP_ROOTS[@]}"; do
            rm -rf "$dir"
        done
    else
        for dir in "${TMP_ROOTS[@]}"; do
            echo "kept: $dir" >&2
        done
    fi
}
trap cleanup EXIT

run_app() {
    local home="$1"
    local data="$2"
    local log="$3"
    local out="$4"
    shift 4

    if [ -n "$GNU_TIME" ]; then
        env -i \
            HOME="$home" \
            XDG_CONFIG_HOME="$home/.config" \
            XDG_CACHE_HOME="$home/.cache" \
            XDG_DATA_HOME="$home/.local/share" \
            DISPLAY="$DISPLAY" \
            PATH="$PATH" \
            LANG=C \
            LD_LIBRARY_PATH="$RUNTIME_LIBS" \
            SHOTBETTER_DEBUG=1 \
            SHOTBETTER_LOG_FILE="$log" \
            "$GNU_TIME" -v "$BIN" "$@" >"$out" 2>&1
    else
        env -i \
            HOME="$home" \
            XDG_CONFIG_HOME="$home/.config" \
            XDG_CACHE_HOME="$home/.cache" \
            XDG_DATA_HOME="$home/.local/share" \
            DISPLAY="$DISPLAY" \
            PATH="$PATH" \
            LANG=C \
            LD_LIBRARY_PATH="$RUNTIME_LIBS" \
            SHOTBETTER_DEBUG=1 \
            SHOTBETTER_LOG_FILE="$log" \
            "$PYTHON_BIN" "$ROOT/tools/time-rss.py" "$BIN" "$@" >"$out" 2>&1
    fi
}

init_library() {
    local home="$1"
    local data="$2"
    local empty="$3"
    local log="$4"

    mkdir -p "$home/.config" "$home/.cache" "$home/.local/share" "$data" "$empty"
    if ! run_app "$home" "$data" "$log" "$log.init.out" \
            --datadir="$data" --no-startup-progress --import="$empty"; then
        echo "error: initialising the synthetic library failed (see $log.init.out)" >&2
        tail -20 "$log.init.out" >&2 || true
        return 1
    fi
}

extract_gtk_main() {
    sed -n 's/.* \([0-9][0-9]*\.[0-9][0-9]*\) seconds to Gtk\.main().*/\1/p' "$1" | tail -1
}

extract_first_paint() {
    sed -n 's/.*startup: first paint at \([0-9][0-9]*\.[0-9][0-9]*\) s.*/\1/p' "$1" | tail -1
}

benchmark_synthetic() {
    local photos="$1"
    local root
    root="$(mktemp -d "${TMPDIR:-/tmp}/shotbetter-perf-XXXXXX")"
    TMP_ROOTS+=("$root")

    local home="$root/home"
    local data="$root/data"
    local empty="$root/empty"
    local photos_dir="$root/photos"
    local log="$root/startup.log"

    echo "==> preparing synthetic library with $photos photos ($root)" >&2
    init_library "$home" "$data" "$empty" "$log"

    "$PYTHON" "$ROOT/tests/fixtures/make-perf-library.py" \
        "$data/data/photo.db" \
        --photos "$photos" \
        --photo-dir "$photos_dir" \
        --image "$ROOT/icons/all-rejected.png" \
        --ocr-fraction "$OCR_FRACTION" \
        --embeddings "$EMBEDDINGS" \
        --faces "$FACES" >&2

    : >"$log"
    local out="$root/run.out"
    echo "==> timing startup with $photos photos" >&2
    local started ended
    started="$(date +%s.%N)"
    if ! run_app "$home" "$data" "$log" "$out" \
            --datadir="$data" --no-startup-progress --import="$empty"; then
        echo "error: timed startup failed" >&2
        tail -30 "$out" >&2 || true
        return 1
    fi
    ended="$(date +%s.%N)"

    report_row "$photos" "$log" "$out" "$started" "$ended"
}

benchmark_existing() {
    local data="$1"
    local photos
    photos="$("$PYTHON" - "$data/data/photo.db" <<'PY'
import sqlite3
import sys
connection = sqlite3.connect(sys.argv[1])
try:
    print(connection.execute("SELECT COUNT(*) FROM PhotoTable").fetchone()[0])
finally:
    connection.close()
PY
)"

    local root
    root="$(mktemp -d "${TMPDIR:-/tmp}/shotbetter-perf-existing-XXXXXX")"
    TMP_ROOTS+=("$root")
    local home="$root/home"
    local empty="$root/empty"
    local log="$root/startup.log"
    mkdir -p "$home/.config" "$home/.cache" "$home/.local/share" "$empty" "$root/home"

    : >"$log"
    local out="$root/run.out"
    echo "==> timing existing library $data ($photos photos)" >&2
    local started ended
    started="$(date +%s.%N)"
    if ! run_app "$home" "$data" "$log" "$out" \
            --datadir="$data" --no-startup-progress --import="$empty"; then
        echo "error: timed startup failed" >&2
        tail -30 "$out" >&2 || true
        return 1
    fi
    ended="$(date +%s.%N)"

    report_row "$photos" "$log" "$out" "$started" "$ended"
}

report_row() {
    local photos="$1"
    local log="$2"
    local out="$3"
    local started="$4"
    local ended="$5"

    local gtk_main first_paint max_rss wall
    gtk_main="$(extract_gtk_main "$log" || true)"
    first_paint="$(extract_first_paint "$log" || true)"
    max_rss="$(awk '/Maximum resident set size/ { print $NF } /MAX_RSS_KB=/ { print $NF }' "$out" | tail -1)"
    max_rss="${max_rss#MAX_RSS_KB=}"
    wall="$(awk -v a="$started" -v b="$ended" 'BEGIN { printf "%.3f", b - a }')"

    [ -n "$gtk_main" ] || gtk_main="?"
    [ -n "$first_paint" ] || first_paint="?"
    [ -n "$max_rss" ] || max_rss="?"

    ROWS+=("$photos|$gtk_main|$first_paint|$wall|$max_rss")
    if [ "$max_rss" != "?" ]; then
        # /usr/bin/time reports KB; show MiB for readability.
        local rss_mb
        rss_mb="$(awk -v kb="$max_rss" 'BEGIN { printf "%.1f", kb / 1024 }')"
        echo "    gtk_main=${gtk_main}s first_paint=${first_paint}s wall=${wall}s max_rss=${rss_mb} MiB"
    else
        echo "    gtk_main=${gtk_main}s first_paint=${first_paint}s wall=${wall}s"
    fi
}

ROWS=()
for profile in "${PROFILES[@]}"; do
    case "$profile" in
        existing:*)
            benchmark_existing "${profile#existing:}"
            ;;
        *)
            benchmark_synthetic "$profile"
            ;;
    esac
done

echo
echo "profile            photos   gtk_main_s  first_paint_s  wall_s  max_rss_kb"
for row in "${ROWS[@]}"; do
    IFS='|' read -r photos gtk_main first_paint wall max_rss <<<"$row"
    printf "%-18s %-8s %-11s %-14s %-7s %s\n" \
        "synthetic" "$photos" "$gtk_main" "$first_paint" "$wall" "$max_rss"
done

if [ "$EMBEDDINGS" -gt 0 ]; then
    echo
    echo "in-memory embedding index estimate: $("$PYTHON" -c \
        "import sys; n=float(sys.argv[1]); d=float(sys.argv[2]); print('%.1f MiB' % ((4*d*n + 8*n)/1048576))" \
        "$EMBEDDINGS" 512)"
fi

if [ "$RUN_LOGIC" -eq 1 ]; then
    echo
    echo "==> pure-logic probes"
    PHOTOS_FOR_LOGIC=50000
    if [ -n "$CUSTOM_PHOTOS" ]; then
        PHOTOS_FOR_LOGIC="$CUSTOM_PHOTOS"
    fi
    "$ROOT/tests/perf-tests.sh" "$PHOTOS_FOR_LOGIC"
fi
