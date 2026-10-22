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

private class ThumbnailLoader : Object {
    private Spit.Views.HostInterface host;
    private Gtk.ListStore? model = null;
    private int64[] ids = new int64[0];
    private bool faces = false;
    private int size = 0;
    private int index = 0;
    private uint generation = 0;
    
    public ThumbnailLoader(Spit.Views.HostInterface host) {
        this.host = host;
    }
    
    public void cancel() {
        generation++;
    }
    
    public void start(Gtk.ListStore model, int64[] new_ids, bool faces, int size) {
        generation++;
        uint current_generation = generation;
        this.model = model;
        // Duplicate into the field.  A Vala closure that refers directly to the
        // parameter would capture the caller's array pointer without owning it,
        // so a local array could be freed before the idle callback runs.
        this.ids = new_ids;
        this.faces = faces;
        this.size = size;
        index = 0;
        
        if (new_ids.length == 0)
            return;
        
        GLib.Idle.add(() => {
            if (current_generation != generation)
                return false;
            
            Gtk.ListStore? target = this.model;
            if (target == null)
                return false;
            
            // Reserve this batch before doing any work.  Loading a thumbnail
            // can run nested GTK work, and the old loop's mutable index let a
            // nested idle call skip the rest of the current batch.
            int start = index;
            int end = int.min(start + 4, ids.length);
            index = end;
            
            for (int current = start; current < end; current++) {
                Gdk.Pixbuf? pixbuf = faces
                    ? host.get_face_thumbnail(ids[current], size)
                    : host.get_photo_thumbnail(ids[current], size);
                if (pixbuf == null)
                    continue;
                
                Gtk.TreeIter iter;
                if (target.get_iter_from_string(out iter, current.to_string()))
                    target.set(iter, 0, pixbuf, -1);
            }
            
            return index < ids.length;
        }, GLib.Priority.LOW);
    }
}

private class PeopleView : Gtk.VBox {
    private const int PERSON_LIST_THUMB = 40;
    private const int PHOTO_TILE_SIZE = 128;
    
    private Spit.Views.HostInterface host;
    private Gtk.Toolbar toolbar = new Gtk.Toolbar();
    private Gtk.ToolButton refresh_button;
    private Gtk.ToolButton rename_button;
    private Gtk.ToolButton merge_button;
    private Gtk.ToolButton forget_button;
    
    private Gtk.Label people_count = new Gtk.Label("");
    private Gtk.ListStore people_model = new Gtk.ListStore(3, typeof(Gdk.Pixbuf),
        typeof(string), typeof(string));
    private Gtk.TreeView people_view;
    private Gtk.Label heading = new Gtk.Label("");
    private Gtk.Label subtitle = new Gtk.Label("");
    private Gtk.VBox photo_body = new Gtk.VBox(false, 0);
    
    private Spit.Views.PersonSummary[] people = new Spit.Views.PersonSummary[0];
    private Spit.Views.PersonSummary? selected_person = null;
    private int64[] current_photo_ids = new int64[0];
    
    private ThumbnailLoader people_thumbnails;
    private ThumbnailLoader photo_thumbnails;
    
    public PeopleView(Spit.Views.HostInterface host) {
        this.host = host;
        people_thumbnails = new ThumbnailLoader(host);
        photo_thumbnails = new ThumbnailLoader(host);
        
        set_border_width(0);
        set_spacing(0);
        
        build_toolbar();
        pack_start(toolbar, false, false, 0);
        
        Gtk.HPaned paned = new Gtk.HPaned();
        paned.pack1(build_people_pane(), false, false);
        paned.pack2(build_photo_pane(), true, false);
        paned.set_position(244);
        pack_start(paned, true, true, 0);
        
        show_all();
        reload_people(0);
    }
    
    private void build_toolbar() {
        toolbar.set_icon_size(Gtk.IconSize.SMALL_TOOLBAR);
        
        refresh_button = new Gtk.ToolButton.from_stock(Gtk.Stock.REFRESH);
        refresh_button.set_label(_("Refresh"));
        refresh_button.set_tooltip_text(_("Reload the list of people"));
        refresh_button.is_important = true;
        refresh_button.clicked.connect(() => reload_people(
            selected_person != null ? selected_person.id : 0));
        toolbar.insert(refresh_button, -1);
        
        toolbar.insert(new Gtk.SeparatorToolItem(), -1);
        
        rename_button = new Gtk.ToolButton.from_stock(Gtk.Stock.EDIT);
        rename_button.set_label(_("Rename"));
        rename_button.set_tooltip_text(_("Rename the selected person"));
        rename_button.is_important = true;
        rename_button.clicked.connect(() => {
            if (selected_person != null)
                rename_person(selected_person);
        });
        toolbar.insert(rename_button, -1);
        
        merge_button = new Gtk.ToolButton.from_stock(Gtk.Stock.ADD);
        merge_button.set_label(_("Merge"));
        merge_button.set_tooltip_text(_("Merge the selected person with another person"));
        merge_button.is_important = true;
        merge_button.clicked.connect(() => {
            if (selected_person != null)
                merge_person(selected_person);
        });
        toolbar.insert(merge_button, -1);
        
        forget_button = new Gtk.ToolButton.from_stock(Gtk.Stock.DELETE);
        forget_button.set_label(_("Forget"));
        forget_button.set_tooltip_text(_("Remove this person from the list; photos stay in the library"));
        forget_button.is_important = true;
        forget_button.clicked.connect(() => {
            if (selected_person != null)
                forget_person(selected_person);
        });
        toolbar.insert(forget_button, -1);
    }
    
