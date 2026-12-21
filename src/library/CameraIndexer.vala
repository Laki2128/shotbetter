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

/**
 * One-shot background scan for photos whose EXIF camera make/model has not been
 * indexed yet.  Metadata is read on a worker; catalogue writes are coalesced
 * into small transactions on the low-priority GTK idle loop.
 */
public class CameraIndexer : PhotoScanIndexer<CameraUpdate> {
    private static CameraIndexer? instance = null;

    private CameraIndexer() {
    }

    public static CameraIndexer get_instance() {
        if (instance == null)
            instance = new CameraIndexer();

        return instance;
    }

    protected override Gee.ArrayList<PhotoRow?> fetch_rows() {
        return PhotoTable.get_instance().get_unscanned_cameras();
    }

    protected override CameraUpdate make_skipped_update(PhotoRow row) {
        return new CameraUpdate(row.photo_id, null, null, null);
    }

    protected override CameraUpdate extract_update(PhotoID photo_id, string filepath) {
        string? camera_make = null;
        string? camera_model = null;
        string? camera_key = null;

        try {
            File file = File.new_for_path(filepath);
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

        return new CameraUpdate(photo_id, camera_make, camera_model, camera_key);
    }

    protected override bool apply_updates(CameraUpdate[] updates) {
        return PhotoTable.get_instance().set_cameras(updates);
    }

    protected override void on_batch_applied(CameraUpdate[] batch) {
        // Refresh the in-memory rows too, otherwise an open camera filter
        // would keep seeing the pre-index null key.
        foreach (CameraUpdate update in batch) {
            LibraryPhoto? photo = LibraryPhoto.global.fetch(update.photo_id);
            if (photo != null)
                photo.apply_indexed_camera_metadata(update.make, update.model,
                    update.key);
        }
    }

    protected override string skip_warning(int count) {
        return "Unable to mark %d skipped photos as camera-scanned".printf(count);
    }

    protected override string thread_name() {
        return "shotbetter-camera-scan";
    }

    protected override string scan_label() {
        return "Camera scan";
    }
}
