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
 * User-visible state of a detected face.
 *
 * AUTO is a detection produced by the current scan.  CONFIRMED and REJECTED
 * are user corrections and are never removed by a later automatic scan.
 */
public enum FaceState {
    AUTO = 0,
    CONFIRMED = 1,
    REJECTED = 2
}

public class FaceDetectionRow : Object {
    public int64 id = 0;
    public int64 photo_id = 0;
    public double x = 0.0;
    public double y = 0.0;
    public double width = 0.0;
    public double height = 0.0;
    public double confidence = 0.0;
    public double quality = 0.0;
    public double[] landmarks = new double[0];
    public double[] embedding = new double[0];
    public int64 person_id = -1;
    public FaceState state = FaceState.AUTO;
    public string model_id = "";
    public time_t created_at = 0;
    public int64 suggested_person_id = -1;
    public double suggestion_score = 0.0;
    
    public bool is_auto() {
        return state == FaceState.AUTO;
    }
}

/**
 * Faces detected in library photos.
 *
 * Embeddings are stored as a BLOB of 128 native float32 values.  The model ID
 * is stored beside every row because embeddings from different models are not
 * comparable.  person_id is reserved for the People stage and is null while a
 * face has not been assigned to a person.
 */
public class FaceDetectionTable : DatabaseTable {
    private static FaceDetectionTable? instance = null;
    private const string FACE_COLUMNS = "id, photo_id, x, y, w, h, confidence, "
        + "quality, landmarks, embedding, person_id, state, model_id, created_at, "
        + "suggested_person_id, suggestion_score";
    private const string FACE_COLUMNS_F = "f.id, f.photo_id, f.x, f.y, f.w, f.h, "
        + "f.confidence, f.quality, f.landmarks, f.embedding, f.person_id, f.state, "
        + "f.model_id, f.created_at, f.suggested_person_id, f.suggestion_score";
    
    private FaceDetectionTable() {
        set_table_name("FaceDetectionTable");
        
        Sqlite.Statement stmt;
        int res = db.prepare_v2("CREATE TABLE IF NOT EXISTS FaceDetectionTable ("
            + "id INTEGER PRIMARY KEY, "
            + "photo_id INTEGER NOT NULL, "
            + "x REAL NOT NULL, "
            + "y REAL NOT NULL, "
            + "w REAL NOT NULL, "
            + "h REAL NOT NULL, "
            + "confidence REAL NOT NULL DEFAULT 0, "
            + "quality REAL NOT NULL DEFAULT 0, "
            + "landmarks TEXT NOT NULL DEFAULT '', "
            + "embedding BLOB NOT NULL, "
            + "person_id INTEGER, "
            + "state INTEGER NOT NULL DEFAULT 0, "
            + "model_id TEXT NOT NULL DEFAULT '', "
            + "created_at INTEGER"
            + ")", -1, out stmt);
        assert(res == Sqlite.OK);
        if (stmt.step() != Sqlite.DONE)
            fatal("create FaceDetectionTable", res);
        
        res = db.prepare_v2("CREATE INDEX IF NOT EXISTS FaceDetectionPhotoIndex "
            + "ON FaceDetectionTable (photo_id)", -1, out stmt);
        assert(res == Sqlite.OK);
        if (stmt.step() != Sqlite.DONE)
            fatal("create FaceDetectionPhotoIndex", res);
        
        res = db.prepare_v2("CREATE INDEX IF NOT EXISTS FaceDetectionPersonIndex "
            + "ON FaceDetectionTable (person_id)", -1, out stmt);
        assert(res == Sqlite.OK);
        if (stmt.step() != Sqlite.DONE)
            fatal("create FaceDetectionPersonIndex", res);
        
        res = db.prepare_v2("CREATE INDEX IF NOT EXISTS FaceDetectionStateIndex "
            + "ON FaceDetectionTable (state)", -1, out stmt);
        assert(res == Sqlite.OK);
        if (stmt.step() != Sqlite.DONE)
            fatal("create FaceDetectionStateIndex", res);
        
        if (!ensure_column("FaceDetectionTable", "suggested_person_id",
            "INTEGER DEFAULT -1", "FaceDetectionTable migration: adding suggested_person_id"))
            fatal("migrate FaceDetectionTable.suggested_person_id", 0);
        if (!ensure_column("FaceDetectionTable", "suggestion_score",
            "REAL DEFAULT 0", "FaceDetectionTable migration: adding suggestion_score"))
            fatal("migrate FaceDetectionTable.suggestion_score", 0);
        if (!ensure_column("FaceDetectionTable", "quality",
            "REAL DEFAULT 0", "FaceDetectionTable migration: adding quality"))
            fatal("migrate FaceDetectionTable.quality", 0);
    }
    
