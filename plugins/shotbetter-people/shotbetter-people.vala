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
    private const int TILE_SIZE = 112;
    private const int COLUMNS = 5;
    private const int PHOTO_TILE_SIZE = 132;
    
    private Spit.Views.HostInterface host;
    private Gtk.VBox overview = new Gtk.VBox(false, 10);
    private Gtk.VBox detail = new Gtk.VBox(false, 10);
    
    public PeopleView(Spit.Views.HostInterface host) {
        this.host = host;
        
        set_border_width(16);
        
        pack_start(overview, true, true, 0);
        pack_start(detail, true, true, 0);
        detail.hide();
        
        map.connect(() => {
            if (detail.get_visible())
                return;
            
            build_overview();
        });
        
        build_overview();
        show_all();
        detail.hide();
    }
    
    private void clear_box(Gtk.Box box) {
        foreach (Gtk.Widget child in box.get_children())
            box.remove(child);
    }
    
    private Gtk.Widget create_header(string title, string subtitle) {
        Gtk.VBox header = new Gtk.VBox(false, 2);
        
        Gtk.Label title_label = new Gtk.Label("");
        title_label.set_markup("<span size=\"x-large\" weight=\"bold\">%s</span>".printf(
            GLib.Markup.escape_text(title)));
        title_label.set_alignment(0, 0.5f);
        header.pack_start(title_label, false, false, 0);
        
        Gtk.Label subtitle_label = new Gtk.Label(subtitle);
        subtitle_label.set_alignment(0, 0.5f);
        subtitle_label.set_line_wrap(true);
        header.pack_start(subtitle_label, false, false, 0);
        
        return header;
    }
    
    private void build_overview() {
        clear_box(overview);
        
        Gtk.HBox toolbar = new Gtk.HBox(false, 8);
        Gtk.Widget header = create_header(_("People"),
            _("Faces are grouped locally. Names, merges and removals are saved in this library."));
        toolbar.pack_start(header, true, true, 0);
        
        Gtk.Button refresh = new Gtk.Button.with_mnemonic(_("_Refresh"));
        refresh.clicked.connect(build_overview);
        toolbar.pack_end(refresh, false, false, 0);
        overview.pack_start(toolbar, false, false, 0);
        
        Spit.Views.PersonSummary[] people = host.get_people();
        if (people.length == 0) {
            Gtk.Label empty = new Gtk.Label(
                _("No faces are indexed yet. Select photos and choose "
                + "Photos > Recognize Faces to get started."));
            empty.set_line_wrap(true);
            empty.set_alignment(0, 0);
            overview.pack_start(empty, false, false, 0);
            
            return;
        }
        
        Gtk.ScrolledWindow scrolled = new Gtk.ScrolledWindow(null, null);
        scrolled.set_policy(Gtk.PolicyType.AUTOMATIC, Gtk.PolicyType.AUTOMATIC);
        scrolled.set_shadow_type(Gtk.ShadowType.IN);
        
        Gtk.Table table = new Gtk.Table((uint) ((people.length + COLUMNS - 1) / COLUMNS),
            COLUMNS, true);
        table.set_row_spacings(12);
        table.set_col_spacings(12);
        
        for (int ctr = 0; ctr < people.length; ctr++) {
            Spit.Views.PersonSummary person = people[ctr];
            Gtk.Widget tile = create_person_tile(person);
            table.attach(tile, (uint) (ctr % COLUMNS), (uint) (ctr % COLUMNS + 1),
                (uint) (ctr / COLUMNS), (uint) (ctr / COLUMNS + 1),
                Gtk.AttachOptions.FILL, Gtk.AttachOptions.FILL, 0, 0);
        }
        
        scrolled.add_with_viewport(table);
        overview.pack_start(scrolled, true, true, 0);
        overview.show_all();
    }
    
    private Gtk.Widget create_person_tile(Spit.Views.PersonSummary person) {
        Gtk.VBox content = new Gtk.VBox(false, 4);
        
        Gdk.Pixbuf? pixbuf = host.get_face_thumbnail(person.cover_face_id, TILE_SIZE);
        Gtk.Image image = pixbuf != null
            ? new Gtk.Image.from_pixbuf(pixbuf)
            : new Gtk.Image.from_icon_name("avatar-default", Gtk.IconSize.DIALOG);
        image.set_size_request(TILE_SIZE, TILE_SIZE);
        content.pack_start(image, false, false, 0);
        
        Gtk.Label name = new Gtk.Label(person.name ?? _("Unnamed person"));
        name.set_ellipsize(Pango.EllipsizeMode.END);
        name.set_max_width_chars(18);
        content.pack_start(name, false, false, 0);
        
        Gtk.Label count = new Gtk.Label(
            (person.face_count == 1) ? _("1 face") : _("%d faces").printf(person.face_count));
        count.set_alignment(0.5f, 0.5f);
        content.pack_start(count, false, false, 0);
        
        Gtk.Button button = new Gtk.Button();
        button.set_relief(Gtk.ReliefStyle.NONE);
        button.add(content);
        button.clicked.connect(() => build_detail(person));
        
        return button;
    }
    
    private void build_detail(Spit.Views.PersonSummary person) {
        clear_box(detail);
        
        Gtk.HBox toolbar = new Gtk.HBox(false, 8);
        
        Gtk.Button back = new Gtk.Button.with_mnemonic(_("_Back"));
        back.clicked.connect(() => {
            detail.hide();
            overview.show();
            build_overview();
        });
        toolbar.pack_start(back, false, false, 0);
        
        string name_text = person.name ?? _("Unnamed person");
        Gtk.Widget header = create_header(name_text,
            (person.face_count == 1) ? _("1 face in this cluster")
                : _("%d faces in this cluster").printf(person.face_count));
        toolbar.pack_start(header, true, true, 0);
        
        Gtk.Button rename = new Gtk.Button.with_mnemonic(_("_Rename"));
        rename.clicked.connect(() => rename_person(person));
        toolbar.pack_end(rename, false, false, 0);
        
        Gtk.Button merge = new Gtk.Button.with_mnemonic(_("_Merge"));
        merge.clicked.connect(() => merge_person(person));
        toolbar.pack_end(merge, false, false, 0);
        
        Gtk.Button forget = new Gtk.Button.with_mnemonic(_("_Forget"));
        forget.clicked.connect(() => delete_person(person));
        toolbar.pack_end(forget, false, false, 0);
        
        detail.pack_start(toolbar, false, false, 0);
        
        int64[] photo_ids = host.get_person_photo_ids(person.id);
        if (photo_ids.length == 0) {
            Gtk.Label empty = new Gtk.Label(_("No photos remain in this cluster."));
            empty.set_alignment(0, 0);
            detail.pack_start(empty, false, false, 0);
        } else {
            Gtk.ScrolledWindow scrolled = new Gtk.ScrolledWindow(null, null);
            scrolled.set_policy(Gtk.PolicyType.AUTOMATIC, Gtk.PolicyType.AUTOMATIC);
            scrolled.set_shadow_type(Gtk.ShadowType.IN);
            
            Gtk.Table table = new Gtk.Table(
                (uint) ((photo_ids.length + COLUMNS - 1) / COLUMNS), COLUMNS, true);
            table.set_row_spacings(8);
            table.set_col_spacings(8);
            
            for (int ctr = 0; ctr < photo_ids.length; ctr++) {
                Gtk.Widget tile = create_photo_tile(photo_ids[ctr]);
                table.attach(tile, (uint) (ctr % COLUMNS), (uint) (ctr % COLUMNS + 1),
                    (uint) (ctr / COLUMNS), (uint) (ctr / COLUMNS + 1),
                    Gtk.AttachOptions.FILL, Gtk.AttachOptions.FILL, 0, 0);
            }
            
            scrolled.add_with_viewport(table);
            detail.pack_start(scrolled, true, true, 0);
        }
        
        overview.hide();
        detail.show_all();
    }
    
    private Gtk.Widget create_photo_tile(int64 photo_id) {
        Gdk.Pixbuf? pixbuf = host.get_photo_thumbnail(photo_id, PHOTO_TILE_SIZE);
        Gtk.Image image = pixbuf != null
            ? new Gtk.Image.from_pixbuf(pixbuf)
            : new Gtk.Image.from_icon_name("image-missing", Gtk.IconSize.DIALOG);
        image.set_size_request(PHOTO_TILE_SIZE, PHOTO_TILE_SIZE);
        
        Gtk.Button button = new Gtk.Button();
        button.set_relief(Gtk.ReliefStyle.NONE);
        button.set_tooltip_text(_("Open photo"));
        button.add(image);
        button.clicked.connect(() => host.open_photo(photo_id));
        
        return button;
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
                detail.hide();
                overview.show();
                build_overview();
            }
        }
        dialog.destroy();
    }
    
    private void delete_person(Spit.Views.PersonSummary person) {
        Gtk.Dialog dialog = new Gtk.Dialog();
        dialog.set_title(_("Forget Person"));
        dialog.set_transient_for((Gtk.Window) get_toplevel());
        dialog.set_modal(true);
        dialog.add_button(Gtk.Stock.CANCEL, Gtk.ResponseType.CANCEL);
        dialog.add_button(_("_Forget"), Gtk.ResponseType.OK);
        dialog.set_default_response(Gtk.ResponseType.CANCEL);
        
        Gtk.Label label = new Gtk.Label(
            _("Forget this person and remove all of their detected faces from the library?"));
        label.set_line_wrap(true);
        label.set_alignment(0, 0.5f);
        dialog.vbox.pack_start(label, false, false, 0);
        
        dialog.show_all();
        if (dialog.run() == Gtk.ResponseType.OK) {
            host.delete_person(person.id);
            detail.hide();
            overview.show();
            build_overview();
        }
        dialog.destroy();
    }
}
