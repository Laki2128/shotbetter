# shotbetter-labeld

`shotbetter-labeld` is the local, out-of-process CLIP-style embedding helper for
Shotbetter.  It is built only when OpenCV and the ONNX Runtime development files
are installed; the Vala application build never depends on it.

The helper reports raw normalized embeddings.  It does not know about the photo
library, search thresholds, ranking or user corrections.  Those decisions belong
to the Shotbetter host.

## Building

```sh
./build.sh all
# or, after setting up the legacy toolchain:
make -C labeld
```

If the dependencies are missing the build prints a skip message.  You can build
by hand with explicit paths:

```sh
make -C labeld \
    OPENCV_CFLAGS="$(pkg-config --cflags opencv4)" \
    OPENCV_LIBS="$(pkg-config --libs opencv4)" \
    ONNX_CFLAGS="-I/usr/include/onnxruntime" \
    ONNX_LIBS="-lonnxruntime"
```

## Model pack

A model pack is a directory that is **not** committed to this repository:

```text
pack.json
image.onnx
text.onnx
vocab.json
merges.txt
```

`pack.json` looks like this:

```json
{
  "model_id": "clip-vit-b32-laion2b",
  "embedding_dim": 512,
  "image_input_size": 224,
  "mean": [0.48145466, 0.4578275, 0.40821073],
  "std": [0.26862954, 0.26130258, 0.27577711],
  "resize_mode": "shortest_center_crop",
  "context_length": 77,
  "license": "MIT"
}
```

Only `model_id` and `embedding_dim` are required; the values above are the
defaults for the other fields.  `image_input_size` may be a number or a
`[height, width]` pair.  `resize_mode` may be `shortest_center_crop` (default) or `stretch`.

Optional fields are useful for ONNX exports with non-default tensor names or
outputs:

```json
{
  "image_model": "image.onnx",
  "text_model": "text.onnx",
  "vocab": "vocab.json",
  "merges": "merges.txt",
  "image_input": "pixel_values",
  "image_output": "image_embeds",
  "text_input": "input_ids",
  "text_output": "text_embeds",
  "text_pool": "eot"
}
```

`text_pool` is `eot` (default), `mean`, `first` or `last`, and is only used when
the text model returns a sequence of token features instead of a single vector.

The text encoder's integer input type is read from the ONNX graph, so packs
whose `input_ids` / `attention_mask` are `int32` (common for INT8-quantized
exports, e.g. the CLIP ViT-B/32 pack used by ReFra) work without extra
configuration.  The helper pads both tensors to `context_length` and sets the
attention mask to `1` up to and including the end-of-text token and `0` for the
padding, matching the reference tokenizer.

Every text prompt is embedded with prompt ensembling: `{q}`, `a photo of {q}`,
`a photo of a {q}` and `a close-up photo of {q}` are encoded, L2-normalized and
averaged.  Keep this in mind when writing category prompts; bare noun phrases
("dog", "mountain") work best.

The pack lookup order is:

1. `--pack DIR`
2. `$SHOTBETTER_LABEL_PACK`
3. `~/.local/share/shotbetter/models/labels/<id>/`
4. `/usr/local/share/shotbetter/models/labels/<id>/`
5. `/usr/share/shotbetter/models/labels/<id>/`

In the shared directories the first valid pack directory in sorted order is
used.

Use `tools/make-label-pack.py` to assemble a pack from local model files.  The
tool never downloads anything.

## Modes

```sh
shotbetter-labeld --pack DIR image photo.jpg
shotbetter-labeld --pack DIR text "red car"
shotbetter-labeld --pack DIR serve
shotbetter-labeld --probe
```

`image` and `text` print one JSON object with `model_id` and an L2-normalized
`embedding`.  `serve` is the persistent mode used by the plugin: one JSON
request per stdin line and one JSON response per stdout line.  Logs go to
stderr.

`--probe` prints the available ONNX Runtime providers and whether a pack was
found.  `--threads N` sets the ONNX intra-op thread count.

Exit codes: `0` success, `3` no model pack, `2` bad usage, other non-zero with
a message on stderr.

## Tokenizer test

`labeld/tests/tokenizer_reference.json` contains reference CLIP token IDs for a
set of strings.  Run it against a pack:

```sh
labeld/tests/run-tokenizer-test.sh /path/to/pack
```

The test is optional and requires no Python at runtime.

## Suitable models

These are examples only; check the model card and licence before redistributing
weights.  No model files are part of this repository.

- **Small:** `Xenova/clip-vit-base-patch32` (ONNX export, 512 dimensions,
  224 px, MIT according to its Hugging Face metadata) or LAION's
  `CLIP-ViT-B-32-laion2B-s34B-b79K` (MIT).  OpenAI's official CLIP repository
  is MIT-licensed; the Hugging Face `openai/clip-vit-base-patch32` model card
  does not declare a licence in its metadata, so verify it yourself.
- **Small, INT8:** the quantized CLIP ViT-B/32 encoders distributed by the
  ReFra Android gallery (`visual_quant.onnx` 88 MB, `textual_quant.onnx`
  64 MB, standard CLIP `vocab.json` / `merges.txt`).  They are 512-dimensional,
  224 px, exported by `onnxruntime.quant` with `int32` `input_ids` and an
  `attention_mask`.  Rename them to `image.onnx` / `text.onnx` (or set
  `image_model` / `text_model` in `pack.json`) and use model ID
  `clip-vit-b32-quant-int8`.  Measured on the same library they rank at least
  as well as the INT8 ViT-L/14 pack while using one third of the disk, and
  their scores spread across `0.15..0.32` instead of clustering below the old
  absolute floor.
- **Larger:** LAION `CLIP-ViT-L-14-laion2B-s32B-b82K` (768 dimensions, 224 px,
  MIT).  You may need to export it to ONNX yourself.
- **Not recommended for redistribution:** Apple MobileCLIP is published under
  the Apple AMLR licence, not an OSI open-source licence.
