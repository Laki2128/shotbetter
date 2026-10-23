# shotbetter-faced

`shotbetter-faced` is the local face detection and embedding helper used by the
**Face Analysis** plugin. It is a separate C++17/OpenCV executable so that a
model or native-library failure cannot take down the GTK application.

## Build

```sh
./build.sh all
```

The helper is built when OpenCV 4.5.4 or newer is available through
`pkg-config opencv4`. Otherwise the build prints a skip message and the rest of
Shotbetter still builds. To build only the helper:

```sh
make -C faced
```

## Models

The helper does not bundle model files. Install the following OpenCV Zoo
models in one of the search locations:

- `face_detection_yunet_2023mar.onnx` (YuNet, MIT)
- `face_recognition_sface_2021dec.onnx` (SFace, Apache-2.0)

Search order:

1. the directory passed with `--models`
2. `$SHOTBETTER_FACE_MODELS`
3. `~/.local/share/shotbetter/models/faces/`
4. `/usr/share/shotbetter/models/faces/`
5. `/usr/local/share/shotbetter/models/faces/`

Keep the upstream license files with the models when distributing them.

## Usage

```sh
shotbetter-faced --models ~/.local/share/shotbetter/models/faces photo.jpg
shotbetter-faced --probe
```

On success one JSON object is printed to stdout:

```json
{"model_id":"yunet-2023mar+sface-2021dec","image_w":4000,"image_h":3000,"faces":[]}
```

Diagnostics go to stderr. Exit codes: `0` success, `2` usage error, `3` missing
models, `4` unreadable image, `5` inference failure.
