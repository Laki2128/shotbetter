#!/bin/sh
# Runs the CLIP tokenizer reference test against a local model pack.
#
# Usage: labeld/tests/run-tokenizer-test.sh /path/to/pack

set -eu

if [ "$#" -ne 1 ]; then
    echo "usage: $0 /path/to/pack" >&2
    exit 2
fi

PACK="$1"
SCRIPT_DIR=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
REPO_ROOT=$(CDPATH= cd -- "$SCRIPT_DIR/../.." && pwd)

exec "$REPO_ROOT/labeld/shotbetter-labeld" --pack "$PACK" \
    --test-tokenizer "$SCRIPT_DIR/tokenizer_reference.json"
