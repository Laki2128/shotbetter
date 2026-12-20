#!/usr/bin/env python3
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

"""Populate an initialised Shotbetter library with a synthetic catalogue.

Usage:
    make-perf-library.py DATABASE [options]

The database must already exist and be at the current schema version.  The
easiest way to prepare it is to run the binary once with an empty --import:

    ./shotbetter --datadir=/tmp/perf/data --import=/tmp/perf/empty

Options:
    --photos N             number of PhotoTable rows (default 5000)
    --image PATH           image copied/hardlinked for every row
    --photo-dir DIR        directory that holds the generated files
    --events N             number of EventTable rows (default ceil(photos/200))
    --faces N              FaceDetectionTable rows to add
    --embeddings N         PhotoEmbeddingTable rows to add
    --embedding-dim D      vector size for embeddings (default 512)
    --ocr-fraction F       fraction of photos with OCR lines (default 0)
    --undated-fraction F   fraction with exposure_time = 0 (default 0.02)
    --model-id ID          model id used for embeddings/face scans
    --seed N               deterministic random seed (default 1)

The script never downloads or decodes image content: rows are backed by hard
links (or copies when linking fails) of one small fixture image.
"""

import argparse
import base64
import math
import os
import random
import sqlite3
import struct
import sys
import time

# A 1x1 transparent PNG, used only when no --image is supplied.
FALLBACK_PNG = base64.b64decode(
    "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mP8z8BQDwAEhQGAhKmMIQAAAABJRU5ErkJggg=="
)


def png_dimensions(data):
    if len(data) >= 24 and data[:8] == b"\x89PNG\r\n\x1a\n" and data[12:16] == b"IHDR":
        return struct.unpack(">II", data[16:24])
    return (1, 1)


def ensure_sample(image_path, photo_dir, count):
    """Create count image files backed by one source image.

    Returns the image dimensions and the first file path.
    """
    os.makedirs(photo_dir, exist_ok=True)
    if image_path and os.path.isfile(image_path):
        with open(image_path, "rb") as handle:
            source = handle.read()
    else:
        source = FALLBACK_PNG

    width, height = png_dimensions(source)

    source_path = os.path.join(photo_dir, "source.png")
    with open(source_path, "wb") as handle:
        handle.write(source)

    first_path = None
    for index in range(count):
        target = os.path.join(photo_dir, "photo_%06d.png" % index)
        if not os.path.exists(target):
            try:
                os.link(source_path, target)
            except OSError:
                with open(target, "wb") as handle:
                    handle.write(source)
        if first_path is None:
            first_path = target

    return width, height, first_path


def require_schema(connection):
    try:
        row = connection.execute(
            "SELECT schema_version FROM VersionTable ORDER BY schema_version DESC LIMIT 1"
        ).fetchone()
    except sqlite3.DatabaseError as error:
        raise SystemExit(
            "database is not an initialised Shotbetter library: %s" % error
        )
    if row is None:
        raise SystemExit("VersionTable is empty; initialise the library first")
    return int(row[0])


def photo_rows(args, width, height, first_path, photo_dir, event_ids):
    rng = random.Random(args.seed)
    filesize = os.path.getsize(first_path)
    base_time = 1200000000
    events = len(event_ids)
    paths = [os.path.join(photo_dir, "photo_%06d.png" % index) for index in range(args.photos)]

    rows = []
    for index in range(args.photos):
        exposure = 0 if rng.random() < args.undated_fraction else base_time + index * 3600
        event_index = index * events // max(args.photos, 1)
        if event_index >= events:
            event_index = events - 1
        event_id = event_ids[event_index] if event_ids else -1
        rows.append((
            paths[index],
            width,
            height,
            filesize,
            base_time + index * 3600,
            exposure,
            1,  # orientation: normal
            1,  # original_orientation: normal
            index // 500 + 1,  # import_id
            event_id,
            None,  # transformations
            "%032x" % (index + 1),
            "%032x" % (index + 0x10000001),
            "%032x" % (index + 0x20000001),
            base_time,
            0,  # flags: in library
            index % 6,  # rating
            2,  # PhotoFileFormat.PNG
            "Synthetic photo %d" % index,
            None,  # backlinks
            0,  # time_reimported
            -1,  # editable_id
            0,  # metadata_dirty
        ))
    return rows


