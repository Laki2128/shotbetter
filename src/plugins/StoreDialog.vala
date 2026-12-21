/* SPDX-License-Identifier: GPL-3.0-or-later
 * Copyright 2026
 *
 * GTK2 plugin store dialog.  It browses a release index, installs and removes
 * plugin bundles, and asks the user to restart after a change because loaded
 * GModules cannot be replaced safely.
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

namespace Plugins {

public class StoreDialog : Gtk.Dialog {
    public signal void changed();

    private const int COLUMN_ID = 0;
    private const int COLUMN_NAME = 1;
    private const int COLUMN_VERSION = 2;
    private const int COLUMN_STATUS = 3;
    private const int COLUMN_SIZE = 4;
    private const int COLUMN_MARKUP = 5;
    private const int COLUMN_MODULE = 6;
    private const string RELEASES_URL =
        "https://git.lakiweb.net/laki/shotbetter-plugins/releases";

    private StoreClient client = new StoreClient();
    private StoreIndex? index = null;
    private Gee.HashMap<string, StorePlugin> plugins_by_id =
        new Gee.HashMap<string, StorePlugin>();
    private Gee.HashMap<string, PluginBundleInfo> installed_by_module =
        new Gee.HashMap<string, PluginBundleInfo>();
    private string? selected_id = null;
    private string? selected_module = null;
    private File? pending_archive = null;
    private bool busy = false;
    private bool closing = false;
    private bool updating_variants = false;

    private Gtk.ListStore model = new Gtk.ListStore(7,
        typeof(string), typeof(string), typeof(string), typeof(string), typeof(string),
        typeof(string), typeof(string));
    private Gtk.TreeView view = new Gtk.TreeView();
    private Gtk.TreeModelFilter? filter = null;
    private Gtk.Entry search_entry = new Gtk.Entry();
    private Gtk.Label description_label = new Gtk.Label("");
    private Gtk.Label detail_label = new Gtk.Label("");
    private Gtk.ComboBoxText variant_combo = new Gtk.ComboBoxText();
    private Gtk.HBox variant_box = new Gtk.HBox(false, 6);
    private Gtk.Label status_label = new Gtk.Label("");
    private Gtk.ProgressBar progress_bar = new Gtk.ProgressBar();
    private uint progress_pulse_id = 0;
    private Gtk.Button install_button = new Gtk.Button.with_mnemonic(_("_Install"));
    private Gtk.Button remove_button = new Gtk.Button.with_mnemonic(_("_Remove"));
    private Gtk.Button file_button = new Gtk.Button.with_mnemonic(_("Install from _File..."));
    private Gtk.Button refresh_button = new Gtk.Button.with_mnemonic(_("_Load from Internet"));
    private Gtk.LinkButton releases_link = new Gtk.LinkButton(RELEASES_URL);
    private Gtk.Button close_button;

    public StoreDialog(Gtk.Window? parent) {
        set_title(_("Plugin Store"));
        set_transient_for(parent);
        set_modal(true);
        set_default_size(980, 600);
        set_border_width(0);
        add_button(Gtk.Stock.CLOSE, Gtk.ResponseType.CLOSE);
        close_button = (Gtk.Button) get_widget_for_response(Gtk.ResponseType.CLOSE);

        Gtk.VBox box = new Gtk.VBox(false, 6);
        box.set_border_width(8);
        vbox.pack_start(box, true, true, 0);

        Gtk.HBox toolbar = new Gtk.HBox(false, 6);
        search_entry.set_tooltip_text(_("Search plugins"));
        toolbar.pack_start(search_entry, true, true, 0);
        toolbar.pack_start(file_button, false, false, 0);
        toolbar.pack_start(refresh_button, false, false, 0);
        box.pack_start(toolbar, false, false, 0);

        Gtk.HPaned paned = new Gtk.HPaned();
        paned.set_position(600);
        box.pack_start(paned, true, true, 0);

        Gtk.ScrolledWindow list_window = new Gtk.ScrolledWindow(null, null);
        list_window.set_policy(Gtk.PolicyType.AUTOMATIC, Gtk.PolicyType.AUTOMATIC);
        list_window.set_shadow_type(Gtk.ShadowType.ETCHED_IN);
        list_window.add(view);
        paned.pack1(list_window, true, true);

        Gtk.VBox details = new Gtk.VBox(false, 6);
        details.set_border_width(8);
        Gtk.ScrolledWindow details_window = new Gtk.ScrolledWindow(null, null);
        details_window.set_policy(Gtk.PolicyType.NEVER, Gtk.PolicyType.AUTOMATIC);
        details_window.set_shadow_type(Gtk.ShadowType.NONE);

        Gtk.VBox detail_box = new Gtk.VBox(false, 6);
        description_label.set_line_wrap(true);
        description_label.set_alignment(0.0f, 0.0f);
        description_label.set_selectable(true);
        detail_label.set_line_wrap(true);
        detail_label.set_alignment(0.0f, 0.0f);
        detail_label.set_selectable(true);
        detail_box.pack_start(description_label, false, false, 0);
        detail_box.pack_start(new Gtk.HSeparator(), false, false, 4);
        detail_box.pack_start(detail_label, false, false, 0);
        details_window.add_with_viewport(detail_box);
        details.pack_start(details_window, true, true, 0);

        variant_box.pack_start(new Gtk.Label(_("Download:")), false, false, 0);
        variant_box.pack_start(variant_combo, true, true, 0);
        details.pack_start(variant_box, false, false, 0);

        Gtk.HBox buttons = new Gtk.HBox(false, 6);
        buttons.pack_end(remove_button, false, false, 0);
        buttons.pack_end(install_button, false, false, 0);
        details.pack_start(buttons, false, false, 0);

        paned.pack2(details, true, false);

        releases_link.set_label(_("Download plugins from Gitea"));
        releases_link.set_tooltip_text(_("Open the Gitea releases page to download plugin "
            + "bundles for manual installation."));
        releases_link.set_alignment(0.0f, 0.5f);
        box.pack_start(releases_link, false, false, 0);
        progress_bar.set_no_show_all(true);
        box.pack_start(progress_bar, false, false, 0);
        status_label.set_alignment(0.0f, 0.5f);
        status_label.set_line_wrap(true);
        box.pack_start(status_label, false, false, 0);

        // Columns
        Gtk.CellRendererText name_renderer = new Gtk.CellRendererText();
        name_renderer.set_property("ellipsize", Pango.EllipsizeMode.END);
        name_renderer.set_property("ypad", 5);
        Gtk.TreeViewColumn name_column = new Gtk.TreeViewColumn();
        name_column.set_title(_("Plugin"));
        name_column.pack_start(name_renderer, true);
        name_column.add_attribute(name_renderer, "markup", COLUMN_MARKUP);
        name_column.set_expand(true);
        name_column.set_min_width(220);
        name_column.set_resizable(true);
        view.append_column(name_column);

        Gtk.CellRendererText version_renderer = new Gtk.CellRendererText();
        version_renderer.set_property("xalign", 0.5f);
        Gtk.TreeViewColumn version_column = new Gtk.TreeViewColumn();
        version_column.set_title(_("Version"));
        version_column.pack_start(version_renderer, true);
        version_column.add_attribute(version_renderer, "text", COLUMN_VERSION);
        version_column.set_sizing(Gtk.TreeViewColumnSizing.FIXED);
        version_column.set_fixed_width(80);
        view.append_column(version_column);

        Gtk.CellRendererText status_renderer = new Gtk.CellRendererText();
        status_renderer.set_property("ellipsize", Pango.EllipsizeMode.END);
        Gtk.TreeViewColumn status_column = new Gtk.TreeViewColumn();
        status_column.set_title(_("Status"));
        status_column.pack_start(status_renderer, true);
        status_column.add_attribute(status_renderer, "text", COLUMN_STATUS);
        status_column.set_sizing(Gtk.TreeViewColumnSizing.FIXED);
        status_column.set_fixed_width(150);
        view.append_column(status_column);

        Gtk.CellRendererText size_renderer = new Gtk.CellRendererText();
        size_renderer.set_property("xalign", 1.0f);
        // Keep the right-aligned text clear of the vertical scrollbar.
        size_renderer.set_property("xpad", 12);
        Gtk.TreeViewColumn size_column = new Gtk.TreeViewColumn();
        size_column.set_title(_("Size"));
        size_column.pack_start(size_renderer, true);
        size_column.add_attribute(size_renderer, "text", COLUMN_SIZE);
        size_column.set_sizing(Gtk.TreeViewColumnSizing.FIXED);
        size_column.set_fixed_width(100);
        size_column.set_alignment(1.0f);
        view.append_column(size_column);

        filter = new Gtk.TreeModelFilter(model, null);
        filter.set_visible_func(filter_visible);
        view.set_model(filter);
        view.get_selection().set_mode(Gtk.SelectionMode.BROWSE);
        view.set_enable_search(false);
        view.set_headers_visible(true);
        view.set_rules_hint(true);

        search_entry.changed.connect(() => {
            if (filter != null)
                filter.refilter();
        });
        refresh_button.clicked.connect(on_refresh_clicked);
        file_button.clicked.connect(on_file_clicked);
        install_button.clicked.connect(on_install_clicked);
        remove_button.clicked.connect(on_remove_clicked);
        view.get_selection().changed.connect(on_selection_changed);
        variant_combo.changed.connect(on_variant_changed);

        client.index_ready.connect(on_index_ready);
        client.progress.connect(on_progress);
        client.install_finished.connect(on_install_finished);
        client.remove_finished.connect(on_remove_finished);
        client.inspect_finished.connect(on_inspect_finished);
        client.local_install_finished.connect(on_local_install_finished);

        show_all();
        variant_box.set_visible(false);
        set_busy(false);
        reload_local_state();
    }

    public override void destroy() {
        if (closing)
            return;
        closing = true;
        stop_progress_pulse();
        base.destroy();
    }

    private bool filter_visible(Gtk.TreeModel model, Gtk.TreeIter iter) {
        string? text = search_entry.get_text().strip().down();
        if (is_string_empty(text))
            return true;

        string id, name;
        model.get(iter, COLUMN_ID, out id, COLUMN_NAME, out name, -1);
        StorePlugin? plugin = plugins_by_id.get(id);
        if (plugin != null)
            return name.down().contains(text) || plugin.summary.down().contains(text)
                || plugin.description.down().contains(text);

        string module_id;
        model.get(iter, COLUMN_MODULE, out module_id, -1);
        PluginBundleInfo? local = installed_by_module.get(module_id);
        return local != null && (name.down().contains(text)
            || local.module_id.down().contains(text)
            || local.extension_point.down().contains(text));
    }

    public void refresh() {
        reload_local_state();
    }

    private void on_refresh_clicked() {
        if (busy)
            return;

        set_busy(true);
        string message = _("Loading the plugin catalogue from the Internet...");
        status_label.set_text(message);
        progress_bar.set_text(message);
        start_progress_pulse();
        client.fetch_index();
    }

    private void on_index_ready(StoreIndex? store_index, string? error) {
        if (closing)
            return;
        if (error != null) {
            set_busy(false);
            status_label.set_text(index == null
                ? _("Unable to load the plugin store: %s").printf(error)
                : _("Unable to reload the plugin catalogue: %s").printf(error));
            update_buttons();
            return;
        }

        if (store_index == null) {
            set_busy(false);
            status_label.set_text(_("The plugin store returned no data."));
            update_buttons();
            return;
        }

        index = store_index;
        client.set_index(store_index);
        reload_local_state();
    }

    private void reload_local_state() {
        installed_by_module.clear();
        foreach (PluginBundleInfo installed in client.list_installed())
            installed_by_module.set(installed.module_id, installed);

        string? keep_module = selected_module;
        string? keep_id = selected_id;
        ViewportPreserver viewport = new ViewportPreserver();
        viewport.capture(view.get_hadjustment(), view.get_vadjustment());
        model.clear();
        plugins_by_id.clear();
        selected_id = null;
        selected_module = null;

        StorePlugin[] sorted = (index != null) ? index.plugins : new StorePlugin[0];
        // Keep the store order but sort by display name.
        for (int i = 0; i < sorted.length; i++) {
            for (int j = i + 1; j < sorted.length; j++) {
                if (sorted[j].name.collate(sorted[i].name) < 0) {
                    StorePlugin tmp = sorted[i];
                    sorted[i] = sorted[j];
                    sorted[j] = tmp;
                }
            }
        }

        foreach (StorePlugin plugin in sorted) {
            plugins_by_id.set(plugin.id, plugin);

            string markup = "<b>%s</b>".printf(Markup.escape_text(plugin.name));
            if (!is_string_empty(plugin.summary))
                markup += "\n" + Markup.escape_text(plugin.summary);

            Gtk.TreeIter iter;
            model.append(out iter);
            model.set(iter,
                COLUMN_ID, plugin.id,
                COLUMN_NAME, plugin.name,
                COLUMN_VERSION, plugin.version,
                COLUMN_STATUS, status_for(plugin),
                COLUMN_SIZE, size_for(plugin),
                COLUMN_MARKUP, markup,
                COLUMN_MODULE, plugin.module_id);
        }

        PluginBundleInfo[] local_only = new PluginBundleInfo[0];
        foreach (PluginBundleInfo installed in installed_by_module.values) {
            if (index != null) {
                bool in_store = false;
                foreach (StorePlugin plugin in index.plugins) {
                    if (plugin.module_id == installed.module_id) {
                        in_store = true;
                        break;
                    }
                }
                if (in_store)
                    continue;
            }
            local_only += installed;
        }
        for (int i = 0; i < local_only.length; i++) {
            for (int j = i + 1; j < local_only.length; j++) {
                if (local_only[j].name.collate(local_only[i].name) < 0) {
                    PluginBundleInfo tmp = local_only[i];
                    local_only[i] = local_only[j];
                    local_only[j] = tmp;
                }
            }
        }

        foreach (PluginBundleInfo installed in local_only) {
            string markup = "<b>%s</b>".printf(Markup.escape_text(installed.name));
            markup += "\n" + Markup.escape_text(installed.module_id);
            Gtk.TreeIter iter;
            model.append(out iter);
            model.set(iter,
                COLUMN_ID, "local:" + installed.module_id,
                COLUMN_NAME, installed.name,
                COLUMN_VERSION, installed.version,
                COLUMN_STATUS, _("Installed"),
                COLUMN_SIZE, "",
                COLUMN_MARKUP, markup,
                COLUMN_MODULE, installed.module_id);
        }

        set_busy(false);
        if (model.iter_n_children(null) == 0)
            status_label.set_text(_("No plugins installed. Install a bundle file or load "
                + "the catalogue from the Internet."));
        else if (index == null)
            status_label.set_text(ngettext("%d installed plugin",
                "%d installed plugins", (ulong) installed_by_module.size)
                .printf(installed_by_module.size));
        else
            status_label.set_text(ngettext("%d plugin available", "%d plugins available",
                (ulong) sorted.length).printf(sorted.length));

        if (filter != null)
            filter.refilter();

        if (keep_module != null && filter != null) {
            int rows = filter.iter_n_children(null);
            for (int i = 0; i < rows; i++) {
                Gtk.TreeIter iter;
                if (!filter.get_iter_from_string(out iter, i.to_string()))
                    continue;
                string module_id;
                string id;
                filter.get(iter, COLUMN_MODULE, out module_id, COLUMN_ID, out id, -1);
                if (module_id == keep_module && (keep_id == null || id == keep_id
                    || id.has_prefix("local:"))) {
                    view.get_selection().select_iter(iter);
                    break;
                }
            }
        }

        if (view.get_selection().count_selected_rows() == 0
            && model.iter_n_children(null) > 0)
            view.get_selection().select_path(new Gtk.TreePath.from_string("0"));

        viewport.restore();
        viewport.restore_deferred();

        refresh_button.set_label(index == null ? _("_Load from Internet")
            : _("_Reload Catalogue"));
        // model.clear() resets the selection callbacks; refresh the selected
        // row explicitly so local-only plugin details are not left blank.
        on_selection_changed();
        update_buttons();
    }

    private string status_for(StorePlugin plugin) {
        if (plugin.min_app_version != null && StoreVersion.compare(plugin.min_app_version, _VERSION) > 0)
            return _("Requires Shotbetter %s").printf(plugin.min_app_version);

        string? installed = StoreClient.installed_version(plugin.module_id);
        if (installed == null)
            return "";

        int cmp = StoreVersion.compare(plugin.version, installed);
        if (cmp > 0)
            return _("Update available");
        if (cmp < 0)
            return _("Installed (newer)");

        return _("Installed");
    }

    private string size_for(StorePlugin plugin) {
        StoreVariant variant = recommended_variant(plugin);
        if (variant.size <= 0)
            return "";

        return format_size(variant.size);
    }

    private static string format_size(int64 bytes) {
        double value = bytes;
        string unit = _("B");
        if (value >= 1024) {
            value /= 1024;
            unit = _("KB");
        }
        if (value >= 1024) {
            value /= 1024;
            unit = _("MB");
        }
        if (value >= 1024) {
            value /= 1024;
            unit = _("GB");
        }

        return "%.1f %s".printf(value, unit);
    }

    private StoreVariant recommended_variant(StorePlugin plugin) {
        // Prefer the self-contained download so a first install always works
        // and includes the model/runtime payload.  Lean remains selectable.
        foreach (StoreVariant variant in plugin.variants) {
            if (variant.runtime == null)
                continue;

            if (index == null)
                return variant;

            StoreRuntime? runtime = index.get_runtime(variant.runtime);
            if (runtime == null || runtime.arch == StoreClient.current_arch())
                return variant;
        }

        foreach (StoreVariant variant in plugin.variants) {
            bool satisfied = true;
            foreach (string requirement in variant.system_requires) {
                if (!requirement_satisfied(requirement)) {
                    satisfied = false;
                    break;
                }
            }

            if (satisfied)
                return variant;
        }

        return plugin.variants[0];
    }

    public static bool requirement_satisfied(string requirement) {
        string value = requirement;
        if (value.has_prefix("pkg:")) {
            value = value.substring(4);
            string[] argv = { "pkg-config", "--exists", value };
            string stdout_text, stderr_text;
            int status;
            try {
                Process.spawn_sync(null, argv, null, SpawnFlags.SEARCH_PATH, null,
                    out stdout_text, out stderr_text, out status);
                if (status == 0)
                    return true;
            } catch (Error err) {
                // Fall through to the library check.
            }

            // Some distributions ship ONNX Runtime without a .pc file.
            string library = (value == "onnxruntime") ? "libonnxruntime.so"
                : (value == "opencv4") ? "libopencv_core.so" : "";
            if (library != "")
                return library_present(library);

            return false;
        }

        if (value.has_prefix("bin:"))
            return Environment.find_program_in_path(value.substring(4)) != null;

        return true;
    }

    private static bool library_present(string prefix) {
        string[] directories = {
            "/usr/lib/x86_64-linux-gnu", "/usr/lib64", "/usr/lib",
            "/usr/local/lib", "/lib/x86_64-linux-gnu", "/lib64", "/lib"
        };

        foreach (string directory in directories) {
            try {
                Dir dir = Dir.open(directory, 0);
                string? name;
                while ((name = dir.read_name()) != null) {
                    if (name.has_prefix(prefix))
                        return true;
                }
            } catch (FileError err) {
                // Try the next directory.
            }
        }

        return false;
    }

    private string requirement_description(StoreVariant variant) {
        StringBuilder builder = new StringBuilder();
        foreach (string requirement in variant.system_requires) {
            if (builder.len > 0)
                builder.append(", ");
            string value = requirement;
            if (value.has_prefix("pkg:"))
                value = value.substring(4);
            else if (value.has_prefix("bin:"))
                value = value.substring(4);
            builder.append(value);
            if (!requirement_satisfied(requirement))
                builder.append(_(" (missing)"));
        }

        return builder.str;
    }

    private StorePlugin? selected_plugin() {
        if (selected_id == null)
            return null;

        return plugins_by_id.get(selected_id);
    }

    private PluginBundleInfo? selected_installed() {
        if (selected_module == null)
            return null;
        return installed_by_module.get(selected_module);
    }

    private void on_selection_changed() {
        Gtk.TreeSelection selection = view.get_selection();
        Gtk.TreeModel selected_model;
        Gtk.TreeIter iter;
        if (!selection.get_selected(out selected_model, out iter)) {
            selected_id = null;
            selected_module = null;
            description_label.set_markup("<i>%s</i>".printf(
                Markup.escape_text(_("Select a plugin to see its details."))));
            detail_label.set_text("");
            clear_variants();
            variant_box.set_visible(false);
            update_buttons();
            return;
        }

        string id;
        string module_id;
        selected_model.get(iter, COLUMN_ID, out id, COLUMN_MODULE, out module_id, -1);
        selected_id = id;
        selected_module = module_id;
        update_detail();
        update_buttons();
    }

    private void update_detail() {
        StorePlugin? plugin = selected_plugin();
        if (plugin == null) {
            PluginBundleInfo? local = selected_installed();
            if (local != null) {
                string local_text = "<span size=\"large\"><b>%s</b></span>  <small>%s</small>"
                    .printf(Markup.escape_text(local.name), Markup.escape_text(local.version));
                description_label.set_markup(local_text);
                StringBuilder local_detail = new StringBuilder();
                local_detail.append("<b>%s</b> %s\n".printf(_("Module:"),
                    Markup.escape_text(local.module_id)));
                if (!is_string_empty(local.extension_point)) {
                    local_detail.append("<b>%s</b> %s\n".printf(_("Category:"),
                        Markup.escape_text(local.extension_point)));
                }
                if (!is_string_empty(local.license)) {
                    local_detail.append("<b>%s</b> %s\n".printf(_("License:"),
                        Markup.escape_text(local.license)));
                }
                detail_label.set_markup(local_detail.str);
            } else {
                description_label.set_markup("<i>%s</i>".printf(
                    Markup.escape_text(_("Select a plugin to see its details."))));
                detail_label.set_text("");
            }
            clear_variants();
            variant_box.set_visible(false);
            return;
        }

        string text = "<span size=\"large\"><b>%s</b></span>  <small>%s</small>\n\n%s".printf(
            Markup.escape_text(plugin.name),
            Markup.escape_text(plugin.version),
            Markup.escape_text(plugin.description));
        description_label.set_markup(text);

        updating_variants = true;
        clear_variants();
        variant_box.set_visible(plugin.variants.length > 1);
        StoreVariant? recommended = recommended_variant(plugin);
        int recommended_index = 0;
        for (int i = 0; i < plugin.variants.length; i++) {
            StoreVariant variant = plugin.variants[i];
            string label = variant.label;
            if (variant == recommended) {
                if (plugin.variants.length > 1)
                    label += _(" (recommended)");
                recommended_index = i;
            }
            variant_combo.append_text(label);
        }
        variant_combo.set_active(recommended_index);
        updating_variants = false;

        update_variant_detail();
    }

    private void update_variant_detail() {
        StorePlugin? plugin = selected_plugin();
        if (plugin == null) {
            detail_label.set_text("");
            return;
        }

        StringBuilder detail = new StringBuilder();
        if (!is_string_empty(plugin.extension_point)) {
            detail.append("<b>%s</b> %s\n".printf(_("Category:"),
                Markup.escape_text(plugin.extension_point)));
        }
        if (!is_string_empty(plugin.license)) {
            detail.append("<b>%s</b> %s\n".printf(_("License:"),
                Markup.escape_text(plugin.license)));
        }

        StoreVariant? active = active_variant(plugin);
        if (active != null && active.system_requires.length > 0) {
            detail.append("<b>%s</b> %s\n".printf(_("Needs:"),
                Markup.escape_text(requirement_description(active))));
        }

        string? installed = StoreClient.installed_version(plugin.module_id);
        if (installed != null) {
            detail.append("<b>%s</b> %s\n".printf(_("Installed version:"),
                Markup.escape_text(installed)));
        }

        detail_label.set_markup(detail.str);
    }

    private void clear_variants() {
        // Remove by row count, not by the active index: removing the active
        // row can reset the index to -1 while other rows are still present,
        // which used to leave stale entries behind on every selection.
        Gtk.TreeModel? combo_model = variant_combo.get_model();
        while (combo_model != null && combo_model.iter_n_children(null) > 0)
            variant_combo.remove(0);
    }

    private void on_variant_changed() {
        if (updating_variants)
            return;

        update_variant_detail();
        update_buttons();
    }

    private StoreVariant? active_variant(StorePlugin plugin) {
        int active = variant_combo.get_active();
        if (active < 0 || active >= plugin.variants.length)
            return recommended_variant(plugin);

        return plugin.variants[active];
    }

    private void update_buttons() {
        StorePlugin? plugin = selected_plugin();
        bool has_selection = plugin != null && !busy;
        bool compatible = plugin == null || plugin.min_app_version == null
            || StoreVersion.compare(plugin.min_app_version, _VERSION) <= 0;
        install_button.set_sensitive(has_selection && compatible);
        remove_button.set_sensitive(!busy && selected_installed() != null);

        if (plugin != null) {
            string? installed = StoreClient.installed_version(plugin.module_id);
            if (installed == null)
                install_button.set_label(_("_Install"));
            else if (StoreVersion.compare(plugin.version, installed) > 0)
                install_button.set_label(_("_Update"));
            else
                install_button.set_label(_("_Reinstall"));
        }
    }

    private void set_busy(bool value) {
        busy = value;
        stop_progress_pulse();
        if (close_button != null)
            close_button.set_sensitive(!value);
        refresh_button.set_sensitive(!value);
        file_button.set_sensitive(!value);
        search_entry.set_sensitive(!value);
        view.set_sensitive(!value);
        variant_combo.set_sensitive(!value);
        update_buttons();
        if (value) {
            progress_bar.show();
            progress_bar.set_fraction(0.0);
        } else {
            progress_bar.hide();
        }
    }

    private void on_install_clicked() {
        StorePlugin? plugin = selected_plugin();
        if (plugin == null || busy)
            return;
        if (plugin.min_app_version != null
            && StoreVersion.compare(plugin.min_app_version, _VERSION) > 0) {
            Gtk.MessageDialog dialog = new Gtk.MessageDialog(this, Gtk.DialogFlags.MODAL,
                Gtk.MessageType.WARNING, Gtk.ButtonsType.CLOSE,
                _("This plugin requires Shotbetter %s or newer.").printf(
                    plugin.min_app_version));
            dialog.run();
            dialog.destroy();
            return;
        }

        StoreVariant? variant = active_variant(plugin);
        if (variant == null) {
            status_label.set_text(_("This plugin has no downloadable bundle."));
            return;
        }

        if (variant.runtime != null && index != null) {
            StoreRuntime? runtime = index.get_runtime(variant.runtime);
            if (runtime != null && runtime.arch != StoreClient.current_arch()) {
                Gtk.MessageDialog dialog = new Gtk.MessageDialog(this, Gtk.DialogFlags.MODAL,
                    Gtk.MessageType.WARNING, Gtk.ButtonsType.CLOSE,
                    _("The self-contained download is for %s, but this computer is %s. "
                      + "Choose the lean download or install the system libraries."
                      ).printf(runtime.arch, StoreClient.current_arch()));
                dialog.run();
                dialog.destroy();
                return;
            }
        }

        if (variant.system_requires.length > 0) {
            StringBuilder missing = new StringBuilder();
            foreach (string requirement in variant.system_requires) {
                if (requirement_satisfied(requirement))
                    continue;
                if (missing.len > 0)
                    missing.append(", ");
                string value = requirement;
                if (value.has_prefix("pkg:"))
                    value = value.substring(4);
                else if (value.has_prefix("bin:"))
                    value = value.substring(4);
                missing.append(value);
            }

            if (missing.len > 0) {
                Gtk.MessageDialog dialog = new Gtk.MessageDialog(this, Gtk.DialogFlags.MODAL,
                    Gtk.MessageType.WARNING, Gtk.ButtonsType.CLOSE,
                    _("The selected download needs additional software: %s.\n\n"
                      + "Choose the self-contained download instead, or install the "
                      + "missing packages and try again.").printf(missing.str));
                dialog.run();
                dialog.destroy();
                return;
            }
        }

        set_busy(true);
        status_label.set_text(_("Downloading %s...").printf(plugin.name));
        client.install(plugin, variant);
    }

    private void on_file_clicked() {
        if (busy)
            return;

        Gtk.FileChooserDialog chooser = new Gtk.FileChooserDialog(
            _("Install Plugin from File"), this, Gtk.FileChooserAction.OPEN,
            Gtk.Stock.CANCEL, Gtk.ResponseType.CANCEL,
            Gtk.Stock.OPEN, Gtk.ResponseType.OK);
        Gtk.FileFilter archives = new Gtk.FileFilter();
        archives.set_name(_("Plugin bundles (*.zip, *.tar.gz, *.tgz)"));
        archives.add_pattern("*.zip");
        archives.add_pattern("*.tar.gz");
        archives.add_pattern("*.tgz");
        chooser.add_filter(archives);
        int response = chooser.run();
        File? archive = (response == Gtk.ResponseType.OK) ? chooser.get_file() : null;
        chooser.destroy();
        if (archive == null)
            return;

        pending_archive = archive;
        set_busy(true);
        string message = _("Inspecting %s...").printf(archive.get_basename());
        status_label.set_text(message);
        progress_bar.set_text(message);
        start_progress_pulse();
        client.inspect_local(archive);
    }

    private void on_inspect_finished(PluginBundleInfo? info, string? error) {
        if (closing)
            return;
        set_busy(false);
        if (info == null || pending_archive == null) {
            pending_archive = null;
            Gtk.MessageDialog dialog = new Gtk.MessageDialog(this, Gtk.DialogFlags.MODAL,
                Gtk.MessageType.ERROR, Gtk.ButtonsType.CLOSE,
                _("Unable to install the selected bundle:\n%s").printf(error ?? _("invalid bundle")));
            dialog.run();
            dialog.destroy();
            return;
        }

        PluginBundleInfo? installed = installed_by_module.get(info.module_id);
        string heading = installed != null
            ? _("Replace %s?").printf(installed.name)
            : _("Install %s?").printf(info.name);
        StringBuilder secondary = new StringBuilder();
        secondary.append(_("Version: %s\nModule: %s\n\n").printf(
            info.version == "" ? _("unknown") : info.version, info.module_id));
        if (installed != null)
            secondary.append(_("This will replace version %s.\n").printf(installed.version));
        secondary.append(_("Plugin bundles contain native executable code that Shotbetter "
            + "cannot verify. Only install a bundle from a source you trust."));

        Gtk.MessageDialog dialog = new Gtk.MessageDialog(this, Gtk.DialogFlags.MODAL,
            Gtk.MessageType.QUESTION, Gtk.ButtonsType.NONE, heading);
        dialog.format_secondary_text(secondary.str);
        dialog.add_button(Gtk.Stock.CANCEL, Gtk.ResponseType.CANCEL);
        dialog.add_button(installed != null ? _("Replace") : _("Install"),
            Gtk.ResponseType.OK);
        int response = dialog.run();
        dialog.destroy();
        if (response != Gtk.ResponseType.OK) {
            pending_archive = null;
            status_label.set_text(_("Installation cancelled."));
            return;
        }

        set_busy(true);
        string message = _("Installing %s...").printf(info.name);
        status_label.set_text(message);
        progress_bar.set_text(message);
        start_progress_pulse();
        client.install_local(pending_archive);
    }

    private void on_local_install_finished(PluginBundleInfo? info, bool success, string message) {
        if (closing)
            return;
        pending_archive = null;
        set_busy(false);
        status_label.set_text(message);
        if (!success || info == null) {
            Gtk.MessageDialog dialog = new Gtk.MessageDialog(this, Gtk.DialogFlags.MODAL,
                Gtk.MessageType.ERROR, Gtk.ButtonsType.CLOSE,
                _("Unable to install the plugin bundle:\n%s").printf(message));
            dialog.run();
            dialog.destroy();
            return;
        }

        foreach (string id in info.pluggable_ids)
            Config.get_instance().set_plugin_enabled(id, true);
        changed();
        reload_local_state();
        status_label.set_text(message);
        prompt_restart(info.name, true);
    }

    private void on_remove_clicked() {
        PluginBundleInfo? plugin = selected_installed();
        if (plugin == null || busy)
            return;

        Gtk.MessageDialog dialog = new Gtk.MessageDialog(this, Gtk.DialogFlags.MODAL,
            Gtk.MessageType.QUESTION, Gtk.ButtonsType.NONE,
            _("Remove %s?").printf(plugin.name));
        dialog.format_secondary_text(_("The plugin files will be deleted. "
            + "A restart may be required to stop using them in this session."));
        dialog.add_button(Gtk.Stock.CANCEL, Gtk.ResponseType.CANCEL);
        dialog.add_button(Gtk.Stock.REMOVE, Gtk.ResponseType.OK);
        int response = dialog.run();
        dialog.destroy();
        if (response != Gtk.ResponseType.OK)
            return;

        set_busy(true);
        status_label.set_text(_("Removing %s...").printf(plugin.name));
        client.remove(plugin);
    }

    private void on_progress(double fraction, string message) {
        if (closing)
            return;
        status_label.set_text(message);
        progress_bar.set_text(message);
        if (fraction < 0.0) {
            start_progress_pulse();
            return;
        }

        stop_progress_pulse();
        progress_bar.set_fraction(fraction);
    }

    private void start_progress_pulse() {
        if (progress_pulse_id != 0 || closing)
            return;

        progress_bar.pulse();
        progress_pulse_id = Timeout.add(150, () => {
            progress_bar.pulse();
            return true;
        });
    }

    private void stop_progress_pulse() {
        if (progress_pulse_id == 0)
            return;

        Source.remove(progress_pulse_id);
        progress_pulse_id = 0;
    }

    private void on_install_finished(StorePlugin plugin, bool success, string message) {
        if (closing)
            return;
        set_busy(false);
        status_label.set_text(message);
        if (!success) {
            Gtk.MessageDialog dialog = new Gtk.MessageDialog(this, Gtk.DialogFlags.MODAL,
                Gtk.MessageType.ERROR, Gtk.ButtonsType.CLOSE,
                _("Unable to install %s:\n%s").printf(plugin.name, message));
            dialog.run();
            dialog.destroy();
            return;
        }

        foreach (string id in plugin.pluggable_ids)
            Config.get_instance().set_plugin_enabled(id, true);

        changed();
        reload_local_state();
        status_label.set_text(message);
        prompt_restart(plugin.name, true);
    }

    private void on_remove_finished(PluginBundleInfo plugin, bool success, string message) {
        if (closing)
            return;
        set_busy(false);
        status_label.set_text(message);
        if (success) {
            foreach (string id in plugin.pluggable_ids)
                Config.get_instance().set_plugin_enabled(id, false);

            changed();
            reload_local_state();
            status_label.set_text(message);
            prompt_restart(plugin.name, false);
        } else {
            reload_local_state();
            status_label.set_text(message);
            Gtk.MessageDialog dialog = new Gtk.MessageDialog(this, Gtk.DialogFlags.MODAL,
                Gtk.MessageType.ERROR, Gtk.ButtonsType.CLOSE,
                _("Unable to remove %s:\n%s").printf(plugin.name, message));
            dialog.run();
            dialog.destroy();
        }
    }

    private void prompt_restart(string name, bool installed) {
        Gtk.MessageDialog dialog = new Gtk.MessageDialog(this, Gtk.DialogFlags.MODAL,
            Gtk.MessageType.INFO, Gtk.ButtonsType.CLOSE,
            installed
                ? _("%s was installed. Restart Shotbetter to load it.").printf(name)
                : _("%s was removed. Restart Shotbetter to finish removing it.").printf(name));
        dialog.format_secondary_text(_("Plugins are loaded when Shotbetter starts."));
        dialog.run();
        dialog.destroy();
    }
}

}
