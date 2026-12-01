# shotbetter-ocrd

`shotbetter-ocrd` is the local, out-of-process ONNX Runtime OCR helper for
Shotbetter.  It is built only when OpenCV and the ONNX Runtime development files
are installed; the Vala application build never depends on it.

The helper runs a DBNet-style text detector, a CTC recogniser and, when
present, an optional text-angle classifier.  It reports raw line boxes and
confidence values.  Paragraph grouping displayed by the host may refine the
supplied block/paragraph/line indices.  The helper never downloads anything and
never opens the Shotbetter database.

## Building

```sh
./build.sh all
# or, after setting up the legacy toolchain:
make -C ocrd
```

If OpenCV or the ONNX Runtime development files are missing, the build prints a
skip message.  Build by hand with explicit paths:

```sh
make -C ocrd \
    OPENCV_CFLAGS="$(pkg-config --cflags opencv4)" \
    OPENCV_LIBS="$(pkg-config --libs opencv4)" \
    ONNX_CFLAGS="-I/usr/include/onnxruntime" \
    ONNX_LIBS="-lonnxruntime"
```

## Model pack

A model pack is a directory that is **not** committed to this repository:

```text
pack.json
det.onnx
rec.onnx
cls.onnx        optional
dict.txt
LICENSE         upstream licence text for the weights
```

Minimal `pack.json`:

```json
{
  "model_id": "ppocrv5-mobile",
  "language": "en",
  "license": "Apache-2.0"
}
```

Only `model_id` is required; the model and dictionary names above are the
defaults.  Optional fields:

```json
{
  "det_model": "det.onnx",
  "rec_model": "rec.onnx",
  "cls_model": "cls.onnx",
  "dictionary": "dict.txt",
  "det_input_size": 960,
  "det_fast_input_size": 640,
  "det_mean": [0.485, 0.456, 0.406],
  "det_std": [0.229, 0.224, 0.225],
  "det_threshold": 0.3,
  "det_box_threshold": 0.6,
  "det_unclip_ratio": 1.6,
  "rec_height": 48,
  "rec_width": 320,
  "rec_mean": [0.5, 0.5, 0.5],
  "rec_std": [0.5, 0.5, 0.5],
  "cls_threshold": 0.9,
  "use_space_char": true
}
```

The defaults match the common PaddleOCR PP-OCR detection/recognition exports.
`dictionary` is a UTF-8 text file with one character per line; the CTC blank is
implicit and a trailing space is appended when `use_space_char` is true.
`det_model`, `rec_model` and `dictionary` must exist for the pack to be
considered usable.  An angle classifier is used only when `cls_model` exists.

The pack lookup order is:

1. `--models DIR`
2. `$SHOTBETTER_OCR_MODELS`
3. `<helper directory>/models`
4. the plugin module directory (`--module-dir`), then its parent's `ocrd/models`
5. `~/.local/share/shotbetter/models/ocr/`
6. `/usr/local/share/shotbetter/models/ocr/`
7. `/usr/share/shotbetter/models/ocr/`

A directory may be the pack itself (it contains `pack.json`) or a parent whose
`medium`, `low` or `high` subdirectory is a pack.  The plugin always passes an
exact tier directory, so switching tiers can never silently use another model.
Pointing the helper at the parent directory directly prefers `medium`.

### Model tiers

`tools/install-ocr-models.sh` installs three verified packs under
`~/.local/share/shotbetter/models/ocr/`:

| Tier | Models | Size | Notes |
| --- | --- | --- | --- |
| `low` | PP-OCRv4 mobile det + rec | ~15 MB | smallest and fastest |
| `medium` | PP-OCRv5 mobile det + rec | ~21 MB | recommended default |
| `high` | PP-OCRv5 server det + rec | ~165 MB | best accuracy, much slower |

The script verifies each file with SHA-256 and writes `pack.json` plus the
upstream Apache-2.0 licence files.  It needs `curl` or `wget`, but no Python or
model conversion tools.  The application and helper never download anything
themselves.

Keep the upstream licence file beside any distributed weights.  PaddleOCR's
PP-OCR models are published under Apache-2.0; verify the licence of the exact
export you install.

## Usage

```sh
shotbetter-ocrd --models ~/.local/share/shotbetter/models/ocr photo.jpg
shotbetter-ocrd --probe
```

`--fast` uses a smaller detection input and is meant for automatic background
scans.  `--threads N` sets the ONNX intra-op thread count.  `--probe` prints one
JSON status object and always exits `0`.

On success one JSON object is printed to stdout:

```json
{
  "model_id": "ppocrv5-mobile",
  "engine": "onnx",
  "language": "en",
  "width": 4000,
  "height": 3000,
  "lines": [
    {"text": "Total due", "confidence": 0.94,
     "x": 0.10, "y": 0.20, "w": 0.30, "h": 0.04,
     "block": 0, "paragraph": 0, "line": 0}
  ]
}
```

Boxes are normalized `0..1` in the orientation OpenCV decoded from the file
(EXIF orientation applied).  Diagnostics go to stderr.

Exit codes: `0` success, `2` usage error, `3` missing pack/models, `4`
unreadable image, `5` inference failure.

## Notes

- Decoding uses OpenCV, which applies EXIF orientation.  Do not apply the
  orientation a second time in the plugin.
- The recognition crop is padded to the pack's `rec_width`; keep the pack's
  dictionary and `use_space_char` consistent with the export.
- Set `SHOTBETTER_OCRD` to use a helper from a custom path, and
  `SHOTBETTER_OCR_MODELS` to point at a model directory.
