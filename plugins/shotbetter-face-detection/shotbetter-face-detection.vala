/* Copyright 2026
 *
 * Local face detection and recognition provider for Shotbetter.
 *
 * The Vala side is deliberately thin: it runs a small C++/OpenCV helper in a
 * separate process, sends it one image at a time, and converts the returned
 * boxes and embeddings into Spit.MediaAnalysis.Result objects.  Persistence,
 * clustering, search and the People view live in the host.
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
        ? new FaceDetectionModule(params->module_file) : null;
}

private class FaceDetectionModule : Object, Spit.Module {
    private Spit.Pluggable[] pluggables = new Spit.Pluggable[0];
    
    public FaceDetectionModule(GLib.File module_file) {
        pluggables += new FaceDetectorDescriptor(module_file);
    }
    
    public unowned string get_module_name() {
        return "Face Recognition";
    }
    
    public unowned string get_version() {
        return _VERSION;
    }
    
    public unowned string get_id() {
        return "org.laki.shotbetter.face-detection";
    }
    
    public unowned Spit.Pluggable[]? get_pluggables() {
        return pluggables;
    }
}

private class FaceDetectorDescriptor : Object, Spit.Pluggable,
    Spit.MediaAnalysis.Descriptor, Spit.Configurable {
    public const string ID = "org.laki.shotbetter.face-detection.detector";
    
    private File module_file;
    private Mutex helper_mutex = Mutex();
    private Pid helper_pid = 0;
    private FileStream? helper_input = null;
    private FileStream? helper_output = null;
    
    public FaceDetectorDescriptor(File module_file) {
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
        return "Face Recognition";
    }
    
    public void get_info(out Spit.PluggableInfo info) {
        info = Spit.PluggableInfo();
        info.version = _VERSION;
        info.brief_description =
            "Local face detection and recognition that feeds the People view.";
        info.authors = "Shotbetter contributors";
        info.copyright = "Copyright 2026 Shotbetter contributors";
        info.license = "LGPL-2.1-or-later";
        info.is_license_wordwrapped = false;
        info.website_name = "Shotbetter";
    }
    
    public void activation(bool enabled) {
        if (!enabled)
            stop_helper();
    }
    
    public Spit.MediaAnalysis.Capabilities get_capabilities() {
        return Spit.MediaAnalysis.Capabilities.FACES;
    }
    
    public bool supports(Spit.MediaAnalysis.MediaItem item) {
        // Face analysis is only meaningful for still images for now.
        return !item.is_video && item.width >= 32 && item.height >= 32;
    }
    
    public Spit.MediaAnalysis.Result[] analyze(Spit.MediaAnalysis.MediaItem item,
        Spit.MediaAnalysis.HostInterface host) throws Error {
        if (host.is_cancelled())
            return new Spit.MediaAnalysis.Result[0];
        
        File? file = item.file;
        string? path = file.get_path();
        if (path == null)
            return new Spit.MediaAnalysis.Result[0];
        
        helper_mutex.lock();
        try {
            if (!ensure_helper())
                return new Spit.MediaAnalysis.Result[0];
            
            if (host.is_cancelled())
                return new Spit.MediaAnalysis.Result[0];
            
            helper_output.puts("%s\t%d\t%d\n".printf(path,
                item.orientation, item.thorough ? 1 : 0));
            helper_output.flush();
            
            Spit.MediaAnalysis.Result[] results = new Spit.MediaAnalysis.Result[0];
            
            bool completed = false;
            string? line;
            while ((line = helper_input.read_line()) != null) {
                if (line.has_prefix("end\t")) {
                    completed = true;
                    break;
                }
                
                if (line.has_prefix("error\t")) {
                    warning("Face helper: %s", line.substring(6));
                    continue;
                }
                
                if (!line.has_prefix("face\t"))
                    continue;
                
                Spit.MediaAnalysis.Result? result = parse_face(line);
                if (result != null)
                    results += result;
            }
            
            if (!completed) {
                warning("Face helper closed unexpectedly");
                stop_helper_unlocked();
                return new Spit.MediaAnalysis.Result[0];
            }
            
            return results;
        } finally {
            helper_mutex.unlock();
        }
    }
    
    public Gtk.Widget create_settings_widget(Spit.HostInterface host) {
        Gtk.VBox box = new Gtk.VBox(false, 8);
        box.set_border_width(6);
        
        Gtk.CheckButton auto_import = new Gtk.CheckButton.with_label(
            "Automatically recognize faces when photos are imported");
        auto_import.active = host.get_config_bool("auto_import", false);
        auto_import.toggled.connect(() => {
            host.set_config_bool("auto_import", auto_import.active);
        });
        box.pack_start(auto_import, false, false, 0);
        
        Gtk.HBox threshold_box = new Gtk.HBox(false, 6);
        Gtk.Label threshold_label = new Gtk.Label("Similarity threshold for grouping:");
        threshold_label.set_alignment(0, 0.5f);
        threshold_box.pack_start(threshold_label, false, false, 0);
        
        Gtk.Adjustment adjustment = new Gtk.Adjustment(
            host.get_config_double("cluster_threshold", 0.45),
            0.30, 0.90, 0.01, 0.05, 0.0);
        Gtk.SpinButton threshold = new Gtk.SpinButton(adjustment, 0.01, 2);
        threshold.value_changed.connect(() => {
            host.set_config_double("cluster_threshold", threshold.value);
        });
        threshold_box.pack_start(threshold, false, false, 0);
        box.pack_start(threshold_box, false, false, 0);
        
        Gtk.HBox suggestion_box = new Gtk.HBox(false, 6);
        Gtk.Label suggestion_label = new Gtk.Label(
            "Similarity threshold for review suggestions:");
        suggestion_label.set_alignment(0, 0.5f);
        suggestion_box.pack_start(suggestion_label, false, false, 0);
        
        Gtk.Adjustment suggestion_adjustment = new Gtk.Adjustment(
            host.get_config_double("suggestion_threshold", 0.35),
            0.10, 0.90, 0.01, 0.05, 0.0);
        Gtk.SpinButton suggestion = new Gtk.SpinButton(suggestion_adjustment, 0.01, 2);
        suggestion.value_changed.connect(() => {
            host.set_config_double("suggestion_threshold", suggestion.value);
        });
        suggestion_box.pack_start(suggestion, false, false, 0);
        box.pack_start(suggestion_box, false, false, 0);
        
        Gtk.HBox group_box = new Gtk.HBox(false, 6);
        Gtk.Label group_label = new Gtk.Label(
            "Minimum matching faces before creating a new person:");
        group_label.set_alignment(0, 0.5f);
        group_box.pack_start(group_label, false, false, 0);
        
        Gtk.Adjustment group_adjustment = new Gtk.Adjustment(
            host.get_config_int("min_cluster_size", 2), 1, 10, 1, 1, 0);
        Gtk.SpinButton group_size = new Gtk.SpinButton(group_adjustment, 1, 0);
        group_size.value_changed.connect(() => {
            host.set_config_int("min_cluster_size", (int) group_size.value);
        });
        group_box.pack_start(group_size, false, false, 0);
        box.pack_start(group_box, false, false, 0);
        
        Gtk.Label note = new Gtk.Label(
            "All processing is local. Disabling this plugin hides the People view; "
            + "existing face data is kept in the library database.");
        note.set_line_wrap(true);
        note.set_alignment(0, 0.5f);
        box.pack_start(note, false, false, 0);
        
        box.show_all();
        
        return box;
    }
    
    private Spit.MediaAnalysis.Result? parse_face(string line) {
        string[] fields = line.split("\t");
        if (fields.length < 9)
            return null;
        
        double x = double.parse(fields[1]);
        double y = double.parse(fields[2]);
        double width = double.parse(fields[3]);
        double height = double.parse(fields[4]);
        double confidence = double.parse(fields[5]);
        int dimension = int.parse(fields[7]);
        
        string[] values = fields[8].split(" ");
        if (values.length != dimension || dimension <= 0)
            return null;
        
        double[] embedding = new double[dimension];
        for (int ctr = 0; ctr < dimension; ctr++)
            embedding[ctr] = double.parse(values[ctr]);
        
        return new Spit.MediaAnalysis.Result(
            Spit.MediaAnalysis.ResultKind.FACE, null, confidence, null,
            embedding, x, y, width, height);
    }
    
    private bool ensure_helper() {
        if (helper_pid != 0)
            return true;
        
        File? parent = module_file.get_parent();
        if (parent == null)
            return false;
        
        string helper_path = parent.get_child("shotbetter-face-helper").get_path();
        string model_dir = parent.get_child("models").get_path();
        if (!FileUtils.test(helper_path, FileTest.IS_EXECUTABLE)) {
            debug("Face helper is not installed at %s", helper_path);
            return false;
        }
        
        int stdin_fd;
        int stdout_fd;
        try {
            Process.spawn_async_with_pipes(null,
                { helper_path, "--server", "--model-dir", model_dir },
                null, SpawnFlags.SEARCH_PATH, null, out helper_pid,
                out stdin_fd, out stdout_fd, null);
        } catch (SpawnError err) {
            warning("Unable to start face helper: %s", err.message);
            helper_pid = 0;
            
            return false;
        }
        
        helper_output = FileStream.fdopen(stdin_fd, "w");
        helper_input = FileStream.fdopen(stdout_fd, "r");
        if (helper_output == null || helper_input == null) {
            stop_helper_unlocked();
            return false;
        }
        
        return true;
    }
    
    private void stop_helper() {
        helper_mutex.lock();
        stop_helper_unlocked();
        helper_mutex.unlock();
    }
    
    private void stop_helper_unlocked() {
        helper_input = null;
        helper_output = null;
        
        if (helper_pid != 0) {
            Posix.kill(helper_pid, Posix.SIGTERM);
            Process.close_pid(helper_pid);
            helper_pid = 0;
        }
    }
}
