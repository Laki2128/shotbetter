/* Copyright 2026
 *
 * This software is licensed under the GNU Lesser General Public License
 * (version 2.1 or later).  See the COPYING file in this distribution.
 */

public class FaceScanRow : Object {
    public int64 photo_id = 0;
    public string model_id = "";
    public time_t scanned_at = 0;
}

/**
 * Records which photos have been analysed by which face model.
 *
 * A row is written even when no faces were found, so an empty photo is not
 * scanned again.  A different model_id marks the photo as unscanned because
 * embeddings from different models cannot be compared.
 */
public class FaceScanTable : DatabaseTable {
    private static FaceScanTable? instance = null;
    
    private FaceScanTable() {
        set_table_name("FaceScanTable");
        
        Sqlite.Statement stmt;
        int res = db.prepare_v2("CREATE TABLE IF NOT EXISTS FaceScanTable ("
            + "photo_id INTEGER NOT NULL, "
            + "model_id TEXT NOT NULL, "
            + "scanned_at INTEGER, "
            + "PRIMARY KEY (photo_id, model_id)"
            + ")", -1, out stmt);
        assert(res == Sqlite.OK);
        if (stmt.step() != Sqlite.DONE)
            fatal("create FaceScanTable", res);
    }
    
    public static FaceScanTable get_instance() {
        if (instance == null)
            instance = new FaceScanTable();
        
        return instance;
    }
    
    public bool is_scanned(PhotoID photo_id, string model_id) {
        Sqlite.Statement stmt;
        int res = db.prepare_v2("SELECT 1 FROM FaceScanTable "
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
        int res = db.prepare_v2("INSERT OR REPLACE INTO FaceScanTable "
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
            throw_error("FaceScanTable.mark_scanned", res);
    }
    
    public void remove_for_photo(PhotoID photo_id) throws DatabaseError {
        Sqlite.Statement stmt;
        int res = db.prepare_v2("DELETE FROM FaceScanTable WHERE photo_id=?",
            -1, out stmt);
        assert(res == Sqlite.OK);
        res = stmt.bind_int64(1, photo_id.id);
        assert(res == Sqlite.OK);
        res = stmt.step();
        if (res != Sqlite.DONE)
            throw_error("FaceScanTable.remove_for_photo", res);
    }
    
    public void remove_all() throws DatabaseError {
        int res = db.exec("DELETE FROM FaceScanTable");
        if (res != Sqlite.OK)
            throw_error("FaceScanTable.remove_all", res);
    }
    
    public int count() {
        Sqlite.Statement stmt;
        int res = db.prepare_v2("SELECT COUNT(*) FROM FaceScanTable", -1, out stmt);
        assert(res == Sqlite.OK);
        
        return (stmt.step() == Sqlite.ROW) ? stmt.column_int(0) : 0;
    }
}
