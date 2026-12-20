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

public class OcrLineRow : Object {
    public string provider_id = "";
    public string engine_key = "";
    public int block_index = 0;
    public int paragraph_index = 0;
    public int line_index = 0;
    public string text = "";
    public double x;
    public double y;
    public double width;
    public double height;
    public double confidence;
    public string? language;
}

/**
 * Rich OCR output: one row per recognized line, with a normalized bounding box
 * in display orientation.
 *
 * Rows are tagged with both the provider ID and the exact engine key so search
 * and the Text panel can read only the currently active engine.  The table and
 * its FTS5 trigram side table are created on demand; no schema version bump is
 * needed.  When the SQLite build lacks FTS5 or the trigram tokenizer, search
 * falls back to LIKE.
 */
public class OcrLineTable : DatabaseTable {
    private const string FTS_TABLE = "OcrFtsTable";

    private static OcrLineTable? instance = null;
    private bool fts_available = true;

    private OcrLineTable() {
        set_table_name("OcrLineTable");

        Sqlite.Statement stmt;
        int res = db.prepare_v2("CREATE TABLE IF NOT EXISTS OcrLineTable ("
            + "id INTEGER PRIMARY KEY, "
            + "photo_id INTEGER NOT NULL, "
            + "provider_id TEXT NOT NULL, "
            + "engine_key TEXT NOT NULL, "
            + "block_index INTEGER NOT NULL DEFAULT 0, "
            + "paragraph_index INTEGER NOT NULL DEFAULT 0, "
            + "line_index INTEGER NOT NULL DEFAULT 0, "
            + "text TEXT NOT NULL, "
            + "x REAL NOT NULL, "
            + "y REAL NOT NULL, "
            + "width REAL NOT NULL, "
            + "height REAL NOT NULL, "
            + "confidence REAL DEFAULT 0, "
            + "language TEXT"
            + ")", -1, out stmt);
        assert(res == Sqlite.OK);
        if (stmt.step() != Sqlite.DONE)
            fatal("create OcrLineTable", res);

        create_index("OcrLinePhotoIndex", "photo_id");
        create_index("OcrLineEngineIndex", "photo_id, engine_key");

        res = db.prepare_v2("CREATE VIRTUAL TABLE IF NOT EXISTS " + FTS_TABLE
            + " USING fts5(text, photo_id UNINDEXED, engine_key UNINDEXED, "
            + "tokenize='trigram')", -1, out stmt);
        if (res == Sqlite.OK && stmt.step() == Sqlite.DONE) {
            fts_available = true;
        } else {
            fts_available = false;
            debug("SQLite FTS5 trigram OCR index unavailable; using LIKE fallback");
        }
    }

    public static OcrLineTable get_instance() {
        if (instance == null)
            instance = new OcrLineTable();

        return instance;
    }

    public bool is_full_text_available() {
        return fts_available;
    }

    /**
     * Replaces the rows for one photo and one engine key.  Rows from a different
     * engine are left alone until that engine is rescanned or deleted.
     */
    public void replace_for_photo(PhotoID photo_id, string provider_id, string engine_key,
        Gee.List<OcrLineRow> lines) throws DatabaseError {
        delete_from_fts(photo_id, engine_key);
        delete_rows(photo_id, engine_key);

        foreach (OcrLineRow line in lines) {
            Sqlite.Statement stmt;
            int res = db.prepare_v2("INSERT INTO OcrLineTable "
                + "(photo_id, provider_id, engine_key, block_index, paragraph_index, "
                + "line_index, text, x, y, width, height, confidence, language) "
                + "VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)", -1, out stmt);
            assert(res == Sqlite.OK);

            res = stmt.bind_int64(1, photo_id.id);
            assert(res == Sqlite.OK);
            res = stmt.bind_text(2, provider_id);
            assert(res == Sqlite.OK);
            res = stmt.bind_text(3, engine_key);
            assert(res == Sqlite.OK);
            res = stmt.bind_int(4, line.block_index);
            assert(res == Sqlite.OK);
            res = stmt.bind_int(5, line.paragraph_index);
            assert(res == Sqlite.OK);
            res = stmt.bind_int(6, line.line_index);
            assert(res == Sqlite.OK);
            res = stmt.bind_text(7, line.text);
            assert(res == Sqlite.OK);
            res = stmt.bind_double(8, line.x);
            assert(res == Sqlite.OK);
            res = stmt.bind_double(9, line.y);
            assert(res == Sqlite.OK);
            res = stmt.bind_double(10, line.width);
            assert(res == Sqlite.OK);
            res = stmt.bind_double(11, line.height);
            assert(res == Sqlite.OK);
            res = stmt.bind_double(12, line.confidence);
            assert(res == Sqlite.OK);
            if (line.language != null)
                res = stmt.bind_text(13, line.language);
            else
                res = stmt.bind_null(13);
            assert(res == Sqlite.OK);

            res = stmt.step();
            if (res != Sqlite.DONE)
                throw_error("OcrLineTable.replace_for_photo", res);

            if (fts_available)
                insert_into_fts(photo_id, engine_key, line.text);
        }
    }

