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

namespace Analysis {

public enum LabelStatus {
    NONE,
    QUEUED,
    RUNNING,
    DONE,
    EMPTY,
    FAILED
}

/**
 * Catalogue-wide content-search coverage for one model.  "Analysed" means an
 * embedding exists; "attempted" also counts photos a provider supported but
 * could not embed, so failed = attempted - analysed.
 */
public class LabelIndexSummary : Object {
    public string? model_id = null;
    public int eligible = 0;
    public int analysed = 0;
    public int attempted = 0;

    public int failed {
        get { return int.max(0, attempted - analysed); }
    }

    public int unattempted {
        get { return int.max(0, eligible - attempted); }
    }
}

/**
 * Runs enabled object/scene embedding providers over library photos and stores
 * the resulting vectors.
 *
 * Model inference runs on a small bounded worker pool and the helper accepts
 * concurrent requests.  All SQLite access happens in the completion callback
 * on the GTK loop, exactly like FaceIndexer.  The worker count is kept modest
 * so label analysis leaves room for face analysis and the UI.
 */
public class LabelIndexer : Object {
    public signal void started(int total);
    public signal void progress(int completed, int total);
    public signal void finished(int total);
    public signal void paused_changed(bool paused);
    public signal void status_changed(int64 photo_id, LabelStatus status);
    public signal void changed();
    
    private static LabelIndexer? instance = null;
    private const int MAX_PARALLEL_JOBS = 16;
    
    private Workers workers;
    private int max_parallel_jobs = 1;
    private Gee.ArrayList<LabelQueueItem> pending = new Gee.ArrayList<LabelQueueItem>();
    private Gee.HashSet<int64?> queued = new Gee.HashSet<int64?>(Int64Keys.hash,
        Int64Keys.equal);
    private Gee.ArrayList<LabelJob> active_jobs = new Gee.ArrayList<LabelJob>();
    private LabelModelJob? model_job = null;
    private Gee.HashMap<int64?, LabelStatus> statuses =
        new Gee.HashMap<int64?, LabelStatus>(Int64Keys.hash, Int64Keys.equal);
    private int batch_total = 0;
    private int batch_completed = 0;
    private bool active = false;
    private bool paused = false;
    private bool import_paused = false;
    private bool model_resolved = false;
    private bool resolve_started = false;
    private string? model_id = null;
    private string? pruned_model_id = null;
    private int generation = 0;
    
    private LabelIndexer() {
        int cpus = int.max(1, number_of_processors());
        max_parallel_jobs = int.min(int.max(cpus / 4, 1), 2);
        string? override_count = Environment.get_variable("SHOTBETTER_LABEL_WORKERS");
        if (override_count != null && override_count.strip() != "") {
            int parsed = int.parse(override_count.strip());
            if (parsed > 0)
                max_parallel_jobs = parsed.clamp(1, MAX_PARALLEL_JOBS);
        }
        workers = new Workers(max_parallel_jobs, false);
    }
    
    public static LabelIndexer get_instance() {
        if (instance == null)
            instance = new LabelIndexer();
        
        return instance;
    }
    
    /**
     * Automatic indexing follows the plugin opt-in: if an OBJECT_LABELS or
     * SCENE_LABELS provider is enabled, imported photos are queued.
     */
    public bool is_auto_enabled() {
        Spit.MediaAnalysis.Capabilities capabilities = Analysis.get_capabilities();
        return (capabilities & (Spit.MediaAnalysis.Capabilities.OBJECT_LABELS
            | Spit.MediaAnalysis.Capabilities.SCENE_LABELS)) != 0;
    }
    
    public bool is_active() {
        return active;
    }
    
    public bool is_paused() {
        return paused;
    }

    public void set_import_paused(bool paused) {
        if (import_paused == paused)
            return;

        import_paused = paused;
        if (!import_paused)
            start_next();
    }
    
    public int get_completed() {
        return batch_completed;
    }
    
    public int get_total() {
        return batch_total;
    }
    
    public unowned string? get_model_id() {
        return model_id;
    }

