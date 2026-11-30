/* Copyright 2026
 *
 * Local CLIP-style image and text embeddings for Shotbetter.
 *
 * The plugin talks to one long-lived shotbetter-labeld serve process.  All
 * inference happens out of process; this module only converts JSON responses
 * into Spit.MediaAnalysis results and never opens the database or touches GTK.
 * Image analysis and text queries are serialised through one mutex, so they
 * share a single copy of both models in memory.
 *
 * This software is licensed under the GNU Lesser General Public License
 * (version 2.1 or later).  See the COPYING file in this distribution.
 */

extern const string _VERSION;

private const int LABEL_REQUEST_TIMEOUT_MS = 60000;
private const int LABEL_WATCHDOG_MS = 100;
private const int LABEL_BACKOFF_BASE_MS = 1000;
private const int LABEL_BACKOFF_MAX_MS = 30000;
private const string LABEL_HELPER_NAME = "shotbetter-labeld";
private const string LABEL_HELPER_ENV = "SHOTBETTER_LABELD";

public Spit.Module? spit_entry_point(Spit.EntryPointParams *params) {
    params->module_spit_interface = Spit.negotiate_interfaces(
        params->host_min_spit_interface, params->host_max_spit_interface,
        Spit.CURRENT_INTERFACE);
    
    return (params->module_spit_interface != Spit.UNSUPPORTED_INTERFACE)
        ? new LabelAnalysisModule(params->module_file) : null;
}

private class LabelAnalysisModule : Object, Spit.Module {
    private Spit.Pluggable[] pluggables = new Spit.Pluggable[0];
    
    public LabelAnalysisModule(GLib.File module_file) {
        pluggables += new LabelAnalysisDescriptor(module_file);
    }
    
    public unowned string get_module_name() {
        return "Label Analysis";
    }
    
    public unowned string get_version() {
        return _VERSION;
    }
    
    public unowned string get_id() {
        return "org.laki.shotbetter.label-analysis";
    }
    
    public unowned Spit.Pluggable[]? get_pluggables() {
        return pluggables;
    }
}

private class LabelResponse : Object {
    public double[] embedding;
    public string model_id;
    
    public LabelResponse(double[] embedding, string model_id) {
        this.embedding = embedding;
        this.model_id = model_id;
    }
}

private class LabelAnalysisDescriptor : Object, Spit.Pluggable,
    Spit.MediaAnalysis.Descriptor, Spit.MediaAnalysis.TextQuery {
    public const string ID = "org.laki.shotbetter.label-analysis.clip";
    
    private File module_file;
    private LabelClient client;
    
    public LabelAnalysisDescriptor(File module_file) {
        this.module_file = module_file;
        this.client = new LabelClient(module_file);
    }
    
    public int get_pluggable_interface(int min_host_interface, int max_host_interface) {
        return Spit.negotiate_interfaces(min_host_interface, max_host_interface,
            Spit.MediaAnalysis.CURRENT_INTERFACE);
    }
    
    public unowned string get_id() {
        return ID;
    }
    
    public unowned string get_pluggable_name() {
        return "Label Analysis";
    }
    
    public void get_info(out Spit.PluggableInfo info) {
        info = Spit.PluggableInfo();
        info.version = _VERSION;
        info.brief_description =
            "Local CLIP-style image embeddings and text query matching.";
        info.authors = "Shotbetter contributors";
        info.copyright = "Copyright 2026 Shotbetter contributors";
        info.license = "LGPL-2.1-or-later";
        info.is_license_wordwrapped = false;
        info.website_name = "Shotbetter";
    }
    
    public void activation(bool enabled) {
        if (!enabled)
            client.shutdown();
    }
    
    public Spit.MediaAnalysis.Capabilities get_capabilities() {
        return Spit.MediaAnalysis.Capabilities.OBJECT_LABELS
            | Spit.MediaAnalysis.Capabilities.SCENE_LABELS;
    }
    
    public bool supports(Spit.MediaAnalysis.MediaItem item) {
        if (item.is_video)
            return false;
        
        if (client.find_helper() == null) {
            debug("Label analysis unavailable: %s not found", LABEL_HELPER_NAME);
            
            return false;
        }
        
        return true;
    }
    
    public Spit.MediaAnalysis.Result[] analyze(Spit.MediaAnalysis.MediaItem item,
        Spit.MediaAnalysis.HostInterface host) throws Error {
        Spit.MediaAnalysis.Result[] results = new Spit.MediaAnalysis.Result[0];
        
        if (host.is_cancelled())
            return results;
        
        string? path = item.file.get_path();
        if (path == null)
            return results;
        
        host.report_progress(0.05, "Encoding image");
        
        int64 started_us = get_monotonic_time();
        string? error = null;
        LabelResponse? response = client.embed_image(path, host, out error);
        if (response == null) {
            if (error != null)
                debug("Label analysis unavailable for %s: %s", path, error);
            
            return results;
        }
        
        host.report_progress(1.0, "Image encoded");
        debug("Label analysis: %s: dim %d, %d ms", path, response.embedding.length,
            (int) ((get_monotonic_time() - started_us) / 1000));
        results += Spit.MediaAnalysis.Result.vector(response.embedding, response.model_id);
        
        return results;
    }
    
    public Spit.MediaAnalysis.TextEmbedding? embed_text(string query,
        Cancellable? cancellable) throws Error {
        if (query.strip() == "")
            return null;
        
        string? error = null;
        LabelResponse? response = client.embed_text(query, cancellable, out error);
        if (response == null) {
            if (error != null)
                debug("Text embedding unavailable: %s", error);
            
            return null;
        }
        
        return new Spit.MediaAnalysis.TextEmbedding(response.embedding, response.model_id);
    }
}