    public void remove_for_photo(PhotoID photo_id) throws DatabaseError {
        delete_from_fts(photo_id, null);
        delete_rows(photo_id, null);
    }

    public void remove_all() throws DatabaseError {
        if (fts_available) {
            int res = db.exec("DELETE FROM " + FTS_TABLE);
            if (res != Sqlite.OK)
                throw_error("OcrLineTable.remove_all_fts", res);
        }

        int res = db.exec("DELETE FROM OcrLineTable");
        if (res != Sqlite.OK)
            throw_error("OcrLineTable.remove_all", res);
    }
    
    /**
     * Removes every line stored by one provider.  Used by the per-engine delete
     * control in the OCR preferences page.
     */
    public void remove_for_provider(string provider_id) throws DatabaseError {
        if (fts_available) {
            Sqlite.Statement stmt;
            int res = db.prepare_v2("DELETE FROM " + FTS_TABLE + " WHERE photo_id IN "
                + "(SELECT photo_id FROM OcrLineTable WHERE provider_id=?) "
                + "AND engine_key IN (SELECT engine_key FROM OcrLineTable "
                + "WHERE provider_id=?)", -1, out stmt);
            if (res == Sqlite.OK) {
                stmt.bind_text(1, provider_id);
                stmt.bind_text(2, provider_id);
                stmt.step();
            }
        }

        Sqlite.Statement stmt;
        int res = db.prepare_v2("DELETE FROM OcrLineTable WHERE provider_id=?",
            -1, out stmt);
        assert(res == Sqlite.OK);
        res = stmt.bind_text(1, provider_id);
        assert(res == Sqlite.OK);
        res = stmt.step();
        if (res != Sqlite.DONE)
            throw_error("OcrLineTable.remove_for_provider", res);
    }
    
    /**
     * Removes every line stored for one exact engine key.
     */
    public void remove_for_engine(string engine_key) throws DatabaseError {
        if (fts_available) {
            Sqlite.Statement stmt;
            int res = db.prepare_v2("DELETE FROM " + FTS_TABLE + " WHERE engine_key=?",
                -1, out stmt);
            if (res == Sqlite.OK) {
                stmt.bind_text(1, engine_key);
                stmt.step();
            }
        }

        Sqlite.Statement stmt;
        int res = db.prepare_v2("DELETE FROM OcrLineTable WHERE engine_key=?",
            -1, out stmt);
        assert(res == Sqlite.OK);
        res = stmt.bind_text(1, engine_key);
        assert(res == Sqlite.OK);
        res = stmt.step();
        if (res != Sqlite.DONE)
            throw_error("OcrLineTable.remove_for_engine", res);
    }

