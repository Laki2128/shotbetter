#!/usr/bin/env python3
"""Populate an initialised Shotbetter library with a People test scenario.

Usage:
    make-people-library.py DATABASE [options]

The database must already exist and be at the current schema version.  The
easiest way to prepare it is to run the binary once with an empty --import:

    ./shotbetter --datadir=/tmp/people/data --import=/tmp/people/empty

The script then creates 15 photos, seven people and the face detections that
belong to them.  The scenario is deliberately small and deterministic so the
distinct-photo counts used by Stages 4-5 can be checked by hand:

    person            state       faces  distinct photos
    Alice             named       5      3  (3 faces in photo 1)
    Bob               named       3      2  (2 faces in photo 4)
    unnamed cluster   AUTO        4      4
    unnamed singleton AUTO        1      1
    Hidden Person     hidden      3      2  (2 faces in photo 12)
    Carol             named       2      2
    one-photo trio    AUTO        3      1  (3 faces in photo 15)

Examples:
    make-people-library.py /tmp/people/data/data/photo.db
    make-people-library.py DB --photos 20 --image photo.png --photo-dir DIR

The script only writes catalogue rows and image files; it never downloads or
decodes image content.
"""

import argparse
import base64
import math
import os
import random
import sqlite3
import struct
import time

# A 1x1 transparent PNG, used only when no --image is supplied.
FALLBACK_PNG = base64.b64decode(
    "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mP8z8BQDwAEhQGAhKmMIQAAAABJRU5ErkJggg=="
)

FACE_AUTO = 0
FACE_CONFIRMED = 1

# name, hidden, state, photo index -> face count.  Photo indexes are 1-based.
SCENARIO = [
    ("Alice", 0, FACE_CONFIRMED, {1: 3, 2: 1, 3: 1}),
    ("Bob", 0, FACE_CONFIRMED, {4: 2, 5: 1}),
    (None, 0, FACE_AUTO, {6: 1, 7: 1, 8: 1, 9: 1}),
    (None, 0, FACE_AUTO, {10: 1}),
    ("Hidden Person", 1, FACE_CONFIRMED, {11: 1, 12: 2}),
    ("Carol", 0, FACE_CONFIRMED, {13: 1, 14: 1}),
    (None, 0, FACE_AUTO, {15: 3}),
]
REQUIRED_PHOTOS = max(max(photos) for _, _, _, photos in SCENARIO)


def png_dimensions(data):
    if len(data) >= 24 and data[:8] == b"\x89PNG\r\n\x1a\n" and data[12:16] == b"IHDR":
        return struct.unpack(">II", data[16:24])
    return (1, 1)


def ensure_sample(image_path, photo_dir, count):
    """Create count image files backed by one source image."""
    os.makedirs(photo_dir, exist_ok=True)
    if image_path and os.path.isfile(image_path):
        with open(image_path, "rb") as handle:
            source = handle.read()
    else:
        source = FALLBACK_PNG

    width, height = png_dimensions(source)
    source_path = os.path.join(photo_dir, "people-source.png")
    with open(source_path, "wb") as handle:
        handle.write(source)

    first_path = None
    for index in range(count):
        target = os.path.join(photo_dir, "people_%06d.png" % index)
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

    tables = {entry[0] for entry in connection.execute(
        "SELECT name FROM sqlite_master WHERE type='table'")}
    if "PhotoTable" not in tables:
        raise SystemExit("library is missing PhotoTable; initialise it first")
    return int(row[0])


