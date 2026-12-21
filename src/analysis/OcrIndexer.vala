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

public enum OcrStatus {
    NONE,
    QUEUED,
    RUNNING,
    DONE,
    EMPTY,
    FAILED
}

/**
 * Runs the single active OCR provider over library photos and stores the
 * recognized lines.
 *
 * Recognition happens on one worker thread, but every SQLite read and write is
 * performed from the GTK-loop completion callback.  A photo is only marked as
 * scanned after a successful analysis, including photos with no text, so an
 * empty result is not retried forever.
 *
 * Only one OCR engine may be active.  This class resolves exactly one
 * descriptor per batch instead of calling the "run every matching provider"
 * path, so a stale configuration or the two bundled OCR plugins can never
 * produce duplicate rows for one photo.
 */
public class OcrIndexer : Object {
    public signal void started(int total);
    public signal void progress(int completed, int total);
    public signal void finished(int total);
    public signal void paused_changed(bool paused);
    public signal void status_changed(int64 photo_id, OcrStatus status);
    public signal void changed();
    // Emitted after one photo's stored OCR rows changed, so visible panels
    // can refresh only when they are showing that photo.
    public signal void photo_changed(int64 photo_id);
    // Emitted after a whole-index wipe (all engines or one engine).
    public signal void index_reset();

    private static OcrIndexer? instance = null;

    private Workers workers;
    private Gee.ArrayList<OcrQueueItem> pending = new Gee.ArrayList<OcrQueueItem>();
    private Gee.HashSet<int64?> queued =
        new Gee.HashSet<int64?>(Int64Keys.hash, Int64Keys.equal);
    private OcrJob? current_job = null;
    private Gee.HashMap<int64?, OcrStatus> statuses =
        new Gee.HashMap<int64?, OcrStatus>(Int64Keys.hash, Int64Keys.equal);
    private int batch_total = 0;
    private int batch_completed = 0;
    private bool active = false;
    private bool paused = false;
    private bool import_paused = false;
    private GenerationTracker generations = new GenerationTracker();
    private Spit.MediaAnalysis.Descriptor? batch_descriptor = null;
    private string? batch_engine_key = null;

    private OcrIndexer() {
        // Recognition runs out of process.  One worker keeps photo ordering
        // predictable and leaves CPU for the UI.
        workers = new Workers(1, false);

        Plugins.Notifier.get_instance().pluggable_activation.connect(
            on_pluggable_activation);
    }

    ~OcrIndexer() {
        Plugins.Notifier.get_instance().pluggable_activation.disconnect(
            on_pluggable_activation);
    }

    public static OcrIndexer get_instance() {
        if (instance == null)
            instance = new OcrIndexer();

        return instance;
    }

    /**
     * Returns the one active OCR descriptor.  get_ocr_descriptors() is sorted,
     * so the choice is deterministic; more than one enabled provider is logged
     * because the host should have prevented it.
     */
    private Spit.MediaAnalysis.Descriptor? resolve_descriptor() {
        Spit.MediaAnalysis.Descriptor? descriptor = null;
        foreach (Spit.MediaAnalysis.Descriptor candidate in get_ocr_descriptors()) {
            if (descriptor == null) {
                descriptor = candidate;
            } else {
                warning("Multiple OCR providers are enabled; using %s and ignoring %s",
                    descriptor.get_id(), candidate.get_id());
            }
        }

        return descriptor;
    }

    private bool provider_is_current() {
        if (!active || batch_descriptor == null || batch_engine_key == null)
            return true;

        Spit.MediaAnalysis.Descriptor? descriptor = resolve_descriptor();
        if (descriptor == null)
            return false;

        return descriptor == batch_descriptor
            && Analysis.get_scan_key(descriptor) == batch_engine_key;
    }

