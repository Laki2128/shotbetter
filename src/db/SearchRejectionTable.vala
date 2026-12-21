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

public class SearchRejectionRow : Object {
    public int64 photo_id = 0;
    public string query_key = "";
    public time_t created_at = 0;
}

/**
 * Photos the user explicitly rejected for a normalised search query.
 *
 * These rows are user corrections, not derived analysis data.  They are keyed
 * by query text rather than model ID so they survive re-embedding and a model
 * pack change.
 */
public class SearchRejectionTable : KeyedPhotoLedgerTable {
    private static SearchRejectionTable? instance = null;
    
    private SearchRejectionTable() {
        base("SearchRejectionTable", "query_key", "created_at",
            "SearchRejectionQueryIndex", "query_key");
    }
    
    public static SearchRejectionTable get_instance() {
        if (instance == null)
            instance = new SearchRejectionTable();
        
        return instance;
    }
    
    public bool is_rejected(PhotoID photo_id, string query_key) {
        return is_keyed(photo_id.id, query_key);
    }
    
    public Gee.HashSet<int64?> get_rejected_photo_ids(string query_key) {
        return get_keyed_photo_ids(query_key);
    }
    
    public void reject(PhotoID photo_id, string query_key) throws DatabaseError {
        if (query_key.strip() == "")
            throw new DatabaseError.ERROR("SearchRejectionTable.reject: empty query key");
        
        mark_keyed(photo_id.id, query_key, "SearchRejectionTable.reject");
    }
    
    public void restore(PhotoID photo_id, string query_key) throws DatabaseError {
        Sqlite.Statement stmt;
        int res = db.prepare_v2("DELETE FROM SearchRejectionTable "
            + "WHERE photo_id=? AND query_key=?", -1, out stmt);
        assert(res == Sqlite.OK);
        res = stmt.bind_int64(1, photo_id.id);
        assert(res == Sqlite.OK);
        res = stmt.bind_text(2, query_key);
        assert(res == Sqlite.OK);
        res = stmt.step();
        if (res != Sqlite.DONE)
            throw_error("SearchRejectionTable.restore", res);
    }
    
    public void remove_all_for_query(string query_key) throws DatabaseError {
        remove_for_key(query_key, "SearchRejectionTable.remove_all_for_query");
    }
    
    public void remove_for_photo(PhotoID photo_id) throws DatabaseError {
        base.remove_for_photo(photo_id.id);
    }
    
    public new void remove_all() throws DatabaseError {
        base.remove_all();
    }
    
    public int count_for_query(string query_key) {
        Sqlite.Statement stmt;
        int res = db.prepare_v2("SELECT COUNT(*) FROM SearchRejectionTable "
            + "WHERE query_key=?", -1, out stmt);
        assert(res == Sqlite.OK);
        res = stmt.bind_text(1, query_key);
        assert(res == Sqlite.OK);
        
        return (stmt.step() == Sqlite.ROW) ? stmt.column_int(0) : 0;
    }
    
    public int count() {
        return count_rows();
    }
}
