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

public class FaceRow : Object {
    public int64 id = 0;
    public int64 photo_id = 0;
    public int face_index = 0;
    public double x = 0.0;
    public double y = 0.0;
    public double width = 0.0;
    public double height = 0.0;
    public double confidence = 0.0;
    public double quality = 0.0;
    public double[] embedding = new double[0];
    public string model_id = "";
    public int64 person_id = -1;
    public bool confirmed = false;
    public bool ignored = false;
    public int64 suggested_person_id = -1;
    public double suggestion_score = 0.0;
}

/**
 * Detected faces and their embeddings.
 *
 * The table is created on demand, so adding it does not require a schema
 * version bump.  Embeddings are stored as normalized decimal text; a face
 * embedding is only a few kilobytes and this keeps the SQLite code simple and
 * portable.  The model ID and dimension are stored with every row because
 * embeddings from different models are not comparable.
 */
public class FaceTable : DatabaseTable {
    private static FaceTable? instance = null;
    
    private FaceTable() {
        set_table_name("FaceTable");
        
        Sqlite.Statement stmt;
        int res = db.prepare_v2("CREATE TABLE IF NOT EXISTS FaceTable ("
            + "id INTEGER PRIMARY KEY, "
            + "photo_id INTEGER NOT NULL, "
            + "face_index INTEGER NOT NULL, "
            + "x REAL NOT NULL, "
            + "y REAL NOT NULL, "
            + "width REAL NOT NULL, "
            + "height REAL NOT NULL, "
            + "confidence REAL DEFAULT 0, "
            + "quality REAL DEFAULT 0, "
            + "embedding TEXT NOT NULL, "
            + "embedding_dim INTEGER NOT NULL, "
            + "model_id TEXT NOT NULL DEFAULT '', "
            + "person_id INTEGER DEFAULT -1, "
            + "time_created INTEGER"
            + ")", -1, out stmt);
        assert(res == Sqlite.OK);
        if (stmt.step() != Sqlite.DONE)
            fatal("create FaceTable", res);
        
        res = db.prepare_v2("CREATE INDEX IF NOT EXISTS FacePhotoIndex "
            + "ON FaceTable (photo_id)", -1, out stmt);
        assert(res == Sqlite.OK);
        if (stmt.step() != Sqlite.DONE)
            fatal("create FacePhotoIndex", res);
        
        res = db.prepare_v2("CREATE INDEX IF NOT EXISTS FacePersonIndex "
            + "ON FaceTable (person_id)", -1, out stmt);
        assert(res == Sqlite.OK);
        if (stmt.step() != Sqlite.DONE)
            fatal("create FacePersonIndex", res);
        
        // These columns were added after the first face-recognition release.
        // FaceTable is an optional on-demand table, so migrate it in place
        // rather than forcing a database-wide schema bump.
        if (!ensure_column("FaceTable", "confirmed", "INTEGER DEFAULT 0",
            "FaceTable migration: adding confirmed"))
            fatal("migrate FaceTable.confirmed", 0);
        if (!ensure_column("FaceTable", "ignored", "INTEGER DEFAULT 0",
            "FaceTable migration: adding ignored"))
            fatal("migrate FaceTable.ignored", 0);
        if (!ensure_column("FaceTable", "suggested_person_id", "INTEGER DEFAULT -1",
            "FaceTable migration: adding suggested_person_id"))
            fatal("migrate FaceTable.suggested_person_id", 0);
        if (!ensure_column("FaceTable", "suggestion_score", "REAL DEFAULT 0",
            "FaceTable migration: adding suggestion_score"))
            fatal("migrate FaceTable.suggestion_score", 0);
    }
    
    public static FaceTable get_instance() {
        if (instance == null)
            instance = new FaceTable();
        
        return instance;
    }
    
    public Gee.ArrayList<FaceRow> get_for_photo(PhotoID photo_id) {
        Gee.ArrayList<FaceRow> rows = new Gee.ArrayList<FaceRow>();
        
        Sqlite.Statement stmt;
        int res = db.prepare_v2("SELECT id, photo_id, face_index, x, y, width, height, "
            + "confidence, quality, embedding, embedding_dim, model_id, person_id, "
            + "confirmed, ignored, suggested_person_id, suggestion_score "
            + "FROM FaceTable WHERE photo_id=? ORDER BY face_index", -1, out stmt);
        assert(res == Sqlite.OK);
        res = stmt.bind_int64(1, photo_id.id);
        assert(res == Sqlite.OK);
        
        while ((res = stmt.step()) == Sqlite.ROW)
            rows.add(row_from_statement(stmt));
        
        return rows;
    }
    
    
    
