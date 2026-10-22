/* Copyright 2026
 *
 * People view for Shotbetter.
 *
 * The face detector and the face database live in the host.  This plugin is
 * only the presentation layer: it asks the host for people, face crops and
 * photo thumbnails and offers rename/merge/forget actions.  View plugins must
 * not import application-only namespaces, so all data crosses the
 * Spit.Views.HostInterface boundary as plain values.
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
        return "People View";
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
        return "People View";
    }
    
    public void get_info(out Spit.PluggableInfo info) {
        info = Spit.PluggableInfo();
        info.version = _VERSION;
        info.brief_description =
            "Sidebar view of people grouped by locally recognized faces.";
        info.authors = "Shotbetter contributors";
        info.copyright = "Copyright 2026 Shotbetter contributors";
        info.license = "LGPL-2.1-or-later";
        info.is_license_wordwrapped = false;
        info.website_name = "Shotbetter";
    }
    
    public void activation(bool enabled) {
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
        return Spit.Views.SearchCapabilities.TEXT;
    }
    
    public Gtk.Widget create_view_widget(Spit.Views.HostInterface host) {
        return new PeopleView(host);
    }
}

private class PeopleView : Gtk.VBox {
    private const int PERSON_TILE_SIZE = 112;
    private const int PHOTO_TILE_SIZE = 128;
    
    private Spit.Views.HostInterface host;
    private Gtk.Toolbar toolbar = new Gtk.Toolbar();
    private Gtk.ToolButton back_button;
    private Gtk.ToolButton refresh_button;
    private Gtk.ToolButton rename_button;
    private Gtk.ToolButton merge_button;
    private Gtk.ToolButton forget_button;
    private Gtk.Label heading = new Gtk.Label("");
    private Gtk.Label subtitle = new Gtk.Label("");
    private Gtk.VBox overview = new Gtk.VBox(false, 0);
    private Gtk.VBox detail = new Gtk.VBox(false, 0);
    
    private Spit.Views.PersonSummary[] people = new Spit.Views.PersonSummary[0];
    private Spit.Views.PersonSummary? selected_person = null;
    private int64[] current_photo_ids = new int64[0];
    private bool overview_built = false;
    
    private Gtk.ListStore? thumbnail_model = null;
    private int64[] thumbnail_ids = new int64[0];
    private bool thumbnail_faces = false;
    private int thumbnail_size = PERSON_TILE_SIZE;
    private int thumbnail_index = 0;
    private uint thumbnail_generation = 0;
    
    public PeopleView(Spit.Views.HostInterface host) {
        this.host = host;
        
        set_border_width(0);
        set_spacing(0);
        
        build_toolbar();
        pack_start(toolbar, false, false, 0);
        
        Gtk.VBox header = new Gtk.VBox(false, 1);
        header.set_border_width(10);
        heading.set_alignment(0, 0.5f);
        heading.set_ellipsize(Pango.EllipsizeMode.END);
        header.pack_start(heading, false, false, 0);
        subtitle.set_alignment(0, 0.5f);
        subtitle.set_ellipsize(Pango.EllipsizeMode.END);
        header.pack_start(subtitle, false, false, 0);
        pack_start(header, false, false, 0);
        
        pack_start(overview, true, true, 0);
        pack_start(detail, true, true, 0);
        
        show_all();
        detail.hide();
        show_overview(true);
    }
    
    private void build_toolbar() {
        toolbar.set_style(Gtk.ToolbarStyle.ICONS);
        toolbar.set_icon_size(Gtk.IconSize.SMALL_TOOLBAR);
        
        back_button = new Gtk.ToolButton.from_stock(Gtk.Stock.GO_BACK);
        back_button.set_tooltip_text(_("Back to People"));
        back_button.set_no_show_all(true);
        back_button.clicked.connect(() => show_overview(false));
        toolbar.insert(back_button, -1);
        
        refresh_button = new Gtk.ToolButton.from_stock(Gtk.Stock.REFRESH);
        refresh_button.set_tooltip_text(_("Refresh"));
        refresh_button.clicked.connect(refresh_current);
        toolbar.insert(refresh_button, -1);
        
        toolbar.insert(new Gtk.SeparatorToolItem(), -1);
        
        rename_button = new Gtk.ToolButton.from_stock(Gtk.Stock.EDIT);
        rename_button.set_tooltip_text(_("Rename this person"));
        rename_button.set_no_show_all(true);
        rename_button.clicked.connect(() => {
            if (selected_person != null)
                rename_person(selected_person);
        });
        toolbar.insert(rename_button, -1);
        
        merge_button = new Gtk.ToolButton.from_stock(Gtk.Stock.ADD);
        merge_button.set_tooltip_text(_("Merge this person with another"));
        merge_button.set_no_show_all(true);
        merge_button.clicked.connect(() => {
            if (selected_person != null)
                merge_person(selected_person);
        });
        toolbar.insert(merge_button, -1);
        
        forget_button = new Gtk.ToolButton.from_stock(Gtk.Stock.DELETE);
        forget_button.set_tooltip_text(_("Remove this person from the list; photos stay in the library"));
        forget_button.set_no_show_all(true);
        forget_button.clicked.connect(() => {
            if (selected_person != null)
                forget_person(selected_person);
        });
        toolbar.insert(forget_button, -1);
    }
    
    private void clear_box(Gtk.Box box) {
        foreach (Gtk.Widget child in box.get_children())
            box.remove(child);
    }
    
    private Gdk.Pixbuf make_placeholder(int size) {
        Gdk.Pixbuf placeholder = new Gdk.Pixbuf(Gdk.Colorspace.RGB, true, 8, size, size);
        placeholder.fill(0x00000000);
        
        return placeholder;
    }
    
    private Gtk.Widget create_empty_message(string text) {
        Gtk.Label empty = new Gtk.Label(text);
        empty.set_line_wrap(true);
        empty.set_alignment(0.5f, 0.5f);
        empty.set_padding(24, 24);
        
        return empty;
    }
    
    private Gtk.IconView create_icon_view(Gtk.ListStore model, int tile_size) {
        Gtk.IconView view = new Gtk.IconView.with_model(model);
        view.set_pixbuf_column(0);
        view.set_markup_column(1);
        view.set_tooltip_column(2);
        view.set_selection_mode(Gtk.SelectionMode.SINGLE);
        view.set_columns(-1);
        view.set_item_width(tile_size + 28);
        view.set_item_padding(4);
        view.set_margin(8);
        view.set_spacing(6);
        view.set_row_spacing(6);
        view.set_column_spacing(6);
        
        return view;
    }
    
    private void set_toolbar_mode(bool is_detail) {
        if (is_detail) {
            back_button.show();
            rename_button.show();
            merge_button.show();
            forget_button.show();
        } else {
            back_button.hide();
            rename_button.hide();
            merge_button.hide();
            forget_button.hide();
        }
    }
    
    private void show_overview(bool rebuild) {
        thumbnail_generation++;
        selected_person = null;
        current_photo_ids = new int64[0];
        detail.hide();
        overview.show();
        
        heading.set_markup("<b>%s</b>".printf(GLib.Markup.escape_text(_("People"))));
        subtitle.set_text(_("Double-click a person to see their photos."));
        set_toolbar_mode(false);
        
        if (rebuild || !overview_built)
            build_overview();
        
        overview.show_all();
    }
    
    private void build_overview() {
        clear_box(overview);
        
        people = host.get_people();
        if (people.length == 0) {
            overview.pack_start(create_empty_message(
                _("No faces are indexed yet. Select photos and choose "
                + "Photos > Recognize Faces to get started.")), true, true, 0);
            overview.show_all();
            overview_built = true;
            
            return;
        }
        
        Gtk.ListStore model = new Gtk.ListStore(3, typeof(Gdk.Pixbuf),
            typeof(string), typeof(string));
        Gtk.IconView view = create_icon_view(model, PERSON_TILE_SIZE);
        view.item_activated.connect(on_person_activated);
        
        Gdk.Pixbuf placeholder = make_placeholder(PERSON_TILE_SIZE);
        int64[] cover_face_ids = new int64[0];
        for (int ctr = 0; ctr < people.length; ctr++) {
            Spit.Views.PersonSummary person = people[ctr];
            string name = person.name ?? _("Unnamed person");
            string count = (person.face_count == 1)
                ? _("1 face") : _("%d faces").printf(person.face_count);
            string markup = "<b>%s</b>\n<span size=\"small\">%s</span>".printf(
                GLib.Markup.escape_text(name), GLib.Markup.escape_text(count));
            string tooltip = "%s\n%s".printf(name, count);
            
            Gtk.TreeIter iter;
            model.append(out iter);
            model.set(iter, 0, placeholder, 1, markup, 2, tooltip, -1);
            cover_face_ids += person.cover_face_id;
        }
        
        Gtk.ScrolledWindow scrolled = new Gtk.ScrolledWindow(null, null);
        scrolled.set_policy(Gtk.PolicyType.AUTOMATIC, Gtk.PolicyType.AUTOMATIC);
        scrolled.set_shadow_type(Gtk.ShadowType.NONE);
        scrolled.add(view);
        overview.pack_start(scrolled, true, true, 0);
        overview.show_all();
        
        start_thumbnails(model, cover_face_ids, true, PERSON_TILE_SIZE);
        overview_built = true;
    }
    
    private void on_person_activated(Gtk.TreePath path) {
        // Gtk.TreePath.get_indices() is exposed without an array length in the
        // GTK2 vapi.  A flat list model's path string is simply its row number.
        int index = int.parse(path.to_string());
        if (index < 0 || index >= people.length)
            return;
        
        build_detail(people[index]);
    }
    
    private void build_detail(Spit.Views.PersonSummary person) {
        thumbnail_generation++;
        selected_person = person;
        clear_box(detail);
        
        string name = person.name ?? _("Unnamed person");
        heading.set_markup("<b>%s</b>".printf(GLib.Markup.escape_text(name)));
        subtitle.set_text((person.face_count == 1)
            ? _("1 face in this group") : _("%d faces in this group").printf(person.face_count));
        set_toolbar_mode(true);
        
        current_photo_ids = host.get_person_photo_ids(person.id);
        if (current_photo_ids.length == 0) {
            detail.pack_start(create_empty_message(_("No photos remain in this group.")),
                true, true, 0);
        } else {
            Gtk.ListStore model = new Gtk.ListStore(3, typeof(Gdk.Pixbuf),
                typeof(string), typeof(string));
            Gtk.IconView view = create_icon_view(model, PHOTO_TILE_SIZE);
            view.item_activated.connect(on_photo_activated);
            
            Gdk.Pixbuf placeholder = make_placeholder(PHOTO_TILE_SIZE);
            for (int ctr = 0; ctr < current_photo_ids.length; ctr++) {
                Gtk.TreeIter iter;
                model.append(out iter);
                model.set(iter, 0, placeholder, 1, "", 2, _("Open photo"), -1);
            }
            
            Gtk.ScrolledWindow scrolled = new Gtk.ScrolledWindow(null, null);
            scrolled.set_policy(Gtk.PolicyType.AUTOMATIC, Gtk.PolicyType.AUTOMATIC);
            scrolled.set_shadow_type(Gtk.ShadowType.NONE);
            scrolled.add(view);
            detail.pack_start(scrolled, true, true, 0);
            
            start_thumbnails(model, current_photo_ids, false, PHOTO_TILE_SIZE);
        }
        
        overview.hide();
        detail.show_all();
    }
    
    private void on_photo_activated(Gtk.TreePath path) {
        if (selected_person == null)
            return;
        
        int index = int.parse(path.to_string());
        if (index < 0 || index >= current_photo_ids.length)
            return;
        
        host.open_photo(current_photo_ids[index]);
    }
    
    private void start_thumbnails(Gtk.ListStore model, int64[] ids, bool faces,
        int size) {
        thumbnail_generation++;
        uint generation = thumbnail_generation;
        thumbnail_model = model;
        thumbnail_ids = ids;
        thumbnail_faces = faces;
        thumbnail_size = size;
        thumbnail_index = 0;
        
        if (ids.length == 0)
            return;
        
        GLib.Idle.add(() => {
            if (generation != thumbnail_generation)
                return false;
            
            Gtk.ListStore? target = thumbnail_model;
            if (target == null)
                return false;
            
            int end = int.min(thumbnail_index + 4, thumbnail_ids.length);
            while (thumbnail_index < end) {
                int index = thumbnail_index++;
                Gdk.Pixbuf? pixbuf = thumbnail_faces
                    ? host.get_face_thumbnail(thumbnail_ids[index], thumbnail_size)
                    : host.get_photo_thumbnail(thumbnail_ids[index], thumbnail_size);
                if (pixbuf == null)
                    continue;
                
                Gtk.TreeIter iter;
                if (target.get_iter_from_string(out iter, index.to_string()))
                    target.set(iter, 0, pixbuf, -1);
            }
            
            return thumbnail_index < thumbnail_ids.length;
        }, GLib.Priority.LOW);
    }
    
    private void refresh_current() {
        if (detail.get_visible() && selected_person != null) {
            foreach (Spit.Views.PersonSummary person in host.get_people()) {
                if (person.id == selected_person.id) {
                    build_detail(person);
                    return;
                }
            }
        }
        
        show_overview(true);
    }
    
    private void rename_person(Spit.Views.PersonSummary person) {
        Gtk.Dialog dialog = new Gtk.Dialog();
        dialog.set_title(_("Rename Person"));
        dialog.set_transient_for((Gtk.Window) get_toplevel());
        dialog.set_modal(true);
        dialog.add_button(Gtk.Stock.CANCEL, Gtk.ResponseType.CANCEL);
        dialog.add_button(_("_Rename"), Gtk.ResponseType.OK);
        dialog.set_default_response(Gtk.ResponseType.OK);
        
        Gtk.Entry entry = new Gtk.Entry();
        entry.set_text(person.name ?? "");
        entry.activate.connect(() => dialog.response(Gtk.ResponseType.OK));
        dialog.vbox.pack_start(entry, false, false, 0);
        
        dialog.show_all();
        int response = dialog.run();
        if (response == Gtk.ResponseType.OK) {
            string? name = entry.get_text().strip();
            host.rename_person(person.id, name != "" ? name : null);
            overview_built = false;
            build_detail(new Spit.Views.PersonSummary(person.id,
                name != "" ? name : null, person.cover_face_id, person.face_count));
        }
        dialog.destroy();
    }
    
    private void merge_person(Spit.Views.PersonSummary person) {
        Spit.Views.PersonSummary[] all = host.get_people();
        int64[] candidates = new int64[0];
        string[] labels = new string[0];
        
        foreach (Spit.Views.PersonSummary other in all) {
            if (other.id == person.id)
                continue;
            
            candidates += other.id;
            labels += (other.name ?? _("Unnamed person")) + " (%d)".printf(other.face_count);
        }
        
        if (candidates.length == 0) {
            Gtk.MessageDialog message = new Gtk.MessageDialog(null, 0,
                Gtk.MessageType.INFO, Gtk.ButtonsType.OK,
                _("There is no other person to merge with."));
            message.run();
            message.destroy();
            
            return;
        }
        
        Gtk.Dialog dialog = new Gtk.Dialog();
        dialog.set_title(_("Merge Person"));
        dialog.set_transient_for((Gtk.Window) get_toplevel());
        dialog.set_modal(true);
        dialog.add_button(Gtk.Stock.CANCEL, Gtk.ResponseType.CANCEL);
        dialog.add_button(_("_Merge"), Gtk.ResponseType.OK);
        dialog.set_default_response(Gtk.ResponseType.OK);
        
        Gtk.Label label = new Gtk.Label(
            _("Merge this person into the selected person. This cannot be undone."));
        label.set_line_wrap(true);
        label.set_alignment(0, 0.5f);
        dialog.vbox.pack_start(label, false, false, 0);
        
        Gtk.ComboBox combo = new Gtk.ComboBox();
        for (int ctr = 0; ctr < labels.length; ctr++)
            combo.append_text(labels[ctr]);
        combo.set_active(0);
        dialog.vbox.pack_start(combo, false, false, 0);
        
        dialog.show_all();
        if (dialog.run() == Gtk.ResponseType.OK) {
            int active = combo.get_active();
            if (active >= 0 && active < candidates.length) {
                host.merge_people(candidates[active], person.id);
                show_overview(true);
            }
        }
        dialog.destroy();
    }
    
    private void forget_person(Spit.Views.PersonSummary person) {
        Gtk.Dialog dialog = new Gtk.Dialog();
        dialog.set_title(_("Forget Person"));
        dialog.set_transient_for((Gtk.Window) get_toplevel());
        dialog.set_modal(true);
        dialog.add_button(Gtk.Stock.CANCEL, Gtk.ResponseType.CANCEL);
        dialog.add_button(_("_Forget"), Gtk.ResponseType.OK);
        dialog.set_default_response(Gtk.ResponseType.CANCEL);
        
        Gtk.Label label = new Gtk.Label(
            _("Remove this person from the People list? The photos stay in your library."));
        label.set_line_wrap(true);
        label.set_alignment(0, 0.5f);
        dialog.vbox.pack_start(label, false, false, 0);
        
        dialog.show_all();
        if (dialog.run() == Gtk.ResponseType.OK) {
            host.delete_person(person.id);
            show_overview(true);
        }
        dialog.destroy();
    }
}
