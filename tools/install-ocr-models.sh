#!/usr/bin/env bash
#
# Install the optional PP-OCR ONNX model packs used by OCR (ONNX).
#
# This is a user/developer tool.  The Shotbetter application and the
# shotbetter-ocrd helper never download anything by themselves; this script is
# deliberately separate and verifies every file with SHA-256.
#
# Usage:
#   tools/install-ocr-models.sh                 # all three tiers
#   tools/install-ocr-models.sh --tier medium
#   tools/install-ocr-models.sh --dest /path/to/models/ocr
#
# The installed layout is:
#   <dest>/low/pack.json          PP-OCRv4 mobile det + rec
#   <dest>/medium/pack.json       PP-OCRv5 mobile det + rec (recommended)
#   <dest>/high/pack.json         PP-OCRv5 server det + rec (slow, best accuracy)
#
set -euo pipefail

DEST="${XDG_DATA_HOME:-$HOME/.local/share}/shotbetter/models/ocr"
TIER="all"
FORCE=0

usage() {
    cat >&2 <<'EOF'
usage: tools/install-ocr-models.sh [--dest DIR] [--tier low|medium|high|all] [--force]

Downloads PP-OCR model packs from PaddlePaddle and RapidOCR, verifies their
SHA-256, and installs them for the OCR (ONNX) plugin.  The application itself
never downloads anything.
EOF
    exit 2
}

while [ $# -gt 0 ]; do
    case "$1" in
        --dest)
            [ $# -ge 2 ] || usage
            DEST="$2"
            shift 2
            ;;
        --tier)
            [ $# -ge 2 ] || usage
            TIER="$2"
            shift 2
            ;;
        --force)
            FORCE=1
            shift
            ;;
        --help|-h)
            usage
            ;;
        *)
            usage
            ;;
    esac
done

case "$TIER" in
    low|medium|high|all) ;;
    *) echo "error: unknown tier '$TIER'" >&2; usage ;;
esac

if ! command -v curl >/dev/null 2>&1 && ! command -v wget >/dev/null 2>&1; then
    echo "error: curl or wget is required" >&2
    exit 1
fi

if command -v sha256sum >/dev/null 2>&1; then
    HASH_TOOL="sha256sum"
elif command -v shasum >/dev/null 2>&1; then
    HASH_TOOL="shasum -a 256"
else
    echo "error: sha256sum or shasum is required" >&2
    exit 1
fi

UPPER="https://huggingface.co/PaddlePaddle"
RAPID="https://huggingface.co/SWHL/RapidOCR/resolve/main"
RAW="https://raw.githubusercontent.com"

download() {
    local url="$1"
    local target="$2"
    local expected="$3"

    if [ -f "$target" ] && [ "$FORCE" -ne 1 ]; then
        local existing
        existing=$($HASH_TOOL "$target" | awk '{ print $1 }')
        if [ "$existing" = "$expected" ]; then
            echo "  ok      $(basename "$target")"
            return 0
        fi
    fi

    local temporary="$target.part"
    rm -f "$temporary"
    echo "  fetch   $(basename "$target")"
    if command -v curl >/dev/null 2>&1; then
        curl -L --fail --retry 3 --silent --show-error -o "$temporary" "$url"
    else
        wget -q -O "$temporary" "$url"
    fi

    local actual
    actual=$($HASH_TOOL "$temporary" | awk '{ print $1 }')
    if [ "$actual" != "$expected" ]; then
        rm -f "$temporary"
        echo "error: checksum mismatch for $url" >&2
        echo "  expected $expected" >&2
        echo "  got      $actual" >&2
        exit 1
    fi

    mv "$temporary" "$target"
}

install_licenses() {
    local directory="$1"
    download "$RAW/PaddlePaddle/PaddleOCR/main/LICENSE" \
        "$directory/PaddleOCR-LICENSE" \
        3840c5c0c61c294264d2dd77b8777be6ddd90121ef4e0e64abcd22edea581d6e
    download "$RAW/RapidAI/RapidOCR/main/LICENSE" \
        "$directory/RapidOCR-LICENSE" \
        3e0af25fdd06aa9586ae97adb00ea927ebe5a3805ac77d2d3a81ce5f55693333
}

