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

public class LabelDefinition : Object {
    public string id;
    public string name;
    public string group;
    public string[] prompts;
    public string[] synonyms;
    
    public LabelDefinition(string id, string name, string group, string[] prompts,
        string[] synonyms) {
        this.id = id;
        this.name = name;
        this.group = group;
        this.prompts = prompts;
        this.synonyms = synonyms;
    }
    
    public string display_name() {
        return GLib.dgettext(Resources.APP_GETTEXT_PACKAGE, name);
    }
    
    public string display_group() {
        return GLib.dgettext(Resources.APP_GETTEXT_PACKAGE, group);
    }
    
    public string? primary_prompt() {
        if (prompts.length > 0)
            return prompts[0];
        
        return name;
    }
}

/**
 * A normalized label vector.  libgee 0.6 cannot store arrays directly in a
 * generic container, so each vector is boxed in this small object.
 */
private class LabelVector : Object {
    public double[] values;

    public LabelVector(double[] values) {
        this.values = values;
    }
}

public class CategoryMatch : Object {
    public LabelDefinition label;
    public Gee.ArrayList<SearchResult> results = new Gee.ArrayList<SearchResult>();
    public int64 cover_photo_id = -1;
    public float cover_score = 0.0f;
    
    public CategoryMatch(LabelDefinition label) {
        this.label = label;
    }
    
    public int count() {
        return results.size;
    }
}

/**
 * The category overview is driven by one explicit lifecycle instead of an
 * ad-hoc boolean.  Every path that starts work ends in ERROR, READY or IDLE, so
 * a cancelled or failed job can never leave the page saying "Preparing...".
 */
public enum CategoryLoadState {
    IDLE,
    LOADING_INDEX,
    EMBEDDING_LABELS,
    ERROR,
    READY
}

/**
 * Loads the fixed category vocabulary and caches label vectors and photo
 * matches per model.  Label inference happens on one worker; the GTK loop
 * applies the results, persists new vectors and rejection filtering.
 */
public class CategoryStore : Object {
    public signal void changed();
    public signal void loading_changed();
    
    private static CategoryStore? instance = null;
    private const int MIN_CATEGORY_PHOTOS = 3;
    
    private Gee.ArrayList<LabelDefinition> definitions = new Gee.ArrayList<LabelDefinition>();
    private Gee.ArrayList<string> group_order = new Gee.ArrayList<string>();
    private Gee.HashMap<string, Gee.ArrayList<CategoryMatch>> matches_by_model =
        new Gee.HashMap<string, Gee.ArrayList<CategoryMatch>>();
    private Workers workers = new Workers(1, false);
    private CategoryJob? job = null;
    private CategoryLoadState state = CategoryLoadState.IDLE;
    private string error_message = "";
    private string vocabulary_hash = "";
    private int generation = 0;
    private Mutex progress_mutex = Mutex();
    private int progress_completed = 0;
    private int progress_total = 0;
    
    private CategoryStore() {
        load_vocabulary();
        build_vocabulary_hash();
        Analysis.LabelIndexer.get_instance().finished.connect(on_index_finished);
        SearchService.get_instance().rejections_changed.connect(on_rejections_changed);
        SearchService.get_instance().index_loaded.connect(on_index_loaded);
    }
    
    ~CategoryStore() {
        Analysis.LabelIndexer.get_instance().finished.disconnect(on_index_finished);
        SearchService.get_instance().rejections_changed.disconnect(on_rejections_changed);
        SearchService.get_instance().index_loaded.disconnect(on_index_loaded);
    }
    
    public static CategoryStore get_instance() {
        if (instance == null)
            instance = new CategoryStore();
        
        return instance;
    }
    
    public bool is_loading() {
        return state == CategoryLoadState.LOADING_INDEX
            || state == CategoryLoadState.EMBEDDING_LABELS;
    }
    
    public CategoryLoadState get_state() {
        return state;
    }
    
    public string get_error_message() {
        return error_message;
    }
    
    public int get_progress_completed() {
        int value;
        lock (progress_mutex)
            value = progress_completed;
        
        return value;
    }
    
    public int get_progress_total() {
        int value;
        lock (progress_mutex)
            value = progress_total;
        
        return value;
    }
    
    public Gee.ArrayList<LabelDefinition> get_definitions() {
        return definitions;
    }
    
    public Gee.ArrayList<string> get_group_order() {
        return group_order;
    }
    
    public Gee.ArrayList<CategoryMatch>? get_matches(string model_id) {
        return matches_by_model.has_key(model_id) ? matches_by_model.get(model_id) : null;
    }
    
    public bool is_hidden(string label_id) {
        return Config.get_instance().get_content_search_category_hidden(label_id);
    }
    
