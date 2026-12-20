/* SPDX-License-Identifier: GPL-3.0-or-later
 * Copyright 2026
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

namespace ContentSearch {

/**
 * The secondary category overview.  This is deliberately a simple VBox of
 * section headers and tile tables rather than a new generic grid widget; the
 * tiles reuse the same rounded cover and title/count treatment as Albums.
 */
public class CategoriesPage : Page {
    public const string NAME = _("Categories");
    private const int TILE_COLUMNS = 5;
    
    private CategoryStore store;
    private Gtk.VBox root;
    private Gtk.VBox groups_box;
    private Gtk.Label status_label;
    private Gtk.Label empty_label;
    private Gtk.VBox empty_box;
    private Gtk.Button scan_button;
    private Gtk.Button retry_button;
    private Gtk.HBox progress_row;
    private Gtk.ProgressBar progress_bar;
    private Gtk.Button pause_button;
    private uint progress_poll_id = 0;
    private bool rebuild_scheduled = false;
    
    public CategoriesPage() {
        base (NAME);
        
        store = CategoryStore.get_instance();
        set_policy(Gtk.PolicyType.AUTOMATIC, Gtk.PolicyType.AUTOMATIC);
        
        root = new Gtk.VBox(false, 12);
        root.set_border_width(12);
        
        progress_row = new Gtk.HBox(false, 6);
        progress_bar = new Gtk.ProgressBar();
        progress_bar.set_size_request(-1, 8);
        progress_row.pack_start(progress_bar, true, true, 0);
        pause_button = new Gtk.Button.with_mnemonic(_("_Pause"));
        pause_button.clicked.connect(on_toggle_pause);
        progress_row.pack_start(pause_button, false, false, 0);
        progress_row.visible = false;
        root.pack_start(progress_row, false, false, 0);
        
        status_label = new Gtk.Label("");
        status_label.set_alignment(0, 0.5f);
        status_label.visible = false;
        root.pack_start(status_label, false, false, 0);
        
        groups_box = new Gtk.VBox(false, 14);
        root.pack_start(groups_box, false, false, 0);
        
        empty_box = new Gtk.VBox(false, 8);
        empty_box.set_border_width(36);
        empty_label = new Gtk.Label("");
        empty_label.set_line_wrap(true);
        empty_label.set_alignment(0.5f, 0.5f);
        empty_box.pack_start(empty_label, false, false, 0);
        scan_button = new Gtk.Button.with_mnemonic(_("_Scan Library"));
        scan_button.clicked.connect(on_scan_library);
        retry_button = new Gtk.Button.with_mnemonic(_("_Retry"));
        retry_button.clicked.connect(on_retry);
        Gtk.HBox empty_buttons = new Gtk.HBox(false, 8);
        empty_buttons.pack_start(scan_button, false, false, 0);
        empty_buttons.pack_start(retry_button, false, false, 0);
        Gtk.Alignment alignment = new Gtk.Alignment(0.5f, 0.5f, 0, 0);
        alignment.add(empty_buttons);
        empty_box.pack_start(alignment, false, false, 0);
        root.pack_start(empty_box, true, true, 0);
        
        Gtk.Viewport viewport = new Gtk.Viewport(null, null);
        viewport.set_shadow_type(Gtk.ShadowType.NONE);
        viewport.add(root);
        add(viewport);
        root.show_all();
        empty_box.show_all();
        empty_box.visible = false;
        
        store.changed.connect(on_store_changed);
        store.loading_changed.connect(on_store_loading_changed);
        Analysis.LabelIndexer indexer = Analysis.LabelIndexer.get_instance();
        indexer.started.connect(on_scan_started);
        indexer.progress.connect(on_scan_progress);
        indexer.finished.connect(on_scan_finished);
        indexer.paused_changed.connect(on_scan_paused_changed);
        Plugins.Notifier.get_instance().pluggable_activation.connect(on_plugin_activation);
        
        update_scan_row();
        update_progress_poll();
        rebuild();
    }
    
    ~CategoriesPage() {
        stop_progress_poll();
        store.changed.disconnect(on_store_changed);
        store.loading_changed.disconnect(on_store_loading_changed);
        Analysis.LabelIndexer indexer = Analysis.LabelIndexer.get_instance();
        indexer.started.disconnect(on_scan_started);
        indexer.progress.disconnect(on_scan_progress);
        indexer.finished.disconnect(on_scan_finished);
        indexer.paused_changed.disconnect(on_scan_paused_changed);
        Plugins.Notifier.get_instance().pluggable_activation.disconnect(on_plugin_activation);
    }
    
    public override void switched_to() {
        base.switched_to();
        store.ensure_loaded();
        update_progress_poll();
        rebuild();
    }
    
