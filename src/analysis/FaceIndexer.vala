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
 * Runs enabled FACES providers over library photos, stores the detections and
 * updates the person clusters.
 *
 * Like OcrIndexer, model inference happens on a worker thread but all SQLite
 * access is done from the GTK loop in the completion callback.
 */
public class FaceIndexer : Object {
    public signal void started(int total);
    public signal void progress(int completed, int total);
    public signal void finished(int total);
    public signal void status_changed(int64 photo_id, FaceStatus status);
    public signal void changed();
    
    private const string FACE_PLUGIN_ID = "org.laki.shotbetter.face-detection.detector";
    private const string AUTO_IMPORT_KEY = "auto_import";
    private const string CLUSTER_THRESHOLD_KEY = "cluster_threshold";
    
    private static FaceIndexer? instance = null;
    
    private Workers workers;
    private Gee.HashSet<int64?> queued = new Gee.HashSet<int64?>();
    private Gee.HashMap<int64?, FaceJob> jobs = new Gee.HashMap<int64?, FaceJob>();
    private Gee.HashMap<int64?, FaceStatus> statuses = new Gee.HashMap<int64?, FaceStatus>();
    private int pending = 0;
    private int batch_total = 0;
    private int batch_completed = 0;
    private bool active = false;
    
    private FaceIndexer() {
        workers = new Workers(1, false);
    }
    
    public static FaceIndexer get_instance() {
        if (instance == null)
            instance = new FaceIndexer();
        
        return instance;
    }
    
    public bool is_auto_enabled() {
        return Config.get_instance().get_plugin_bool("analysis", FACE_PLUGIN_ID,
            AUTO_IMPORT_KEY, false);
    }
    
    public double get_cluster_threshold() {
        return Config.get_instance().get_plugin_double("analysis", FACE_PLUGIN_ID,
            CLUSTER_THRESHOLD_KEY, 0.45);
    }
    
    public void index_imported_photos(Gee.Collection<LibraryPhoto> photos) {
        if (!is_auto_enabled())
            return;
        
        index_photos(photos, false, false, true);
    }
    
    public void index_photos(Gee.Collection<LibraryPhoto> photos, bool force = false,
        bool thorough = false, bool automatic = false) {
        if ((get_capabilities() & Spit.MediaAnalysis.Capabilities.FACES) == 0) {
            debug("Face recognition requested but no face analyzer is enabled");
            return;
        }
        
        bool was_active = active;
        int added = 0;
        
        foreach (LibraryPhoto photo in photos) {
            int64 id = photo.get_photo_id().id;
            if (queued.contains(id))
                continue;
            
            if (!force && FaceTable.get_instance().get_for_photo(photo.get_photo_id()).size > 0)
                continue;
            
            queued.add(id);
            pending++;
            added++;
            
            if (!was_active && !active) {
                active = true;
                batch_total = 0;
                batch_completed = 0;
            }
            
            batch_total++;
            FaceJob job = new FaceJob(this, photo, thorough, automatic);
            jobs.set(id, job);
            set_status(id, FaceStatus.QUEUED);
            workers.enqueue(job);
        }
        
        if (added > 0) {
            if (!was_active)
                started(batch_total);
            else
                progress(batch_completed, batch_total);
        }
    }
    
    public FaceStatus get_status(int64 photo_id) {
        return statuses.has_key(photo_id) ? statuses.get(photo_id) : FaceStatus.NONE;
    }
    
    public void cancel_photo(int64 photo_id) {
        FaceJob? job = jobs.get(photo_id);
        if (job != null)
            job.cancel();
    }
    
    public void cancel_all() {
        Gee.ArrayList<int64?> ids = new Gee.ArrayList<int64?>();
        foreach (int64? id in jobs.keys)
            ids.add(id);
        
        foreach (int64? id in ids) {
            FaceJob? job = jobs.get(id);
            if (job != null)
                job.cancel();
        }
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
        
        jobs.unset(id);
        queued.remove(id);
        pending--;
        batch_completed++;
        
        if (!background_job.is_cancelled()) {
            try {
                int64[] face_ids =
                    FaceTable.get_instance().replace_for_photo(job.photo.get_photo_id(),
                        job.faces);
                
                double threshold = get_cluster_threshold();
                for (int ctr = 0; ctr < job.faces.size && ctr < face_ids.length; ctr++) {
                    PersonTable.get_instance().assign_face(face_ids[ctr],
                        job.faces[ctr].embedding, threshold);
                }
                
                changed();
                
                if (job.failed)
                    set_status(id, FaceStatus.FAILED);
                else if (job.faces.size == 0)
                    set_status(id, FaceStatus.EMPTY);
                else
                    set_status(id, FaceStatus.DONE);
            } catch (DatabaseError err) {
                warning("Unable to store faces for %s: %s",
                    job.photo.get_file().get_path(), err.message);
                set_status(id, FaceStatus.FAILED);
            }
        } else {
            set_status(id, FaceStatus.NONE);
        }
        
        finish_batch_step();
    }
    
    internal void on_job_cancelled(BackgroundJob background_job) {
        FaceJob job = (FaceJob) background_job;
        int64 id = job.photo.get_photo_id().id;
        
        jobs.unset(id);
        queued.remove(id);
        pending--;
        batch_completed++;
        set_status(id, FaceStatus.NONE);
        
        finish_batch_step();
    }
    
    private void finish_batch_step() {
        if (active)
            progress(batch_completed, batch_total);
        
        if (pending == 0) {
            active = false;
            int total = batch_total;
            batch_total = 0;
            batch_completed = 0;
            finished(total);
            debug("Face indexing finished");
        }
    }
    
    private void set_status(int64 photo_id, FaceStatus status) {
        statuses.set(photo_id, status);
        status_changed(photo_id, status);
    }
}

private class FaceJob : BackgroundJob {
    public LibraryPhoto photo;
    public Gee.ArrayList<FaceRow> faces = new Gee.ArrayList<FaceRow>();
    public bool thorough;
    public bool automatic;
    public bool failed = false;
    private FaceIndexer indexer;
    
    public FaceJob(FaceIndexer owner, LibraryPhoto photo, bool thorough, bool automatic) {
        base (owner, owner.on_job_completed, new Cancellable(), owner.on_job_cancelled);
        this.indexer = owner;
        this.photo = photo;
        this.thorough = thorough;
        this.automatic = automatic;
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
            
            int index = 0;
            foreach (Spit.MediaAnalysis.Result result in results) {
                if (result.kind != Spit.MediaAnalysis.ResultKind.FACE)
                    continue;
                if (!result.has_box() || result.embedding == null
                    || result.embedding.length == 0)
                    continue;
                
                FaceRow row = new FaceRow();
                row.photo_id = photo.get_photo_id().id;
                row.face_index = index++;
                row.x = result.box_x;
                row.y = result.box_y;
                row.width = result.box_width;
                row.height = result.box_height;
                row.confidence = result.confidence;
                row.embedding = result.embedding;
                row.model_id = result.provider_id ?? "face";
                faces.add(row);
            }
        } catch (Error err) {
            warning("Face recognition failed for %s: %s",
                photo.get_file().get_path(), err.message);
            faces.clear();
            failed = true;
        }
    }
}

}
