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

namespace ContentSearch {

/**
 * In-memory vector index for one model.
 *
 * Vectors are kept in one flat float array and photo IDs in a parallel array.
 * Removing a photo swaps the last row into its place, so scoring is a single
 * tight dot-product loop with no per-photo allocations.  All access is guarded
 * by a mutex because scoring runs on a worker while embedding updates arrive
 * on the GTK loop, and whole snapshots are installed from a loader job.
 */
public class SearchIndex : Object {
    private Mutex mutex = Mutex();
    private string? active_model_id = null;
    private int dim = 0;
    private float[] vectors = new float[0];
    private int64[] photo_ids = new int64[0];
    private int count = 0;
    private Gee.HashMap<int64?, int> positions = new Gee.HashMap<int64?, int>(Int64Keys.hash, Int64Keys.equal);
    
    public string? get_model_id() {
        lock (mutex)
            return active_model_id;
    }
    
    public int get_dim() {
        lock (mutex)
            return dim;
    }
    
    public int get_count() {
        lock (mutex)
            return count;
    }
    
    public void clear() {
        lock (mutex) {
            active_model_id = null;
            dim = 0;
            vectors = new float[0];
            photo_ids = new int64[0];
            count = 0;
            positions.clear();
        }
    }
    
    /**
     * Installs a fully built index.  The arrays and the position map are handed
     * over as-is, so the caller (a background loader) must not touch them after
     * this call.  The swap itself is O(1) apart from taking the lock.
     */
    public void install(EmbeddingVectors data) {
        lock (mutex) {
            active_model_id = data.model_id;
            dim = data.dim;
            vectors = data.vectors;
            photo_ids = data.photo_ids;
            count = data.count;
            positions = data.positions;
        }
    }
    
    /**
     * Inserts or replaces one vector when it belongs to the active model.
     */
    public void update(int64 photo_id, string model_id, float[] embedding) {
        lock (mutex) {
            if (active_model_id == null || active_model_id != model_id)
                return;
            if (embedding.length == 0)
                return;
            if (dim == 0)
                dim = embedding.length;
            if (embedding.length != dim)
                return;
            
            int position;
            if (positions.has_key(photo_id)) {
                position = positions.get(photo_id);
            } else {
                ensure_capacity(count + 1);
                position = count;
                positions.set(photo_id, position);
                photo_ids[position] = photo_id;
                count++;
            }
            
            int row_offset = position * dim;
            for (int ctr = 0; ctr < dim; ctr++)
                vectors[row_offset + ctr] = embedding[ctr];
        }
    }
    
    public void remove(int64 photo_id) {
        lock (mutex) {
            if (!positions.has_key(photo_id))
                return;
            
            int position = positions.get(photo_id);
            int last = count - 1;
            positions.unset(photo_id);
            
            if (position != last) {
                int source_offset = last * dim;
                int target_offset = position * dim;
                for (int ctr = 0; ctr < dim; ctr++)
                    vectors[target_offset + ctr] = vectors[source_offset + ctr];
                int64 moved_id = photo_ids[last];
                photo_ids[position] = moved_id;
                positions.set(moved_id, position);
            }
            
            count--;
        }
    }
    
    /**
     * Copies one stored vector.  Used by find-similar and tests.
     */
    public float[]? get_vector(int64 photo_id) {
        lock (mutex) {
            if (!positions.has_key(photo_id) || dim <= 0)
                return null;
            
            int row_offset = positions.get(photo_id) * dim;
            float[] result = new float[dim];
            for (int ctr = 0; ctr < dim; ctr++)
                result[ctr] = vectors[row_offset + ctr];
            
            return result;
        }
    }
    
    /**
     * Scores one normalized query against every vector.  The dot-product loop
     * itself performs no allocations; only the returned arrays are allocated.
     */
    public ScoreSnapshot? score(float[] query) {
        lock (mutex) {
            if (count == 0 || dim <= 0 || query.length != dim)
                return null;
            
            int64[] ids = new int64[count];
            float[] scores = new float[count];
            for (int row = 0; row < count; row++) {
                int row_offset = row * dim;
                float total = 0.0f;
                for (int ctr = 0; ctr < dim; ctr++)
                    total += query[ctr] * vectors[row_offset + ctr];
                scores[row] = total;
                ids[row] = photo_ids[row];
            }
            
            return new ScoreSnapshot(active_model_id ?? "", dim, ids, scores);
        }
    }
    