    /**
     * Automatic indexing follows the plugin opt-in plus the provider's
     * auto_import setting.  Enabling the OCR plugin is the user's opt-in.
     */
    public bool is_auto_enabled() {
        if ((Analysis.get_capabilities() & Spit.MediaAnalysis.Capabilities.OCR) == 0)
            return false;

        Spit.MediaAnalysis.Descriptor? descriptor = resolve_descriptor();
        if (descriptor == null)
            return false;

        return Config.get_instance().get_plugin_bool("analysis", descriptor.get_id(),
            "auto_import", true);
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
    
    /**
     * Number of photos in the recorded batch statuses that ended in FAILED.
     */
    public int get_failed_count() {
        int count = 0;
        foreach (OcrStatus status in statuses.values) {
            if (status == OcrStatus.FAILED)
                count++;
        }
        
        return count;
    }

    public Spit.MediaAnalysis.Descriptor? get_batch_descriptor() {
        return batch_descriptor;
    }
    
    /**
     * Returns the one OCR provider the host would use right now, whether or
     * not a scan is running.  UI code uses this to show the active engine.
     */
    public Spit.MediaAnalysis.Descriptor? get_active_descriptor() {
        return resolve_descriptor();
    }

    public string? get_batch_engine_key() {
        return batch_engine_key;
    }
    
    /**
     * Returns the engine key search should read for the one active OCR
     * provider, whether or not a scan is currently running.  Returns null when
     * no OCR provider is enabled.
     */
    public string? get_active_engine_key() {
        Spit.MediaAnalysis.Descriptor? descriptor = resolve_descriptor();
        if (descriptor == null)
            return null;
        
        return get_scan_key(descriptor);
    }
    
    /**
     * Called by the import pipeline.  Automatic work is skipped when no OCR
     * provider is enabled or its auto_import setting is off.
     */
    public void index_imported_photos(Gee.Collection<LibraryPhoto> photos) {
        if (!is_auto_enabled())
            return;
        
        Gee.ArrayList<LibraryPhoto> ordered = new Gee.ArrayList<LibraryPhoto>();
        if (Config.get_instance().get_ocr_prefer_screenshots()) {
            // Screenshot-first is only an ordering preference; every imported
            // photo is still queued.
            foreach (LibraryPhoto photo in photos) {
                if (OcrNaming.is_screenshot(photo.get_title(), photo.get_name()))
                    ordered.add(photo);
            }
            foreach (LibraryPhoto photo in photos) {
                if (!OcrNaming.is_screenshot(photo.get_title(), photo.get_name()))
                    ordered.add(photo);
            }
        } else {
            foreach (LibraryPhoto photo in photos)
                ordered.add(photo);
        }
        
        index_photos(ordered, false, false, true);
    }

    /**
     * Queues every photo that has not been scanned for the active engine key.
     */
    public void scan_existing_library() {
        Gee.ArrayList<LibraryPhoto> photos = new Gee.ArrayList<LibraryPhoto>();
        foreach (DataObject object in LibraryPhoto.global.get_all()) {
            LibraryPhoto? photo = object as LibraryPhoto;
            if (photo != null && !Config.get_instance().is_file_blocked(photo.get_file()))
                photos.add(photo);
        }

        bool force = OcrScanTable.get_instance().count() == 0;
        index_photos(photos, force, false, false);
    }

    /**
     * Queues photos for OCR.  Unless force is true, photos already present in
     * OcrScanTable for the active engine key are skipped.
     */
    public void index_photos(Gee.Collection<LibraryPhoto> photos, bool force = false,
        bool thorough = false, bool automatic = false) {
        if ((Analysis.get_capabilities() & Spit.MediaAnalysis.Capabilities.OCR) == 0) {
            debug("OCR requested but no OCR provider is enabled");

            return;
        }

        Spit.MediaAnalysis.Descriptor? descriptor = resolve_descriptor();
        if (descriptor == null)
            return;

        string engine_key = Analysis.get_scan_key(descriptor);
        if (active && (batch_descriptor != descriptor || batch_engine_key != engine_key)) {
            debug("Active OCR provider changed; abandoning the previous batch");
            abort_batch(false);
        }

        bool was_active = active;
        int added = 0;

        foreach (LibraryPhoto photo in photos) {
            if (Config.get_instance().is_file_blocked(photo.get_file()))
                continue;
            int64 id = photo.get_photo_id().id;
            if (queued.contains(id))
                continue;

            if (!force && OcrScanTable.get_instance().is_scanned(photo.get_photo_id(),
                engine_key)) {
                continue;
            }

            pending.add(new OcrQueueItem(photo, thorough, automatic));
            queued.add(id);
            set_status(id, OcrStatus.QUEUED);
            added++;
        }

        if (added == 0)
            return;

        if (!was_active) {
            active = true;
            batch_total = 0;
            batch_completed = 0;
            batch_descriptor = descriptor;
            batch_engine_key = engine_key;
        }

        batch_total += added;

        if (!was_active)
            started(batch_total);
        else
            progress(batch_completed, batch_total);

        start_next();
    }

    public OcrStatus get_status(int64 photo_id) {
        return statuses.has_key(photo_id) ? statuses.get(photo_id) : OcrStatus.NONE;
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
            OcrQueueItem item = pending[ctr];
            if (item.photo.get_photo_id().id != photo_id)
                continue;

            pending.remove_at(ctr);
            queued.remove(photo_id);
            batch_total--;
            set_status(photo_id, OcrStatus.NONE);
            finish_if_idle();

            break;
        }
    }