    /**
     * Coverage for the active model over photos analysis may process (online,
     * not trashed/RAW, not blocked).  Runs on the GTK loop; callers should
     * refresh it at scan boundaries rather than per photo.
     */
    public LabelIndexSummary get_index_summary() {
        LabelIndexSummary summary = new LabelIndexSummary();
        summary.model_id = model_id
            ?? LabelScanTable.get_instance().get_latest_model_id();
        summary.eligible = PhotoTable.get_instance().count_available();
        if (summary.model_id == null)
            return summary;

        string condition = PhotoTable.available_condition("p");
        summary.analysed = PhotoEmbeddingTable.get_instance().count_for_model(
            summary.model_id, condition);
        summary.attempted = LabelScanTable.get_instance().count_for_model(
            summary.model_id, condition);

        return summary;
    }

    private void prune_other_models(string keep_model_id) {
        if (pruned_model_id == keep_model_id)
            return;

        try {
            PhotoEmbeddingTable.get_instance().remove_other_models(keep_model_id);
            LabelScanTable.get_instance().remove_other_models(keep_model_id);
            pruned_model_id = keep_model_id;
        } catch (DatabaseError err) {
            warning("Unable to prune superseded content-search models: %s",
                err.message);
        }
    }
    
    public void index_imported_photo(LibraryPhoto photo) {
        if (!is_auto_enabled())
            return;
        
        Gee.ArrayList<LibraryPhoto> photos = new Gee.ArrayList<LibraryPhoto>();
        photos.add(photo);
        index_photos(photos, false, true);
    }
    
    public void index_imported_photos(Gee.Collection<LibraryPhoto> photos) {
        if (!is_auto_enabled())
            return;
        
        index_photos(photos, false, true);
    }
    
    /**
     * Queues every photo that has not been embedded by the current model.
     */
    public void scan_existing_library() {
        if (!is_auto_enabled()) {
            debug("Content search requested but no label provider is enabled");
            
            return;
        }
        
        Gee.ArrayList<LibraryPhoto> photos = new Gee.ArrayList<LibraryPhoto>();
        foreach (DataObject object in LibraryPhoto.global.get_all()) {
            LibraryPhoto? photo = object as LibraryPhoto;
            if (photo != null && !Config.get_instance().is_file_blocked(photo.get_file()))
                photos.add(photo);
        }
        
        // If nothing has ever been embedded, previous attempts may have run while
        // the helper or model pack was missing.  Treat that as a full pass.
        bool force = LabelScanTable.get_instance().count() == 0;
        index_photos(photos, force, false);
    }
    
    public void index_photos(Gee.Collection<LibraryPhoto> photos, bool force = false,
        bool automatic = false) {
        if (!is_auto_enabled()) {
            debug("Content search requested but no label provider is enabled");
            
            return;
        }
        
        bool was_active = active;
        int added = 0;
        
        foreach (LibraryPhoto photo in photos) {
            if (Config.get_instance().is_file_blocked(photo.get_file()))
                continue;
            int64 id = photo.get_photo_id().id;
            if (queued.contains(id))
                continue;
            
            // The model ID is resolved on the worker before the first photo of a
            // batch, so already-scanned photos are filtered when they are
            // popped rather than here.
            pending.add(new LabelQueueItem(photo, automatic, force));
            queued.add(id);
            set_status(id, LabelStatus.QUEUED);
            added++;
        }
        
        if (added == 0)
            return;
        
        if (!was_active) {
            active = true;
            batch_total = 0;
            batch_completed = 0;
            model_resolved = false;
            resolve_started = false;
            
            // Use the last successful model until the worker confirms the model
            // that the enabled pack actually produces.  This lets a restart
            // filter already-scanned photos without waiting for the helper.
            model_id = LabelScanTable.get_instance().get_latest_model_id();
        }
        
        batch_total += added;
        
        if (!was_active)
            started(batch_total);
        else
            progress(batch_completed, batch_total);
        
        start_next();
    }
    
    public LabelStatus get_status(int64 photo_id) {
        return statuses.has_key(photo_id) ? statuses.get(photo_id) : LabelStatus.NONE;
    }
    
    public void pause() {
        if (!active || paused)
            return;
        
        paused = true;
        paused_changed(true);
    }
    
