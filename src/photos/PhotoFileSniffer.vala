/* SPDX-License-Identifier: GPL-3.0-or-later
 * Copyright 2010-2011 Yorba Foundation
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

public class DetectedPhotoInformation {
    public PhotoFileFormat file_format = PhotoFileFormat.UNKNOWN;
    public PhotoMetadata? metadata = null;
    public string? md5 = null;
    public string? exif_md5 = null;
    public string? thumbnail_md5 = null;
    public string? format_name = null;
    public Dimensions image_dim = Dimensions();
    public Gdk.Colorspace colorspace = Gdk.Colorspace.RGB;
    public int channels = 0;
    public int bits_per_channel = 0;
}

//
// A PhotoFileSniffer is expected to examine the supplied file as efficiently as humanly possible
// to detect (a) if it is of a file format supported by the particular sniffer, and (b) fill out
// a DetectedPhotoInformation record and return it to the caller.
//
// The PhotoFileSniffer is not expected to cache information.  It should return a fresh
// DetectedPhotoInformation record each time.
//
// PhotoFileSniffer must be thread-safe.  Like PhotoFileAdapters, it is not expected to guarantee
// atomicity with respect to the filesystem.
//

public abstract class PhotoFileSniffer {
    public enum Options {
        GET_ALL =       0x00000000,
        NO_MD5 =        0x00000001
    }
    
    protected File file;
    protected Options options;
    protected bool calc_md5;
    protected PhotoMetadata? provided_metadata = null;
    
    protected PhotoFileSniffer(File file, Options options) {
        this.file = file;
        this.options = options;
        
        calc_md5 = (options & Options.NO_MD5) == 0;
    }
    
    // Allows the import pipeline to reuse metadata already parsed for the same
    // source file (for example while choosing a copy destination).
    public void set_provided_metadata(PhotoMetadata? metadata) {
        provided_metadata = metadata;
    }

    public abstract DetectedPhotoInformation? sniff() throws Error;

    // Reads and compares the leading bytes of a file.  Used by the format
    // sniffers to reject files quickly without involving GdkPixbuf.
    protected static bool has_magic(File file, uint8[] magic) throws Error {
        FileInputStream instream = file.read(null);

        uint8[] buffer = new uint8[magic.length];
        size_t bytes_read = instream.read(buffer, null);
        instream.close(null);

        if (bytes_read < magic.length)
            return false;

        for (int i = 0; i < magic.length; i++) {
            if (buffer[i] != magic[i])
                return false;
        }

        return true;
    }

    // Checks the ISO base media file major and compatible brands in an "ftyp"
    // box.  HEIF, AVIF and JPEG XL can all use this container.
    protected static bool is_supported_bmff_with_variants(File file,
        string[] variants) throws Error {
        const uint32 MAX_FTYP_BOX_BYTES = 64 * 1024;

        FileInputStream instream = file.read(null);
        uint8[] box = new uint8[0];
        bool valid = true;

        uint8[] header = new uint8[8];
        size_t bytes_read = instream.read(header, null);
        if (bytes_read < header.length) {
            valid = false;
        } else if (header[4] != 'f' || header[5] != 't'
            || header[6] != 'y' || header[7] != 'p') {
            // Bytes 4..7 are the box type, which must be "ftyp".
            valid = false;
        } else {
            uint32 box_size = ((uint32) header[0] << 24)
                | ((uint32) header[1] << 16)
                | ((uint32) header[2] << 8)
                | (uint32) header[3];
            if (box_size > 1 && box_size < 16) {
                valid = false;
            } else {
                int read_size = (int) MAX_FTYP_BOX_BYTES;
                if (box_size > 1 && box_size < MAX_FTYP_BOX_BYTES)
                    read_size = (int) box_size;

                box = new uint8[read_size];
                for (int i = 0; i < header.length; i++)
                    box[i] = header[i];

                size_t total = header.length;
                while (total < (size_t) read_size) {
                    uint8[] chunk = new uint8[read_size - (int) total];
                    size_t count = instream.read(chunk, null);
                    if (count == 0)
                        break;

                    for (size_t i = 0; i < count; i++)
                        box[total + i] = chunk[i];
                    total += count;
                }

                if (total < (size_t) read_size) {
                    uint8[] trimmed = new uint8[total];
                    for (size_t i = 0; i < total; i++)
                        trimmed[i] = box[i];
                    box = trimmed;
                }
            }
        }
        instream.close(null);

        if (!valid)
            return false;

        return ImportHygiene.bmff_ftyp_matches(box, variants);
    }
}

//
// PhotoFileInterrogator
//
// A PhotoFileInterrogator is merely an aggregator of PhotoFileSniffers.  It will create sniffers
// for each supported PhotoFileFormat and see if they recognize the file.
//
// The PhotoFileInterrogator is not thread-safe.
//

public class PhotoFileInterrogator {
    private File file;
    private PhotoFileSniffer.Options options;
    private PhotoMetadata? provided_metadata;
    private DetectedPhotoInformation? detected = null;
    
    public PhotoFileInterrogator(File file,
        PhotoFileSniffer.Options options = PhotoFileSniffer.Options.GET_ALL,
        PhotoMetadata? provided_metadata = null) {
        this.file = file;
        this.options = options;
        this.provided_metadata = provided_metadata;
    }
    
    // This should only be called after interrogate().  Will return null every time, otherwise.
    // If called after interrogate and returns null, that indicates the file is not an image file.
    public DetectedPhotoInformation? get_detected_photo_information() {
        return detected;
    }
    
    public void interrogate() throws Error {
        foreach (PhotoFileFormat file_format in PhotoFileFormat.get_supported()) {
            PhotoFileSniffer sniffer = file_format.create_sniffer(file, options);
            if (provided_metadata != null)
                sniffer.set_provided_metadata(provided_metadata);
            detected = sniffer.sniff();
            if (detected != null) {
                assert(detected.file_format == file_format);
                
                break;
            }
        }
    }
}