def ensure_tables(connection):
    """Create the face/person tables on demand, matching the application schema.

    A library initialised without a FACES provider has no face tables yet; the
    fixture is often the first thing to add rows, so it creates them itself.
    """
    connection.executescript(
        """
        CREATE TABLE IF NOT EXISTS PersonTable (
            id INTEGER PRIMARY KEY,
            name TEXT,
            face_count INTEGER DEFAULT 0,
            centroid TEXT NOT NULL DEFAULT '',
            time_created INTEGER,
            time_updated INTEGER,
            hidden INTEGER DEFAULT 0,
            cover_face_id INTEGER,
            created_at INTEGER
        );
        CREATE TABLE IF NOT EXISTS FaceDetectionTable (
            id INTEGER PRIMARY KEY,
            photo_id INTEGER NOT NULL,
            x REAL NOT NULL,
            y REAL NOT NULL,
            w REAL NOT NULL,
            h REAL NOT NULL,
            confidence REAL NOT NULL DEFAULT 0,
            landmarks TEXT NOT NULL DEFAULT '',
            embedding BLOB NOT NULL,
            person_id INTEGER,
            state INTEGER NOT NULL DEFAULT 0,
            model_id TEXT NOT NULL DEFAULT '',
            created_at INTEGER,
            suggested_person_id INTEGER DEFAULT -1,
            suggestion_score REAL DEFAULT 0
        );
        CREATE INDEX IF NOT EXISTS FaceDetectionPhotoIndex
            ON FaceDetectionTable (photo_id);
        CREATE INDEX IF NOT EXISTS FaceDetectionPersonIndex
            ON FaceDetectionTable (person_id);
        CREATE INDEX IF NOT EXISTS FaceDetectionStateIndex
            ON FaceDetectionTable (state);
        CREATE TABLE IF NOT EXISTS FaceScanTable (
            photo_id INTEGER NOT NULL,
            model_id TEXT NOT NULL,
            scanned_at INTEGER,
            PRIMARY KEY (photo_id, model_id)
        );
        CREATE TABLE IF NOT EXISTS FaceConstraintTable (
            id INTEGER PRIMARY KEY,
            face_a INTEGER NOT NULL,
            face_b INTEGER NOT NULL,
            kind INTEGER NOT NULL,
            UNIQUE (face_a, face_b, kind)
        );
        """
    )


def normalize(vector):
    norm = math.sqrt(sum(value * value for value in vector)) or 1.0
    return [value / norm for value in vector]


def encode_vector(vector):
    return " ".join("%.9g" % value for value in vector)


def person_vector(rng, noise=0.08):
    base = [rng.random() * 2.0 - 1.0 for _ in range(128)]
    return normalize([value + (rng.random() * 2.0 - 1.0) * noise for value in base])


def insert_photos(connection, args, width, height, first_path, photo_dir):
    filesize = os.path.getsize(first_path)
    base_time = 1200000000
    paths = [os.path.join(photo_dir, "people_%06d.png" % index)
             for index in range(args.photos)]
    rows = []
    for index in range(args.photos):
        rows.append((
            paths[index],
            width,
            height,
            filesize,
            base_time + index * 3600,
            base_time + index * 3600,
            1,  # orientation: normal
            1,  # original_orientation: normal
            1,  # import_id
            -1,  # event_id
            None,  # transformations
            "%032x" % (index + 1),
            "%032x" % (index + 0x10000001),
            "%032x" % (index + 0x20000001),
            base_time,
            0,  # flags: in library
            0,  # rating
            2,  # PhotoFileFormat.PNG
            "People fixture photo %d" % index,
            None,  # backlinks
            0,  # time_reimported
            -1,  # editable_id
            0,  # metadata_dirty
        ))

    connection.executemany(
        "INSERT INTO PhotoTable (filename, width, height, filesize, timestamp, exposure_time, "
        "orientation, original_orientation, import_id, event_id, transformations, md5, "
        "thumbnail_md5, exif_md5, time_created, flags, rating, file_format, title, backlinks, "
        "time_reimported, editable_id, metadata_dirty) "
        "VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)",
        rows,
    )


