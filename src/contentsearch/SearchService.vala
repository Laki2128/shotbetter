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
 * Host-owned content-search coordinator.
 *
 * The service owns the in-memory index, the query cache and the worker jobs.
 * Text vectors come only from Analysis.embed_text(); this class never knows
 * about the helper process.  Results and failures are emitted from the GTK
 * loop, and a monotonically increasing serial drops stale completions when a
 * new query supersedes an older one.
 */
public class SearchService : Object {
    public signal void results_ready(SearchResponse response);
    public signal void search_failed(uint serial, string query, string message);
    public signal void similar_ready(SimilarResponse response);
    public signal void similar_failed(uint serial, int64 photo_id, string message);
    public signal void rejections_changed(string query_key);
    // Emitted on the GTK loop after the asynchronous index load finishes.
    public signal void index_loaded(string model_id);
    
    private static SearchService? instance = null;
    
    private SearchIndex index = new SearchIndex();
    private Workers workers = new Workers(1, false);
    private Workers load_workers = new Workers(1, false);
    private LoadJob? load_job = null;
    private string? loading_model_id = null;
    private uint load_generation = 0;
    private Gee.HashMap<int64?, string?> pending_updates =
        new Gee.HashMap<int64?, string?>(Int64Keys.hash, Int64Keys.equal);
    private Gee.HashSet<int64?> pending_removals =
        new Gee.HashSet<int64?>(Int64Keys.hash, Int64Keys.equal);
    // A query or comparison that arrived while the index was still loading.
    private Spit.MediaAnalysis.TextEmbedding? waiting_embedding = null;
    private string waiting_query = "";
    private uint waiting_serial = 0;
    private float waiting_text_ms = 0.0f;
    private int64 waiting_similar_photo_id = 0;
    private string? waiting_similar_model_id = null;
    private uint waiting_similar_serial = 0;
    private int waiting_similar_limit = 0;
    private QueryEmbeddingCache cache = new QueryEmbeddingCache(QUERY_CACHE_CAPACITY);
    private uint next_serial = 1;
    private uint active_serial = 0;
    private Cancellable? active_cancellable = null;
    private TextJob? text_job = null;
    private ScoreJob? score_job = null;
    private SimilarJob? similar_job = null;
    private Sensitivity sensitivity = Sensitivity.BALANCED;
    private Spit.MediaAnalysis.TextEmbedding? last_embedding = null;
    private string? last_query = null;
    private string? last_query_key = null;
    private Gee.HashMap<int64?, float?> relevance_scores =
        new Gee.HashMap<int64?, float?>(Int64Keys.hash, Int64Keys.equal);
    private Gee.HashMap<int64?, float?> similar_scores =
        new Gee.HashMap<int64?, float?>(Int64Keys.hash, Int64Keys.equal);
    
    private SearchService() {
        sensitivity = sensitivity_from_string(
            Config.get_instance().get_content_search_sensitivity());
        
        PhotoEmbeddingTable table = PhotoEmbeddingTable.get_instance();
        table.embedding_stored.connect(on_embedding_stored);
        table.embedding_removed.connect(on_embedding_removed);
        table.all_embeddings_removed.connect(on_all_embeddings_removed);
        table.other_models_removed.connect(on_other_models_removed);

        // Do not read the embedding table here.  The index is loaded on the
        // first content query, Categories page, Analyze Photos or Find Similar
        // via ensure_index(); queries that arrive before it finishes are
        // parked and dispatched after index_loaded.
    }
    
    public static SearchService get_instance() {
        if (instance == null)
            instance = new SearchService();
        
        return instance;
    }
    
    public SearchIndex get_index() {
        return index;
    }
    
    /**
     * The model the index is loaded for, or the one currently being loaded.
     * Callers may use this before the first query so a cached text embedding
     * can be reused while the catalogue is still being read.
     */
    public string? get_active_model_id() {
        string? model_id = index.get_model_id();

        return (model_id != null) ? model_id : loading_model_id;
    }