/**
 * Owns the one serve process and serialises image and text requests.
 */
private class LabelClient : Object {
    private File module_file;
    private Mutex mutex = Mutex();
    private GLib.Subprocess? process = null;
    private DataOutputStream? process_input = null;
    private DataInputStream? process_output = null;
    private int64 next_id = 1;
    private int64 backoff_until_ms = 0;
    private int backoff_ms = 0;
    
    public LabelClient(File module_file) {
        this.module_file = module_file;
    }
    
    public void shutdown() {
        lock (mutex) {
            stop_process_locked();
        }
    }
    
    public LabelResponse? embed_image(string path, Spit.MediaAnalysis.HostInterface host,
        out string? error) {
        error = null;
        
        string? request = make_request("image", "path", path);
        if (request == null) {
            error = "unable to build helper request";
            
            return null;
        }
        
        string? response = send_request(request, null, host, out error);
        if (response == null)
            return null;
        
        return parse_response(response, out error);
    }
    
    public LabelResponse? embed_text(string query, Cancellable? cancellable,
        out string? error) {
        error = null;
        
        string? request = make_request("text", "q", query);
        if (request == null) {
            error = "unable to build helper request";
            
            return null;
        }
        
        string? response = send_request(request, cancellable, null, out error);
        if (response == null)
            return null;
        
        return parse_response(response, out error);
    }
    
    public string? find_helper() {
        string? from_environment = Environment.get_variable(LABEL_HELPER_ENV);
        if (from_environment != null && from_environment.strip() != ""
            && is_executable(from_environment.strip())) {
            return from_environment.strip();
        }
        
        string? module_directory = get_module_directory();
        if (module_directory != null) {
            string sibling = Path.build_filename(module_directory, LABEL_HELPER_NAME);
            if (is_executable(sibling))
                return sibling;
            
            string? plugins_directory = Path.get_dirname(module_directory);
            string? root_directory = (plugins_directory != null)
                ? Path.get_dirname(plugins_directory) : null;
            if (root_directory != null) {
                string source_tree = Path.build_filename(root_directory, "labeld",
                    LABEL_HELPER_NAME);
                if (is_executable(source_tree))
                    return source_tree;
            }
        }
        
        string[] installed = {
            "/usr/lib/shotbetter/plugins/builtin/" + LABEL_HELPER_NAME,
            "/usr/lib/shotbetter/" + LABEL_HELPER_NAME,
            "/usr/libexec/shotbetter/" + LABEL_HELPER_NAME,
            "/usr/local/lib/shotbetter/" + LABEL_HELPER_NAME
        };
        
        foreach (string candidate in installed) {
            if (is_executable(candidate))
                return candidate;
        }
        
        string? from_path = Environment.find_program_in_path(LABEL_HELPER_NAME);
        if (from_path != null && is_executable(from_path))
            return from_path;
        
        return null;
    }
    
    private string? make_request(string op, string argument_name, string argument) {
        int64 id;
        lock (mutex)
            id = next_id++;
        
        Json.Builder builder = new Json.Builder();
        builder.begin_object();
        builder.set_member_name("id");
        builder.add_int_value(id);
        builder.set_member_name("op");
        builder.add_string_value(op);
        builder.set_member_name(argument_name);
        builder.add_string_value(argument);
        builder.end_object();
        
        Json.Node? root = builder.get_root();
        if (root == null)
            return null;
        
        return Json.to_string(root, false);
    }
    
    private string? send_request(string request, Cancellable? external,
        Spit.MediaAnalysis.HostInterface? host, out string? error) {
        error = null;
        
        lock (mutex) {
            // A request that was abandoned while it waited for the helper must
            // not be sent at all.  Bailing out here (rather than after sending)
            // is also what keeps a cancelled search from disturbing a running
            // library scan.
            if (is_abandoned(external, host)) {
                error = "cancelled";
                
                return null;
            }
            
            if (!ensure_started_locked(out error))
                return null;
            
            if (process_input == null || process_output == null) {
                error = "helper pipes are unavailable";
                
                return null;
            }
            
            Cancellable request_cancellable = new Cancellable();
            RequestWatchdog watchdog = new RequestWatchdog(request_cancellable,
                LABEL_REQUEST_TIMEOUT_MS);
            Thread<void*> watchdog_thread = new Thread<void*>("Shotbetter label watchdog",
                () => {
                    watchdog.run();
                    
                    return null;
                });
            
            string? response = null;
            try {
                process_input.put_string(request + "\n", request_cancellable);
                process_input.flush(request_cancellable);
                response = process_output.read_line_utf8(null, request_cancellable);
            } catch (Error err) {
                if (!request_cancellable.is_cancelled())
                    error = err.message;
            } finally {
                watchdog.stop();
                watchdog_thread.join();
            }
            
            bool timed_out = watchdog.timed_out();
            
            if (timed_out) {
                stop_process_locked();
                mark_failure_locked();
                error = "helper timed out";
                
                return null;
            }
            
            if (response == null) {
                stop_process_locked();
                mark_failure_locked();
                
                if (error == null)
                    error = "helper closed its output";
                
                return null;
            }
            
            backoff_ms = 0;
            backoff_until_ms = 0;
            
            // A request abandoned while it ran was still read to completion so
            // the pipe stays in sync.  Discard the result but keep the helper
            // and its loaded models warm.
            if (is_abandoned(external, host)) {
                error = "cancelled";
                
                return null;
            }
            
            return response;
        }
    }
    