    public void cancel_all() {
        foreach (OcrQueueItem item in pending) {
            int64 id = item.photo.get_photo_id().id;
            queued.remove(id);
            set_status(id, OcrStatus.NONE);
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
     * Cancels any scan and removes every OCR line and scan row.
     */
    public void delete_all_ocr_data() {
        generations.next();

        if (current_job != null) {
            int64 id = current_job.photo.get_photo_id().id;
            queued.remove(id);
            set_status(id, OcrStatus.NONE);
            current_job.cancel();
        }

        foreach (OcrQueueItem item in pending) {
            int64 id = item.photo.get_photo_id().id;
            queued.remove(id);
            set_status(id, OcrStatus.NONE);
        }

        pending.clear();
        current_job = null;
        active = false;
        paused = false;
        batch_total = 0;
        batch_completed = 0;
        batch_descriptor = null;
        batch_engine_key = null;

        try {
            OcrLineTable.get_instance().remove_all();
            OcrScanTable.get_instance().remove_all();
        } catch (DatabaseError err) {
            warning("Unable to delete OCR data: %s", err.message);
        }

        paused_changed(false);
        changed();
        index_reset();
        finished(0);
    }
    
    /**
     * Removes only the rows and scan ledger belonging to one engine key.  Used
     * by the per-engine delete control; other engines' data is untouched.
     */
    public void delete_engine_data(string engine_key) {
        if (active && batch_engine_key == engine_key)
            abort_batch(true);
        
        try {
            OcrLineTable.get_instance().remove_for_engine(engine_key);
            OcrScanTable.get_instance().remove_for_engine(engine_key);
        } catch (DatabaseError err) {
            warning("Unable to delete OCR data for %s: %s", engine_key, err.message);
        }
        
        changed();
        index_reset();
    }
    
    /**
     * Forces a full rescan of the library for the active engine.
     */
    public void rescan_active_engine() {
        if ((Analysis.get_capabilities() & Spit.MediaAnalysis.Capabilities.OCR) == 0)
            return;
        
        Gee.ArrayList<LibraryPhoto> photos = new Gee.ArrayList<LibraryPhoto>();
        foreach (DataObject object in LibraryPhoto.global.get_all()) {
            LibraryPhoto? photo = object as LibraryPhoto;
            if (photo != null && !Config.get_instance().is_file_blocked(photo.get_file()))
                photos.add(photo);
        }
        
        index_photos(photos, true, false, false);
    }

    private void abort_batch(bool notify_finished) {
        generations.next();

        OcrJob? job = current_job;
        current_job = null;

        foreach (OcrQueueItem item in pending) {
            int64 id = item.photo.get_photo_id().id;
            queued.remove(id);
            set_status(id, OcrStatus.NONE);
        }
        pending.clear();

        if (job != null) {
            int64 id = job.photo.get_photo_id().id;
            queued.remove(id);
            set_status(id, OcrStatus.NONE);
        }

        int total = batch_total;
        active = false;
        paused = false;
        batch_total = 0;
        batch_completed = 0;
        batch_descriptor = null;
        batch_engine_key = null;

        if (job != null)
            job.cancel();

        paused_changed(false);
        if (notify_finished)
            finished(total);
    }

    private void start_next() {
        if (!active || current_job != null)
            return;

        if (!provider_is_current()) {
            debug("Active OCR engine changed; cancelling the stale batch");
            abort_batch(true);

            return;
        }

        if (pending.size == 0) {
            finish_if_idle();

            return;
        }

        if (paused || import_paused)
            return;

        Spit.MediaAnalysis.Descriptor? descriptor = batch_descriptor;
        string? engine_key = batch_engine_key;
        if (descriptor == null || engine_key == null) {
            abort_batch(true);

            return;
        }

        OcrQueueItem item = pending.remove_at(0);
        OcrJob job = new OcrJob(this, item.photo, descriptor, engine_key, item.thorough,
            item.automatic, generations.current());
        current_job = job;
        workers.enqueue(job);
    }

    internal void mark_running(int64 photo_id, int job_generation) {
        Idle.add(() => {
            if (generations.owns(job_generation) && queued.contains(photo_id))
                set_status(photo_id, OcrStatus.RUNNING);

            return false;
        });
    }

    internal void on_job_completed(BackgroundJob background_job) {
        OcrJob job = (OcrJob) background_job;
        int64 id = job.photo.get_photo_id().id;

        if (current_job == job)
            current_job = null;

        if (!generations.owns(job.generation))
            return;

        queued.remove(id);

        bool cancelled = background_job.is_cancelled();

        if (OcrResultPolicy.should_store_result(cancelled, job.failed, job.supported)) {
            try {
                OcrLineTable.get_instance().replace_for_photo(job.photo.get_photo_id(),
                    job.provider_id, job.engine_key, job.lines);
                OcrScanTable.get_instance().mark_scanned(job.photo.get_photo_id(),
                    job.engine_key);

                photo_changed(job.photo.get_photo_id().id);
                changed();

                if (job.lines.size == 0)
                    set_status(id, OcrStatus.EMPTY);
                else
                    set_status(id, OcrStatus.DONE);
            } catch (DatabaseError err) {
                warning("Unable to store OCR data for photo %s: %s",
                    id.to_string(), err.message);
                set_status(id, OcrStatus.FAILED);
            }
        } else if (!cancelled && job.failed) {
            set_status(id, OcrStatus.FAILED);
        } else {
            set_status(id, OcrStatus.NONE);
        }

        batch_completed++;

        if (active)
            progress(batch_completed, batch_total);

        start_next();
    }

    internal void on_job_cancelled(BackgroundJob background_job) {
        OcrJob job = (OcrJob) background_job;
        int64 id = job.photo.get_photo_id().id;

        if (current_job == job)
            current_job = null;

        if (!generations.owns(job.generation))
            return;

        queued.remove(id);
        set_status(id, OcrStatus.NONE);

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
        batch_descriptor = null;
        batch_engine_key = null;
        paused_changed(false);
        finished(total);
        debug("OCR indexing finished");
    }

    private void set_status(int64 photo_id, OcrStatus status) {
        statuses.set(photo_id, status);
        status_changed(photo_id, status);
    }

    private void on_pluggable_activation(Spit.Pluggable pluggable, bool enabled) {
        if (!active)
            return;

        if (!provider_is_current()) {
            debug("OCR plugin activation changed; cancelling the stale batch");
            abort_batch(true);
        }
    }
}

private class OcrQueueItem : Object {
    public LibraryPhoto photo;
    public bool thorough;
    public bool automatic;

    public OcrQueueItem(LibraryPhoto photo, bool thorough, bool automatic) {
        this.photo = photo;
        this.thorough = thorough;
        this.automatic = automatic;
    }
}

private class OcrJob : BackgroundJob {
    public LibraryPhoto photo;
    public Spit.MediaAnalysis.Descriptor descriptor;
    public string provider_id;
    public string engine_key;
    public Gee.ArrayList<OcrLineRow> lines = new Gee.ArrayList<OcrLineRow>();
    public bool thorough;
    public bool automatic;
    public bool failed = false;
    public bool supported = false;
    public int generation;
    private OcrIndexer indexer;

    public OcrJob(OcrIndexer owner, LibraryPhoto photo,
        Spit.MediaAnalysis.Descriptor descriptor, string engine_key, bool thorough,
        bool automatic, int generation) {
        base (owner, owner.on_job_completed, new Cancellable(), owner.on_job_cancelled);
        this.indexer = owner;
        this.photo = photo;
        this.descriptor = descriptor;
        this.provider_id = descriptor.get_id();
        this.engine_key = engine_key;
        this.thorough = thorough;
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

        indexer.mark_running(photo.get_photo_id().id, generation);

        Dimensions dimensions = photo.get_dimensions();
        Spit.MediaAnalysis.MediaItem item = new Spit.MediaAnalysis.MediaItem(
            photo.get_file(), photo.get_photo_id().id, false, dimensions.width,
            dimensions.height, photo.get_title(), (int) photo.get_orientation(),
            thorough);

        if (!descriptor.supports(item))
            return;

        supported = true;

        Gee.Collection<Spit.MediaAnalysis.Result> results;
        try {
            results = analyze_with_checked(descriptor, item, get_cancellable());
        } catch (Error err) {
            if (!is_cancelled()) {
                failed = true;
                warning("Media analysis provider %s failed on photo %s: %s",
                    descriptor.get_id(), photo.get_photo_id().id.to_string(), err.message);
            }

            return;
        }

        if (is_cancelled())
            return;

        int fallback_line = 0;
        int fallback_paragraph = 0;

        foreach (Spit.MediaAnalysis.Result result in results) {
            if (result.kind != Spit.MediaAnalysis.ResultKind.TEXT)
                continue;

            if (is_string_empty(result.value))
                continue;

            OcrLineRow line = new OcrLineRow();
            line.provider_id = provider_id;
            line.engine_key = engine_key;
            line.text = result.value;
            line.x = result.box_x;
            line.y = result.box_y;
            line.width = result.box_width;
            line.height = result.box_height;
            line.confidence = result.confidence;
            line.language = result.language;

            if (result.block_index >= 0 && result.paragraph_index >= 0
                && result.line_index >= 0) {
                line.block_index = result.block_index;
                line.paragraph_index = result.paragraph_index;
                line.line_index = result.line_index;
            } else {
                line.block_index = 0;
                line.paragraph_index = fallback_paragraph;
                line.line_index = fallback_line;

                if (result.has_box() && result.box_y > 0.0 && result.box_height > 0.0) {
                    OcrLineRow? previous = (lines.size > 0)
                        ? lines[lines.size - 1] : null;
                    if (previous != null
                        && result.box_y > previous.y + previous.height
                            + previous.height * 0.6) {
                        fallback_paragraph++;
                        fallback_line = 0;
                    }
                }

                fallback_line++;
            }

            lines.add(line);
        }
    }
}

}
