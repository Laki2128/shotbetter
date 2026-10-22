/* Copyright 2026
 *
 * Barebones face-detection provider for Shotbetter.
 *
 * This module is intentionally a template.  It advertises the FACES capability
 * and exercises the MediaAnalysis extension point, but does not detect
 * anything yet.  The intended implementation is a local detector (OpenCV,
 * dlib, or an ONNX model) plus a face-embedding model; results feed the People
 * view and person clustering.
 *
 * TODO:
 *   - run face detection on the image returned by MediaItem.file
 *   - return one Result per face with a bounding box, confidence and embedding
 *   - extend Spit.MediaAnalysis.Result with explicit face geometry before
 *     relying on this in production
 *   - persist faces and clusters in the host, not in the plugin
 *
 * The plugin is NOT a core plugin, so it starts disabled.  That keeps a
 * placeholder provider out of the way until a real detector is added.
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
        pluggables += new FaceDetectorDescriptor();
    }
    
    public unowned string get_module_name() {
        return "Face Detection (template)";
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
    Spit.MediaAnalysis.Descriptor {
    public const string ID = "org.laki.shotbetter.face-detection.detector";
    
    public int get_pluggable_interface(int min_host_interface, int max_host_interface) {
        return Spit.negotiate_interfaces(min_host_interface, max_host_interface,
            Spit.MediaAnalysis.CURRENT_INTERFACE);
    }
    
    public unowned string get_id() {
        return ID;
    }
    
    public unowned string get_pluggable_name() {
        return "Face Detection (template)";
    }
    
    public void get_info(out Spit.PluggableInfo info) {
        info = Spit.PluggableInfo();
        info.version = _VERSION;
        info.brief_description = "Template for a local face detector that will feed the People view.";
        info.authors = "Shotbetter contributors";
        info.copyright = "Copyright 2026 Shotbetter contributors";
        info.license = "LGPL-2.1-or-later";
        info.is_license_wordwrapped = false;
        info.website_name = "Shotbetter";
    }
    
    public void activation(bool enabled) {
        // Acquire/release detector models here when this becomes a real provider.
    }
    
    public Spit.MediaAnalysis.Capabilities get_capabilities() {
        return Spit.MediaAnalysis.Capabilities.FACES;
    }
    
    public bool supports(Spit.MediaAnalysis.MediaItem item) {
        // Face detection is only meaningful for still images for now.
        return !item.is_video;
    }
    
    public Spit.MediaAnalysis.Result[] analyze(Spit.MediaAnalysis.MediaItem item,
        Spit.MediaAnalysis.HostInterface host) throws Error {
        if (host.is_cancelled())
            return new Spit.MediaAnalysis.Result[0];
        
        host.report_progress(1.0, "Face detector not implemented");
        
        // Example shape for a real implementation:
        //
        //   Spit.MediaAnalysis.Result result = new Spit.MediaAnalysis.Result(
        //       Spit.MediaAnalysis.ResultKind.FACE, face_json, confidence);
        //   results += result;
        //
        // face_json should eventually be replaced by explicit geometry fields in
        // the Spit.MediaAnalysis.Result interface.
        return new Spit.MediaAnalysis.Result[0];
    }
}
