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
 * One-shot background scan for photos whose GPS metadata has not been read
 * yet.  Metadata is read on a worker; catalogue writes are coalesced into
 * small transactions on the low-priority GTK idle loop.
 */
public class LocationIndexer : PhotoScanIndexer<LocationUpdate> {
    private static LocationIndexer? instance = null;

    private LocationIndexer() {
    }

    public static LocationIndexer get_instance() {
        if (instance == null)
            instance = new LocationIndexer();

        return instance;
    }

    protected override Gee.ArrayList<PhotoRow?> fetch_rows() {
        return PhotoTable.get_instance().get_unscanned_locations();
    }

    protected override LocationUpdate make_skipped_update(PhotoRow row) {
        return new LocationUpdate(row.photo_id, 0.0, 0.0);
    }

    protected override LocationUpdate extract_update(PhotoID photo_id, string filepath) {
        bool has_location = false;
        double latitude = 0.0;
        double longitude = 0.0;

        try {
            File file = File.new_for_path(filepath);
            PhotoFileInterrogator interrogator = new PhotoFileInterrogator(
                file, PhotoFileSniffer.Options.NO_MD5);
            interrogator.interrogate();
            DetectedPhotoInformation? detected =
                interrogator.get_detected_photo_information();
            if (detected != null && detected.metadata != null) {
                has_location = detected.metadata.get_gps_coordinates(
                    out latitude, out longitude);
            }
        } catch (Error err) {
            // Unreadable files are marked scanned with no location so a
            // later map visit does not retry them forever.  A reimport
            // clears and refills the location fields.
            has_location = false;
        }

        return new LocationUpdate(photo_id,
            has_location ? latitude : 0.0, has_location ? longitude : 0.0);
    }

    protected override bool apply_updates(LocationUpdate[] updates) {
        PhotoTable.get_instance().set_locations(updates);
        return true;
    }

    protected override string skip_warning(int count) {
        return "Unable to mark %d skipped photos as location-scanned".printf(count);
    }

    protected override string thread_name() {
        return "shotbetter-location-scan";
    }

    protected override string scan_label() {
        return "Location scan";
    }
}
