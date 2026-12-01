/* Copyright 2026
 *
 * Local OCR using the system Tesseract executable.
 *
 * Tesseract runs out of process.  This module only prepares an image, parses
 * its TSV output and converts the lines into Spit.MediaAnalysis results.  It
 * never opens the database and never touches GTK from the worker thread.
 *
 * This software is licensed under the GNU Lesser General Public License
 * (version 2.1 or later).  See the COPYING file in this distribution.
 */

extern const string _VERSION;

private const int OCR_TIMEOUT_MS = 60000;
private const int OSD_TIMEOUT_MS = 15000;
private const int OCR_WATCHDOG_MS = 100;
private const int STATUS_TIMEOUT_MS = 5000;
private const int MAX_LONG_EDGE = 2600;
private const int MIN_LONG_EDGE = 1000;
private const int64 MAX_PIXELS = 6000000;
private const string PREP_REVISION = "prep3";
private const string TESSERACT_ENV = "SHOTBETTER_TESSERACT";

public Spit.Module? spit_entry_point(Spit.EntryPointParams *params) {
    params->module_spit_interface = Spit.negotiate_interfaces(
        params->host_min_spit_interface, params->host_max_spit_interface,
        Spit.CURRENT_INTERFACE);

    return (params->module_spit_interface != Spit.UNSUPPORTED_INTERFACE)
        ? new OcrTesseractModule(params->module_file) : null;
}

private class OcrTesseractModule : Object, Spit.Module {
    private Spit.Pluggable[] pluggables = new Spit.Pluggable[0];

    public OcrTesseractModule(GLib.File module_file) {
        pluggables += new OcrTesseractDescriptor(module_file);
    }

    public unowned string get_module_name() {
        return "OCR (Tesseract)";
    }

    public unowned string get_version() {
        return _VERSION;
    }

    public unowned string get_id() {
        return "org.laki.shotbetter.ocr-tesseract";
    }

    public unowned Spit.Pluggable[]? get_pluggables() {
        return pluggables;
    }
}

/**
 * Result of probing the local Tesseract installation.
 */
private class TesseractStatus : Object {
    public string? path = null;
    public string? version = null;
    public string[] languages = new string[0];
    public bool has_osd = false;
    public bool available = false;
}

/**
 * Raw result of one child process run.
 */
private class ProcessResult : Object {
    public string? standard_output = null;
    public string? standard_error = null;
    public int status = -1;
    public bool timed_out = false;
    public string? error = null;

    public string combined() {
        StringBuilder builder = new StringBuilder();
        if (standard_output != null)
            builder.append(standard_output);
        if (standard_error != null) {
            if (builder.len > 0)
                builder.append_c('\n');
            builder.append(standard_error);
        }

        return builder.str;
    }
}

