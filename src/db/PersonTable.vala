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
    public const double DEFAULT_THRESHOLD = 0.45;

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
        
        // Person queries join/count FaceTable rows.  Make sure that optional
        // table exists before the first query runs; otherwise opening People
        // before any face scan would fail with "no such table: FaceTable".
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
     * People against the current FaceDetectionTable/photo-availability view.
     * Kept as the legacy entry point for plugin hosts and older callers; new
     * code should prefer get_people()/get_person().
     */
    public Gee.ArrayList<PersonRow> get_all(bool include_hidden = false) {
        return get_people(include_hidden);
    }
    
    public PersonRow? get(int64 person_id) {
        return get_person(person_id);
    }
    
    /**
     * Assigns a new face to the closest existing person when the cosine
     * similarity is at least threshold, otherwise creates an unnamed person.
     */
    public int64 assign_face(int64 face_id, double[] embedding,
        double threshold = DEFAULT_THRESHOLD) throws DatabaseError {
        if (embedding.length == 0)
            return -1;
        
        PersonRow? best = null;
        double best_score = -2.0;
        foreach (PersonRow person in get_stored_all(true)) {
            if (person.centroid.length != embedding.length || person.face_count <= 0)
                continue;
            
            double score = cosine(person.centroid, embedding);
            if (score > best_score) {
                best_score = score;
                best = person;
            }
        }
        
        if (best != null && best_score >= threshold) {
            add_existing_face(best.id, embedding);
            FaceTable.get_instance().set_person(face_id, best.id);
            
            return best.id;
        }
        
        int64 person_id = create(null, embedding);
        FaceTable.get_instance().set_person(face_id, person_id);
        
        return person_id;
    }
    
    public int64 create(string? name, double[] embedding) throws DatabaseError {
        invalidate_names_cache();
        Sqlite.Statement stmt;
        int res = db.prepare_v2("INSERT INTO PersonTable "
            + "(name, face_count, centroid, time_created, time_updated) "
            + "VALUES (?, ?, ?, ?, ?)", -1, out stmt);
        assert(res == Sqlite.OK);
        
        if (name != null)
            res = stmt.bind_text(1, name);
        else
            res = stmt.bind_null(1);
        assert(res == Sqlite.OK);
        res = stmt.bind_int(2, embedding.length > 0 ? 1 : 0);
        assert(res == Sqlite.OK);
        res = stmt.bind_text(3, FaceTable.encode_embedding(normalize(embedding)));
        assert(res == Sqlite.OK);
        time_t now = (time_t) now_sec();
        res = stmt.bind_int64(4, (int64) now);
        assert(res == Sqlite.OK);
        res = stmt.bind_int64(5, (int64) now);
        assert(res == Sqlite.OK);
        
        res = stmt.step();
        if (res != Sqlite.DONE)
            throw_error("PersonTable.create", res);
        
        return db.last_insert_rowid();
    }
    
    public int64 create_group(string? name, double[] centroid, int face_count)
        throws DatabaseError {
        invalidate_names_cache();
        Sqlite.Statement stmt;
        int res = db.prepare_v2("INSERT INTO PersonTable "
            + "(name, face_count, centroid, time_created, time_updated) "
            + "VALUES (?, ?, ?, ?, ?)", -1, out stmt);
        assert(res == Sqlite.OK);
        
        if (name != null)
            res = stmt.bind_text(1, name);
        else
            res = stmt.bind_null(1);
        assert(res == Sqlite.OK);
        res = stmt.bind_int(2, face_count);
        assert(res == Sqlite.OK);
        res = stmt.bind_text(3, FaceTable.encode_embedding(normalize(centroid)));
        assert(res == Sqlite.OK);
        time_t now = (time_t) now_sec();
        res = stmt.bind_int64(4, (int64) now);
        assert(res == Sqlite.OK);
        res = stmt.bind_int64(5, (int64) now);
        assert(res == Sqlite.OK);
        
        res = stmt.step();
        if (res != Sqlite.DONE)
            throw_error("PersonTable.create_group", res);
        
        return db.last_insert_rowid();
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
            if (person.name == null)
                delete_person(person_id, false);
            else
                update_centroid(person_id, 0, new double[0]);
            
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
    
    public void rename(int64 person_id, string? name) throws DatabaseError {
        invalidate_names_cache();
        Sqlite.Statement stmt;
        int res = db.prepare_v2("UPDATE PersonTable SET name=?, time_updated=? WHERE id=?",
            -1, out stmt);
        assert(res == Sqlite.OK);
        if (name != null && name.strip() != "")
            res = stmt.bind_text(1, name.strip());
        else
            res = stmt.bind_null(1);
        assert(res == Sqlite.OK);
        res = stmt.bind_int64(2, (int64) now_sec());
        assert(res == Sqlite.OK);
        res = stmt.bind_int64(3, person_id);
        assert(res == Sqlite.OK);
        res = stmt.step();
        if (res != Sqlite.DONE)
            throw_error("PersonTable.rename", res);
        
        if (name != null && name.strip() != "")
            FaceTable.get_instance().mark_person_confirmed(person_id);
    }
    
    public void merge(int64 target_id, int64 source_id) throws DatabaseError {
        if (target_id == source_id)
            return;
        
        invalidate_names_cache();
        PersonRow? target = get_stored(target_id);
        PersonRow? source = get_stored(source_id);
        if (target == null || source == null)
            return;
        
        int count = target.face_count + source.face_count;
        int dimension = int.max(target.centroid.length, source.centroid.length);
        double[] sum = new double[dimension];
        for (int ctr = 0; ctr < dimension; ctr++) {
            double target_value = (ctr < target.centroid.length)
                ? target.centroid[ctr] * target.face_count : 0.0;
            double source_value = (ctr < source.centroid.length)
                ? source.centroid[ctr] * source.face_count : 0.0;
            sum[ctr] = target_value + source_value;
        }
        
        Sqlite.Statement stmt;
        int res = db.prepare_v2("UPDATE FaceTable SET person_id=? WHERE person_id=?",
            -1, out stmt);
        assert(res == Sqlite.OK);
        res = stmt.bind_int64(1, target_id);
        assert(res == Sqlite.OK);
        res = stmt.bind_int64(2, source_id);
        assert(res == Sqlite.OK);
        res = stmt.step();
        if (res != Sqlite.DONE)
            throw_error("PersonTable.merge.faces", res);
        
        if (target.name == null && source.name != null)
            rename(target_id, source.name);
        
        update_centroid(target_id, count, normalize(sum));
        FaceTable.get_instance().mark_person_confirmed(target_id);
        delete_person(source_id, false);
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
    
    /**
     * Deletes a person.  When delete_faces is true its detected faces are
     * removed as well; otherwise they are left ignored for a future pass.
     */
    public void delete_person(int64 person_id, bool delete_faces = true)
        throws DatabaseError {
        invalidate_names_cache();
        if (delete_faces)
            FaceTable.get_instance().remove_for_person(person_id);
        else
            FaceTable.get_instance().ignore_for_person(person_id);
        
        Sqlite.Statement stmt;
        int res = db.prepare_v2("DELETE FROM PersonTable WHERE id=?", -1, out stmt);
        assert(res == Sqlite.OK);
        res = stmt.bind_int64(1, person_id);
        assert(res == Sqlite.OK);
        res = stmt.step();
        if (res != Sqlite.DONE)
            throw_error("PersonTable.delete_person", res);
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
    
    // Legacy FaceTable/centroid helpers still use the centroid and count
    // columns stored on PersonTable itself; those rows are not the canonical
    // photo-availability view used by the People UI.
    private const string STORED_PERSON_COLUMNS = "p.id, p.name, p.hidden, "
        + "p.cover_face_id, COALESCE(p.created_at, p.time_created), "
        + "p.face_count, p.centroid, p.time_updated";

    private Gee.ArrayList<PersonRow> get_stored_all(bool include_hidden = false) {
        Gee.ArrayList<PersonRow> people = new Gee.ArrayList<PersonRow>();
        string query = "SELECT " + STORED_PERSON_COLUMNS + " FROM PersonTable p";
        if (!include_hidden)
            query += " WHERE p.hidden=0";
        query += " ORDER BY p.name IS NULL, p.name COLLATE NOCASE, p.id";
        Sqlite.Statement stmt;
        int res = db.prepare_v2(query, -1, out stmt);
        if (res != Sqlite.OK) {
            GLib.warning("PersonTable.get_stored_all: %d (%s)", res, db.errmsg());
            return people;
        }
        while ((res = stmt.step()) == Sqlite.ROW)
            people.add(stored_row_from_statement(stmt));
        return people;
    }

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
    
    public static double cosine(double[] a, double[] b) {
        if (a.length != b.length || a.length == 0)
            return -2.0;
        
        double product = 0.0;
        double norm_a = 0.0;
        double norm_b = 0.0;
        for (int ctr = 0; ctr < a.length; ctr++) {
            product += a[ctr] * b[ctr];
            norm_a += a[ctr] * a[ctr];
            norm_b += b[ctr] * b[ctr];
        }
        
        if (norm_a <= 0.0 || norm_b <= 0.0)
            return -2.0;
        
        return product / (Math.sqrt(norm_a) * Math.sqrt(norm_b));
    }
    
    private static double[] normalize(double[] values) {
        if (values.length == 0)
            return values;
        
        double sum = 0.0;
        for (int ctr = 0; ctr < values.length; ctr++)
            sum += values[ctr] * values[ctr];
        
        if (sum <= 0.0)
            return values;
        
        double norm = Math.sqrt(sum);
        double[] result = new double[values.length];
        for (int ctr = 0; ctr < values.length; ctr++)
            result[ctr] = values[ctr] / norm;
        
        return result;
    }
}
