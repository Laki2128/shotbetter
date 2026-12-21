/* SPDX-License-Identifier: GPL-3.0-or-later
 * Copyright 2016 Software Freedom Conservancy Inc.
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

private class GifSniffer : GdkFileSniffer {
    private const uint8[] MAGIC_SEQUENCE = { 0x47, 0x49, 0x46, 0x38 };

    public GifSniffer(File file, PhotoFileSniffer.Options options) {
        base (file, options, PhotoFileFormat.GIF);
    }

    protected override bool has_format_signature(File file) throws Error {
        return has_magic(file, MAGIC_SEQUENCE);
    }
}

public class GifFileFormatDriver : GdkFileFormatDriver {
    private static GifFileFormatDriver instance = null;

    private GifFileFormatDriver() {
        base (new GdkFormatProperties(PhotoFileFormat.GIF, _("GIF"),
            { "gif" }, { "image/gif" }),
            {}, true, false);
    }

    public static GifFileFormatDriver get_instance() {
        lock (instance) {
            if (instance == null)
                instance = new GifFileFormatDriver();
        }

        return instance;
    }

    public override PhotoFileSniffer create_sniffer(File file, PhotoFileSniffer.Options options) {
        return new GifSniffer(file, options);
    }
}

}
