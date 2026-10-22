/* Copyright 2026
 *
 * Local OCR for Shotbetter.
 *
 * This plugin implements the Spit.MediaAnalysis extension point and delegates
 * text recognition to the system Tesseract executable.  It never uploads an
 * image: a locally preprocessed copy is passed to a local process.
 *
 * The pipeline is deliberately modest but practical:
 *   - apply EXIF orientation and upscale small images
 *   - normalize to grayscale and stretch contrast
 *   - run Tesseract's LSTM engine with TSV output
 *   - try alternate page-segmentation modes only when confidence is low
 *
 * This software is licensed under the GNU Lesser General Public License
 * (version 2.1 or later).  See the COPYING file in this distribution.
 */

extern const string _VERSION;

public Spit.Module? spit_entry_point(Spit.EntryPointParams *params) {
    params->module_spit_interface = Spit.negotiate_interfaces(
        params->host_min_spit_interface, params->host_max_spit_interface,
        Spit.CURRENT_INTERFACE);
    
    return (params->module_spit_interface != Spit.UNSUPPORTED_INTERFACE)
        ? new OcrModule(params->module_file) : null;
}

private class OcrModule : Object, Spit.Module {
    private Spit.Pluggable[] pluggables = new Spit.Pluggable[0];
    
    public OcrModule(GLib.File module_file) {
        pluggables += new TesseractOcrDescriptor();
    }
    
    public unowned string get_module_name() {
        return "Tesseract OCR";
    }
    
    public unowned string get_version() {
        return _VERSION;
    }
    
    public unowned string get_id() {
        return "org.laki.shotbetter.ocr";
    }
    
    public unowned Spit.Pluggable[]? get_pluggables() {
        return pluggables;
    }
}

private class OcrLine : Object {
    public string text;
    public double confidence;
    public double x;
    public double y;
    public double width;
    public double height;
}

private class OcrLineCollector : Object {
    private OcrLine[] values = new OcrLine[0];
    
    public void add(OcrLine line) {
        values += line;
    }
    
    public int size() {
        return values.length;
    }
    
    public OcrLine[] to_array() {
        return values;
    }
}

