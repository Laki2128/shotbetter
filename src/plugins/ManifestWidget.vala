/* SPDX-License-Identifier: GPL-3.0-or-later
 * Copyright 2011 Yorba Foundation
 *
 * This program is free software: you can redistribute it and/or modify
 * it under the terms of the GNU General Public License as published by
 * the Free Software Foundation, either version 3 of the License, or
 * (at your option) any later version.
 *
 * This program is distributed in the hope that it will be useful,
 * but WITHOUT ANY WARRANTY; without even the implied warranty of
 * MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE.  See the
 * GNU General Public License for more details.
 *
 * You should have received a copy of the GNU General Public License
 * along with this program.  If not, see <https://www.gnu.org/licenses/>.
 */

// Need this due to this bug:
// https://bugzilla.gnome.org/show_bug.cgi?id=642635
extern bool gtk_tree_view_column_cell_get_position(Gtk.TreeViewColumn column, Gtk.CellRenderer renderer,
    out int start_pos, out int width);

namespace Plugins {

public delegate bool HostSettingsAvailable(Spit.Pluggable pluggable);
public delegate Gtk.Widget? HostSettingsWidget(Spit.Pluggable pluggable);

public class ManifestWidgetMediator {
    public Gtk.Widget widget {
        get {
            return builder.get_object("plugin-manifest") as Gtk.Widget;
        }
    }

    private Gtk.Button about_button {
        get {
            return builder.get_object("about-plugin-button") as Gtk.Button;
        }
    }

    private Gtk.Button settings_button {
        get {
            return builder.get_object("settings-plugin-button") as Gtk.Button;
        }
    }

    private Gtk.Button browse_button {
        get {
            return builder.get_object("browse-plugins-button") as Gtk.Button;
        }
    }

    private Gtk.ScrolledWindow list_bin {
        get {
            return builder.get_object("plugin-list-scrolled-window") as Gtk.ScrolledWindow;
        }
    }

    private Gtk.Builder builder = AppWindow.create_builder();
    private ManifestListView list = new ManifestListView();
    
    // Plugins can provide their own Configurable settings widget.  Some host
    // features belong to a plugin even though the plugin itself does not
    // implement Configurable; these callbacks let the Preferences dialog
    // supply that host-side settings page for the selected plugin.
    public HostSettingsAvailable? host_settings_available;
    public HostSettingsWidget? host_settings_widget;

    public ManifestWidgetMediator() {
        list_bin.add_with_viewport(list);

        about_button.clicked.connect(on_about);
        settings_button.clicked.connect(on_settings);
        browse_button.clicked.connect(on_browse);
        list.get_selection().changed.connect(on_selection_changed);

        add_exclusivity_note();

        update_button_sensitivity();
    }

    // The host enforces exclusive groups, but users still need to know why
    // toggling one OCR engine clears another row.
    private void add_exclusivity_note() {
        bool has_ocr_group = false;
        bool has_exclusive_group = false;
        foreach (Spit.Pluggable pluggable in get_pluggables(true)) {
            Spit.ExclusiveGroup? group = pluggable as Spit.ExclusiveGroup;
            if (group == null || is_string_empty(group.get_exclusive_group()))
                continue;

            has_exclusive_group = true;
            if (group.get_exclusive_group() == "ocr")
                has_ocr_group = true;
        }

        if (!has_exclusive_group)
            return;

        Gtk.Label note = new Gtk.Label(has_ocr_group
            ? _("Only one OCR engine can be enabled.")
            : _("Plugins in the same exclusive group cannot be enabled together."));
        note.set_line_wrap(true);
        note.set_alignment(0.0f, 0.5f);

        Gtk.Box container = builder.get_object("plugin-manifest") as Gtk.Box;
        if (container != null)
            container.pack_start(note, false, false, 4);
    }

    ~ManifestWidgetMediator() {
        about_button.clicked.disconnect(on_about);
        settings_button.clicked.disconnect(on_settings);
        browse_button.clicked.disconnect(on_browse);
        list.get_selection().changed.disconnect(on_selection_changed);
    }

    private void on_browse() {
        StoreDialog dialog = new StoreDialog(browse_button.get_toplevel() as Gtk.Window);
        dialog.changed.connect(() => {
            list.reload();
            update_button_sensitivity();
        });
        dialog.run();
        dialog.destroy();
    }