    public void set_hidden(string label_id, bool hidden) {
        Config.get_instance().set_content_search_category_hidden(label_id, hidden);
        changed();
    }
    
    public string? current_model_id() {
        string? model_id = SearchService.get_instance().get_active_model_id();
        if (model_id == null)
            model_id = LabelScanTable.get_instance().get_latest_model_id();
        
        return model_id;
    }
    
    /**
     * Starts label embedding and matching for the active model when needed.
     * Call with force=true after new photos have been embedded.
     */
    public void ensure_loaded(bool force = false) {
        if (!labels_enabled()) {
            // Cancelling an in-flight job here also releases the page after the
            // provider is disabled; the cancellation callback sees a stale
            // generation and leaves the IDLE state alone.
            generation++;
            if (job != null) {
                job.cancel();
                job = null;
            }
            set_state(CategoryLoadState.IDLE);
            
            return;
        }
        
        string? model_id = current_model_id();
        if (model_id == null) {
            set_error(_("No label model is available. Scan the library in Label Analysis settings."));
            
            return;
        }
        
        if (state == CategoryLoadState.EMBEDDING_LABELS && !force)
            return;
        
        SearchIndex index = SearchService.get_instance().get_index();
        if (index.get_model_id() != model_id) {
            // The catalogue is being read on a worker; on_index_loaded() will
            // call us again with a ready index.
            if (!SearchService.get_instance().ensure_index(model_id)) {
                set_error(_("Unable to load the content-search index. Scan the library in "
                    + "Label Analysis settings."));
                
                return;
            }
            set_state(CategoryLoadState.LOADING_INDEX);
            
            return;
        }
        
        if (!force && matches_by_model.has_key(model_id)) {
            set_state(CategoryLoadState.READY);
            
            return;
        }
        
        begin_load(model_id);
    }
    
    // Called from CategoryJob on its worker thread.
    internal void report_embed_progress(int completed, int total) {
        lock (progress_mutex) {
            progress_completed = completed;
            progress_total = total;
        }
    }
    
    /**
     * Cancels any current job and starts exactly one new one.  The generation
     * bump happens before cancellation so the old job's cancellation callback
     * cannot clear the new job's state.
     */
    private void begin_load(string model_id) {
        generation++;
        if (job != null) {
            job.cancel();
            job = null;
        }
        
        Gee.HashMap<string, LabelVector> cached_vectors = load_cached_vectors(model_id);
        int missing = count_missing_vectors(cached_vectors);
        set_progress(0, missing);
        
        set_state(CategoryLoadState.EMBEDDING_LABELS);
        job = new CategoryJob(this, model_id, definitions, cached_vectors, generation,
            missing);
        workers.enqueue(job);
    }
    
    private Gee.HashMap<string, LabelVector> load_cached_vectors(string model_id) {
        Gee.HashMap<string, LabelVector> vectors =
            new Gee.HashMap<string, LabelVector>();
        
        try {
            CategoryLabelTable table = CategoryLabelTable.get_instance();
            table.remove_other_vocabularies(model_id, vocabulary_hash);
            Gee.HashMap<string, CategoryLabelVector> rows =
                table.get_vectors(model_id, vocabulary_hash);
            foreach (string label_id in rows.keys) {
                CategoryLabelVector holder = rows.get(label_id);
                float[] values = holder.values;
                double[] converted = new double[values.length];
                for (int ctr = 0; ctr < values.length; ctr++)
                    converted[ctr] = values[ctr];
                vectors.set(label_id, new LabelVector(converted));
            }
        } catch (DatabaseError err) {
            warning("Unable to read cached category label vectors: %s", err.message);
        }
        
        return vectors;
    }
    
    private int count_missing_vectors(Gee.HashMap<string, LabelVector> vectors) {
        int missing = 0;
        foreach (LabelDefinition definition in definitions) {
            if (!vectors.has_key(definition.id))
                missing++;
        }
        
        return missing;
    }
    
    internal void on_job_completed(BackgroundJob background_job) {
        CategoryJob completed = (CategoryJob) background_job;
        if (completed.generation != generation) {
            // A newer job owns the state now.
            return;
        }
        
        job = null;
        set_progress(0, 0);
        if (completed.model_id == null || completed.matches == null
            || completed.vectors == null) {
            set_error(_("Unable to prepare categories. Check that Label Analysis is "
                + "working, then try again."));
            
            return;
        }
        
        string model_id = completed.model_id;
        persist_new_vectors(completed, model_id);
        matches_by_model.set(model_id, filter_matches(completed.matches));
        debug("Content search categories: %d category match(es) for model %s",
            matches_by_model.get(model_id).size, model_id);
        set_state(CategoryLoadState.READY);
        changed();
    }
    