    public void resume() {
        if (!paused)
            return;
        
        paused = false;
        paused_changed(false);
        start_next();
    }
    
    public void cancel_photo(int64 photo_id) {
        foreach (LabelJob job in active_jobs) {
            if (job.photo.get_photo_id().id == photo_id) {
                job.cancel();
                
                return;
            }
        }
        
        for (int ctr = 0; ctr < pending.size; ctr++) {
            LabelQueueItem item = pending[ctr];
            if (item.photo.get_photo_id().id != photo_id)
                continue;
            
            pending.remove_at(ctr);
            queued.remove(photo_id);
            batch_total--;
            set_status(photo_id, LabelStatus.NONE);
            finish_if_idle();
            
            break;
        }
    }
    
    public void cancel_all() {
        generation++;
        
        foreach (LabelJob job in active_jobs) {
            int64 id = job.photo.get_photo_id().id;
            queued.remove(id);
            set_status(id, LabelStatus.NONE);
            job.cancel();
        }
        active_jobs.clear();
        if (model_job != null)
            model_job.cancel();
        
        foreach (LabelQueueItem item in pending) {
            int64 id = item.photo.get_photo_id().id;
            queued.remove(id);
            set_status(id, LabelStatus.NONE);
        }
        
        pending.clear();
        active = false;
        paused = false;
        batch_total = 0;
        batch_completed = 0;
        model_job = null;
        model_resolved = false;
        resolve_started = false;
        
        paused_changed(false);
        finished(0);
    }
    
    /**
     * Removes only content-search embeddings and scan history.  Photos, tags,
     * faces and other library data are untouched.
     */
    public void delete_all_content_data() {
        generation++;
        
        foreach (LabelJob job in active_jobs) {
            int64 id = job.photo.get_photo_id().id;
            queued.remove(id);
            set_status(id, LabelStatus.NONE);
            job.cancel();
        }
        active_jobs.clear();
        if (model_job != null)
            model_job.cancel();
        
        foreach (LabelQueueItem item in pending) {
            int64 id = item.photo.get_photo_id().id;
            queued.remove(id);
            set_status(id, LabelStatus.NONE);
        }
        
        pending.clear();
        model_job = null;
        active = false;
        paused = false;
        batch_total = 0;
        batch_completed = 0;
        model_id = null;
        pruned_model_id = null;
        model_resolved = false;
        resolve_started = false;

        try {
            // Accessing the singletons also creates the on-demand tables when
            // the user deletes data before the first scan.
            PhotoEmbeddingTable.get_instance().remove_all();
            LabelScanTable.get_instance().remove_all();
            CategoryLabelTable.get_instance().remove_all();
        } catch (DatabaseError err) {
            warning("Unable to delete content-search data: %s", err.message);
        }
        
        paused_changed(false);
        changed();
        finished(0);
    }
    
    private void start_next() {
        if (!active)
            return;
        
        if (pending.size == 0 && active_jobs.size == 0 && model_job == null) {
            finish_if_idle();
            
            return;
        }
        
        if (paused || import_paused || model_job != null)
            return;
        
        if (!model_resolved) {
            if (!resolve_started) {
                resolve_started = true;
                model_job = new LabelModelJob(this, generation);
                workers.enqueue(model_job);
            }
            
            return;
        }
        
        while (active_jobs.size < max_parallel_jobs && pending.size > 0) {
            LabelQueueItem item = pending.remove_at(0);
            int64 id = item.photo.get_photo_id().id;
            
            // Skip only photos that already have a vector.  A scan row without
            // one records a failed attempt; queued work (explicit scan or
            // Analyze Photos) retries it, automatic passes queue nothing new
            // for photos outside their own batch.
            if (!item.force && model_id != null
                && LabelScanTable.get_instance().is_scanned(item.photo.get_photo_id(), model_id)
                && PhotoEmbeddingTable.get_instance().has_embedding(
                    item.photo.get_photo_id(), model_id)) {
                queued.remove(id);
                batch_completed++;
                progress(batch_completed, batch_total);
                
                continue;
            }
            
            LabelJob job = new LabelJob(this, item.photo, item.automatic, generation);
            active_jobs.add(job);
            workers.enqueue(job);
        }
        
        finish_if_idle();
    }
    