    /**
     * Starts loading every vector for model_id on a worker.  Returns
     * immediately; index_loaded fires when the snapshot is installed.  This is
     * idempotent for the model that is already loaded or in flight.
     */
    public bool ensure_index(string model_id) {
        if (index.get_model_id() == model_id) {
            // A load for a different model must not replace the index the
            // caller just asked to use.
            if (loading_model_id != null && loading_model_id != model_id) {
                load_generation++;
                if (load_job != null)
                    load_job.cancel();
                load_job = null;
                loading_model_id = null;
                pending_updates.clear();
                pending_removals.clear();
            }

            return true;
        }

        if (loading_model_id == model_id)
            return true;

        string? db_path = Db.get_filename();
        if (db_path == null)
            return false;

        load_generation++;
        if (load_job != null)
            load_job.cancel();

        Cancellable cancellable = new Cancellable();
        loading_model_id = model_id;
        load_job = new LoadJob(this, model_id, db_path, load_generation, cancellable);
        load_workers.enqueue(load_job);

        return true;
    }

    /**
     * Starts loading the index for the newest model before a query needs it.
     * The SQLite read then overlaps typing and the text encoder instead of
     * following them.  Safe and cheap to call repeatedly: it does no work once
     * a model is loaded or loading.
     */
    public void prepare() {
        if (index.get_model_id() != null || loading_model_id != null)
            return;
        
        string? model_id = LabelScanTable.get_instance().get_latest_model_id();
        if (model_id != null)
            ensure_index(model_id);
    }
    
    public bool has_relevance_scores() {
        return !relevance_scores.is_empty;
    }
    
    public float get_relevance_score(int64 photo_id) {
        return relevance_scores.has_key(photo_id) ? (relevance_scores.get(photo_id) ?? 0.0f) : 0.0f;
    }
    
    public void clear_relevance_scores() {
        relevance_scores.clear();
    }
    
    /**
     * Cancels any in-flight content query but keeps the last result scores.
     * Used while the text box is still changing: the page keeps showing the
     * previous result set until the new query completes.
     */
    public void cancel_query() {
        // Invalidate completions that are already running: score and similar
        // jobs use their own cancellables, so the serial is the only guard.
        active_serial = next_serial++;
        cancel_active();
    }
    
    /**
     * Cancels any in-flight content query and forgets the cached last query
     * and its scores.  Used when the search box is cleared or content search
     * becomes unavailable.
     */
    public void reset_query_state() {
        cancel_query();
        last_embedding = null;
        last_query = null;
        last_query_key = null;
        relevance_scores.clear();
    }
    
    public float get_similar_score(int64 photo_id) {
        return similar_scores.has_key(photo_id) ? (similar_scores.get(photo_id) ?? 0.0f) : 0.0f;
    }
    
    public Sensitivity get_sensitivity() {
        return sensitivity;
    }
    
    /**
     * Changes the relative-rule preset.  An existing query is re-scored from
     * its cached vector; no text or image embedding is rerun.
     */
    public void set_sensitivity(Sensitivity new_sensitivity) {
        if (sensitivity == new_sensitivity)
            return;
        
        sensitivity = new_sensitivity;
        Config.get_instance().set_content_search_sensitivity(
            sensitivity_to_string(sensitivity));
        
        if (last_embedding != null && last_query != null)
            restart_scoring(last_embedding, 0.0f);
    }
    
    /**
     * Starts a text query.  Returns the serial used for cancellation.
     */
    public uint search(string raw_query) {
        string? normalized = normalize_query(raw_query);
        uint serial = next_serial++;
        
        // The toolbar normally warms the index earlier, but a programmatic
        // search should also overlap the load with the text encoder.
        if (normalized != null)
            prepare();
        
        cancel_active();
        active_serial = serial;
        active_cancellable = new Cancellable();
        
        if (normalized == null) {
            Idle.add(() => {
                if (serial == active_serial)
                    search_failed(serial, raw_query, "Query is empty or too short");
                
                return false;
            });
            
            return serial;
        }
        
        string? model_id = get_active_model_id();
        if (model_id != null) {
            Spit.MediaAnalysis.TextEmbedding? cached =
                cache.get(make_cache_key(model_id, normalized));
            if (cached != null) {
                begin_scoring(serial, normalized, cached, 0.0f);
                
                return serial;
            }
        }
        
        text_job = new TextJob(this, serial, normalized, active_cancellable);
        workers.enqueue(text_job);
        
        return serial;
    }
    
