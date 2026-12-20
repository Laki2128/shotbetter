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

private class BmpFileFormatProperties : PhotoFileFormatProperties {
    private static string[] KNOWN_EXTENSIONS = { "bmp", "dib" };
    private static string[] KNOWN_MIME_TYPES = { "image/bmp", "image/x-bmp", "image/x-ms-bmp" };

    private static BmpFileFormatProperties instance = null;

    public static BmpFileFormatProperties get_instance() {
        lock (instance) {
            if (instance == null)
                instance = new BmpFileFormatProperties();
        }

        return instance;
    }

    public override PhotoFileFormat get_file_format() {
        return PhotoFileFormat.BMP;
    }

    public override PhotoFileFormatFlags get_flags() {
        return PhotoFileFormatFlags.NONE;
    }

    public override string get_user_visible_name() {
        return _("BMP");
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

private class BmpSniffer : GdkSniffer {
    private const uint8[] MAGIC_SEQUENCE = { 0x42, 0x4D };

    public BmpSniffer(File file, PhotoFileSniffer.Options options) {
        base (file, options);
    }

    public override DetectedPhotoInformation? sniff() throws Error {
        if (!has_magic(file, MAGIC_SEQUENCE))
            return null;

        DetectedPhotoInformation? detected = base.sniff();
        if (detected == null)
            return null;

        return (detected.file_format == PhotoFileFormat.BMP) ? detected : null;
    }
}

private class BmpReader : GdkReader {
    public BmpReader(string filepath) {
        base (filepath, PhotoFileFormat.BMP);
    }
}

private class BmpWriter : PhotoFileWriter {
    public BmpWriter(string filepath) {
        base (filepath, PhotoFileFormat.BMP);
    }

    public override void write(Gdk.Pixbuf pixbuf, Jpeg.Quality quality) throws Error {
        pixbuf.save(get_filepath(), "bmp");
    }
}

private class BmpMetadataWriter : PhotoFileMetadataWriter {
    public BmpMetadataWriter(string filepath) {
        base (filepath, PhotoFileFormat.BMP);
    }

    public override void write_metadata(PhotoMetadata metadata) throws Error {
        // BMP has no metadata container that this application can write.
    }
}

public class BmpFileFormatDriver : PhotoFileFormatDriver {
    private static BmpFileFormatDriver instance = null;

    public static BmpFileFormatDriver get_instance() {
        lock (instance) {
            if (instance == null)
                instance = new BmpFileFormatDriver();
        }

        return instance;
    }

    public override PhotoFileFormatProperties get_properties() {
        return BmpFileFormatProperties.get_instance();
    }

    public override PhotoFileReader create_reader(string filepath) {
        return new BmpReader(filepath);
    }

    public override PhotoMetadata create_metadata() {
        return new PhotoMetadata();
    }

    public override bool can_write_image() {
        return is_pixbuf_format_writable({ "bmp" });
    }

    public override bool can_write_metadata() {
        return false;
    }

    public override PhotoFileWriter? create_writer(string filepath) {
        return new BmpWriter(filepath);
    }

    public override PhotoFileMetadataWriter? create_metadata_writer(string filepath) {
        return new BmpMetadataWriter(filepath);
    }

    public override PhotoFileSniffer create_sniffer(File file, PhotoFileSniffer.Options options) {
        return new BmpSniffer(file, options);
    }
}

}