    public void copy_for_photo(PhotoID source_id, PhotoID destination_id) throws DatabaseError {
        Gee.ArrayList<OcrLineRow> lines = new Gee.ArrayList<OcrLineRow>();
        foreach (OcrLineRow line in get_all_for_photo(source_id))
            lines.add(line);

        remove_for_photo(destination_id);

        foreach (OcrLineRow line in lines) {
            Sqlite.Statement stmt;
            int res = db.prepare_v2("INSERT INTO OcrLineTable "
                + "(photo_id, provider_id, engine_key, block_index, paragraph_index, "
                + "line_index, text, x, y, width, height, confidence, language) "
                + "VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)", -1, out stmt);
            assert(res == Sqlite.OK);

            res = stmt.bind_int64(1, destination_id.id);
            assert(res == Sqlite.OK);
            res = stmt.bind_text(2, line.provider_id);
            assert(res == Sqlite.OK);
            res = stmt.bind_text(3, line.engine_key);
            assert(res == Sqlite.OK);
            res = stmt.bind_int(4, line.block_index);
            assert(res == Sqlite.OK);
            res = stmt.bind_int(5, line.paragraph_index);
            assert(res == Sqlite.OK);
            res = stmt.bind_int(6, line.line_index);
            assert(res == Sqlite.OK);
            res = stmt.bind_text(7, line.text);
            assert(res == Sqlite.OK);
            res = stmt.bind_double(8, line.x);
            assert(res == Sqlite.OK);
            res = stmt.bind_double(9, line.y);
            assert(res == Sqlite.OK);
            res = stmt.bind_double(10, line.width);
            assert(res == Sqlite.OK);
            res = stmt.bind_double(11, line.height);
            assert(res == Sqlite.OK);
            res = stmt.bind_double(12, line.confidence);
            assert(res == Sqlite.OK);
            if (line.language != null)
                res = stmt.bind_text(13, line.language);
            else
                res = stmt.bind_null(13);
            assert(res == Sqlite.OK);

            res = stmt.step();
            if (res != Sqlite.DONE)
                throw_error("OcrLineTable.copy_for_photo", res);

            if (fts_available)
                insert_into_fts(destination_id, line.engine_key, line.text);
        }
    }

    public Gee.List<OcrLineRow> get_for_photo(PhotoID photo_id, string engine_key,
        double min_confidence = 0.0) {
        return get_rows(photo_id, engine_key, min_confidence);
    }

    public Gee.List<OcrLineRow> get_all_for_photo(PhotoID photo_id) {
        return get_rows(photo_id, null, 0.0);
    }

    private Gee.List<OcrLineRow> get_rows(PhotoID photo_id, string? engine_key,
        double min_confidence) {
        Gee.ArrayList<OcrLineRow> lines = new Gee.ArrayList<OcrLineRow>();

        Sqlite.Statement stmt;
        string sql = "SELECT provider_id, engine_key, block_index, paragraph_index, "
            + "line_index, text, x, y, width, height, confidence, language "
            + "FROM OcrLineTable WHERE photo_id=?";
        if (engine_key != null)
            sql += " AND engine_key=?";
        if (min_confidence > 0.0)
            sql += " AND confidence>=?";
        sql += " ORDER BY block_index, paragraph_index, line_index, id";

        int res = db.prepare_v2(sql, -1, out stmt);
        assert(res == Sqlite.OK);
        int parameter = 1;
        res = stmt.bind_int64(parameter++, photo_id.id);
        assert(res == Sqlite.OK);
        if (engine_key != null) {
            res = stmt.bind_text(parameter++, engine_key);
            assert(res == Sqlite.OK);
        }
        if (min_confidence > 0.0) {
            res = stmt.bind_double(parameter++, min_confidence);
            assert(res == Sqlite.OK);
        }

        while ((res = stmt.step()) == Sqlite.ROW) {
            OcrLineRow line = new OcrLineRow();
            line.provider_id = stmt.column_text(0) ?? "";
            line.engine_key = stmt.column_text(1) ?? "";
            line.block_index = stmt.column_int(2);
            line.paragraph_index = stmt.column_int(3);
            line.line_index = stmt.column_int(4);
            line.text = stmt.column_text(5) ?? "";
            line.x = stmt.column_double(6);
            line.y = stmt.column_double(7);
            line.width = stmt.column_double(8);
            line.height = stmt.column_double(9);
            line.confidence = stmt.column_double(10);
            line.language = stmt.column_text(11);
            lines.add(line);
        }

        return lines;
    }

