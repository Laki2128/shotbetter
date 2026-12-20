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

public class PhotoEmbeddingRow : Object {
    public int64 photo_id = 0;
    public string model_id = "";
    public int dim = 0;
    public float[] embedding = new float[0];
    public time_t created_at = 0;
}

/**
 * Image embeddings used for local content search.
 *
 * Vectors are stored as little-endian float32 blobs.  The model ID and
 * dimension are stored beside every vector because embeddings from different
 * models are not comparable and a dimension mismatch means the row is corrupt.
 * At 512 dimensions a vector costs 2048 bytes, so 100,000 photos require about
 * 204.8 MB of vector payload plus SQLite row/index overhead.
 * The table is created on demand; the schema version still records its
 * introduction.
 */
public class PhotoEmbeddingTable : DatabaseTable {
    public signal void embedding_stored(int64 photo_id, string model_id);
    public signal void embedding_removed(int64 photo_id);
    public signal void all_embeddings_removed();
    public signal void other_models_removed(string model_id);
    
    private static PhotoEmbeddingTable? instance = null;
    private const string EMBEDDING_COLUMNS = "photo_id, model_id, dim, vector, created_at";
    
    private PhotoEmbeddingTable() {
        set_table_name("PhotoEmbeddingTable");
        
        Sqlite.Statement stmt;
        int res = db.prepare_v2("CREATE TABLE IF NOT EXISTS PhotoEmbeddingTable ("
            + "photo_id INTEGER NOT NULL, "
            + "model_id TEXT NOT NULL, "
            + "dim INTEGER NOT NULL, "
            + "vector BLOB NOT NULL, "
            + "created_at INTEGER, "
            + "PRIMARY KEY (photo_id, model_id)"
            + ")", -1, out stmt);
        assert(res == Sqlite.OK);
        if (stmt.step() != Sqlite.DONE)
            fatal("create PhotoEmbeddingTable", res);
        
        res = db.prepare_v2("CREATE INDEX IF NOT EXISTS PhotoEmbeddingPhotoIndex "
            + "ON PhotoEmbeddingTable (photo_id)", -1, out stmt);
        assert(res == Sqlite.OK);
        if (stmt.step() != Sqlite.DONE)
            fatal("create PhotoEmbeddingPhotoIndex", res);
        
        res = db.prepare_v2("CREATE INDEX IF NOT EXISTS PhotoEmbeddingModelIndex "
            + "ON PhotoEmbeddingTable (model_id)", -1, out stmt);
        assert(res == Sqlite.OK);
        if (stmt.step() != Sqlite.DONE)
            fatal("create PhotoEmbeddingModelIndex", res);
    }
    
    public static PhotoEmbeddingTable get_instance() {
        if (instance == null)
            instance = new PhotoEmbeddingTable();
        
        return instance;
    }
    
    public PhotoEmbeddingRow? get(PhotoID photo_id, string model_id) {
        Sqlite.Statement stmt;
        string query = "SELECT %s FROM PhotoEmbeddingTable "
            + "WHERE photo_id=? AND model_id=?";
        int res = db.prepare_v2(query.printf(EMBEDDING_COLUMNS), -1, out stmt);
        assert(res == Sqlite.OK);
        res = stmt.bind_int64(1, photo_id.id);
        assert(res == Sqlite.OK);
        res = stmt.bind_text(2, model_id);
        assert(res == Sqlite.OK);
        
        return (stmt.step() == Sqlite.ROW) ? row_from_statement(stmt) : null;
    }
    
    public Gee.ArrayList<PhotoEmbeddingRow> get_for_photo(PhotoID photo_id) {
        Gee.ArrayList<PhotoEmbeddingRow> rows = new Gee.ArrayList<PhotoEmbeddingRow>();
        
        Sqlite.Statement stmt;
        string query = "SELECT %s FROM PhotoEmbeddingTable "
            + "WHERE photo_id=? ORDER BY model_id";
        int res = db.prepare_v2(query.printf(EMBEDDING_COLUMNS), -1, out stmt);
        assert(res == Sqlite.OK);
        res = stmt.bind_int64(1, photo_id.id);
        assert(res == Sqlite.OK);
        
        while ((res = stmt.step()) == Sqlite.ROW)
            rows.add(row_from_statement(stmt));
        
        return rows;
    }
    
    public Gee.ArrayList<PhotoEmbeddingRow> get_all(string? model_id = null) {
        Gee.ArrayList<PhotoEmbeddingRow> rows = new Gee.ArrayList<PhotoEmbeddingRow>();
        
        Sqlite.Statement stmt;
        int res;
        if (model_id != null) {
            string query = "SELECT %s FROM PhotoEmbeddingTable "
                + "WHERE model_id=? ORDER BY photo_id";
            res = db.prepare_v2(query.printf(EMBEDDING_COLUMNS), -1, out stmt);
            assert(res == Sqlite.OK);
            res = stmt.bind_text(1, model_id);
            assert(res == Sqlite.OK);
        } else {
            string query = "SELECT %s FROM PhotoEmbeddingTable "
                + "ORDER BY photo_id, model_id";
            res = db.prepare_v2(query.printf(EMBEDDING_COLUMNS), -1, out stmt);
            assert(res == Sqlite.OK);
        }
        
        while ((res = stmt.step()) == Sqlite.ROW)
            rows.add(row_from_statement(stmt));
        
        return rows;
    }
    