    internal void mark_running(int64 photo_id) {
        Idle.add(() => {
            if (queued.contains(photo_id))
                set_status(photo_id, LabelStatus.RUNNING);
            
            return false;
        });
    }
    
    internal void on_model_job_completed(BackgroundJob background_job) {
        LabelModelJob job = (LabelModelJob) background_job;
        
        if (model_job == job)
            model_job = null;
        
        if (job.generation != generation || !active) {
            model_resolved = true;
            start_next();
            
            return;
        }
        
        if (job.model_id != null && job.model_id.strip() != "") {
            if (model_id != job.model_id)
                debug("Content search model: %s", job.model_id);
            // Prune once per resolved model, even when it matches the latest
            // scan ledger: rows from older models may still be present.
            prune_other_models(job.model_id);
            model_id = job.model_id;
        }
        
        model_resolved = true;
        start_next();
    }
    
    internal void on_model_job_cancelled(BackgroundJob background_job) {
        LabelModelJob job = (LabelModelJob) background_job;
        
        if (model_job == job)
            model_job = null;
        
        if (job.generation == generation) {
            model_resolved = true;
            start_next();
        }
    }
    
    internal void on_job_completed(BackgroundJob background_job) {
        LabelJob job = (LabelJob) background_job;
        int64 id = job.photo.get_photo_id().id;
        bool current_generation = job.generation == generation;
        
        remove_active_job(job);
        queued.remove(id);
        
        if (!current_generation) {
            set_status(id, LabelStatus.NONE);
            
            return;
        }
        
        bool cancelled = background_job.is_cancelled();
        
        if (!cancelled && !job.failed && job.embedding != null
            && job.embedding.length > 0 && job.model_id != null
            && job.model_id.strip() != "") {
            try {
                if (model_id != job.model_id) {
                    debug("Content search model: %s", job.model_id);
                    model_id = job.model_id;
                }

                prune_other_models(job.model_id);

                PhotoEmbeddingTable.get_instance().replace_for_photo(job.photo.get_photo_id(),
                    job.model_id, job.embedding);
                LabelScanTable.get_instance().mark_scanned(job.photo.get_photo_id(),
                    job.model_id);
                changed();
                set_status(id, LabelStatus.DONE);
            } catch (DatabaseError err) {
                warning("Unable to store embedding for %s: %s",
                    job.photo.get_file().get_path(), err.message);
                set_status(id, LabelStatus.FAILED);
            }
        } else {
            // Record the attempt when a provider supported this photo, so it
            // stops looking permanently pending.  It has no embedding, so an
            // explicit scan still retries it.
            string? attempt_model = (job.model_id != null && job.model_id.strip() != "")
                ? job.model_id : model_id;
            if (!cancelled && job.supported && attempt_model != null
                && attempt_model.strip() != "") {
                try {
                    LabelScanTable.get_instance().mark_scanned(
                        job.photo.get_photo_id(), attempt_model);
                } catch (DatabaseError err) {
                    warning("Unable to record failed content-search attempt for %s: %s",
                        job.photo.get_file().get_path(), err.message);
                }
            }

            set_status(id, job.failed ? LabelStatus.FAILED : LabelStatus.EMPTY);
        }
        
        batch_completed++;
        
        if (active)
            progress(batch_completed, batch_total);
        
        start_next();
    }
    
    internal void on_job_cancelled(BackgroundJob background_job) {
        LabelJob job = (LabelJob) background_job;
        int64 id = job.photo.get_photo_id().id;
        
        remove_active_job(job);
        queued.remove(id);
        set_status(id, LabelStatus.NONE);
        
        if (job.generation != generation)
            return;
        
        batch_completed++;
        
        if (active)
            progress(batch_completed, batch_total);
        
        start_next();
    }
    
    private void remove_active_job(LabelJob job) {
        for (int ctr = 0; ctr < active_jobs.size; ctr++) {
            if (active_jobs[ctr] == job) {
                active_jobs.remove_at(ctr);
                
                return;
            }
        }
    }
    