    private static bool is_abandoned(Cancellable? external,
        Spit.MediaAnalysis.HostInterface? host) {
        if (external != null && external.is_cancelled())
            return true;
        
        return host != null && host.is_cancelled();
    }
    
    private bool ensure_started_locked(out string? error) {
        error = null;
        
        // A previous request clears the process when the helper dies.  Do not
        // poll get_if_exited() here: GLib's GSubprocess asserts if the child was
        // already reaped by an earlier wait.
        if (process != null)
            return true;
        
        int64 now_ms = get_monotonic_time() / 1000;
        if (now_ms < backoff_until_ms) {
            error = "helper restart is backing off";
            
            return false;
        }
        
        string? helper = find_helper();
        if (helper == null) {
            mark_failure_locked();
            error = "%s not found".printf(LABEL_HELPER_NAME);
            
            return false;
        }
        
        string[] argv = {
            helper,
            "--threads",
            "1",
            "serve"
        };
        
        try {
            process = new GLib.Subprocess.newv(argv,
                SubprocessFlags.STDIN_PIPE | SubprocessFlags.STDOUT_PIPE);
            process_input = new DataOutputStream(process.get_stdin_pipe());
            process_output = new DataInputStream(process.get_stdout_pipe());
            debug("Started %s serve process", helper);
        } catch (Error err) {
            process = null;
            process_input = null;
            process_output = null;
            mark_failure_locked();
            error = err.message;
            
            return false;
        }
        
        return true;
    }
    
    private void mark_failure_locked() {
        backoff_ms = (backoff_ms == 0) ? LABEL_BACKOFF_BASE_MS
            : int.min(backoff_ms * 2, LABEL_BACKOFF_MAX_MS);
        backoff_until_ms = (get_monotonic_time() / 1000) + backoff_ms;
    }
    
    private void stop_process_locked() {
        if (process != null) {
            process.force_exit();
            process = null;
        }
        
        process_input = null;
        process_output = null;
    }
    
    private LabelResponse? parse_response(string line, out string? error) {
        error = null;
        
        Json.Parser parser = new Json.Parser();
        try {
            parser.load_from_data(line);
        } catch (Error err) {
            error = "invalid helper response: " + err.message;
            
            return null;
        }
        
        Json.Node? root_node = parser.get_root();
        if (root_node == null || root_node.get_node_type() != Json.NodeType.OBJECT) {
            error = "helper response was not an object";
            
            return null;
        }
        
        Json.Object? root = root_node.get_object();
        if (root == null) {
            error = "helper response was not an object";
            
            return null;
        }
        
        if (root.has_member("error")) {
            error = root.get_string_member("error");
            
            return null;
        }
        
        Json.Array? values = root.get_array_member("embedding");
        if (values == null || values.get_length() == 0) {
            error = "helper returned no embedding";
            
            return null;
        }
        
        double[] embedding = new double[values.get_length()];
        for (uint ctr = 0; ctr < values.get_length(); ctr++)
            embedding[ctr] = values.get_double_element(ctr);
        
        string model_id = root.get_string_member_with_default("model_id", "");
        if (model_id == "") {
            error = "helper returned no model_id";
            
            return null;
        }
        
        return new LabelResponse(embedding, model_id);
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
 * Cancels a blocked stdin/stdout request when the hard timeout expires.
 * Cancellation from the host never kills the helper: a superseded request is
 * read to completion and discarded so the loaded models stay warm.  Killing is
 * reserved for a genuinely hung helper, where the response can no longer be
 * trusted to arrive in order.
 */
private class RequestWatchdog : Object {
    private Mutex mutex = Mutex();
    private bool stopped = false;
    private bool timed_out_flag = false;
    private Cancellable cancellable;
    private int timeout_ms;
    
    public RequestWatchdog(Cancellable cancellable, int timeout_ms) {
        this.cancellable = cancellable;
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
            
            if (elapsed_ms >= timeout_ms) {
                lock (mutex)
                    timed_out_flag = true;
                
                cancellable.cancel();
                
                return;
            }
            
            Thread.usleep(LABEL_WATCHDOG_MS * 1000);
            elapsed_ms += LABEL_WATCHDOG_MS;
        }
    }
}
