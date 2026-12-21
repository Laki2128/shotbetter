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

    /** Returns all photo ids already scanned for a model in one query. */
    public Gee.HashSet<int64?> get_scanned_photo_ids(string model_id) {
        Gee.HashSet<int64?> ids = new Gee.HashSet<int64?>(Int64Keys.hash, Int64Keys.equal);
        Sqlite.Statement stmt;
        int res = db.prepare_v2("SELECT photo_id FROM FaceScanTable WHERE model_id=?",
            -1, out stmt);
        if (res != Sqlite.OK)
            return ids;

        res = stmt.bind_text(1, model_id);
        if (res != Sqlite.OK)
            return ids;

        while (stmt.step() == Sqlite.ROW)
            ids.add(stmt.column_int64(0));

        return ids;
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