    private void on_about() {
        string[] ids = list.get_selected_ids();
        if (ids.length == 0)
            return;

        string id = ids[0];

        Spit.PluggableInfo info;
        if (!get_pluggable_info(id, out info)) {
            warning("Unable to retrieve information for plugin %s", id);

            return;
        }

        // prepare authors names (which are comma-delimited by the plugin) for the about box
        // (which wants an array of names)
        string[]? authors = null;
        if (info.authors != null) {
            string[] split = info.authors.split(",");
            for (int ctr = 0; ctr < split.length; ctr++) {
                string stripped = split[ctr].strip();
                if (!is_string_empty(stripped)) {
                    if (authors == null)
                        authors = new string[0];

                    authors += stripped;
                }
            }
        }

        Gtk.AboutDialog about_dialog = new Gtk.AboutDialog();
        about_dialog.authors = authors;
        about_dialog.comments = info.brief_description;
        about_dialog.copyright = info.copyright;
        about_dialog.license = info.license;
        about_dialog.wrap_license = info.is_license_wordwrapped;
        about_dialog.logo = (info.icons != null && info.icons.length > 0) ? info.icons[0] :
            Resources.get_icon(Resources.ICON_GENERIC_PLUGIN);
        about_dialog.program_name = get_pluggable_name(id);
        about_dialog.translator_credits = info.translators;
        about_dialog.version = info.version;
        about_dialog.website = info.website_url;
        about_dialog.website_label = info.website_name;

        about_dialog.run();

        about_dialog.destroy();
    }

    private void on_settings() {
        string[] ids = list.get_selected_ids();
        if (ids.length != 1)
            return;

        Spit.Pluggable? pluggable = get_pluggable(ids[0]);
        if (pluggable == null)
            return;

        Spit.Configurable? configurable = pluggable as Spit.Configurable;
        Gtk.Widget? host_widget = (host_settings_widget != null)
            ? host_settings_widget(pluggable) : null;
        if (configurable == null && host_widget == null)
            return;

        ExtensionPoint? extension_point = get_extension_point_for_pluggable(pluggable);
        string config_domain = (extension_point != null) ? extension_point.config_domain : "plugins";
        Spit.HostInterface host = new StandardHostInterface(pluggable, config_domain);

        Gtk.Dialog dialog = new Gtk.Dialog();
        dialog.set_title(_("%s Settings").printf(pluggable.get_pluggable_name()));
        dialog.set_transient_for(AppWindow.get_instance());
        dialog.set_modal(true);
        dialog.add_button(Gtk.Stock.CLOSE, Gtk.ResponseType.CLOSE);
        if (configurable != null)
            dialog.vbox.pack_start(configurable.create_settings_widget(host), true, true, 0);
        if (host_widget != null)
            dialog.vbox.pack_start(host_widget, true, true, 0);
        dialog.show_all();
        dialog.run();
        
        // Keep the host widget alive and unparented so it can be reused the
        // next time this plugin's settings are opened.
        if (host_widget != null)
            dialog.vbox.remove(host_widget);
        dialog.destroy();
    }

    private void on_selection_changed() {
        update_button_sensitivity();
    }

    private void update_button_sensitivity() {
        // have to get the array and then get its length rather than do so in one call due to a
        // bug in Vala 0.10:
        //     list.get_selected_ids().length -> uninitialized value
        // this appears to be fixed in Vala 0.11
        string[] ids = list.get_selected_ids();
        about_button.sensitive = (ids.length == 1);

        Spit.Pluggable? pluggable = (ids.length == 1) ? get_pluggable(ids[0]) : null;
        bool has_host_settings = pluggable != null && host_settings_available != null
            && host_settings_available(pluggable);
        settings_button.sensitive = (pluggable is Spit.Configurable) || has_host_settings;
    }
}

// A compact list of extension points and the plugins that implement them.  The
// checkbox is its own column so that clicking it does not depend on custom
// hit-testing (which used to make the controls unreliable); clicking a plugin
// row or pressing Enter toggles it as well.
private class ManifestListView : Gtk.TreeView {
    private const int ICON_SIZE = 24;
    private const int ICON_X_PADDING = 6;
    private const int ICON_Y_PADDING = 2;

    private enum Column {
        ENABLED,
        CAN_ENABLE,
        ICON,
        NAME,
        ID,
        N_COLUMNS
    }

    private Gtk.TreeStore store = new Gtk.TreeStore(Column.N_COLUMNS,
        typeof(bool),       // ENABLED
        typeof(bool),       // CAN_ENABLE
        typeof(Gdk.Pixbuf), // ICON
        typeof(string),     // NAME
        typeof(string)      // ID
    );
    private Gtk.TreeViewColumn toggle_column;
    private Gtk.CellRendererToggle checkbox_renderer;