private class OcrTesseractDescriptor : Object, Spit.Pluggable,
    Spit.MediaAnalysis.Descriptor, Spit.MediaAnalysis.ScanKey,
    Spit.Configurable, Spit.ExclusiveGroup {
    public const string ID = "org.laki.shotbetter.ocr.tesseract";
    private const string CONFIG_KEY_LANGUAGE = "language";
    private const string CONFIG_KEY_AUTO = "auto_import";

    private File module_file;
    private Mutex status_mutex = Mutex();
    private TesseractStatus? cached_status = null;

    public OcrTesseractDescriptor(File module_file) {
        this.module_file = module_file;
    }

    public int get_pluggable_interface(int min_host_interface, int max_host_interface) {
        return Spit.negotiate_interfaces(min_host_interface, max_host_interface,
            Spit.MediaAnalysis.CURRENT_INTERFACE);
    }

    public unowned string get_id() {
        return ID;
    }

    public unowned string get_pluggable_name() {
        return _("OCR (Tesseract)");
    }

    public void get_info(out Spit.PluggableInfo info) {
        info = Spit.PluggableInfo();
        info.version = _VERSION;
        info.brief_description =
            _("Recognize text in photos with the local Tesseract engine.");
        info.authors = "Shotbetter contributors";
        info.copyright = "Copyright 2026 Shotbetter contributors";
        info.license = "LGPL-2.1-or-later";
        info.is_license_wordwrapped = false;
        info.website_name = "Shotbetter";
    }

    public void activation(bool enabled) {
        if (!enabled) {
            // Results are transient; the host owns persisted text.
        }
    }

    public Spit.MediaAnalysis.Capabilities get_capabilities() {
        return get_status(false).available
            ? Spit.MediaAnalysis.Capabilities.OCR
            : Spit.MediaAnalysis.Capabilities.NONE;
    }

    public bool supports(Spit.MediaAnalysis.MediaItem item) {
        if (item.is_video)
            return false;

        TesseractStatus status = get_status(false);
        if (!status.available) {
            debug("OCR (Tesseract) unavailable: tesseract or language data not found");

            return false;
        }

        return true;
    }

    public string get_exclusive_group() {
        return "ocr";
    }

    public string get_scan_key() {
        TesseractStatus status = get_status(false);
        string? configured = read_config_string(CONFIG_KEY_LANGUAGE);
        string language = resolve_language(status, configured);
        string version = (status.version != null) ? status.version : "unknown";
        string osd = status.has_osd ? "osd" : "noosd";

        return "tesseract-%s|%s|%s-%s".printf(version, language, PREP_REVISION, osd);
    }

    public Spit.MediaAnalysis.Result[] analyze(Spit.MediaAnalysis.MediaItem item,
        Spit.MediaAnalysis.HostInterface host) throws Error {
        Spit.MediaAnalysis.Result[] results = new Spit.MediaAnalysis.Result[0];

        if (host.is_cancelled())
            return results;

        TesseractStatus status = get_status(false);
        if (!status.available || status.path == null)
            return results;

        string? source_path = item.file.get_path();
        if (source_path == null)
            return results;

        string language = resolve_language(status,
            host.get_config_string(CONFIG_KEY_LANGUAGE, null));

        string? temporary_directory = null;
        string? image_path = null;

        try {
            temporary_directory = DirUtils.make_tmp("shotbetter-ocr-XXXXXX");
            image_path = Path.build_filename(temporary_directory, "input.png");

            host.report_progress(0.05, _("Preparing image"));

            Gdk.Pixbuf? prepared = prepare_image(source_path, item.orientation);
            if (prepared == null)
                return results;

            if (host.is_cancelled())
                return results;

            try {
                prepared.save(image_path, "png", "compression", "1", null);
            } catch (Error err) {
                warning("Unable to write OCR temporary image %s: %s", image_path,
                    err.message);

                return results;
            }

            host.report_progress(0.25, _("Recognizing text"));

            int image_width = 0;
            int image_height = 0;
            Gdk.PixbufFormat? format = Gdk.Pixbuf.get_file_info(image_path, out image_width,
                out image_height);
            if (format == null || image_width <= 0 || image_height <= 0)
                return results;

            // OSD is a second Tesseract pass; only run it when its language data
            // is installed.  A rotated page is corrected and written back before
            // the normal recognition pass, so the stored boxes match display
            // orientation.
            if (status.has_osd && !host.is_cancelled()) {
                host.report_progress(0.20, _("Checking page orientation"));
                int rotation = detect_rotation(status.path, image_path, host);
                if (rotation != 0) {
                    Gdk.Pixbuf? rotated = rotate_prepared(prepared, rotation);
                    if (rotated != null) {
                        try {
                            rotated.save(image_path, "png", "compression", "1", null);
                            prepared = rotated;
                            format = Gdk.Pixbuf.get_file_info(image_path,
                                out image_width, out image_height);
                            if (format == null || image_width <= 0 || image_height <= 0)
                                return results;
                            debug("OCR (Tesseract): corrected page rotation %d for %s",
                                rotation, source_path);
                        } catch (Error err) {
                            warning("Unable to write rotated OCR image %s: %s",
                                image_path, err.message);
                        }
                    }
                }
            }

            OcrTsvLine[] lines = recognize(status.path, image_path, language,
                item.thorough, image_width, image_height, host);

            if (host.is_cancelled())
                return results;

            foreach (OcrTsvLine line in lines) {
                results += Spit.MediaAnalysis.Result.text_block(line.text,
                    line.confidence, line.x, line.y, line.width, line.height, language,
                    line.block_index, line.paragraph_index, line.line_index);
            }

            host.report_progress(1.0, _("Text recognized"));
            debug("OCR (Tesseract): %s: %d line(s), language %s", source_path,
                results.length, language);
        } catch (Error err) {
            if (!host.is_cancelled())
                warning("OCR (Tesseract) failed for %s: %s", source_path, err.message);
        } finally {
            if (image_path != null)
                FileUtils.unlink(image_path);
            if (temporary_directory != null)
                DirUtils.remove(temporary_directory);
        }

        return results;
    }

    public Gtk.Widget create_settings_widget(Spit.HostInterface host) {
        Gtk.VBox box = new Gtk.VBox(false, 8);
        box.set_border_width(6);

        TesseractStatus status = get_status(true);

        Gtk.Label status_label = new Gtk.Label("");
        status_label.set_alignment(0.0f, 0.5f);
        status_label.set_line_wrap(true);

        Gtk.Label languages_label = new Gtk.Label("");
        languages_label.set_alignment(0.0f, 0.5f);
        languages_label.set_line_wrap(true);

        Gtk.HBox language_row = new Gtk.HBox(false, 6);
        Gtk.Label language_caption = new Gtk.Label(_("Language:"));
        Gtk.Entry language_entry = new Gtk.Entry();
        language_row.pack_start(language_caption, false, false, 0);
        language_row.pack_start(language_entry, true, true, 0);

        Gtk.Label validation_label = new Gtk.Label("");
        validation_label.set_alignment(0.0f, 0.5f);
        validation_label.set_line_wrap(true);

        Gtk.CheckButton auto_check = new Gtk.CheckButton.with_label(
            _("Analyze new photos automatically"));
        auto_check.active = host.get_config_bool(CONFIG_KEY_AUTO, true);
        auto_check.toggled.connect(() => {
            host.set_config_bool(CONFIG_KEY_AUTO, auto_check.active);
        });

        Gtk.Button recheck_button = new Gtk.Button.with_label(_("Recheck"));

        Gtk.Label note = new Gtk.Label(
            _("Only one OCR engine can be enabled. Enabling this engine disables the other one."));
        note.set_line_wrap(true);
        note.set_alignment(0.0f, 0.5f);

        box.pack_start(status_label, false, false, 0);
        box.pack_start(languages_label, false, false, 0);
        box.pack_start(language_row, false, false, 0);
        box.pack_start(validation_label, false, false, 0);
        box.pack_start(auto_check, false, false, 0);
        box.pack_start(recheck_button, false, false, 0);
        box.pack_start(note, false, false, 0);

        string? configured = host.get_config_string(CONFIG_KEY_LANGUAGE, null);
        string initial_language = resolve_language(status, configured);
        language_entry.set_text(initial_language);
        if (configured == null || configured.strip() == "")
            host.set_config_string(CONFIG_KEY_LANGUAGE, initial_language);

        update_settings_labels(status_label, languages_label, status);

        language_entry.changed.connect(() => {
            string text = language_entry.get_text().strip();
            if (text == "") {
                validation_label.set_markup(_("A language is required."));

                return;
            }

            if (status.languages.length > 0 && !contains_language(status.languages, text)) {
                validation_label.set_markup(
                    _("Language '%s' is not installed.").printf(GLib.Markup.escape_text(text)));

                return;
            }

            validation_label.set_text("");
            host.set_config_string(CONFIG_KEY_LANGUAGE, text);
        });

        recheck_button.clicked.connect(() => {
            TesseractStatus refreshed = get_status(true);
            update_settings_labels(status_label, languages_label, refreshed);
            status = refreshed;

            string current = language_entry.get_text().strip();
            if (current == "" || (refreshed.languages.length > 0
                && !contains_language(refreshed.languages, current))) {
                validation_label.set_markup(
                    _("Language '%s' is not installed.").printf(
                        GLib.Markup.escape_text(current)));
            } else {
                validation_label.set_text("");
            }
        });

        return box;
    }

    private void update_settings_labels(Gtk.Label status_label, Gtk.Label languages_label,
        TesseractStatus status) {
        if (status.path == null) {
            status_label.set_markup(GLib.Markup.escape_text(
                _("Tesseract not found. Install the tesseract-ocr package.")));
        } else if (status.version == null) {
            status_label.set_markup(GLib.Markup.escape_text(
                _("Tesseract was found at %s but could not be queried.").printf(
                    status.path)));
        } else if (!status.available) {
            status_label.set_markup(GLib.Markup.escape_text(
                _("Tesseract %s found at %s, but no language data is installed.").printf(
                    status.version, status.path)));
        } else {
            status_label.set_markup(GLib.Markup.escape_text(
                _("Tesseract %s at %s").printf(status.version, status.path)));
        }

        if (status.languages.length == 0) {
            languages_label.set_markup(GLib.Markup.escape_text(
                _("Installed languages: none")));
        } else {
            StringBuilder languages = new StringBuilder();
            foreach (string language in status.languages) {
                if (languages.len > 0)
                    languages.append(", ");
                languages.append(language);
            }

            languages_label.set_markup(GLib.Markup.escape_text(
                _("Installed languages: %s").printf(languages.str)));
        }
    }

    /**
     * Runs Tesseract's OSD pass and returns the clockwise correction angle
     * (0/90/180/270).  Low-confidence or unparseable output means "leave the
     * image alone".
     */
    private int detect_rotation(string tesseract, string image_path,
        Spit.MediaAnalysis.HostInterface host) {
        string[] argv = {
            tesseract,
            image_path,
            "stdout",
            "-l",
            "osd",
            "--psm",
            "0"
        };

        ProcessResult result = run_process(argv, host, OSD_TIMEOUT_MS);
        if (result.timed_out || result.status != 0)
            return 0;

        string output = (result.standard_output != null) ? result.standard_output : "";
        int rotation = parse_rotation(output);
        if (rotation == 0)
            return 0;

        return (parse_orientation_confidence(output) >= 0.5) ? rotation : 0;
    }

    private static int parse_rotation(string output) {
        try {
            Regex regex = new Regex("Rotate:\\s*(\\d+)",
                RegexCompileFlags.CASELESS);
            MatchInfo info;
            if (regex.match(output, 0, out info)) {
                int rotation = int.parse(info.fetch(1)) % 360;
                if (rotation == 90 || rotation == 180 || rotation == 270)
                    return rotation;
            }
        } catch (Error err) {
            debug("Unable to parse Tesseract OSD rotation: %s", err.message);
        }

        return 0;
    }

    private static double parse_orientation_confidence(string output) {
        try {
            Regex regex = new Regex("Orientation confidence:\\s*([0-9.]+)",
                RegexCompileFlags.CASELESS);
            MatchInfo info;
            if (regex.match(output, 0, out info))
                return double.parse(info.fetch(1));
        } catch (Error err) {
            debug("Unable to parse Tesseract OSD confidence: %s", err.message);
        }

        return 0.0;
    }

    /**
     * Applies the OSD correction angle to the prepared pixbuf.  The returned
     * pixbuf owns its pixels; the caller writes it to the temporary PNG.
     */
    private static Gdk.Pixbuf? rotate_prepared(Gdk.Pixbuf source, int rotation) {
        switch (rotation) {
            case 90:
                return source.rotate_simple(Gdk.PixbufRotation.CLOCKWISE);

            case 180:
                return source.rotate_simple(Gdk.PixbufRotation.UPSIDEDOWN);

            case 270:
                return source.rotate_simple(Gdk.PixbufRotation.COUNTERCLOCKWISE);

            default:
                return null;
        }
    }

    private OcrTsvLine[] recognize(string tesseract, string image_path,        string language, bool thorough, int image_width, int image_height,
        Spit.MediaAnalysis.HostInterface host) {
        OcrTsvLine[]? best = null;
        double best_score = -1.0;

        int[] modes = thorough ? new int[] { 6, 11 } : new int[] { 3 };

        foreach (int psm in modes) {
            if (host.is_cancelled())
                break;

            string[] argv = {
                tesseract,
                image_path,
                "stdout",
                "-l",
                language,
                "--psm",
                psm.to_string(),
                "tsv"
            };

            ProcessResult result = run_process(argv, host, OCR_TIMEOUT_MS);
            if (result.timed_out) {
                warning("Tesseract timed out after %d seconds for %s",
                    OCR_TIMEOUT_MS / 1000, image_path);

                continue;
            }

            if (result.status != 0) {
                debug("Tesseract exited with status %d for %s: %s", result.status,
                    image_path, safe_diagnostics(result.standard_error));

                continue;
            }

            string output = (result.standard_output != null) ? result.standard_output : "";
            OcrTsvLine[] lines = OcrTsvParser.parse(output, image_width,
                image_height);

            double score = score_lines(lines);
            if (best == null || score > best_score) {
                best = lines;
                best_score = score;
            }
        }

        return (best != null) ? best : new OcrTsvLine[0];
    }

    private static double score_lines(OcrTsvLine[] lines) {
        double score = 0.0;
        foreach (OcrTsvLine line in lines) {
            double confidence = (line.confidence > 0.01) ? line.confidence : 0.01;
            score += line.text.length * confidence;
        }

        return score;
    }

    private static string safe_diagnostics(string? text) {
        if (text == null)
            return "no diagnostics";

        string stripped = text.strip();

        return (stripped != "") ? stripped : "no diagnostics";
    }

    private TesseractStatus get_status(bool force) {
        lock (status_mutex) {
            if (cached_status != null && !force) {
                TesseractStatus current = cached_status;

                return current;
            }

            cached_status = probe_status();
            TesseractStatus refreshed = cached_status;

            return refreshed;
        }
    }

    private TesseractStatus probe_status() {
        TesseractStatus status = new TesseractStatus();
        status.path = find_tesseract();
        if (status.path == null)
            return status;

        ProcessResult version_result = run_process({ status.path, "--version" }, null,
            STATUS_TIMEOUT_MS);
        if (version_result.timed_out || version_result.status != 0)
            return status;

        status.version = parse_version(version_result.combined());

        ProcessResult languages_result = run_process({ status.path, "--list-langs" }, null,
            STATUS_TIMEOUT_MS);
        if (languages_result.timed_out || languages_result.status != 0)
            return status;

        status.languages = parse_languages(languages_result.combined());
        status.has_osd = contains_osd(languages_result.combined());
        status.available = status.languages.length > 0;

        return status;
    }
    
    private static bool contains_osd(string output) {
        foreach (string raw_line in output.split("\n")) {
            if (raw_line.strip() == "osd")
                return true;
        }
        
        return false;
    }

    private static string? parse_version(string output) {
        try {
            Regex regex = new Regex("tesseract\\s+([0-9][^\\s]*)",
                RegexCompileFlags.CASELESS);
            MatchInfo info;
            if (regex.match(output, 0, out info))
                return info.fetch(1);
        } catch (Error err) {
            debug("Unable to parse Tesseract version: %s", err.message);
        }

        return null;
    }

    private static string[] parse_languages(string output) {
        string[] languages = new string[0];

        foreach (string raw_line in output.split("\n")) {
            string line = raw_line.strip();
            if (line == "" || line == "osd")
                continue;

            // The header contains spaces; language names never do.
            if (line.contains(" ") || line.contains(":"))
                continue;

            if (!contains_language(languages, line))
                languages += line;
        }

        return languages;
    }

    private static bool contains_language(string[] languages, string language) {
        foreach (string candidate in languages) {
            if (candidate == language)
                return true;
        }

        return false;
    }

    private static string resolve_language(TesseractStatus status, string? configured) {
        string requested = (configured != null) ? configured.strip() : "";

        if (requested != "" && (status.languages.length == 0
            || contains_language(status.languages, requested))) {
            return requested;
        }

        if (contains_language(status.languages, "eng"))
            return "eng";

        if (status.languages.length > 0)
            return status.languages[0];

        return (requested != "") ? requested : "eng";
    }

    private static string? find_tesseract() {
        string? from_environment = Environment.get_variable(TESSERACT_ENV);
        if (from_environment != null && from_environment.strip() != ""
            && is_executable(from_environment.strip())) {
            return from_environment.strip();
        }

        string? from_path = Environment.find_program_in_path("tesseract");

        return (from_path != null && is_executable(from_path)) ? from_path : null;
    }

    private static bool is_executable(string path) {
        return FileUtils.test(path, FileTest.IS_REGULAR | FileTest.IS_EXECUTABLE);
    }

    /**
     * Reads the language before a HostInterface is available.  ScanKey is
     * queried by the host when a batch starts, before analyze() receives the
     * config API.  This is a read-only fallback; every write still goes through
     * the host config interface.
     */
    private static string? read_config_string(string key) {
        string filename = Path.build_filename(Environment.get_user_config_dir(),
            "shotbetter", "settings.ini");
        GLib.KeyFile keyfile = new GLib.KeyFile();
        try {
            keyfile.load_from_file(filename, GLib.KeyFileFlags.NONE);
            string path = "/apps/shotbetter/analysis/%s/%s".printf(ID, key);

            return keyfile.get_string("shotbetter", path);
        } catch (Error err) {
            return null;
        }
    }

    private Gdk.Pixbuf? prepare_image(string path, int orientation) {
        int source_width = 0;
        int source_height = 0;
        Gdk.PixbufFormat? format = Gdk.Pixbuf.get_file_info(path, out source_width,
            out source_height);
        if (format == null || source_width <= 0 || source_height <= 0)
            return null;

        double scale = 1.0;
        int64 long_edge = int64.max(source_width, source_height);
        if (long_edge > MAX_LONG_EDGE)
            scale = (double) MAX_LONG_EDGE / (double) long_edge;

        int64 pixels = (int64) source_width * (int64) source_height;
        if (scale * scale * pixels > MAX_PIXELS)
            scale = Math.sqrt((double) MAX_PIXELS / (double) pixels);

        int decode_width = int.max(1, (int) (source_width * scale));
        int decode_height = int.max(1, (int) (source_height * scale));

        Gdk.Pixbuf pixbuf;
        try {
            pixbuf = new Gdk.Pixbuf.from_file_at_scale(path, decode_width, decode_height,
                true);
        } catch (Error err) {
            debug("Unable to decode image for OCR: %s", err.message);

            return null;
        }

        Gdk.Pixbuf? oriented = apply_orientation(pixbuf, orientation);
        if (oriented == null)
            return null;

        int current_long_edge = int.max(oriented.get_width(), oriented.get_height());
        if (current_long_edge > 0 && current_long_edge < MIN_LONG_EDGE) {
            double upscale = (double) MIN_LONG_EDGE / (double) current_long_edge;
            int64 target_pixels = (int64) oriented.get_width() * oriented.get_height();
            if (upscale * upscale * target_pixels <= MAX_PIXELS) {
                int target_width = int.max(1, (int) (oriented.get_width() * upscale));
                int target_height = int.max(1, (int) (oriented.get_height() * upscale));
                Gdk.Pixbuf? scaled = oriented.scale_simple(target_width, target_height,
                    Gdk.InterpType.BILINEAR);
                if (scaled != null)
                    oriented = scaled;
            }
        }

        normalize_pixels(oriented);

        return oriented;
    }

    /**
     * Applies the EXIF orientation reported by the host.  gdk-pixbuf exposes
     * the option but does not rotate automatically, so doing it here keeps the
     * normalized line boxes in display orientation.
     */
    private static Gdk.Pixbuf? apply_orientation(Gdk.Pixbuf pixbuf, int orientation) {
        Gdk.Pixbuf? transformed = null;

        switch (orientation) {
            case 2:
                transformed = pixbuf.flip(true);
                break;

            case 3:
                transformed = pixbuf.rotate_simple(Gdk.PixbufRotation.UPSIDEDOWN);
                break;

            case 4:
                transformed = pixbuf.flip(false);
                break;

            case 5: {
                Gdk.Pixbuf? transposed = pixbuf.flip(true);
                if (transposed != null)
                    transformed = transposed.rotate_simple(
                        Gdk.PixbufRotation.COUNTERCLOCKWISE);
                break;
            }

            case 6:
                transformed = pixbuf.rotate_simple(Gdk.PixbufRotation.CLOCKWISE);
                break;

            case 7: {
                Gdk.Pixbuf? transverse = pixbuf.flip(true);
                if (transverse != null)
                    transformed = transverse.rotate_simple(Gdk.PixbufRotation.CLOCKWISE);
                break;
            }

            case 8:
                transformed = pixbuf.rotate_simple(Gdk.PixbufRotation.COUNTERCLOCKWISE);
                break;

            default:
                return pixbuf;
        }

        return (transformed != null) ? transformed : pixbuf;
    }

    /**
     * Converts the image to grayscale and stretches contrast between the first
     * and last percentile.  This is conservative: a mostly uniform image is
     * left unchanged.
     */
    private static void normalize_pixels(Gdk.Pixbuf pixbuf) {
        int channels = pixbuf.get_n_channels();
        if (channels != 2 && channels != 3 && channels != 4)
            return;

        int width = pixbuf.get_width();
        int height = pixbuf.get_height();
        int rowstride = pixbuf.get_rowstride();
        if (width <= 0 || height <= 0)
            return;

        unowned uint8[] pixels = pixbuf.get_pixels_with_length();
        uint[] histogram = new uint[256];
        int64 total = 0;

        for (int y = 0; y < height; y++) {
            int row = y * rowstride;
            for (int x = 0; x < width; x++) {
                int offset = row + x * channels;
                if (channels >= 3) {
                    int luminance = (pixels[offset] * 299 + pixels[offset + 1] * 587
                        + pixels[offset + 2] * 114) / 1000;
                    pixels[offset] = (uint8) luminance;
                    pixels[offset + 1] = (uint8) luminance;
                    pixels[offset + 2] = (uint8) luminance;
                    histogram[luminance]++;
                } else {
                    histogram[pixels[offset]]++;
                }

                total++;
            }
        }

        if (total == 0)
            return;

        uint low_count = (uint) (total / 100);

        int low = 0;
        int high = 255;
        uint cumulative = 0;

        for (int value = 0; value < 256; value++) {
            cumulative += histogram[value];
            if (cumulative >= low_count) {
                low = value;
                break;
            }
        }

        cumulative = 0;
        for (int value = 255; value >= 0; value--) {
            cumulative += histogram[value];
            if (cumulative >= low_count) {
                high = value;
                break;
            }
        }

        if (high <= low || high - low < 8)
            return;

        int range = high - low;
        for (int y = 0; y < height; y++) {
            int row = y * rowstride;
            for (int x = 0; x < width; x++) {
                int offset = row + x * channels;
                int value = int.max(0, int.min(255, ((pixels[offset] - low) * 255) / range));
                pixels[offset] = (uint8) value;
                if (channels >= 3) {
                    pixels[offset + 1] = (uint8) value;
                    pixels[offset + 2] = (uint8) value;
                }
            }
        }
    }
}

