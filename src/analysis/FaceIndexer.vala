/* Copyright 2026
 *
 * This software is licensed under the GNU Lesser General Public License
 * (version 2.1 or later).  See the COPYING file in this distribution.
 */

namespace Analysis {

public enum FaceStatus {
    NONE,
    QUEUED,
    RUNNING,
    DONE,
    EMPTY,
    FAILED
}

/**
 * Runs enabled FACES providers over library photos and stores the results.
 *
 * Like OcrIndexer, model inference happens on one worker thread but all SQLite
 * access is done from the GTK loop in the completion callback.  A photo is only
 * marked as scanned after a successful analysis, including photos with zero
 * faces, so a restart does not reprocess the whole library.
 */
public class FaceIndexer : Object {
    public signal void started(int total);
    public signal void progress(int completed, int total);
    public signal void finished(int total);
    public signal void paused_changed(bool paused);
    public signal void status_changed(int64 photo_id, FaceStatus status);
    public signal void changed();
    
    // Keep this in sync with the helper's model identifier.  The scan ledger is
    // per model because embeddings from different models are not comparable.
    public const string DEFAULT_MODEL_ID = "yunet-2023mar+sface-2021dec";
    
    private static FaceIndexer? instance = null;
    
    private Workers workers;
    private Gee.ArrayList<FaceQueueItem> pending = new Gee.ArrayList<FaceQueueItem>();
    private Gee.HashSet<int64?> queued = new Gee.HashSet<int64?>();
    private FaceJob? current_job = null;
    private Gee.HashMap<int64?, FaceStatus> statuses = new Gee.HashMap<int64?, FaceStatus>();
    private int batch_total = 0;
    private int batch_completed = 0;
    private bool active = false;
    private bool paused = false;
    private int generation = 0;
    
    private FaceIndexer() {
        // Face inference runs out of process in the helper.  One worker keeps
        // photo ordering predictable and leaves CPU for the UI.
        workers = new Workers(1, false);
    }
    
    public static FaceIndexer get_instance() {
        if (instance == null)
            instance = new FaceIndexer();
        
        return instance;
    }
    
    /**
     * Automatic indexing is enabled whenever a FACES provider is enabled.
     * Enabling the face analysis plugin is the user's opt-in.
     */
    public bool is_auto_enabled() {
        return (Analysis.get_capabilities()
            & Spit.MediaAnalysis.Capabilities.FACES) != 0;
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
    
    /**
     * Called by the import pipeline.  Automatic work is skipped when no FACES
     * provider is enabled.
     */
    public void index_imported_photos(Gee.Collection<LibraryPhoto> photos) {
        if (!is_auto_enabled())
            return;
        
        index_photos(photos, false, false, true);
    }
    
    /**
     * Queues every photo that has not been analysed by the current model.
     */
    public void scan_existing_library() {
        Gee.ArrayList<LibraryPhoto> photos = new Gee.ArrayList<LibraryPhoto>();
        foreach (DataObject object in LibraryPhoto.global.get_all()) {
            LibraryPhoto? photo = object as LibraryPhoto;
            if (photo != null)
                photos.add(photo);
        }
        
        // If the library has no face rows at all, earlier scans may have run
        // while the helper or models were unavailable (those zero-face scans
        // are otherwise skipped forever).  Treat that case as a full rescan.
        bool force = FaceDetectionTable.get_instance().count() == 0;
        index_photos(photos, force, false, false);
    }
    
    /**
     * Queues photos for face analysis.  Unless force is true, photos already
     * present in FaceScanTable for the current model are skipped.
     */
    public void index_photos(Gee.Collection<LibraryPhoto> photos, bool force = false,
        bool thorough = false, bool automatic = false) {
        if ((Analysis.get_capabilities()
            & Spit.MediaAnalysis.Capabilities.FACES) == 0) {
            debug("Face analysis requested but no FACES provider is enabled");
            return;
        }
        
        bool was_active = active;
        int added = 0;
        
        foreach (LibraryPhoto photo in photos) {
            int64 id = photo.get_photo_id().id;
            if (queued.contains(id))
                continue;
            
            if (!force && FaceScanTable.get_instance().is_scanned(photo.get_photo_id(),
                DEFAULT_MODEL_ID)) {
                continue;
            }
            
            pending.add(new FaceQueueItem(photo, thorough, automatic));
            queued.add(id);
            set_status(id, FaceStatus.QUEUED);
            added++;
        }
        
        if (added == 0)
            return;
        
        if (!was_active) {
            active = true;
            batch_total = 0;
            batch_completed = 0;
        }
        
        batch_total += added;
        
        if (!was_active)
            started(batch_total);
        else
            progress(batch_completed, batch_total);
        
        start_next();
    }
    
    public FaceStatus get_status(int64 photo_id) {
        return statuses.has_key(photo_id) ? statuses.get(photo_id) : FaceStatus.NONE;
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
            FaceQueueItem item = pending[ctr];
            if (item.photo.get_photo_id().id != photo_id)
                continue;
            
            pending.remove_at(ctr);
            queued.remove(photo_id);
            batch_total--;
            set_status(photo_id, FaceStatus.NONE);
            finish_if_idle();
            
            break;
        }
    }
    
