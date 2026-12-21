/* SPDX-License-Identifier: GPL-3.0-or-later
 * Copyright 2026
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

/**
 * Library catalogue backups.
 *
 * A backup contains the SQLite catalogue (photo.db) and the user's settings
 * (settings.ini).  It deliberately does not contain the original photo files,
 * which usually live outside the library directory.
 *
 * The file is a small versioned container so it is plain enough to inspect and
 * strict enough to reject damaged or hostile input.  Layout:
 *
 *     SHOTBETTER-BACKUP 1
 *     app_version=0.10.1
 *     schema_version=17
 *     created=2026-11-18T12:34:56Z
 *     photo_count=1234
 *     entry=photo.db <size> <sha256>
 *     entry=settings.ini <size> <sha256>
 *
 *     <raw entry data, in the order the entries are listed>
 *
 * Restores are staged in <data>/restore and applied before the database is
 * opened on the next start, so a running process never has its database file
 * replaced underneath it.
 */
namespace Backup {

public const string MAGIC = "SHOTBETTER-BACKUP";
public const int FORMAT_VERSION = 1;
public const string EXTENSION = ".sbb";

private const string PHOTO_DB_NAME = "photo.db";
private const string SETTINGS_NAME = "settings.ini";
private const string PENDING_MARKER = "pending";
private const int BUFFER_SIZE = 128 * 1024;
private const int64 MAX_ENTRY_SIZE = (int64) 64 * 1024 * 1024 * 1024;

public class ManifestEntry : Object {
    public string name;
    public int64 size;
    public string sha256;

