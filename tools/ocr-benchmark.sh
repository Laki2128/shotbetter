#!/usr/bin/env bash
#
# Compare the local OCR engines on a small set of images.
#
# Usage:
#   tools/ocr-benchmark.sh IMAGE [IMAGE...]
#   tools/ocr-benchmark.sh --tier medium DIR
#
# The script is development-only.  It never downloads models and it skips an
# engine whose executable or model pack is missing.  Times are wall-clock
# seconds; RSS is the child's peak resident set in kilobytes from
# /usr/bin/time where available.
#
set -uo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
TESSERACT="${SHOTBETTER_TESSERACT:-$(command -v tesseract 2>/dev/null || true)}"
OCRD="${SHOTBETTER_OCRD:-$ROOT/ocrd/shotbetter-ocrd}"
MODELS="${SHOTBETTER_OCR_MODELS:-}"
TIER=""
LANGUAGE="${SHOTBETTER_OCR_LANGUAGE:-eng}"
TIME_BIN=""
if [ -x /usr/bin/time ]; then
    TIME_BIN=/usr/bin/time
fi

usage() {
    echo "usage: tools/ocr-benchmark.sh [--models DIR] [--tier low|medium|high] [--language LANG] IMAGE|DIR..." >&2
    exit 2
}

images=()
while [ $# -gt 0 ]; do
    case "$1" in
        --models)
            [ $# -ge 2 ] || usage
            MODELS="$2"
            shift 2
            ;;
        --tier)
            [ $# -ge 2 ] || usage
            TIER="$2"
            shift 2
            ;;
        --language)
            [ $# -ge 2 ] || usage
            LANGUAGE="$2"
            shift 2
            ;;
        --help|-h)
            usage
            ;;
        -*)
            usage
            ;;
        *)
            images+=("$1")
            shift
            ;;
    esac
done

if [ ${#images[@]} -eq 0 ]; then
    usage
fi

if [ -n "$TIER" ]; then
    case "$TIER" in
        low|medium|high) ;;
        *) echo "error: unknown tier '$TIER'" >&2; usage ;;
    esac
    if [ -n "$MODELS" ]; then
        MODELS="$MODELS/$TIER"
    else
        MODELS="${XDG_DATA_HOME:-$HOME/.local/share}/shotbetter/models/ocr/$TIER"
    fi
fi

collect() {
    local entry
    for entry in "$@"; do
        if [ -d "$entry" ]; then
            find "$entry" -maxdepth 2 -type f \
                \( -iname '*.png' -o -iname '*.jpg' -o -iname '*.jpeg' \
                -o -iname '*.tif' -o -iname '*.tiff' -o -iname '*.webp' \) \
                -print0
        elif [ -f "$entry" ]; then
            printf '%s\0' "$entry"
        fi
    done
}

mapfile -d '' files < <(collect "${images[@]}")
if [ ${#files[@]} -eq 0 ]; then
    echo "error: no images found" >&2
    exit 1
fi

run_timed() {
    # Prints: status elapsed_seconds peak_rss_kb stdout_file
    local stdout_file="$1"
    shift

    if [ -n "$TIME_BIN" ]; then
        "$TIME_BIN" -f '%e %M' -o "$stdout_file.time" "$@" >"$stdout_file" 2>"$stdout_file.err"
        local status=$?
        local elapsed="" rss=""
        if [ -f "$stdout_file.time" ]; then
            read -r elapsed rss < "$stdout_file.time"
        fi
        printf '%s %s %s\n' "$status" "${elapsed:-?}" "${rss:-?}"
    else
        local start end
        start=$(date +%s.%N)
        "$@" >"$stdout_file" 2>"$stdout_file.err"
        local status=$?
        end=$(date +%s.%N)
        printf '%s %s ?\n' "$status" "$(awk -v a="$start" -v b="$end" 'BEGIN { printf "%.3f", b-a }')"
    fi
}

tesseract_ok=false
ocrd_ok=false

if [ -n "$TESSERACT" ] && [ -x "$TESSERACT" ]; then
    tesseract_ok=true
fi

if [ -x "$OCRD" ]; then
    if "$OCRD" --probe ${MODELS:+--models "$MODELS"} 2>/dev/null \
        | grep -q '"available":true'; then
        ocrd_ok=true
    fi
fi

printf '%-32s %-16s %-10s %-8s %-10s %-8s\n' \
    "image" "engine" "status" "time(s)" "peak(KB)" "lines"
printf -- '------------------------------------------------------------------------------\n'

tmpdir="$(mktemp -d "${TMPDIR:-/tmp}/shotbetter-ocr-bench-XXXXXX")"
trap 'rm -rf "$tmpdir"' EXIT

mapfile -d '' files < <(collect "${images[@]}")
index=0

for image in "${files[@]}"; do
    index=$((index + 1))
    label="$(basename "$image")"

    if $tesseract_ok; then
        out="$tmpdir/tesseract-$index"
        read -r status elapsed rss < <(run_timed "$out" "$TESSERACT" "$image" stdout \
            -l "$LANGUAGE" --psm 3 tsv)
        lines=0
        if [ "$status" = "0" ] && [ -s "$out" ]; then
            lines=$(awk -F'\t' 'NR > 1 && $1 == "5" && $0 !~ /\t\t/ { count++ } END { print count + 0 }' "$out")
        fi
        printf '%-32s %-16s %-10s %-8s %-10s %-8s\n' \
            "${label:0:32}" "tesseract" "$status" "$elapsed" "$rss" "$lines"
    fi

    if $ocrd_ok; then
        out="$tmpdir/ocrd-$index"
        read -r status elapsed rss < <(run_timed "$out" "$OCRD" \
            ${MODELS:+--models "$MODELS"} --fast "$image")
        lines=0
        if [ "$status" = "0" ] && [ -s "$out" ]; then
            lines=$(grep -o '"text"' "$out" | wc -l)
        fi
        printf '%-32s %-16s %-10s %-8s %-10s %-8s\n' \
            "${label:0:32}" "onnx${TIER:+-$TIER}" "$status" "$elapsed" "$rss" "$lines"
    fi
done

if ! $tesseract_ok; then
    echo "note: Tesseract was not found; only ONNX results are shown." >&2
fi

if ! $ocrd_ok; then
    echo "note: shotbetter-ocrd or a valid model pack was not available; ONNX results are skipped." >&2
fi

if ! $tesseract_ok && ! $ocrd_ok; then
    echo "error: neither OCR engine is available" >&2
    exit 1
fi
