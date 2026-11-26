/* Copyright 2026
 *
 * This software is licensed under the GNU Lesser General Public License
 * (version 2.1 or later).  See the COPYING file in this distribution.
 */

public class LabelScanRow : Object {
    public int64 photo_id = 0;
    public string model_id = "";
    public time_t scanned_at = 0;
}

/**
 * Records which photos have been embedded by which content-search model.
 *
 * A row is written only after a successful embedding, so a missing helper or
 * model pack does not permanently mark photos as scanned.  Changing the model
 * ID makes the photo unscanned again because vectors from different models
 * cannot be compared.
 */
public class LabelScanTable : DatabaseTable {
    private static LabelScanTable? instance = null;
    
    private LabelScanTable() {
        set_table_name("LabelScanTable");
        
        Sqlite.Statement stmt;
        int res = db.prepare_v2("CREATE TABLE IF NOT EXISTS LabelScanTable ("
            + "photo_id INTEGER NOT NULL, "
            + "model_id TEXT NOT NULL, "
            + "scanned_at INTEGER, "
            + "PRIMARY KEY (photo_id, model_id)"
            + ")", -1, out stmt);
        assert(res == Sqlite.OK);
        if (stmt.step() != Sqlite.DONE)
            fatal("create LabelScanTable", res);

        create_index("LabelScanScannedAtIndex", "scanned_at");
    }
    
    public static LabelScanTable get_instance() {
        if (instance == null)
            instance = new LabelScanTable();
        
        return instance;
    }
    
    public bool is_scanned(PhotoID photo_id, string model_id) {
        Sqlite.Statement stmt;
        int res = db.prepare_v2("SELECT 1 FROM LabelScanTable "
            + "WHERE photo_id=? AND model_id=?", -1, out stmt);
        assert(res == Sqlite.OK);
        res = stmt.bind_int64(1, photo_id.id);
        assert(res == Sqlite.OK);
        res = stmt.bind_text(2, model_id);
        assert(res == Sqlite.OK);
        
        return stmt.step() == Sqlite.ROW;
    }
    
    public void mark_scanned(PhotoID photo_id, string model_id) throws DatabaseError {
        Sqlite.Statement stmt;
        int res = db.prepare_v2("INSERT OR REPLACE INTO LabelScanTable "
            + "(photo_id, model_id, scanned_at) VALUES (?, ?, ?)", -1, out stmt);
        assert(res == Sqlite.OK);
        res = stmt.bind_int64(1, photo_id.id);
        assert(res == Sqlite.OK);
        res = stmt.bind_text(2, model_id);
        assert(res == Sqlite.OK);
        res = stmt.bind_int64(3, (int64) now_sec());
        assert(res == Sqlite.OK);
        res = stmt.step();
        if (res != Sqlite.DONE)
            throw_error("LabelScanTable.mark_scanned", res);
    }
    
    /**
     * Returns the model ID with the most recent successful scan, or null when
     * no photo has been embedded yet.
     */
    public string? get_latest_model_id() {
        Sqlite.Statement stmt;
        int res = db.prepare_v2("SELECT model_id FROM LabelScanTable "
            + "ORDER BY scanned_at DESC LIMIT 1", -1, out stmt);
        assert(res == Sqlite.OK);
        
        return (stmt.step() == Sqlite.ROW) ? stmt.column_text(0) : null;
    }
    
    public void remove_for_photo(PhotoID photo_id) throws DatabaseError {
        Sqlite.Statement stmt;
        int res = db.prepare_v2("DELETE FROM LabelScanTable WHERE photo_id=?",
            -1, out stmt);
        assert(res == Sqlite.OK);
        res = stmt.bind_int64(1, photo_id.id);
        assert(res == Sqlite.OK);
        res = stmt.step();
        if (res != Sqlite.DONE)
            throw_error("LabelScanTable.remove_for_photo", res);
    }
    
    public void remove_all() throws DatabaseError {
        int res = db.exec("DELETE FROM LabelScanTable");
        if (res != Sqlite.OK)
            throw_error("LabelScanTable.remove_all", res);
    }
    
    public int count() {
        Sqlite.Statement stmt;
        int res = db.prepare_v2("SELECT COUNT(*) FROM LabelScanTable", -1, out stmt);
        assert(res == Sqlite.OK);
        
        return (stmt.step() == Sqlite.ROW) ? stmt.column_int(0) : 0;
    }
}
