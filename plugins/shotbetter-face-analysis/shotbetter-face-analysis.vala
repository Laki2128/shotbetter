/* Copyright 2026
 *
 * Local face detection and embedding provider for Shotbetter.
 *
 * This plugin runs the out-of-process shotbetter-faced helper and converts its
 * JSON output into Spit.MediaAnalysis.Result objects.  It never opens the
 * database and never touches GTK; persistence and clustering belong to the
 * host.
 *
 * This software is licensed under the GNU Lesser General Public License
 * (version 2.1 or later).  See the COPYING file in this distribution.
 */

extern const string _VERSION;

private const int FACE_ANALYSIS_TIMEOUT_MS = 60000;
private const int FACE_ANALYSIS_WATCHDOG_MS = 100;

public Spit.Module? spit_entry_point(Spit.EntryPointParams *params) {
    params->module_spit_interface = Spit.negotiate_interfaces(
        params->host_min_spit_interface, params->host_max_spit_interface,
        Spit.CURRENT_INTERFACE);
    
    return (params->module_spit_interface != Spit.UNSUPPORTED_INTERFACE)
        ? new FaceAnalysisModule(params->module_file) : null;
}

private class FaceAnalysisModule : Object, Spit.Module {
    private Spit.Pluggable[] pluggables = new Spit.Pluggable[0];
    
    public FaceAnalysisModule(GLib.File module_file) {
        pluggables += new FaceAnalysisDescriptor(module_file);
    }
    
    public unowned string get_module_name() {
        return "Face Analysis";
    }
    
    public unowned string get_version() {
        return _VERSION;
    }
    
    public unowned string get_id() {
        return "org.laki.shotbetter.face-analysis";
    }
    
    public unowned Spit.Pluggable[]? get_pluggables() {
        return pluggables;
    }
}