    /**
     * Finds photos visually similar to photo_id.  Uses the current active
     * model and the same relative rule with its own constants.
     */
    public uint similar_to(int64 photo_id, int limit = SIMILAR_MAX_RESULTS) {
        uint serial = next_serial++;
        cancel_active();
        active_serial = serial;
        active_cancellable = new Cancellable();
        similar_scores.clear();
        
        string? model_id = get_active_model_id();
        if (model_id == null)
            model_id = LabelScanTable.get_instance().get_latest_model_id();

        if (model_id == null) {
            Idle.add(() => {
                if (serial == active_serial)
                    similar_failed(serial, photo_id, "No content-search model is available");

                return false;
            });

            return serial;
        }
        
        if (index.get_model_id() != model_id) {
            // Wait for the catalogue snapshot; start_similar() runs on completion.
            waiting_similar_serial = serial;
            waiting_similar_photo_id = photo_id;
            waiting_similar_limit = limit;
            waiting_similar_model_id = model_id;
            if (!ensure_index(model_id)) {
                waiting_similar_model_id = null;
                Idle.add(() => {
                    if (serial == active_serial)
                        similar_failed(serial, photo_id, "Content search index is unavailable");

                    return false;
                });
            }

            return serial;
        }

        start_similar(serial, photo_id, limit, model_id);

        return serial;
    }

    private void start_similar(uint serial, int64 photo_id, int limit, string model_id) {
        float[]? source = index.get_vector(photo_id);
        if (source == null) {
            PhotoEmbeddingRow? row = PhotoEmbeddingTable.get_instance().get(
                PhotoID(photo_id), model_id);
            if (row != null && row.embedding.length == index.get_dim())
                source = row.embedding;
        }
        
        if (source == null) {
            Idle.add(() => {
                if (serial == active_serial)
                    similar_failed(serial, photo_id, "No embedding for this photo and model");
                
                return false;
            });
            
            return;
        }
        
        similar_job = new SimilarJob(this, serial, photo_id, source, limit, model_id);
        workers.enqueue(similar_job);
    }
    
    /**
     * Re-runs the last scoring pass after rejection changes without touching
     * the text encoder.
     */
    public void notify_rejections_changed(string query_key) {
        rejections_changed(query_key);
        
        if (last_query_key == query_key && last_embedding != null)
            restart_scoring(last_embedding, 0.0f);
    }
    
    private void restart_scoring(Spit.MediaAnalysis.TextEmbedding embedding,
        float text_ms) {
        uint serial = next_serial++;
        cancel_active();
        active_serial = serial;
        active_cancellable = new Cancellable();
        begin_scoring(serial, last_query ?? "", embedding, text_ms);
    }
    
    private void begin_scoring(uint serial, string query,
        Spit.MediaAnalysis.TextEmbedding embedding, float text_ms) {
        if (index.get_model_id() != embedding.model_id) {
            if (!ensure_index(embedding.model_id)) {
                Idle.add(() => {
                    if (serial == active_serial)
                        search_failed(serial, query, "Content search index is unavailable");

                    return false;
                });

                return;
            }

            waiting_serial = serial;
            waiting_query = query;
            waiting_embedding = embedding;
            waiting_text_ms = text_ms;

            return;
        }
        
        float[] query_vector = to_float_vector(embedding.embedding);
        score_job = new ScoreJob(this, serial, query, query_vector, embedding.model_id,
            sensitivity, text_ms);
        workers.enqueue(score_job);
    }
    
    private void cancel_active() {
        if (active_cancellable != null)
            active_cancellable.cancel();
        active_cancellable = null;
        text_job = null;
        score_job = null;
        similar_job = null;
        // A load can outlive the query that asked for it, but the query must not
        // be restarted behind the user's back after they changed or cleared it.
        waiting_embedding = null;
        waiting_similar_model_id = null;
    }
    
    internal void on_text_completed(BackgroundJob job) {
        TextJob text = (TextJob) job;
        if (text.serial != active_serial)
            return;
        
        text_job = null;
        if (text.embedding == null) {
            search_failed(text.serial, text.query, "Text encoder is unavailable");
            
            return;
        }
        
        cache.put(make_cache_key(text.embedding.model_id, text.query), text.embedding);
        last_embedding = text.embedding;
        last_query = text.query;
        last_query_key = text.query;
        
        begin_scoring(text.serial, text.query, text.embedding, text.elapsed_ms);
    }
    