    internal void on_job_cancelled(BackgroundJob background_job) {
        CategoryJob cancelled = (CategoryJob) background_job;
        if (cancelled.generation != generation)
            return;
        
        job = null;
        set_progress(0, 0);
        if (matches_by_model.has_key(cancelled.model_id ?? ""))
            set_state(CategoryLoadState.READY);
        else
            set_state(CategoryLoadState.IDLE);
    }
    
    private void persist_new_vectors(CategoryJob completed, string model_id) {
        if (completed.new_label_ids.size == 0)
            return;
        
        try {
            CategoryLabelTable table = CategoryLabelTable.get_instance();
            foreach (string label_id in completed.new_label_ids) {
                if (!completed.vectors.has_key(label_id))
                    continue;
                LabelVector holder = completed.vectors.get(label_id);
                table.replace(model_id, vocabulary_hash, label_id, holder.values);
            }
        } catch (DatabaseError err) {
            warning("Unable to cache category label vectors: %s", err.message);
        }
    }
    
    private Gee.ArrayList<CategoryMatch> filter_matches(
        Gee.ArrayList<CategoryMatch> matches) {
        Gee.ArrayList<CategoryMatch> filtered = new Gee.ArrayList<CategoryMatch>();
        foreach (CategoryMatch match in matches) {
            string query_key = normalize_query(match.label.name) ?? match.label.name.down();
            Gee.HashSet<int64?> rejected = SearchRejectionTable.get_instance()
                .get_rejected_photo_ids(query_key);
            CategoryMatch clean = new CategoryMatch(match.label);
            foreach (SearchResult result in match.results) {
                bool is_rejected = false;
                foreach (int64? rejected_id in rejected) {
                    if (rejected_id == result.photo_id) {
                        is_rejected = true;
                        break;
                    }
                }
                if (!is_rejected)
                    clean.results.add(result);
            }
            if (clean.results.size >= MIN_CATEGORY_PHOTOS) {
                clean.cover_photo_id = clean.results[0].photo_id;
                clean.cover_score = clean.results[0].score;
                filtered.add(clean);
            }
        }
        
        return filtered;
    }
    
    private void on_rejections_changed(string changed_query_key) {
        bool changed_any = false;
        foreach (string model_id in matches_by_model.keys) {
            matches_by_model.set(model_id, filter_matches(matches_by_model.get(model_id)));
            changed_any = true;
        }
        
        if (changed_any)
            changed();
    }
    
    private void on_index_loaded(string model_id) {
        if (!labels_enabled() || model_id != current_model_id())
            return;
        
        begin_load(model_id);
    }
    
    private void on_index_finished(int total) {
        // Embeddings changed; keep cached label vectors but drop the matches so
        // the next visit rescores against the new snapshot.
        string? model_id = current_model_id();
        if (model_id != null)
            matches_by_model.unset(model_id);
        ensure_loaded(true);
    }
    
    private bool labels_enabled() {
        Spit.MediaAnalysis.Capabilities capabilities = Analysis.get_capabilities();
        
        return (capabilities & (Spit.MediaAnalysis.Capabilities.OBJECT_LABELS
            | Spit.MediaAnalysis.Capabilities.SCENE_LABELS)) != 0;
    }
    
    private void set_state(CategoryLoadState new_state) {
        if (state == new_state)
            return;
        
        state = new_state;
        loading_changed();
    }
    
    private void set_error(string message) {
        error_message = message;
        set_state(CategoryLoadState.ERROR);
    }
    
    private void set_progress(int completed, int total) {
        lock (progress_mutex) {
            progress_completed = completed;
            progress_total = total;
        }
    }
    
    private void build_vocabulary_hash() {
        string[] ids = new string[definitions.size];
        for (int ctr = 0; ctr < definitions.size; ctr++)
            ids[ctr] = definitions[ctr].id;
        vocabulary_hash = category_vocabulary_hash(ids);
    }
    
    private void load_vocabulary() {
        File file = AppDirs.get_resources_dir().get_child("data").get_child("labels")
            .get_child("vocabulary.json");
        Json.Parser parser = new Json.Parser();
        try {
            parser.load_from_file(file.get_path());
        } catch (Error err) {
            warning("Unable to load category vocabulary %s: %s", file.get_path(), err.message);
            
            return;
        }
        
        Json.Node? root_node = parser.get_root();
        if (root_node == null || root_node.get_node_type() != Json.NodeType.OBJECT)
            return;
        
        Json.Object? root = root_node.get_object();
        if (root == null)
            return;
        
        Json.Array? labels = root.get_array_member("labels");
        if (labels == null)
            return;
        
        for (uint ctr = 0; ctr < labels.get_length(); ctr++) {
            if (labels.get_element(ctr).get_node_type() != Json.NodeType.OBJECT)
                continue;
            
            Json.Object entry = labels.get_object_element(ctr);
            string id = entry.get_string_member_with_default("id", "");
            string name = entry.get_string_member_with_default("name", "");
            string group = entry.get_string_member_with_default("group", "");
            if (id == "" || name == "" || group == "")
                continue;
            
            string[] prompts = read_string_array(entry, "prompts");
            string[] synonyms = read_string_array(entry, "synonyms");
            definitions.add(new LabelDefinition(id, name, group, prompts, synonyms));
            if (!group_order.contains(group))
                group_order.add(group);
        }
    }
    