    public void remove(PhotoID photo_id) throws DatabaseError {
        Gee.ArrayList<FaceRow> rows = get_for_photo(photo_id);
        foreach (FaceRow row in rows) {
            if (row.person_id >= 0)
                PersonTable.get_instance().unassign_face(row.person_id, row.embedding);
        }
        
        Sqlite.Statement stmt;
        int res = db.prepare_v2("DELETE FROM FaceTable WHERE photo_id=?", -1, out stmt);
        assert(res == Sqlite.OK);
        res = stmt.bind_int64(1, photo_id.id);
        assert(res == Sqlite.OK);
        res = stmt.step();
        if (res != Sqlite.DONE)
            throw_error("FaceTable.remove", res);
    }
    
    
    public void copy_for_photo(PhotoID source_id, PhotoID destination_id) throws DatabaseError {
        Gee.ArrayList<FaceRow> rows = get_for_photo(source_id);
        foreach (FaceRow row in rows) {
            Sqlite.Statement stmt;
            int res = db.prepare_v2("INSERT INTO FaceTable "
                + "(photo_id, face_index, x, y, width, height, confidence, quality, "
                + "embedding, embedding_dim, model_id, person_id, time_created) "
                + "VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)", -1, out stmt);
            assert(res == Sqlite.OK);
            
            res = stmt.bind_int64(1, destination_id.id);
            assert(res == Sqlite.OK);
            res = stmt.bind_int(2, row.face_index);
            assert(res == Sqlite.OK);
            res = stmt.bind_double(3, row.x);
            assert(res == Sqlite.OK);
            res = stmt.bind_double(4, row.y);
            assert(res == Sqlite.OK);
            res = stmt.bind_double(5, row.width);
            assert(res == Sqlite.OK);
            res = stmt.bind_double(6, row.height);
            assert(res == Sqlite.OK);
            res = stmt.bind_double(7, row.confidence);
            assert(res == Sqlite.OK);
            res = stmt.bind_double(8, row.quality);
            assert(res == Sqlite.OK);
            res = stmt.bind_text(9, encode_embedding(row.embedding));
            assert(res == Sqlite.OK);
            res = stmt.bind_int(10, row.embedding.length);
            assert(res == Sqlite.OK);
            res = stmt.bind_text(11, row.model_id);
            assert(res == Sqlite.OK);
            res = stmt.bind_int64(12, row.person_id);
            assert(res == Sqlite.OK);
            res = stmt.bind_int64(13, (int64) now_sec());
            assert(res == Sqlite.OK);
            
            res = stmt.step();
            if (res != Sqlite.DONE)
                throw_error("FaceTable.copy_for_photo", res);
            
            if (row.person_id >= 0)
                PersonTable.get_instance().add_existing_face(row.person_id, row.embedding);
        }
    }
    
    
    private static FaceRow row_from_statement(Sqlite.Statement stmt) {
        FaceRow row = new FaceRow();
        row.id = stmt.column_int64(0);
        row.photo_id = stmt.column_int64(1);
        row.face_index = stmt.column_int(2);
        row.x = stmt.column_double(3);
        row.y = stmt.column_double(4);
        row.width = stmt.column_double(5);
        row.height = stmt.column_double(6);
        row.confidence = stmt.column_double(7);
        row.quality = stmt.column_double(8);
        row.embedding = decode_embedding(stmt.column_text(9));
        row.model_id = stmt.column_text(11) ?? "";
        row.person_id = stmt.column_int64(12);
        row.confirmed = stmt.column_int(13) != 0;
        row.ignored = stmt.column_int(14) != 0;
        row.suggested_person_id = stmt.column_int64(15);
        row.suggestion_score = stmt.column_double(16);
        
        return row;
    }
    
    public static string encode_embedding(double[] embedding) {
        StringBuilder builder = new StringBuilder();
        for (int ctr = 0; ctr < embedding.length; ctr++) {
            if (ctr > 0)
                builder.append_c(' ');
            builder.append_printf("%.9g", embedding[ctr]);
        }
        
        return builder.str;
    }
    
    public static double[] decode_embedding(string? text) {
        if (text == null || text.strip() == "")
            return new double[0];
        
        string[] parts = text.strip().split(" ");
        double[] embedding = new double[parts.length];
        for (int ctr = 0; ctr < parts.length; ctr++)
            embedding[ctr] = double.parse(parts[ctr]);
        
        return embedding;
    }
}
