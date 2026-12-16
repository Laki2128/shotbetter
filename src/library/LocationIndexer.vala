/* Copyright 2026
 *
 * This software is licensed under the GNU Lesser General Public License
 * (version 2.1 or later).  See the COPYING file in this distribution.
 */

/**
 * One-shot background scan for photos whose GPS metadata has not been read
 * yet.  Metadata is read on a worker; every catalogue write is scheduled back
 * onto the GTK loop.
 */
public class LocationIndexer : Object {
    private static LocationIndexer? instance = null;

    private bool running = false;
    private int remaining = 0;

    private LocationIndexer() {
    }

    public static LocationIndexer get_instance() {
        if (instance == null)
            instance = new LocationIndexer();

        return instance;
    }

    public bool is_running() {
        return running;
    }

    public int get_remaining() {
        return remaining;
    }

    public void start() {
        if (running)
            return;

        Gee.ArrayList<PhotoRow?> rows = PhotoTable.get_instance().get_unscanned_locations();
        if (rows.size == 0) {
            remaining = 0;
            return;
        }

        // Keep only available, non-RAW rows and mark the rest as settled so
        // the scan does not return to them on every page visit.
        PhotoRow[] pending = new PhotoRow[0];
        Config config = Config.get_instance();
        foreach (PhotoRow? row in rows) {
            if (row == null)
                continue;

            bool skip = row.master.file_format == PhotoFileFormat.RAW
                || LibraryPhoto.is_trashed_flags(row.flags)
                || LibraryPhoto.is_offline_flags(row.flags)
                || config.is_file_blocked(File.new_for_path(row.master.filepath));

            if (skip) {
                PhotoTable.get_instance().set_location(row.photo_id, true, 0.0, 0.0);
                continue;
            }

            pending += row;
        }

        remaining = pending.length;
        if (pending.length == 0)
            return;

        running = true;
        int total = pending.length;

        new Thread<void*>("shotbetter-location-scan", () => {
            for (int i = 0; i < pending.length; i++) {
                PhotoRow row = pending[i];
                bool has_location = false;
                bool scanned = true;
                double latitude = 0.0;
                double longitude = 0.0;

                try {
                    File file = File.new_for_path(row.master.filepath);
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
                    // Do not retry unreadable files on every map visit.  A
                    // reimport fills the location fields again.
                    scanned = true;
                }

                PhotoID photo_id = row.photo_id;
                bool apply = scanned;
                bool location = has_location;
                double lat = latitude;
                double lon = longitude;

                Idle.add(() => {
                    if (apply)
                        PhotoTable.get_instance().set_location(photo_id, true,
                            location ? lat : 0.0, location ? lon : 0.0);

                    remaining = int.max(0, remaining - 1);
                    if (remaining == 0)
                        running = false;

                    return false;
                });
            }

            return null;
        });

        debug("Location scan started for %d photos", total);
    }
}
