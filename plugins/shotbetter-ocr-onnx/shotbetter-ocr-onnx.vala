/* Copyright 2026
 *
 * Local OCR using the out-of-process shotbetter-ocrd helper.
 *
 * This plugin only runs the helper and converts its JSON output into
 * Spit.MediaAnalysis results.  It never opens the database and never touches
 * GTK from the worker thread.  All inference, model licensing and native
 * dependencies stay outside the Vala host.
 *
 * This software is licensed under the GNU Lesser General Public License
 * (version 2.1 or later).  See the COPYING file in this distribution.
 */

extern const string _VERSION;

private const int OCR_TIMEOUT_MS = 60000;
private const int OCR_WATCHDOG_MS = 100;
// The probe loads the detector and recogniser once, so a large model pack can
// take noticeably longer than a pure version query.  The result is cached for
// the rest of the session.
private const int PROBE_TIMEOUT_MS = 30000;
private const string HELPER_NAME = "shotbetter-ocrd";
private const string HELPER_ENV = "SHOTBETTER_OCRD";
private const string MODELS_ENV = "SHOTBETTER_OCR_MODELS";
private const string PREP_REVISION = "prep1";

public Spit.Module? spit_entry_point(Spit.EntryPointParams *params) {
    params->module_spit_interface = Spit.negotiate_interfaces(
        params->host_min_spit_interface, params->host_max_spit_interface,
        Spit.CURRENT_INTERFACE);

    return (params->module_spit_interface != Spit.UNSUPPORTED_INTERFACE)
        ? new OcrOnnxModule(params->module_file) : null;
}

private class OcrOnnxModule : Object, Spit.Module {
    private Spit.Pluggable[] pluggables = new Spit.Pluggable[0];

    public OcrOnnxModule(GLib.File module_file) {
        pluggables += new OcrOnnxDescriptor(module_file);
    }

    public unowned string get_module_name() {
        return "OCR (ONNX)";
    }

    public unowned string get_version() {
        return _VERSION;
    }

    public unowned string get_id() {
        return "org.laki.shotbetter.ocr-onnx";
    }

    public unowned Spit.Pluggable[]? get_pluggables() {
        return pluggables;
    }
}

/**
 * Result of probing the helper and its model pack.
 */
private class OcrStatus : Object {
    public string? helper_path = null;
    public string? tier = null;
    public string? pack_path = null;
    public string? model_id = null;
    public string? language = null;
    public string? license = null;
    public string? opencv_version = null;
    public string? onnxruntime_version = null;
    public string? error = null;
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
}

