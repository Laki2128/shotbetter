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
 * A cached label vector.  libgee 0.6 cannot use arrays as generic type
 * arguments, so the array is wrapped in a small object.
 */
public class CategoryLabelVector : Object {
    public float[] values;

    public CategoryLabelVector(float[] values) {
        this.values = values;
    }
}

/**
 * Cached text vectors for the fixed category vocabulary.
 *
 * The vocabulary is derived data, not user metadata.  A vector is valid only
 * for the model that produced it and for the exact vocabulary that was
 * embedded, so both are part of the primary key.  Changing either the model or
 * the shipped vocabulary therefore misses the cache instead of mixing
 * incompatible vectors.
 *
 * The table is created on demand; the schema version does not change for a new
 * table.  See the note in Db.upgrade_database().
 */
public class CategoryLabelTable : DatabaseTable {
    private static CategoryLabelTable? instance = null;
    private const string LABEL_COLUMNS =
        "model_id, vocabulary_hash, label_id, vector, created_at";

    private CategoryLabelTable() {
        set_table_name("CategoryLabelTable");

        Sqlite.Statement stmt;
        int res = db.prepare_v2("CREATE TABLE IF NOT EXISTS CategoryLabelTable ("
            + "model_id TEXT NOT NULL, "
            + "vocabulary_hash TEXT NOT NULL, "
            + "label_id TEXT NOT NULL, "
            + "vector BLOB NOT NULL, "
            + "created_at INTEGER, "
            + "PRIMARY KEY (model_id, vocabulary_hash, label_id)"
            + ")", -1, out stmt);
        assert(res == Sqlite.OK);
        if (stmt.step() != Sqlite.DONE)
            fatal("create CategoryLabelTable", res);
    }

    public static CategoryLabelTable get_instance() {
        if (instance == null)
            instance = new CategoryLabelTable();

        return instance;
    }

    /**
     * Returns every cached vector for this model and vocabulary.  A malformed
     * blob is skipped with a warning rather than aborting the Categories page.
     */
    public Gee.HashMap<string, CategoryLabelVector> get_vectors(string model_id,
        string vocabulary_hash) {
        Gee.HashMap<string, CategoryLabelVector> vectors =
            new Gee.HashMap<string, CategoryLabelVector>();

        Sqlite.Statement stmt;
        string query = "SELECT %s FROM CategoryLabelTable "
            + "WHERE model_id=? AND vocabulary_hash=?";
        int res = db.prepare_v2(query.printf(LABEL_COLUMNS), -1, out stmt);
        assert(res == Sqlite.OK);
        res = stmt.bind_text(1, model_id);
        assert(res == Sqlite.OK);
        res = stmt.bind_text(2, vocabulary_hash);
        assert(res == Sqlite.OK);

        while ((res = stmt.step()) == Sqlite.ROW) {
            string label_id = stmt.column_text(2) ?? "";
            if (label_id == "")
                continue;

            int length = stmt.column_bytes(3);
            if (length <= 0 || length % 4 != 0) {
                GLib.warning("CategoryLabelTable: invalid vector length %d for %s",
                    length, label_id);
                continue;
            }

            int dim = length / 4;
            float[] values = new float[dim];
            unowned uint8* raw = (uint8*) stmt.column_blob(3);
            int written = Float32Codec.decode(raw, length, dim, values, 0);
            if (written != dim) {
                GLib.warning("CategoryLabelTable: short vector for %s", label_id);
                continue;
            }
            vectors.set(label_id, new CategoryLabelVector(values));
        }

        return vectors;
    }

    public void replace(string model_id, string vocabulary_hash, string label_id,
        double[] vector) throws DatabaseError {
        if (model_id.strip() == "" || vocabulary_hash.strip() == ""
            || label_id.strip() == "" || vector.length == 0) {
            throw new DatabaseError.ERROR("CategoryLabelTable.replace: "
                + "empty model, vocabulary, label or vector");
        }

        uint8[] bytes = Float32Codec.encode(vector);

        Sqlite.Statement stmt;
        int res = db.prepare_v2("INSERT OR REPLACE INTO CategoryLabelTable "
            + "(model_id, vocabulary_hash, label_id, vector, created_at) "
            + "VALUES (?, ?, ?, ?, ?)", -1, out stmt);
        assert(res == Sqlite.OK);
        res = stmt.bind_text(1, model_id);
        assert(res == Sqlite.OK);
        res = stmt.bind_text(2, vocabulary_hash);
        assert(res == Sqlite.OK);
        res = stmt.bind_text(3, label_id);
        assert(res == Sqlite.OK);
        res = stmt.bind_blob(4, (void*) bytes, bytes.length);
        assert(res == Sqlite.OK);
        res = stmt.bind_int64(5, (int64) now_sec());
        assert(res == Sqlite.OK);
        res = stmt.step();
        if (res != Sqlite.DONE)
            throw_error("CategoryLabelTable.replace", res);
    }

    /**
     * Drops vectors embedded against an older vocabulary for this model.  The
     * label ids are stable, but their prompts and grouping can change between
     * releases, so an old vector must not be reused.
     */
    public void remove_other_vocabularies(string model_id, string vocabulary_hash)
        throws DatabaseError {
        Sqlite.Statement stmt;
        int res = db.prepare_v2("DELETE FROM CategoryLabelTable "
            + "WHERE model_id=? AND vocabulary_hash<>?", -1, out stmt);
        assert(res == Sqlite.OK);
        res = stmt.bind_text(1, model_id);
        assert(res == Sqlite.OK);
        res = stmt.bind_text(2, vocabulary_hash);
        assert(res == Sqlite.OK);
        res = stmt.step();
        if (res != Sqlite.DONE)
            throw_error("CategoryLabelTable.remove_other_vocabularies", res);
    }

    public void remove_all() throws DatabaseError {
        int res = db.exec("DELETE FROM CategoryLabelTable");
        if (res != Sqlite.OK)
            throw_error("CategoryLabelTable.remove_all", res);
    }
}