    public static FaceDetectionTable get_instance() {
        if (instance == null)
            instance = new FaceDetectionTable();
        
        return instance;
    }
    
    public Gee.ArrayList<FaceDetectionRow> get_for_photo(PhotoID photo_id) {
        Gee.ArrayList<FaceDetectionRow> rows = new Gee.ArrayList<FaceDetectionRow>();
        
        Sqlite.Statement stmt;
        int res = db.prepare_v2("SELECT id, photo_id, x, y, w, h, confidence, "
            + "quality, landmarks, embedding, person_id, state, model_id, created_at, "
            + "suggested_person_id, suggestion_score "
            + "FROM FaceDetectionTable WHERE photo_id=? ORDER BY id", -1, out stmt);
        assert(res == Sqlite.OK);
        res = stmt.bind_int64(1, photo_id.id);
        assert(res == Sqlite.OK);
        
        while ((res = stmt.step()) == Sqlite.ROW)
            rows.add(row_from_statement(stmt));
        
        return rows;
    }
    
    public FaceDetectionRow? get(int64 face_id) {
        Sqlite.Statement stmt;
        int res = db.prepare_v2("SELECT %s FROM FaceDetectionTable WHERE id=?".printf(
            FACE_COLUMNS), -1, out stmt);
        assert(res == Sqlite.OK);
        res = stmt.bind_int64(1, face_id);
        assert(res == Sqlite.OK);
        
        return (stmt.step() == Sqlite.ROW) ? row_from_statement(stmt) : null;
    }
    
    public int count_for_photo(PhotoID photo_id) {
        Sqlite.Statement stmt;
        int res = db.prepare_v2("SELECT COUNT(*) FROM FaceDetectionTable "
            + "WHERE photo_id=? AND state != 2", -1, out stmt);
        assert(res == Sqlite.OK);
        res = stmt.bind_int64(1, photo_id.id);
        assert(res == Sqlite.OK);
        
        return (stmt.step() == Sqlite.ROW) ? stmt.column_int(0) : 0;
    }
    
    public int count() {
        Sqlite.Statement stmt;
        int res = db.prepare_v2("SELECT COUNT(*) FROM FaceDetectionTable", -1, out stmt);
        assert(res == Sqlite.OK);
        
        return (stmt.step() == Sqlite.ROW) ? stmt.column_int(0) : 0;
    }
    
    public Gee.ArrayList<FaceDetectionRow> get_all() {
        Gee.ArrayList<FaceDetectionRow> rows = new Gee.ArrayList<FaceDetectionRow>();
        
        Sqlite.Statement stmt;
        int res = db.prepare_v2("SELECT %s FROM FaceDetectionTable ORDER BY id".printf(
            FACE_COLUMNS), -1, out stmt);
        assert(res == Sqlite.OK);
        
        while ((res = stmt.step()) == Sqlite.ROW)
            rows.add(row_from_statement(stmt));
        
        return rows;
    }
    
    public bool has_unassigned_auto() {
        Sqlite.Statement stmt;
        int res = db.prepare_v2("SELECT 1 FROM FaceDetectionTable "
            + "WHERE person_id IS NULL AND state=? LIMIT 1", -1, out stmt);
        assert(res == Sqlite.OK);
        res = stmt.bind_int(1, FaceState.AUTO);
        assert(res == Sqlite.OK);

        return stmt.step() == Sqlite.ROW;
    }

    public Gee.ArrayList<FaceDetectionRow> get_unassigned_auto() {
        Gee.ArrayList<FaceDetectionRow> rows = new Gee.ArrayList<FaceDetectionRow>();
        
        Sqlite.Statement stmt;
        string query = "SELECT %s FROM FaceDetectionTable "
            + "WHERE person_id IS NULL AND state=? ORDER BY id";
        int res = db.prepare_v2(query.printf(FACE_COLUMNS), -1, out stmt);
        assert(res == Sqlite.OK);
        res = stmt.bind_int(1, FaceState.AUTO);
        assert(res == Sqlite.OK);
        
        while ((res = stmt.step()) == Sqlite.ROW)
            rows.add(row_from_statement(stmt));
        
        return rows;
    }
    