def insert_people(connection, args):
    rng = random.Random(args.seed)
    now = int(time.time())
    landmarks = "0.1,0.1,0.2,0.2,0.3,0.3,0.4,0.4,0.5,0.5"
    summary = []
    scanned_photos = set()

    for order, (name, hidden, state, photos) in enumerate(SCENARIO):
        centroid = person_vector(rng, 0.0) if photos else []
        face_count = sum(photos.values())
        cursor = connection.execute(
            "INSERT INTO PersonTable "
            "(name, face_count, centroid, time_created, time_updated, hidden, "
            "cover_face_id, created_at) VALUES (?, ?, ?, ?, ?, ?, NULL, ?)",
            (name, face_count, encode_vector(centroid), now + order, now + order,
             hidden, now + order),
        )
        person_id = cursor.lastrowid
        first_face_id = None
        face_ids = []

        for photo_index, count in sorted(photos.items()):
            photo_id = photo_index
            scanned_photos.add(photo_id)
            for face_index in range(count):
                confidence = 0.95 - 0.01 * (face_index + order)
                embedding = person_vector(rng, 0.05)
                cursor = connection.execute(
                    "INSERT INTO FaceDetectionTable "
                    "(photo_id, x, y, w, h, confidence, landmarks, embedding, "
                    "person_id, state, model_id, created_at) "
                    "VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)",
                    (
                        photo_id,
                        0.1 + 0.05 * face_index, 0.1 + 0.05 * face_index,
                        0.2, 0.2,
                        confidence,
                        landmarks,
                        struct.pack("<128f", *embedding),
                        person_id,
                        state,
                        args.model_id,
                        now + order,
                    ),
                )
                face_ids.append(cursor.lastrowid)
                if first_face_id is None:
                    first_face_id = cursor.lastrowid

        # Mirror what choose_cover() does when no cover is stored: the first
        # inserted face of the person.  One person keeps an explicit cover so
        # the batched cover query has to respect cover_face_id.
        if order == 1 and first_face_id is not None:
            connection.execute(
                "UPDATE PersonTable SET cover_face_id=? WHERE id=?",
                (first_face_id, person_id),
            )
        summary.append((name or "(unnamed)", hidden, state, face_count,
                        len(photos), person_id, face_ids))

    connection.executemany(
        "INSERT OR REPLACE INTO FaceScanTable (photo_id, model_id, scanned_at) "
        "VALUES (?, ?, ?)",
        [(photo_id, args.model_id, now) for photo_id in sorted(scanned_photos)],
    )

    # One not-same-person fact between the two unnamed groups, so Stages 4-5
    # can check that a later merge pass respects user constraints.
    unnamed = [entry for entry in summary if entry[0] == "(unnamed)"]
    if len(unnamed) >= 2 and unnamed[0][6] and unnamed[1][6]:
        face_a = min(unnamed[0][6][0], unnamed[1][6][0])
        face_b = max(unnamed[0][6][0], unnamed[1][6][0])
        connection.execute(
            "INSERT OR IGNORE INTO FaceConstraintTable (face_a, face_b, kind) "
            "VALUES (?, ?, 1)",
            (face_a, face_b),
        )

    return summary


def main():
    parser = argparse.ArgumentParser(
        description=__doc__,
        formatter_class=argparse.RawDescriptionHelpFormatter,
    )
    parser.add_argument("database")
    parser.add_argument("--photos", type=int, default=REQUIRED_PHOTOS)
    parser.add_argument("--image", default=None)
    parser.add_argument("--photo-dir", default=None)
    parser.add_argument("--model-id", default="people-fixture-model")
    parser.add_argument("--seed", type=int, default=7)
    args = parser.parse_args()

    if args.photos < REQUIRED_PHOTOS:
        raise SystemExit(
            "--photos must be at least %d for the fixture scenario" % REQUIRED_PHOTOS
        )
    if not os.path.exists(args.database):
        raise SystemExit("database does not exist: %s" % args.database)

    photo_dir = args.photo_dir
    if photo_dir is None:
        photo_dir = os.path.join(os.path.dirname(args.database), "..", "people-photos")
    photo_dir = os.path.abspath(photo_dir)

    connection = sqlite3.connect(args.database)
    try:
        schema = require_schema(connection)
        ensure_tables(connection)
        existing = connection.execute("SELECT COUNT(*) FROM PhotoTable").fetchone()[0]
        if existing:
            raise SystemExit(
                "PhotoTable already has %d rows; point --datadir at a fresh library"
                % existing
            )

        width, height, first_path = ensure_sample(args.image, photo_dir, args.photos)
        connection.execute("BEGIN")
        insert_photos(connection, args, width, height, first_path, photo_dir)
        summary = insert_people(connection, args)
        connection.execute("COMMIT")
        connection.execute("ANALYZE")
        connection.commit()

        print("people-fixture: schema version %d, %d photos, model %s"
              % (schema, args.photos, args.model_id))
        print("person              hidden  state  faces  photos  person_id")
        for name, hidden, state, face_count, photo_count, person_id, _ in summary:
            state_label = "confirmed" if state == FACE_CONFIRMED else "auto"
            print("%-19s %-7s %-6s %-6d %-7d %d"
                  % (name, "yes" if hidden else "no", state_label,
                     face_count, photo_count, person_id))
        print("people-fixture: expected distinct-photo counts are in the photos column")
    finally:
        connection.close()


if __name__ == "__main__":
    main()
