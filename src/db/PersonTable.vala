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

public class PersonRow : Object {
    public int64 id = 0;
    public string? name = null;
    public int face_count = 0;
    // In-memory only: distinct non-trashed photos, used by the People overview
    // and person header.  face_count remains the number of face detections.
    public int photo_count = 0;
    public int64 cover_face_id = -1;
    public bool hidden = false;
    public time_t created_at = 0;
    public double[] centroid = new double[0];
    public time_t time_created = 0;
    public time_t time_updated = 0;
}

/**
 * People (face clusters) in the library.
 *
 * A person is created automatically when a face cannot be matched to an
 * existing cluster.  Names are always user-assigned; clustering never invents
 * an identity.  Centroid vectors use the same embedding space as FaceTable and
 * are stored normalized.
 */
public class PersonTable : DatabaseTable {
    private static PersonTable? instance = null;

    // Canonical "a photo this person can show" predicate for a query where
    // FaceDetectionTable is aliased as f and PhotoTable as ph.  It matches the
    // main LibraryPhoto.global collection: the row exists, is online
    // ((flags & 8) == 0), not trashed ((flags & 4) == 0), not a skipped RAW row
    // (file_format 1), not inside a blocked folder, and the face itself is not
    // rejected.  Offline photos stay in the Missing Files view instead of
    // appearing in People counts/galleries.
    public static string photo_available_condition() {
        return "(COALESCE(ph.flags, 0) & 4) = 0 AND (COALESCE(ph.flags, 0) & 8) = 0 "
            + "AND ph.file_format != 1 AND f.state != 2"
            + Config.get_instance().blocked_folder_sql_condition("ph.filename");
    }

    // Photo -> space-separated named people, built lazily and invalidated by
    // person/face changes.  See get_names_for_photo().
    private Gee.HashMap<int64?, string>? photo_names_cache = null;
    private bool? has_named_people_cache = null;
    private uint64 names_generation = 0;
    
    private PersonTable() {
        set_table_name("PersonTable");
        
        // Legacy FaceTable rows are still copied and cleaned up with photos.
        // Ensure the optional table exists before those paths touch it.
        FaceTable.get_instance();
        
        Sqlite.Statement stmt;
        int res = db.prepare_v2("CREATE TABLE IF NOT EXISTS PersonTable ("
            + "id INTEGER PRIMARY KEY, "
            + "name TEXT, "
            + "face_count INTEGER DEFAULT 0, "
            + "centroid TEXT NOT NULL DEFAULT '', "
            + "time_created INTEGER, "
            + "time_updated INTEGER"
            + ")", -1, out stmt);
        assert(res == Sqlite.OK);
        if (stmt.step() != Sqlite.DONE)
            fatal("create PersonTable", res);
        
        if (!ensure_column("PersonTable", "hidden", "INTEGER DEFAULT 0",
            "PersonTable migration: adding hidden"))
            fatal("migrate PersonTable.hidden", 0);
        if (!ensure_column("PersonTable", "cover_face_id", "INTEGER",
            "PersonTable migration: adding cover_face_id"))
            fatal("migrate PersonTable.cover_face_id", 0);
        if (!ensure_column("PersonTable", "created_at", "INTEGER",
            "PersonTable migration: adding created_at"))
            fatal("migrate PersonTable.created_at", 0);
        
        // Older rows only had time_created.  Backfill once so new code can use
        // created_at consistently.
        db.exec("UPDATE PersonTable SET created_at=time_created "
            + "WHERE created_at IS NULL AND time_created IS NOT NULL");
        
        // Make sure the new face tables exist before any People query runs.
        FaceDetectionTable.get_instance();
        FaceConstraintTable.get_instance();
    }
    
    public static PersonTable get_instance() {
        if (instance == null)
            instance = new PersonTable();
        
        return instance;
    }
    
    
    
    /**
     * Adds a face that already belongs to a person, for example when a photo is
     * duplicated, without changing the face's person assignment.
     */
    public void add_existing_face(int64 person_id, double[] embedding)
        throws DatabaseError {
        PersonRow? person = get_stored(person_id);
        if (person == null)
            return;
        
        int count = person.face_count + 1;
        double[] sum = new double[embedding.length];
        for (int ctr = 0; ctr < embedding.length; ctr++) {
            double previous = (ctr < person.centroid.length)
                ? person.centroid[ctr] * person.face_count : 0.0;
            sum[ctr] = previous + embedding[ctr];
        }
        
        update_centroid(person_id, count, normalize(sum));
    }
    