    private void finish_if_idle() {
        if (!active || active_jobs.size > 0 || model_job != null || pending.size > 0)
            return;
        
        active = false;
        paused = false;
        int total = batch_total;
        batch_total = 0;
        batch_completed = 0;
        model_resolved = false;
        resolve_started = false;
        paused_changed(false);
        finished(total);
        debug("Content-search indexing finished");
    }
    
    private void set_status(int64 photo_id, LabelStatus status) {
        statuses.set(photo_id, status);
        status_changed(photo_id, status);
    }
}

private class LabelQueueItem : Object {
    public LibraryPhoto photo;
    public bool automatic;
    public bool force;
    
    public LabelQueueItem(LibraryPhoto photo, bool automatic, bool force) {
        this.photo = photo;
        this.automatic = automatic;
        this.force = force;
    }
}

/**
 * Asks the enabled text-query provider for the model ID before the first image
 * of a batch.  The host can then apply LabelScanTable correctly after a restart
 * or after the user installs a different pack.
 */
private class LabelModelJob : BackgroundJob {
    public string? model_id = null;
    public int generation;
    private LabelIndexer indexer;
    
    public LabelModelJob(LabelIndexer owner, int generation) {
        base (owner, owner.on_model_job_completed, new Cancellable(),
            owner.on_model_job_cancelled);
        this.indexer = owner;
        this.generation = generation;
        set_completion_priority(Priority.DEFAULT_IDLE);
    }
    
    public override JobPriority get_priority() {
        return JobPriority.LOW;
    }
    
    public override void execute() {
        if (is_cancelled())
            return;
        
        Spit.MediaAnalysis.TextEmbedding? embedding =
            Analysis.embed_text("photo", get_cancellable());
        if (embedding != null && !is_cancelled())
            model_id = embedding.model_id;
    }
}

private class LabelJob : BackgroundJob {
    public LibraryPhoto photo;
    public double[]? embedding = null;
    public string? model_id = null;
    public bool automatic;
    public bool failed = false;
    public bool supported = false;
    public int generation;
    private LabelIndexer indexer;
    
    public LabelJob(LabelIndexer owner, LibraryPhoto photo, bool automatic, int generation) {
        base (owner, owner.on_job_completed, new Cancellable(), owner.on_job_cancelled);
        this.indexer = owner;
        this.photo = photo;
        this.automatic = automatic;
        this.generation = generation;
        set_completion_priority(Priority.DEFAULT_IDLE);
    }
    
    public override JobPriority get_priority() {
        return automatic ? JobPriority.LOW : JobPriority.NORMAL;
    }
    
    public override void execute() {
        if (is_cancelled())
            return;
        
        indexer.mark_running(photo.get_photo_id().id);
        
        Dimensions dimensions = photo.get_dimensions();
        Spit.MediaAnalysis.MediaItem item = new Spit.MediaAnalysis.MediaItem(
            photo.get_file(), photo.get_photo_id().id, false, dimensions.width,
            dimensions.height, photo.get_title(), (int) photo.get_orientation(),
            false);

        // Distinguish "no provider can handle this photo" (leave unscanned,
        // so installing the helper later picks it up) from "a provider tried
        // and produced nothing" (recorded as a failed attempt).
        foreach (Spit.MediaAnalysis.Descriptor descriptor in get_analyzers(
            Spit.MediaAnalysis.Capabilities.OBJECT_LABELS
            | Spit.MediaAnalysis.Capabilities.SCENE_LABELS)) {
            if (descriptor.supports(item)) {
                supported = true;
                break;
            }
        }

        Gee.Collection<Spit.MediaAnalysis.Result> results = analyze(item,
            Spit.MediaAnalysis.Capabilities.OBJECT_LABELS
            | Spit.MediaAnalysis.Capabilities.SCENE_LABELS, get_cancellable());

        foreach (Spit.MediaAnalysis.Result result in results) {
            if (result.kind != Spit.MediaAnalysis.ResultKind.EMBEDDING)
                continue;
            if (result.embedding == null || result.embedding.length == 0)
                continue;
            if (result.model_id == null || result.model_id.strip() == "")
                continue;
            
            embedding = result.embedding;
            model_id = result.model_id.strip();
            
            break;
        }
    }
}

}
