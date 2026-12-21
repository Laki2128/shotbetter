/* SPDX-License-Identifier: GPL-3.0-or-later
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

// Pure helpers for import paths and ISO BMFF brand detection.
public class ImportHygiene : Object {
    public static time_t resolve_import_timestamp(time_t timestamp, time_t now) {
        return (timestamp == 0) ? now : timestamp;
    }

    public static string format_import_directory_pattern(string pattern, time_t tm) {
        DateTime date = new DateTime.from_unix_local((int64) tm);

        return date.format(pattern);
    }

    public static bool is_safe_relative_import_path(string path) {
        if (path == null || path == "")
            return false;
        if (path.has_prefix(Path.DIR_SEPARATOR_S) || path.contains("\\"))
            return false;

        string[] components = path.split(Path.DIR_SEPARATOR_S);
        foreach (string component in components) {
            if (component == "" || component == "." || component == "..")
                return false;
        }

        return true;
    }

    public static string? safe_import_directory_pattern(string pattern, time_t tm) {
        string baked = format_import_directory_pattern(pattern, tm);
        if (!is_safe_relative_import_path(baked))
            return null;

        return baked;
    }

    private static uint32 read_u32(uint8[] data, int offset) {
        return ((uint32) data[offset] << 24)
            | ((uint32) data[offset + 1] << 16)
            | ((uint32) data[offset + 2] << 8)
            | (uint32) data[offset + 3];
    }

    private static bool brand_matches(uint8[] data, int offset, string[] variants) {
        foreach (string variant in variants) {
            if (variant.length != 4)
                continue;

            if (data[offset] == (uint8) variant[0]
                && data[offset + 1] == (uint8) variant[1]
                && data[offset + 2] == (uint8) variant[2]
                && data[offset + 3] == (uint8) variant[3]) {
                return true;
            }
        }

        return false;
    }

    // Parses an ftyp box (starting at its size field) and matches either its
    // major brand or one of its compatible brands.
    public static bool bmff_ftyp_matches(uint8[] box, string[] variants) {
        if (box == null || box.length < 16)
            return false;

        if (box[4] != 'f' || box[5] != 't' || box[6] != 'y' || box[7] != 'p')
            return false;

        uint32 size = read_u32(box, 0);
        int brand_offset = 8;
        int compatible_offset = 16;
        int box_limit = box.length;

        if (size == 1) {
            if (box.length < 24)
                return false;

            uint64 large_size = ((uint64) read_u32(box, 8) << 32) | read_u32(box, 12);
            if (large_size < 24)
                return false;

            brand_offset = 16;
            compatible_offset = 24;
            if (large_size < (uint64) box.length)
                box_limit = (int) large_size;
        } else if (size == 0) {
            // The box extends to the end of the file; use what was read.
        } else {
            if (size < 16)
                return false;
            if (size < (uint32) box.length)
                box_limit = (int) size;
        }

        if (box_limit < compatible_offset)
            return false;

        if (brand_matches(box, brand_offset, variants))
            return true;

        for (int offset = compatible_offset; offset + 4 <= box_limit; offset += 4) {
            if (brand_matches(box, offset, variants))
                return true;
        }

        return false;
    }
}
