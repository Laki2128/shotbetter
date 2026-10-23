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
            + "landmarks, embedding, person_id, state, model_id, created_at "
            + "FROM FaceDetectionTable WHERE photo_id=? ORDER BY id", -1, out stmt);
        assert(res == Sqlite.OK);
        res = stmt.bind_int64(1, photo_id.id);
        assert(res == Sqlite.OK);
        
        while ((res = stmt.step()) == Sqlite.ROW)
            rows.add(row_from_statement(stmt));
        
        return rows;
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
    
    /**
     * Removes automatic detections for a photo and stores the new scan results.
     * Confirmed and rejected faces are user corrections and are left untouched.
     */
    public void replace_auto_for_photo(PhotoID photo_id, Gee.List<FaceDetectionRow> rows)
        throws DatabaseError {
        Sqlite.Statement stmt;
        int res = db.prepare_v2("DELETE FROM FaceDetectionTable "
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
        Sqlite.Statement stmt;
        int res = db.prepare_v2("DELETE FROM FaceDetectionTable WHERE photo_id=?",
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