    internal void on_score_completed(BackgroundJob job) {
        ScoreJob score = (ScoreJob) job;
        if (score.serial != active_serial)
            return;
        
        score_job = null;
        SearchResponse response = new SearchResponse();
        response.serial = score.serial;
        response.query = score.query;
        response.query_key = score.query_key;
        response.model_id = score.model_id;
        response.sensitivity = score.sensitivity;
        response.text_ms = score.text_ms;
        response.scoring_ms = score.scoring_ms;
        
        if (score.selection != null) {
            response.strict_count = score.selection.strict_count;
            response.balanced_count = score.selection.balanced_count;
            response.broad_count = score.selection.broad_count;
            response.cutoff_photo_id = score.selection.cutoff_photo_id;
            response.cutoff_score = score.selection.cutoff_score;
            
            Gee.HashSet<int64?> rejected = SearchRejectionTable.get_instance()
                .get_rejected_photo_ids(score.query_key);
            relevance_scores.clear();
            foreach (SearchResult result in score.selection.results) {
                if (rejected.contains(result.photo_id)) {
                    response.rejected_count++;
                    continue;
                }
                response.results.add(result);
                relevance_scores.set(result.photo_id, result.score);
            }
            debug("Content search: query \"%s\", %u rejection(s), %d result(s), "
                + "%.1f ms", score.query_key, rejected.size, response.results.size,
                score.scoring_ms);
        } else {
            relevance_scores.clear();
        }
        
        results_ready(response);
    }
    
    internal void on_similar_completed(BackgroundJob job) {
        SimilarJob similar = (SimilarJob) job;
        if (similar.serial != active_serial)
            return;
        
        similar_job = null;
        SimilarResponse response = new SimilarResponse();
        response.serial = similar.serial;
        response.source_photo_id = similar.photo_id;
        response.model_id = similar.model_id;
        response.scoring_ms = similar.scoring_ms;
        
        similar_scores.clear();
        if (similar.selection != null) {
            foreach (SearchResult result in similar.selection.results) {
                if (result.photo_id != similar.photo_id) {
                    response.results.add(result);
                    similar_scores.set(result.photo_id, result.score);
                }
            }
        }
        
        debug("Content search similar: photo %s, model %s, %d result(s), %.1f ms",
            similar.photo_id.to_string(), similar.model_id, response.results.size,
            similar.scoring_ms);
        similar_ready(response);
    }
    
    internal void on_text_cancelled(BackgroundJob job) {
        TextJob text = (TextJob) job;
        if (text.serial == active_serial)
            text_job = null;
    }
    
    internal void on_score_cancelled(BackgroundJob job) {
        ScoreJob score = (ScoreJob) job;
        if (score.serial == active_serial)
            score_job = null;
    }
    
    internal void on_similar_cancelled(BackgroundJob job) {
        SimilarJob similar = (SimilarJob) job;
        if (similar.serial == active_serial)
            similar_job = null;
    }
    
    private void on_embedding_stored(int64 photo_id, string model_id) {
        if (index.get_model_id() == model_id) {
            PhotoEmbeddingRow? row = PhotoEmbeddingTable.get_instance().get(
                PhotoID(photo_id), model_id);
            if (row != null && row.embedding.length > 0)
                index.update(photo_id, model_id, row.embedding);

            return;
        }
        
        if (loading_model_id == model_id || index.get_model_id() == null) {
            // The worker snapshot may have been taken before this row was
            // committed, so replay it after the install.
            pending_updates.set(photo_id, model_id);
            if (loading_model_id == null)
                ensure_index(model_id);
            else if (loading_model_id != model_id)
                pending_updates.unset(photo_id);
        }
    }
    
    private void on_embedding_removed(int64 photo_id) {
        index.remove(photo_id);
        if (loading_model_id != null)
            pending_removals.add(photo_id);
    }
    
    private void on_all_embeddings_removed() {
        load_generation++;
        if (load_job != null)
            load_job.cancel();
        load_job = null;
        loading_model_id = null;
        pending_updates.clear();
        pending_removals.clear();
        index.clear();
    }

