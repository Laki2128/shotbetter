/* Copyright 2026
 *
 * Basic local OCR for Shotbetter.
 *
 * This plugin implements the Spit.MediaAnalysis extension point and delegates
 * text recognition to the system Tesseract executable.  It never uploads an
 * image: the image path is passed directly to a local process.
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

private class TesseractOcrDescriptor : Object, Spit.Pluggable,
    Spit.MediaAnalysis.Descriptor, Spit.Configurable {
    public const string ID = "org.laki.shotbetter.ocr.tesseract";
    private const string DEFAULT_LANGUAGE = "eng";
    private const string LANGUAGE_ENV = "SHOTBETTER_OCR_LANG";
    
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
        
        string[] argv = {
            "tesseract",
            item.file.get_path(),
            "stdout",
            "-l",
            language,
            "--psm",
            "3"
        };
        
        host.report_progress(0.1, "Starting Tesseract");
        
        string standard_output;
        string standard_error;
        int wait_status = 0;
        bool launched;
        try {
            launched = Process.spawn_sync(null, argv, null, SpawnFlags.SEARCH_PATH,
                null, out standard_output, out standard_error, out wait_status);
        } catch (SpawnError err) {
            throw new IOError.FAILED("Unable to run tesseract: %s".printf(err.message));
        }
        
        if (host.is_cancelled())
            return results;
        
        if (!launched || wait_status != 0) {
            debug("Tesseract exited with status %d for %s", wait_status,
                item.file.get_path());
            return results;
        }
        
        string text = clean_text(standard_output);
        if (text == "") {
            host.report_progress(1.0, "No text found");
            return results;
        }
        
        host.report_progress(1.0, "Text recognized");
        results += Spit.MediaAnalysis.Result.text(text, 0.0, language);
        
        return results;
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
    
    // Tesseract terminates pages with a form feed and often adds blank lines.  Keep the text
    // readable for the properties pane while making the search index compact.
    private string clean_text(string raw) {
        string text = raw.replace("\r\n", "\n").replace("\r", "\n").replace("\f", "\n");
        StringBuilder builder = new StringBuilder();
        foreach (string line in text.split("\n")) {
            string trimmed = line.strip();
            if (trimmed == "")
                continue;
            
            if (builder.len > 0)
                builder.append_c('\n');
            builder.append(trimmed);
        }
        
        return builder.str;
    }
}
