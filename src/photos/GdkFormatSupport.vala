/* SPDX-License-Identifier: GPL-3.0-or-later
 * Copyright 2026 Shotbetter contributors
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

namespace Photos {

// Returns the GdkPixbuf loader name for the first format in names that is
// installed, or null if none of them are available.
public string? find_pixbuf_format_name(string[] names) {
    GLib.SList<weak Gdk.PixbufFormat> formats = Gdk.Pixbuf.get_formats();

    foreach (Gdk.PixbufFormat format in formats) {
        string format_name = format.get_name();
        foreach (string name in names) {
            if (format_name == name)
                return format_name;
        }
    }

    return null;
}

public bool is_pixbuf_format_available(string[] names) {
    return find_pixbuf_format_name(names) != null;
}

public bool is_pixbuf_format_writable(string[] names) {
    string? format_name = find_pixbuf_format_name(names);
    if (format_name == null)
        return false;

    GLib.SList<weak Gdk.PixbufFormat> formats = Gdk.Pixbuf.get_formats();
    foreach (Gdk.PixbufFormat format in formats) {
        if (format.get_name() == format_name)
            return format.is_writable();
    }

    return false;
}

// Saves with a quality option when the loader supports it, and falls back to
// the loader's default options otherwise.
public void save_with_quality(Gdk.Pixbuf pixbuf, string filepath, string format_name,
    Jpeg.Quality quality) throws Error {
    GLib.SList<weak Gdk.PixbufFormat> formats = Gdk.Pixbuf.get_formats();
    foreach (Gdk.PixbufFormat format in formats) {
        if (format.get_name() != format_name)
            continue;

        if (format.is_save_option_supported("quality")) {
            pixbuf.save(filepath, format_name, "quality", quality.get_pct_text());
            return;
        }

        break;
    }

    pixbuf.save(filepath, format_name);
}

}