install_low() {
    local directory="$DEST/low"
    mkdir -p "$directory"
    echo "Low tier (PP-OCRv4 mobile): $directory"
    download "$RAPID/PP-OCRv4/ch_PP-OCRv4_det_infer.onnx" "$directory/det.onnx" \
        d2a7720d45a54257208b1e13e36a8479894cb74155a5efe29462512d42f49da9
    download "$RAPID/PP-OCRv4/ch_PP-OCRv4_rec_infer.onnx" "$directory/rec.onnx" \
        48fc40f24f6d2a207a2b1091d3437eb3cc3eb6b676dc3ef9c37384005483683b
    download "$RAW/PaddlePaddle/PaddleOCR/main/ppocr/utils/ppocr_keys_v1.txt" \
        "$directory/dict.txt" \
        a1c84d9bdb9ab29043c58896224d32941783eb821629618416dcb08f12886492
    install_licenses "$directory"
    cat > "$directory/pack.json" <<'EOF'
{
  "model_id": "ppocrv4-mobile",
  "language": "zh+en",
  "license": "Apache-2.0",
  "det_model": "det.onnx",
  "rec_model": "rec.onnx",
  "dictionary": "dict.txt",
  "det_input_size": 960,
  "det_fast_input_size": 640,
  "rec_width": 320
}
EOF
}

install_medium() {
    local directory="$DEST/medium"
    mkdir -p "$directory"
    echo "Medium tier (PP-OCRv5 mobile): $directory"
    download "$UPPER/PP-OCRv5_mobile_det_onnx/resolve/main/inference.onnx" \
        "$directory/det.onnx" \
        a431985659dc921974177a95adcfbb90fd9e51989a5e04d70d0b75f597b6e61d
    download "$UPPER/PP-OCRv5_mobile_rec_onnx/resolve/main/inference.onnx" \
        "$directory/rec.onnx" \
        da72dc72ca4dc220df0dfde68c1dedc31c58d3e76a25871122e5056227d50092
    download "$RAW/PaddlePaddle/PaddleOCR/main/ppocr/utils/dict/ppocrv5_dict.txt" \
        "$directory/dict.txt" \
        d1979e9f794c464c0d2e0b70a7fe14dd978e9dc644c0e71f14158cdf8342af1b
    install_licenses "$directory"
    cat > "$directory/pack.json" <<'EOF'
{
  "model_id": "ppocrv5-mobile",
  "language": "zh+en",
  "license": "Apache-2.0",
  "det_model": "det.onnx",
  "rec_model": "rec.onnx",
  "dictionary": "dict.txt",
  "det_input_size": 960,
  "det_fast_input_size": 960,
  "rec_width": 320
}
EOF
}

install_high() {
    local directory="$DEST/high"
    mkdir -p "$directory"
    echo "High tier (PP-OCRv5 server): $directory"
    download "$UPPER/PP-OCRv5_server_det_onnx/resolve/main/inference.onnx" \
        "$directory/det.onnx" \
        10803475a591f7dc623e24670fb5752ec94d39a1f8cf069aac1b6f0ce19cfc85
    download "$UPPER/PP-OCRv5_server_rec_onnx/resolve/main/inference.onnx" \
        "$directory/rec.onnx" \
        d9dc333c9c7b042c6dffb8e33d72b6f65c9c1d463d0a3c2f78174fea55e94752
    download "$RAW/PaddlePaddle/PaddleOCR/main/ppocr/utils/dict/ppocrv5_dict.txt" \
        "$directory/dict.txt" \
        d1979e9f794c464c0d2e0b70a7fe14dd978e9dc644c0e71f14158cdf8342af1b
    install_licenses "$directory"
    cat > "$directory/pack.json" <<'EOF'
{
  "model_id": "ppocrv5-server",
  "language": "zh+en",
  "license": "Apache-2.0",
  "det_model": "det.onnx",
  "rec_model": "rec.onnx",
  "dictionary": "dict.txt",
  "det_input_size": 960,
  "det_fast_input_size": 960,
  "rec_width": 320
}
EOF
}

echo "Installing OCR model packs into $DEST"
case "$TIER" in
    low) install_low ;;
    medium) install_medium ;;
    high) install_high ;;
    all)
        install_low
        install_medium
        install_high
        ;;
esac

echo
echo "Installed model packs:"
du -sh "$DEST"/low "$DEST"/medium "$DEST"/high 2>/dev/null || true
echo
echo "Enable OCR (ONNX) in Edit > Preferences > Plugins and choose the tier in its Settings page."
echo "Low is fastest, Medium is recommended, High is slow but most accurate."
