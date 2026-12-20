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

private class HeifFileFormatProperties : PhotoFileFormatProperties {
    private static string[] KNOWN_EXTENSIONS = { "heif", "heic", "hif" };
    private static string[] KNOWN_MIME_TYPES = { "image/heif", "image/heic" };

    private static HeifFileFormatProperties instance = null;

    public static HeifFileFormatProperties get_instance() {
        lock (instance) {
            if (instance == null)
                instance = new HeifFileFormatProperties();
        }

        return instance;
    }

    public override PhotoFileFormat get_file_format() {
        return PhotoFileFormat.HEIF;
    }

    public override PhotoFileFormatFlags get_flags() {
        return PhotoFileFormatFlags.NONE;
    }

    public override string get_user_visible_name() {
        return _("HEIF");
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

private class HeifSniffer : GdkSniffer {
    private const string[] MAGIC_SEQUENCES = {
        "heic", "heix", "hevc", "heim", "heis", "hevm", "hevs", "mif1", "msf1"
    };

    public HeifSniffer(File file, PhotoFileSniffer.Options options) {
        base (file, options);
    }

    public override DetectedPhotoInformation? sniff() throws Error {
        if (!is_supported_bmff_with_variants(file, MAGIC_SEQUENCES))
            return null;

        DetectedPhotoInformation? detected = base.sniff();
        if (detected == null)
            return null;

        // The combined HEIF/AVIF GdkPixbuf loader reports "heif/avif" for both
        // containers; this sniffer is only reached for a HEIF brand.
        if (detected.file_format == PhotoFileFormat.AVIF)
            detected.file_format = PhotoFileFormat.HEIF;

        // HEIF stores its rotation separately from EXIF, so the EXIF orientation
        // must not be applied a second time.
        if (detected.metadata != null)
            detected.metadata.set_orientation(Orientation.TOP_LEFT);

        return (detected.file_format == PhotoFileFormat.HEIF) ? detected : null;
    }
}

private class HeifReader : GdkReader {
    public HeifReader(string filepath) {
        base (filepath, PhotoFileFormat.HEIF);
    }

    public override PhotoMetadata read_metadata() throws Error {
        PhotoMetadata metadata = base.read_metadata();
        metadata.set_orientation(Orientation.TOP_LEFT);

        return metadata;
    }
}

private class HeifMetadataWriter : PhotoFileMetadataWriter {
    public HeifMetadataWriter(string filepath) {
        base (filepath, PhotoFileFormat.HEIF);
    }

    public override void write_metadata(PhotoMetadata metadata) throws Error {
        metadata.write_to_file(get_file());
    }
}

public class HeifFileFormatDriver : PhotoFileFormatDriver {
    private static HeifFileFormatDriver instance = null;

    public static HeifFileFormatDriver get_instance() {
        lock (instance) {
            if (instance == null)
                instance = new HeifFileFormatDriver();
        }

        return instance;
    }

    public override PhotoFileFormatProperties get_properties() {
        return HeifFileFormatProperties.get_instance();
    }

    public override PhotoFileReader create_reader(string filepath) {
        return new HeifReader(filepath);
    }

    public override PhotoMetadata create_metadata() {
        return new PhotoMetadata();
    }

    public override bool can_write_image() {
        return false;
    }

    public override bool can_write_metadata() {
        return false;
    }

    public override PhotoFileWriter? create_writer(string filepath) {
        return null;
    }

    public override PhotoFileMetadataWriter? create_metadata_writer(string filepath) {
        return new HeifMetadataWriter(filepath);
    }

    public override PhotoFileSniffer create_sniffer(File file, PhotoFileSniffer.Options options) {
        return new HeifSniffer(file, options);
    }
}

}
