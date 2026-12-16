/* Copyright 2026
 *
 * This software is licensed under the GNU Lesser General Public License
 * (version 2.1 or later).  See the COPYING file in this distribution.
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
 * Runs enabled object/scene embedding providers over library photos and stores
 * the resulting vectors.
 *
 * Model inference happens on one worker thread.  All SQLite access happens in
 * the completion callback on the GTK loop, exactly like FaceIndexer.  One
 * worker and a low automatic priority keep this optional
 * background pass from competing with face analysis; the queue also waits
 * while an unpaused face scan is active.
 */
public class LabelIndexer : Object {
    public signal void started(int total);
    public signal void progress(int completed, int total);
    public signal void finished(int total);
    public signal void paused_changed(bool paused);
    public signal void status_changed(int64 photo_id, LabelStatus status);
    public signal void changed();
    
    private static LabelIndexer? instance = null;
    
    private Workers workers;
    private Gee.ArrayList<LabelQueueItem> pending = new Gee.ArrayList<LabelQueueItem>();
    private Gee.HashSet<int64?> queued = new Gee.HashSet<int64?>();
    private LabelJob? current_job = null;
    private LabelModelJob? model_job = null;
    private Gee.HashMap<int64?, LabelStatus> statuses = new Gee.HashMap<int64?, LabelStatus>();
    private int batch_total = 0;
    private int batch_completed = 0;
    private bool active = false;
    private bool paused = false;
    private bool model_resolved = false;
    private bool resolve_started = false;
    private bool waiting_for_faces = false;
    private string? model_id = null;
    private int generation = 0;
    
    private LabelIndexer() {
        // One worker keeps image decoding and inference predictable.  The
        // automatic import path runs at LOW priority.
        workers = new Workers(1, false);
        
        FaceIndexer.get_instance().finished.connect(on_face_finished);
        FaceIndexer.get_instance().paused_changed.connect(on_face_paused_changed);
    }
    
    ~LabelIndexer() {
        FaceIndexer.get_instance().finished.disconnect(on_face_finished);
        FaceIndexer.get_instance().paused_changed.disconnect(on_face_paused_changed);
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
    
    public int get_completed() {
        return batch_completed;
    }
    
    public int get_total() {
        return batch_total;
    }
    
    public unowned string? get_model_id() {
        return model_id;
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
            waiting_for_faces = false;
            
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
        if (current_job != null && current_job.photo.get_photo_id().id == photo_id) {
            current_job.cancel();
            
            return;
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
        
        if (current_job != null)
            current_job.cancel();
        if (model_job != null)
            model_job.cancel();
        
        foreach (LabelQueueItem item in pending) {
            int64 id = item.photo.get_photo_id().id;
            queued.remove(id);
            set_status(id, LabelStatus.NONE);
        }
        
        batch_total -= pending.size;
        pending.clear();
        active = false;
        paused = false;
        batch_total = 0;
        batch_completed = 0;
        model_job = null;
        current_job = null;
        model_resolved = false;
        resolve_started = false;
        waiting_for_faces = false;
        
        paused_changed(false);
        finished(0);
    }
    
    /**
     * Removes only content-search embeddings and scan history.  Photos, tags,
     * faces and other library data are untouched.
     */
    public void delete_all_content_data() {
        generation++;
        
        if (current_job != null)
            current_job.cancel();
        if (model_job != null)
            model_job.cancel();
        
        foreach (LabelQueueItem item in pending) {
            int64 id = item.photo.get_photo_id().id;
            queued.remove(id);
            set_status(id, LabelStatus.NONE);
        }
        
        pending.clear();
        current_job = null;
        model_job = null;
        active = false;
        paused = false;
        batch_total = 0;
        batch_completed = 0;
        model_id = null;
        model_resolved = false;
        resolve_started = false;
        waiting_for_faces = false;
        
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
        
        if (pending.size == 0) {
            finish_if_idle();
            
            return;
        }
        
        if (paused || current_job != null || model_job != null)
            return;
        
        // Do not run image embedding and face analysis flat out together.  A
        // paused face scan is not using the CPU, so content search may proceed.
        FaceIndexer faces = FaceIndexer.get_instance();
        if (faces.is_active() && !faces.is_paused()) {
            waiting_for_faces = true;
            
            return;
        }
        waiting_for_faces = false;
        
        if (!model_resolved) {
            if (!resolve_started) {
                resolve_started = true;
                model_job = new LabelModelJob(this, generation);
                workers.enqueue(model_job);
            }
            
            return;
        }
        
        while (pending.size > 0) {
            LabelQueueItem item = pending.remove_at(0);
            int64 id = item.photo.get_photo_id().id;
            
            if (!item.force && model_id != null
                && LabelScanTable.get_instance().is_scanned(item.photo.get_photo_id(), model_id)) {
                queued.remove(id);
                batch_completed++;
                progress(batch_completed, batch_total);
                
                continue;
            }
            
            LabelJob job = new LabelJob(this, item.photo, item.automatic, generation);
            current_job = job;
            workers.enqueue(job);
            
            return;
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
        
        if (current_job == job)
            current_job = null;
        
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
        } else if (job.failed) {
            set_status(id, LabelStatus.FAILED);
        } else {
            set_status(id, LabelStatus.EMPTY);
        }
        
        batch_completed++;
        
        if (active)
            progress(batch_completed, batch_total);
        
        start_next();
    }
    
    internal void on_job_cancelled(BackgroundJob background_job) {
        LabelJob job = (LabelJob) background_job;
        int64 id = job.photo.get_photo_id().id;
        
        if (current_job == job)
            current_job = null;
        
        queued.remove(id);
        set_status(id, LabelStatus.NONE);
        
        if (job.generation != generation)
            return;
        
        batch_completed++;
        
        if (active)
            progress(batch_completed, batch_total);
        
        start_next();
    }
    
    private void on_face_finished(int total) {
        if (!waiting_for_faces)
            return;
        
        waiting_for_faces = false;
        start_next();
    }
    
    private void on_face_paused_changed(bool paused) {
        if (!paused && waiting_for_faces)
            start_next();
    }
    
    private void finish_if_idle() {
        if (!active || current_job != null || model_job != null || pending.size > 0)
            return;
        
        active = false;
        paused = false;
        int total = batch_total;
        batch_total = 0;
        batch_completed = 0;
        model_resolved = false;
        resolve_started = false;
        waiting_for_faces = false;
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
    public int generation;
    private LabelIndexer indexer;
    
    public LabelJob(LabelIndexer owner, LibraryPhoto photo, bool automatic, int generation) {
        base (owner, owner.on_job_completed, new Cancellable(), owner.on_job_cancelled);
        this.indexer = owner;
        this.photo = photo;
        this.automatic = automatic;
        this.generation = generation;
    }
    
    public override JobPriority get_priority() {
        return automatic ? JobPriority.LOW : JobPriority.NORMAL;
    }
    
    public override void execute() {
        if (is_cancelled())
            return;
        
        indexer.mark_running(photo.get_photo_id().id);
        
        try {
            Dimensions dimensions = photo.get_dimensions();
            Spit.MediaAnalysis.MediaItem item = new Spit.MediaAnalysis.MediaItem(
                photo.get_file(), photo.get_photo_id().id, false, dimensions.width,
                dimensions.height, photo.get_title(), (int) photo.get_orientation(),
                false);
            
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
        } catch (Error err) {
            warning("Content-search embedding failed for %s: %s",
                photo.get_file().get_path(), err.message);
            embedding = null;
            model_id = null;
            failed = true;
        }
    }
}

}