    protected override void init_collect_ui_filenames(Gee.List<string> ui_filenames) {
        ui_filenames.add("categories.ui");
        base.init_collect_ui_filenames(ui_filenames);
    }
    
    protected override Gtk.ActionEntry[] init_collect_action_entries() {
        Gtk.ActionEntry[] actions = base.init_collect_action_entries();
        
        Gtk.ActionEntry file = { "FileMenu", null, TRANSLATABLE, null, null, null };
        file.label = _("_File");
        actions += file;
        
        Gtk.ActionEntry edit = { "EditMenu", null, TRANSLATABLE, null, null, null };
        edit.label = _("_Edit");
        actions += edit;
        
        Gtk.ActionEntry view = { "ViewMenu", null, TRANSLATABLE, null, null, null };
        view.label = _("_View");
        actions += view;
        
        Gtk.ActionEntry help = { "HelpMenu", null, TRANSLATABLE, null, null, null };
        help.label = _("_Help");
        actions += help;
        
        return actions;
    }
    
    protected override Gtk.ToggleActionEntry[] init_collect_toggle_action_entries() {
        Gtk.ToggleActionEntry[] actions = base.init_collect_toggle_action_entries();
        
        Gtk.ToggleActionEntry hidden = { "ShowHiddenCategories", null, TRANSLATABLE, null,
            TRANSLATABLE, on_show_hidden_categories,
            Config.get_instance().get_content_search_show_hidden_categories() };
        hidden.label = _("Show _Hidden Categories");
        hidden.tooltip = _("Show categories you have hidden");
        actions += hidden;
        
        return actions;
    }
    
    private void on_show_hidden_categories(Gtk.Action action) {
        Config.get_instance().set_content_search_show_hidden_categories(
            ((Gtk.ToggleAction) action).get_active());
        rebuild();
    }
    
    private bool content_search_enabled() {
        Spit.MediaAnalysis.Capabilities capabilities = Analysis.get_capabilities();
        
        return (capabilities & (Spit.MediaAnalysis.Capabilities.OBJECT_LABELS
            | Spit.MediaAnalysis.Capabilities.SCENE_LABELS)) != 0;
    }
    
    private void on_store_changed() {
        schedule_rebuild();
    }
    
    private void on_store_loading_changed() {
        // Rebuild, not just the status label: the empty state also depends on
        // whether a load is in flight.
        update_progress_poll();
        schedule_rebuild();
    }
    
    private void on_plugin_activation(Spit.Pluggable pluggable, bool enabled) {
        store.ensure_loaded();
        update_progress_poll();
        schedule_rebuild();
    }
    
    /**
     * Rebuilding destroys every tile, including the one whose menu or click
     * handler may still be on the stack.  Defer it to an idle callback and
     * coalesce multiple requests into one.
     */
    private void schedule_rebuild() {
        if (rebuild_scheduled)
            return;
        
        rebuild_scheduled = true;
        Idle.add(() => {
            rebuild_scheduled = false;
            rebuild();
            
            return false;
        });
    }
    
    private void on_scan_library() {
        Analysis.LabelIndexer.get_instance().scan_existing_library();
        update_scan_row();
    }
    
    private void on_retry() {
        store.ensure_loaded(true);
        update_progress_poll();
        rebuild();
    }
    
    private void on_toggle_pause() {
        Analysis.LabelIndexer indexer = Analysis.LabelIndexer.get_instance();
        if (indexer.is_paused())
            indexer.resume();
        else
            indexer.pause();
        
        update_scan_row();
    }
    
    private void on_scan_started(int total) {
        update_scan_row();
    }
    
    private void on_scan_progress(int completed, int total) {
        update_scan_row();
    }
    
    private void on_scan_finished(int total) {
        update_scan_row();
        store.ensure_loaded();
    }
    
    private void on_scan_paused_changed(bool paused) {
        update_scan_row();
    }
    
    private void update_scan_row() {
        Analysis.LabelIndexer indexer = Analysis.LabelIndexer.get_instance();
        bool active = indexer.is_active();
        progress_row.visible = active;
        pause_button.set_label(indexer.is_paused() ? _("_Resume") : _("_Pause"));
        if (active && indexer.get_total() > 0)
            progress_bar.set_fraction((double) indexer.get_completed()
                / (double) indexer.get_total());
    }
    
    private void update_status() {
        CategoryLoadState state = store.get_state();
        if (state == CategoryLoadState.LOADING_INDEX) {
            status_label.set_text(_("Loading photo index..."));
            status_label.visible = true;
        } else if (state == CategoryLoadState.EMBEDDING_LABELS) {
            string text = _("Preparing categories...");
            int total = store.get_progress_total();
            if (total > 0) {
                text = "%s %d / %d".printf(text, store.get_progress_completed(), total);
            }
            status_label.set_text(text);
            status_label.visible = true;
        } else {
            status_label.visible = false;
        }
    }
    
