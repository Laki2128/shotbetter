/* Copyright 2026
 *
 * Undated Photos view for Shotbetter.
 *
 * Shotbetter keeps photos imported without a usable capture date in the
 * library with an exposure time of zero.  This optional sidebar view collects
 * those photos, shows thumbnails, and lets the user assign a date to any
 * selection without opening each photo first.
 *
 * The host owns the database, event assignment and undo history.  This plugin
 * only uses Spit.Views.HostInterface, so it does not import application-only
 * namespaces.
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
        ? new UndatedModule(params->module_file) : null;
}

private class UndatedModule : Object, Spit.Module {
    private Spit.Pluggable[] pluggables = new Spit.Pluggable[0];
    
    public UndatedModule(GLib.File module_file) {
        pluggables += new UndatedDescriptor();
    }
    
    public unowned string get_module_name() {
        return "Undated Photos";
    }
    
    public unowned string get_version() {
        return _VERSION;
    }
    
    public unowned string get_id() {
        return "org.laki.shotbetter.undated";
    }
    
    public unowned Spit.Pluggable[]? get_pluggables() {
        return pluggables;
    }
}

private class UndatedDescriptor : Object, Spit.Pluggable,
    Spit.Views.Descriptor {
    public const string ID = "org.laki.shotbetter.undated.view";
    
    public int get_pluggable_interface(int min_host_interface, int max_host_interface) {
        return Spit.negotiate_interfaces(min_host_interface, max_host_interface,
            Spit.Views.CURRENT_INTERFACE);
    }
    
    public unowned string get_id() {
        return ID;
    }
    
    public unowned string get_pluggable_name() {
        return _("Undated Photos");
    }
    
    public void get_info(out Spit.PluggableInfo info) {
        info = Spit.PluggableInfo();
        info.version = _VERSION;
        info.brief_description =
            _("Find photos without a date and assign dates to them quickly.");
        info.authors = "Shotbetter contributors";
        info.copyright = "Copyright 2026 Shotbetter contributors";
        info.license = "LGPL-2.1-or-later";
        info.is_license_wordwrapped = false;
        info.website_name = "Shotbetter";
    }
    
    public void activation(bool enabled) {
    }
    
    public unowned string get_view_name() {
        return _("Undated Photos");
    }
    
    public string? get_view_icon_name() {
        return "x-office-calendar";
    }
    
    public Spit.MediaAnalysis.Capabilities get_required_capabilities() {
        return Spit.MediaAnalysis.Capabilities.NONE;
    }
    
    public Spit.Views.SearchCapabilities get_search_capabilities() {
        return Spit.Views.SearchCapabilities.NONE;
    }
    
    public Gtk.Widget create_view_widget(Spit.Views.HostInterface host) {
        return new UndatedView(host);
    }
}

// Loads thumbnails a few at a time so a large undated collection does not
// block the GTK main loop when the view is opened.
private class ThumbnailLoader : Object {
    private Spit.Views.HostInterface host;
    private Gtk.ListStore? model = null;
    private int64[] ids = new int64[0];
    private int size = 0;
    private int column = 0;
    private int index = 0;
    private uint generation = 0;
    
    public ThumbnailLoader(Spit.Views.HostInterface host) {
        this.host = host;
    }
    
    public void cancel() {
        generation++;
    }
    
    public void start(Gtk.ListStore model, int64[] ids, int size, int column) {
        generation++;
        uint current_generation = generation;
        this.model = model;
        this.ids = ids;
        this.size = size;
        this.column = column;
        index = 0;
        
        if (ids.length == 0)
            return;
        
        GLib.Idle.add(() => {
            if (current_generation != generation)
                return false;
            
            Gtk.ListStore? target = this.model;
            if (target == null)
                return false;
            
            int start = index;
            int end = int.min(start + 4, ids.length);
            index = end;
            
            for (int current = start; current < end; current++) {
                Gdk.Pixbuf? pixbuf = host.get_photo_thumbnail(ids[current], size);
                if (pixbuf == null)
                    continue;
                
                Gtk.TreeIter iter;
                if (target.get_iter_from_string(out iter, current.to_string()))
                    target.set(iter, column, pixbuf, -1);
            }
            
            return index < ids.length;
        }, GLib.Priority.LOW);
    }
}

private class UndatedView : Gtk.VBox {
    private const int THUMB_SIZE = 112;
    
    private Spit.Views.HostInterface host;
    private Gtk.ListStore model = new Gtk.ListStore(3, typeof(Gdk.Pixbuf),
        typeof(string), typeof(string));
    private Gtk.IconView icon_view;
    private Gtk.Entry date_entry;
    private Gtk.Button set_button;
    private Gtk.Button file_date_button;
    private Gtk.Label count_label = new Gtk.Label("");
    private Gtk.Label status_label = new Gtk.Label("");
    private ThumbnailLoader thumbnails;
    
    private Spit.Views.UndatedPhoto[] photos = new Spit.Views.UndatedPhoto[0];
    private int64[] photo_ids = new int64[0];
    private int64[] file_times = new int64[0];
    
    public UndatedView(Spit.Views.HostInterface host) {
        this.host = host;
        thumbnails = new ThumbnailLoader(host);
        
        set_border_width(0);
        set_spacing(0);
        
        pack_start(build_header(), false, false, 0);
        pack_start(build_date_bar(), false, false, 0);
        pack_start(build_photo_list(), true, true, 0);
        pack_start(build_footer(), false, false, 0);
        
        show_all();
        refresh();
    }
    
    private Gtk.Widget build_header() {
        Gtk.HBox header = new Gtk.HBox(false, 8);
        header.set_border_width(10);
        
        Gtk.Label title = new Gtk.Label("");
        title.set_markup("<b>%s</b>".printf(
            GLib.Markup.escape_text(_("Undated Photos"))));
        title.set_alignment(0, 0.5f);
        header.pack_start(title, false, false, 0);
        
        count_label.set_alignment(1, 0.5f);
        header.pack_end(count_label, false, false, 0);
        
        return header;
    }
    
    private Gtk.Widget build_date_bar() {
        Gtk.HBox bar = new Gtk.HBox(false, 6);
        bar.set_border_width(10);
        
        Gtk.Label date_label = new Gtk.Label(_("Date:"));
        bar.pack_start(date_label, false, false, 0);
        
        date_entry = new Gtk.Entry();
        date_entry.set_width_chars(12);
        date_entry.set_tooltip_text(
            _("Enter a date such as 2026-11-01, then press Enter to apply it."));
        date_entry.set_text(today_string());
        date_entry.activate.connect(apply_date);
        bar.pack_start(date_entry, false, false, 0);
        
        set_button = new Gtk.Button.with_label(_("Set Date"));
        set_button.set_tooltip_text(_("Assign this date to the selected photos"));
        set_button.clicked.connect(apply_date);
        bar.pack_start(set_button, false, false, 0);
        
        Gtk.Button today_button = new Gtk.Button.with_label(_("Today"));
        today_button.set_tooltip_text(_("Put today's date in the date field"));
        today_button.clicked.connect(() => {
            date_entry.set_text(today_string());
            date_entry.grab_focus();
        });
        bar.pack_start(today_button, false, false, 0);
        
        file_date_button = new Gtk.Button.with_label(_("Use File Date"));
        file_date_button.set_tooltip_text(
            _("Use each selected photo's file modification date"));
        file_date_button.clicked.connect(apply_file_dates);
        bar.pack_start(file_date_button, false, false, 0);
        
        Gtk.Button refresh_button = new Gtk.Button.with_label(_("Refresh"));
        refresh_button.set_tooltip_text(_("Look for undated photos again"));
        refresh_button.clicked.connect(refresh);
        bar.pack_end(refresh_button, false, false, 0);
        
        return bar;
    }
    
    private Gtk.Widget build_photo_list() {
        icon_view = new Gtk.IconView.with_model(model);
        icon_view.set_pixbuf_column(0);
        icon_view.set_text_column(1);
        icon_view.set_tooltip_column(2);
        icon_view.set_selection_mode(Gtk.SelectionMode.MULTIPLE);
        icon_view.set_item_width(THUMB_SIZE + 24);
        icon_view.set_spacing(6);
        icon_view.set_row_spacing(6);
        icon_view.set_column_spacing(4);
        icon_view.selection_changed.connect(on_selection_changed);
        icon_view.item_activated.connect(on_item_activated);
        
        Gtk.ScrolledWindow scrolled = new Gtk.ScrolledWindow(null, null);
        scrolled.set_policy(Gtk.PolicyType.AUTOMATIC, Gtk.PolicyType.AUTOMATIC);
        scrolled.set_shadow_type(Gtk.ShadowType.IN);
        scrolled.add(icon_view);
        scrolled.set_size_request(-1, 320);
        
        return scrolled;
    }
    
    private Gtk.Widget build_footer() {
        status_label.set_alignment(0, 0.5f);
        status_label.set_line_wrap(true);
        status_label.set_padding(10, 10);
        
        return status_label;
    }
    
    private void refresh() {
        thumbnails.cancel();
        model.clear();
        
        photos = host.get_undated_photos();
        photo_ids = new int64[photos.length];
        file_times = new int64[photos.length];
        
        for (int i = 0; i < photos.length; i++) {
            Spit.Views.UndatedPhoto photo = photos[i];
            photo_ids[i] = photo.id;
            file_times[i] = photo.file_timestamp;
            
            string name = display_name(photo);
            string tooltip = photo.path;
            if (photo.file_timestamp > 0) {
                tooltip = "%s\n%s".printf(tooltip,
                    _("File date: %s").printf(format_date(photo.file_timestamp)));
            }
            
            Gtk.TreeIter iter;
            model.append(out iter);
            model.set(iter, 0, make_placeholder(),
                1, name, 2, tooltip, -1);
        }
        
        count_label.set_text(ngettext("%d undated photo", "%d undated photos",
            photos.length).printf(photos.length));
        
        bool has_photos = photos.length > 0;
        set_button.set_sensitive(has_photos);
        file_date_button.set_sensitive(has_photos);
        
        if (has_photos) {
            status_label.set_text(
                _("Select photos, enter a date and press Enter. Dates are stored in the library and can be undone with Edit > Undo."));
        } else {
            status_label.set_text(
                _("Every photo in the library has a date. Use Refresh after importing more photos."));
        }
        
        thumbnails.start(model, photo_ids, THUMB_SIZE, 0);
        on_selection_changed();
    }
    
    private Gdk.Pixbuf make_placeholder() {
        Gdk.Pixbuf placeholder = new Gdk.Pixbuf(Gdk.Colorspace.RGB, true, 8,
            THUMB_SIZE, THUMB_SIZE);
        placeholder.fill(0x00000000);
        
        return placeholder;
    }
    
    private static string display_name(Spit.Views.UndatedPhoto photo) {
        if (photo.title != null && photo.title.strip() != "")
            return photo.title;
        
        return GLib.Path.get_basename(photo.path);
    }
    
    private void on_selection_changed() {
        int selected = selected_count();
        bool enabled = photos.length > 0 && selected > 0;
        set_button.set_sensitive(enabled);
        file_date_button.set_sensitive(enabled);
        
        if (selected == 0) {
            status_label.set_text(photos.length > 0
                ? _("Select photos, enter a date and press Enter. Dates are stored in the library and can be undone with Edit > Undo.")
                : _("Every photo in the library has a date. Use Refresh after importing more photos."));
            return;
        }
        
        status_label.set_text(ngettext("%d photo selected.", "%d photos selected.",
            selected).printf(selected));
    }
    
    private void on_item_activated(Gtk.TreePath path) {
        int index = path_index(path);
        if (index >= 0 && index < photo_ids.length)
            host.open_photo(photo_ids[index]);
    }
    
    private static int path_index(Gtk.TreePath path) {
        unowned int[] indices = path.get_indices();
        
        return (indices.length > 0) ? indices[0] : -1;
    }
    
    private int selected_count() {
        int count = 0;
        foreach (Gtk.TreePath path in icon_view.get_selected_items()) {
            if (path_index(path) >= 0)
                count++;
        }
        
        return count;
    }
    
    private int[] selected_indices() {
        int[] indices = new int[0];
        foreach (Gtk.TreePath path in icon_view.get_selected_items()) {
            int index = path_index(path);
            if (index >= 0 && index < photo_ids.length)
                indices += index;
        }
        
        return indices;
    }
    
    private void apply_date() {
        int[] indices = selected_indices();
        if (indices.length == 0) {
            show_message(Gtk.MessageType.INFO,
                _("Select at least one photo first."));
            return;
        }
        
        time_t timestamp;
        if (!parse_date(date_entry.get_text(), out timestamp)) {
            show_message(Gtk.MessageType.WARNING,
                _("Enter a valid date in the form YYYY-MM-DD."));
            return;
        }
        
        int64[] ids = new int64[indices.length];
        int64[] stamps = new int64[indices.length];
        for (int i = 0; i < indices.length; i++) {
            ids[i] = photo_ids[indices[i]];
            stamps[i] = (int64) timestamp;
        }
        
        host.set_photo_dates(ids, stamps);
        int count = ids.length;
        refresh();
        status_label.set_text(ngettext("Dated %d photo.", "Dated %d photos.",
            count).printf(count));
    }
    
    private void apply_file_dates() {
        int[] indices = selected_indices();
        if (indices.length == 0) {
            show_message(Gtk.MessageType.INFO,
                _("Select at least one photo first."));
            return;
        }
        
        int64[] ids = new int64[0];
        int64[] stamps = new int64[0];
        for (int i = 0; i < indices.length; i++) {
            int index = indices[i];
            if (file_times[index] <= 0)
                continue;
            
            ids += photo_ids[index];
            stamps += file_times[index];
        }
        
        if (ids.length == 0) {
            show_message(Gtk.MessageType.WARNING,
                _("The selected photos have no usable file modification date."));
            return;
        }
        
        host.set_photo_dates(ids, stamps);
        int count = ids.length;
        refresh();
        status_label.set_text(ngettext("Dated %d photo from its file date.",
            "Dated %d photos from their file dates.", count).printf(count));
    }
    
    private static string today_string() {
        GLib.Time now = GLib.Time.local(time_t());
        
        return "%04d-%02d-%02d".printf(now.year + 1900, now.month + 1, now.day);
    }
    
    private static string format_date(int64 timestamp) {
        GLib.DateTime date = new GLib.DateTime.from_unix_local(timestamp);
        
        return date.format("%Y-%m-%d");
    }
    
    private static bool parse_date(string text, out time_t timestamp) {
        timestamp = 0;
        
        string clean = text.strip();
        string[] parts = clean.split("-", 3);
        if (parts.length != 3)
            parts = clean.split("/", 3);
        if (parts.length != 3)
            parts = clean.split(".", 3);
        if (parts.length != 3)
            return false;
        
        int year = 0;
        int month = 0;
        int day = 0;
        if (!int.try_parse(parts[0].strip(), out year)
            || !int.try_parse(parts[1].strip(), out month)
            || !int.try_parse(parts[2].strip(), out day))
            return false;
        
        if (year < 1800 || year > 9999 || month < 1 || month > 12
            || day < 1 || day > 31)
            return false;
        
        GLib.Time tm = GLib.Time();
        tm.year = year - 1900;
        tm.month = month - 1;
        tm.day = day;
        // Noon keeps the chosen day stable across daylight-saving changes and
        // is comfortably inside Shotbetter's 4 AM event boundary.
        tm.hour = 12;
        tm.minute = 0;
        tm.second = 0;
        tm.isdst = -1;
        timestamp = tm.mktime();
        
        GLib.Time check = GLib.Time.local(timestamp);
        
        return check.year == tm.year && check.month == tm.month && check.day == tm.day;
    }
    
    private void show_message(Gtk.MessageType type, string message) {
        Gtk.MessageDialog dialog = new Gtk.MessageDialog(null, 0, type,
            Gtk.ButtonsType.OK, message);
        dialog.set_transient_for((Gtk.Window) get_toplevel());
        dialog.run();
        dialog.destroy();
    }
}
