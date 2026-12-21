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

private class PhotoScanTask : Object {
    public PhotoID photo_id;
    public string filepath;

    public PhotoScanTask(PhotoID photo_id, string filepath) {
        this.photo_id = photo_id;
        this.filepath = filepath;
    }
}

private class PhotoScanState<Update> : Object {
    public GLib.Mutex mutex = new GLib.Mutex();
    public GLib.Cond cond = new GLib.Cond();
    public bool cancelled = false;
    public bool worker_finished = false;
    public bool dispatch_scheduled = false;
    public Gee.ArrayList<Update> queue = new Gee.ArrayList<Update>();
}

/**
 * Shared one-shot background metadata scan.  Subclasses decide which rows to
 * fetch, how metadata is extracted on the worker, and how batched updates are
 * persisted on the low-priority GTK idle loop.  The worker throttles itself
 * when the pending queue is full.
 */
public abstract class PhotoScanIndexer<Update> : Object {
    private const int WRITE_BATCH_SIZE = 64;
    private const int MAX_QUEUED_UPDATES = 256;

    private PhotoScanState<Update>? active_scan = null;
    private int remaining = 0;

    public signal void changed();
    public signal void finished();

    protected abstract Gee.ArrayList<PhotoRow?> fetch_rows();
    protected abstract Update make_skipped_update(PhotoRow row);
    protected abstract Update extract_update(PhotoID photo_id, string filepath);
    protected abstract bool apply_updates(Update[] updates);
    protected virtual void on_batch_applied(Update[] batch) {
    }
    protected abstract string skip_warning(int count);
    protected abstract string thread_name();
    protected abstract string scan_label();

    public bool is_running() {
        return active_scan != null;
    }

    public int get_remaining() {
        return remaining;
    }

    public void start() {
        if (active_scan != null)
            return;

        Gee.ArrayList<PhotoRow?> rows = fetch_rows();
        if (rows.size == 0) {
            remaining = 0;
            return;
        }

        Gee.ArrayList<PhotoScanTask> tasks = new Gee.ArrayList<PhotoScanTask>();
        Gee.ArrayList<Update> skipped = new Gee.ArrayList<Update>();
        Config config = Config.get_instance();
        foreach (PhotoRow? row in rows) {
            if (row == null)
                continue;

            string path = row.master.filepath ?? "";
            bool skip = row.master.file_format == PhotoFileFormat.RAW
                || LibraryPhoto.is_trashed_flags(row.flags)
                || LibraryPhoto.is_offline_flags(row.flags)
                || is_string_empty(path)
                || config.is_file_blocked(File.new_for_path(path));

            if (skip) {
                skipped.add(make_skipped_update(row));
                continue;
            }

            tasks.add(new PhotoScanTask(row.photo_id, path));
        }

        if (skipped.size > 0 && !apply_updates(skipped.to_array()))
            warning("%s", skip_warning(skipped.size));

        remaining = tasks.size;
        if (tasks.size == 0)
            return;

        PhotoScanState<Update> scan = new PhotoScanState<Update>();
        active_scan = scan;
        PhotoScanTask[] task_array = tasks.to_array();
        int total = task_array.length;

        new Thread<void*>(thread_name(), () => {
            scan_worker(scan, task_array);
            return null;
        });

        debug("%s started for %d photos", scan_label(), total);
    }

    /**
     * Stops the active scan.  In-flight results and queued idle callbacks are
     * discarded; the worker wakes if it was throttled and exits on its own.
     */
    public void stop() {
        PhotoScanState<Update>? scan = active_scan;
        active_scan = null;
        remaining = 0;
        if (scan == null)
            return;

        scan.mutex.lock();
        scan.cancelled = true;
        scan.queue.clear();
        scan.dispatch_scheduled = false;
        scan.cond.broadcast();
        scan.mutex.unlock();
    }

    private void scan_worker(PhotoScanState<Update> scan, PhotoScanTask[] tasks) {
        for (int i = 0; i < tasks.length; i++) {
            if (is_cancelled(scan)) {
                finish_scan(scan);
                return;
            }

            PhotoScanTask task = tasks[i];
            Update update = extract_update(task.photo_id, task.filepath);

            if (is_cancelled(scan)) {
                finish_scan(scan);
                return;
            }

            enqueue_update(scan, update);
        }

        finish_scan(scan);
    }

    private bool is_cancelled(PhotoScanState<Update> scan) {
        scan.mutex.lock();
        bool cancelled = scan.cancelled;
        scan.mutex.unlock();

        return cancelled;
    }

    private void enqueue_update(PhotoScanState<Update> scan, Update update) {
        bool schedule = false;
        scan.mutex.lock();
        while (!scan.cancelled && scan.queue.size >= MAX_QUEUED_UPDATES)
            scan.cond.wait(scan.mutex);
        if (!scan.cancelled) {
            scan.queue.add(update);
            if (!scan.dispatch_scheduled) {
                scan.dispatch_scheduled = true;
                schedule = true;
            }
        }
        scan.mutex.unlock();

        if (schedule)
            Idle.add_full(Priority.LOW, () => on_flush_batch(scan));
    }

    private void finish_scan(PhotoScanState<Update> scan) {
        bool schedule = false;
        scan.mutex.lock();
        scan.worker_finished = true;
        if (!scan.cancelled && !scan.dispatch_scheduled) {
            scan.dispatch_scheduled = true;
            schedule = true;
        }
        scan.cond.broadcast();
        scan.mutex.unlock();

        if (schedule)
            Idle.add_full(Priority.LOW, () => on_flush_batch(scan));
    }

    private bool on_flush_batch(PhotoScanState<Update> scan) {
        // Runs on the GTK loop.
        if (active_scan != scan)
            return false;

        Update[] batch = new Update[0];
        bool schedule_next = false;
        bool done = false;
        scan.mutex.lock();
        if (scan.cancelled) {
            scan.mutex.unlock();
            return false;
        }

        scan.dispatch_scheduled = false;
        int take = int.min(scan.queue.size, WRITE_BATCH_SIZE);
        for (int i = 0; i < take; i++)
            batch += scan.queue.get(i);
        for (int i = 0; i < take; i++)
            scan.queue.remove_at(0);

        if (scan.queue.size > 0) {
            scan.dispatch_scheduled = true;
            schedule_next = true;
        }
        done = scan.worker_finished && scan.queue.size == 0;
        scan.cond.broadcast();
        scan.mutex.unlock();

        if (batch.length > 0) {
            bool stored = apply_updates(batch);
            if (stored)
                on_batch_applied(batch);
            remaining = int.max(0, remaining - batch.length);
            changed();
        }

        if (done) {
            active_scan = null;
            remaining = 0;
            finished();
        } else if (schedule_next) {
            Idle.add_full(Priority.LOW, () => on_flush_batch(scan));
        }

        return false;
    }
}
