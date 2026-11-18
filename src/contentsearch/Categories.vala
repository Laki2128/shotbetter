/* Copyright 2026
 *
 * This software is licensed under the GNU Lesser General Public License
 * (version 2.1 or later).  See the COPYING file in this distribution.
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
 * Loads the fixed category vocabulary and caches label vectors and photo
 * matches per model.  Label inference happens on one worker; the GTK loop
 * applies the results and rejection filtering.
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
    private Gee.HashMap<string, Gee.HashMap<string, LabelVector>> vectors_by_model =
        new Gee.HashMap<string, Gee.HashMap<string, LabelVector>>();
    private Workers workers = new Workers(1, false);
    private CategoryJob? job = null;
    private bool loading = false;
    private int generation = 0;
    
    private CategoryStore() {
        load_vocabulary();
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
        return loading;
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
        Spit.MediaAnalysis.Capabilities capabilities = Analysis.get_capabilities();
        if ((capabilities & (Spit.MediaAnalysis.Capabilities.OBJECT_LABELS
            | Spit.MediaAnalysis.Capabilities.SCENE_LABELS)) == 0) {
            return;
        }
        
        string? model_id = current_model_id();
        if (model_id == null || loading)
            return;
        
        if (!force && matches_by_model.has_key(model_id))
            return;
        
        SearchIndex index = SearchService.get_instance().get_index();
        if (index.get_model_id() != model_id) {
            // The catalogue is being read on a worker; on_index_loaded() will
            // call us again with a ready index.
            if (SearchService.get_instance().ensure_index(model_id) && !loading) {
                loading = true;
                loading_changed();
            }

            return;
        }
        
        Gee.HashMap<string, LabelVector>? existing_vectors = null;
        if (vectors_by_model.has_key(model_id)) {
            existing_vectors = new Gee.HashMap<string, LabelVector>();
            foreach (string key in vectors_by_model.get(model_id).keys)
                existing_vectors.set(key, vectors_by_model.get(model_id).get(key));
        }
        
        loading = true;
        generation++;
        loading_changed();
        job = new CategoryJob(this, model_id, definitions, existing_vectors, generation);
        workers.enqueue(job);
    }
    
    internal void on_job_completed(BackgroundJob background_job) {
        CategoryJob completed = (CategoryJob) background_job;
        if (completed.generation != generation) {
            loading = false;
            loading_changed();
            
            return;
        }
        
        job = null;
        loading = false;
        if (completed.model_id != null && completed.matches != null
            && completed.vectors != null) {
            string model_id = completed.model_id;
            Gee.ArrayList<CategoryMatch> filtered = new Gee.ArrayList<CategoryMatch>();
            foreach (CategoryMatch match in completed.matches) {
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
            
            matches_by_model.set(model_id, filtered);
            vectors_by_model.set(model_id, completed.vectors);
            debug("Content search categories: %d category match(es) for model %s",
                filtered.size, model_id);
            changed();
        }
        
        loading_changed();
    }
    
    private void on_rejections_changed(string changed_query_key) {
        bool changed_any = false;
        foreach (string model_id in matches_by_model.keys) {
            Gee.ArrayList<CategoryMatch> filtered = new Gee.ArrayList<CategoryMatch>();
            foreach (CategoryMatch match in matches_by_model.get(model_id)) {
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
            matches_by_model.set(model_id, filtered);
            changed_any = true;
        }
        
        if (changed_any)
            changed();
    }
    
    private void on_index_loaded(string model_id) {
        if (model_id != current_model_id())
            return;

        // An in-flight job was scored against the previous snapshot.
        if (job != null) {
            job.cancel();
            job = null;
        }
        loading = false;
        ensure_loaded(true);
    }

    private void on_index_finished(int total) {
        // Embeddings changed; keep label vectors but rescore matches now and on
        // the next Categories visit.
        string? model_id = current_model_id();
        if (model_id != null)
            matches_by_model.unset(model_id);
        ensure_loaded();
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
    public int generation;
    private Gee.ArrayList<LabelDefinition> definitions;
    private Gee.HashMap<string, LabelVector>? existing_vectors;
    
    public CategoryJob(CategoryStore owner, string model_id,
        Gee.ArrayList<LabelDefinition> definitions,
        Gee.HashMap<string, LabelVector>? existing_vectors, int generation) {
        base (owner, owner.on_job_completed, new Cancellable(), null);
        this.definitions = definitions;
        this.existing_vectors = existing_vectors;
        this.model_id = model_id;
        this.generation = generation;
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
            
            LabelVector? vector_holder = vectors.has_key(definition.id)
                ? vectors.get(definition.id) : null;
            double[]? vector = (vector_holder != null) ? vector_holder.values : null;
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
