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

private class WebpFileFormatProperties : PhotoFileFormatProperties {
    private static string[] KNOWN_EXTENSIONS = { "webp" };
    private static string[] KNOWN_MIME_TYPES = { "image/webp" };

    private static WebpFileFormatProperties instance = null;

    public static WebpFileFormatProperties get_instance() {
        lock (instance) {
            if (instance == null)
                instance = new WebpFileFormatProperties();
        }

        return instance;
    }

    public override PhotoFileFormat get_file_format() {
        return PhotoFileFormat.WEBP;
    }

    public override PhotoFileFormatFlags get_flags() {
        return PhotoFileFormatFlags.NONE;
    }

    public override string get_user_visible_name() {
        return _("WebP");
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

private class WebpSniffer : GdkSniffer {
    public WebpSniffer(File file, PhotoFileSniffer.Options options) {
        base (file, options);
    }

    private static bool is_webp_file(File file) throws Error {
        FileInputStream instream = file.read(null);

        uint8[] header = new uint8[12];
        size_t bytes_read = instream.read(header, null);
        instream.close(null);

        if (bytes_read < header.length)
            return false;

        return header[0] == 'R' && header[1] == 'I' && header[2] == 'F' && header[3] == 'F'
            && header[8] == 'W' && header[9] == 'E' && header[10] == 'B' && header[11] == 'P';
    }

    public override DetectedPhotoInformation? sniff() throws Error {
        if (!is_webp_file(file))
            return null;

        DetectedPhotoInformation? detected = base.sniff();
        if (detected == null)
            return null;

        return (detected.file_format == PhotoFileFormat.WEBP) ? detected : null;
    }
}

private class WebpReader : GdkReader {
    public WebpReader(string filepath) {
        base (filepath, PhotoFileFormat.WEBP);
    }
}

private class WebpWriter : PhotoFileWriter {
    public WebpWriter(string filepath) {
        base (filepath, PhotoFileFormat.WEBP);
    }

    public override void write(Gdk.Pixbuf pixbuf, Jpeg.Quality quality) throws Error {
        save_with_quality(pixbuf, get_filepath(), "webp", quality);
    }
}

private class WebpMetadataWriter : PhotoFileMetadataWriter {
    public WebpMetadataWriter(string filepath) {
        base (filepath, PhotoFileFormat.WEBP);
    }

    public override void write_metadata(PhotoMetadata metadata) throws Error {
        metadata.write_to_file(get_file());
    }
}

public class WebpFileFormatDriver : PhotoFileFormatDriver {
    private static WebpFileFormatDriver instance = null;

    public static WebpFileFormatDriver get_instance() {
        lock (instance) {
            if (instance == null)
                instance = new WebpFileFormatDriver();
        }

        return instance;
    }

    public override PhotoFileFormatProperties get_properties() {
        return WebpFileFormatProperties.get_instance();
    }

    public override PhotoFileReader create_reader(string filepath) {
        return new WebpReader(filepath);
    }

    public override PhotoMetadata create_metadata() {
        return new PhotoMetadata();
    }

    public override bool can_write_image() {
        return is_pixbuf_format_writable({ "webp" });
    }

    public override bool can_write_metadata() {
        return true;
    }

    public override PhotoFileWriter? create_writer(string filepath) {
        return new WebpWriter(filepath);
    }

    public override PhotoFileMetadataWriter? create_metadata_writer(string filepath) {
        return new WebpMetadataWriter(filepath);
    }

    public override PhotoFileSniffer create_sniffer(File file, PhotoFileSniffer.Options options) {
        return new WebpSniffer(file, options);
    }
}

}
