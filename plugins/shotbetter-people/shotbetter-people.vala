/* Copyright 2026
 *
 * Barebones People view plugin for Shotbetter.
 *
 * This module provides the People sidebar view through the Spit.Views
 * extension point.  It deliberately contains no face data yet; it is the
 * stable UI shell that a real face detector and person-clustering backend can
 * fill in later.
 *
 * The view declares Spit.MediaAnalysis.Capabilities.FACES as a requirement.
 * The host therefore only adds it to the sidebar while an enabled analyzer
 * advertises face detection, and removes it again when face detection is
 * switched off.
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
        ? new PeopleModule(params->module_file) : null;
}

private class PeopleModule : Object, Spit.Module {
    private Spit.Pluggable[] pluggables = new Spit.Pluggable[0];
    
    public PeopleModule(GLib.File module_file) {
        pluggables += new PeopleViewDescriptor();
    }
    
    public unowned string get_module_name() {
        return "People View (template)";
    }
    
    public unowned string get_version() {
        return _VERSION;
    }
    
    public unowned string get_id() {
        return "org.laki.shotbetter.people";
    }
    
    public unowned Spit.Pluggable[]? get_pluggables() {
        return pluggables;
    }
}

private class PeopleViewDescriptor : Object, Spit.Pluggable,
    Spit.Views.Descriptor {
    public const string ID = "org.laki.shotbetter.people.view";
    
    public int get_pluggable_interface(int min_host_interface, int max_host_interface) {
        return Spit.negotiate_interfaces(min_host_interface, max_host_interface,
            Spit.Views.CURRENT_INTERFACE);
    }
    
    public unowned string get_id() {
        return ID;
    }
    
    public unowned string get_pluggable_name() {
        return "People View (template)";
    }
    
    public void get_info(out Spit.PluggableInfo info) {
        info = Spit.PluggableInfo();
        info.version = _VERSION;
        info.brief_description = "Sidebar view for face clusters; shown only when face detection is enabled.";
        info.authors = "Shotbetter contributors";
        info.copyright = "Copyright 2026 Shotbetter contributors";
        info.license = "LGPL-2.1-or-later";
        info.is_license_wordwrapped = false;
        info.website_name = "Shotbetter";
    }
    
    public void activation(bool enabled) {
        // No detector or person cache is owned by this view yet.
    }
    
    public unowned string get_view_name() {
        return "People";
    }
    
    public string? get_view_icon_name() {
        return "system-users";
    }
    
    public Spit.MediaAnalysis.Capabilities get_required_capabilities() {
        return Spit.MediaAnalysis.Capabilities.FACES;
    }
    
    public Spit.Views.SearchCapabilities get_search_capabilities() {
        // The overview only needs a text search box, like the Events directory.
        // A future person detail view should return SearchCapabilities.ALL.
        return Spit.Views.SearchCapabilities.TEXT;
    }
    
    public Gtk.Widget create_view_widget() {
        Gtk.VBox box = new Gtk.VBox(false, 8);
        box.set_border_width(24);
        
        Gtk.Label title = new Gtk.Label("People");
        title.set_alignment(0, 0.5f);
        title.set_markup("<span size=\"x-large\" weight=\"bold\">People</span>");
        box.pack_start(title, false, false, 0);
        
        Gtk.Label message = new Gtk.Label(
            "No people yet. Face detection is enabled, but clustering is not implemented.");
        message.set_alignment(0, 0.5f);
        message.set_line_wrap(true);
        box.pack_start(message, false, false, 0);
        
        // TODO: replace this placeholder with person tiles backed by face
        // clusters once the detector and host-side cluster storage exist.
        
        return box;
    }
}