private class TesseractOcrDescriptor : Object, Spit.Pluggable,
    Spit.MediaAnalysis.Descriptor, Spit.Configurable {
    public const string ID = "org.laki.shotbetter.ocr.tesseract";
    
    private const string DEFAULT_LANGUAGE = "eng";
    private const string LANGUAGE_ENV = "SHOTBETTER_OCR_LANG";
    private const double GOOD_ENOUGH_CONFIDENCE = 65.0;
    private const double EXCELLENT_CONFIDENCE = 80.0;
    private const int TINY_IMAGE_DIMENSION = 600;
    private const int SMALL_IMAGE_DIMENSION = 1200;
    private const int MAX_IMAGE_DIMENSION = 4000;
    
    public int get_pluggable_interface(int min_host_interface, int max_host_interface) {
        return Spit.negotiate_interfaces(min_host_interface, max_host_interface,
            Spit.MediaAnalysis.CURRENT_INTERFACE);
    }
    
    public unowned string get_id() {
        return ID;
    }
    
    public unowned string get_pluggable_name() {
        return "Tesseract OCR";
    }
    
    public void get_info(out Spit.PluggableInfo info) {
        info = Spit.PluggableInfo();
        info.version = _VERSION;
        info.brief_description = "Recognize text in photos with the local Tesseract executable.";
        info.authors = "Shotbetter contributors";
        info.copyright = "Copyright 2026 Shotbetter contributors";
        info.license = "LGPL-2.1-or-later";
        info.is_license_wordwrapped = false;
        info.website_name = "Shotbetter";
    }
    
    public void activation(bool enabled) {
        // Nothing to acquire: Tesseract runs per image and no model is loaded in-process.
    }
    
    public Gtk.Widget create_settings_widget(Spit.HostInterface host) {
        Gtk.VBox box = new Gtk.VBox(false, 6);
        box.set_border_width(12);
        
        Gtk.Label label = new Gtk.Label("Tesseract language:");
        label.set_alignment(0, 0.5f);
        box.pack_start(label, false, false, 0);
        
        Gtk.Entry entry = new Gtk.Entry();
        string? configured = host.get_config_string("language", null);
        entry.set_text((configured != null && configured.strip() != "")
            ? configured.strip() : DEFAULT_LANGUAGE);
        entry.set_tooltip_text("Language code, for example eng, deu, or eng+deu.");
        box.pack_start(entry, false, false, 0);
        
        Gtk.Label hint = new Gtk.Label("Changes apply to the next OCR run.");
        hint.set_alignment(0, 0.5f);
        box.pack_start(hint, false, false, 0);
        
        Gtk.CheckButton auto_import = new Gtk.CheckButton.with_mnemonic(
            "Automatically recognize text when photos are imported");
        auto_import.set_active(host.get_config_bool("auto_import", false));
        auto_import.toggled.connect(() => {
            host.set_config_bool("auto_import", auto_import.active);
        });
        box.pack_start(auto_import, false, false, 6);
        
        Gtk.Label auto_hint = new Gtk.Label(
            "Automatic OCR runs once per photo in the background at low priority.");
        auto_hint.set_alignment(0, 0.5f);
        auto_hint.set_line_wrap(true);
        box.pack_start(auto_hint, false, false, 0);
        
        entry.activate.connect(() => save_language(host, entry));
        entry.focus_out_event.connect(() => {
            save_language(host, entry);
            
            return false;
        });
        
        box.show_all();
        
        return box;
    }
    
    private void save_language(Spit.HostInterface host, Gtk.Entry entry) {
        string language = entry.get_text().strip();
        if (language == "")
            host.unset_config_key("language");
        else
            host.set_config_string("language", language);
    }
    
    public Spit.MediaAnalysis.Capabilities get_capabilities() {
        return Spit.MediaAnalysis.Capabilities.OCR;
    }
    
    public bool supports(Spit.MediaAnalysis.MediaItem item) {
        if (item.is_video)
            return false;
        
        // Do not queue work that will fail for every photo.  The host treats
        // an unavailable analyzer as having found no text.
        return Environment.find_program_in_path("tesseract") != null;
    }
    
    public Spit.MediaAnalysis.Result[] analyze(Spit.MediaAnalysis.MediaItem item,
        Spit.MediaAnalysis.HostInterface host) throws Error {
        Spit.MediaAnalysis.Result[] results = new Spit.MediaAnalysis.Result[0];
        
        if (host.is_cancelled())
            return results;
        
        string language = get_language(host);
        if (language == "")
            language = DEFAULT_LANGUAGE;
        
        host.report_progress(0.05, "Preparing image");
        
        string? temp_path = null;
        try {
            Gdk.Pixbuf? prepared = prepare_image(item);
            if (prepared == null) {
                host.report_progress(1.0, "No image data");
                return results;
            }
            
            temp_path = make_temp_path();
            prepared.save(temp_path, "png", "compression", "9", null);
            
            if (host.is_cancelled())
                return results;
            
            // PSM 3 (automatic layout) is the best first guess for most photos.
            // Fall back to PSM 6 (single block) and PSM 11 (sparse text) only when
            // the result is weak, which keeps the common case fast.
            string[] modes = { "3", "6", "11" };
            OcrLine[]? best_lines = null;
            string best_text = "";
            double best_confidence = 0.0;
            
            for (int ctr = 0; ctr < modes.length; ctr++) {
                if (host.is_cancelled())
                    return results;
                
                host.report_progress(0.2 + (0.2 * ctr), "Recognizing text");
                
                OcrLine[]? candidate_lines = run_tesseract(temp_path, language, modes[ctr]);
                if (candidate_lines == null || candidate_lines.length == 0) {
                    // Automatic work gets exactly one fast attempt.
                    if (!item.thorough)
                        break;
                    
                    continue;
                }
                
                double candidate_confidence;
                string candidate_text = join_lines(candidate_lines, out candidate_confidence);
                debug("Tesseract PSM %s: %.1f%% confidence, %d lines", modes[ctr],
                    candidate_confidence, candidate_lines.length);
                if (is_better_result(candidate_text, candidate_confidence,
                    best_text, best_confidence)) {
                    best_lines = candidate_lines;
                    best_text = candidate_text;
                    best_confidence = candidate_confidence;
                }
                
                if (!item.thorough)
                    break;
                
                if (best_text != "" && best_confidence >= GOOD_ENOUGH_CONFIDENCE)
                    break;
            }
            
            if (host.is_cancelled())
                return results;
            
            if (best_lines == null || best_text == "") {
                host.report_progress(1.0, "No text found");
                return results;
            }
            
            int image_width = prepared.get_width();
            int image_height = prepared.get_height();
            foreach (OcrLine line in best_lines) {
                if (line.text == "")
                    continue;
                
                double x = (image_width > 0) ? line.x / image_width : 0.0;
                double y = (image_height > 0) ? line.y / image_height : 0.0;
                double width = (image_width > 0) ? line.width / image_width : 0.0;
                double height = (image_height > 0) ? line.height / image_height : 0.0;
                
                results += Spit.MediaAnalysis.Result.text_block(line.text,
                    line.confidence / 100.0, x, y, width, height, language);
            }
            
            host.report_progress(1.0, "Text recognized");
            
            return results;
        } finally {
            if (temp_path != null)
                FileUtils.unlink(temp_path);
        }
    }
    
    private string get_language(Spit.MediaAnalysis.HostInterface host) {
        string? configured = host.get_config_string("language", null);
        if (configured != null && configured.strip() != "")
            return configured.strip();
        
        string? from_environment = Environment.get_variable(LANGUAGE_ENV);
        if (from_environment != null && from_environment.strip() != "")
            return from_environment.strip();
        
        return DEFAULT_LANGUAGE;
    }
    
    private string make_temp_path() {
        return Path.build_filename(Environment.get_tmp_dir(),
            "shotbetter-ocr-%u-%u.png".printf((uint) (get_real_time() & 0xFFFFFFFF),
            GLib.Random.next_int()));
    }
    
    private Gdk.Pixbuf? prepare_image(Spit.MediaAnalysis.MediaItem item) {
        Gdk.Pixbuf source;
        try {
            source = new Gdk.Pixbuf.from_file(item.file.get_path());
        } catch (Error err) {
            warning("Unable to decode %s for OCR: %s", item.file.get_path(), err.message);
            return null;
        }
        
        Gdk.Pixbuf oriented = apply_orientation(source, item.orientation);
        Gdk.Pixbuf scaled = scale_for_ocr(oriented);
        
        return grayscale_with_contrast(scaled);
    }
    
    private Gdk.Pixbuf apply_orientation(Gdk.Pixbuf source, int orientation) {
        Gdk.Pixbuf? result = source;
        
        switch (orientation) {
            case 2:
                result = source.flip(true);
            break;
            
            case 3:
                result = source.rotate_simple(Gdk.PixbufRotation.UPSIDEDOWN);
            break;
            
            case 4:
                result = source.flip(false);
            break;
            
            case 5:
                Gdk.Pixbuf? rotated_cw = source.rotate_simple(Gdk.PixbufRotation.CLOCKWISE);
                if (rotated_cw != null)
                    result = rotated_cw.flip(true);
            break;
            
            case 6:
                result = source.rotate_simple(Gdk.PixbufRotation.CLOCKWISE);
            break;
            
            case 7:
                Gdk.Pixbuf? rotated_ccw = source.rotate_simple(Gdk.PixbufRotation.COUNTERCLOCKWISE);
                if (rotated_ccw != null)
                    result = rotated_ccw.flip(true);
            break;
            
            case 8:
                result = source.rotate_simple(Gdk.PixbufRotation.COUNTERCLOCKWISE);
            break;
            
            default:
            break;
        }
        
        return (result != null) ? result : source;
    }
    
    private Gdk.Pixbuf scale_for_ocr(Gdk.Pixbuf source) {
        int width = source.get_width();
        int height = source.get_height();
        int max_dimension = (width > height) ? width : height;
        int target_width = width;
        int target_height = height;
        
        if (max_dimension > MAX_IMAGE_DIMENSION) {
            double ratio = (double) MAX_IMAGE_DIMENSION / (double) max_dimension;
            target_width = (int) (width * ratio);
            target_height = (int) (height * ratio);
        } else if (max_dimension < TINY_IMAGE_DIMENSION) {
            target_width = width * 3;
            target_height = height * 3;
        } else if (max_dimension < SMALL_IMAGE_DIMENSION) {
            target_width = width * 2;
            target_height = height * 2;
        }
        
        if (target_width == width && target_height == height)
            return source;
        
        Gdk.Pixbuf? scaled = source.scale_simple(target_width, target_height,
            Gdk.InterpType.BILINEAR);
        
        return (scaled != null) ? scaled : source;
    }
    
    // Convert to grayscale, flatten alpha onto white, and stretch the 2nd..98th
    // percentile range to full contrast.  Tesseract does its own binarization;
    // this mainly helps low-contrast photos and screenshots.
    private Gdk.Pixbuf grayscale_with_contrast(Gdk.Pixbuf source) {
        int width = source.get_width();
        int height = source.get_height();
        int channels = source.get_n_channels();
        int stride = source.get_rowstride();
        unowned uint8[] pixels = source.get_pixels();
        
        int pixel_count = width * height;
        uint8[] luminance = new uint8[pixel_count];
        int[] histogram = new int[256];
        int min_luminance = 255;
        int max_luminance = 0;
        
        int index = 0;
        for (int y = 0; y < height; y++) {
            int row = y * stride;
            for (int x = 0; x < width; x++) {
                int offset = row + (x * channels);
                int red = pixels[offset];
                int green = pixels[offset + 1];
                int blue = pixels[offset + 2];
                int value = (red * 299 + green * 587 + blue * 114) / 1000;
                
                if (channels == 4) {
                    int alpha = pixels[offset + 3];
                    value = (value * alpha + 255 * (255 - alpha)) / 255;
                }
                
                if (value < 0)
                    value = 0;
                else if (value > 255)
                    value = 255;
                
                if (value < min_luminance)
                    min_luminance = value;
                if (value > max_luminance)
                    max_luminance = value;
                
                luminance[index++] = (uint8) value;
                histogram[value]++;
            }
        }
        
        // Use a low percentile so sparse text does not disappear.  If the percentile method
        // selects only the background (a nearly uniform image with a tiny amount of text),
        // fall back to the actual luminance range.
        int cutoff = pixel_count / 200; // 0.5%
        int low = 0;
        int high = 255;
        int cumulative = 0;
        
        for (int ctr = 0; ctr < 256; ctr++) {
            cumulative += histogram[ctr];
            if (cumulative >= cutoff) {
                low = ctr;
                break;
            }
        }
        
        cumulative = 0;
        for (int ctr = 255; ctr >= 0; ctr--) {
            cumulative += histogram[ctr];
            if (cumulative >= cutoff) {
                high = ctr;
                break;
            }
        }
        
        if (high - low < 16) {
            low = min_luminance;
            high = max_luminance;
        }
        
        int range = high - low;
        if (range < 8) {
            // Essentially a flat image: leave it alone rather than amplifying noise.
            low = 0;
            high = 255;
            range = 255;
        }
        
        Gdk.Pixbuf result = new Gdk.Pixbuf(Gdk.Colorspace.RGB, false, 8, width, height);
        unowned uint8[] output = result.get_pixels();
        int output_stride = result.get_rowstride();
        
        index = 0;
        for (int y = 0; y < height; y++) {
            int row = y * output_stride;
            for (int x = 0; x < width; x++) {
                int value = ((luminance[index++] - low) * 255) / range;
                if (value < 0)
                    value = 0;
                else if (value > 255)
                    value = 255;
                
                int offset = row + (x * 3);
                output[offset] = (uint8) value;
                output[offset + 1] = (uint8) value;
                output[offset + 2] = (uint8) value;
            }
        }
        
        return result;
    }
    
    private OcrLine[]? run_tesseract(string image_path, string language, string psm) {
        string[] argv = {
            "tesseract",
            image_path,
            "stdout",
            "-l",
            language,
            "--oem",
            "1",
            "--psm",
            psm,
            "--dpi",
            "300",
            "tsv"
        };
        
        string standard_output;
        string standard_error;
        int wait_status = 0;
        bool launched;
        try {
            launched = Process.spawn_sync(null, argv, null, SpawnFlags.SEARCH_PATH,
                null, out standard_output, out standard_error, out wait_status);
        } catch (SpawnError err) {
            debug("Unable to run tesseract: %s", err.message);
            
            return null;
        }
        
        if (!launched || wait_status != 0) {
            debug("Tesseract exited with status %d for %s", wait_status, image_path);
            
            return null;
        }
        
        return parse_tsv(standard_output);
    }
    
    private OcrLine[]? parse_tsv(string raw) {
        OcrLineCollector collector = new OcrLineCollector();
        
        OcrLine? current = null;
        string last_line_key = "";
        bool first_word_on_line = true;
        double confidence_sum = 0.0;
        int confidence_count = 0;
        int word_count = 0;
        
        foreach (string raw_line in raw.split("\n")) {
            string line = raw_line.strip();
            if (line == "")
                continue;
            
            string[] fields = line.split("\t");
            if (fields.length < 12)
                continue;
            
            int level;
            if (!int.try_parse(fields[0].strip(), out level) || level != 5)
                continue; // only word rows (level 5)
            
            string word = fields[11].strip();
            if (word == "")
                continue;
            
            string line_key = "%s/%s/%s/%s".printf(fields[1], fields[2], fields[3], fields[4]);
            if (line_key != last_line_key) {
                if (current != null)
                    finish_line(current, collector, confidence_sum, confidence_count, word_count);
                
                current = new OcrLine();
                current.text = "";
                current.confidence = 0.0;
                current.x = double.MAX;
                current.y = double.MAX;
                current.width = 0.0;
                current.height = 0.0;
                
                last_line_key = line_key;
                first_word_on_line = true;
                confidence_sum = 0.0;
                confidence_count = 0;
                word_count = 0;
            } else if (!first_word_on_line) {
                current.text += " ";
            }
            
            current.text += word;
            first_word_on_line = false;
            word_count++;
            
            double left = 0.0;
            double top = 0.0;
            double width = 0.0;
            double height = 0.0;
            if (double.try_parse(fields[6].strip(), out left)
                && double.try_parse(fields[7].strip(), out top)
                && double.try_parse(fields[8].strip(), out width)
                && double.try_parse(fields[9].strip(), out height)) {
                double right = left + width;
                double bottom = top + height;
                if (left < current.x)
                    current.x = left;
                if (top < current.y)
                    current.y = top;
                if (right > current.x + current.width)
                    current.width = right - current.x;
                if (bottom > current.y + current.height)
                    current.height = bottom - current.y;
            }
            
            double word_confidence;
            if (double.try_parse(fields[10].strip(), out word_confidence) && word_confidence > 0.0) {
                confidence_sum += word_confidence;
                confidence_count++;
            }
        }
        
        if (current != null)
            finish_line(current, collector, confidence_sum, confidence_count, word_count);
        
        return (collector.size() > 0) ? collector.to_array() : null;
    }
    
    private void finish_line(OcrLine line, OcrLineCollector collector, double confidence_sum,
        int confidence_count, int word_count) {
        line.text = line.text.strip();
        if (line.text == "" || word_count == 0)
            return;
        
        line.confidence = (confidence_count > 0) ? confidence_sum / confidence_count : 0.0;
        if (line.x == double.MAX)
            line.x = 0.0;
        if (line.y == double.MAX)
            line.y = 0.0;
        
        collector.add(line);
    }
    
    private string join_lines(OcrLine[] lines, out double confidence) {
        StringBuilder builder = new StringBuilder();
        double confidence_sum = 0.0;
        int count = 0;
        
        foreach (OcrLine line in lines) {
            if (line.text == "")
                continue;
            
            if (builder.len > 0)
                builder.append_c('\n');
            builder.append(line.text);
            
            if (line.confidence > 0.0) {
                confidence_sum += line.confidence;
                count++;
            }
        }
        
        confidence = (count > 0) ? confidence_sum / count : 0.0;
        
        return builder.str.strip();
    }
    
    private bool is_better_result(string candidate_text, double candidate_confidence,
        string best_text, double best_confidence) {
        if (candidate_text == "")
            return false;
        
        if (best_text == "")
            return true;
        
        if (candidate_confidence > best_confidence + 4.0)
            return true;
        
        // If confidence is close, prefer the layout that found substantially more text.
        if (candidate_confidence + 4.0 >= best_confidence
            && candidate_text.length > (best_text.length * 3) / 2) {
            return true;
        }
        
        return false;
    }
}
