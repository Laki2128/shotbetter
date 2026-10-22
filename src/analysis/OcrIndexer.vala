/* Copyright 2026
 *
 * This software is licensed under the GNU Lesser General Public License
 * (version 2.1 or later).  See the COPYING file in this distribution.
 */

namespace Analysis {

/**
 * Runs the enabled OCR providers over library photos and stores the result.
 *
 * Analysis itself is provider-agnostic.  This class supplies the missing host
 * half of the OCR feature: it builds MediaItems, runs the plugins on a single
 * worker thread, and writes the text back from the GTK loop so the single
 * SQLite connection is never touched by a worker.
 */
public enum OcrStatus {
    NONE,
    QUEUED,
    RUNNING,
    DONE,
    EMPTY,
    FAILED
}

public class OcrIndexer : Object {
    public signal void started(int total);
    public signal void progress(int completed, int total);
    public signal void finished(int total);
    public signal void status_changed(int64 photo_id, OcrStatus status);
    
    private const string OCR_PLUGIN_ID = "org.laki.shotbetter.ocr.tesseract";
    private const string AUTO_IMPORT_KEY = "auto_import";
    
    private static OcrIndexer? instance = null;
    
    private Workers workers;
    private Gee.HashSet<int64?> queued = new Gee.HashSet<int64?>();
    private Gee.HashMap<int64?, OcrJob> jobs = new Gee.HashMap<int64?, OcrJob>();
    private Gee.HashMap<int64?, OcrStatus> statuses = new Gee.HashMap<int64?, OcrStatus>();
    private int pending = 0;
    private int batch_total = 0;
    private int batch_completed = 0;
    private bool active = false;
    
    private OcrIndexer() {
        // Tesseract runs out of process.  A small bounded pool keeps manual batches moving
        // without making the UI sluggish; automatic jobs are queued at low priority.
        int threads = Workers.thread_per_cpu_minus_one().clamp(1, 2);
        workers = new Workers(threads, false);
    }
    
    public static OcrIndexer get_instance() {
        if (instance == null)
            instance = new OcrIndexer();
        
        return instance;
    }
    
    /**
     * Returns true when the user opted into automatic OCR on import via the plugin settings.
     */
    public bool is_auto_enabled() {
        return Config.get_instance().get_plugin_bool("analysis", OCR_PLUGIN_ID,
            AUTO_IMPORT_KEY, false);
    }
    
    /**
     * Called by the import pipeline.  Automatic OCR is opt-in and runs at low priority.
     */
    public void index_imported_photos(Gee.Collection<LibraryPhoto> photos) {
        if (!is_auto_enabled())
            return;
        
        index_photos(photos, false, false, true);
    }
    
    /**
     * Queues OCR for the supplied photos.  Photos already queued or running are skipped.
     * Unless force is true, photos whose ocr_text is already populated are skipped as well.
     * thorough requests alternate recognition passes from the provider; automatic work uses
     * a single fast pass.
     */
    public void index_photos(Gee.Collection<LibraryPhoto> photos, bool force = false,
        bool thorough = false, bool automatic = false) {
        if ((get_capabilities() & Spit.MediaAnalysis.Capabilities.OCR) == 0) {
            debug("OCR requested but no OCR analyzer is enabled");
            return;
        }
        
        bool was_active = active;
        int added = 0;
        
        foreach (LibraryPhoto photo in photos) {
            int64 id = photo.get_photo_id().id;
            if (queued.contains(id))
                continue;
            
            if (!force && !is_string_empty(photo.get_ocr_text()))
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
            OcrJob job = new OcrJob(this, photo, thorough, automatic);
            jobs.set(id, job);
            set_status(id, OcrStatus.QUEUED);
            workers.enqueue(job);
        }
        
        if (added > 0) {
            if (!was_active)
                started(batch_total);
            else
                progress(batch_completed, batch_total);
        }
    }
    
