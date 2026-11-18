/* Copyright 2026
 *
 * This software is licensed under the GNU Lesser General Public License
 * (version 2.1 or later).  See the COPYING file in this distribution.
 */

public class OcrLineRow : Object {
    public int line_number;
    public string text = "";
    public double x;
    public double y;
    public double width;
    public double height;
    public double confidence;
    public string? language;
}

/**
 * Rich OCR output: one row per recognized line, with a normalized bounding box.
 *
 * The table is created on demand like the other optional tables, so no schema
 * version bump is required.  An FTS5 side table provides fast text lookup; if
 * the SQLite build lacks FTS5 (or the trigram tokenizer) the class transparently
 * falls back to LIKE scans.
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
            + "line_number INTEGER NOT NULL, "
            + "text TEXT NOT NULL, "
            + "x REAL NOT NULL, "
            + "y REAL NOT NULL, "
            + "width REAL NOT NULL, "
            + "height REAL NOT NULL, "
            + "confidence REAL DEFAULT 0, "
            + "language TEXT"
            + ")", -1, out stmt);
        assert(res == Sqlite.OK);
        
        res = stmt.step();
        if (res != Sqlite.DONE)
            fatal("create OcrLineTable", res);
        
        res = db.prepare_v2("CREATE INDEX IF NOT EXISTS OcrLinePhotoIndex "
            + "ON OcrLineTable (photo_id)", -1, out stmt);
        assert(res == Sqlite.OK);
        
        res = stmt.step();
        if (res != Sqlite.DONE)
            fatal("create OcrLinePhotoIndex", res);
        
        res = db.prepare_v2("CREATE VIRTUAL TABLE IF NOT EXISTS " + FTS_TABLE
            + " USING fts5(text, photo_id UNINDEXED, tokenize='trigram')", -1, out stmt);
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
    
    public void replace_for_photo(PhotoID photo_id, Gee.List<OcrLineRow> lines) throws DatabaseError {
        delete_from_fts(photo_id);
        delete_rows(photo_id);
        
        for (int ctr = 0; ctr < lines.size; ctr++) {
            OcrLineRow line = lines[ctr];
            
            Sqlite.Statement stmt;
            int res = db.prepare_v2("INSERT INTO OcrLineTable "
                + "(photo_id, line_number, text, x, y, width, height, confidence, language) "
                + "VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?)", -1, out stmt);
            assert(res == Sqlite.OK);
            
            res = stmt.bind_int64(1, photo_id.id);
            assert(res == Sqlite.OK);
            res = stmt.bind_int(2, ctr);
            assert(res == Sqlite.OK);
            res = stmt.bind_text(3, line.text);
            assert(res == Sqlite.OK);
            res = stmt.bind_double(4, line.x);
            assert(res == Sqlite.OK);
            res = stmt.bind_double(5, line.y);
            assert(res == Sqlite.OK);
            res = stmt.bind_double(6, line.width);
            assert(res == Sqlite.OK);
            res = stmt.bind_double(7, line.height);
            assert(res == Sqlite.OK);
            res = stmt.bind_double(8, line.confidence);
            assert(res == Sqlite.OK);
            if (line.language != null)
                res = stmt.bind_text(9, line.language);
            else
                res = stmt.bind_null(9);
            assert(res == Sqlite.OK);
            
            res = stmt.step();
            if (res != Sqlite.DONE)
                throw_error("OcrLineTable.replace_for_photo", res);
            
            if (fts_available)
                insert_into_fts(photo_id, line.text);
        }
    }
    
    public void remove(PhotoID photo_id) throws DatabaseError {
        delete_from_fts(photo_id);
        delete_rows(photo_id);
    }
    
    public void copy_for_photo(PhotoID source_id, PhotoID destination_id) throws DatabaseError {
        Gee.List<OcrLineRow> lines = get_for_photo(source_id);
        replace_for_photo(destination_id, lines);
    }
    
    public Gee.List<OcrLineRow> get_for_photo(PhotoID photo_id) {
        Gee.ArrayList<OcrLineRow> lines = new Gee.ArrayList<OcrLineRow>();
        
        Sqlite.Statement stmt;
        int res = db.prepare_v2("SELECT text, x, y, width, height, confidence, language "
            + "FROM OcrLineTable WHERE photo_id=? ORDER BY line_number", -1, out stmt);
        assert(res == Sqlite.OK);
        
        res = stmt.bind_int64(1, photo_id.id);
        assert(res == Sqlite.OK);
        
        int line_number = 0;
        while ((res = stmt.step()) == Sqlite.ROW) {
            OcrLineRow line = new OcrLineRow();
            line.line_number = line_number++;
            line.text = stmt.column_text(0);
            line.x = stmt.column_double(1);
            line.y = stmt.column_double(2);
            line.width = stmt.column_double(3);
            line.height = stmt.column_double(4);
            line.confidence = stmt.column_double(5);
            line.language = stmt.column_text(6);
            lines.add(line);
        }
        
        return lines;
    }
    
    /**
     * Returns photo IDs whose OCR text contains the supplied word.  This is used
     * by the in-memory search predicate as an additional text source.
     */
    public Gee.HashSet<int64?> search(string word) {
        Gee.HashSet<int64?> matches = new Gee.HashSet<int64?>(Int64Keys.hash, Int64Keys.equal);
        if (word == "")
            return matches;
        
        if (fts_available && word.length >= 3) {
            if (search_fts(word, matches) && matches.size > 0)
                return matches;
        }
        
        search_like(word, matches);
        
        return matches;
    }
    
    private bool search_fts(string word, Gee.HashSet<int64?> matches) {
        string escaped = word.replace("\"", "\"\"");
        Sqlite.Statement stmt;
        int res = db.prepare_v2("SELECT DISTINCT photo_id FROM " + FTS_TABLE
            + " WHERE " + FTS_TABLE + " MATCH ?", -1, out stmt);
        if (res != Sqlite.OK)
            return false;
        
        res = stmt.bind_text(1, "\"%s\"".printf(escaped));
        if (res != Sqlite.OK)
            return false;
        
        while ((res = stmt.step()) == Sqlite.ROW)
            matches.add(stmt.column_int64(0));
        
        return res == Sqlite.DONE;
    }
    
    private void search_like(string word, Gee.HashSet<int64?> matches) {
        Sqlite.Statement stmt;
        int res = db.prepare_v2("SELECT DISTINCT photo_id FROM OcrLineTable "
            + "WHERE text LIKE ?", -1, out stmt);
        if (res != Sqlite.OK)
            return;
        
        res = stmt.bind_text(1, "%%%s%%".printf(word));
        if (res != Sqlite.OK)
            return;
        
        while ((res = stmt.step()) == Sqlite.ROW)
            matches.add(stmt.column_int64(0));
    }
    
    private void delete_rows(PhotoID photo_id) throws DatabaseError {
        Sqlite.Statement stmt;
        int res = db.prepare_v2("DELETE FROM OcrLineTable WHERE photo_id=?", -1, out stmt);
        assert(res == Sqlite.OK);
        
        res = stmt.bind_int64(1, photo_id.id);
        assert(res == Sqlite.OK);
        
        res = stmt.step();
        if (res != Sqlite.DONE)
            throw_error("OcrLineTable.delete_rows", res);
    }
    
    private void delete_from_fts(PhotoID photo_id) {
        if (!fts_available)
            return;
        
        Sqlite.Statement stmt;
        int res = db.prepare_v2("DELETE FROM " + FTS_TABLE + " WHERE photo_id=?",
            -1, out stmt);
        if (res != Sqlite.OK)
            return;
        
        res = stmt.bind_text(1, photo_id.id.to_string());
        if (res == Sqlite.OK)
            stmt.step();
    }
    
    private void insert_into_fts(PhotoID photo_id, string text) throws DatabaseError {
        Sqlite.Statement stmt;
        int res = db.prepare_v2("INSERT INTO " + FTS_TABLE + " (text, photo_id) VALUES (?, ?)",
            -1, out stmt);
        assert(res == Sqlite.OK);
        
        res = stmt.bind_text(1, text);
        assert(res == Sqlite.OK);
        res = stmt.bind_text(2, photo_id.id.to_string());
        assert(res == Sqlite.OK);
        
        res = stmt.step();
        if (res != Sqlite.DONE)
            throw_error("OcrLineTable.insert_into_fts", res);
    }
}