    public void unassign_face(int64 person_id, double[] embedding) throws DatabaseError {
        invalidate_names_cache();
        PersonRow? person = get_stored(person_id);
        if (person == null)
            return;
        
        int count = person.face_count - 1;
        if (count <= 0) {
            if (person.name == null) {
                // Preserve the legacy cleanup behaviour for unnamed people:
                // keep any remaining FaceTable rows unassigned and ignored,
                // then drop the empty PersonTable row.
                Sqlite.Statement stmt;
                int res = db.prepare_v2("UPDATE FaceTable SET person_id=-1, "
                    + "confirmed=0, ignored=1 WHERE person_id=?", -1, out stmt);
                assert(res == Sqlite.OK);
                res = stmt.bind_int64(1, person_id);
                assert(res == Sqlite.OK);
                res = stmt.step();
                if (res != Sqlite.DONE)
                    throw_error("PersonTable.unassign_face.ignore", res);
                res = db.prepare_v2("DELETE FROM PersonTable WHERE id=?",
                    -1, out stmt);
                assert(res == Sqlite.OK);
                res = stmt.bind_int64(1, person_id);
                assert(res == Sqlite.OK);
                res = stmt.step();
                if (res != Sqlite.DONE)
                    throw_error("PersonTable.unassign_face.delete", res);
            } else {
                update_centroid(person_id, 0, new double[0]);
            }
            
            return;
        }
        
        double[] sum = new double[embedding.length];
        for (int ctr = 0; ctr < embedding.length; ctr++) {
            double previous = (ctr < person.centroid.length)
                ? person.centroid[ctr] * person.face_count : 0.0;
            sum[ctr] = previous - embedding[ctr];
        }
        
        update_centroid(person_id, count, normalize(sum));
    }
    
    
    public void set_hidden(int64 person_id, bool hidden) throws DatabaseError {
        invalidate_names_cache();
        Sqlite.Statement stmt;
        int res = db.prepare_v2("UPDATE PersonTable SET hidden=?, time_updated=? "
            + "WHERE id=?", -1, out stmt);
        assert(res == Sqlite.OK);
        res = stmt.bind_int(1, hidden ? 1 : 0);
        assert(res == Sqlite.OK);
        res = stmt.bind_int64(2, (int64) now_sec());
        assert(res == Sqlite.OK);
        res = stmt.bind_int64(3, person_id);
        assert(res == Sqlite.OK);
        res = stmt.step();
        if (res != Sqlite.DONE)
            throw_error("PersonTable.set_hidden", res);
    }
    
    
    public int64[] search_photos(string word) {
        int64[] ids = new int64[0];
        if (word.strip() == "")
            return ids;
        
        Sqlite.Statement stmt;
        int res = db.prepare_v2("SELECT DISTINCT f.photo_id FROM FaceDetectionTable f "
            + "JOIN PersonTable p ON p.id=f.person_id "
            + "WHERE p.hidden=0 AND p.name IS NOT NULL AND p.name <> '' "
            + "AND LOWER(p.name) LIKE ? ORDER BY f.photo_id", -1, out stmt);
        if (res != Sqlite.OK)
            return ids;
        
        res = stmt.bind_text(1, "%%%s%%".printf(word.strip().down()));
        if (res != Sqlite.OK)
            return ids;
        
        while (stmt.step() == Sqlite.ROW)
            ids += stmt.column_int64(0);
        
        return ids;
    }
    
    // photo_count uses the canonical available-photo predicate so it matches
    // PersonPage.load_photos(), cover selection and the key-photo chooser.
    // That excludes trash (4), offline (8), skipped RAW rows, blocked folders
    // and rejected faces.
    private static string people_columns() {
        return "p.id, p.name, p.hidden, "
            + "p.cover_face_id, COALESCE(p.created_at, p.time_created), "
            + "(SELECT COUNT(*) FROM FaceDetectionTable f WHERE f.person_id=p.id), "
            + "(SELECT COUNT(DISTINCT f.photo_id) FROM FaceDetectionTable f "
            + "JOIN PhotoTable ph ON ph.id=f.photo_id "
            + "WHERE f.person_id=p.id AND " + photo_available_condition() + "), "
            + "p.centroid, p.time_updated";
    }
    
