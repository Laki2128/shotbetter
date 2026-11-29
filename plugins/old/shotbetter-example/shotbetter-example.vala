/* Copyright 2026
 *
 * Example Shotbetter plugin.
 *
 * This plugin demonstrates the Spit.MediaAnalysis extension point.  It does
 * not use a machine-learning library: it derives simple labels and a caption
 * from the image filename so the whole example stays buildable on any machine.
 *
 * Real OCR/AI plugins use the same structure but call Tesseract, a local ONNX
 * model, or a helper process inside analyze().
 *
 * This software is licensed under the GNU Lesser General Public License
 * (version 2.1 or later).  See the COPYING file in this distribution.
 */

extern const string _VERSION;

// Every module has one entry point and returns one Module object.  A module
// may expose several pluggables; this example exposes one analyzer.
public Spit.Module? spit_entry_point(Spit.EntryPointParams *params) {
    params->module_spit_interface = Spit.negotiate_interfaces(
        params->host_min_spit_interface, params->host_max_spit_interface,
        Spit.CURRENT_INTERFACE);
    
    return (params->module_spit_interface != Spit.UNSUPPORTED_INTERFACE)
        ? new ExampleModule(params->module_file) : null;
}

private class ExampleModule : Object, Spit.Module {
    private Spit.Pluggable[] pluggables = new Spit.Pluggable[0];
    
    public ExampleModule(GLib.File module_file) {
        // Use module_file to locate data files shipped next to the .so.
        pluggables += new FilenameAnalyzerDescriptor();
    }
    
    public unowned string get_module_name() {
        return "Example Media Analysis";
    }
    
    public unowned string get_version() {
        return _VERSION;
    }
    
    public unowned string get_id() {
        return "org.laki.shotbetter.example.media-analysis";
    }
    
    public unowned Spit.Pluggable[]? get_pluggables() {
        return pluggables;
    }
}

// A descriptor is the pluggable object.  For MediaAnalysis it also creates the
// analysis results; there is no separate factory object as with transitions.
private class FilenameAnalyzerDescriptor : Object, Spit.Pluggable,
    Spit.MediaAnalysis.Descriptor {
    public const string ID = "org.laki.shotbetter.example.media-analysis.filename";
    
    public int get_pluggable_interface(int min_host_interface, int max_host_interface) {
        return Spit.negotiate_interfaces(min_host_interface, max_host_interface,
            Spit.MediaAnalysis.CURRENT_INTERFACE);
    }
    
    public unowned string get_id() {
        return ID;
    }
    
    public unowned string get_pluggable_name() {
        return "Filename Insights (example)";
    }
    
    public void get_info(out Spit.PluggableInfo info) {
        // Always initialise an out struct in Vala.
        info = Spit.PluggableInfo();
        info.version = _VERSION;
        info.brief_description = "Example analysis plugin: turns filename words into labels and a caption.";
        info.authors = "Shotbetter contributors";
        info.copyright = "Copyright 2026 Shotbetter contributors";
        info.license = "LGPL-2.1-or-later";
        info.is_license_wordwrapped = false;
        info.website_name = "Shotbetter";
        info.website_url = "https://github.com/";
    }
    
    public void activation(bool enabled) {
        // Acquire or release long-lived resources here.  Analysis work itself
        // happens in analyze(), which the host calls on a worker thread.
    }
    
    public Spit.MediaAnalysis.Capabilities get_capabilities() {
        return Spit.MediaAnalysis.Capabilities.OBJECT_LABELS
            | Spit.MediaAnalysis.Capabilities.CAPTIONS;
    }
    
    public bool supports(Spit.MediaAnalysis.MediaItem item) {
        // A real OCR plugin would normally skip videos; labels can come from
        // still images only in this example.
        return !item.is_video;
    }
    
    public Spit.MediaAnalysis.Result[] analyze(Spit.MediaAnalysis.MediaItem item,
        Spit.MediaAnalysis.HostInterface host) throws Error {
        Spit.MediaAnalysis.Result[] results = new Spit.MediaAnalysis.Result[0];
        
        if (host.is_cancelled())
            return results;
        
        host.report_progress(0.25, "Reading filename");
        
        string filename = item.file.get_basename();
        int extension = filename.last_index_of(".");
        string stem = (extension > 0) ? filename.substring(0, extension) : filename;
        
        // Turn punctuation into separators, then keep words that look useful.
        stem = stem.replace("_", " ").replace("-", " ").replace(".", " ");
        string[] words = stem.split(" ");
        foreach (string raw_word in words) {
            string word = raw_word.strip();
            if (word.length < 3)
                continue;
            
            int number = 0;
            if (int.try_parse(word, out number))
                continue;
            
            word = word.down();
            results += Spit.MediaAnalysis.Result.object_label(word, 0.5);
        }
        
        host.report_progress(0.75, "Building caption");
        
        results += Spit.MediaAnalysis.Result.caption(
            "Example analysis of %s".printf(filename), 0.25);
        
        host.report_progress(1.0, "Done");
        
        return results;
    }
}