    /**
     * Number of pending suggestions per person in one grouped query.  The
     * overview only needs these counts to show "Review (N)"; loading every
     * suggestion row (including its embedding) just to count them was noise on
     * every People refresh.
     */
    public Gee.HashMap<int64?, int> get_suggestion_counts(bool include_hidden = false) {
        Gee.HashMap<int64?, int> counts = new Gee.HashMap<int64?, int>(
            Int64Keys.hash, Int64Keys.equal);

        string query = "SELECT f.suggested_person_id, COUNT(*) FROM FaceDetectionTable f "
            + "JOIN PersonTable p ON p.id=f.suggested_person_id "
            + "JOIN PhotoTable ph ON ph.id=f.photo_id "
            + "WHERE f.suggested_person_id >= 0 AND f.person_id IS NULL AND ";
        if (!include_hidden)
            query += "p.hidden=0 AND ";
        query += PersonTable.photo_available_condition()
            + " GROUP BY f.suggested_person_id";

        Sqlite.Statement stmt;
        int res = db.prepare_v2(query, -1, out stmt);
        if (res != Sqlite.OK) {
            GLib.warning("FaceDetectionTable.get_suggestion_counts: %d", res);

            return counts;
        }

        while (stmt.step() == Sqlite.ROW) {
            int64 person_id = stmt.column_int64(0);
            if (person_id >= 0)
                counts.set(person_id, stmt.column_int(1));
        }

        return counts;
    }

    public Gee.ArrayList<FaceDetectionRow> get_suggestions() {
        Gee.ArrayList<FaceDetectionRow> rows = new Gee.ArrayList<FaceDetectionRow>();
        
        // Never pass a runtime SQL fragment through printf: blocked-folder
        // patterns contain LIKE "%" wildcards, which printf would consume as
        // format directives.
        string query = "SELECT " + FACE_COLUMNS_F + " FROM FaceDetectionTable f "
            + "JOIN PhotoTable ph ON ph.id=f.photo_id "
            + "WHERE f.suggested_person_id >= 0 AND f.person_id IS NULL AND "
            + PersonTable.photo_available_condition()
            + " ORDER BY f.suggested_person_id, f.suggestion_score DESC, f.id";
        Sqlite.Statement stmt;
        int res = db.prepare_v2(query, -1, out stmt);
        if (res != Sqlite.OK) {
            GLib.warning("FaceDetectionTable.get_suggestions: %d (%s)", res, db.errmsg());
            return rows;
        }
        
        while ((res = stmt.step()) == Sqlite.ROW)
            rows.add(row_from_statement(stmt));
        
        return rows;
    }
    
    public Gee.ArrayList<FaceDetectionRow> get_suggestions_for_person(int64 person_id) {
        Gee.ArrayList<FaceDetectionRow> rows = new Gee.ArrayList<FaceDetectionRow>();
        
        string query = "SELECT " + FACE_COLUMNS_F + " FROM FaceDetectionTable f "
            + "JOIN PhotoTable ph ON ph.id=f.photo_id "
            + "WHERE f.suggested_person_id=? AND f.person_id IS NULL AND "
            + PersonTable.photo_available_condition()
            + " ORDER BY f.suggestion_score DESC, f.id";
        Sqlite.Statement stmt;
        int res = db.prepare_v2(query, -1, out stmt);
        if (res != Sqlite.OK) {
            GLib.warning("FaceDetectionTable.get_suggestions_for_person: %d (%s)", res,
                db.errmsg());
            return rows;
        }
        res = stmt.bind_int64(1, person_id);
        assert(res == Sqlite.OK);
        
        while ((res = stmt.step()) == Sqlite.ROW)
            rows.add(row_from_statement(stmt));
        
        return rows;
    }
    
