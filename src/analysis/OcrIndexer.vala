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
    private static OcrIndexer? instance = null;
    
    private Workers workers;
    private Gee.HashSet<int64?> queued = new Gee.HashSet<int64?>();
    private int pending = 0;
    
    private OcrIndexer() {
        workers = new Workers(1, false);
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
        
        foreach (LibraryPhoto photo in photos) {
            int64 id = photo.get_photo_id().id;
            if (queued.contains(id))
                continue;
            
            if (!force && !is_string_empty(photo.get_ocr_text()))
                continue;
            
            queued.add(id);
            pending++;
            
            workers.enqueue(new OcrJob(this, photo));
        }
    }
    
    internal void on_job_completed(BackgroundJob background_job) {
        OcrJob job = (OcrJob) background_job;
        
        queued.remove(job.photo.get_photo_id().id);
        pending--;
        
        if (!background_job.is_cancelled()) {
            // The completion callback runs in the GTK loop, which is also where the rest of
            // the application writes to the database.
            job.photo.set_ocr_text(job.text);
        }
        
        if (pending == 0)
            debug("OCR indexing finished");
    }
}

private class OcrJob : BackgroundJob {
    public LibraryPhoto photo;
    public string? text = null;
    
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
                dimensions.height, photo.get_title());
            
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
            }
            
            text = builder.len > 0 ? builder.str : null;
        } catch (Error err) {
            warning("OCR failed for %s: %s", photo.get_file().get_path(), err.message);
            text = null;
        }
    }
}

}
