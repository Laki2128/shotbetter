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
 * Normalization helpers for EXIF camera make/model strings.
 *
 * The stored EXIF values are kept for display in the photo properties.  Search
 * needs a stable identity that tolerates padding, whitespace and models that
 * already repeat the manufacturer ("Canon" + "Canon EOS R5").
 */
public class CameraInfo : Object {
    private static string clean_component(string? value) {
        if (value == null)
            return "";

        // EXIF strings are sometimes NUL padded or contain line breaks.
        string without_nuls = value.replace("\x00", " ");
        StringBuilder builder = new StringBuilder();
        bool pending_space = false;
        bool started = false;
        unichar c;

        for (int index = 0; without_nuls.get_next_char(ref index, out c);) {
            if (c == ' ' || c == '\t' || c == '\n' || c == '\r') {
                if (started)
                    pending_space = true;

                continue;
            }

            if (pending_space && builder.len > 0)
                builder.append_c(' ');

            pending_space = false;
            started = true;
            builder.append_unichar(c);
        }

        return builder.str.strip();
    }

    /**
     * Returns the human-readable camera name, or null when neither EXIF field
     * contains useful information.
     */
    public static string? get_display_label(string? make, string? model) {
        string clean_make = clean_component(make);
        string clean_model = clean_component(model);

        if (clean_make == "" && clean_model == "")
            return null;

        if (clean_make == "")
            return clean_model;

        if (clean_model == "")
            return clean_make;

        string folded_make = clean_make.casefold();
        string folded_model = clean_model.casefold();
        if (folded_model == folded_make || folded_model.has_prefix(folded_make + " "))
            return clean_model;

        return "%s %s".printf(clean_make, clean_model);
    }

    /**
     * Stable search key for a camera model.  The key is derived from the display
     * label so a make that is already part of the model cannot create a second
     * identity for the same camera.
     */
    public static string? get_key(string? make, string? model) {
        string? label = get_display_label(make, model);
        if (label == null)
            return null;

        return label.casefold().normalize(-1, NormalizeMode.ALL_COMPOSE);
    }
}
