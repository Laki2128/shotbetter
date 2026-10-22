# Face recognition models

These ONNX models come from the OpenCV Zoo project:

- `face_detection_yunet_2023mar.onnx` — YuNet face detector.
  Source: https://github.com/opencv/opencv_zoo/tree/main/models/face_detection_yunet
  License: MIT, copyright (c) 2020 Shiqi Yu. See `LICENSE-YuNet`.
- `face_recognition_sface_2021dec.onnx` — SFace face recognizer.
  The int8 block-quantized variant is smaller but the block-quantized
  DequantizeLinear node is not supported by the OpenCV 4.10 DNN loader.
  Source: https://github.com/opencv/opencv_zoo/tree/main/models/face_recognition_sface
  License: Apache 2.0. See `LICENSE-SFace`.

The helper loads these files from the `models` directory next to the helper
executable. Also see https://docs.opencv.org/4.13.0/d0/dd4/tutorial_dnn_face.html
for the OpenCV detection and recognition API.

SHA-256 checksums:

```text
8f2383e4dd3cfbb4553ea8718107fc0423210dc964f9f4280604804ed2552fa4  face_detection_yunet_2023mar.onnx
0ba9fbfa01b5270c96627c4ef784da859931e02f04419c829e83484087c34e79  face_recognition_sface_2021dec.onnx
```
