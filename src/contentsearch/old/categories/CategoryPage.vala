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

public class CategoryPage : CollectionPage {
    private static CategoryPage? current_page = null;
    
    private class CategoryViewManager : CollectionViewManager {
        private Gee.HashSet<int64?> photo_ids;
        
        public CategoryViewManager(CategoryPage owner, Gee.HashSet<int64?> photo_ids) {
            base (owner);
            this.photo_ids = photo_ids;
        }
        
        public override bool include_in_view(DataSource source) {
            if (!(source is Photo))
                return false;
            
            return photo_ids.contains(((Photo) source).get_photo_id().id);
        }
    }
    
    private CategoryMatch match;
    private Gee.HashSet<int64?> all_ids = new Gee.HashSet<int64?>(Int64Keys.hash, Int64Keys.equal);
    private Gee.HashSet<int64?> visible_ids = new Gee.HashSet<int64?>(Int64Keys.hash, Int64Keys.equal);
    private Gtk.HBox header;
    private Gtk.Label title_label;
    private Gtk.Label count_label;
    private RoundedCover header_cover;
    private string query_key;
    private SearchService service;
    private bool signals_connected = false;
    private bool page_destroyed = false;
    
    private CategoryPage(CategoryMatch match) {
        base (match.label.display_name());
        
        this.match = match;
        this.query_key = normalize_query(match.label.name) ?? match.label.name.down();
        this.service = SearchService.get_instance();
        
        build_header();
        connect_service();
        apply_match();
    }
    
    public static void show_for_match(CategoryMatch match) {
        // Reuse the live page instead of closing and recreating it.  Creating a
        // second page while the first was still finalising its view and signal
        // connections was what made repeated category opens crash.
        if (current_page != null && !current_page.page_destroyed) {
            current_page.switch_to_match(match);
            LibraryWindow.get_app().switch_to_page(current_page);
            
            return;
        }
        
        current_page = new CategoryPage(match);
        LibraryWindow.get_app().show_transient_page(current_page);
    }
    
    public override Gtk.Widget? get_page_header() {
        return header;
    }
    
    protected override string? get_content_query_key() {
        return query_key;
    }
    
    private void connect_service() {
        if (signals_connected)
            return;
        
        service.rejections_changed.connect(on_rejections_changed);
        signals_connected = true;
    }
    
    private void disconnect_service() {
        if (!signals_connected)
            return;
        
        service.rejections_changed.disconnect(on_rejections_changed);
        signals_connected = false;
    }
    
    private void build_header() {
        header = new Gtk.HBox(false, 12);
        header.set_border_width(12);
        
        header_cover = new RoundedCover(52);
        header.pack_start(header_cover, false, false, 0);
        
        Gtk.VBox text = new Gtk.VBox(false, 2);
        title_label = new Gtk.Label(null);
        title_label.set_alignment(0, 0.5f);
        text.pack_start(title_label, false, false, 0);
        
        count_label = new Gtk.Label("");
        count_label.set_alignment(0, 0.5f);
        text.pack_start(count_label, false, false, 0);
        header.pack_start(text, true, true, 0);
        
        Gtk.Button close = new Gtk.Button.with_mnemonic(_("_Close"));
        close.clicked.connect(() => {
            // Removing the page from the notebook does not destroy it, so
            // clear the static first and then destroy it once the current
            // callback has unwound.
            if (current_page == this)
                current_page = null;
            LibraryWindow.get_app().close_transient_page(this);
            Idle.add(() => {
                destroy();
                
                return false;
            });
        });
        header.pack_end(close, false, false, 0);
        header.show_all();
    }
    
    private void apply_match() {
        query_key = normalize_query(match.label.name) ?? match.label.name.down();
        
        string title = match.label.display_name();
        set_page_name(title);
        title_label.set_markup("<b>%s</b>".printf(guarded_markup_escape_text(title)));
        header_cover.set_photo(match.cover_photo_id);
        
        all_ids.clear();
        foreach (SearchResult result in match.results)
            all_ids.add(result.photo_id);
        
        reload_ids();
    }
    
    private void switch_to_match(CategoryMatch new_match) {
        if (page_destroyed)
            return;
        
        match = new_match;
        apply_match();
    }
    
    private void on_rejections_changed(string changed_key) {
        if (changed_key != query_key)
            return;
        
        reload_ids();
    }
    
    private void reload_ids() {
        visible_ids.clear();
        Gee.HashSet<int64?> rejected = SearchRejectionTable.get_instance()
            .get_rejected_photo_ids(query_key);
        foreach (int64? photo_id in all_ids) {
            bool is_rejected = false;
            foreach (int64? rejected_id in rejected) {
                if (rejected_id == photo_id) {
                    is_rejected = true;
                    break;
                }
            }
            if (!is_rejected)
                visible_ids.add(photo_id);
        }
        
        get_view().halt_all_monitoring();
        get_view().monitor_source_collection(LibraryPhoto.global,
            new CategoryViewManager(this, visible_ids), new Alteration("metadata", "category"));
        count_label.set_text(ngettext("%d photo", "%d photos", visible_ids.size).printf(
            visible_ids.size));
        update_actions(get_view().get_selected_count(), get_view().get_count());
    }
    
    public override void destroy() {
        page_destroyed = true;
        disconnect_service();
        
        if (current_page == this)
            current_page = null;
        
        base.destroy();
    }
    
    protected override void get_config_photos_sort(out bool sort_order, out int sort_by) {
        Config.get_instance().get_library_photos_sort(out sort_order, out sort_by);
    }
    
    protected override void set_config_photos_sort(bool sort_order, int sort_by) {
        // Category pages keep the library's normal order; Best Match is for
        // free-text searches.
    }
    
    protected override string get_view_empty_message() {
        return _("No photos in this category");
    }
    
    protected override string get_filter_no_match_message() {
        return _("No photos in this category");
    }
}

}
