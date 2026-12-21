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
 * Shared base for photo ledgers keyed by (photo_id, key).  Each subclass keeps
 * its own table, column and index names, and exposes the domain-specific
 * method names on top of these operations.
 */
public abstract class KeyedPhotoLedgerTable : DatabaseTable {
    protected string key_column;
    protected string timestamp_column;

    protected KeyedPhotoLedgerTable(string table_name, string key_column,
        string timestamp_column, string? index_name = null,
        string? index_columns = null) {
        set_table_name(table_name);
        this.key_column = key_column;
        this.timestamp_column = timestamp_column;

        Sqlite.Statement stmt;
        int res = db.prepare_v2("CREATE TABLE IF NOT EXISTS " + table_name + " ("
            + "photo_id INTEGER NOT NULL, "
            + key_column + " TEXT NOT NULL, "
            + timestamp_column + " INTEGER, "
            + "PRIMARY KEY (photo_id, " + key_column + ")"
            + ")", -1, out stmt);
        assert(res == Sqlite.OK);
        if (stmt.step() != Sqlite.DONE)
            fatal("create " + table_name, res);

        if (index_name != null && index_columns != null)
            create_index(index_name, index_columns);
    }

    public bool is_keyed(int64 photo_id, string key) {
        Sqlite.Statement stmt;
        int res = db.prepare_v2("SELECT 1 FROM " + table_name
            + " WHERE photo_id=? AND " + key_column + "=?", -1, out stmt);
        assert(res == Sqlite.OK);
        res = stmt.bind_int64(1, photo_id);
        assert(res == Sqlite.OK);
        res = stmt.bind_text(2, key);
        assert(res == Sqlite.OK);

        return stmt.step() == Sqlite.ROW;
    }

    /** Returns every photo id recorded for a key in one query. */
    public Gee.HashSet<int64?> get_keyed_photo_ids(string key) {
        Gee.HashSet<int64?> ids = new Gee.HashSet<int64?>(Int64Keys.hash, Int64Keys.equal);
        Sqlite.Statement stmt;
        int res = db.prepare_v2("SELECT photo_id FROM " + table_name
            + " WHERE " + key_column + "=?", -1, out stmt);
        if (res != Sqlite.OK)
            return ids;

        res = stmt.bind_text(1, key);
        if (res != Sqlite.OK)
            return ids;

        while (stmt.step() == Sqlite.ROW)
            ids.add(stmt.column_int64(0));

        return ids;
    }

    protected void mark_keyed(int64 photo_id, string key, string method)
        throws DatabaseError {
        Sqlite.Statement stmt;
        int res = db.prepare_v2("INSERT OR REPLACE INTO " + table_name
            + " (photo_id, " + key_column + ", " + timestamp_column
            + ") VALUES (?, ?, ?)", -1, out stmt);
        assert(res == Sqlite.OK);
        res = stmt.bind_int64(1, photo_id);
        assert(res == Sqlite.OK);
        res = stmt.bind_text(2, key);
        assert(res == Sqlite.OK);
        res = stmt.bind_int64(3, (int64) now_sec());
        assert(res == Sqlite.OK);
        res = stmt.step();
        if (res != Sqlite.DONE)
            throw_error(method, res);
    }

    public void remove_for_photo(int64 photo_id) throws DatabaseError {
        Sqlite.Statement stmt;
        int res = db.prepare_v2("DELETE FROM " + table_name + " WHERE photo_id=?",
            -1, out stmt);
        assert(res == Sqlite.OK);
        res = stmt.bind_int64(1, photo_id);
        assert(res == Sqlite.OK);
        res = stmt.step();
        if (res != Sqlite.DONE)
            throw_error(table_name + ".remove_for_photo", res);
    }

    protected void remove_for_key(string key, string method) throws DatabaseError {
        Sqlite.Statement stmt;
        int res = db.prepare_v2("DELETE FROM " + table_name
            + " WHERE " + key_column + "=?", -1, out stmt);
        assert(res == Sqlite.OK);
        res = stmt.bind_text(1, key);
        assert(res == Sqlite.OK);
        res = stmt.step();
        if (res != Sqlite.DONE)
            throw_error(method, res);
    }

    public void remove_all() throws DatabaseError {
        int res = db.exec("DELETE FROM " + table_name);
        if (res != Sqlite.OK)
            throw_error(table_name + ".remove_all", res);
    }

    public int count_rows() {
        Sqlite.Statement stmt;
        int res = db.prepare_v2("SELECT COUNT(*) FROM " + table_name, -1, out stmt);
        assert(res == Sqlite.OK);

        return (stmt.step() == Sqlite.ROW) ? stmt.column_int(0) : 0;
    }

    /**
     * Returns the key with the most recent timestamp, or null when the ledger
     * is empty.
     */
    public string? get_latest_key() {
        Sqlite.Statement stmt;
        int res = db.prepare_v2("SELECT " + key_column + " FROM " + table_name
            + " ORDER BY " + timestamp_column + " DESC LIMIT 1", -1, out stmt);
        assert(res == Sqlite.OK);

        return (stmt.step() == Sqlite.ROW) ? stmt.column_text(0) : null;
    }
}