    public ManifestEntry(string name, int64 size, string sha256) {
        this.name = name;
        this.size = size;
        this.sha256 = sha256;
    }
}

public class Manifest : Object {
    public string app_version = "";
    public int schema_version = -1;
    public string created = "";
    public int photo_count = -1;
    public Gee.ArrayList<ManifestEntry> entries = new Gee.ArrayList<ManifestEntry>();
}

public static File get_photo_db_file() {
    return AppDirs.get_data_subdir("data").get_child(PHOTO_DB_NAME);
}

public static File get_settings_file() {
    return File.new_for_path(Path.build_filename(Environment.get_user_config_dir(),
        "shotbetter", SETTINGS_NAME));
}

public static File get_restore_dir() {
    return AppDirs.get_data_dir().get_child("restore");
}

// Removes everything staging may have created, including a partial file from a
// failed import.  A marker is only meaningful while a complete, validated
// catalogue is present next to it.
private static void clear_staging() {
    File restore_dir = get_restore_dir();
    remove_if_exists(restore_dir.get_child(PENDING_MARKER));
    remove_if_exists(restore_dir.get_child(PHOTO_DB_NAME));
    remove_if_exists(restore_dir.get_child(PHOTO_DB_NAME + "-wal"));
    remove_if_exists(restore_dir.get_child(PHOTO_DB_NAME + "-shm"));
    remove_if_exists(restore_dir.get_child(SETTINGS_NAME));

    try {
        if (restore_dir.query_exists(null))
            restore_dir.delete(null);
    } catch (Error err) {
        warning("Unable to remove the restore directory: %s", err.message);
    }
}

private static void remove_if_exists(File file) {
    try {
        if (file.query_exists(null))
            file.delete(null);
    } catch (Error err) {
        warning("Unable to remove %s: %s", file.get_path(), err.message);
    }
}

private static void close_quietly(InputStream stream) {
    try {
        stream.close(null);
    } catch (Error err) {
        // The stream is already being torn down; a close error adds nothing.
    }
}

private static bool is_allowed_entry_name(string name) {
    return name == PHOTO_DB_NAME || name == SETTINGS_NAME;
}

/**
 * Copies source to destination through a temporary file so an interrupted or
 * failed copy never leaves a half-written destination behind.
 */
public static bool copy_file(File source, File destination, out string? error_message) {
    error_message = null;

    string destination_path = destination.get_path();
    if (destination_path == null) {
        error_message = _("Destination is not a local file");
        return false;
    }

    File temp = File.new_for_path(destination_path + ".tmp");
    remove_if_exists(temp);

    try {
        source.copy(temp, FileCopyFlags.OVERWRITE, null, null);
    } catch (Error err) {
        error_message = err.message;
        remove_if_exists(temp);
        return false;
    }

    if (FileUtils.rename(temp.get_path(), destination_path) != 0) {
        error_message = _("Unable to move the temporary file into place");
        remove_if_exists(temp);
        return false;
    }

    return true;
}

/**
 * Moves a file, falling back to copy-and-delete when the two locations are on
 * different filesystems.  Used for settings, which may be on another mount
 * than the library.
 */
private static bool move_file(File source, File destination, out string? error_message) {
    error_message = null;

    if (FileUtils.rename(source.get_path(), destination.get_path()) == 0)
        return true;

    if (!copy_file(source, destination, out error_message))
        return false;

    try {
        source.delete(null);
    } catch (Error err) {
        // The copy succeeded, so report success; the stale source is only
        // clutter in the staging directory.
        warning("Unable to remove %s after copying: %s", source.get_path(), err.message);
    }

    return true;
}

private static bool hash_file(File file, out string? digest, out int64 size,
    out string? error_message) {
    digest = null;
    size = 0;
    error_message = null;

    try {
        FileInputStream input = file.read(null);
        Checksum checksum = new Checksum(ChecksumType.SHA256);
        uint8[] buffer = new uint8[BUFFER_SIZE];
        ssize_t got;
        while ((got = input.read(buffer, null)) > 0) {
            checksum.update(buffer[0:(int) got], (size_t) got);
            size += (int64) got;
        }
        input.close(null);

        digest = checksum.get_string().down();
        return true;
    } catch (Error err) {
        error_message = err.message;
        return false;
    }
}

private static bool write_manifest(DataOutputStream output, Manifest manifest,
    out string? error_message) {
    error_message = null;

    try {
        output.put_string("%s %d\n".printf(MAGIC, FORMAT_VERSION));
        output.put_string("app_version=%s\n".printf(manifest.app_version));
        output.put_string("schema_version=%d\n".printf(manifest.schema_version));
        output.put_string("created=%s\n".printf(manifest.created));
        output.put_string("photo_count=%d\n".printf(manifest.photo_count));
        foreach (ManifestEntry entry in manifest.entries) {
            string line = "entry=%s %" + int64.FORMAT_MODIFIER + "d %s\n";
            output.put_string(line.printf(entry.name, entry.size, entry.sha256));
        }
        output.put_string("\n");
        return true;
    } catch (Error err) {
        error_message = err.message;
        return false;
    }
}

private static bool copy_contents(File source, DataOutputStream output,
    out string? error_message) {
    error_message = null;

    try {
        FileInputStream input = source.read(null);
        uint8[] buffer = new uint8[BUFFER_SIZE];
        ssize_t got;
        while ((got = input.read(buffer, null)) > 0)
            output.write(buffer[0:(int) got], null);
        input.close(null);
        return true;
    } catch (Error err) {
        error_message = err.message;
        return false;
    }
}

/**
 * Writes a catalogue backup to destination.  The destination is replaced
 * atomically; an existing file is only removed once the new one is complete.
 */
public static bool export_to(File destination, out string? error_message) {
    error_message = null;

    File db = get_photo_db_file();
    if (!db.query_exists(null)) {
        error_message = _("There is no photo catalogue to back up.");
        return false;
    }

    // Fold the write-ahead log back into photo.db so the copy is complete.  A
    // failed checkpoint would silently produce an out-of-date backup, so stop.
    if (!DatabaseTable.checkpoint()) {
        error_message = _("Unable to prepare the catalogue for backup.");
        return false;
    }

    string app_version = Resources.APP_VERSION;
    int schema_version = VersionTable.get_instance().get_version(out app_version);
    if (schema_version < 0)
        schema_version = DatabaseTable.SCHEMA_VERSION;

    Manifest manifest = new Manifest();
    manifest.app_version = app_version;
    manifest.schema_version = schema_version;
    manifest.created = new DateTime.now_local().format("%Y-%m-%dT%H:%M:%S%z");
    manifest.photo_count = PhotoTable.get_instance().get_row_count();

    string[] names = { PHOTO_DB_NAME, SETTINGS_NAME };
    foreach (string name in names) {
        File source = (name == PHOTO_DB_NAME) ? db : get_settings_file();
        if (!source.query_exists(null))
            continue;

        string? digest;
        int64 size;
        if (!hash_file(source, out digest, out size, out error_message))
            return false;

        manifest.entries.add(new ManifestEntry(name, size, digest));
    }

    string destination_path = destination.get_path();
    if (destination_path == null) {
        error_message = _("Destination is not a local file");
        return false;
    }

    File temp = File.new_for_path(destination_path + ".part");
    remove_if_exists(temp);

    DataOutputStream? output = null;
    try {
        output = new DataOutputStream(temp.replace(null, false, FileCreateFlags.NONE, null));

        if (!write_manifest(output, manifest, out error_message))
            throw new IOError.FAILED(error_message ?? _("Unable to write the backup header"));

        foreach (ManifestEntry entry in manifest.entries) {
            File source = (entry.name == PHOTO_DB_NAME) ? db : get_settings_file();
            if (!copy_contents(source, output, out error_message))
                throw new IOError.FAILED(error_message ?? _("Unable to read a backup entry"));
        }

        output.close(null);
        output = null;
    } catch (Error err) {
        error_message = err.message;
        if (output != null) {
            try {
                output.close(null);
            } catch (Error close_err) {
                // The stream is already failing; the original error is more useful.
            }
        }
        remove_if_exists(temp);
        return false;
    }

    if (FileUtils.rename(temp.get_path(), destination_path) != 0) {
        error_message = _("Unable to move the temporary backup into place");
        remove_if_exists(temp);
        return false;
    }

    return true;
}

private static bool parse_header(DataInputStream input, out Manifest? manifest,
    out string? error_message) {
    manifest = null;
    error_message = null;

    try {
        string? magic_line = input.read_line_utf8();
        if (magic_line == null) {
            error_message = _("This is not a Shotbetter backup file.");
            return false;
        }

        string[] magic_parts = magic_line.split(" ", 2);
        int format_version = -1;
        if (magic_parts.length != 2 || magic_parts[0] != MAGIC
            || !int.try_parse(magic_parts[1], out format_version)) {
            error_message = _("This is not a Shotbetter backup file.");
            return false;
        }

        if (format_version > FORMAT_VERSION) {
            error_message = _("This backup was created by a newer version of Shotbetter.");
            return false;
        }

        Manifest result = new Manifest();
        bool saw_blank_line = false;
        while (true) {
            string? line = input.read_line_utf8();
            if (line == null) {
                error_message = _("The backup file is incomplete.");
                return false;
            }

            if (line.length == 0) {
                saw_blank_line = true;
                break;
            }

            int equals = line.index_of_char('=');
            if (equals <= 0) {
                error_message = _("The backup file has a malformed header.");
                return false;
            }

            string key = line.substring(0, equals);
            string value = line.substring(equals + 1);

            switch (key) {
                case "app_version":
                    result.app_version = value;
                break;

                case "schema_version":
                    if (!int.try_parse(value, out result.schema_version)) {
                        error_message = _("The backup file has an invalid schema version.");
                        return false;
                    }
                break;

                case "created":
                    result.created = value;
                break;

                case "photo_count":
                    if (!int.try_parse(value, out result.photo_count))
                        result.photo_count = -1;
                break;

                case "entry":
                    string[] parts = value.split(" ", 3);
                    if (parts.length != 3 || !is_allowed_entry_name(parts[0])) {
                        error_message = _("The backup file contains an unsupported entry.");
                        return false;
                    }

                    int64 entry_size;
                    if (!int64.try_parse(parts[1], out entry_size)
                        || entry_size < 0 || entry_size > MAX_ENTRY_SIZE) {
                        error_message = _("The backup file has an invalid entry size.");
                        return false;
                    }

                    if (parts[2].length != 64) {
                        error_message = _("The backup file has an invalid checksum.");
                        return false;
                    }

                    foreach (ManifestEntry existing in result.entries) {
                        if (existing.name == parts[0]) {
                            error_message = _("The backup file lists an entry twice.");
                            return false;
                        }
                    }

                    result.entries.add(new ManifestEntry(parts[0], entry_size, parts[2].down()));
                break;

                default:
                    // Unknown fields are ignored so newer minor formats stay readable.
                break;
            }
        }

        if (!saw_blank_line || result.entries.size == 0) {
            error_message = _("The backup file is empty.");
            return false;
        }

        manifest = result;
        return true;
    } catch (Error err) {
        error_message = err.message;
        return false;
    }
}

/**
 * Reads only the header of a backup, which is enough to show the user what
 * they are about to restore.
 */
public static bool read_manifest(File source, out Manifest? manifest,
    out string? error_message) {
    manifest = null;
    error_message = null;

    try {
        DataInputStream input = new DataInputStream(source.read(null));
        bool result = parse_header(input, out manifest, out error_message);
        input.close(null);

        return result;
    } catch (Error err) {
        error_message = err.message;
        return false;
    }
}

private static bool validate_catalogue(File db_file, out string? error_message) {
    error_message = null;

    Sqlite.Database? handle;
    int res = Sqlite.Database.open_v2(db_file.get_path(), out handle, Sqlite.OPEN_READONLY, null);
    if (res != Sqlite.OK) {
        error_message = _("The backup's photo catalogue could not be opened.");
        return false;
    }

    Sqlite.Statement? stmt;
    res = handle.prepare_v2("PRAGMA quick_check", -1, out stmt);
    if (res != Sqlite.OK || stmt.step() != Sqlite.ROW
        || stmt.column_text(0) != "ok") {
        error_message = _("The backup's photo catalogue is damaged.");
        handle = null;
        return false;
    }
    stmt = null;

    res = handle.prepare_v2("SELECT COUNT(*) FROM sqlite_master "
        + "WHERE type='table' AND name='PhotoTable'", -1, out stmt);
    if (res != Sqlite.OK || stmt.step() != Sqlite.ROW || stmt.column_int(0) < 1) {
        error_message = _("The backup does not contain a Shotbetter photo catalogue.");
        handle = null;
        return false;
    }
    stmt = null;

    res = handle.prepare_v2("SELECT schema_version FROM VersionTable "
        + "ORDER BY schema_version DESC LIMIT 1", -1, out stmt);
    if (res != Sqlite.OK || stmt.step() != Sqlite.ROW) {
        error_message = _("The backup does not contain a Shotbetter schema version.");
        handle = null;
        return false;
    }

    int schema_version = stmt.column_int(0);
    if (schema_version > DatabaseTable.SCHEMA_VERSION) {
        error_message = _("The backup was created by a newer version of Shotbetter "
            + "(schema %d, this version supports %d).").printf(schema_version,
            DatabaseTable.SCHEMA_VERSION);
        handle = null;
        return false;
    }

    stmt = null;
    handle = null;

    return true;
}

/**
 * Validates the backup and stages it for the next start.  Nothing in the
 * running catalogue is touched here; apply_pending_restore() does the swap.
 */
public static bool stage_restore(File source, out string? error_message) {
    error_message = null;

    Manifest? manifest;
    DataInputStream input;
    try {
        input = new DataInputStream(source.read(null));
    } catch (Error err) {
        error_message = err.message;
        return false;
    }

    bool success = parse_header(input, out manifest, out error_message);
    if (!success || manifest == null) {
        try {
            input.close(null);
        } catch (Error err) {
            // Already failing; keep the parse error.
        }
        return false;
    }

    if (manifest.schema_version < 0) {
        error_message = _("The backup does not contain a Shotbetter schema version.");
        try {
            input.close(null);
        } catch (Error err) {
            // Keep the more useful schema error.
        }
        return false;
    }

    if (manifest.schema_version > DatabaseTable.SCHEMA_VERSION) {
        error_message = _("The backup was created by a newer version of Shotbetter "
            + "(schema %d, this version supports %d).").printf(manifest.schema_version,
            DatabaseTable.SCHEMA_VERSION);
        try {
            input.close(null);
        } catch (Error err) {
            // Keep the more useful version error.
        }
        return false;
    }

    File restore_dir = get_restore_dir();
    File marker = restore_dir.get_child(PENDING_MARKER);

    // A previous failed attempt must not leave a partial staging directory.
    clear_staging();

    bool has_photo_db = false;
    try {
        if (!restore_dir.query_exists(null))
            restore_dir.make_directory_with_parents(null);
    } catch (Error err) {
        error_message = err.message;
        try {
            input.close(null);
        } catch (Error close_err) {
            // Keep the directory error.
        }
        clear_staging();
        return false;
    }

    uint8[] buffer = new uint8[BUFFER_SIZE];
    foreach (ManifestEntry entry in manifest.entries) {
        File destination = restore_dir.get_child(entry.name);
        FileOutputStream? output = null;
        Checksum checksum = new Checksum(ChecksumType.SHA256);

        try {
            output = destination.replace(null, false, FileCreateFlags.NONE, null);

            int64 remaining = entry.size;
            while (remaining > 0) {
                int64 wanted = remaining < (int64) buffer.length
                    ? remaining : (int64) buffer.length;
                ssize_t got = input.read(buffer[0:(int) wanted], null);
                if (got <= 0) {
                    error_message = _("The backup file ended unexpectedly.");
                    throw new IOError.FAILED(error_message);
                }

                checksum.update(buffer[0:(int) got], (size_t) got);
                size_t written;
                output.write_all(buffer[0:(int) got], out written, null);
                remaining -= (int64) got;
            }

            output.close(null);
            output = null;
        } catch (Error err) {
            if (error_message == null)
                error_message = err.message;
            if (output != null) {
                try {
                    output.close(null);
                } catch (Error close_err) {
                    // Keep the original error.
                }
            }
            remove_if_exists(destination);
            close_quietly(input);
            clear_staging();
            return false;
        }

        string? digest = checksum.get_string().down();
        if (digest != entry.sha256) {
            error_message = _("The backup file is damaged (checksum mismatch).");
            remove_if_exists(destination);
            close_quietly(input);
            clear_staging();
            return false;
        }

        if (entry.name == PHOTO_DB_NAME)
            has_photo_db = true;
    }

    try {
        input.close(null);
    } catch (Error err) {
        warning("Unable to close backup file: %s", err.message);
    }

    if (!has_photo_db) {
        error_message = _("The backup does not contain a photo catalogue.");
        clear_staging();
        return false;
    }

    // Opening a WAL database may leave journal files behind; they must not be
    // moved into the live data directory.
    File staged_db = restore_dir.get_child(PHOTO_DB_NAME);
    if (!validate_catalogue(staged_db, out error_message)) {
        clear_staging();
        return false;
    }
    remove_if_exists(restore_dir.get_child(PHOTO_DB_NAME + "-wal"));
    remove_if_exists(restore_dir.get_child(PHOTO_DB_NAME + "-shm"));

    try {
        FileUtils.set_contents(marker.get_path(), "1");
    } catch (Error err) {
        error_message = err.message;
        clear_staging();
        return false;
    }

    message("Staged library backup %s for restore on next start", source.get_path());
    return true;
}

/**
 * Applies a staged restore.  Called before the database is opened so the
 * process never sees a half-replaced catalogue.  On failure the current
 * catalogue is left untouched and the staging directory is cleaned up.
 */
public static void apply_pending_restore() {
    File restore_dir = get_restore_dir();
    File marker = restore_dir.get_child(PENDING_MARKER);
    if (!marker.query_exists(null))
        return;

    File staged_db = restore_dir.get_child(PHOTO_DB_NAME);
    if (!staged_db.query_exists(null)) {
        warning("Ignoring library restore: staged catalogue is missing");
        clear_staging();
        return;
    }

    string? error_message = null;
    if (!validate_catalogue(staged_db, out error_message)) {
        warning("Ignoring library restore: %s", error_message);
        clear_staging();
        return;
    }

    // Validating the staged catalogue above may have left journal files next to it.
    remove_if_exists(restore_dir.get_child(PHOTO_DB_NAME + "-wal"));
    remove_if_exists(restore_dir.get_child(PHOTO_DB_NAME + "-shm"));

    File data_dir = AppDirs.get_data_subdir("data");
    File current_db = data_dir.get_child(PHOTO_DB_NAME);
    File current_wal = data_dir.get_child(PHOTO_DB_NAME + "-wal");
    File current_shm = data_dir.get_child(PHOTO_DB_NAME + "-shm");

    string stamp = new DateTime.now_local().format("%Y%m%d-%H%M%S");
    File? kept_wal = null;
    File? kept_shm = null;

    // Copy rather than move the current catalogue, including any live WAL
    // sidecars, before touching the live files.  Recent commits may still
    // exist only in the WAL, so deleting it first can lose user data.
    if (current_db.query_exists(null)) {
        File kept_db = data_dir.get_child("%s.pre-restore-%s".printf(PHOTO_DB_NAME, stamp));
        if (!copy_file(current_db, kept_db, out error_message)) {
            warning("Unable to keep the current catalogue before restoring: %s", error_message);
            return;
        }

        if (current_wal.query_exists(null)) {
            kept_wal = File.new_for_path(kept_db.get_path() + "-wal");
            if (!copy_file(current_wal, kept_wal, out error_message)) {
                warning("Unable to keep the current catalogue WAL before restoring: %s",
                    error_message);
                return;
            }
        }
        if (current_shm.query_exists(null)) {
            kept_shm = File.new_for_path(kept_db.get_path() + "-shm");
            if (!copy_file(current_shm, kept_shm, out error_message)) {
                warning("Unable to keep the current catalogue shared memory before restoring: %s",
                    error_message);
                return;
            }
        }
        message("Previous catalogue kept as %s", kept_db.get_path());
    }

    // Only remove stale WAL/SHM files after the current catalogue and its WAL
    // are safely preserved.  They must not be applied to the restored catalogue.
    remove_if_exists(current_wal);
    remove_if_exists(current_shm);

    // Rename replaces the old photo.db atomically, so the next database open
    // always sees either the complete old catalogue or the complete new one.
    if (!move_file(staged_db, current_db, out error_message)) {
        warning("Unable to install the restored catalogue: %s", error_message);
        if (kept_wal != null && kept_wal.query_exists(null))
            copy_file(kept_wal, current_wal, null);
        if (kept_shm != null && kept_shm.query_exists(null))
            copy_file(kept_shm, current_shm, null);
        return;
    }

    File staged_settings = restore_dir.get_child(SETTINGS_NAME);
    if (staged_settings.query_exists(null)) {
        File settings = get_settings_file();
        if (settings.query_exists(null)) {
            File kept_settings = File.new_for_path(
                "%s.pre-restore-%s".printf(settings.get_path(), stamp));
            if (!copy_file(settings, kept_settings, out error_message))
                warning("Unable to keep the current settings: %s", error_message);
        }

        if (!move_file(staged_settings, settings, out error_message))
            warning("Unable to install the restored settings: %s", error_message);
    }

    clear_staging();

    message("Library backup restored");
}

}
