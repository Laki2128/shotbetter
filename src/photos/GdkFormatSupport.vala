/* SPDX-License-Identifier: GPL-3.0-or-later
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

// Returns the GdkPixbuf loader name for the first format in names that is
// installed, or null if none of them are available.
public string? find_pixbuf_format_name(string[] names) {
    GLib.SList<weak Gdk.PixbufFormat> formats = Gdk.Pixbuf.get_formats();

    foreach (Gdk.PixbufFormat format in formats) {
        string format_name = format.get_name();
        foreach (string name in names) {
            if (format_name == name)
                return format_name;
        }
    }

    return null;
}

public bool is_pixbuf_format_available(string[] names) {
    return find_pixbuf_format_name(names) != null;
}

public bool is_pixbuf_format_writable(string[] names) {
    string? format_name = find_pixbuf_format_name(names);
    if (format_name == null)
        return false;

    GLib.SList<weak Gdk.PixbufFormat> formats = Gdk.Pixbuf.get_formats();
    foreach (Gdk.PixbufFormat format in formats) {
        if (format.get_name() == format_name)
            return format.is_writable();
    }

    return false;
}

// Saves with a quality option when the loader supports it, and falls back to
// the loader's default options otherwise.
public void save_with_quality(Gdk.Pixbuf pixbuf, string filepath, string format_name,
    Jpeg.Quality quality) throws Error {
    GLib.SList<weak Gdk.PixbufFormat> formats = Gdk.Pixbuf.get_formats();
    foreach (Gdk.PixbufFormat format in formats) {
        if (format.get_name() != format_name)
            continue;

        if (format.is_save_option_supported("quality")) {
            pixbuf.save(filepath, format_name, "quality", quality.get_pct_text());
            return;
        }

        break;
    }

    pixbuf.save(filepath, format_name);
}

public class GdkFormatProperties : PhotoFileFormatProperties {
    private PhotoFileFormat format;
    private string visible_name;
    private string[] extensions;
    private string[] mime_types;

    public GdkFormatProperties(PhotoFileFormat format, string visible_name,
        string[] extensions, string[] mime_types) {
        this.format = format;
        this.visible_name = visible_name;
        this.extensions = extensions;
        this.mime_types = mime_types;
    }

    public override PhotoFileFormat get_file_format() {
        return format;
    }

    public override PhotoFileFormatFlags get_flags() {
        return PhotoFileFormatFlags.NONE;
    }

    public override string get_user_visible_name() {
        return visible_name;
    }

    public override string get_default_extension() {
        return extensions[0];
    }

    public override string[] get_known_extensions() {
        return extensions;
    }

    public override string get_default_mime_type() {
        return mime_types[0];
    }

    public override string[] get_mime_types() {
        return mime_types;
    }
}

private class GdkFormatReader : GdkReader {
    public GdkFormatReader(string filepath, PhotoFileFormat file_format) {
        base (filepath, file_format);
    }
}

private class GdkFormatWriter : PhotoFileWriter {
    private string[] loader_names;
    private bool quality_save;

    public GdkFormatWriter(string filepath, PhotoFileFormat file_format,
        string[] loader_names, bool quality_save) {
        base (filepath, file_format);
        this.loader_names = loader_names;
        this.quality_save = quality_save;
    }

    public override void write(Gdk.Pixbuf pixbuf, Jpeg.Quality quality) throws Error {
        string? format_name = find_pixbuf_format_name(loader_names);
        if (format_name == null)
            format_name = loader_names[0];

        if (quality_save) {
            save_with_quality(pixbuf, get_filepath(), format_name, quality);
        } else {
            pixbuf.save(get_filepath(), format_name);
        }
    }
}

private class GdkFormatMetadataWriter : PhotoFileMetadataWriter {
    public GdkFormatMetadataWriter(string filepath, PhotoFileFormat file_format) {
        base (filepath, file_format);
    }

    public override void write_metadata(PhotoMetadata metadata) throws Error {
        metadata.write_to_file(get_file());
    }
}

public abstract class GdkFileSniffer : GdkSniffer {
    private PhotoFileFormat expected_format;

    protected GdkFileSniffer(File file, PhotoFileSniffer.Options options,
        PhotoFileFormat expected_format) {
        base (file, options);
        this.expected_format = expected_format;
    }

    protected abstract bool has_format_signature(File file) throws Error;

    public override DetectedPhotoInformation? sniff() throws Error {
        if (!has_format_signature(file))
            return null;

        DetectedPhotoInformation? detected = base.sniff();
        if (detected == null)
            return null;

        return (detected.file_format == expected_format) ? detected : null;
    }
}

// Base driver for simple GdkPixbuf-backed formats.  Formats with custom
// readers, writers or metadata rules (PNG, TIFF, JPEG, HEIF, RAW) keep their
// own drivers.
public abstract class GdkFileFormatDriver : PhotoFileFormatDriver {
    private PhotoFileFormatProperties properties;
    private string[] writable_loaders;
    private bool metadata_writable;
    private bool quality_save;

    protected GdkFileFormatDriver(PhotoFileFormatProperties properties,
        string[] writable_loaders, bool metadata_writable, bool quality_save) {
        this.properties = properties;
        this.writable_loaders = writable_loaders;
        this.metadata_writable = metadata_writable;
        this.quality_save = quality_save;
    }

    public override PhotoFileFormatProperties get_properties() {
        return properties;
    }

    public override PhotoFileReader create_reader(string filepath) {
        return new GdkFormatReader(filepath, properties.get_file_format());
    }

    public override PhotoMetadata create_metadata() {
        return new PhotoMetadata();
    }

    public override bool can_write_image() {
        return writable_loaders.length > 0 && is_pixbuf_format_writable(writable_loaders);
    }

    public override bool can_write_metadata() {
        return metadata_writable;
    }

    public override PhotoFileWriter? create_writer(string filepath) {
        if (writable_loaders.length == 0)
            return null;

        return new GdkFormatWriter(filepath, properties.get_file_format(),
            writable_loaders, quality_save);
    }

    public override PhotoFileMetadataWriter? create_metadata_writer(string filepath) {
        if (!metadata_writable)
            return null;

        return new GdkFormatMetadataWriter(filepath, properties.get_file_format());
    }
}

}
