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

"""Create a minimal schema-version-12 library for the migration test.

Usage: make-old-v12.py DATABASE PHOTO_PATH

The fixture contains the tables the upgrade path touches at version 12 and one
catalogue row, so the test can prove both that columns/tables are added and
that existing data survives.
"""

import sqlite3
import sys


SCHEMA = """
CREATE TABLE VersionTable (
    id INTEGER PRIMARY KEY,
    schema_version INTEGER,
    app_version TEXT,
    user_data TEXT NULL
);
INSERT INTO VersionTable (id, schema_version, app_version) VALUES (1, 12, '0.10.1');

CREATE TABLE EventTable (
    id INTEGER PRIMARY KEY,
    name TEXT,
    primary_photo_id INTEGER,
    time_created INTEGER,
    primary_source_id TEXT
);

CREATE TABLE PhotoTable (
    id INTEGER PRIMARY KEY,
    filename TEXT UNIQUE NOT NULL,
    width INTEGER,
    height INTEGER,
    filesize INTEGER,
    timestamp INTEGER,
    exposure_time INTEGER,
    orientation INTEGER,
    original_orientation INTEGER,
    import_id INTEGER,
    event_id INTEGER,
    transformations TEXT,
    md5 TEXT,
    thumbnail_md5 TEXT,
    exif_md5 TEXT,
    time_created INTEGER,
    flags INTEGER DEFAULT 0,
    rating INTEGER DEFAULT 0,
    file_format INTEGER DEFAULT 0,
    title TEXT,
    backlinks TEXT,
    time_reimported INTEGER,
    editable_id INTEGER DEFAULT -1,
    metadata_dirty INTEGER DEFAULT 0
);
"""

PHOTO = """
INSERT INTO PhotoTable (
    id, filename, width, height, filesize, timestamp, exposure_time, orientation,
    original_orientation, import_id, event_id, time_created, file_format, rating,
    flags, editable_id, metadata_dirty
) VALUES (
    1, ?, 44, 24, 1234, 1000000, 1000000, 1, 1, 1, -1, 1000000, 3, 4, 0, -1, 0
);
"""


def main() -> int:
    if len(sys.argv) != 3:
        print(__doc__.strip(), file=sys.stderr)
        return 2

    database, photo_path = sys.argv[1], sys.argv[2]
    connection = sqlite3.connect(database)
    try:
        connection.executescript(SCHEMA)
        connection.execute(PHOTO, (photo_path,))
        connection.commit()
    finally:
        connection.close()

    return 0


if __name__ == "__main__":
    sys.exit(main())
