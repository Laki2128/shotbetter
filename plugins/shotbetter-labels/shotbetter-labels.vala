/* Copyright 2026
 *
 * Barebones object- and scene-label provider for Shotbetter.
 *
 * This module is intentionally a template.  It advertises OBJECT_LABELS and
 * SCENE_LABELS so the host, Preferences page and future search integration can
 * be exercised, but it does not classify anything yet.  The intended
 * implementation is a local image classifier (for example a small ONNX model)
 * run out of process.
 *
 * TODO:
 *   - run an object/scene classifier on MediaItem.file
 *   - return object_label() and scene_label() results with confidences
 *   - keep the vocabulary bounded and consistent across provider versions
 *   - persist labels and expose them to search and smart albums in the host
 *
 * The plugin is NOT a core plugin, so it starts disabled until a real model
 * and UI for enabling it are added.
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
        ? new LabelsModule(params->module_file) : null;
}

private class LabelsModule : Object, Spit.Module {
    private Spit.Pluggable[] pluggables = new Spit.Pluggable[0];
    
    public LabelsModule(GLib.File module_file) {
        pluggables += new LabelsDescriptor();
    }
    
    public unowned string get_module_name() {
        return "Object and Scene Labels (template)";
    }
    
    public unowned string get_version() {
        return _VERSION;
    }
    
    public unowned string get_id() {
        return "org.laki.shotbetter.labels";
    }
    
    public unowned Spit.Pluggable[]? get_pluggables() {
        return pluggables;
    }
}

private class LabelsDescriptor : Object, Spit.Pluggable,
    Spit.MediaAnalysis.Descriptor {
    public const string ID = "org.laki.shotbetter.labels.classifier";
    
    public int get_pluggable_interface(int min_host_interface, int max_host_interface) {
        return Spit.negotiate_interfaces(min_host_interface, max_host_interface,
            Spit.MediaAnalysis.CURRENT_INTERFACE);
    }
    
    public unowned string get_id() {
        return ID;
    }
    
    public unowned string get_pluggable_name() {
        return "Object and Scene Labels (template)";
    }
    
    public void get_info(out Spit.PluggableInfo info) {
        info = Spit.PluggableInfo();
        info.version = _VERSION;
        info.brief_description = "Template for a local object/scene classifier (beach, dog, receipt, ...).";
        info.authors = "Shotbetter contributors";
        info.copyright = "Copyright 2026 Shotbetter contributors";
        info.license = "LGPL-2.1-or-later";
        info.is_license_wordwrapped = false;
        info.website_name = "Shotbetter";
    }
    
    public void activation(bool enabled) {
        // Load/release the classifier model here when this becomes a real provider.
    }
    
    public Spit.MediaAnalysis.Capabilities get_capabilities() {
        return Spit.MediaAnalysis.Capabilities.OBJECT_LABELS
            | Spit.MediaAnalysis.Capabilities.SCENE_LABELS;
    }
    
    public bool supports(Spit.MediaAnalysis.MediaItem item) {
        return !item.is_video;
    }
    
    public Spit.MediaAnalysis.Result[] analyze(Spit.MediaAnalysis.MediaItem item,
        Spit.MediaAnalysis.HostInterface host) throws Error {
        if (host.is_cancelled())
            return new Spit.MediaAnalysis.Result[0];
        
        host.report_progress(1.0, "Label classifier not implemented");
        
        // Example shape for a real implementation:
        //
        //   results += Spit.MediaAnalysis.Result.object_label("dog", 0.92);
        //   results += Spit.MediaAnalysis.Result.scene_label("beach", 0.81);
        return new Spit.MediaAnalysis.Result[0];
    }
}
