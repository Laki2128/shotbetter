/* Copyright 2026
 *
 * Find Duplicates view for Shotbetter.
 *
 * The host owns the photo database and performs the hash lookup.  This plugin
 * only presents identical-content groups and lets the user choose which copy
 * to keep.  Removing extras goes through the host's normal trash command, so
 * it stays undoable and the library index remains consistent.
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
        ? new FindDuplicatesModule(params->module_file) : null;
}

private class FindDuplicatesModule : Object, Spit.Module {
    private Spit.Pluggable[] pluggables = new Spit.Pluggable[0];
    
    public FindDuplicatesModule(GLib.File module_file) {
        pluggables += new FindDuplicatesDescriptor();
    }
    
    public unowned string get_module_name() {
        return "Find Duplicates";
    }
    
    public unowned string get_version() {
        return _VERSION;
    }
    
    public unowned string get_id() {
        return "org.laki.shotbetter.find-duplicates";
    }
    
    public unowned Spit.Pluggable[]? get_pluggables() {
        return pluggables;
    }
}

private class FindDuplicatesDescriptor : Object, Spit.Pluggable,
    Spit.Views.Descriptor {
    public const string ID = "org.laki.shotbetter.find-duplicates.view";
    
    public int get_pluggable_interface(int min_host_interface, int max_host_interface) {
        return Spit.negotiate_interfaces(min_host_interface, max_host_interface,
            Spit.Views.CURRENT_INTERFACE);
    }
    
    public unowned string get_id() {
        return ID;
    }
    
    public unowned string get_pluggable_name() {
        return "Find Duplicates";
    }
    
    public void get_info(out Spit.PluggableInfo info) {
        info = Spit.PluggableInfo();
        info.version = _VERSION;
        info.brief_description =
            "Find photos with matching file or preview hashes and move extra copies to Trash.";
        info.authors = "Shotbetter contributors";
        info.copyright = "Copyright 2026 Shotbetter contributors";
        info.license = "LGPL-2.1-or-later";
        info.is_license_wordwrapped = false;
        info.website_name = "Shotbetter";
    }
    
    public void activation(bool enabled) {
    }
    
    public unowned string get_view_name() {
        return "Find Duplicates";
    }
    
    public string? get_view_icon_name() {
        return "edit-find";
    }
    
    public Spit.MediaAnalysis.Capabilities get_required_capabilities() {
        return Spit.MediaAnalysis.Capabilities.NONE;
    }
    
    public Spit.Views.SearchCapabilities get_search_capabilities() {
        return Spit.Views.SearchCapabilities.NONE;
    }
    
    public Gtk.Widget create_view_widget(Spit.Views.HostInterface host) {
        return new DuplicatesView(host);
    }
}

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
    
    public void start(Gtk.ListStore model, int64[] new_ids, int size, int column) {
        generation++;
        uint current_generation = generation;
        this.model = model;
        this.ids = new_ids;
        this.size = size;
        this.column = column;
        index = 0;
        
        if (new_ids.length == 0)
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

private class DuplicatesView : Gtk.VBox {
    private const int GROUP_THUMB = 48;
    private const int COPY_THUMB = 72;
    
    private Spit.Views.HostInterface host;
    private Gtk.ToolButton refresh_button;
    private Gtk.ToolButton trash_button;
    private Gtk.Label group_count = new Gtk.Label("");
    private Gtk.Label heading = new Gtk.Label("");
    private Gtk.Label subtitle = new Gtk.Label("");
    
    private Gtk.ListStore group_model = new Gtk.ListStore(3, typeof(Gdk.Pixbuf),
        typeof(string), typeof(string));
    private Gtk.TreeView group_view;
    private Gtk.ListStore detail_model = new Gtk.ListStore(4, typeof(bool),
        typeof(Gdk.Pixbuf), typeof(string), typeof(string));
    private Gtk.TreeView detail_view;
    
    private Spit.Views.DuplicateGroup[] groups = new Spit.Views.DuplicateGroup[0];
    private Spit.Views.DuplicateGroup? selected_group = null;
    private ThumbnailLoader group_thumbnails;
    private ThumbnailLoader detail_thumbnails;
    
    public DuplicatesView(Spit.Views.HostInterface host) {
        this.host = host;
        group_thumbnails = new ThumbnailLoader(host);
        detail_thumbnails = new ThumbnailLoader(host);
        
        set_border_width(0);
        set_spacing(0);
        
        build_toolbar();
        pack_start(build_toolbar_widget(), false, false, 0);
        
        Gtk.HPaned paned = new Gtk.HPaned();
        paned.pack1(build_group_pane(), false, false);
        paned.pack2(build_detail_pane(), true, false);
        paned.set_position(300);
        pack_start(paned, true, true, 0);
        
        show_all();
        refresh();
    }
    
    private Gtk.Widget build_toolbar_widget() {
        Gtk.Toolbar toolbar = new Gtk.Toolbar();
        toolbar.set_icon_size(Gtk.IconSize.SMALL_TOOLBAR);
        toolbar.insert(refresh_button, -1);
        toolbar.insert(new Gtk.SeparatorToolItem(), -1);
        toolbar.insert(trash_button, -1);
        
        return toolbar;
    }
    
    private void build_toolbar() {
        refresh_button = new Gtk.ToolButton.from_stock(Gtk.Stock.REFRESH);
        refresh_button.set_label(_("Refresh"));
        refresh_button.set_tooltip_text(_("Scan the library for identical photos"));
        refresh_button.is_important = true;
        refresh_button.clicked.connect(refresh);
        
        trash_button = new Gtk.ToolButton.from_stock(Gtk.Stock.DELETE);
        trash_button.set_label(_("Trash Unkept"));
        trash_button.set_tooltip_text(
            _("Move all copies that are not marked Keep to the Shotbetter trash"));
        trash_button.is_important = true;
        trash_button.set_sensitive(false);
        trash_button.clicked.connect(trash_unkept);
    }
    
    private Gtk.Widget build_group_pane() {
        Gtk.VBox pane = new Gtk.VBox(false, 4);
        pane.set_border_width(8);
        
        Gtk.HBox header = new Gtk.HBox(false, 6);
        Gtk.Label title = new Gtk.Label("");
        title.set_markup("<b>%s</b>".printf(
            GLib.Markup.escape_text(_("Duplicate groups"))));
        title.set_alignment(0, 0.5f);
        header.pack_start(title, true, true, 0);
        group_count.set_alignment(1, 0.5f);
        header.pack_end(group_count, false, false, 0);
        pane.pack_start(header, false, false, 0);
        
        group_view = new Gtk.TreeView.with_model(group_model);
        group_view.set_headers_visible(false);
        group_view.set_show_expanders(false);
        group_view.set_enable_search(false);
        group_view.set_rules_hint(false);
        group_view.set_tooltip_column(2);
        
        Gtk.TreeViewColumn picture_column = new Gtk.TreeViewColumn();
        Gtk.CellRendererPixbuf picture = new Gtk.CellRendererPixbuf();
        picture_column.pack_start(picture, false);
        picture_column.add_attribute(picture, "pixbuf", 0);
        picture_column.set_spacing(6);
        group_view.append_column(picture_column);
        
        Gtk.TreeViewColumn text_column = new Gtk.TreeViewColumn();
        Gtk.CellRendererText text = new Gtk.CellRendererText();
        text.ellipsize = Pango.EllipsizeMode.END;
        text_column.pack_start(text, true);
        text_column.add_attribute(text, "markup", 1);
        text_column.set_expand(true);
        group_view.append_column(text_column);
        
        group_view.get_selection().set_mode(Gtk.SelectionMode.SINGLE);
        group_view.get_selection().changed.connect(on_group_selection_changed);
        
        Gtk.ScrolledWindow scrolled = new Gtk.ScrolledWindow(null, null);
        scrolled.set_policy(Gtk.PolicyType.NEVER, Gtk.PolicyType.AUTOMATIC);
        scrolled.set_shadow_type(Gtk.ShadowType.IN);
        scrolled.add(group_view);
        pane.pack_start(scrolled, true, true, 0);
        
        return pane;
    }
    
    private Gtk.Widget build_detail_pane() {
        Gtk.VBox pane = new Gtk.VBox(false, 4);
        pane.set_border_width(8);
        
        Gtk.VBox header = new Gtk.VBox(false, 1);
        heading.set_alignment(0, 0.5f);
        heading.set_ellipsize(Pango.EllipsizeMode.END);
        header.pack_start(heading, false, false, 0);
        subtitle.set_alignment(0, 0.5f);
        subtitle.set_ellipsize(Pango.EllipsizeMode.END);
        header.pack_start(subtitle, false, false, 0);
        pane.pack_start(header, false, false, 0);
        
        detail_view = new Gtk.TreeView.with_model(detail_model);
        detail_view.set_headers_visible(false);
        detail_view.set_show_expanders(false);
        detail_view.set_enable_search(false);
        detail_view.set_rules_hint(false);
        detail_view.set_tooltip_column(3);
        
        Gtk.TreeViewColumn keep_column = new Gtk.TreeViewColumn();
        Gtk.CellRendererToggle keep = new Gtk.CellRendererToggle();
        keep.set_activatable(true);
        keep_column.pack_start(keep, false);
        keep_column.add_attribute(keep, "active", 0);
        keep_column.set_title(_("Keep"));
        keep.toggled.connect(on_keep_toggled);
        detail_view.append_column(keep_column);
        
        Gtk.TreeViewColumn picture_column = new Gtk.TreeViewColumn();
        Gtk.CellRendererPixbuf picture = new Gtk.CellRendererPixbuf();
        picture_column.pack_start(picture, false);
        picture_column.add_attribute(picture, "pixbuf", 1);
        picture_column.set_spacing(6);
        detail_view.append_column(picture_column);
        
        Gtk.TreeViewColumn text_column = new Gtk.TreeViewColumn();
        Gtk.CellRendererText text = new Gtk.CellRendererText();
        text.ellipsize = Pango.EllipsizeMode.END;
        text_column.pack_start(text, true);
        text_column.add_attribute(text, "markup", 2);
        text_column.set_expand(true);
        detail_view.append_column(text_column);
        
        detail_view.row_activated.connect(on_row_activated);
        
        Gtk.ScrolledWindow scrolled = new Gtk.ScrolledWindow(null, null);
        scrolled.set_policy(Gtk.PolicyType.AUTOMATIC, Gtk.PolicyType.AUTOMATIC);
        scrolled.set_shadow_type(Gtk.ShadowType.IN);
        scrolled.add(detail_view);
        pane.pack_start(scrolled, true, true, 0);
        
        return pane;
    }
    
    private void refresh() {
        group_thumbnails.cancel();
        detail_thumbnails.cancel();
        selected_group = null;
        groups = host.get_duplicate_groups();
        
        group_model.clear();
        int64[] cover_ids = new int64[0];
        for (int ctr = 0; ctr < groups.length; ctr++) {
            Spit.Views.DuplicateGroup group = groups[ctr];
            Spit.Views.DuplicatePhoto first = group.photos[0];
            string name = GLib.Path.get_basename(first.path);
            string summary = (group.kind == "exact")
                ? ngettext("%d identical copy", "%d identical copies",
                    group.photos.length).printf(group.photos.length)
                : ngettext("%d matching copy", "%d matching copies",
                    group.photos.length).printf(group.photos.length);
            string markup = "<b>%s</b>\n<span size=\"small\">%s</span>".printf(
                GLib.Markup.escape_text(summary), GLib.Markup.escape_text(name));
            
            Gtk.TreeIter iter;
            group_model.append(out iter);
            group_model.set(iter, 0, make_placeholder(GROUP_THUMB), 1, markup,
                2, first.path, -1);
            cover_ids += first.id;
        }
        
        group_count.set_text((groups.length == 1)
            ? _("1 group") : _("%d groups").printf(groups.length));
        group_thumbnails.start(group_model, cover_ids, GROUP_THUMB, 0);
        
        if (groups.length == 0) {
            heading.set_markup("<b>%s</b>".printf(
                GLib.Markup.escape_text(_("No duplicates found"))));
            subtitle.set_text(
                _("Identical files are matched by content hash, not by filename."));
            detail_model.clear();
            trash_button.set_sensitive(false);
            group_view.get_selection().unselect_all();
            
            return;
        }
        
        Gtk.TreePath path = new Gtk.TreePath.from_string("0");
        group_view.get_selection().select_path(path);
        group_view.scroll_to_cell(path, null, false, 0.5f, 0.5f);
        on_group_selection_changed();
    }
    
    private Gdk.Pixbuf make_placeholder(int size) {
        Gdk.Pixbuf placeholder = new Gdk.Pixbuf(Gdk.Colorspace.RGB, true, 8,
            size, size);
        placeholder.fill(0x00000000);
        
        return placeholder;
    }
    
    private void on_group_selection_changed() {
        Gtk.TreeModel model;
        Gtk.TreeIter iter;
        if (!group_view.get_selection().get_selected(out model, out iter)) {
            selected_group = null;
            trash_button.set_sensitive(false);
            
            return;
        }
        
        Gtk.TreePath? path = model.get_path(iter);
        if (path == null)
            return;
        
        int index = int.parse(path.to_string());
        if (index < 0 || index >= groups.length)
            return;
        
        show_group(groups[index]);
    }
    
    private void show_group(Spit.Views.DuplicateGroup group) {
        selected_group = group;
        group_thumbnails.cancel();
        detail_thumbnails.cancel();
        detail_model.clear();
        
        string summary = (group.kind == "exact")
            ? ngettext("%d identical copy", "%d identical copies",
                group.photos.length).printf(group.photos.length)
            : ngettext("%d matching copy", "%d matching copies",
                group.photos.length).printf(group.photos.length);
        heading.set_markup("<b>%s</b>".printf(
            GLib.Markup.escape_text(summary)));
        string explanation = (group.kind == "exact")
            ? _("These files have identical content hashes.")
            : _("These photos share the same embedded image preview; file bytes or metadata differ.");
        subtitle.set_text("%s  %s".printf(explanation,
            _("Keep at least one copy. Unkept copies can be moved to Trash.")));
        
        int64[] photo_ids = new int64[0];
        int64 total_size = 0;
        for (int ctr = 0; ctr < group.photos.length; ctr++) {
            Spit.Views.DuplicatePhoto photo = group.photos[ctr];
            string title = (photo.title != null) ? photo.title : GLib.Path.get_basename(photo.path);
            string details = "%s  ·  %s".printf(GLib.format_size((uint64) photo.filesize),
                format_date(photo.time_created));
            string markup = "<b>%s</b>\n<span size=\"small\">%s</span>".printf(
                GLib.Markup.escape_text(title), GLib.Markup.escape_text(details));
            
            Gtk.TreeIter iter;
            detail_model.append(out iter);
            detail_model.set(iter, 0, ctr == 0, 1, make_placeholder(COPY_THUMB),
                2, markup, 3, photo.path, -1);
            photo_ids += photo.id;
            total_size += photo.filesize;
        }
        
        subtitle.set_text("%s  ·  %s".printf(
            explanation, _("Total size: %s").printf(
                GLib.format_size((uint64) total_size))));
        detail_thumbnails.start(detail_model, photo_ids, COPY_THUMB, 1);
        trash_button.set_sensitive(true);
    }
    
    private string format_date(int64 timestamp) {
        if (timestamp <= 0)
            return _("Unknown date");
        
        DateTime date = new DateTime.from_unix_local(timestamp);
        
        return date.format("%Y-%m-%d");
    }
    
    private void on_keep_toggled(string path_string) {
        Gtk.TreeIter iter;
        if (!detail_model.get_iter_from_string(out iter, path_string))
            return;
        
        bool active;
        detail_model.get(iter, 0, out active);
        detail_model.set(iter, 0, !active);
    }
    
    private void on_row_activated(Gtk.TreePath path, Gtk.TreeViewColumn column) {
        if (selected_group == null)
            return;
        
        int index = int.parse(path.to_string());
        if (index < 0 || index >= selected_group.photos.length)
            return;
        
        host.open_photo(selected_group.photos[index].id);
    }
    
    private void trash_unkept() {
        if (selected_group == null)
            return;
        
        int64[] ids = new int64[0];
        int kept = 0;
        for (int ctr = 0; ctr < selected_group.photos.length; ctr++) {
            Gtk.TreeIter iter;
            if (!detail_model.get_iter_from_string(out iter, ctr.to_string()))
                continue;
            
            bool keep;
            detail_model.get(iter, 0, out keep);
            if (keep)
                kept++;
            else
                ids += selected_group.photos[ctr].id;
        }
        
        if (kept == 0) {
            show_message(Gtk.MessageType.WARNING,
                _("Keep at least one copy before moving the others to Trash."));
            
            return;
        }
        
        if (ids.length == 0) {
            show_message(Gtk.MessageType.INFO,
                _("Every copy is marked Keep. Nothing to move to Trash."));
            
            return;
        }
        
        Gtk.Dialog dialog = new Gtk.Dialog();
        dialog.set_title(_("Move Duplicates to Trash"));
        dialog.set_transient_for((Gtk.Window) get_toplevel());
        dialog.set_modal(true);
        dialog.add_button(Gtk.Stock.CANCEL, Gtk.ResponseType.CANCEL);
        dialog.add_button(_("_Move to Trash"), Gtk.ResponseType.OK);
        dialog.set_default_response(Gtk.ResponseType.CANCEL);
        
        Gtk.Label label = new Gtk.Label(ngettext(
            "Move %d unkept copy to the Shotbetter trash?",
            "Move %d unkept copies to the Shotbetter trash?",
            ids.length).printf(ids.length));
        label.set_line_wrap(true);
        label.set_alignment(0, 0.5f);
        dialog.vbox.pack_start(label, false, false, 0);
        
        dialog.show_all();
        if (dialog.run() == Gtk.ResponseType.OK) {
            host.trash_photos(ids);
            refresh();
        }
        dialog.destroy();
    }
    
    private void show_message(Gtk.MessageType type, string message) {
        Gtk.MessageDialog dialog = new Gtk.MessageDialog(null, 0, type,
            Gtk.ButtonsType.OK, message);
        dialog.run();
        dialog.destroy();
    }
}
