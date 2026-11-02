#!/usr/bin/env python3
"""Assemble a Shotbetter label model pack from local files.

This is a development-only tool.  It never downloads anything and it is not
part of the application or plugin build.  It copies the supplied ONNX models
and CLIP tokenizer files into a directory and writes pack.json.

Requirements
------------
* image.onnx: a CLIP-compatible image encoder with a float input shaped
  [batch, 3, H, W] (or [batch, H, W, 3]) and one embedding output.
* text.onnx: the matching text encoder.  It should accept input_ids
  [batch, context_length] as int64, optionally attention_mask/token_type_ids,
  and produce either a [batch, embedding_dim] vector or token features.
* vocab.json and merges.txt: the CLIP BPE tokenizer files that belong to the
  same model.  Do not mix tokenizer files between models.

You can export a PyTorch CLIP checkpoint with Optimum (development machine
only; this tool does not run the export):

    optimum-cli export onnx --model ./local-clip-checkpoint ./onnx-export

Then pass ./onnx-export/vision_model.onnx, ./onnx-export/text_model.onnx and
the checkpoint's vocab.json/merges.txt here.  Model files are never committed
to the Shotbetter repository, and the pack directory must not be committed
either.

This software is licensed under the GNU Lesser General Public License
(version 2.1 or later).  See the COPYING file in this distribution.
"""

import argparse
import json
import os
import shutil
import sys


DEFAULT_MEAN = [0.48145466, 0.4578275, 0.40821073]
DEFAULT_STD = [0.26862954, 0.26130258, 0.27577711]


def parse_number_list(value, name):
    parts = [part.strip() for part in value.split(",") if part.strip()]
    try:
        numbers = [float(part) for part in parts]
    except ValueError:
        raise argparse.ArgumentTypeError(f"{name} must be comma-separated numbers")

    if len(numbers) not in (1, 3):
        raise argparse.ArgumentTypeError(f"{name} must have 1 or 3 numbers")

    return numbers


def main(argv):
    parser = argparse.ArgumentParser(
        description="Assemble a local Shotbetter label model pack (no downloads).")
    parser.add_argument("--image", required=True, help="CLIP image encoder ONNX file")
    parser.add_argument("--text", required=True, help="CLIP text encoder ONNX file")
    parser.add_argument("--vocab", required=True, help="CLIP vocab.json")
    parser.add_argument("--merges", required=True, help="CLIP merges.txt")
    parser.add_argument("--output", required=True, help="destination pack directory")
    parser.add_argument("--model-id", required=True,
                        help="stable identifier stored with every embedding")
    parser.add_argument("--embedding-dim", type=int, default=512)
    parser.add_argument("--image-input-size", type=int, default=224)
    parser.add_argument("--mean", default=",".join(str(v) for v in DEFAULT_MEAN),
                        help="comma-separated image mean (1 or 3 values)")
    parser.add_argument("--std", default=",".join(str(v) for v in DEFAULT_STD),
                        help="comma-separated image standard deviation (1 or 3 values)")
    parser.add_argument("--resize-mode", default="shortest_center_crop",
                        choices=["shortest_center_crop", "longest_center_crop", "stretch"])
    parser.add_argument("--context-length", type=int, default=77)
    parser.add_argument("--license", default="unknown",
                        help="licence of the model weights, copied into pack.json")
    parser.add_argument("--image-input", default="")
    parser.add_argument("--image-output", default="")
    parser.add_argument("--text-input", default="")
    parser.add_argument("--text-output", default="")
    parser.add_argument("--text-pool", default="eot",
                        choices=["eot", "mean", "first", "last"])
    parser.add_argument("--force", action="store_true",
                        help="replace an existing pack directory")
    args = parser.parse_args(argv)

    sources = {
        "image.onnx": args.image,
        "text.onnx": args.text,
        "vocab.json": args.vocab,
        "merges.txt": args.merges,
    }

    for destination_name, source in sources.items():
        if not os.path.isfile(source):
            parser.error(f"{destination_name} source does not exist: {source}")

    if args.embedding_dim <= 0:
        parser.error("--embedding-dim must be positive")
    if args.image_input_size <= 0:
        parser.error("--image-input-size must be positive")
    if args.context_length < 2:
        parser.error("--context-length must be at least 2")

    mean = parse_number_list(args.mean, "--mean")
    standard_deviation = parse_number_list(args.std, "--std")

    try:
        with open(args.vocab, "r", encoding="utf-8") as vocab_file:
            vocab = json.load(vocab_file)
    except (OSError, ValueError) as error:
        parser.error(f"unable to read vocab JSON: {error}")

    if not isinstance(vocab, dict) or not vocab:
        parser.error("vocab.json must be a non-empty JSON object")
    if "<|startoftext|>" not in vocab or "<|endoftext|>" not in vocab:
        parser.error("vocab.json is missing the CLIP start/end tokens")

    if os.path.exists(args.output):
        if not args.force:
            parser.error(f"output directory already exists: {args.output} (use --force)")
        if not os.path.isdir(args.output):
            parser.error(f"output path is not a directory: {args.output}")
        for name in list(sources.keys()) + ["pack.json"]:
            candidate = os.path.join(args.output, name)
            if os.path.isfile(candidate):
                os.unlink(candidate)
    else:
        os.makedirs(args.output)

    for destination_name, source in sources.items():
        destination = os.path.join(args.output, destination_name)
        if os.path.abspath(source) != os.path.abspath(destination):
            shutil.copy2(source, destination)

    pack = {
        "model_id": args.model_id,
        "embedding_dim": args.embedding_dim,
        "image_input_size": args.image_input_size,
        "mean": mean,
        "std": standard_deviation,
        "resize_mode": args.resize_mode,
        "context_length": args.context_length,
        "license": args.license,
    }

    for key in ("image_input", "image_output", "text_input", "text_output"):
        value = getattr(args, key)
        if value:
            pack[key] = value

    if args.text_pool != "eot":
        pack["text_pool"] = args.text_pool

    with open(os.path.join(args.output, "pack.json"), "w", encoding="utf-8") as pack_file:
        json.dump(pack, pack_file, indent=2, sort_keys=True)
        pack_file.write("\n")

    print(f"wrote label pack {args.model_id!r} to {args.output}")
    print("Remember: model weights and tokenizer files are not part of Shotbetter;"
          " keep their licence files with the pack.")


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