    /**
     * Every stored face for a person, regardless of current photo state.  Keep
     * for undo/merge/cleanup logic; UI code should use get_available_for_person().
     */
    public Gee.ArrayList<FaceDetectionRow> get_for_person(int64 person_id) {
        Gee.ArrayList<FaceDetectionRow> rows = new Gee.ArrayList<FaceDetectionRow>();
        
        Sqlite.Statement stmt;
        string query = "SELECT %s FROM FaceDetectionTable "
            + "WHERE person_id=? ORDER BY id";
        int res = db.prepare_v2(query.printf(FACE_COLUMNS), -1, out stmt);
        assert(res == Sqlite.OK);
        res = stmt.bind_int64(1, person_id);
        assert(res == Sqlite.OK);
        
        while ((res = stmt.step()) == Sqlite.ROW)
            rows.add(row_from_statement(stmt));
        
        return rows;
    }
    
    /**
     * Faces of a person whose photo can actually be shown: online, not
     * trashed, not a skipped RAW row, and not a rejected detection.  This is
     * the same set PersonTable.photo_count counts.
     */
    public Gee.ArrayList<FaceDetectionRow> get_available_for_person(int64 person_id) {
        Gee.ArrayList<FaceDetectionRow> rows = new Gee.ArrayList<FaceDetectionRow>();

        string query = "SELECT " + FACE_COLUMNS_F + " FROM FaceDetectionTable f "
            + "JOIN PhotoTable ph ON ph.id=f.photo_id "
            + "WHERE f.person_id=? AND " + PersonTable.photo_available_condition()
            + " ORDER BY f.id";
        Sqlite.Statement stmt;
        int res = db.prepare_v2(query, -1, out stmt);
        if (res != Sqlite.OK) {
            GLib.warning("FaceDetectionTable.get_available_for_person: %d (%s)", res,
                db.errmsg());
            return rows;
        }
        res = stmt.bind_int64(1, person_id);
        assert(res == Sqlite.OK);

        while ((res = stmt.step()) == Sqlite.ROW)
            rows.add(row_from_statement(stmt));

        return rows;
    }

    /**
     * Distinct photo ids for a person that pass the same availability
     * predicate as get_available_for_person(), ordered by photo id.
     */
    public int64[] get_available_photo_ids_for_person(int64 person_id) {
        int64[] ids = new int64[0];
        string query = "SELECT DISTINCT f.photo_id FROM FaceDetectionTable f "
            + "JOIN PhotoTable ph ON ph.id=f.photo_id "
            + "WHERE f.person_id=? AND " + PersonTable.photo_available_condition()
            + " ORDER BY f.photo_id";
        Sqlite.Statement stmt;
        int res = db.prepare_v2(query, -1, out stmt);
        if (res != Sqlite.OK) {
            GLib.warning("FaceDetectionTable.get_available_photo_ids_for_person: %d (%s)",
                res, db.errmsg());
            return ids;
        }
        res = stmt.bind_int64(1, person_id);
        assert(res == Sqlite.OK);

        while ((res = stmt.step()) == Sqlite.ROW)
            ids += stmt.column_int64(0);

        return ids;
    }

