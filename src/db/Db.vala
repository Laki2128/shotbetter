/* SPDX-License-Identifier: GPL-3.0-or-later
 * Copyright 2011 Yorba Foundation
 *
 * This program is free software: you can redistribute it and/or modify
 * it under the terms of the GNU General Public License as published by
 * the Free Software Foundation, either version 3 of the License, or
 * (at your option) any later version.
 *
 * This program is distributed in the hope that it will be useful,
 * but WITHOUT ANY WARRANTY; without even the implied warranty of
 * MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE.  See the
 * GNU General Public License for more details.
 *
 * You should have received a copy of the GNU General Public License
 * along with this program.  If not, see <https://www.gnu.org/licenses/>.
 */

namespace Db {

public const string IN_MEMORY_NAME = ":memory:";

private string? filename = null;

// Passing null as the db_file will create an in-memory, non-persistent database.
public void preconfigure(File? db_file) {
    filename = (db_file != null) ? db_file.get_path() : IN_MEMORY_NAME;
}

// Returns the on-disk catalogue path, or null before preconfigure() or for an
// in-memory database.  A worker may open its own connection to this path; it
// must never touch DatabaseTable.db from another thread.
public string? get_filename() {
    if (filename == null || filename == IN_MEMORY_NAME)
        return null;

    return filename;
}

public void init() throws Error {
    assert(filename != null);
    
    DatabaseTable.init(filename);
}

public void terminate() {
    DatabaseTable.terminate();
}

public enum VerifyResult {
    OK,
    FUTURE_VERSION,
    UPGRADE_ERROR,
    NO_UPGRADE_AVAILABLE
}

public VerifyResult verify_database(out string app_version, out int schema_version) {
    VersionTable version_table = VersionTable.get_instance();
    schema_version = version_table.get_version(out app_version);
    
    if (schema_version >= 0)
        debug("Database schema version %d created by app version %s", schema_version, app_version);
    
    if (schema_version == -1) {
        // no version set, do it now (tables will be created on demand)
        debug("Creating database schema version %d for app version %s", DatabaseTable.SCHEMA_VERSION,
            Resources.APP_VERSION);
        version_table.set_version(DatabaseTable.SCHEMA_VERSION, Resources.APP_VERSION);
        app_version = Resources.APP_VERSION;
        schema_version = DatabaseTable.SCHEMA_VERSION;
    } else if (schema_version > DatabaseTable.SCHEMA_VERSION) {
        // Back to the future
        return Db.VerifyResult.FUTURE_VERSION;
    } else if (schema_version < DatabaseTable.SCHEMA_VERSION) {
        // Past is present
        VerifyResult result = upgrade_database(schema_version);
        if (result != VerifyResult.OK)
            return result;
    }
    
    return VerifyResult.OK;
}

private VerifyResult upgrade_database(int version) {
    assert(version < DatabaseTable.SCHEMA_VERSION);
    
    // No upgrade available from version 1.
    if (version == 1)
        return VerifyResult.NO_UPGRADE_AVAILABLE;

    int starting_version = version;
    
    message("Upgrading database from schema version %d to %d", version, DatabaseTable.SCHEMA_VERSION);
    
    //
    // Version 2: For all intents and purposes, the baseline schema version.
    // * Removed start_time and end_time from EventsTable
    //
    
    //
    // Version 3:
    // * Added flags column to PhotoTable
    //
    
    if (!DatabaseTable.has_column("PhotoTable", "flags")) {
        message("upgrade_database: adding flags column to PhotoTable");
        if (!DatabaseTable.add_column("PhotoTable", "flags", "INTEGER DEFAULT 0"))
            return VerifyResult.UPGRADE_ERROR;
    }
    
    version = 3;
    
    //
    // ThumbnailTable(s) removed.
    //
    
    //
    // Version 4:
    // * Added file_format column to PhotoTable
    //
    
    if (!DatabaseTable.has_column("PhotoTable", "file_format")) {
        message("upgrade_database: adding file_format column to PhotoTable");
        if (!DatabaseTable.add_column("PhotoTable", "file_format", "INTEGER DEFAULT 0"))
            return VerifyResult.UPGRADE_ERROR;
    }
    
    version = 4;
    
    //
    // Version 5:
    // * Added title column to PhotoTable
    //
    
    if (!DatabaseTable.has_column("PhotoTable", "title")) {
        message("upgrade_database: adding title column to PhotoTable");
        if (!DatabaseTable.add_column("PhotoTable", "title", "TEXT"))
            return VerifyResult.UPGRADE_ERROR;
    }
    
    version = 5;
    
    //
    // Version 6:
    // * Added backlinks column to PhotoTable
    //
    
    if (!DatabaseTable.has_column("PhotoTable", "backlinks")) {
        message("upgrade_database: adding backlinks column to PhotoTable");
        if (!DatabaseTable.add_column("PhotoTable", "backlinks", "TEXT"))
            return VerifyResult.UPGRADE_ERROR;
    }
    
    version = 6;
    
    //
    // * Ignore the exif_md5 column from PhotoTable.  Because removing columns with SQLite is
    //   painful, simply ignoring the column for now.  Keeping it up-to-date when possible in
    //   case a future requirement is discovered.
    //
    
    //
    // Version 7:
    // * Added BackingPhotoTable (which creates itself if needed)
    // * Added time_reimported and editable_id columns to PhotoTable
    //
    
    if (!DatabaseTable.has_column("PhotoTable", "time_reimported")) {
        message("upgrade_database: adding time_reimported column to PhotoTable");
        if (!DatabaseTable.add_column("PhotoTable", "time_reimported", "INTEGER"))
            return VerifyResult.UPGRADE_ERROR;
    }
    
    if (!DatabaseTable.has_column("PhotoTable", "editable_id")) {
        message("upgrade_database: adding editable_id column to PhotoTable");
        if (!DatabaseTable.add_column("PhotoTable", "editable_id", "INTEGER DEFAULT -1"))
            return VerifyResult.UPGRADE_ERROR;
    }
    
    version = 7;
    
    //
    // * Ignore the orientation column in BackingPhotoTable.  (See note above about removing
    //   columns from tables.)
    //
    
    //
    // Version 8:
    // * Added rating column to PhotoTable
    //

    if (!DatabaseTable.has_column("PhotoTable", "rating")) {
        message("upgrade_database: adding rating column to PhotoTable");
        if (!DatabaseTable.add_column("PhotoTable", "rating", "INTEGER DEFAULT 0"))
            return VerifyResult.UPGRADE_ERROR;
    }
    
    //
    // Version 9:
    // * Added metadata_dirty flag to PhotoTable.  Default to 1 rather than 0 on upgrades so
    //   changes to metadata prior to upgrade will be caught by MetadataWriter.
    //
    
    if (!DatabaseTable.has_column("PhotoTable", "metadata_dirty")) {
        message("upgrade_database: adding metadata_dirty column to PhotoTable");
        if (!DatabaseTable.add_column("PhotoTable", "metadata_dirty", "INTEGER DEFAULT 1"))
            return VerifyResult.UPGRADE_ERROR;
    }
    
    version = 9;
    
    //
    // Version 10:
    // * Added flags column to VideoTable
    //

    if (DatabaseTable.has_table("VideoTable") && !DatabaseTable.has_column("VideoTable", "flags")) {
        message("upgrade_database: adding flags column to VideoTable");
        if (!DatabaseTable.add_column("VideoTable", "flags", "INTEGER DEFAULT 0"))
            return VerifyResult.UPGRADE_ERROR;
    }

    version = 10;

    //
    // Version 11:
    // * Added primary_source_id column to EventTable
    //

    if (!DatabaseTable.has_column("EventTable", "primary_source_id")) {
        message("upgrade_database: adding primary_source_id column to EventTable");
        if (!DatabaseTable.add_column("EventTable", "primary_source_id", "INTEGER DEFAULT 0"))
            return VerifyResult.UPGRADE_ERROR;
    }
    
    version = 11;
    
    //
    // Version 12:
    // * Added reason column to TombstoneTable
    //
    
    if (!DatabaseTable.ensure_column("TombstoneTable", "reason", "INTEGER DEFAULT 0",
        "upgrade_database: adding reason column to TombstoneTable")) {
        return VerifyResult.UPGRADE_ERROR;
    }
    
    version = 12;

    //
    // Version 13:
    // * Added ocr_text column to PhotoTable for locally recognized text.
    //

    if (!DatabaseTable.ensure_column("PhotoTable", "ocr_text", "TEXT",
        "upgrade_database: adding ocr_text column to PhotoTable")) {
        return VerifyResult.UPGRADE_ERROR;
    }

    version = 13;

    //
    // Version 14:
    // * Added FaceDetectionTable for detected faces and FaceScanTable for the
    //   per-model scan ledger.  Both tables are created on demand by their
    //   table classes.  Legacy FaceTable/PersonTable rows are left untouched
    //   so an upgrade never discards data from an earlier build; only the
    //   cleanup and duplicate-copy helpers still touch those legacy tables.
    //

    FaceDetectionTable.get_instance();
    FaceScanTable.get_instance();

    version = 14;

    //
    // Version 15:
    // * PersonTable gained cover_face_id and created_at.
    // * FaceDetectionTable gained suggestion columns for the People stage.
    // * Added FaceConstraintTable for same-person and not-same-person facts.
    // The table constructors create the new columns/tables on demand; the
    // existing PersonTable.created_at values are backfilled from time_created.
    //

    PersonTable.get_instance();
    FaceDetectionTable.get_instance();
    FaceConstraintTable.get_instance();

    version = 15;

    //
    // Version 16:
    // * Added PhotoEmbeddingTable for local content-search image embeddings.
    // * Added LabelScanTable so each photo is embedded once per model.
    // Both tables are created on demand by their table classes.
    //

    PhotoEmbeddingTable.get_instance();
    LabelScanTable.get_instance();

    version = 16;

    //
    // Version 17:
    // * Added SearchRejectionTable for user "this is not a match" corrections.
    // The table is created on demand by its table class.
    //

    SearchRejectionTable.get_instance();

    version = 17;

    //
    // Version 17 (indexes only, no SCHEMA_VERSION bump):
    // * PhotoTable gained indexes on md5, thumbnail_md5 and exposure_time for
    //   duplicate detection, undated queries and date ordering.
    // * VideoTable gained an index on md5 for duplicate detection.
    // * LabelScanTable gained an index on scanned_at for get_latest_model_id().
    // The table constructors create them with CREATE INDEX IF NOT EXISTS.
    //

    //
    // Version 18:
    // * Removed the built-in OCR feature.  Drop the OCR line/FTS tables and the
    //   ocr_text column.  ALTER TABLE DROP COLUMN needs SQLite 3.35 or newer;
    //   on older builds the now-unused column is simply left in place.
    //

    if (SchemaUpgrade.should_remove_legacy_ocr(starting_version)) {
        DatabaseTable.drop_table("OcrFtsTable");
        DatabaseTable.drop_table("OcrLineTable");
        DatabaseTable.drop_table("OcrScanTable");
        if (DatabaseTable.has_column("PhotoTable", "ocr_text")
            && !DatabaseTable.drop_column("PhotoTable", "ocr_text")) {
            message("upgrade_database: leaving unused ocr_text column in PhotoTable");
        }
    }

    version = 18;

    //
    // Version 18 (tables only, no SCHEMA_VERSION bump):
    // * Added OcrLineTable for recognized lines, boxes, confidence and
    //   paragraph indices, plus its FTS5 trigram side table.
    // * Added OcrScanTable so each photo is scanned once per OCR engine key.
    // * Added CategoryLabelTable for cached category-vocabulary text vectors,
    //   keyed by model and vocabulary hash.
    // All tables are created on demand by their table classes; existing
    // ocr_text columns from the removed built-in OCR feature stay unused.
    //

    //
    // Version 19:
    // * Added quality to FaceDetectionTable so covers and clustering can
    //   prefer sharp, large, frontal detections.
    //

    if (!DatabaseTable.ensure_column("FaceDetectionTable", "quality",
        "REAL DEFAULT 0", "upgrade_database: adding quality column to FaceDetectionTable")) {
        return VerifyResult.UPGRADE_ERROR;
    }

    version = 19;

    //
    // Version 20:
    // * PhotoTable stores validated GPS coordinates and a per-photo scanned
    //   flag so the Places map can index a library without rereading EXIF.
    //

    if (!DatabaseTable.ensure_column("PhotoTable", "gps_latitude",
        "REAL", "upgrade_database: adding gps_latitude column to PhotoTable")) {
        return VerifyResult.UPGRADE_ERROR;
    }

    if (!DatabaseTable.ensure_column("PhotoTable", "gps_longitude",
        "REAL", "upgrade_database: adding gps_longitude column to PhotoTable")) {
        return VerifyResult.UPGRADE_ERROR;
    }

    if (!DatabaseTable.ensure_column("PhotoTable", "gps_scanned",
        "INTEGER DEFAULT 0", "upgrade_database: adding gps_scanned column to PhotoTable")) {
        return VerifyResult.UPGRADE_ERROR;
    }

    version = 20;

    //
    // Version 21:
    // * PhotoTable stores EXIF camera make/model, a normalized camera key and
    //   a per-photo scanned flag for camera search.  Existing photos are
    //   filled in by CameraIndexer on first use.
    //

    if (!DatabaseTable.ensure_column("PhotoTable", "camera_make", "TEXT",
        "upgrade_database: adding camera_make column to PhotoTable")) {
        return VerifyResult.UPGRADE_ERROR;
    }

    if (!DatabaseTable.ensure_column("PhotoTable", "camera_model", "TEXT",
        "upgrade_database: adding camera_model column to PhotoTable")) {
        return VerifyResult.UPGRADE_ERROR;
    }

    if (!DatabaseTable.ensure_column("PhotoTable", "camera_key", "TEXT",
        "upgrade_database: adding camera_key column to PhotoTable")) {
        return VerifyResult.UPGRADE_ERROR;
    }

    if (!DatabaseTable.ensure_column("PhotoTable", "camera_scanned",
        "INTEGER DEFAULT 0", "upgrade_database: adding camera_scanned column to PhotoTable")) {
        return VerifyResult.UPGRADE_ERROR;
    }

    // Constructor creates the camera_key index on the upgraded table.
    PhotoTable.get_instance();

    version = 21;

    assert(version == DatabaseTable.SCHEMA_VERSION);
    VersionTable.get_instance().update_version(version, Resources.APP_VERSION);
    
    message("Database upgrade to schema version %d successful", version);
    
    return VerifyResult.OK;
}

}