    private void on_other_models_removed(string model_id) {
        // Superseded-model vectors are deleted; a loaded or loading index for
        // any other model is now stale and must not be scored against.
        if (index.get_model_id() == model_id)
            return;

        if (loading_model_id == model_id)
            return;

        load_generation++;
        if (load_job != null)
            load_job.cancel();
        load_job = null;
        loading_model_id = null;
        pending_updates.clear();
        pending_removals.clear();
        index.clear();
    }
    
    internal void on_load_completed(BackgroundJob job) {
        LoadJob load = (LoadJob) job;
        if (load.generation != load_generation || load.model_id != loading_model_id)
            return;

        loading_model_id = null;
        load_job = null;

        EmbeddingVectors data = load.data ?? new EmbeddingVectors();
        data.model_id = load.model_id;
        index.install(data);
        apply_pending(load.model_id);

        debug("Content search: loaded %d vector(s), dim %d, model %s in %.1f ms",
            data.count, data.dim, load.model_id, load.elapsed_ms);
        index_loaded(load.model_id);
        dispatch_waiting(load.model_id);
    }

    internal void on_load_cancelled(BackgroundJob job) {
        LoadJob load = (LoadJob) job;
        if (load.generation != load_generation)
            return;

        loading_model_id = null;
        load_job = null;
    }

    private void apply_pending(string model_id) {
        Gee.ArrayList<int64?> applied = new Gee.ArrayList<int64?>();
        foreach (Gee.Map.Entry<int64?, string?> entry in pending_updates.entries) {
            if (entry.value != model_id)
                continue;

            int64 photo_id = entry.key;
            PhotoEmbeddingRow? row = PhotoEmbeddingTable.get_instance().get(
                PhotoID(photo_id), model_id);
            if (row != null && row.embedding.length > 0)
                index.update(photo_id, model_id, row.embedding);
            applied.add(photo_id);
        }
        foreach (int64? photo_id in applied)
            pending_updates.unset(photo_id);

        foreach (int64? photo_id in pending_removals)
            index.remove(photo_id);
        pending_removals.clear();
    }

    private void dispatch_waiting(string model_id) {
        if (waiting_embedding != null && waiting_embedding.model_id == model_id) {
            Spit.MediaAnalysis.TextEmbedding embedding = waiting_embedding;
            string query = waiting_query;
            uint serial = waiting_serial;
            float text_ms = waiting_text_ms;
            waiting_embedding = null;
            if (serial == active_serial)
                begin_scoring(serial, query, embedding, text_ms);
        }

        if (waiting_similar_model_id == model_id && waiting_similar_serial == active_serial) {
            int64 photo_id = waiting_similar_photo_id;
            int limit = waiting_similar_limit;
            uint serial = waiting_similar_serial;
            waiting_similar_model_id = null;
            start_similar(serial, photo_id, limit, model_id);
        }
    }

    private static float[] to_float_vector(double[] values) {
        float[] result = new float[values.length];
        double norm = 0.0;
        for (int ctr = 0; ctr < values.length; ctr++) {
            result[ctr] = (float) values[ctr];
            norm += values[ctr] * values[ctr];
        }
        
        if (norm > 0.0) {
            float scale = (float) (1.0 / Math.sqrt(norm));
            for (int ctr = 0; ctr < result.length; ctr++)
                result[ctr] *= scale;
        }
        
        return result;
    }
    
    private static string make_cache_key(string model_id, string query) {
        return model_id + "\x1f" + query;
    }
}

private class QueryEmbeddingCache : Object {
    private int capacity;
    private Gee.HashMap<string, Spit.MediaAnalysis.TextEmbedding> entries =
        new Gee.HashMap<string, Spit.MediaAnalysis.TextEmbedding>();
    private Gee.ArrayList<string> order = new Gee.ArrayList<string>();
    
    public QueryEmbeddingCache(int capacity) {
        this.capacity = capacity;
    }
    
    public new Spit.MediaAnalysis.TextEmbedding? get(string key) {
        if (!entries.has_key(key))
            return null;
        
        order.remove(key);
        order.add(key);
        
        return entries.get(key);
    }
    
    public void put(string key, Spit.MediaAnalysis.TextEmbedding embedding) {
        if (entries.has_key(key))
            order.remove(key);
        entries.set(key, embedding);
        order.add(key);
        
        while (order.size > capacity) {
            string oldest = order.remove_at(0);
            entries.unset(oldest);
        }
    }
}