    public Gee.ArrayList<PersonRow> get_people(bool include_hidden = false) {
        Gee.ArrayList<PersonRow> people = new Gee.ArrayList<PersonRow>();
        
        string query = "SELECT %s FROM PersonTable p".printf(people_columns());
        if (!include_hidden)
            query += " WHERE p.hidden=0";
        query += " ORDER BY p.name IS NULL, p.name COLLATE NOCASE, p.id";
        
        Sqlite.Statement stmt;
        int res = db.prepare_v2(query, -1, out stmt);
        assert(res == Sqlite.OK);
        
        while ((res = stmt.step()) == Sqlite.ROW)
            people.add(people_row_from_statement(stmt));
        
        return people;
    }
    
    public PersonRow? get_person(int64 person_id) {
        Sqlite.Statement stmt;
        int res = db.prepare_v2("SELECT %s FROM PersonTable p WHERE p.id=?".printf(
            people_columns()), -1, out stmt);
        assert(res == Sqlite.OK);
        res = stmt.bind_int64(1, person_id);
        assert(res == Sqlite.OK);
        
        return (stmt.step() == Sqlite.ROW) ? people_row_from_statement(stmt) : null;
    }
    
    public int64 create_person(string? name) throws DatabaseError {
        invalidate_names_cache();
        Sqlite.Statement stmt;
        int res = db.prepare_v2("INSERT INTO PersonTable "
            + "(name, hidden, cover_face_id, created_at, time_created, time_updated) "
            + "VALUES (?, 0, NULL, ?, ?, ?)", -1, out stmt);
        assert(res == Sqlite.OK);
        if (name != null)
            res = stmt.bind_text(1, name);
        else
            res = stmt.bind_null(1);
        assert(res == Sqlite.OK);
        int64 now = (int64) now_sec();
        res = stmt.bind_int64(2, now);
        assert(res == Sqlite.OK);
        res = stmt.bind_int64(3, now);
        assert(res == Sqlite.OK);
        res = stmt.bind_int64(4, now);
        assert(res == Sqlite.OK);
        res = stmt.step();
        if (res != Sqlite.DONE)
            throw_error("PersonTable.create_person", res);
        
        return db.last_insert_rowid();
    }
    
    public void set_name(int64 person_id, string? name) throws DatabaseError {
        invalidate_names_cache();
        Sqlite.Statement stmt;
        int res = db.prepare_v2("UPDATE PersonTable SET name=?, time_updated=? "
            + "WHERE id=?", -1, out stmt);
        assert(res == Sqlite.OK);
        if (name != null)
            res = stmt.bind_text(1, name);
        else
            res = stmt.bind_null(1);
        assert(res == Sqlite.OK);
        res = stmt.bind_int64(2, (int64) now_sec());
        assert(res == Sqlite.OK);
        res = stmt.bind_int64(3, person_id);
        assert(res == Sqlite.OK);
        res = stmt.step();
        if (res != Sqlite.DONE)
            throw_error("PersonTable.set_name", res);
    }
    
    public void set_cover(int64 person_id, int64 face_id) throws DatabaseError {
        Sqlite.Statement stmt;
        int res = db.prepare_v2("UPDATE PersonTable SET cover_face_id=?, "
            + "time_updated=? WHERE id=?", -1, out stmt);
        assert(res == Sqlite.OK);
        if (face_id >= 0)
            res = stmt.bind_int64(1, face_id);
        else
            res = stmt.bind_null(1);
        assert(res == Sqlite.OK);
        res = stmt.bind_int64(2, (int64) now_sec());
        assert(res == Sqlite.OK);
        res = stmt.bind_int64(3, person_id);
        assert(res == Sqlite.OK);
        res = stmt.step();
        if (res != Sqlite.DONE)
            throw_error("PersonTable.set_cover", res);
    }
    
    public void delete_person_row(int64 person_id) throws DatabaseError {
        invalidate_names_cache();
        Sqlite.Statement stmt;
        int res = db.prepare_v2("DELETE FROM PersonTable WHERE id=?", -1, out stmt);
        assert(res == Sqlite.OK);
        res = stmt.bind_int64(1, person_id);
        assert(res == Sqlite.OK);
        res = stmt.step();
        if (res != Sqlite.DONE)
            throw_error("PersonTable.delete_person_row", res);
    }
    
