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

private class CameraScanTask : Object {
    public PhotoID photo_id;
    public string filepath;

    public CameraScanTask(PhotoID photo_id, string filepath) {
        this.photo_id = photo_id;
        this.filepath = filepath;
    }
}

private class CameraScanState : Object {
    public GLib.Mutex mutex = new GLib.Mutex();
    public GLib.Cond cond = new GLib.Cond();
    public bool cancelled = false;
    public bool worker_finished = false;
    public bool dispatch_scheduled = false;
    public Gee.ArrayList<CameraUpdate> queue = new Gee.ArrayList<CameraUpdate>();
}

/**
 * One-shot background scan for photos whose EXIF camera make/model has not been
 * indexed yet.  Metadata is read on a worker; catalogue writes are coalesced
 * into small transactions on the low-priority GTK idle loop.  The worker
 * throttles itself when the pending queue is full.
 */
public class CameraIndexer : Object {
    private const int WRITE_BATCH_SIZE = 64;
    private const int MAX_QUEUED_UPDATES = 256;

    private static CameraIndexer? instance = null;

    private CameraScanState? active_scan = null;
    private int remaining = 0;

    public signal void changed();
    public signal void finished();

    private CameraIndexer() {
    }

    public static CameraIndexer get_instance() {
        if (instance == null)
            instance = new CameraIndexer();

        return instance;
    }

    public bool is_running() {
        return active_scan != null;
    }

    public int get_remaining() {
        return remaining;
    }

    public void start() {
        if (active_scan != null)
            return;

        Gee.ArrayList<PhotoRow?> rows = PhotoTable.get_instance().get_unscanned_cameras();
        if (rows.size == 0) {
            remaining = 0;
            return;
        }

        Gee.ArrayList<CameraScanTask> tasks = new Gee.ArrayList<CameraScanTask>();
        Gee.ArrayList<CameraUpdate> skipped = new Gee.ArrayList<CameraUpdate>();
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
                skipped.add(new CameraUpdate(row.photo_id, null, null, null));
                continue;
            }

            tasks.add(new CameraScanTask(row.photo_id, path));
        }

        if (skipped.size > 0
            && !PhotoTable.get_instance().set_cameras(skipped.to_array()))
            warning("Unable to mark %d skipped photos as camera-scanned", skipped.size);

        remaining = tasks.size;
        if (tasks.size == 0)
            return;

        CameraScanState scan = new CameraScanState();
        active_scan = scan;
        CameraScanTask[] task_array = tasks.to_array();
        int total = task_array.length;

        new Thread<void*>("shotbetter-camera-scan", () => {
            scan_worker(scan, task_array);
            return null;
        });

        debug("Camera scan started for %d photos", total);
    }

    public void stop() {
        CameraScanState? scan = active_scan;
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

    private void scan_worker(CameraScanState scan, CameraScanTask[] tasks) {
        for (int i = 0; i < tasks.length; i++) {
            if (is_cancelled(scan)) {
                finish_scan(scan);
                return;
            }

            CameraScanTask task = tasks[i];
            string? camera_make = null;
            string? camera_model = null;
            string? camera_key = null;

            try {
                File file = File.new_for_path(task.filepath);
                PhotoFileInterrogator interrogator = new PhotoFileInterrogator(
                    file, PhotoFileSniffer.Options.NO_MD5);
                interrogator.interrogate();
                DetectedPhotoInformation? detected =
                    interrogator.get_detected_photo_information();
                if (detected != null && detected.metadata != null) {
                    camera_make = detected.metadata.get_camera_make();
                    camera_model = detected.metadata.get_camera_model();
                    camera_key = CameraInfo.get_key(camera_make, camera_model);
                }
            } catch (Error err) {
                // Unreadable files are marked scanned with no camera so a later
                // menu visit does not retry them forever.  A reimport refills
                // the camera fields.
                camera_key = null;
            }

            if (camera_key == null) {
                camera_make = null;
                camera_model = null;
            }

            if (is_cancelled(scan)) {
                finish_scan(scan);
                return;
            }

            enqueue_update(scan, new CameraUpdate(task.photo_id, camera_make,
                camera_model, camera_key));
        }

        finish_scan(scan);
    }

    private bool is_cancelled(CameraScanState scan) {
        scan.mutex.lock();
        bool cancelled = scan.cancelled;
        scan.mutex.unlock();

        return cancelled;
    }

    private void enqueue_update(CameraScanState scan, CameraUpdate update) {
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

    private void finish_scan(CameraScanState scan) {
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

    private bool on_flush_batch(CameraScanState scan) {
        // Runs on the GTK loop.
        if (active_scan != scan)
            return false;

        CameraUpdate[] batch = new CameraUpdate[0];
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
            bool stored = PhotoTable.get_instance().set_cameras(batch);
            if (stored) {
                // Refresh the in-memory rows too, otherwise an open camera
                // filter would keep seeing the pre-index null key.
                foreach (CameraUpdate update in batch) {
                    LibraryPhoto? photo = LibraryPhoto.global.fetch(update.photo_id);
                    if (photo != null)
                        photo.apply_indexed_camera_metadata(update.make, update.model,
                            update.key);
                }
            }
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