private class OcrOnnxDescriptor : Object, Spit.Pluggable,
    Spit.MediaAnalysis.Descriptor, Spit.MediaAnalysis.ScanKey,
    Spit.Configurable, Spit.ExclusiveGroup {
    public const string ID = "org.laki.shotbetter.ocr.onnx";
    private const string CONFIG_KEY_AUTO = "auto_import";
    private const string CONFIG_KEY_TIER = "tier";
    private const string DEFAULT_TIER = "medium";
    private static string[] TIERS = { "low", "medium", "high" };

    private File module_file;
    private Mutex status_mutex = Mutex();
    private OcrStatus? cached_status = null;

    public OcrOnnxDescriptor(File module_file) {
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
        return _("OCR (ONNX)");
    }

    public void get_info(out Spit.PluggableInfo info) {
        info = Spit.PluggableInfo();
        info.version = _VERSION;
        info.brief_description =
            _("Recognize text in photos with a local ONNX model pack.");
        info.authors = "Shotbetter contributors";
        info.copyright = "Copyright 2026 Shotbetter contributors";
        info.license = "LGPL-2.1-or-later";
        info.is_license_wordwrapped = false;
        info.website_name = "Shotbetter";
    }

    public void activation(bool enabled) {
        // Every analysis starts a fresh helper process, so there is nothing
        // long-lived to release.  Model files are opened read-only by the helper.
    }

    public Spit.MediaAnalysis.Capabilities get_capabilities() {
        return get_status(false).available
            ? Spit.MediaAnalysis.Capabilities.OCR
            : Spit.MediaAnalysis.Capabilities.NONE;
    }

    public bool supports(Spit.MediaAnalysis.MediaItem item) {
        if (item.is_video)
            return false;

        if (item.width < 16 || item.height < 16)
            return false;

        OcrStatus status = get_status(false);
        if (!status.available) {
            debug("OCR (ONNX) unavailable: %s", status.error ?? "helper or model pack missing");

            return false;
        }

        return true;
    }

    public string get_exclusive_group() {
        return "ocr";
    }

    public string get_scan_key() {
        OcrStatus status = get_status(false);
        if (!status.available || status.model_id == null)
            return "onnx-unavailable";

        string language = (status.language != null) ? status.language : "unknown";
        string tier = (status.tier != null) ? status.tier : DEFAULT_TIER;

        return "onnx-%s-%s|%s|%s".printf(tier, status.model_id, language,
            PREP_REVISION);
    }

    public Spit.MediaAnalysis.Result[] analyze(Spit.MediaAnalysis.MediaItem item,
        Spit.MediaAnalysis.HostInterface host) throws Error {
        Spit.MediaAnalysis.Result[] results = new Spit.MediaAnalysis.Result[0];

        if (host.is_cancelled())
            return results;

        OcrStatus status = get_status(false);
        string? helper = status.helper_path;
        if (!status.available || helper == null)
            return results;

        string? path = item.file.get_path();
        if (path == null)
            return results;

        string tier = (status.tier != null) ? status.tier : get_tier();
        string? models_directory = find_tier_directory(tier);
        string? module_directory = get_module_directory();

        string[] argv = { helper };

        if (models_directory != null) {
            argv += "--models";
            argv += models_directory;
        }

        if (module_directory != null) {
            argv += "--module-dir";
            argv += module_directory;
        }

        if (!item.thorough)
            argv += "--fast";

        argv += path;

        host.report_progress(0.05, _("Recognizing text"));

        ProcessResult process_result = run_process(argv, host, OCR_TIMEOUT_MS);

        if (host.is_cancelled())
            return results;

        if (process_result.timed_out) {
            warning("OCR (ONNX) timed out after %d seconds for %s",
                OCR_TIMEOUT_MS / 1000, path);

            return results;
        }

        if (process_result.status == 3) {
            // Missing models are a normal "feature not installed" condition.
            debug("OCR (ONNX) unavailable for %s: %s", path,
                safe_diagnostics(process_result.standard_error));

            return results;
        }

        if (process_result.status == 4) {
            warning("OCR (ONNX) could not read %s: %s", path,
                safe_diagnostics(process_result.standard_error));

            return results;
        }

        if (process_result.status != 0) {
            warning("OCR (ONNX) helper exited with status %d for %s: %s",
                process_result.status, path,
                safe_diagnostics(process_result.standard_error));

            return results;
        }

        if (process_result.standard_output == null)
            return results;

        results = parse_results(process_result.standard_output, path);

        host.report_progress(1.0, _("Text recognized"));
        debug("OCR (ONNX): %s: %d line(s)", path, results.length);

        return results;
    }

    public Gtk.Widget create_settings_widget(Spit.HostInterface host) {
        Gtk.VBox box = new Gtk.VBox(false, 8);
        box.set_border_width(6);

        OcrStatus status = get_status(true);

        Gtk.HBox tier_row = new Gtk.HBox(false, 6);
        Gtk.Label tier_caption = new Gtk.Label(_("Model tier:"));
        Gtk.ComboBox tier_combo = new Gtk.ComboBox();
        Gtk.ListStore tier_store = new Gtk.ListStore(1, typeof(string));
        tier_combo.set_model(tier_store);
        Gtk.CellRendererText tier_renderer = new Gtk.CellRendererText();
        tier_combo.pack_start(tier_renderer, true);
        tier_combo.add_attribute(tier_renderer, "text", 0);
        tier_combo.set_tooltip_text(
            _("Low is fastest, Medium balances size and accuracy, High uses the server models"));

        string[] tier_labels = {
            _("Low (fastest)"),
            _("Medium (balanced)"),
            _("High (best accuracy)")
        };
        for (int ctr = 0; ctr < TIERS.length; ctr++) {
            Gtk.TreeIter iter;
            tier_store.append(out iter);
            tier_store.set(iter, 0, tier_labels[ctr]);
        }

        string selected_tier = (status.tier != null) ? status.tier : DEFAULT_TIER;
        for (int ctr = 0; ctr < TIERS.length; ctr++) {
            if (TIERS[ctr] == selected_tier) {
                tier_combo.set_active(ctr);

                break;
            }
        }

        tier_row.pack_start(tier_caption, false, false, 0);
        tier_row.pack_start(tier_combo, true, true, 0);

        Gtk.Label helper_label = new Gtk.Label("");
        helper_label.set_alignment(0.0f, 0.5f);
        helper_label.set_line_wrap(true);

        Gtk.Label pack_label = new Gtk.Label("");
        pack_label.set_alignment(0.0f, 0.5f);
        pack_label.set_line_wrap(true);

        Gtk.Label versions_label = new Gtk.Label("");
        versions_label.set_alignment(0.0f, 0.5f);
        versions_label.set_line_wrap(true);

        Gtk.Label languages_label = new Gtk.Label("");
        languages_label.set_alignment(0.0f, 0.5f);
        languages_label.set_line_wrap(true);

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

        box.pack_start(tier_row, false, false, 0);
        box.pack_start(helper_label, false, false, 0);
        box.pack_start(pack_label, false, false, 0);
        box.pack_start(versions_label, false, false, 0);
        box.pack_start(languages_label, false, false, 0);
        box.pack_start(auto_check, false, false, 0);
        box.pack_start(recheck_button, false, false, 0);
        box.pack_start(note, false, false, 0);

        update_settings_labels(helper_label, pack_label, versions_label, languages_label,
            status);

        recheck_button.clicked.connect(() => {
            OcrStatus refreshed = get_status(true);
            update_settings_labels(helper_label, pack_label, versions_label,
                languages_label, refreshed);
        });

        tier_combo.changed.connect(() => {
            int active = tier_combo.get_active();
            if (active < 0 || active >= TIERS.length)
                return;

            host.set_config_string(CONFIG_KEY_TIER, TIERS[active]);
            invalidate_status();

            OcrStatus refreshed = get_status(true);
            update_settings_labels(helper_label, pack_label, versions_label,
                languages_label, refreshed);
        });

        return box;
    }

    private void update_settings_labels(Gtk.Label helper_label, Gtk.Label pack_label,
        Gtk.Label versions_label, Gtk.Label languages_label, OcrStatus status) {
        helper_label.set_markup(GLib.Markup.escape_text(status.helper_path != null
            ? _("Helper: %s").printf(status.helper_path)
            : _("Helper not found. Install shotbetter-ocrd or set SHOTBETTER_OCRD.")));

        if (status.available && status.pack_path != null) {
            pack_label.set_markup(GLib.Markup.escape_text(
                _("Model pack (%s): %s (%s, language %s)").printf(
                    status.tier ?? "unknown", status.pack_path,
                    status.model_id ?? "unknown", status.language ?? "unknown")));
        } else {
            string tier = (status.tier != null) ? status.tier : DEFAULT_TIER;
            pack_label.set_markup(GLib.Markup.escape_text(
                _("Model pack for the %s tier not found. Install it under %s or set SHOTBETTER_OCR_MODELS.")
                    .printf(tier, "~/.local/share/shotbetter/models/ocr/")));
        }

        StringBuilder versions = new StringBuilder();
        if (status.opencv_version != null)
            versions.append(_("OpenCV %s").printf(status.opencv_version));
        if (status.onnxruntime_version != null) {
            if (versions.len > 0)
                versions.append(", ");
            versions.append(_("ONNX Runtime %s").printf(status.onnxruntime_version));
        }
        if (versions.len == 0)
            versions.append(_("Versions unavailable"));
        versions_label.set_markup(GLib.Markup.escape_text(versions.str));

        if (status.available && status.language != null) {
            languages_label.set_markup(GLib.Markup.escape_text(
                _("Languages: %s").printf(status.language)));
        } else {
            languages_label.set_markup(GLib.Markup.escape_text(
                _("Languages: none (no valid model pack)")));
        }
    }

    private Spit.MediaAnalysis.Result[] parse_results(string json, string path) {
        Spit.MediaAnalysis.Result[] results = new Spit.MediaAnalysis.Result[0];

        Json.Parser parser = new Json.Parser();
        try {
            parser.load_from_data(json);
        } catch (Error err) {
            warning("Unable to parse OCR helper output for %s: %s", path, err.message);

            return results;
        }

        Json.Node? root_node = parser.get_root();
        if (root_node == null || root_node.get_node_type() != Json.NodeType.OBJECT)
            return results;

        Json.Object? root = root_node.get_object();
        if (root == null)
            return results;

        string? language = root.get_string_member_with_default("language", "");
        if (language != null && language == "")
            language = null;

        Json.Array? lines = root.get_array_member("lines");
        if (lines == null)
            return results;

        for (uint ctr = 0; ctr < lines.get_length(); ctr++) {
            if (lines.get_element(ctr).get_node_type() != Json.NodeType.OBJECT)
                continue;

            Json.Object line = lines.get_object_element(ctr);

            string text = line.get_string_member_with_default("text", "");
            if (text.strip() == "")
                continue;

            double x = line.get_double_member_with_default("x", -1.0);
            double y = line.get_double_member_with_default("y", -1.0);
            double width = line.get_double_member_with_default("w", 0.0);
            double height = line.get_double_member_with_default("h", 0.0);
            if (x < 0.0 || y < 0.0 || width <= 0.0 || height <= 0.0)
                continue;

            double confidence = line.get_double_member_with_default("confidence", 0.0);
            int block_index = (int) line.get_int_member_with_default("block", -1);
            int paragraph_index = (int) line.get_int_member_with_default("paragraph", -1);
            int line_index = (int) line.get_int_member_with_default("line", -1);

            results += Spit.MediaAnalysis.Result.text_block(text, confidence, x, y,
                width, height, language, block_index, paragraph_index, line_index);
        }

        return results;
    }

    private OcrStatus get_status(bool force) {
        lock (status_mutex) {
            if (cached_status != null && !force) {
                OcrStatus current = cached_status;

                return current;
            }

            cached_status = probe_status();
            OcrStatus refreshed = cached_status;

            return refreshed;
        }
    }

    private OcrStatus probe_status() {
        OcrStatus status = new OcrStatus();
        status.tier = get_tier();
        status.helper_path = find_helper();
        if (status.helper_path == null) {
            status.error = "%s not found".printf(HELPER_NAME);

            return status;
        }

        string? models_directory = find_tier_directory(status.tier);
        if (models_directory == null) {
            status.error = _("The %s model tier is not installed.").printf(status.tier);

            return status;
        }

        string[] argv = { status.helper_path, "--probe", "--models", models_directory };
        string? module_directory = get_module_directory();
        if (module_directory != null) {
            argv += "--module-dir";
            argv += module_directory;
        }

        ProcessResult result = run_process(argv, null, PROBE_TIMEOUT_MS);
        if (result.timed_out) {
            status.error = "helper probe timed out";

            return status;
        }

        if (result.status != 0 || result.standard_output == null) {
            status.error = safe_diagnostics(result.standard_error);

            return status;
        }

        Json.Parser parser = new Json.Parser();
        try {
            parser.load_from_data(result.standard_output);
        } catch (Error err) {
            status.error = "invalid helper status: " + err.message;

            return status;
        }

        Json.Node? root_node = parser.get_root();
        if (root_node == null || root_node.get_node_type() != Json.NodeType.OBJECT) {
            status.error = "helper status was not an object";

            return status;
        }

        Json.Object? root = root_node.get_object();
        if (root == null) {
            status.error = "helper status was not an object";

            return status;
        }

        string opencv = root.get_string_member_with_default("opencv", "");
        string onnxruntime = root.get_string_member_with_default("onnxruntime", "");
        string pack_path = root.get_string_member_with_default("pack", "");
        string error = root.get_string_member_with_default("error", "");

        status.opencv_version = (opencv != "") ? opencv : null;
        status.onnxruntime_version = (onnxruntime != "") ? onnxruntime : null;
        status.pack_path = (pack_path != "") ? pack_path : null;
        status.error = (error != "") ? error : null;
        status.available = root.get_boolean_member_with_default("available", false);

        if (status.available) {
            string model_id = root.get_string_member_with_default("model_id", "");
            string language = root.get_string_member_with_default("language", "");
            string license = root.get_string_member_with_default("license", "");

            status.model_id = (model_id != "") ? model_id : null;
            status.language = (language != "") ? language : null;
            status.license = (license != "") ? license : null;

            if (status.model_id == null) {
                status.available = false;
                status.error = "helper reported no model_id";
            }
        }

        return status;
    }

    private string? find_helper() {
        string? from_environment = Environment.get_variable(HELPER_ENV);
        if (from_environment != null && from_environment.strip() != ""
            && is_executable(from_environment.strip())) {
            return from_environment.strip();
        }

        string? module_directory = get_module_directory();
        if (module_directory != null) {
            string sibling = Path.build_filename(module_directory, HELPER_NAME);
            if (is_executable(sibling))
                return sibling;

            string? plugins_directory = Path.get_dirname(module_directory);
            string? root_directory = (plugins_directory != null)
                ? Path.get_dirname(plugins_directory) : null;
            if (root_directory != null) {
                string source_tree = Path.build_filename(root_directory, "ocrd", HELPER_NAME);
                if (is_executable(source_tree))
                    return source_tree;
            }
        }

        string[] installed = {
            "/usr/lib/shotbetter/plugins/builtin/" + HELPER_NAME,
            "/usr/lib/shotbetter/" + HELPER_NAME,
            "/usr/libexec/shotbetter/" + HELPER_NAME,
            "/usr/local/lib/shotbetter/" + HELPER_NAME
        };

        foreach (string candidate in installed) {
            if (is_executable(candidate))
                return candidate;
        }

        string? from_path = Environment.find_program_in_path(HELPER_NAME);
        if (from_path != null && is_executable(from_path))
            return from_path;

        return null;
    }

    /**
     * Returns the selected tier's pack directory.  A custom pack pointed at by
     * SHOTBETTER_OCR_MODELS overrides the tier layout; otherwise the pack must
     * live in <base>/<tier>/ so switching tiers cannot silently use the wrong
     * model.
     */
    private string? find_tier_directory(string tier) {
        string? from_environment = Environment.get_variable(MODELS_ENV);
        if (from_environment != null && from_environment.strip() != "") {
            string directory = from_environment.strip();
            if (is_pack_directory(directory))
                return directory;

            string candidate = Path.build_filename(directory, tier);
            if (is_pack_directory(candidate))
                return candidate;

            return null;
        }

        foreach (string directory in find_model_bases()) {
            string candidate = Path.build_filename(directory, tier);
            if (is_pack_directory(candidate))
                return candidate;
        }

        return null;
    }

    private string[] find_model_bases() {
        string[] bases = new string[0];

        string? module_directory = get_module_directory();
        if (module_directory != null) {
            string module_models = Path.build_filename(module_directory, "models");
            if (FileUtils.test(module_models, FileTest.IS_DIR))
                bases += module_models;

            string? plugins_directory = Path.get_dirname(module_directory);
            string? root_directory = (plugins_directory != null)
                ? Path.get_dirname(plugins_directory) : null;
            if (root_directory != null) {
                string source_tree = Path.build_filename(root_directory, "ocrd", "models");
                if (FileUtils.test(source_tree, FileTest.IS_DIR))
                    bases += source_tree;
            }
        }

        string home_models = Path.build_filename(Environment.get_home_dir(), ".local",
            "share", "shotbetter", "models", "ocr");
        if (FileUtils.test(home_models, FileTest.IS_DIR))
            bases += home_models;

        foreach (string candidate in new string[] {
            "/usr/local/share/shotbetter/models/ocr",
            "/usr/share/shotbetter/models/ocr"
        }) {
            if (FileUtils.test(candidate, FileTest.IS_DIR))
                bases += candidate;
        }

        return bases;
    }

    private static bool is_pack_directory(string path) {
        return FileUtils.test(Path.build_filename(path, "pack.json"),
            FileTest.IS_REGULAR);
    }

    private string get_tier() {
        string? configured = read_config_string(CONFIG_KEY_TIER);
        if (configured == null)
            return DEFAULT_TIER;

        string tier = configured.strip();
        foreach (string candidate in TIERS) {
            if (candidate == tier)
                return candidate;
        }

        return DEFAULT_TIER;
    }

    /**
     * Reads a setting before a HostInterface is available.  ScanKey is queried
     * by the host when a batch starts, before analyze() receives the config
     * API.  This is read-only; writes still go through the host.
     */
    private static string? read_config_string(string key) {
        string filename = Path.build_filename(Environment.get_user_config_dir(),
            "shotbetter", "settings.ini");
        GLib.KeyFile keyfile = new GLib.KeyFile();
        try {
            keyfile.load_from_file(filename, GLib.KeyFileFlags.NONE);
            // Configurable settings are namespaced by the extension point's
            // config domain, which is "analysis" for media analyzers.
            string path = "/apps/shotbetter/analysis/%s/%s".printf(ID, key);

            return keyfile.get_string("shotbetter", path);
        } catch (Error err) {
            return null;
        }
    }

    private void invalidate_status() {
        lock (status_mutex)
            cached_status = null;
    }

    private string? get_module_directory() {
        File? parent = module_file.get_parent();
        if (parent == null)
            return null;

        return parent.get_path();
    }

    private bool is_executable(string path) {
        return FileUtils.test(path, FileTest.IS_REGULAR | FileTest.IS_EXECUTABLE);
    }
}

private ProcessResult run_process(string[] argv, Spit.MediaAnalysis.HostInterface? host,
    int timeout_ms) {
    ProcessResult result = new ProcessResult();
    Cancellable cancellable = new Cancellable();
    OcrWatchdog watchdog = new OcrWatchdog(cancellable, host, timeout_ms);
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

private static string safe_diagnostics(string? text) {
    if (text == null)
        return "no diagnostics";

    string stripped = text.strip();

    return (stripped != "") ? stripped : "no diagnostics";
}

private class OcrWatchdog : Object {
    private Mutex mutex = Mutex();
    private bool stopped = false;
    private bool timed_out_flag = false;
    private Cancellable cancellable;
    private Spit.MediaAnalysis.HostInterface? host;
    private int timeout_ms;

    public OcrWatchdog(Cancellable cancellable,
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