def main():
    parser = argparse.ArgumentParser(description=__doc__,
                                     formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("database")
    parser.add_argument("--photos", type=int, default=5000)
    parser.add_argument("--image", default=None)
    parser.add_argument("--photo-dir", default=None)
    parser.add_argument("--events", type=int, default=None)
    parser.add_argument("--faces", type=int, default=0)
    parser.add_argument("--embeddings", type=int, default=0)
    parser.add_argument("--embedding-dim", type=int, default=512)
    parser.add_argument("--ocr-fraction", type=float, default=0.0)
    parser.add_argument("--undated-fraction", type=float, default=0.02)
    parser.add_argument("--model-id", default="perf-model")
    parser.add_argument("--seed", type=int, default=1)
    args = parser.parse_args()

    if args.photos <= 0:
        raise SystemExit("--photos must be positive")
    if args.ocr_fraction < 0.0 or args.ocr_fraction > 1.0:
        raise SystemExit("--ocr-fraction must be between 0 and 1")
    if args.undated_fraction < 0.0 or args.undated_fraction > 1.0:
        raise SystemExit("--undated-fraction must be between 0 and 1")

    if not os.path.exists(args.database):
        raise SystemExit("database does not exist: %s" % args.database)

    photo_dir = args.photo_dir
    if photo_dir is None:
        photo_dir = os.path.join(os.path.dirname(args.database), "..", "perf-photos")
    photo_dir = os.path.abspath(photo_dir)

    connection = sqlite3.connect(args.database)
    connection.row_factory = sqlite3.Row
    try:
        schema = require_schema(connection)
        existing = connection.execute("SELECT COUNT(*) FROM PhotoTable").fetchone()[0]
        if existing:
            raise SystemExit(
                "PhotoTable already has %d rows; point --datadir at a fresh library" % existing
            )

        events = args.events
        if events is None:
            events = max(1, (args.photos + 199) // 200)
        events = min(events, args.photos)

        started = time.time()
        width, height, first_path = ensure_sample(args.image, photo_dir, args.photos)
        print("perf-library: %d image files in %.2fs" % (args.photos, time.time() - started))

        # Events first so photo rows can point at real ids.
        now = int(time.time())
        event_ids = []
        connection.execute("BEGIN")
        for index in range(events):
            first_photo = index * args.photos // max(events, 1) + 1
            cursor = connection.execute(
                "INSERT INTO EventTable (name, primary_photo_id, time_created, primary_source_id) "
                "VALUES (?, ?, ?, ?)",
                ("Perf event %d" % index, -1, now + index,
                 "thumb%016x" % first_photo),
            )
            event_ids.append(cursor.lastrowid)

        rows = photo_rows(args, width, height, first_path, photo_dir, event_ids)
        connection.executemany(
            "INSERT INTO PhotoTable (filename, width, height, filesize, timestamp, exposure_time, "
            "orientation, original_orientation, import_id, event_id, transformations, md5, "
            "thumbnail_md5, exif_md5, time_created, flags, rating, file_format, title, backlinks, "
            "time_reimported, editable_id, metadata_dirty) "
            "VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)",
            rows,
        )
        connection.execute("COMMIT")
        print("perf-library: %d photos and %d events in %.2fs"
              % (args.photos, events, time.time() - started))

        if args.faces > 0:
            add_faces(connection, args, started)
        if args.embeddings > 0:
            add_embeddings(connection, args, started)
        if args.ocr_fraction > 0.0:
            add_ocr_lines(connection, args, started)

        connection.execute("ANALYZE")
        connection.commit()
        print("perf-library: schema version %d ready" % schema)
    finally:
        connection.close()


def add_faces(connection, args, started):
    rng = random.Random(args.seed + 1)
    count = min(args.faces, args.photos * 3)
    embedding = struct.pack("<128f", *[
        (rng.random() * 2.0 - 1.0) for _ in range(128)
    ])
    landmarks = "0.1,0.1,0.2,0.2,0.3,0.3,0.4,0.4,0.5,0.5"
    connection.execute("BEGIN")
    rows = []
    for index in range(count):
        photo_id = index % args.photos + 1
        rows.append((
            photo_id,
            0.25, 0.25, 0.2, 0.2,
            0.99,
            landmarks,
            embedding,
            None,  # person_id
            0,  # state AUTO
            args.model_id,
            int(time.time()),
        ))
    connection.executemany(
        "INSERT INTO FaceDetectionTable (photo_id, x, y, w, h, confidence, landmarks, "
        "embedding, person_id, state, model_id, created_at) "
        "VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)",
        rows,
    )
    connection.executemany(
        "INSERT OR IGNORE INTO FaceScanTable (photo_id, model_id, scanned_at) VALUES (?, ?, ?)",
        [(index + 1, args.model_id, int(time.time())) for index in range(args.photos)],
    )
    connection.execute("COMMIT")
    print("perf-library: %d faces in %.2fs" % (count, time.time() - started))


def add_embeddings(connection, args, started):
    rng = random.Random(args.seed + 2)
    count = min(args.embeddings, args.photos)
    dim = args.embedding_dim
    connection.execute("BEGIN")
    rows = []
    for index in range(count):
        vector = [rng.random() * 2.0 - 1.0 for _ in range(dim)]
        norm = math.sqrt(sum(value * value for value in vector)) or 1.0
        vector = [value / norm for value in vector]
        rows.append((
            index + 1,
            args.model_id,
            dim,
            struct.pack("<%df" % dim, *vector),
            int(time.time()),
        ))
    connection.executemany(
        "INSERT OR REPLACE INTO PhotoEmbeddingTable (photo_id, model_id, dim, vector, created_at) "
        "VALUES (?, ?, ?, ?, ?)",
        rows,
    )
    connection.executemany(
        "INSERT OR IGNORE INTO LabelScanTable (photo_id, model_id, scanned_at) VALUES (?, ?, ?)",
        [(index + 1, args.model_id, int(time.time())) for index in range(count)],
    )
    connection.execute("COMMIT")
    print("perf-library: %d embeddings (dim %d) in %.2fs"
          % (count, dim, time.time() - started))


def add_ocr_lines(connection, args, started):
    """Add one synthetic OCR line per selected photo.

    Every row uses the same engine key and paragraph so the fixture exercises
    the line table rather than the removed PhotoTable.ocr_text column.  The
    table is created on demand by the application, so skip cleanly when the
    library was initialised without an OCR provider.
    """
    tables = {row[0] for row in connection.execute(
        "SELECT name FROM sqlite_master WHERE type='table'")}
    if "OcrLineTable" not in tables:
        print("perf-library: OcrLineTable not present; skipping --ocr-fraction")
        return

    rng = random.Random(args.seed + 3)
    engine_key = "perf-engine"
    provider_id = "org.laki.shotbetter.ocr.perf"
    photo_ids = [index + 1 for index in range(args.photos)
                 if rng.random() < args.ocr_fraction]
    lines = [(photo_id, provider_id, engine_key, line_index,
              "synthetic recognized text line %d" % line_index)
             for photo_id in photo_ids for line_index in range(12)]
    connection.execute("BEGIN")
    connection.executemany(
        "INSERT INTO OcrLineTable (photo_id, provider_id, engine_key, block_index, "
        "paragraph_index, line_index, text, x, y, width, height, confidence, language) "
        "VALUES (?, ?, ?, 0, 0, ?, ?, 0.1, 0.1, 0.8, 0.1, 0.95, 'eng')",
        lines,
    )
    if "OcrFtsTable" in tables:
        connection.executemany(
            "INSERT INTO OcrFtsTable (text, photo_id, engine_key) VALUES (?, ?, ?)",
            [(line[4], line[0], line[2]) for line in lines],
        )
    connection.execute("COMMIT")
    print("perf-library: %d OCR lines over %d photos in %.2fs"
          % (len(lines), len(photo_ids), time.time() - started))


if __name__ == "__main__":
    main()