    public void replace_for_photo(PhotoID photo_id, string model_id, double[] embedding)
        throws DatabaseError {
        if (model_id.strip() == "" || embedding.length == 0)
            throw new DatabaseError.ERROR("PhotoEmbeddingTable.replace_for_photo: "
                + "empty model or embedding");
        
        uint8[] bytes = Float32Codec.encode(embedding);
        
        Sqlite.Statement stmt;
        int res = db.prepare_v2("INSERT OR REPLACE INTO PhotoEmbeddingTable "
            + "(photo_id, model_id, dim, vector, created_at) VALUES (?, ?, ?, ?, ?)",
            -1, out stmt);
        assert(res == Sqlite.OK);
        res = stmt.bind_int64(1, photo_id.id);
        assert(res == Sqlite.OK);
        res = stmt.bind_text(2, model_id);
        assert(res == Sqlite.OK);
        res = stmt.bind_int(3, embedding.length);
        assert(res == Sqlite.OK);
        res = stmt.bind_blob(4, (void*) bytes, bytes.length);
        assert(res == Sqlite.OK);
        res = stmt.bind_int64(5, (int64) now_sec());
        assert(res == Sqlite.OK);
        res = stmt.step();
        if (res != Sqlite.DONE)
            throw_error("PhotoEmbeddingTable.replace_for_photo", res);
        
        embedding_stored(photo_id.id, model_id);
    }
    
    public void remove_for_photo(PhotoID photo_id) throws DatabaseError {
        Sqlite.Statement stmt;
        int res = db.prepare_v2("DELETE FROM PhotoEmbeddingTable WHERE photo_id=?",
            -1, out stmt);
        assert(res == Sqlite.OK);
        res = stmt.bind_int64(1, photo_id.id);
        assert(res == Sqlite.OK);
        res = stmt.step();
        if (res != Sqlite.DONE)
            throw_error("PhotoEmbeddingTable.remove_for_photo", res);
        
        embedding_removed(photo_id.id);
    }
    
    public void remove_all() throws DatabaseError {
        int res = db.exec("DELETE FROM PhotoEmbeddingTable");
        if (res != Sqlite.OK)
            throw_error("PhotoEmbeddingTable.remove_all", res);
        
        all_embeddings_removed();
    }
    
    public int count() {
        Sqlite.Statement stmt;
        int res = db.prepare_v2("SELECT COUNT(*) FROM PhotoEmbeddingTable", -1, out stmt);
        assert(res == Sqlite.OK);

        return (stmt.step() == Sqlite.ROW) ? stmt.column_int(0) : 0;
    }

    public bool has_embedding(PhotoID photo_id, string model_id) {
        Sqlite.Statement stmt;
        int res = db.prepare_v2("SELECT 1 FROM PhotoEmbeddingTable "
            + "WHERE photo_id=? AND model_id=?", -1, out stmt);
        assert(res == Sqlite.OK);
        assert(stmt.bind_int64(1, photo_id.id) == Sqlite.OK);
        assert(stmt.bind_text(2, model_id) == Sqlite.OK);

        return stmt.step() == Sqlite.ROW;
    }

    /**
     * Distinct analysable photos with a vector for this model.  The caller
     * supplies the PhotoTable alias predicate; it is concatenated, never
     * passed through printf as a format string.
     */
    public int count_for_model(string model_id, string available_condition) {
        Sqlite.Statement stmt;
        string query = "SELECT COUNT(*) FROM (SELECT DISTINCT e.photo_id "
            + "FROM PhotoEmbeddingTable e JOIN PhotoTable p ON p.id = e.photo_id "
            + "WHERE e.model_id=? AND " + available_condition + ")";
        int res = db.prepare_v2(query, -1, out stmt);
        if (res != Sqlite.OK) {
            GLib.warning("PhotoEmbeddingTable.count_for_model: [%d] %s (query: %s)",
                res, db.errmsg(), query);

            return 0;
        }
        assert(stmt.bind_text(1, model_id) == Sqlite.OK);

        return (stmt.step() == Sqlite.ROW) ? stmt.column_int(0) : 0;
    }

    /**
     * Deletes vectors belonging to superseded models.  Vectors from different
     * models are never comparable, so keeping them only wastes space and
     * inflates row counts.
     */
    public void remove_other_models(string keep_model_id) throws DatabaseError {
        Sqlite.Statement stmt;
        int res = db.prepare_v2("DELETE FROM PhotoEmbeddingTable "
            + "WHERE model_id != ?", -1, out stmt);
        assert(res == Sqlite.OK);
        res = stmt.bind_text(1, keep_model_id);
        assert(res == Sqlite.OK);
        res = stmt.step();
        if (res != Sqlite.DONE)
            throw_error("PhotoEmbeddingTable.remove_other_models", res);

        other_models_removed(keep_model_id);
    }
    
    private static PhotoEmbeddingRow row_from_statement(Sqlite.Statement stmt) {
        PhotoEmbeddingRow row = new PhotoEmbeddingRow();
        row.photo_id = stmt.column_int64(0);
        row.model_id = stmt.column_text(1) ?? "";
        row.dim = stmt.column_int(2);
        row.embedding = decode_embedding(stmt, 3, row.dim, row.photo_id, row.model_id);
        row.created_at = (time_t) stmt.column_int64(4);
        
        return row;
    }
    
    private static float[] decode_embedding(Sqlite.Statement stmt, int column, int dim,
        int64 photo_id, string model_id) {
        int length = stmt.column_bytes(column);
        if (dim <= 0 || length != dim * 4) {
            GLib.warning("PhotoEmbeddingTable: invalid vector length %d for dim %d "
                + "(photo %s, model %s)", length, dim, photo_id.to_string(), model_id);
            
            return new float[0];
        }
        
        float[] embedding = new float[dim];
        unowned uint8* raw = (uint8*) stmt.column_blob(column);
        Float32Codec.decode(raw, length, dim, embedding, 0);

        return embedding;
    }

}
