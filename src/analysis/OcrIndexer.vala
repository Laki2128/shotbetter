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
public class OcrIndexer : Object {
    public signal void started(int total);
    public signal void progress(int completed, int total);
    public signal void finished(int total);
    
    private static OcrIndexer? instance = null;
    
    private Workers workers;
    private Gee.HashSet<int64?> queued = new Gee.HashSet<int64?>();
    private int pending = 0;
    private int batch_total = 0;
    private int batch_completed = 0;
    private bool active = false;
    
    private OcrIndexer() {
        // Tesseract runs out of process, so a small bounded pool gives a useful speed-up
        // without loading the machine to the point where the UI becomes sluggish.
        int threads = Workers.thread_per_cpu_minus_one().clamp(1, 3);
        workers = new Workers(threads, false);
    }
    
    public static OcrIndexer get_instance() {
        if (instance == null)
            instance = new OcrIndexer();
        
        return instance;
    }
    
    /**
     * Queues OCR for the supplied photos.  Photos already in the queue are skipped.  Unless
     * force is true, photos whose ocr_text is already populated are skipped as well.
     */
    public void index_photos(Gee.Collection<LibraryPhoto> photos, bool force = false) {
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
            workers.enqueue(new OcrJob(this, photo));
        }
        
        if (added > 0) {
            if (!was_active)
                started(batch_total);
            else
                progress(batch_completed, batch_total);
        }
    }
    
    internal void on_job_completed(BackgroundJob background_job) {
        OcrJob job = (OcrJob) background_job;
        
        queued.remove(job.photo.get_photo_id().id);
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
        }
        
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
}

private class OcrJob : BackgroundJob {
    public LibraryPhoto photo;
    public string? text = null;
    public Gee.ArrayList<OcrLineRow> lines = new Gee.ArrayList<OcrLineRow>();
    
    public OcrJob(OcrIndexer owner, LibraryPhoto photo) {
        base (owner, owner.on_job_completed, null, null);
        this.photo = photo;
    }
    
    public override void execute() {
        if (is_cancelled())
            return;
        
        try {
            Dimensions dimensions = photo.get_dimensions();
            Spit.MediaAnalysis.MediaItem item = new Spit.MediaAnalysis.MediaItem(
                photo.get_file(), photo.get_photo_id().id, false, dimensions.width,
                dimensions.height, photo.get_title(), (int) photo.get_orientation());
            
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
        }
    }
}

}