private class FaceAnalysisDescriptor : Object, Spit.Pluggable,
    Spit.MediaAnalysis.Descriptor {
    public const string ID = "org.laki.shotbetter.face-analysis.detector";
    
    private const string HELPER_NAME = "shotbetter-faced";
    private const string MODELS_ENV = "SHOTBETTER_FACE_MODELS";
    private const string HELPER_ENV = "SHOTBETTER_FACED";
    
    private File module_file;
    
    public FaceAnalysisDescriptor(File module_file) {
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
        return "Face Analysis";
    }
    
    public void get_info(out Spit.PluggableInfo info) {
        info = Spit.PluggableInfo();
        info.version = _VERSION;
        info.brief_description =
            "Detect faces and create local embeddings for the People view.";
        info.authors = "Shotbetter contributors";
        info.copyright = "Copyright 2026 Shotbetter contributors";
        info.license = "LGPL-2.1-or-later";
        info.is_license_wordwrapped = false;
        info.website_name = "Shotbetter";
    }
    
    public void activation(bool enabled) {
        // Every analysis starts a fresh helper process, so there is nothing to release.
    }
    
    public Spit.MediaAnalysis.Capabilities get_capabilities() {
        return Spit.MediaAnalysis.Capabilities.FACES;
    }
    
    public bool supports(Spit.MediaAnalysis.MediaItem item) {
        if (item.is_video)
            return false;
        
        // Tiny images cannot contain a useful face at the helper's minimum size.
        if (item.width < 40 || item.height < 40)
            return false;
        
        if (find_helper() == null) {
            debug("Face analysis unavailable: %s not found", HELPER_NAME);
            
            return false;
        }
        
        return true;
    }
    
    public Spit.MediaAnalysis.Result[] analyze(Spit.MediaAnalysis.MediaItem item,
        Spit.MediaAnalysis.HostInterface host) throws Error {
        Spit.MediaAnalysis.Result[] results = new Spit.MediaAnalysis.Result[0];
        
        if (host.is_cancelled())
            return results;
        
        string? helper = find_helper();
        if (helper == null) {
            debug("Face analysis unavailable: %s not found", HELPER_NAME);
            
            return results;
        }
        
        string? path = item.file.get_path();
        if (path == null)
            return results;
        
        string[] argv = {
            helper,
            "--models",
            find_models_dir(),
            path
        };
        
        host.report_progress(0.05, "Detecting faces");
        
        Cancellable cancellable = new Cancellable();
        FaceAnalysisWatchdog watchdog = new FaceAnalysisWatchdog(cancellable, host);
        Thread<void*> watchdog_thread = new Thread<void*>("Shotbetter face watchdog", () => {
            watchdog.run();
            
            return null;
        });
        
        int64 started = get_monotonic_time();
        string? standard_output = null;
        string? standard_error = null;
        int exit_status = -1;
        bool launched = false;
        
        try {
            GLib.Subprocess process = new GLib.Subprocess.newv(argv,
                GLib.SubprocessFlags.STDOUT_PIPE | GLib.SubprocessFlags.STDERR_PIPE);
            launched = true;
            
            try {
                process.communicate_utf8(null, cancellable, out standard_output,
                    out standard_error);
            } finally {
                // A cancelled GSubprocess has already been killed and its status
                // is no longer queryable.
                if (!cancellable.is_cancelled() && process.get_if_exited())
                    exit_status = process.get_exit_status();
            }
        } catch (Error err) {
            if (!cancellable.is_cancelled())
                warning("Face analysis failed for %s: %s", path, err.message);
        } finally {
            watchdog.stop();
            watchdog_thread.join();
        }
        
        int elapsed_ms = (int) ((get_monotonic_time() - started) / 1000);
        
        if (cancellable.is_cancelled()) {
            if (watchdog.timed_out())
                warning("Face analysis timed out after %d seconds for %s",
                    FACE_ANALYSIS_TIMEOUT_MS / 1000, path);
            
            return results;
        }
        
        if (!launched)
            return results;
        
        if (exit_status == 3) {
            // Missing models are a normal "feature not installed" condition, not a failure.
            debug("Face analysis unavailable for %s: %s", path, safe_stderr(standard_error));
            
            return results;
        }
        
        if (exit_status != 0) {
            warning("Face analysis helper exited with status %d for %s: %s",
                exit_status, path, safe_stderr(standard_error));
            
            return results;
        }
        
        if (standard_output == null)
            return results;
        
        results = parse_results(standard_output, path);
        
        debug("Face analysis: %s: %d face(s), %d ms", path, results.length, elapsed_ms);
        foreach (Spit.MediaAnalysis.Result result in results) {
            debug("  face %.3f at %.3f,%.3f %.3fx%.3f (model %s)", result.confidence,
                result.box_x, result.box_y, result.box_width, result.box_height,
                result.model_id ?? "unknown");
        }
        
        host.report_progress(1.0, "Faces analyzed");
        
        return results;
    }
    
    private Spit.MediaAnalysis.Result[] parse_results(string json, string path) {
        Spit.MediaAnalysis.Result[] results = new Spit.MediaAnalysis.Result[0];
        
        Json.Parser parser = new Json.Parser();
        try {
            parser.load_from_data(json);
        } catch (Error err) {
            warning("Unable to parse face analysis output for %s: %s", path, err.message);
            
            return results;
        }
        
        Json.Node? root_node = parser.get_root();
        if (root_node == null || root_node.get_node_type() != Json.NodeType.OBJECT)
            return results;
        
        Json.Object? root = root_node.get_object();
        if (root == null)
            return results;
        
        string model_id = root.get_string_member_with_default("model_id", "unknown");
        
        Json.Array? faces = root.get_array_member("faces");
        if (faces == null)
            return results;
        
        for (uint ctr = 0; ctr < faces.get_length(); ctr++) {
            if (faces.get_element(ctr).get_node_type() != Json.NodeType.OBJECT)
                continue;
            
            Json.Object face = faces.get_object_element(ctr);
            
            double x = face.get_double_member_with_default("x", -1.0);
            double y = face.get_double_member_with_default("y", -1.0);
            double width = face.get_double_member_with_default("w", 0.0);
            double height = face.get_double_member_with_default("h", 0.0);
            double confidence = face.get_double_member_with_default("confidence", 0.0);
            
            if (x < 0.0 || y < 0.0 || width <= 0.0 || height <= 0.0)
                continue;
            
            double[]? landmarks = read_double_array(face, "landmarks");
            double[]? embedding = read_double_array(face, "embedding");
            if (embedding == null || embedding.length == 0)
                continue;
            
            results += Spit.MediaAnalysis.Result.face(x, y, width, height,
                confidence, landmarks, embedding, model_id);
        }
        
        return results;
    }
    
    private double[]? read_double_array(Json.Object object, string member) {
        Json.Array? array = object.get_array_member(member);
        if (array == null)
            return null;
        
        double[] values = new double[array.get_length()];
        for (uint ctr = 0; ctr < array.get_length(); ctr++)
            values[ctr] = array.get_double_element(ctr);
        
        return values;
    }
    
    private string safe_stderr(string? stderr_text) {
        if (stderr_text == null)
            return "no diagnostics";
        
        string stripped = stderr_text.strip();
        
        return (stripped != "") ? stripped : "no diagnostics";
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
                string source_tree = Path.build_filename(root_directory, "faced",
                    HELPER_NAME);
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
    
    private string find_models_dir() {
        string? from_environment = Environment.get_variable(MODELS_ENV);
        if (from_environment != null && from_environment.strip() != "")
            return from_environment.strip();
        
        string? module_directory = get_module_directory();
        if (module_directory != null) {
            string? plugins_directory = Path.get_dirname(module_directory);
            string? root_directory = (plugins_directory != null)
                ? Path.get_dirname(plugins_directory) : null;
            if (root_directory != null) {
                string source_tree = Path.build_filename(root_directory, "faced", "models");
                if (FileUtils.test(source_tree, FileTest.IS_DIR))
                    return source_tree;
            }
        }
        
        return Path.build_filename(Environment.get_home_dir(), ".local", "share",
            "shotbetter", "models", "faces");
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

/**
 * Cancels a helper process when the host asks to stop or when the hard
 * timeout expires.  communicate_utf8() kills the child when its Cancellable is
 * cancelled.
 */
private class FaceAnalysisWatchdog : Object {
    private Mutex mutex = Mutex();
    private bool stopped = false;
    private bool timed_out_flag = false;
    private Cancellable cancellable;
    private Spit.MediaAnalysis.HostInterface host;
    
    public FaceAnalysisWatchdog(Cancellable cancellable,
        Spit.MediaAnalysis.HostInterface host) {
        this.cancellable = cancellable;
        this.host = host;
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
            
            if (host.is_cancelled()) {
                cancellable.cancel();
                
                return;
            }
            
            if (elapsed_ms >= FACE_ANALYSIS_TIMEOUT_MS) {
                lock (mutex)
                    timed_out_flag = true;
                
                cancellable.cancel();
                
                return;
            }
            
            Thread.usleep(FACE_ANALYSIS_WATCHDOG_MS * 1000);
            elapsed_ms += FACE_ANALYSIS_WATCHDOG_MS;
        }
    }
}