    private Gtk.Widget build_people_pane() {
        Gtk.VBox pane = new Gtk.VBox(false, 4);
        pane.set_border_width(8);
        
        Gtk.HBox header = new Gtk.HBox(false, 6);
        Gtk.Label title = new Gtk.Label("");
        title.set_markup("<b>%s</b>".printf(GLib.Markup.escape_text(_("People"))));
        title.set_alignment(0, 0.5f);
        header.pack_start(title, true, true, 0);
        people_count.set_alignment(1, 0.5f);
        header.pack_end(people_count, false, false, 0);
        pane.pack_start(header, false, false, 0);
        
        people_view = new Gtk.TreeView.with_model(people_model);
        people_view.set_headers_visible(false);
        people_view.set_show_expanders(false);
        people_view.set_enable_search(false);
        people_view.set_rules_hint(false);
        people_view.set_tooltip_column(2);
        
        Gtk.TreeViewColumn picture_column = new Gtk.TreeViewColumn();
        Gtk.CellRendererPixbuf picture = new Gtk.CellRendererPixbuf();
        picture_column.pack_start(picture, false);
        picture_column.add_attribute(picture, "pixbuf", 0);
        picture_column.set_spacing(6);
        people_view.append_column(picture_column);
        
        Gtk.TreeViewColumn text_column = new Gtk.TreeViewColumn();
        Gtk.CellRendererText text = new Gtk.CellRendererText();
        text.ellipsize = Pango.EllipsizeMode.END;
        text_column.pack_start(text, true);
        text_column.add_attribute(text, "markup", 1);
        text_column.set_expand(true);
        people_view.append_column(text_column);
        
        people_view.get_selection().set_mode(Gtk.SelectionMode.SINGLE);
        people_view.get_selection().changed.connect(on_people_selection_changed);
        
        Gtk.ScrolledWindow scrolled = new Gtk.ScrolledWindow(null, null);
        scrolled.set_policy(Gtk.PolicyType.NEVER, Gtk.PolicyType.AUTOMATIC);
        scrolled.set_shadow_type(Gtk.ShadowType.IN);
        scrolled.add(people_view);
        pane.pack_start(scrolled, true, true, 0);
        
        return pane;
    }
    
