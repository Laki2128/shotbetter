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

private class JpegXLFileFormatProperties : PhotoFileFormatProperties {
    private static string[] KNOWN_EXTENSIONS = { "jxl", "jpegxl" };
    private static string[] KNOWN_MIME_TYPES = { "image/jxl" };

    private static JpegXLFileFormatProperties instance = null;

    public static JpegXLFileFormatProperties get_instance() {
        lock (instance) {
            if (instance == null)
                instance = new JpegXLFileFormatProperties();
        }

        return instance;
    }

    public override PhotoFileFormat get_file_format() {
        return PhotoFileFormat.JPEGXL;
    }

    public override PhotoFileFormatFlags get_flags() {
        return PhotoFileFormatFlags.NONE;
    }

    public override string get_user_visible_name() {
        return _("JPEG XL");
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

private class JpegXLSniffer : GdkSniffer {
    private const uint8[] CODESTREAM_MAGIC_SEQUENCE = { 0xFF, 0x0A };
    private const uint8[] BMFF_MAGIC_SEQUENCE = {
        0x00, 0x00, 0x00, 0x0C, 0x4A, 0x58, 0x4C, 0x20, 0x0D, 0x0A, 0x87, 0x0A
    };

    public JpegXLSniffer(File file, PhotoFileSniffer.Options options) {
        base (file, options);
    }

    private static bool is_jpegxl_file(File file) throws Error {
        return has_magic(file, CODESTREAM_MAGIC_SEQUENCE)
            || has_magic(file, BMFF_MAGIC_SEQUENCE);
    }

    public override DetectedPhotoInformation? sniff() throws Error {
        if (!is_jpegxl_file(file))
            return null;

        DetectedPhotoInformation? detected = base.sniff();
        if (detected == null)
            return null;

        return (detected.file_format == PhotoFileFormat.JPEGXL) ? detected : null;
    }
}

private class JpegXLReader : GdkReader {
    public JpegXLReader(string filepath) {
        base (filepath, PhotoFileFormat.JPEGXL);
    }
}

private class JpegXLMetadataWriter : PhotoFileMetadataWriter {
    public JpegXLMetadataWriter(string filepath) {
        base (filepath, PhotoFileFormat.JPEGXL);
    }

    public override void write_metadata(PhotoMetadata metadata) throws Error {
        metadata.write_to_file(get_file());
    }
}

public class JpegXLFileFormatDriver : PhotoFileFormatDriver {
    private static JpegXLFileFormatDriver instance = null;

    public static JpegXLFileFormatDriver get_instance() {
        lock (instance) {
            if (instance == null)
                instance = new JpegXLFileFormatDriver();
        }

        return instance;
    }

    public override PhotoFileFormatProperties get_properties() {
        return JpegXLFileFormatProperties.get_instance();
    }

    public override PhotoFileReader create_reader(string filepath) {
        return new JpegXLReader(filepath);
    }

    public override PhotoMetadata create_metadata() {
        return new PhotoMetadata();
    }

    public override bool can_write_image() {
        return false;
    }

    public override bool can_write_metadata() {
        return true;
    }

    public override PhotoFileWriter? create_writer(string filepath) {
        return null;
    }

    public override PhotoFileMetadataWriter? create_metadata_writer(string filepath) {
        return new JpegXLMetadataWriter(filepath);
    }

    public override PhotoFileSniffer create_sniffer(File file, PhotoFileSniffer.Options options) {
        return new JpegXLSniffer(file, options);
    }
}

}
