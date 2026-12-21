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

private class AvifSniffer : GdkFileSniffer {
    public AvifSniffer(File file, PhotoFileSniffer.Options options) {
        base (file, options, PhotoFileFormat.AVIF);
    }

    protected override bool has_format_signature(File file) throws Error {
        return is_supported_bmff_with_variants(file, { "avif", "avis" });
    }
}

public class AvifFileFormatDriver : GdkFileFormatDriver {
    private static AvifFileFormatDriver instance = null;

    private AvifFileFormatDriver() {
        base (new GdkFormatProperties(PhotoFileFormat.AVIF, _("AVIF"),
            { "avif" }, { "image/avif" }),
            { "avif", "heif/avif" }, false, true);
    }

    public static AvifFileFormatDriver get_instance() {
        lock (instance) {
            if (instance == null)
                instance = new AvifFileFormatDriver();
        }

        return instance;
    }

    public override PhotoFileSniffer create_sniffer(File file, PhotoFileSniffer.Options options) {
        return new AvifSniffer(file, options);
    }
}

}