    public void restore_person(int64 person_id, string? name, bool hidden,
        int64 cover_face_id, time_t created_at) throws DatabaseError {
        invalidate_names_cache();
        Sqlite.Statement stmt;
        int res = db.prepare_v2("INSERT OR REPLACE INTO PersonTable "
            + "(id, name, hidden, cover_face_id, created_at, time_created, time_updated) "
            + "VALUES (?, ?, ?, ?, ?, ?, ?)", -1, out stmt);
        assert(res == Sqlite.OK);
        res = stmt.bind_int64(1, person_id);
        assert(res == Sqlite.OK);
        if (name != null)
            res = stmt.bind_text(2, name);
        else
            res = stmt.bind_null(2);
        assert(res == Sqlite.OK);
        res = stmt.bind_int(3, hidden ? 1 : 0);
        assert(res == Sqlite.OK);
        if (cover_face_id >= 0)
            res = stmt.bind_int64(4, cover_face_id);
        else
            res = stmt.bind_null(4);
        assert(res == Sqlite.OK);
        res = stmt.bind_int64(5, (int64) created_at);
        assert(res == Sqlite.OK);
        res = stmt.bind_int64(6, (int64) created_at);
        assert(res == Sqlite.OK);
        res = stmt.bind_int64(7, (int64) now_sec());
        assert(res == Sqlite.OK);
        res = stmt.step();
        if (res != Sqlite.DONE)
            throw_error("PersonTable.restore_person", res);
    }
    
    public string? get_names_for_photo(int64 photo_id) {
        // Keyword building calls this once per photo.  When no person has a
        // name (the common case for libraries without People use) this returns
        // without touching the database at all.  Otherwise the whole
        // photo -> names map is built with one query and kept until a people
        // action invalidates it.
        if (!has_named_people())
            return null;

        ensure_names_cache();
        string? cached = photo_names_cache.get(photo_id);

        return (is_string_empty(cached)) ? null : cached;
    }

    /**
     * Returns the ids of photos that carry at least one detected face.  Used
     * to refresh search keywords after people changes without walking the
     * whole library.
     */
    public Gee.HashSet<int64?> get_photo_ids_with_faces() {
        Gee.HashSet<int64?> ids = new Gee.HashSet<int64?>(Int64Keys.hash,
            Int64Keys.equal);
        Sqlite.Statement stmt;
        int res = db.prepare_v2("SELECT DISTINCT photo_id FROM FaceDetectionTable",
            -1, out stmt);
        if (res != Sqlite.OK)
            return ids;

        while (stmt.step() == Sqlite.ROW)
            ids.add(stmt.column_int64(0));

        return ids;
    }

    private bool has_named_people() {
        if (has_named_people_cache != null)
            return has_named_people_cache;

        Sqlite.Statement stmt;
        int res = db.prepare_v2("SELECT 1 FROM PersonTable WHERE hidden=0 "
            + "AND name IS NOT NULL AND name<>'' LIMIT 1", -1, out stmt);
        has_named_people_cache = (res == Sqlite.OK) && (stmt.step() == Sqlite.ROW);

        return has_named_people_cache;
    }

    private void ensure_names_cache() {
        if (photo_names_cache != null)
            return;

        photo_names_cache = new Gee.HashMap<int64?, string>(Int64Keys.hash,
            Int64Keys.equal);
        if (!has_named_people())
            return;

        Sqlite.Statement stmt;
        int res = db.prepare_v2("SELECT DISTINCT f.photo_id, p.name FROM PersonTable p "
            + "JOIN FaceDetectionTable f ON f.person_id=p.id "
            + "WHERE p.hidden=0 AND p.name IS NOT NULL AND p.name <> '' "
            + "ORDER BY f.photo_id, p.name COLLATE NOCASE", -1, out stmt);
        if (res != Sqlite.OK)
            return;

        int64 current_photo = -1;
        StringBuilder builder = new StringBuilder();
        while (stmt.step() == Sqlite.ROW) {
            int64 photo_id = stmt.column_int64(0);
            string? name = stmt.column_text(1);
            if (is_string_empty(name))
                continue;

            if (photo_id != current_photo) {
                if (current_photo >= 0 && builder.len > 0)
                    photo_names_cache.set(current_photo, builder.str);
                current_photo = photo_id;
                builder = new StringBuilder();
            }

            if (builder.len > 0)
                builder.append_c(' ');
            builder.append(name);
        }

        if (current_photo >= 0 && builder.len > 0)
            photo_names_cache.set(current_photo, builder.str);
    }

