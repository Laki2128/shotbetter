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

private class JpegXLSniffer : GdkFileSniffer {
    private const uint8[] CODESTREAM_MAGIC_SEQUENCE = { 0xFF, 0x0A };
    private const uint8[] BMFF_MAGIC_SEQUENCE = {
        0x00, 0x00, 0x00, 0x0C, 0x4A, 0x58, 0x4C, 0x20, 0x0D, 0x0A, 0x87, 0x0A
    };

    public JpegXLSniffer(File file, PhotoFileSniffer.Options options) {
        base (file, options, PhotoFileFormat.JPEGXL);
    }

    protected override bool has_format_signature(File file) throws Error {
        return has_magic(file, CODESTREAM_MAGIC_SEQUENCE)
            || has_magic(file, BMFF_MAGIC_SEQUENCE);
    }
}

public class JpegXLFileFormatDriver : GdkFileFormatDriver {
    private static JpegXLFileFormatDriver instance = null;

    private JpegXLFileFormatDriver() {
        base (new GdkFormatProperties(PhotoFileFormat.JPEGXL, _("JPEG XL"),
            { "jxl", "jpegxl" }, { "image/jxl" }),
            {}, true, false);
    }

    public static JpegXLFileFormatDriver get_instance() {
        lock (instance) {
            if (instance == null)
                instance = new JpegXLFileFormatDriver();
        }

        return instance;
    }

    public override PhotoFileSniffer create_sniffer(File file, PhotoFileSniffer.Options options) {
        return new JpegXLSniffer(file, options);
    }
}

}