    public string get_text_for_photo(PhotoID photo_id, string engine_key) {
        StringBuilder builder = new StringBuilder();
        foreach (OcrLineRow line in get_for_photo(photo_id, engine_key)) {
            if (is_string_empty(line.text))
                continue;

            if (builder.len > 0)
                builder.append_c('\n');
            builder.append(line.text);
        }

        return builder.str;
    }

    public bool has_text(PhotoID photo_id, string engine_key) {
        Sqlite.Statement stmt;
        int res = db.prepare_v2("SELECT 1 FROM OcrLineTable "
            + "WHERE photo_id=? AND engine_key=? LIMIT 1", -1, out stmt);
        assert(res == Sqlite.OK);
        res = stmt.bind_int64(1, photo_id.id);
        assert(res == Sqlite.OK);
        res = stmt.bind_text(2, engine_key);
        assert(res == Sqlite.OK);

        return stmt.step() == Sqlite.ROW;
    }

    /**
     * Returns photo IDs whose OCR text contains the supplied word for the given
     * engine.  FTS is used for 3+ character terms when available; a miss is not
     * retried as a LIKE scan.
     */
    public Gee.HashSet<int64?> search(string word, string engine_key,
        double min_confidence = 0.0) {
        Gee.HashSet<int64?> matches = new Gee.HashSet<int64?>(Int64Keys.hash, Int64Keys.equal);
        if (is_string_empty(word))
            return matches;

        if (fts_available && word.length >= 3) {
            search_fts(word, engine_key, min_confidence, matches);

            return matches;
        }

        search_like(word, engine_key, min_confidence, matches);

        return matches;
    }

    /**
     * Returns the distinct IDs of photos that have at least one recognized line
     * for the supplied engine.  Used by the "Text in Photos" sidebar page and
     * the "Photos with text" filter; the caller still reads paragraphs per
     * photo.
     */
    public Gee.List<int64?> get_indexed_photo_ids(string engine_key,
        double min_confidence = 0.0) {
        Gee.ArrayList<int64?> photo_ids = new Gee.ArrayList<int64?>();

        Sqlite.Statement stmt;
        string sql = "SELECT DISTINCT photo_id FROM OcrLineTable WHERE engine_key=?";
        if (min_confidence > 0.0)
            sql += " AND confidence>=?";
        sql += " ORDER BY photo_id DESC";
        int res = db.prepare_v2(sql, -1, out stmt);
        assert(res == Sqlite.OK);
        res = stmt.bind_text(1, engine_key);
        assert(res == Sqlite.OK);
        if (min_confidence > 0.0) {
            res = stmt.bind_double(2, min_confidence);
            assert(res == Sqlite.OK);
        }

        while ((res = stmt.step()) == Sqlite.ROW)
            photo_ids.add(stmt.column_int64(0));

        return photo_ids;
    }

    public bool has_any(string? engine_key = null) {
        Sqlite.Statement stmt;
        string sql = "SELECT 1 FROM OcrLineTable";
        if (engine_key != null)
            sql += " WHERE engine_key=?";
        sql += " LIMIT 1";

        int res = db.prepare_v2(sql, -1, out stmt);
        assert(res == Sqlite.OK);
        if (engine_key != null) {
            res = stmt.bind_text(1, engine_key);
            assert(res == Sqlite.OK);
        }

        return stmt.step() == Sqlite.ROW;
    }

    public int count(string? engine_key = null) {
        Sqlite.Statement stmt;
        string sql = "SELECT COUNT(*) FROM OcrLineTable";
        if (engine_key != null)
            sql += " WHERE engine_key=?";

        int res = db.prepare_v2(sql, -1, out stmt);
        assert(res == Sqlite.OK);
        if (engine_key != null) {
            res = stmt.bind_text(1, engine_key);
            assert(res == Sqlite.OK);
        }

        return (stmt.step() == Sqlite.ROW) ? stmt.column_int(0) : 0;
    }