    public void cancel_all() {
        foreach (FaceQueueItem item in pending) {
            int64 id = item.photo.get_photo_id().id;
            queued.remove(id);
            set_status(id, FaceStatus.NONE);
        }
        
        batch_total -= pending.size;
        pending.clear();
        
        if (current_job != null) {
            current_job.cancel();
        } else {
            paused = false;
            paused_changed(false);
            finish_if_idle();
        }
    }
    
    /**
     * Cancels any scan and removes every face and person row.  The next scan
     * starts from a clean state; in-flight results from before the deletion are
     * discarded by the generation check.
     */
    public void delete_all_face_data() {
        generation++;
        
        if (current_job != null)
            current_job.cancel();
        
        foreach (FaceQueueItem item in pending) {
            int64 id = item.photo.get_photo_id().id;
            queued.remove(id);
            set_status(id, FaceStatus.NONE);
        }
        
        pending.clear();
        current_job = null;
        active = false;
        paused = false;
        batch_total = 0;
        batch_completed = 0;
        
        try {
            FaceDetectionTable.get_instance().remove_all_face_data();
        } catch (DatabaseError err) {
            warning("Unable to delete face data: %s", err.message);
        }
        
        paused_changed(false);
        changed();
        finished(0);
    }
    
    private void start_next() {
        if (!active || current_job != null)
            return;
        
        if (pending.size == 0) {
            finish_if_idle();
            
            return;
        }
        
        if (paused)
            return;
        
        FaceQueueItem item = pending.remove_at(0);
        FaceJob job = new FaceJob(this, item.photo, item.thorough, item.automatic,
            generation);
        current_job = job;
        workers.enqueue(job);
    }
    
    internal void mark_running(int64 photo_id) {
        Idle.add(() => {
            if (queued.contains(photo_id))
                set_status(photo_id, FaceStatus.RUNNING);
            
            return false;
        });
    }
    