    public ManifestListView() {
        set_model(store);

        checkbox_renderer = new Gtk.CellRendererToggle();
        checkbox_renderer.radio = false;
        checkbox_renderer.activatable = true;
        checkbox_renderer.xpad = 4;

        Gtk.CellRendererPixbuf icon_renderer = new Gtk.CellRendererPixbuf();
        icon_renderer.stock_size = Gtk.IconSize.MENU;
        icon_renderer.xpad = ICON_X_PADDING;
        icon_renderer.ypad = ICON_Y_PADDING;

        Gtk.CellRendererText text_renderer = new Gtk.CellRendererText();

        toggle_column = new Gtk.TreeViewColumn();
        toggle_column.set_sizing(Gtk.TreeViewColumnSizing.AUTOSIZE);
        toggle_column.pack_start(checkbox_renderer, false);
        toggle_column.pack_start(icon_renderer, false);
        toggle_column.pack_start(text_renderer, true);
        toggle_column.add_attribute(checkbox_renderer, "active", Column.ENABLED);
        toggle_column.add_attribute(checkbox_renderer, "visible", Column.CAN_ENABLE);
        toggle_column.add_attribute(icon_renderer, "pixbuf", Column.ICON);
        toggle_column.add_attribute(text_renderer, "text", Column.NAME);
        append_column(toggle_column);

        set_headers_visible(false);
        set_enable_search(false);
        set_rules_hint(true);
        set_show_expanders(true);
        set_reorderable(false);
        set_enable_tree_lines(false);
        set_grid_lines(Gtk.TreeViewGridLines.NONE);
        get_selection().set_mode(Gtk.SelectionMode.BROWSE);

        row_activated.connect(on_row_activated);

        reload();
    }

    public void reload() {
        string[] selected_ids = get_selected_ids();
        ViewportPreserver viewport = new ViewportPreserver();
        viewport.capture(get_hadjustment(), get_vadjustment());

        store.clear();
        Gtk.IconTheme icon_theme = Resources.get_icon_theme_engine();

        // create a list of plugins (sorted by name) that are separated by extension points (sorted
        // by name)
        foreach (ExtensionPoint extension_point in get_extension_points(compare_extension_point_names)) {
            Gee.Collection<Spit.Pluggable> pluggables = get_pluggables_for_type(
                extension_point.pluggable_type, compare_pluggable_names, true);

            Gtk.TreeIter category_iter;
            store.append(out category_iter, null);

            Gdk.Pixbuf? icon = null;
            if (extension_point.icon_name != null) {
                Gtk.IconInfo? icon_info = icon_theme.lookup_by_gicon(
                    new ThemedIcon(extension_point.icon_name), ICON_SIZE, 0);
                if (icon_info != null) {
                    try {
                        icon = icon_info.load_icon();
                    } catch (Error err) {
                        warning("Unable to load icon %s: %s", extension_point.icon_name, err.message);
                    }
                }
            }

            store.set(category_iter, Column.NAME,
                "%s (%d)".printf(extension_point.name, pluggables.size),
                Column.CAN_ENABLE, false, Column.ICON, icon);

            if (pluggables.size == 0) {
                Gtk.TreeIter empty_iter;
                store.append(out empty_iter, category_iter);
                store.set(empty_iter, Column.NAME, _("No plugins installed"),
                    Column.CAN_ENABLE, false, Column.ID, null);

                continue;
            }

            foreach (Spit.Pluggable pluggable in pluggables) {
                bool enabled;
                if (!get_pluggable_enabled(pluggable.get_id(), out enabled))
                    continue;

                Spit.PluggableInfo info;
                pluggable.get_info(out info);

                icon = (info.icons != null && info.icons.length > 0)
                    ? info.icons[0]
                    : Resources.get_icon(Resources.ICON_GENERIC_PLUGIN, ICON_SIZE);

                Gtk.TreeIter plugin_iter;
                store.append(out plugin_iter, category_iter);

                store.set(plugin_iter, Column.ENABLED, enabled,
                    Column.NAME, pluggable.get_pluggable_name(),
                    Column.ID, pluggable.get_id(), Column.CAN_ENABLE, true, Column.ICON, icon);
            }
        }

        // Make failures visible rather than silently dropping modules.  A
        // broken user-installed plugin is the most common reason for an
        // extension point appearing empty.
        Gee.Collection<LoadError> load_errors = get_load_errors();
        if (load_errors.size > 0) {
            Gtk.TreeIter error_category_iter;
            store.append(out error_category_iter, null);
            store.set(error_category_iter, Column.NAME,
                _("Failed plugins (%d)").printf(load_errors.size), Column.CAN_ENABLE, false,
                Column.ICON, Resources.get_icon(Resources.ICON_GENERIC_PLUGIN, ICON_SIZE));

            foreach (LoadError load_error in load_errors) {
                Gtk.TreeIter error_iter;
                store.append(out error_iter, error_category_iter);
                store.set(error_iter, Column.NAME,
                    "%s: %s".printf(load_error.file.get_basename(), load_error.message),
                    Column.CAN_ENABLE, false, Column.ID, null,
                    Column.ICON, Resources.get_icon(Resources.ICON_GENERIC_PLUGIN, ICON_SIZE));
            }
        }

        expand_all();

        foreach (string id in selected_ids) {
            if (ViewState.select_key(this, Column.ID, id))
                break;
        }

        viewport.restore();
        viewport.restore_deferred();
    }

