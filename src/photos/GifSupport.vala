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

private class GifFileFormatProperties : PhotoFileFormatProperties {
    private static string[] KNOWN_EXTENSIONS = { "gif" };
    private static string[] KNOWN_MIME_TYPES = { "image/gif" };

    private static GifFileFormatProperties instance = null;

    public static GifFileFormatProperties get_instance() {
        lock (instance) {
            if (instance == null)
                instance = new GifFileFormatProperties();
        }

        return instance;
    }

    public override PhotoFileFormat get_file_format() {
        return PhotoFileFormat.GIF;
    }

    public override PhotoFileFormatFlags get_flags() {
        return PhotoFileFormatFlags.NONE;
    }

    public override string get_user_visible_name() {
        return _("GIF");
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

private class GifSniffer : GdkSniffer {
    private const uint8[] MAGIC_SEQUENCE = { 0x47, 0x49, 0x46, 0x38 };

    public GifSniffer(File file, PhotoFileSniffer.Options options) {
        base (file, options);
    }

    public override DetectedPhotoInformation? sniff() throws Error {
        if (!has_magic(file, MAGIC_SEQUENCE))
            return null;

        DetectedPhotoInformation? detected = base.sniff();
        if (detected == null)
            return null;

        return (detected.file_format == PhotoFileFormat.GIF) ? detected : null;
    }
}

private class GifReader : GdkReader {
    public GifReader(string filepath) {
        base (filepath, PhotoFileFormat.GIF);
    }
}

private class GifMetadataWriter : PhotoFileMetadataWriter {
    public GifMetadataWriter(string filepath) {
        base (filepath, PhotoFileFormat.GIF);
    }

    public override void write_metadata(PhotoMetadata metadata) throws Error {
        metadata.write_to_file(get_file());
    }
}

public class GifFileFormatDriver : PhotoFileFormatDriver {
    private static GifFileFormatDriver instance = null;

    public static GifFileFormatDriver get_instance() {
        lock (instance) {
            if (instance == null)
                instance = new GifFileFormatDriver();
        }

        return instance;
    }

    public override PhotoFileFormatProperties get_properties() {
        return GifFileFormatProperties.get_instance();
    }

    public override PhotoFileReader create_reader(string filepath) {
        return new GifReader(filepath);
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
        return new GifMetadataWriter(filepath);
    }

    public override PhotoFileSniffer create_sniffer(File file, PhotoFileSniffer.Options options) {
        return new GifSniffer(file, options);
    }
}

}