    /**
     * Drops the cached photo -> person names map.  Call after any change to
     * person names, visibility, deletion or face assignment.
     */
    public void invalidate_names_cache() {
        has_named_people_cache = null;
        photo_names_cache = null;
        names_generation++;
    }

    /**
     * Monotonic generation of the person-name caches.  Search filters can
     * compare it against their cached face-search matches to notice renames,
     * hides, deletes and reassignments.
     */
    public uint64 get_names_generation() {
        return names_generation;
    }
    
    public int64[] get_face_ids(int64 person_id) {
        return FaceDetectionTable.get_instance().get_face_ids_for_person(person_id);
    }
    
    private static PersonRow people_row_from_statement(Sqlite.Statement stmt) {
        PersonRow person = new PersonRow();
        person.id = stmt.column_int64(0);
        person.name = stmt.column_text(1);
        person.hidden = stmt.column_int(2) != 0;
        person.cover_face_id = stmt.column_type(3) == Sqlite.NULL
            ? -1 : stmt.column_int64(3);
        person.created_at = (time_t) stmt.column_int64(4);
        person.time_created = person.created_at;
        person.face_count = stmt.column_int(5);
        person.photo_count = stmt.column_int(6);
        person.centroid = FaceTable.decode_embedding(stmt.column_text(7));
        person.time_updated = (time_t) stmt.column_int64(8);
        
        return person;
    }
    
    private void update_centroid(int64 person_id, int count, double[] centroid)
        throws DatabaseError {
        Sqlite.Statement stmt;
        int res = db.prepare_v2("UPDATE PersonTable SET face_count=?, centroid=?, "
            + "time_updated=? WHERE id=?", -1, out stmt);
        assert(res == Sqlite.OK);
        res = stmt.bind_int(1, count);
        assert(res == Sqlite.OK);
        res = stmt.bind_text(2, FaceTable.encode_embedding(centroid));
        assert(res == Sqlite.OK);
        res = stmt.bind_int64(3, (int64) now_sec());
        assert(res == Sqlite.OK);
        res = stmt.bind_int64(4, person_id);
        assert(res == Sqlite.OK);
        res = stmt.step();
        if (res != Sqlite.DONE)
            throw_error("PersonTable.update_centroid", res);
    }
    
    // The legacy FaceTable remove/copy cleanup paths update the centroid and
    // count columns stored on PersonTable itself.  They are compatibility
    // helpers for old libraries, not the canonical People UI view.
    private const string STORED_PERSON_COLUMNS = "p.id, p.name, p.hidden, "
        + "p.cover_face_id, COALESCE(p.created_at, p.time_created), "
        + "p.face_count, p.centroid, p.time_updated";


    private PersonRow? get_stored(int64 person_id) {
        Sqlite.Statement stmt;
        int res = db.prepare_v2("SELECT " + STORED_PERSON_COLUMNS
            + " FROM PersonTable p WHERE p.id=?", -1, out stmt);
        if (res != Sqlite.OK)
            return null;
        res = stmt.bind_int64(1, person_id);
        assert(res == Sqlite.OK);
        return (stmt.step() == Sqlite.ROW) ? stored_row_from_statement(stmt) : null;
    }

    private static PersonRow stored_row_from_statement(Sqlite.Statement stmt) {
        PersonRow person = new PersonRow();
        person.id = stmt.column_int64(0);
        person.name = stmt.column_text(1);
        person.hidden = stmt.column_int(2) != 0;
        person.cover_face_id = stmt.column_type(3) == Sqlite.NULL
            ? -1 : stmt.column_int64(3);
        person.created_at = (time_t) stmt.column_int64(4);
        person.time_created = person.created_at;
        person.face_count = stmt.column_int(5);
        person.centroid = FaceTable.decode_embedding(stmt.column_text(6));
        person.time_updated = (time_t) stmt.column_int64(7);
        return person;
    }
    
    
    private static double[] normalize(double[] values) {
        return VectorMath.normalize(values, false);
    }
}