    internal void on_job_completed(BackgroundJob background_job) {
        FaceJob job = (FaceJob) background_job;
        int64 id = job.photo.get_photo_id().id;
        bool current_generation = job.generation == generation;
        
        if (current_job == job)
            current_job = null;
        
        queued.remove(id);
        
        if (!current_generation) {
            set_status(id, FaceStatus.NONE);
            
            return;
        }
        
        bool cancelled = background_job.is_cancelled();
        
        if (!cancelled && !job.failed) {
            try {
                FaceDetectionTable.get_instance().replace_auto_for_photo(
                    job.photo.get_photo_id(), job.faces);
                FaceScanTable.get_instance().mark_scanned(job.photo.get_photo_id(),
                    job.model_id);
                
                changed();
                
                if (job.faces.size == 0)
                    set_status(id, FaceStatus.EMPTY);
                else
                    set_status(id, FaceStatus.DONE);
            } catch (DatabaseError err) {
                warning("Unable to store faces for %s: %s",
                    job.photo.get_file().get_path(), err.message);
                set_status(id, FaceStatus.FAILED);
            }
        } else if (job.failed) {
            set_status(id, FaceStatus.FAILED);
        } else {
            set_status(id, FaceStatus.NONE);
        }
        
        batch_completed++;
        
        if (active)
            progress(batch_completed, batch_total);
        
        start_next();
    }
    
    internal void on_job_cancelled(BackgroundJob background_job) {
        FaceJob job = (FaceJob) background_job;
        int64 id = job.photo.get_photo_id().id;
        
        if (current_job == job)
            current_job = null;
        
        queued.remove(id);
        set_status(id, FaceStatus.NONE);
        
        if (job.generation != generation)
            return;
        
        batch_completed++;
        
        if (active)
            progress(batch_completed, batch_total);
        
        start_next();
    }
    
    private void finish_if_idle() {
        if (!active || current_job != null || pending.size > 0)
            return;
        
        active = false;
        paused = false;
        int total = batch_total;
        batch_total = 0;
        batch_completed = 0;
        paused_changed(false);
        finished(total);
        debug("Face analysis finished");
    }
    
    private void set_status(int64 photo_id, FaceStatus status) {
        statuses.set(photo_id, status);
        status_changed(photo_id, status);
    }
}

private class FaceQueueItem : Object {
    public LibraryPhoto photo;
    public bool thorough;
    public bool automatic;
    
    public FaceQueueItem(LibraryPhoto photo, bool thorough, bool automatic) {
        this.photo = photo;
        this.thorough = thorough;
        this.automatic = automatic;
    }
}

private class FaceJob : BackgroundJob {
    public LibraryPhoto photo;
    public Gee.ArrayList<FaceDetectionRow> faces = new Gee.ArrayList<FaceDetectionRow>();
    public string model_id = FaceIndexer.DEFAULT_MODEL_ID;
    public bool thorough;
    public bool automatic;
    public bool failed = false;
    public int generation;
    private FaceIndexer indexer;
    
    public FaceJob(FaceIndexer owner, LibraryPhoto photo, bool thorough, bool automatic,
        int generation) {
        base (owner, owner.on_job_completed, new Cancellable(), owner.on_job_cancelled);
        this.indexer = owner;
        this.photo = photo;
        this.thorough = thorough;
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
                thorough);
            
            Gee.Collection<Spit.MediaAnalysis.Result> results = analyze(item,
                Spit.MediaAnalysis.Capabilities.FACES, get_cancellable());
            
            foreach (Spit.MediaAnalysis.Result result in results) {
                if (result.kind != Spit.MediaAnalysis.ResultKind.FACE)
                    continue;
                if (!result.has_box() || result.embedding == null
                    || result.embedding.length == 0) {
                    continue;
                }
                
                if (result.model_id != null && result.model_id.strip() != "")
                    model_id = result.model_id.strip();
                
                FaceDetectionRow row = new FaceDetectionRow();
                row.photo_id = photo.get_photo_id().id;
                row.x = result.box_x;
                row.y = result.box_y;
                row.width = result.box_width;
                row.height = result.box_height;
                row.confidence = result.confidence;
                row.landmarks = result.landmarks ?? new double[0];
                row.embedding = result.embedding;
                row.state = FaceState.AUTO;
                row.model_id = model_id;
                faces.add(row);
            }
        } catch (Error err) {
            warning("Face analysis failed for %s: %s",
                photo.get_file().get_path(), err.message);
            faces.clear();
            failed = true;
        }
    }
}

}