    private static string[] read_string_array(Json.Object object, string member) {
        Json.Array? array = object.get_array_member(member);
        if (array == null)
            return new string[0];
        
        string[] values = new string[array.get_length()];
        for (uint ctr = 0; ctr < array.get_length(); ctr++)
            values[ctr] = array.get_string_element(ctr);
        
        return values;
    }
}

private class CategoryJob : BackgroundJob {
    public string? model_id = null;
    public Gee.HashMap<string, LabelVector>? vectors = null;
    public Gee.ArrayList<CategoryMatch>? matches = null;
    public Gee.ArrayList<string> new_label_ids = new Gee.ArrayList<string>();
    public int generation;
    private CategoryStore owner;
    private Gee.ArrayList<LabelDefinition> definitions;
    private Gee.HashMap<string, LabelVector>? existing_vectors;
    private int embed_total;
    private int embedded = 0;
    
    public CategoryJob(CategoryStore owner, string model_id,
        Gee.ArrayList<LabelDefinition> definitions,
        Gee.HashMap<string, LabelVector>? existing_vectors, int generation,
        int embed_total) {
        base (owner, owner.on_job_completed, new Cancellable(), owner.on_job_cancelled);
        this.owner = owner;
        this.definitions = definitions;
        this.existing_vectors = existing_vectors;
        this.model_id = model_id;
        this.generation = generation;
        this.embed_total = embed_total;
    }
    
    public override JobPriority get_priority() {
        return JobPriority.LOW;
    }
    
    public override void execute() {
        if (is_cancelled())
            return;
        
        SearchIndex index = SearchService.get_instance().get_index();
        if (index.get_model_id() != model_id)
            return;

        vectors = (existing_vectors != null) ? existing_vectors
            : new Gee.HashMap<string, LabelVector>();
        matches = new Gee.ArrayList<CategoryMatch>();

        string? actual_model_id = model_id;
        
        foreach (LabelDefinition definition in definitions) {
            if (is_cancelled())
                return;
            
            LabelVector? holder = vectors.has_key(definition.id)
                ? vectors.get(definition.id) : null;
            double[]? vector = (holder != null) ? holder.values : null;
            if (vector == null) {
                string? prompt = definition.primary_prompt();
                if (prompt == null)
                    continue;
                Spit.MediaAnalysis.TextEmbedding? embedding = Analysis.embed_text(prompt,
                    get_cancellable());
                if (embedding == null || embedding.embedding.length == 0)
                    continue;
                vector = normalize_vector(embedding.embedding);
                vectors.set(definition.id, new LabelVector(vector));
                new_label_ids.add(definition.id);
                embedded++;
                owner.report_embed_progress(embedded, embed_total);
                if (actual_model_id == null)
                    actual_model_id = embedding.model_id;
            }
            
            float[] query = to_float_vector(vector);
            ScoreSnapshot? snapshot = index.score(query);
            if (snapshot == null)
                continue;
            
            ScoredSelection selection = select_matches(snapshot, Sensitivity.BALANCED);
            if (selection.results.size < 3)
                continue;
            
            CategoryMatch match = new CategoryMatch(definition);
            foreach (SearchResult result in selection.results)
                match.results.add(result);
            match.cover_photo_id = match.results[0].photo_id;
            match.cover_score = match.results[0].score;
            matches.add(match);
        }
        
        model_id = actual_model_id;
    }
    
    private static double[] normalize_vector(double[] values) {
        double norm = 0.0;
        for (int ctr = 0; ctr < values.length; ctr++)
            norm += values[ctr] * values[ctr];
        if (norm <= 0.0)
            return values;
        
        double scale = 1.0 / Math.sqrt(norm);
        double[] result = new double[values.length];
        for (int ctr = 0; ctr < values.length; ctr++)
            result[ctr] = values[ctr] * scale;
        
        return result;
    }
    
    private static float[] to_float_vector(double[] values) {
        float[] result = new float[values.length];
        for (int ctr = 0; ctr < values.length; ctr++)
            result[ctr] = (float) values[ctr];
        
        return result;
    }
}

}
