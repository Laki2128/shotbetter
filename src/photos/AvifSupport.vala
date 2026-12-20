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

private class AvifFileFormatProperties : PhotoFileFormatProperties {
    private static string[] KNOWN_EXTENSIONS = { "avif" };
    private static string[] KNOWN_MIME_TYPES = { "image/avif" };

    private static AvifFileFormatProperties instance = null;

    public static AvifFileFormatProperties get_instance() {
        lock (instance) {
            if (instance == null)
                instance = new AvifFileFormatProperties();
        }

        return instance;
    }

    public override PhotoFileFormat get_file_format() {
        return PhotoFileFormat.AVIF;
    }

    public override PhotoFileFormatFlags get_flags() {
        return PhotoFileFormatFlags.NONE;
    }

    public override string get_user_visible_name() {
        return _("AVIF");
    }

    public override string get_default_extension() {
        return KNOWN_EXTENSIONS[0];
    }

    public override string[] get_known_extensions() {
        return KNOWN_EXTENSIONS;
    }

    public override string get_default_mime_type() {
        return KNOWN_MIME_TYPES[0];
    }

    public override string[] get_mime_types() {
        return KNOWN_MIME_TYPES;
    }
}

private class AvifSniffer : GdkSniffer {
    public AvifSniffer(File file, PhotoFileSniffer.Options options) {
        base (file, options);
    }

    public override DetectedPhotoInformation? sniff() throws Error {
        if (!is_supported_bmff_with_variants(file, { "avif", "avis" }))
            return null;

        DetectedPhotoInformation? detected = base.sniff();
        if (detected == null)
            return null;

        return (detected.file_format == PhotoFileFormat.AVIF) ? detected : null;
    }
}

private class AvifReader : GdkReader {
    public AvifReader(string filepath) {
        base (filepath, PhotoFileFormat.AVIF);
    }
}

private class AvifWriter : PhotoFileWriter {
    public AvifWriter(string filepath) {
        base (filepath, PhotoFileFormat.AVIF);
    }

    public override void write(Gdk.Pixbuf pixbuf, Jpeg.Quality quality) throws Error {
        string? format_name = find_pixbuf_format_name({ "avif", "heif/avif" });
        if (format_name == null)
            format_name = "avif";

        save_with_quality(pixbuf, get_filepath(), format_name, quality);
    }
}

private class AvifMetadataWriter : PhotoFileMetadataWriter {
    public AvifMetadataWriter(string filepath) {
        base (filepath, PhotoFileFormat.AVIF);
    }

    public override void write_metadata(PhotoMetadata metadata) throws Error {
        // Exiv2 does not yet write metadata to AVIF files.
    }
}

public class AvifFileFormatDriver : PhotoFileFormatDriver {
    private static AvifFileFormatDriver instance = null;

    public static AvifFileFormatDriver get_instance() {
        lock (instance) {
            if (instance == null)
                instance = new AvifFileFormatDriver();
        }

        return instance;
    }

    public override PhotoFileFormatProperties get_properties() {
        return AvifFileFormatProperties.get_instance();
    }

    public override PhotoFileReader create_reader(string filepath) {
        return new AvifReader(filepath);
    }

    public override PhotoMetadata create_metadata() {
        return new PhotoMetadata();
    }

    public override bool can_write_image() {
        return is_pixbuf_format_writable({ "avif", "heif/avif" });
    }

    public override bool can_write_metadata() {
        return false;
    }

    public override PhotoFileWriter? create_writer(string filepath) {
        return new AvifWriter(filepath);
    }

    public override PhotoFileMetadataWriter? create_metadata_writer(string filepath) {
        return new AvifMetadataWriter(filepath);
    }

    public override PhotoFileSniffer create_sniffer(File file, PhotoFileSniffer.Options options) {
        return new AvifSniffer(file, options);
    }
}

}