    private void update_progress_poll() {
        if (store.get_state() == CategoryLoadState.EMBEDDING_LABELS) {
            if (progress_poll_id == 0)
                progress_poll_id = Timeout.add(200, on_progress_poll);
        } else {
            stop_progress_poll();
        }
    }
    
    private bool on_progress_poll() {
        if (store.get_state() != CategoryLoadState.EMBEDDING_LABELS) {
            progress_poll_id = 0;
            
            return false;
        }
        update_status();
        
        return true;
    }
    
    private void stop_progress_poll() {
        if (progress_poll_id != 0) {
            Source.remove(progress_poll_id);
            progress_poll_id = 0;
        }
    }
    
    private void rebuild() {
        update_status();
        
        foreach (Gtk.Widget child in groups_box.get_children())
            child.destroy();
        
        bool enabled = content_search_enabled();
        string? model_id = store.current_model_id();
        Gee.ArrayList<CategoryMatch>? matches = (model_id != null)
            ? store.get_matches(model_id) : null;
        
        bool show_hidden = Config.get_instance().get_content_search_show_hidden_categories();
        int visible_groups = 0;
        if (matches != null) {
            foreach (string group in store.get_group_order()) {
                Gee.ArrayList<CategoryMatch> group_matches = new Gee.ArrayList<CategoryMatch>();
                foreach (CategoryMatch match in matches) {
                    if (match.label.group != group)
                        continue;
                    bool hidden = store.is_hidden(match.label.id);
                    if (hidden && !show_hidden)
                        continue;
                    group_matches.add(match);
                }
                if (group_matches.size == 0)
                    continue;
                
                visible_groups++;
                Gtk.Label heading = new Gtk.Label(null);
                heading.set_markup("<b>%s</b>".printf(guarded_markup_escape_text(match_group_display(group))));
                heading.set_alignment(0, 0.5f);
                groups_box.pack_start(heading, false, false, 0);
                
                int rows = (group_matches.size + TILE_COLUMNS - 1) / TILE_COLUMNS;
                // Non-homogeneous columns keep each tile at its natural width;
                // expanding them made the square covers stretch across the row.
                Gtk.Table table = new Gtk.Table(rows, TILE_COLUMNS, false);
                table.set_row_spacings(12);
                table.set_col_spacings(12);
                for (int ctr = 0; ctr < group_matches.size; ctr++) {
                    CategoryMatch match = group_matches[ctr];
                    CategoryTile tile = new CategoryTile(match,
                        store.is_hidden(match.label.id));
                    tile.activated.connect(on_tile_activated);
                    tile.hide_requested.connect(on_tile_hide_requested);
                    table.attach(tile, ctr % TILE_COLUMNS, (ctr % TILE_COLUMNS) + 1,
                        ctr / TILE_COLUMNS, (ctr / TILE_COLUMNS) + 1,
                        Gtk.AttachOptions.FILL, Gtk.AttachOptions.FILL, 0, 0);
                }
                Gtk.Alignment table_alignment = new Gtk.Alignment(0.0f, 0.0f, 0.0f, 0.0f);
                table_alignment.add(table);
                groups_box.pack_start(table_alignment, false, false, 0);
                table.show_all();
            }
        }
        
        groups_box.visible = visible_groups > 0;
        CategoryLoadState state = store.get_state();
        scan_button.visible = enabled;
        scan_button.set_sensitive(enabled);
        retry_button.visible = enabled && state == CategoryLoadState.ERROR;
        
        if (!enabled) {
            empty_label.set_text(_("Enable Label Analysis in Plugins to browse photo categories."));
            empty_box.visible = true;
        } else if (state == CategoryLoadState.ERROR) {
            string message = store.get_error_message();
            empty_label.set_text((message != "") ? message
                : _("Unable to prepare categories. Scan the library in Label Analysis settings."));
            empty_box.visible = true;
        } else if (state == CategoryLoadState.READY && visible_groups == 0) {
            empty_label.set_text(_("No categories yet. Scan your library to find common subjects."));
            empty_box.visible = true;
        } else {
            empty_box.visible = false;
        }
        
        groups_box.show_all();
        groups_box.visible = visible_groups > 0;
    }
    
    private string match_group_display(string group) {
        return GLib.dgettext(Resources.APP_GETTEXT_PACKAGE, group);
    }
    
    private void on_tile_activated(CategoryMatch match) {
        CategoryPage.show_for_match(match);
    }
    
    private void on_tile_hide_requested(CategoryMatch match) {
        store.set_hidden(match.label.id, !store.is_hidden(match.label.id));
    }
}

}