    private Gtk.Widget build_photo_pane() {
        Gtk.VBox pane = new Gtk.VBox(false, 0);
        pane.set_border_width(8);
        
        Gtk.VBox header = new Gtk.VBox(false, 1);
        heading.set_alignment(0, 0.5f);
        heading.set_ellipsize(Pango.EllipsizeMode.END);
        header.pack_start(heading, false, false, 0);
        subtitle.set_alignment(0, 0.5f);
        subtitle.set_ellipsize(Pango.EllipsizeMode.END);
        header.pack_start(subtitle, false, false, 0);
        pane.pack_start(header, false, false, 0);
        
        pane.pack_start(photo_body, true, true, 0);
        
        return pane;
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
    
    private Gtk.IconView create_photo_view(Gtk.ListStore model) {
        Gtk.IconView view = new Gtk.IconView.with_model(model);
        view.set_pixbuf_column(0);
        view.set_markup_column(1);
        view.set_tooltip_column(2);
        view.set_selection_mode(Gtk.SelectionMode.SINGLE);
        view.set_columns(-1);
        view.set_item_width(PHOTO_TILE_SIZE + 24);
        view.set_item_padding(3);
        view.set_margin(6);
        view.set_spacing(6);
        view.set_row_spacing(6);
        view.set_column_spacing(6);
        
        return view;
    }
    
    private void set_actions_sensitive(bool sensitive) {
        rename_button.set_sensitive(sensitive);
        merge_button.set_sensitive(sensitive);
        forget_button.set_sensitive(sensitive);
    }
    
    private void reload_people(int64 keep_person_id) {
        if (keep_person_id == 0 && selected_person != null)
            keep_person_id = selected_person.id;
        
        people_thumbnails.cancel();
        photo_thumbnails.cancel();
        people = host.get_people();
        
        people_model.clear();
        Gdk.Pixbuf placeholder = make_placeholder(PERSON_LIST_THUMB);
        int64[] cover_face_ids = new int64[0];
        int selected_index = -1;
        
        for (int ctr = 0; ctr < people.length; ctr++) {
            Spit.Views.PersonSummary person = people[ctr];
            string name = person.name ?? _("Unnamed person");
            string count = (person.face_count == 1)
                ? _("1 face") : _("%d faces").printf(person.face_count);
            string markup = "<b>%s</b>\n<span size=\"small\">%s</span>".printf(
                GLib.Markup.escape_text(name), GLib.Markup.escape_text(count));
            
            Gtk.TreeIter iter;
            people_model.append(out iter);
            people_model.set(iter, 0, placeholder, 1, markup, 2, name, -1);
            cover_face_ids += person.cover_face_id;
            
            if (person.id == keep_person_id)
                selected_index = ctr;
        }
        
        people_count.set_text((people.length == 1)
            ? _("1 person") : _("%d people").printf(people.length));
        
        if (people.length == 0) {
            selected_person = null;
            current_photo_ids = new int64[0];
            set_actions_sensitive(false);
            heading.set_markup("<b>%s</b>".printf(
                GLib.Markup.escape_text(_("No people yet"))));
            subtitle.set_text(
                _("Select photos and choose Photos > Recognize Faces to get started."));
            clear_box(photo_body);
            
            return;
        }
        
        people_thumbnails.start(people_model, cover_face_ids, true, PERSON_LIST_THUMB);
        
        if (selected_index < 0)
            selected_index = 0;
        
        selected_person = null;
        Gtk.TreePath path = new Gtk.TreePath.from_string(selected_index.to_string());
        people_view.get_selection().select_path(path);
        people_view.scroll_to_cell(path, null, false, 0.5f, 0.5f);
        
        // select_path() normally emits selection-changed synchronously.  Fall
        // back to updating manually if the path was already selected.
        if (selected_person == null)
            on_people_selection_changed();
    }
    
    private void on_people_selection_changed() {
        Gtk.TreeModel model;
        Gtk.TreeIter iter;
        if (!people_view.get_selection().get_selected(out model, out iter)) {
            selected_person = null;
            set_actions_sensitive(false);
            
            return;
        }
        
        Gtk.TreePath? path = model.get_path(iter);
        if (path == null)
            return;
        
        int index = int.parse(path.to_string());
        if (index < 0 || index >= people.length)
            return;
        
        show_person(people[index]);
    }
    
    private void show_person(Spit.Views.PersonSummary person) {
        selected_person = person;
        set_actions_sensitive(true);
        
        string name = person.name ?? _("Unnamed person");
        heading.set_markup("<b>%s</b>".printf(GLib.Markup.escape_text(name)));
        
        photo_thumbnails.cancel();
        clear_box(photo_body);
        current_photo_ids = host.get_person_photo_ids(person.id);
        
        string face_count = (person.face_count == 1)
            ? _("1 face") : _("%d faces").printf(person.face_count);
        string photo_count = (current_photo_ids.length == 1)
            ? _("1 photo") : _("%d photos").printf(current_photo_ids.length);
        subtitle.set_text("%s · %s".printf(photo_count, face_count));
        
        if (current_photo_ids.length == 0) {
            photo_body.pack_start(create_empty_message(
                _("No photos remain for this person.")), true, true, 0);
            photo_body.show_all();
            
            return;
        }
        
        Gtk.ListStore model = new Gtk.ListStore(3, typeof(Gdk.Pixbuf),
            typeof(string), typeof(string));
        Gtk.IconView view = create_photo_view(model);
        view.item_activated.connect(on_photo_activated);
        
        Gdk.Pixbuf placeholder = make_placeholder(PHOTO_TILE_SIZE);
        for (int ctr = 0; ctr < current_photo_ids.length; ctr++) {
            Gtk.TreeIter iter;
            model.append(out iter);
            model.set(iter, 0, placeholder, 1, "", 2, _("Open photo"), -1);
        }
        
        Gtk.ScrolledWindow scrolled = new Gtk.ScrolledWindow(null, null);
        scrolled.set_policy(Gtk.PolicyType.AUTOMATIC, Gtk.PolicyType.AUTOMATIC);
        scrolled.set_shadow_type(Gtk.ShadowType.IN);
        scrolled.add(view);
        photo_body.pack_start(scrolled, true, true, 0);
        photo_body.show_all();
        
        photo_thumbnails.start(model, current_photo_ids, false, PHOTO_TILE_SIZE);
    }
    
    private void on_photo_activated(Gtk.TreePath path) {
        int index = int.parse(path.to_string());
        if (index < 0 || index >= current_photo_ids.length)
            return;
        
        host.open_photo(current_photo_ids[index]);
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
            reload_people(person.id);
        }
        dialog.destroy();
    }
    
    private void merge_person(Spit.Views.PersonSummary person) {
        int64[] candidates = new int64[0];
        string[] labels = new string[0];
        
        foreach (Spit.Views.PersonSummary other in people) {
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
                reload_people(candidates[active]);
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
            reload_people(0);
        }
        dialog.destroy();
    }
}
