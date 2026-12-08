/* Copyright 2026
 *
 * GTK2 plugin store dialog.  It browses a release index, installs and removes
 * plugin bundles, and asks the user to restart after a change because loaded
 * GModules cannot be replaced safely.
 *
 * This software is licensed under the GNU Lesser General Public License
 * (version 2.1 or later).  See the COPYING file in this distribution.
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

    private StoreClient client = new StoreClient();
    private StoreIndex? index = null;
    private Gee.HashMap<string, StorePlugin> plugins_by_id =
        new Gee.HashMap<string, StorePlugin>();
    private string? selected_id = null;
    private bool busy = false;
    private bool updating_variants = false;

    private Gtk.ListStore model = new Gtk.ListStore(6,
        typeof(string), typeof(string), typeof(string), typeof(string), typeof(string),
        typeof(string));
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
    private Gtk.Button refresh_button = new Gtk.Button.with_mnemonic(_("_Check for Updates"));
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
        install_button.clicked.connect(on_install_clicked);
        remove_button.clicked.connect(on_remove_clicked);
        view.get_selection().changed.connect(on_selection_changed);
        variant_combo.changed.connect(on_variant_changed);

        client.index_ready.connect(on_index_ready);
        client.progress.connect(on_progress);
        client.install_finished.connect(on_install_finished);
        client.remove_finished.connect(on_remove_finished);

        show_all();
        variant_box.set_visible(false);
        set_busy(false);
        refresh();
    }

    private bool filter_visible(Gtk.TreeModel model, Gtk.TreeIter iter) {
        string? text = search_entry.get_text().strip().down();
        if (is_string_empty(text))
            return true;

        string id, name;
        model.get(iter, COLUMN_ID, out id, COLUMN_NAME, out name, -1);
        StorePlugin? plugin = plugins_by_id.get(id);
        if (plugin == null)
            return false;

        return name.down().contains(text) || plugin.summary.down().contains(text)
            || plugin.description.down().contains(text);
    }

    public void refresh() {
        if (busy)
            return;

        set_busy(true);
        status_label.set_text(_("Contacting the plugin store..."));
        progress_bar.set_text(_("Contacting the plugin store..."));
        start_progress_pulse();
        model.clear();
        plugins_by_id.clear();
        index = null;
        selected_id = null;
        client.fetch_index();
    }

    private void on_refresh_clicked() {
        refresh();
    }

    private void on_index_ready(StoreIndex? store_index, string? error) {
        if (error != null) {
            set_busy(false);
            status_label.set_text(_("Unable to load the plugin store: %s").printf(error));
            return;
        }

        if (store_index == null) {
            set_busy(false);
            status_label.set_text(_("The plugin store returned no data."));
            return;
        }

        index = store_index;
        client.set_index(store_index);
        plugins_by_id.clear();

        StorePlugin[] sorted = store_index.plugins;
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
                COLUMN_MARKUP, markup);
        }

        set_busy(false);
        status_label.set_text(ngettext("%d plugin available", "%d plugins available",
            (ulong) sorted.length).printf(sorted.length));

        if (sorted.length > 0)
            view.get_selection().select_path(new Gtk.TreePath.from_string("0"));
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
            if (runtime == null || runtime.arch == current_arch())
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

    private static string current_arch() {
        string stdout_text, stderr_text;
        int status;
        string[] argv = { "uname", "-m" };
        try {
            Process.spawn_sync(null, argv, null, SpawnFlags.SEARCH_PATH, null,
                out stdout_text, out stderr_text, out status);
            if (status == 0 && stdout_text.strip() != "")
                return stdout_text.strip();
        } catch (Error err) {
            // Fall back to x86_64 below.
        }

        return "x86_64";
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

    private void on_selection_changed() {
        Gtk.TreeSelection selection = view.get_selection();
        Gtk.TreeModel selected_model;
        Gtk.TreeIter iter;
        if (!selection.get_selected(out selected_model, out iter)) {
            selected_id = null;
            description_label.set_markup("<i>%s</i>".printf(
                Markup.escape_text(_("Select a plugin to see its details."))));
            detail_label.set_text("");
            clear_variants();
            variant_box.set_visible(false);
            update_buttons();
            return;
        }

        string id;
        selected_model.get(iter, COLUMN_ID, out id, -1);
        selected_id = id;
        update_detail();
        update_buttons();
    }

    private void update_detail() {
        StorePlugin? plugin = selected_plugin();
        if (plugin == null) {
            description_label.set_markup("<i>%s</i>".printf(
                Markup.escape_text(_("Select a plugin to see its details."))));
            detail_label.set_text("");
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
        install_button.set_sensitive(has_selection);
        remove_button.set_sensitive(has_selection
            && plugin != null && StoreClient.is_installed(plugin.module_id));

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

        StoreVariant? variant = active_variant(plugin);
        if (variant == null) {
            status_label.set_text(_("This plugin has no downloadable bundle."));
            return;
        }

        if (variant.runtime != null && index != null) {
            StoreRuntime? runtime = index.get_runtime(variant.runtime);
            if (runtime != null && runtime.arch != current_arch()) {
                Gtk.MessageDialog dialog = new Gtk.MessageDialog(this, Gtk.DialogFlags.MODAL,
                    Gtk.MessageType.WARNING, Gtk.ButtonsType.CLOSE,
                    _("The self-contained download is for %s, but this computer is %s. "
                      + "Choose the lean download or install the system libraries."
                      ).printf(runtime.arch, current_arch()));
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

    private void on_remove_clicked() {
        StorePlugin? plugin = selected_plugin();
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
        if (progress_pulse_id != 0)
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
        prompt_restart(plugin.name, true);
        refresh();
    }

    private void on_remove_finished(StorePlugin plugin, bool success, string message) {
        set_busy(false);
        status_label.set_text(message);
        if (success) {
            foreach (string id in plugin.pluggable_ids)
                Config.get_instance().set_plugin_enabled(id, false);

            changed();
            prompt_restart(plugin.name, false);
        }
        refresh();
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