    public string[] get_selected_ids() {
        string[] ids = new string[0];

        List<Gtk.TreePath> selected = get_selection().get_selected_rows(null);
        foreach (Gtk.TreePath path in selected) {
            Gtk.TreeIter iter;
            string? id = get_id_at_path(path, out iter);
            if (id != null)
                ids += id;
        }

        return ids;
    }

    private string? get_id_at_path(Gtk.TreePath path, out Gtk.TreeIter iter) {
        if (!store.get_iter(out iter, path))
            return null;

        unowned string id;
        store.get(iter, Column.ID, out id);

        return id;
    }

    private void on_row_activated(Gtk.TreePath path, Gtk.TreeViewColumn column) {
        toggle_at_path(path);
    }

    // Handle clicks on the checkbox ourselves rather than relying on the
    // GtkCellRendererToggle "toggled" signal.  Packing several renderers into
    // one tree column (required for a compact list) makes that signal fire for
    // clicks anywhere in the row in some GTK2 themes.
    public override bool button_press_event(Gdk.EventButton event) {
        if (event.button != 1)
            return base.button_press_event(event);

        Gtk.TreePath path;
        Gtk.CellRenderer renderer;
        if (!get_renderer_from_pos((int) event.x, (int) event.y, out path, out renderer)
            || renderer != checkbox_renderer) {
            return base.button_press_event(event);
        }

        Gtk.TreeIter iter;
        if (get_id_at_path(path, out iter) == null)
            return base.button_press_event(event);

        get_selection().select_path(path);
        toggle_at_path(path);

        return true;
    }

    private bool get_renderer_from_pos(int x, int y, out Gtk.TreePath path,
        out Gtk.CellRenderer renderer) {
        Gtk.TreeViewColumn column;
        if (!get_path_at_pos(x, y, out path, out column, null, null))
            return false;

        Gdk.Rectangle cell_area = Gdk.Rectangle();
        get_cell_area(path, column, out cell_area);

        int conv_x, conv_y;
        convert_bin_window_to_widget_coords(cell_area.x, cell_area.y, out conv_x, out conv_y);

        int pixel_x = conv_x;
        foreach (Gtk.CellRenderer column_renderer in column.get_cells()) {
            int x_offset, width;
            if (!gtk_tree_view_column_cell_get_position(column, column_renderer, out x_offset,
                out width)) {
                continue;
            }

            if (x >= pixel_x && x <= (pixel_x + width)) {
                renderer = column_renderer;

                return true;
            }

            pixel_x += width;
        }

        return false;
    }

    private void toggle_at_path(Gtk.TreePath path) {
        Gtk.TreeIter iter;
        string? id = get_id_at_path(path, out iter);
        if (id == null)
            return;

        bool can_enable;
        store.get(iter, Column.CAN_ENABLE, out can_enable);
        if (!can_enable)
            return;

        bool enabled;
        if (!get_pluggable_enabled(id, out enabled))
            return;

        enabled = !enabled;
        set_pluggable_enabled(id, enabled);

        // Enabling one member of an exclusive group also disables its sibling.
        // Refresh every row so the sibling's checkbox clears immediately.
        refresh_enabled_states();
        queue_draw();
    }

    private void refresh_enabled_states() {
        store.foreach((model, path, iter) => {
            unowned string row_id;
            store.get(iter, Column.ID, out row_id);
            if (row_id == null)
                return false;

            bool row_enabled;
            if (get_pluggable_enabled(row_id, out row_enabled))
                store.set(iter, Column.ENABLED, row_enabled);

            return false;
        });
    }
}

}