/**
 * Runs one process with a bounded timeout.  When host is supplied, host
 * cancellation also stops the process.  communicate_utf8() kills the child when
 * its Cancellable is cancelled.
 */
private ProcessResult run_process(string[] argv, Spit.MediaAnalysis.HostInterface? host,
    int timeout_ms) {
    ProcessResult result = new ProcessResult();
    Cancellable cancellable = new Cancellable();
    ProcessWatchdog watchdog = new ProcessWatchdog(cancellable, host, timeout_ms);
    Thread<void*> watchdog_thread = new Thread<void*>("Shotbetter OCR watchdog", () => {
        watchdog.run();

        return null;
    });

    bool launched = false;

    try {
        GLib.Subprocess process = new GLib.Subprocess.newv(argv,
            GLib.SubprocessFlags.STDOUT_PIPE | GLib.SubprocessFlags.STDERR_PIPE);
        launched = true;

        try {
            process.communicate_utf8(null, cancellable, out result.standard_output,
                out result.standard_error);
        } finally {
            if (!cancellable.is_cancelled() && process.get_if_exited())
                result.status = process.get_exit_status();
        }
    } catch (Error err) {
        if (!cancellable.is_cancelled())
            result.error = err.message;
    } finally {
        watchdog.stop();
        watchdog_thread.join();
    }

    result.timed_out = watchdog.timed_out();
    if (!launched && result.error == null)
        result.error = "unable to start process";

    return result;
}

private class ProcessWatchdog : Object {
    private Mutex mutex = Mutex();
    private bool stopped = false;
    private bool timed_out_flag = false;
    private Cancellable cancellable;
    private Spit.MediaAnalysis.HostInterface? host;
    private int timeout_ms;

    public ProcessWatchdog(Cancellable cancellable,
        Spit.MediaAnalysis.HostInterface? host, int timeout_ms) {
        this.cancellable = cancellable;
        this.host = host;
        this.timeout_ms = timeout_ms;
    }

    public void stop() {
        lock (mutex)
            stopped = true;
    }

    public bool timed_out() {
        lock (mutex)
            return timed_out_flag;
    }

    public void run() {
        int elapsed_ms = 0;

        while (true) {
            bool finished;
            lock (mutex)
                finished = stopped;

            if (finished || cancellable.is_cancelled())
                return;

            if (host != null && host.is_cancelled()) {
                cancellable.cancel();

                return;
            }

            if (elapsed_ms >= timeout_ms) {
                lock (mutex)
                    timed_out_flag = true;

                cancellable.cancel();

                return;
            }

            Thread.usleep(OCR_WATCHDOG_MS * 1000);
            elapsed_ms += OCR_WATCHDOG_MS;
        }
    }
}