private class TextJob : BackgroundJob {
    public uint serial;
    public string query;
    public Spit.MediaAnalysis.TextEmbedding? embedding = null;
    public float elapsed_ms = 0.0f;
    private SearchService service;
    
    public TextJob(SearchService owner, uint serial, string query, Cancellable cancellable) {
        base (owner, owner.on_text_completed, cancellable, owner.on_text_cancelled);
        this.service = owner;
        this.serial = serial;
        this.query = query;
    }
    
    public override void execute() {
        if (is_cancelled())
            return;
        
        int64 started = get_monotonic_time();
        embedding = Analysis.embed_text(query, get_cancellable());
        elapsed_ms = (float) ((get_monotonic_time() - started) / 1000.0);
    }
}

private class ScoreJob : BackgroundJob {
    public uint serial;
    public string query;
    public string query_key;
    public string model_id;
    public Sensitivity sensitivity;
    public float text_ms;
    public float scoring_ms = 0.0f;
    public ScoredSelection? selection = null;
    private SearchService service;
    private float[] query_vector;
    
    public ScoreJob(SearchService owner, uint serial, string query, float[] query_vector,
        string model_id, Sensitivity sensitivity, float text_ms) {
        base (owner, owner.on_score_completed, new Cancellable(), owner.on_score_cancelled);
        this.service = owner;
        this.serial = serial;
        this.query = query;
        this.query_key = query;
        this.query_vector = query_vector;
        this.model_id = model_id;
        this.sensitivity = sensitivity;
        this.text_ms = text_ms;
    }
    
    public override void execute() {
        if (is_cancelled())
            return;
        
        SearchIndex index = service.get_index();
        if (index.get_model_id() != model_id)
            return;

        int64 started = get_monotonic_time();
        ScoreSnapshot? snapshot = index.score(query_vector);
        if (snapshot != null)
            selection = select_matches(snapshot, sensitivity);
        scoring_ms = (float) ((get_monotonic_time() - started) / 1000.0);
    }
}

private class SimilarJob : BackgroundJob {
    public uint serial;
    public int64 photo_id;
    public string model_id;
    public float scoring_ms = 0.0f;
    public ScoredSelection? selection = null;
    private SearchService service;
    private float[] source_vector;
    private int limit;
    
    public SimilarJob(SearchService owner, uint serial, int64 photo_id, float[] source_vector,
        int limit, string model_id) {
        base (owner, owner.on_similar_completed, new Cancellable(), owner.on_similar_cancelled);
        this.service = owner;
        this.serial = serial;
        this.photo_id = photo_id;
        this.source_vector = source_vector;
        this.limit = limit;
        this.model_id = model_id;
    }
    
    public override void execute() {
        if (is_cancelled())
            return;
        
        SearchIndex index = service.get_index();
        if (index.get_model_id() != model_id)
            return;

        int64 started = get_monotonic_time();
        ScoreSnapshot? snapshot = index.score(source_vector);
        if (snapshot != null)
            selection = select_similar(snapshot, photo_id, limit);
        scoring_ms = (float) ((get_monotonic_time() - started) / 1000.0);
    }
}

/**
 * Reads the whole embedding table for one model on a worker.  Uses its own
 * connection: DatabaseTable's connection stays owned by the GTK thread, and
 * WAL gives this snapshot a consistent view while writes continue.
 */
private class LoadJob : BackgroundJob {
    public string model_id;
    public string db_path;
    public uint generation;
    public EmbeddingVectors? data = null;
    public float elapsed_ms = 0.0f;

    public LoadJob(SearchService owner, string model_id, string db_path, uint generation,
        Cancellable cancellable) {
        base (owner, owner.on_load_completed, cancellable, owner.on_load_cancelled);
        this.model_id = model_id;
        this.db_path = db_path;
        this.generation = generation;
    }

    public override JobPriority get_priority() {
        return JobPriority.HIGH;
    }

    public override void execute() {
        if (is_cancelled())
            return;

        int64 started = get_monotonic_time();
        data = read_embedding_vectors(db_path, model_id);
        elapsed_ms = (float) ((get_monotonic_time() - started) / 1000.0);
        if (is_cancelled())
            data = null;
    }
}

}