    public OcrStatus get_status(int64 photo_id) {
        return statuses.has_key(photo_id) ? statuses.get(photo_id) : OcrStatus.NONE;
    }
    
    public void cancel_photo(int64 photo_id) {
        OcrJob? job = jobs.get(photo_id);
        if (job != null)
            job.cancel();
    }
    
    public void cancel_all() {
        Gee.ArrayList<int64?> ids = new Gee.ArrayList<int64?>();
        foreach (int64? id in jobs.keys)
            ids.add(id);
        
        foreach (int64? id in ids) {
            OcrJob? job = jobs.get(id);
            if (job != null)
                job.cancel();
        }
    }
    
    internal void mark_running(int64 photo_id) {
        Idle.add(() => {
            if (queued.contains(photo_id)) {
                set_status(photo_id, OcrStatus.RUNNING);
            }
            
            return false;
        });
    }
    
    internal void on_job_completed(BackgroundJob background_job) {
        OcrJob job = (OcrJob) background_job;
        int64 id = job.photo.get_photo_id().id;
        
        jobs.unset(id);
        queued.remove(id);
        pending--;
        batch_completed++;
        
        if (!background_job.is_cancelled()) {
            // The completion callback runs in the GTK loop, which is also where the rest of
            // the application writes to the database.
            try {
                OcrLineTable.get_instance().replace_for_photo(job.photo.get_photo_id(),
                    job.lines);
            } catch (DatabaseError err) {
                warning("Unable to store OCR lines for %s: %s",
                    job.photo.get_file().get_path(), err.message);
            }
            
            job.photo.set_ocr_text(job.text);
            
            if (job.failed)
                set_status(id, OcrStatus.FAILED);
            else if (job.text == null)
                set_status(id, OcrStatus.EMPTY);
            else
                set_status(id, OcrStatus.DONE);
        } else {
            set_status(id, OcrStatus.NONE);
        }
        
        finish_batch_step();
    }
    
    internal void on_job_cancelled(BackgroundJob background_job) {
        OcrJob job = (OcrJob) background_job;
        int64 id = job.photo.get_photo_id().id;
        
        jobs.unset(id);
        queued.remove(id);
        pending--;
        batch_completed++;
        set_status(id, OcrStatus.NONE);
        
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
            debug("OCR indexing finished");
        }
    }
    
    private void set_status(int64 photo_id, OcrStatus status) {
        statuses.set(photo_id, status);
        status_changed(photo_id, status);
    }
}

private class OcrJob : BackgroundJob {
    public LibraryPhoto photo;
    public string? text = null;
    public Gee.ArrayList<OcrLineRow> lines = new Gee.ArrayList<OcrLineRow>();
    public bool thorough;
    public bool automatic;
    public bool failed = false;
    private OcrIndexer indexer;
    
    public OcrJob(OcrIndexer owner, LibraryPhoto photo, bool thorough, bool automatic) {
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
                Spit.MediaAnalysis.Capabilities.OCR, get_cancellable());
            
            StringBuilder builder = new StringBuilder();
            foreach (Spit.MediaAnalysis.Result result in results) {
                if (result.kind != Spit.MediaAnalysis.ResultKind.TEXT)
                    continue;
                
                if (is_string_empty(result.value))
                    continue;
                
                if (builder.len > 0)
                    builder.append_c('\n');
                builder.append(result.value);
                
                if (result.has_box()) {
                    OcrLineRow line = new OcrLineRow();
                    line.line_number = lines.size;
                    line.text = result.value;
                    line.x = result.box_x;
                    line.y = result.box_y;
                    line.width = result.box_width;
                    line.height = result.box_height;
                    line.confidence = result.confidence;
                    line.language = result.language;
                    lines.add(line);
                }
            }
            
            text = builder.len > 0 ? builder.str : null;
        } catch (Error err) {
            warning("OCR failed for %s: %s", photo.get_file().get_path(), err.message);
            text = null;
            lines.clear();
            failed = true;
        }
    }
}

}