    private void search_fts(string word, string engine_key, double min_confidence,
        Gee.HashSet<int64?> matches) {
        string escaped = word.down().replace("\"", "\"\"");
        Sqlite.Statement stmt;
        string sql = "SELECT DISTINCT " + FTS_TABLE + ".photo_id FROM " + FTS_TABLE
            + " JOIN OcrLineTable l ON l.photo_id=" + FTS_TABLE + ".photo_id"
            + " AND l.engine_key=" + FTS_TABLE + ".engine_key"
            + " WHERE " + FTS_TABLE + ".engine_key=? AND " + FTS_TABLE + " MATCH ?";
        if (min_confidence > 0.0)
            sql += " AND l.confidence>=?";
        int res = db.prepare_v2(sql, -1, out stmt);
        if (res != Sqlite.OK)
            return;

        int parameter = 1;
        res = stmt.bind_text(parameter++, engine_key);
        if (res != Sqlite.OK)
            return;
        res = stmt.bind_text(parameter++, "\"%s\"".printf(escaped));
        if (res != Sqlite.OK)
            return;
        if (min_confidence > 0.0) {
            res = stmt.bind_double(parameter++, min_confidence);
            if (res != Sqlite.OK)
                return;
        }

        while ((res = stmt.step()) == Sqlite.ROW)
            matches.add(stmt.column_int64(0));
    }

    private void search_like(string word, string engine_key, double min_confidence,
        Gee.HashSet<int64?> matches) {
        Sqlite.Statement stmt;
        string sql = "SELECT DISTINCT photo_id FROM OcrLineTable "
            + "WHERE engine_key=? AND LOWER(text) LIKE ?";
        if (min_confidence > 0.0)
            sql += " AND confidence>=?";
        int res = db.prepare_v2(sql, -1, out stmt);
        if (res != Sqlite.OK)
            return;

        int parameter = 1;
        res = stmt.bind_text(parameter++, engine_key);
        if (res != Sqlite.OK)
            return;
        res = stmt.bind_text(parameter++, "%%%s%%".printf(word.down()));
        if (res != Sqlite.OK)
            return;
        if (min_confidence > 0.0) {
            res = stmt.bind_double(parameter++, min_confidence);
            if (res != Sqlite.OK)
                return;
        }

        while ((res = stmt.step()) == Sqlite.ROW)
            matches.add(stmt.column_int64(0));
    }

    private void delete_rows(PhotoID photo_id, string? engine_key) throws DatabaseError {
        Sqlite.Statement stmt;
        string sql = "DELETE FROM OcrLineTable WHERE photo_id=?";
        if (engine_key != null)
            sql += " AND engine_key=?";

        int res = db.prepare_v2(sql, -1, out stmt);
        assert(res == Sqlite.OK);
        res = stmt.bind_int64(1, photo_id.id);
        assert(res == Sqlite.OK);
        if (engine_key != null) {
            res = stmt.bind_text(2, engine_key);
            assert(res == Sqlite.OK);
        }

        res = stmt.step();
        if (res != Sqlite.DONE)
            throw_error("OcrLineTable.delete_rows", res);
    }

    private void delete_from_fts(PhotoID photo_id, string? engine_key) {
        if (!fts_available)
            return;

        Sqlite.Statement stmt;
        string sql = "DELETE FROM " + FTS_TABLE + " WHERE photo_id=?";
        if (engine_key != null)
            sql += " AND engine_key=?";

        int res = db.prepare_v2(sql, -1, out stmt);
        if (res != Sqlite.OK)
            return;

        res = stmt.bind_int64(1, photo_id.id);
        if (res != Sqlite.OK)
            return;
        if (engine_key != null) {
            res = stmt.bind_text(2, engine_key);
            if (res != Sqlite.OK)
                return;
        }

        stmt.step();
    }

    private void insert_into_fts(PhotoID photo_id, string engine_key, string text)
        throws DatabaseError {
        Sqlite.Statement stmt;
        int res = db.prepare_v2("INSERT INTO " + FTS_TABLE
            + " (text, photo_id, engine_key) VALUES (?, ?, ?)", -1, out stmt);
        assert(res == Sqlite.OK);

        res = stmt.bind_text(1, text.down());
        assert(res == Sqlite.OK);
        res = stmt.bind_int64(2, photo_id.id);
        assert(res == Sqlite.OK);
        res = stmt.bind_text(3, engine_key);
        assert(res == Sqlite.OK);

        res = stmt.step();
        if (res != Sqlite.DONE)
            throw_error("OcrLineTable.insert_into_fts", res);
    }
}