    /**
     * Explicit cover first (only while it is an available face), then highest
     * quality/confidence, then id.  Shared by the person header, dialogs and
     * cover fallback iteration.
     */
    public static Gee.ArrayList<FaceDetectionRow> order_cover_candidates(
        PersonRow person, Gee.List<FaceDetectionRow> faces) {
        Gee.ArrayList<FaceDetectionRow> ordered = new Gee.ArrayList<FaceDetectionRow>();
        ordered.add_all(faces);
        // A sort keeps this O(n log n); the previous selection loop was O(n^2)
        // and ran on every People refresh for people with hundreds of faces.
        ordered.sort(compare_cover_quality);

        // Move the explicit key face to the front when it is still available.
        for (int ctr = 1; ctr < ordered.size; ctr++) {
            if (ordered[ctr].id != person.cover_face_id)
                continue;

            FaceDetectionRow cover = ordered[ctr];
            ordered.remove_at(ctr);
            ordered.insert(0, cover);

            break;
        }

        return ordered;
    }

#if GEE_0_8
    private static int compare_cover_quality(FaceDetectionRow a_face,
        FaceDetectionRow b_face) {
#else
    private static int compare_cover_quality(void *a, void *b) {
        FaceDetectionRow a_face = (FaceDetectionRow) a;
        FaceDetectionRow b_face = (FaceDetectionRow) b;
#endif
        if (a_face.quality != b_face.quality)
            return (a_face.quality > b_face.quality) ? -1 : 1;

        if (a_face.confidence != b_face.confidence)
            return (a_face.confidence > b_face.confidence) ? -1 : 1;

        if (a_face.id != b_face.id)
            return (a_face.id < b_face.id) ? -1 : 1;

        return 0;
    }

    public static FaceDetectionRow? choose_cover_face(PersonRow person,
        Gee.List<FaceDetectionRow> faces) {
        Gee.ArrayList<FaceDetectionRow> ordered =
            order_cover_candidates(person, faces);

        return (ordered.size > 0) ? ordered[0] : null;
    }

    /**
     * Returns at most one available cover face per person in one query.  The
     * explicit cover face wins only when it is available (online, not trashed,
     * not RAW, not rejected); otherwise the highest quality/confidence available
     * face is chosen.  PersonTable is joined so a stale cover_face_id falls back
     * safely.
     */
    public Gee.HashMap<int64?, FaceDetectionRow> get_cover_faces() {
        Gee.HashMap<int64?, FaceDetectionRow> covers =
            new Gee.HashMap<int64?, FaceDetectionRow>(Int64Keys.hash,
                Int64Keys.equal);

        string query = "SELECT " + FACE_COLUMNS + " FROM ("
            + "SELECT " + FACE_COLUMNS_F + ", ROW_NUMBER() OVER (PARTITION BY f.person_id "
            + "ORDER BY (CASE WHEN f.id=p.cover_face_id THEN 0 ELSE 1 END), "
            + "f.quality DESC, f.confidence DESC, f.id) AS cover_rank "
            + "FROM FaceDetectionTable f "
            + "JOIN PersonTable p ON p.id=f.person_id "
            + "JOIN PhotoTable ph ON ph.id=f.photo_id "
            + "WHERE f.person_id IS NOT NULL AND "
            + PersonTable.photo_available_condition()
            + ") WHERE cover_rank=1";
        Sqlite.Statement stmt;
        int res = db.prepare_v2(query, -1, out stmt);
        if (res != Sqlite.OK) {
            GLib.warning("FaceDetectionTable.get_cover_faces: %d (%s)", res, db.errmsg());

            return covers;
        }

        while ((res = stmt.step()) == Sqlite.ROW) {
            FaceDetectionRow row = row_from_statement(stmt);
            if (row.person_id >= 0)
                covers.set(row.person_id, row);
        }

        return covers;
    }

    public int count_for_person(int64 person_id) {
        Sqlite.Statement stmt;
        int res = db.prepare_v2("SELECT COUNT(*) FROM FaceDetectionTable "
            + "WHERE person_id=?", -1, out stmt);
        assert(res == Sqlite.OK);
        res = stmt.bind_int64(1, person_id);
        assert(res == Sqlite.OK);
        
        return (stmt.step() == Sqlite.ROW) ? stmt.column_int(0) : 0;
    }
    
    public int count_unassigned() {
        Sqlite.Statement stmt;
        int res = db.prepare_v2("SELECT COUNT(*) FROM FaceDetectionTable "
            + "WHERE person_id IS NULL", -1, out stmt);
        assert(res == Sqlite.OK);
        
        return (stmt.step() == Sqlite.ROW) ? stmt.column_int(0) : 0;
    }
    
    public int64[] get_face_ids_for_person(int64 person_id) {
        int64[] ids = new int64[0];
        
        Sqlite.Statement stmt;
        int res = db.prepare_v2("SELECT id FROM FaceDetectionTable "
            + "WHERE person_id=? ORDER BY id", -1, out stmt);
        assert(res == Sqlite.OK);
        res = stmt.bind_int64(1, person_id);
        assert(res == Sqlite.OK);
        
        while ((res = stmt.step()) == Sqlite.ROW)
            ids += stmt.column_int64(0);
        
        return ids;
    }
    
    public void assign_person(int64 face_id, int64 person_id) throws DatabaseError {
        Sqlite.Statement stmt;
        int res = db.prepare_v2("UPDATE FaceDetectionTable SET person_id=?, "
            + "suggested_person_id=-1, suggestion_score=0 WHERE id=?", -1, out stmt);
        assert(res == Sqlite.OK);
        res = stmt.bind_int64(1, person_id);
        assert(res == Sqlite.OK);
        res = stmt.bind_int64(2, face_id);
        assert(res == Sqlite.OK);
        res = stmt.step();
        if (res != Sqlite.DONE)
            throw_error("FaceDetectionTable.assign_person", res);
    }
    
    public void unassign_face(int64 face_id) throws DatabaseError {
        Sqlite.Statement stmt;
        int res = db.prepare_v2("UPDATE FaceDetectionTable SET person_id=NULL, "
            + "suggested_person_id=-1, suggestion_score=0 WHERE id=?", -1, out stmt);
        assert(res == Sqlite.OK);
        res = stmt.bind_int64(1, face_id);
        assert(res == Sqlite.OK);
        res = stmt.step();
        if (res != Sqlite.DONE)
            throw_error("FaceDetectionTable.unassign_face", res);
    }
    
    public void set_person(int64 face_id, int64 person_id, FaceState state)
        throws DatabaseError {
        Sqlite.Statement stmt;
        int res = db.prepare_v2("UPDATE FaceDetectionTable SET person_id=?, state=?, "
            + "suggested_person_id=-1, suggestion_score=0 WHERE id=?", -1, out stmt);
        assert(res == Sqlite.OK);
        if (person_id >= 0)
            res = stmt.bind_int64(1, person_id);
        else
            res = stmt.bind_null(1);
        assert(res == Sqlite.OK);
        res = stmt.bind_int(2, state);
        assert(res == Sqlite.OK);
        res = stmt.bind_int64(3, face_id);
        assert(res == Sqlite.OK);
        res = stmt.step();
        if (res != Sqlite.DONE)
            throw_error("FaceDetectionTable.set_person", res);
    }
    
    public void set_state(int64 face_id, FaceState state) throws DatabaseError {
        Sqlite.Statement stmt;
        int res = db.prepare_v2("UPDATE FaceDetectionTable SET state=? WHERE id=?",
            -1, out stmt);
        assert(res == Sqlite.OK);
        res = stmt.bind_int(1, state);
        assert(res == Sqlite.OK);
        res = stmt.bind_int64(2, face_id);
        assert(res == Sqlite.OK);
        res = stmt.step();
        if (res != Sqlite.DONE)
            throw_error("FaceDetectionTable.set_state", res);
    }
    
    public void set_state_for_person(int64 person_id, FaceState state)
        throws DatabaseError {
        Sqlite.Statement stmt;
        int res = db.prepare_v2("UPDATE FaceDetectionTable SET state=? WHERE person_id=?",
            -1, out stmt);
        assert(res == Sqlite.OK);
        res = stmt.bind_int(1, state);
        assert(res == Sqlite.OK);
        res = stmt.bind_int64(2, person_id);
        assert(res == Sqlite.OK);
        res = stmt.step();
        if (res != Sqlite.DONE)
            throw_error("FaceDetectionTable.set_state_for_person", res);
    }
    
    public void clear_suggestion(int64 face_id) throws DatabaseError {
        Sqlite.Statement stmt;
        int res = db.prepare_v2("UPDATE FaceDetectionTable SET suggested_person_id=-1, "
            + "suggestion_score=0 WHERE id=?", -1, out stmt);
        assert(res == Sqlite.OK);
        res = stmt.bind_int64(1, face_id);
        assert(res == Sqlite.OK);
        res = stmt.step();
        if (res != Sqlite.DONE)
            throw_error("FaceDetectionTable.clear_suggestion", res);
    }
    
    public void set_suggestion(int64 face_id, int64 person_id, double score)
        throws DatabaseError {
        Sqlite.Statement stmt;
        int res = db.prepare_v2("UPDATE FaceDetectionTable SET suggested_person_id=?, "
            + "suggestion_score=? WHERE id=?", -1, out stmt);
        assert(res == Sqlite.OK);
        res = stmt.bind_int64(1, person_id);
        assert(res == Sqlite.OK);
        res = stmt.bind_double(2, score);
        assert(res == Sqlite.OK);
        res = stmt.bind_int64(3, face_id);
        assert(res == Sqlite.OK);
        res = stmt.step();
        if (res != Sqlite.DONE)
            throw_error("FaceDetectionTable.set_suggestion", res);
    }
    
    public void clear_suggestions_for_person(int64 person_id) throws DatabaseError {
        Sqlite.Statement stmt;
        int res = db.prepare_v2("UPDATE FaceDetectionTable SET suggested_person_id=-1, "
            + "suggestion_score=0 WHERE suggested_person_id=?", -1, out stmt);
        assert(res == Sqlite.OK);
        res = stmt.bind_int64(1, person_id);
        assert(res == Sqlite.OK);
        res = stmt.step();
        if (res != Sqlite.DONE)
            throw_error("FaceDetectionTable.clear_suggestions_for_person", res);
    }
    
    /**
     * Removes automatic detections for a photo and stores the new scan results.
     * Confirmed and rejected faces are user corrections and are left untouched.
     */
    public void replace_auto_for_photo(PhotoID photo_id, Gee.List<FaceDetectionRow> rows)
        throws DatabaseError {
        Sqlite.Statement ids;
        int res = db.prepare_v2("SELECT id FROM FaceDetectionTable "
            + "WHERE photo_id=? AND state=?", -1, out ids);
        assert(res == Sqlite.OK);
        res = ids.bind_int64(1, photo_id.id);
        assert(res == Sqlite.OK);
        res = ids.bind_int(2, FaceState.AUTO);
        assert(res == Sqlite.OK);
        while ((res = ids.step()) == Sqlite.ROW)
            FaceConstraintTable.get_instance().remove_for_face(ids.column_int64(0));
        
        Sqlite.Statement stmt;
        res = db.prepare_v2("DELETE FROM FaceDetectionTable "
            + "WHERE photo_id=? AND state=?", -1, out stmt);
        assert(res == Sqlite.OK);
        res = stmt.bind_int64(1, photo_id.id);
        assert(res == Sqlite.OK);
        res = stmt.bind_int(2, FaceState.AUTO);
        assert(res == Sqlite.OK);
        res = stmt.step();
        if (res != Sqlite.DONE)
            throw_error("FaceDetectionTable.replace_auto_for_photo.delete", res);
        
        foreach (FaceDetectionRow row in rows) {
            insert(photo_id, row);
        }
    }
    
    private void insert(PhotoID photo_id, FaceDetectionRow row) throws DatabaseError {
        Sqlite.Statement stmt;
        int res = db.prepare_v2("INSERT INTO FaceDetectionTable "
            + "(photo_id, x, y, w, h, confidence, quality, landmarks, embedding, "
            + "person_id, state, model_id, created_at) "
            + "VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)", -1, out stmt);
        assert(res == Sqlite.OK);
        
        res = stmt.bind_int64(1, photo_id.id);
        assert(res == Sqlite.OK);
        res = stmt.bind_double(2, row.x);
        assert(res == Sqlite.OK);
        res = stmt.bind_double(3, row.y);
        assert(res == Sqlite.OK);
        res = stmt.bind_double(4, row.width);
        assert(res == Sqlite.OK);
        res = stmt.bind_double(5, row.height);
        assert(res == Sqlite.OK);
        res = stmt.bind_double(6, row.confidence);
        assert(res == Sqlite.OK);
        res = stmt.bind_double(7, row.quality);
        assert(res == Sqlite.OK);
        res = stmt.bind_text(8, encode_landmarks(row.landmarks));
        assert(res == Sqlite.OK);
        
        uint8[] embedding = encode_embedding(row.embedding);
        res = stmt.bind_blob(9, (void*) embedding, embedding.length);
        assert(res == Sqlite.OK);
        
        if (row.person_id >= 0)
            res = stmt.bind_int64(10, row.person_id);
        else
            res = stmt.bind_null(10);
        assert(res == Sqlite.OK);
        
        res = stmt.bind_int(11, row.state);
        assert(res == Sqlite.OK);
        res = stmt.bind_text(12, row.model_id);
        assert(res == Sqlite.OK);
        res = stmt.bind_int64(13, (int64) now_sec());
        assert(res == Sqlite.OK);
        
        res = stmt.step();
        if (res != Sqlite.DONE)
            throw_error("FaceDetectionTable.insert", res);
    }
    
    public void remove(PhotoID photo_id) throws DatabaseError {
        Sqlite.Statement ids;
        int res = db.prepare_v2("SELECT id FROM FaceDetectionTable WHERE photo_id=?",
            -1, out ids);
        assert(res == Sqlite.OK);
        res = ids.bind_int64(1, photo_id.id);
        assert(res == Sqlite.OK);
        while ((res = ids.step()) == Sqlite.ROW)
            FaceConstraintTable.get_instance().remove_for_face(ids.column_int64(0));
        
        Sqlite.Statement stmt;
        res = db.prepare_v2("DELETE FROM FaceDetectionTable WHERE photo_id=?",
            -1, out stmt);
        assert(res == Sqlite.OK);
        res = stmt.bind_int64(1, photo_id.id);
        assert(res == Sqlite.OK);
        res = stmt.step();
        if (res != Sqlite.DONE)
            throw_error("FaceDetectionTable.remove", res);
    }
    
    private void delete_table_rows(string table_name) throws DatabaseError {
        if (!has_table(table_name))
            return;
        
        int res = db.exec("DELETE FROM %s".printf(table_name));
        if (res != Sqlite.OK)
            throw_error("FaceDetectionTable.delete %s".printf(table_name), res);
    }
    
    /**
     * Deletes every face and person row, including tables created by earlier
     * development builds.  Photos and their metadata are not touched.
     */
    public void remove_all_face_data() throws DatabaseError {
        delete_table_rows("FaceDetectionTable");
        delete_table_rows("FaceScanTable");
        delete_table_rows("FaceConstraintTable");
        delete_table_rows("FaceTable");
        delete_table_rows("PersonTable");
        PersonTable.get_instance().invalidate_names_cache();
    }
    
    private static FaceDetectionRow row_from_statement(Sqlite.Statement stmt) {
        FaceDetectionRow row = new FaceDetectionRow();
        row.id = stmt.column_int64(0);
        row.photo_id = stmt.column_int64(1);
        row.x = stmt.column_double(2);
        row.y = stmt.column_double(3);
        row.width = stmt.column_double(4);
        row.height = stmt.column_double(5);
        row.confidence = stmt.column_double(6);
        row.quality = stmt.column_double(7);
        row.landmarks = decode_landmarks(stmt.column_text(8) ?? "");
        row.embedding = decode_embedding(stmt, 9);
        row.person_id = stmt.column_type(10) == Sqlite.NULL ? -1 : stmt.column_int64(10);
        row.state = (FaceState) stmt.column_int(11);
        row.model_id = stmt.column_text(12) ?? "";
        row.created_at = (time_t) stmt.column_int64(13);
        row.suggested_person_id = stmt.column_int64(14);
        row.suggestion_score = stmt.column_double(15);
        
        return row;
    }
    
    private static string encode_landmarks(double[] landmarks) {
        StringBuilder builder = new StringBuilder();
        for (int ctr = 0; ctr < landmarks.length; ctr++) {
            if (ctr > 0)
                builder.append_c(' ');
            builder.append_printf("%.9g", landmarks[ctr]);
        }
        
        return builder.str;
    }
    
    private static double[] decode_landmarks(string? text) {
        if (text == null || text.strip() == "")
            return new double[0];
        
        string[] parts = text.strip().split(" ");
        double[] landmarks = new double[parts.length];
        int count = 0;
        foreach (string part in parts) {
            double value;
            if (double.try_parse(part, out value))
                landmarks[count++] = value;
        }
        
        if (count == landmarks.length)
            return landmarks;
        
        double[] result = new double[count];
        for (int ctr = 0; ctr < count; ctr++)
            result[ctr] = landmarks[ctr];
        
        return result;
    }
    
    private static uint8[] encode_embedding(double[] embedding) {
        uint8[] bytes = new uint8[embedding.length * 4];
        for (int ctr = 0; ctr < embedding.length; ctr++) {
            float value = (float) embedding[ctr];
            unowned uint8* raw = (uint8*) &value;
            int offset = ctr * 4;
            bytes[offset] = raw[0];
            bytes[offset + 1] = raw[1];
            bytes[offset + 2] = raw[2];
            bytes[offset + 3] = raw[3];
        }
        
        return bytes;
    }
    
    private static double[] decode_embedding(Sqlite.Statement stmt, int column) {
        int length = stmt.column_bytes(column);
        if (length <= 0)
            return new double[0];
        
        int count = length / 4;
        double[] embedding = new double[count];
        unowned uint8* raw = (uint8*) stmt.column_blob(column);
        for (int ctr = 0; ctr < count; ctr++) {
            float value = 0.0f;
            Memory.copy(&value, raw + (ctr * 4), 4);
            embedding[ctr] = value;
        }
        
        return embedding;
    }
}
