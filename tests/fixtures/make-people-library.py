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

"""Populate an initialised Shotbetter library with a People test scenario.

Usage:
    make-people-library.py DATABASE [options]

The database must already exist and be at the current schema version.  The
easiest way to prepare it is to run the binary once with an empty --import:

    ./shotbetter --datadir=/tmp/people/data --import=/tmp/people/empty

The script then creates 24 photos, thirteen people and the face detections that
belong to them.  The scenario is deliberately small and deterministic so the
distinct-photo counts used by Stages 4-5 can be checked by hand:

    person            state       faces  distinct photos  available
    Alice             named       5      3                3  (3 faces in photo 1)
    Bob               named       3      2                2  (2 faces in photo 4)
    unnamed cluster   AUTO        4      4                4
    unnamed singleton AUTO        1      1                1
    Hidden Person     hidden      3      2                2  (2 faces in photo 12)
    Carol             named       2      2                2
    one-photo trio    AUTO        3      1                1  (3 faces in photo 15)
    Offline Only      named       1      1                0  (photo 16 is offline)
    Trashed Only      named       1      1                0  (photo 17 is trashed)
    Raw Only          named       1      1                0  (photo 18 is RAW)
    Cover Fallback    named       2      2                1  (cover points at offline photo 20)
    Rejected Only     named       2      2                2  (photos 21-22 rated rejected)
    Rejected Mix      named       2      2                2  (photo 23 rejected, 24 normal)

"available" follows the canonical People predicate: not trashed (flags 4),
not offline (flags 8), not RAW (file_format 1), and the face is not rejected.
A photo's own rejected rating does not make it unavailable, so Rejected Only
and Rejected Mix remain in People counts and must be visible on their person
pages.  Cover Fallback deliberately stores an explicit cover_face_id on its
offline face (photo 20) while another usable face exists on photo 19; the
cover query must fall back to photo 19.

Examples:
    make-people-library.py /tmp/people/data/data/photo.db
    make-people-library.py /tmp/people/data/data/photo.db --verify
    make-people-library.py DB --photos 24 --image photo.png --photo-dir DIR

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
    ("Offline Only", 0, FACE_CONFIRMED, {16: 1}),
    ("Trashed Only", 0, FACE_CONFIRMED, {17: 1}),
    ("Raw Only", 0, FACE_CONFIRMED, {18: 1}),
    ("Cover Fallback", 0, FACE_CONFIRMED, {19: 1, 20: 1}),
    ("Rejected Only", 0, FACE_CONFIRMED, {21: 1, 22: 1}),
    ("Rejected Mix", 0, FACE_CONFIRMED, {23: 1, 24: 1}),
]
REQUIRED_PHOTOS = max(max(photos) for _, _, _, photos in SCENARIO)

# Per-photo state overrides used by the availability/cover regressions.
# flags 4 is FLAG_TRASH, flags 8 is FLAG_OFFLINE, file_format 1 is RAW,
# and rating -1 is Rating.REJECTED (a rating, not an availability state).
PHOTO_OVERRIDES = {
    16: {"flags": 8},
    17: {"flags": 4},
    18: {"file_format": 1},
    20: {"flags": 8},
    21: {"rating": -1},
    22: {"rating": -1},
    23: {"rating": -1},
}

# Explicit cover_face_id -> photo index, for the people that have one.
COVER_BY_NAME = {
    "Bob": 4,
    "Cover Fallback": 20,
}


def photo_is_available(photo_index, state):
    if state == 2:  # FaceState.REJECTED
        return False
    override = PHOTO_OVERRIDES.get(photo_index, {})
    flags = override.get("flags", 0)
    if flags & 4 or flags & 8:
        return False
    if override.get("file_format", 2) == 1:
        return False
    return True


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
            quality REAL NOT NULL DEFAULT 0,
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
        photo_number = index + 1
        override = PHOTO_OVERRIDES.get(photo_number, {})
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
            override.get("flags", 0),  # flags: in library unless overridden
            override.get("rating", 0),  # rating
            override.get("file_format", 2),  # PhotoFileFormat.PNG unless overridden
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
        face_id_by_photo = {}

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
                if photo_index not in face_id_by_photo:
                    face_id_by_photo[photo_index] = cursor.lastrowid

        # Bob and Cover Fallback keep explicit covers.  Cover Fallback's cover
        # points at its offline photo 20 so the cover query has to fall back to
        # the valid face on photo 19.
        cover_photo = COVER_BY_NAME.get(name)
        if cover_photo is not None and cover_photo in face_id_by_photo:
            connection.execute(
                "UPDATE PersonTable SET cover_face_id=? WHERE id=?",
                (face_id_by_photo[cover_photo], person_id),
            )
        available_photos = [photo for photo in sorted(photos)
                            if photo_is_available(photo, state)]
        summary.append((name or "(unnamed)", hidden, state, face_count,
                        len(photos), person_id, face_ids, len(available_photos)))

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


def verify_fixture(connection, summary):
    """Assert canonical available counts and cover selection for the fixture."""
    canonical_condition = (
        "(COALESCE(ph.flags, 0) & 4) = 0 AND (COALESCE(ph.flags, 0) & 8) = 0 "
        "AND ph.file_format != 1 AND f.state != 2"
    )
    expected_by_id = {entry[5]: entry for entry in summary}

    for entry in summary:
        _name, _hidden, _state, _face_count, _raw_photos, person_id, _faces, expected_available = entry
        row = connection.execute(
            "SELECT COUNT(DISTINCT f.photo_id) FROM FaceDetectionTable f "
            "JOIN PhotoTable ph ON ph.id=f.photo_id "
            "WHERE f.person_id=? AND " + canonical_condition,
            (person_id,),
        ).fetchone()
        actual_available = int(row[0])
        if actual_available != expected_available:
            raise SystemExit(
                "people-fixture verify: person %d expected %d available photos, got %d"
                % (person_id, expected_available, actual_available)
            )

        faces = connection.execute(
            "SELECT f.id, f.photo_id, f.quality, f.confidence FROM FaceDetectionTable f "
            "JOIN PhotoTable ph ON ph.id=f.photo_id "
            "WHERE f.person_id=? AND " + canonical_condition,
            (person_id,),
        ).fetchall()
        explicit_row = connection.execute(
            "SELECT cover_face_id FROM PersonTable WHERE id=?", (person_id,)
        ).fetchone()
        explicit = -1 if explicit_row[0] is None else int(explicit_row[0])
        if expected_available == 0:
            if faces:
                raise SystemExit(
                    "people-fixture verify: person %d with no available photos has covers"
                    % person_id
                )
            continue

        def cover_key(face):
            face_id, _photo_id, quality, confidence = face
            return (0 if face_id == explicit else 1, -float(quality),
                    -float(confidence), face_id)

        chosen = sorted(faces, key=cover_key)[0]
        if explicit >= 0 and chosen[0] != explicit:
            # The explicit cover was unavailable and fell back to an available face.
            if chosen[1] not in {row[1] for row in faces}:
                raise SystemExit(
                    "people-fixture verify: person %d chose an unavailable cover"
                    % person_id
                )

    # Explicit expectations for the unavailable-photo and cover cases.
    for name in ("Offline Only", "Trashed Only", "Raw Only"):
        row = connection.execute(
            "SELECT id FROM PersonTable WHERE name=?", (name,)
        ).fetchone()
        assert row is not None
        person_id = row[0]
        entry = expected_by_id[person_id]
        if entry[7] != 0:
            raise SystemExit("people-fixture verify: %s unexpectedly available" % name)
        count = connection.execute(
            "SELECT COUNT(DISTINCT f.photo_id) FROM FaceDetectionTable f "
            "JOIN PhotoTable ph ON ph.id=f.photo_id "
            "WHERE f.person_id=? AND " + canonical_condition,
            (person_id,),
        ).fetchone()[0]
        if count != 0:
            raise SystemExit("people-fixture verify: %s count is %d, expected 0" % (name, count))

    # Rejected-rated photos are still available.  The person page must be able
    # to show them even though the shared toolbar defaults to Unrated or Higher.
    for name in ("Rejected Only", "Rejected Mix"):
        row = connection.execute(
            "SELECT id FROM PersonTable WHERE name=?", (name,)
        ).fetchone()
        if row is None:
            raise SystemExit("people-fixture verify: %s is missing" % name)
        entry = expected_by_id[row[0]]
        if entry[7] != 2:
            raise SystemExit(
                "people-fixture verify: %s expected 2 available photos, got %d"
                % (name, entry[7])
            )
    rejected_photos = connection.execute(
        "SELECT COUNT(*) FROM PhotoTable WHERE rating=-1 "
        "AND id IN (21, 22, 23)"
    ).fetchone()[0]
    if rejected_photos != 3:
        raise SystemExit(
            "people-fixture verify: rejected-rated fixture photos are missing"
        )

    cover_person = connection.execute(
        "SELECT id, cover_face_id FROM PersonTable WHERE name='Cover Fallback'"
    ).fetchone()
    if cover_person is None:
        raise SystemExit("people-fixture verify: Cover Fallback is missing")
    cover_faces = connection.execute(
        "SELECT f.id, f.photo_id, f.quality, f.confidence FROM FaceDetectionTable f "
        "JOIN PhotoTable ph ON ph.id=f.photo_id "
        "WHERE f.person_id=? AND " + canonical_condition,
        (cover_person[0],),
    ).fetchall()
    if len(cover_faces) != 1 or cover_faces[0][1] != 19:
        raise SystemExit(
            "people-fixture verify: Cover Fallback available faces should be photo 19, got %r"
            % (cover_faces,)
        )
    explicit_cover = cover_person[1]
    explicit_photo = connection.execute(
        "SELECT photo_id FROM FaceDetectionTable WHERE id=?", (explicit_cover,)
    ).fetchone()
    if explicit_photo is None or explicit_photo[0] != 20:
        raise SystemExit(
            "people-fixture verify: Cover Fallback explicit cover should be photo 20, got %r"
            % (explicit_photo,)
        )
    print("people-fixture: canonical count and cover checks passed")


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
    parser.add_argument("--verify", action="store_true",
                        help="assert canonical counts and cover selection after inserting")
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
        print("person              hidden  state  faces  photos  available  person_id")
        for entry in summary:
            name, hidden, state, face_count, photo_count, person_id, _, available = entry
            state_label = "confirmed" if state == FACE_CONFIRMED else "auto"
            print("%-19s %-7s %-6s %-6d %-7d %-10d %d"
                  % (name, "yes" if hidden else "no", state_label,
                     face_count, photo_count, available, person_id))
        print("people-fixture: expected distinct-photo counts are in the photos/available columns")
        if args.verify:
            verify_fixture(connection, summary)
    finally:
        connection.close()


if __name__ == "__main__":
    main()
