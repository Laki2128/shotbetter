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

private class WebpSniffer : GdkFileSniffer {
    public WebpSniffer(File file, PhotoFileSniffer.Options options) {
        base (file, options, PhotoFileFormat.WEBP);
    }

    protected override bool has_format_signature(File file) throws Error {
        FileInputStream instream = file.read(null);

        uint8[] header = new uint8[12];
        size_t bytes_read = instream.read(header, null);
        instream.close(null);

        if (bytes_read < header.length)
            return false;

        return header[0] == 'R' && header[1] == 'I' && header[2] == 'F' && header[3] == 'F'
            && header[8] == 'W' && header[9] == 'E' && header[10] == 'B' && header[11] == 'P';
    }
}

public class WebpFileFormatDriver : GdkFileFormatDriver {
    private static WebpFileFormatDriver instance = null;

    private WebpFileFormatDriver() {
        base (new GdkFormatProperties(PhotoFileFormat.WEBP, _("WebP"),
            { "webp" }, { "image/webp" }),
            { "webp" }, true, true);
    }

    public static WebpFileFormatDriver get_instance() {
        lock (instance) {
            if (instance == null)
                instance = new WebpFileFormatDriver();
        }

        return instance;
    }

    public override PhotoFileSniffer create_sniffer(File file, PhotoFileSniffer.Options options) {
        return new WebpSniffer(file, options);
    }
}

}