    private void ensure_capacity(int needed_rows) {
        int current_capacity = (dim > 0) ? vectors.length / dim : 0;
        if (needed_rows <= current_capacity)
            return;
        
        int new_capacity = int.max(64, int.max(needed_rows, current_capacity * 2));
        float[] new_vectors = new float[new_capacity * dim];
        for (int ctr = 0; ctr < count * dim; ctr++)
            new_vectors[ctr] = vectors[ctr];
        vectors = new_vectors;
        
        int64[] new_ids = new int64[new_capacity];
        for (int ctr = 0; ctr < count; ctr++)
            new_ids[ctr] = photo_ids[ctr];
        photo_ids = new_ids;
    }
}

/**
 * A complete, immutable index snapshot built off the GTK thread.  One flat
 * float32 buffer holds every vector and one parallel array holds photo IDs;
 * the position map is built by the loader too, so installing a large library
 * does not spend time rehashing on the UI thread.
 */
public class EmbeddingVectors : Object {
    public string model_id = "";
    public int dim = 0;
    public int count = 0;
    public int64[] photo_ids = new int64[0];
    public float[] vectors = new float[0];
    public Gee.HashMap<int64?, int> positions = new Gee.HashMap<int64?, int>(Int64Keys.hash, Int64Keys.equal);
}

/**
 * Reads every vector for model_id through a private read-only connection.
 *
 * This is the only database access in the content-search pipeline that runs on
 * a worker thread.  It deliberately avoids DatabaseTable's shared connection:
 * writes stay on the main thread, while WAL lets this snapshot run concurrently.
 * Returns null when the catalogue cannot be opened or queried; a model with no
 * rows returns an empty snapshot so callers do not retry forever.
 */
public static EmbeddingVectors? read_embedding_vectors(string db_path, string model_id) {
    Sqlite.Database? connection = null;
    int res = Sqlite.Database.open_v2(db_path, out connection, Sqlite.OPEN_READWRITE, null);
    if (res != Sqlite.OK) {
        GLib.warning("Content search: unable to open %s for index loading (%d)",
            db_path, res);

        return null;
    }
    connection.busy_timeout(5000);

    EmbeddingVectors data = new EmbeddingVectors();
    data.model_id = model_id;

    Sqlite.Statement? stmt = null;
    res = connection.prepare_v2("SELECT dim, COUNT(*) FROM PhotoEmbeddingTable "
        + "WHERE model_id=? GROUP BY dim ORDER BY COUNT(*) DESC, dim LIMIT 1",
        -1, out stmt);
    if (res != Sqlite.OK) {
        // The table is created on demand and may not exist yet.
        stmt = null;
        connection = null;

        return data;
    }

    stmt.bind_text(1, model_id);
    if (stmt.step() != Sqlite.ROW) {
        stmt = null;
        connection = null;

        return data;
    }

    int dim = stmt.column_int(0);
    int capacity = stmt.column_int(1);
    stmt = null;

    if (dim <= 0 || capacity <= 0) {
        connection = null;

        return data;
    }

    data.dim = dim;
    data.vectors = new float[capacity * dim];
    data.photo_ids = new int64[capacity];

    res = connection.prepare_v2("SELECT photo_id, vector FROM PhotoEmbeddingTable "
        + "WHERE model_id=? AND dim=? ORDER BY photo_id", -1, out stmt);
    if (res != Sqlite.OK) {
        GLib.warning("Content search: unable to read embeddings for model %s", model_id);
        data.vectors = new float[0];
        data.photo_ids = new int64[0];
        data.dim = 0;
        stmt = null;
        connection = null;

        return data;
    }

    stmt.bind_text(1, model_id);
    stmt.bind_int(2, dim);

    while (stmt.step() == Sqlite.ROW && data.count < capacity) {
        int length = stmt.column_bytes(1);
        if (length != dim * 4)
            continue;

        int64 photo_id = stmt.column_int64(0);
        int position = data.count;
        data.positions.set(photo_id, position);
        data.photo_ids[position] = photo_id;

        unowned uint8* raw = (uint8*) stmt.column_blob(1);
        Float32Codec.decode(raw, length, dim, data.vectors, position * dim);
        data.count++;
    }

    stmt = null;
    connection = null;

    return data;
}

public class ScoreSnapshot : Object {
    public string model_id;
    public int dim;
    public int64[] photo_ids;
    public float[] scores;
    
    public ScoreSnapshot(string model_id, int dim, int64[] photo_ids, float[] scores) {
        this.model_id = model_id;
        this.dim = dim;
        this.photo_ids = photo_ids;
        this.scores = scores;
    }
}

}
