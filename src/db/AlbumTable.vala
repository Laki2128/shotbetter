/* SPDX-License-Identifier: GPL-3.0-or-later
 * Copyright 2011 Yorba Foundation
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

public struct AlbumID {
    public const int64 INVALID = -1;

    public int64 id;

    public AlbumID(int64 id = INVALID) {
        this.id = id;
    }

    public bool is_invalid() {
        return (id == INVALID);
    }

    public bool is_valid() {
        return (id != INVALID);
    }
}

public struct AlbumRow {
    public AlbumID album_id;
    public string name;
    public Gee.Set<string>? source_id_list;
    public time_t time_created;
}

public class AlbumTable : DatabaseTable {
    private static AlbumTable instance = null;

    private AlbumTable() {
        set_table_name("AlbumTable");

        Sqlite.Statement stmt;
        int res = db.prepare_v2("CREATE TABLE IF NOT EXISTS AlbumTable ("
            + "id INTEGER PRIMARY KEY, "
            + "name TEXT UNIQUE NOT NULL, "
            + "time_created INTEGER"
            + ")", -1, out stmt);
        assert(res == Sqlite.OK);

        res = stmt.step();
        if (res != Sqlite.DONE)
            fatal("create AlbumTable", res);

        res = db.prepare_v2("CREATE TABLE IF NOT EXISTS AlbumPhotoTable ("
            + "album_id INTEGER NOT NULL, "
            + "source_id TEXT NOT NULL, "
            + "PRIMARY KEY (album_id, source_id)"
            + ")", -1, out stmt);
        assert(res == Sqlite.OK);

        res = stmt.step();
        if (res != Sqlite.DONE)
            fatal("create AlbumPhotoTable", res);

        res = db.prepare_v2("CREATE INDEX IF NOT EXISTS AlbumPhotoSourceIndex "
            + "ON AlbumPhotoTable (source_id)", -1, out stmt);
        assert(res == Sqlite.OK);

        res = stmt.step();
        if (res != Sqlite.DONE)
            fatal("create AlbumPhotoSourceIndex", res);
    }

    public static AlbumTable get_instance() {
        if (instance == null)
            instance = new AlbumTable();

        return instance;
    }

    public AlbumRow add(string name, time_t time_created = 0) throws DatabaseError {
        if (time_created == 0)
            time_created = (time_t) now_sec();

        Sqlite.Statement stmt;
        int res = db.prepare_v2("INSERT INTO AlbumTable (name, time_created) VALUES (?, ?)",
            -1, out stmt);
        assert(res == Sqlite.OK);

        res = stmt.bind_text(1, name);
        assert(res == Sqlite.OK);
        res = stmt.bind_int64(2, time_created);
        assert(res == Sqlite.OK);

        res = stmt.step();
        if (res != Sqlite.DONE)
            throw_error("AlbumTable.add", res);

        AlbumRow row = AlbumRow();
        row.album_id = AlbumID(db.last_insert_rowid());
        row.name = name;
        row.time_created = time_created;

        return row;
    }

    // Restores an album with a known ID, used when undoing a delete.
    public AlbumRow create_from_row(AlbumRow row) throws DatabaseError {
        Sqlite.Statement stmt;
        int res = db.prepare_v2("INSERT INTO AlbumTable (id, name, time_created) VALUES (?, ?, ?)",
            -1, out stmt);
        assert(res == Sqlite.OK);

        res = stmt.bind_int64(1, row.album_id.id);
        assert(res == Sqlite.OK);
        res = stmt.bind_text(2, row.name);
        assert(res == Sqlite.OK);
        res = stmt.bind_int64(3, row.time_created);
        assert(res == Sqlite.OK);

        res = stmt.step();
        if (res != Sqlite.DONE)
            throw_error("AlbumTable.create_from_row", res);

        return row;
    }

    public void remove(AlbumID album_id) throws DatabaseError {
        Sqlite.Statement stmt;
        int res = db.prepare_v2("DELETE FROM AlbumPhotoTable WHERE album_id=?", -1, out stmt);
        assert(res == Sqlite.OK);

        res = stmt.bind_int64(1, album_id.id);
        assert(res == Sqlite.OK);

        res = stmt.step();
        if (res != Sqlite.DONE)
            throw_error("AlbumTable.remove_memberships", res);

        delete_by_id(album_id.id);
    }

    public Gee.List<AlbumRow?> get_all_rows() throws DatabaseError {
        Sqlite.Statement stmt;
        int res = db.prepare_v2("SELECT id, name, time_created FROM AlbumTable ORDER BY id",
            -1, out stmt);
        assert(res == Sqlite.OK);

        Gee.List<AlbumRow?> rows = new Gee.ArrayList<AlbumRow?>();

        for (;;) {
            res = stmt.step();
            if (res == Sqlite.DONE)
                break;
            else if (res != Sqlite.ROW)
                throw_error("AlbumTable.get_all_rows", res);

            AlbumRow row = AlbumRow();
            row.album_id = AlbumID(stmt.column_int64(0));
            row.name = stmt.column_text(1);
            row.time_created = (time_t) stmt.column_int64(2);

            rows.add(row);
        }

        return rows;
    }

    public Gee.HashMap<string, Gee.HashSet<string>> get_all_memberships() throws DatabaseError {
        Sqlite.Statement stmt;
        int res = db.prepare_v2("SELECT album_id, source_id FROM AlbumPhotoTable", -1, out stmt);
        assert(res == Sqlite.OK);

        Gee.HashMap<string, Gee.HashSet<string>> memberships =
            new Gee.HashMap<string, Gee.HashSet<string>>();

        for (;;) {
            res = stmt.step();
            if (res == Sqlite.DONE)
                break;
            else if (res != Sqlite.ROW)
                throw_error("AlbumTable.get_all_memberships", res);

            string album_key = stmt.column_int64(0).to_string();
            Gee.HashSet<string>? source_ids = memberships.get(album_key);
            if (source_ids == null) {
                source_ids = new Gee.HashSet<string>();
                memberships.set(album_key, source_ids);
            }

            source_ids.add(stmt.column_text(1));
        }

        return memberships;
    }

    public void rename(AlbumID album_id, string new_name) throws DatabaseError {
        update_text_by_id_2(album_id.id, "name", new_name);
    }

    public void add_source(AlbumID album_id, string source_id) throws DatabaseError {
        Sqlite.Statement stmt;
        int res = db.prepare_v2("INSERT OR IGNORE INTO AlbumPhotoTable (album_id, source_id) "
            + "VALUES (?, ?)", -1, out stmt);
        assert(res == Sqlite.OK);

        res = stmt.bind_int64(1, album_id.id);
        assert(res == Sqlite.OK);
        res = stmt.bind_text(2, source_id);
        assert(res == Sqlite.OK);

        res = stmt.step();
        if (res != Sqlite.DONE)
            throw_error("AlbumTable.add_source", res);
    }

    public void remove_source(AlbumID album_id, string source_id) throws DatabaseError {
        Sqlite.Statement stmt;
        int res = db.prepare_v2("DELETE FROM AlbumPhotoTable WHERE album_id=? AND source_id=?",
            -1, out stmt);
        assert(res == Sqlite.OK);

        res = stmt.bind_int64(1, album_id.id);
        assert(res == Sqlite.OK);
        res = stmt.bind_text(2, source_id);
        assert(res == Sqlite.OK);

        res = stmt.step();
        if (res != Sqlite.DONE)
            throw_error("AlbumTable.remove_source", res);
    }

    public void set_sources(AlbumID album_id, Gee.Collection<string> source_ids)
        throws DatabaseError {
        Sqlite.Statement stmt;
        int res = db.prepare_v2("DELETE FROM AlbumPhotoTable WHERE album_id=?", -1, out stmt);
        assert(res == Sqlite.OK);

        res = stmt.bind_int64(1, album_id.id);
        assert(res == Sqlite.OK);

        res = stmt.step();
        if (res != Sqlite.DONE)
            throw_error("AlbumTable.set_sources", res);

        foreach (string source_id in source_ids)
            add_source(album_id, source_id);
    }
}
