/* Copyright 2026
 *
 * This software is licensed under the GNU Lesser General Public License
 * (version 2.1 or later).  See the COPYING file in this distribution.
 */

namespace ContentSearch {

/**
 * In-memory vector index for one model.
 *
 * Vectors are kept in one flat float array and photo IDs in a parallel array.
 * Removing a photo swaps the last row into its place, so scoring is a single
 * tight dot-product loop with no per-photo allocations.  All access is guarded
 * by a mutex because scoring runs on a worker while embedding updates arrive
 * on the GTK loop.
 */
public class SearchIndex : Object {
    private Mutex mutex = Mutex();
    private string? active_model_id = null;
    private int dim = 0;
    private float[] vectors = new float[0];
    private int64[] photo_ids = new int64[0];
    private int count = 0;
    private Gee.HashMap<int64?, int> positions = new Gee.HashMap<int64?, int>();
    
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
     * Replaces the index with every stored vector for model_id.
     */
    public void load(string model_id) {
        Gee.ArrayList<PhotoEmbeddingRow> rows = PhotoEmbeddingTable.get_instance()
            .get_all(model_id);
        
        lock (mutex) {
            active_model_id = model_id;
            dim = 0;
            vectors = new float[0];
            photo_ids = new int64[0];
            count = 0;
            positions.clear();
            
            if (rows.size == 0)
                return;
            
            dim = rows[0].dim;
            if (dim <= 0)
                return;
            
            int capacity = rows.size;
            vectors = new float[capacity * dim];
            photo_ids = new int64[capacity];
            
            foreach (PhotoEmbeddingRow row in rows) {
                if (row.dim != dim || row.embedding.length != dim)
                    continue;
                if (positions.has_key(row.photo_id))
                    continue;
                
                int position = count;
                positions.set(row.photo_id, position);
                photo_ids[position] = row.photo_id;
                int row_offset = position * dim;
                for (int ctr = 0; ctr < dim; ctr++)
                    vectors[row_offset + ctr] = (float) row.embedding[ctr];
                count++;
            }
        }
    }
    
    /**
     * Inserts or replaces one vector when it belongs to the active model.
     */
    public void update(int64 photo_id, string model_id, double[] embedding) {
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
                vectors[row_offset + ctr] = (float) embedding[ctr];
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
