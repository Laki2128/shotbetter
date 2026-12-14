/* Copyright 2026
 *
 * This software is licensed under the GNU Lesser General Public License
 * (version 2.1 or later).  See the COPYING file in this distribution.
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
        + "landmarks, embedding, person_id, state, model_id, created_at, "
        + "suggested_person_id, suggestion_score";
    private const string FACE_COLUMNS_F = "f.id, f.photo_id, f.x, f.y, f.w, f.h, "
        + "f.confidence, f.landmarks, f.embedding, f.person_id, f.state, "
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
            + "landmarks, embedding, person_id, state, model_id, created_at, "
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
        int res = db.prepare_v2("SELECT COUNT(*) FROM FaceDetectionTable WHERE photo_id=?",
            -1, out stmt);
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
    
    public Gee.ArrayList<FaceDetectionRow> get_suggestions() {
        Gee.ArrayList<FaceDetectionRow> rows = new Gee.ArrayList<FaceDetectionRow>();
        
        string query = "SELECT %s FROM FaceDetectionTable "
            + "WHERE suggested_person_id >= 0 AND person_id IS NULL "
            + "ORDER BY suggested_person_id, suggestion_score DESC, id";
        Sqlite.Statement stmt;
        int res = db.prepare_v2(query.printf(FACE_COLUMNS), -1, out stmt);
        assert(res == Sqlite.OK);
        
        while ((res = stmt.step()) == Sqlite.ROW)
            rows.add(row_from_statement(stmt));
        
        return rows;
    }
    
    public Gee.ArrayList<FaceDetectionRow> get_suggestions_for_person(int64 person_id) {
        Gee.ArrayList<FaceDetectionRow> rows = new Gee.ArrayList<FaceDetectionRow>();
        
        string query = "SELECT %s FROM FaceDetectionTable "
            + "WHERE suggested_person_id=? AND person_id IS NULL "
            + "ORDER BY suggestion_score DESC, id";
        Sqlite.Statement stmt;
        int res = db.prepare_v2(query.printf(FACE_COLUMNS), -1, out stmt);
        assert(res == Sqlite.OK);
        res = stmt.bind_int64(1, person_id);
        assert(res == Sqlite.OK);
        
        while ((res = stmt.step()) == Sqlite.ROW)
            rows.add(row_from_statement(stmt));
        
        return rows;
    }
    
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
     * Returns the faces that belong to unnamed, visible people.  Person-name
     * search uses these clusters to find photos of a named person when the
     * face scan left a matching group unnamed.
     */
    public Gee.ArrayList<FaceDetectionRow> get_for_unnamed_people() {
        Gee.ArrayList<FaceDetectionRow> rows = new Gee.ArrayList<FaceDetectionRow>();
        
        Sqlite.Statement stmt;
        string query = "SELECT %s FROM FaceDetectionTable f "
            + "JOIN PersonTable p ON p.id=f.person_id "
            + "WHERE p.hidden=0 AND (p.name IS NULL OR p.name='') ORDER BY f.id";
        int res = db.prepare_v2(query.printf(FACE_COLUMNS_F), -1, out stmt);
        assert(res == Sqlite.OK);
        
        while ((res = stmt.step()) == Sqlite.ROW)
            rows.add(row_from_statement(stmt));
        
        return rows;
    }
    
    /**
     * Returns at most one cover face per person in one query.  The explicit
     * cover face wins, otherwise the highest-confidence face is used; this
     * matches the old per-person choose_cover() helper.  PersonTable is joined
     * so a cover_face_id that no longer belongs to the person falls back safely.
     */
    public Gee.HashMap<int64?, FaceDetectionRow> get_cover_faces() {
        Gee.HashMap<int64?, FaceDetectionRow> covers =
            new Gee.HashMap<int64?, FaceDetectionRow>(Int64Keys.hash,
                Int64Keys.equal);

        string query = "SELECT %s FROM ("
            + "SELECT %s, ROW_NUMBER() OVER (PARTITION BY f.person_id "
            + "ORDER BY (CASE WHEN f.id=p.cover_face_id THEN 0 ELSE 1 END), "
            + "f.confidence DESC, f.id) AS cover_rank "
            + "FROM FaceDetectionTable f "
            + "JOIN PersonTable p ON p.id=f.person_id "
            + "WHERE f.person_id IS NOT NULL) WHERE cover_rank=1";
        Sqlite.Statement stmt;
        int res = db.prepare_v2(query.printf(FACE_COLUMNS, FACE_COLUMNS_F), -1,
            out stmt);
        if (res != Sqlite.OK) {
            GLib.warning("FaceDetectionTable.get_cover_faces: %d", res);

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
            + "(photo_id, x, y, w, h, confidence, landmarks, embedding, person_id, "
            + "state, model_id, created_at) "
            + "VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)", -1, out stmt);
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
        res = stmt.bind_text(7, encode_landmarks(row.landmarks));
        assert(res == Sqlite.OK);
        
        uint8[] embedding = encode_embedding(row.embedding);
        res = stmt.bind_blob(8, (void*) embedding, embedding.length);
        assert(res == Sqlite.OK);
        
        if (row.person_id >= 0)
            res = stmt.bind_int64(9, row.person_id);
        else
            res = stmt.bind_null(9);
        assert(res == Sqlite.OK);
        
        res = stmt.bind_int(10, row.state);
        assert(res == Sqlite.OK);
        res = stmt.bind_text(11, row.model_id);
        assert(res == Sqlite.OK);
        res = stmt.bind_int64(12, (int64) now_sec());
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
        row.landmarks = decode_landmarks(stmt.column_text(7) ?? "");
        row.embedding = decode_embedding(stmt, 8);
        row.person_id = stmt.column_type(9) == Sqlite.NULL ? -1 : stmt.column_int64(9);
        row.state = (FaceState) stmt.column_int(10);
        row.model_id = stmt.column_text(11) ?? "";
        row.created_at = (time_t) stmt.column_int64(12);
        row.suggested_person_id = stmt.column_int64(13);
        row.suggestion_score = stmt.column_double(14);
        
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
