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
 * A transient collection page for visual neighbours of one photo.  It uses
 * the same CollectionPage/Checkerboard presentation as tags and saved searches
 * but is not a permanent sidebar entry; the header carries its title and a
 * Close button.
 */
public class SimilarPage : CollectionPage {
    private static SimilarPage? current_page = null;
    
    private class SimilarViewManager : CollectionViewManager {
        private Gee.HashSet<int64?> photo_ids;
        
        public SimilarViewManager(SimilarPage owner, Gee.HashSet<int64?> photo_ids) {
            base (owner);
            this.photo_ids = photo_ids;
        }
        
        public override bool include_in_view(DataSource source) {
            if (!(source is Photo))
                return false;
            
            return photo_ids.contains(((Photo) source).get_photo_id().id);
        }
    }
    
    private const int RESULT_LIMIT = 50;
    
    private LibraryPhoto source_photo;
    private Gee.HashSet<int64?> result_ids = new Gee.HashSet<int64?>(Int64Keys.hash, Int64Keys.equal);
    private uint request_serial = 0;
    private Gtk.HBox header;
    private Gtk.Label title_label;
    private Gtk.Label count_label;
    private RoundedCover header_cover;
    private SearchService service;
    private ViewCollection.Monitor? result_monitor = null;
    private bool signals_connected = false;
    private bool page_destroyed = false;
    
    private SimilarPage(LibraryPhoto source_photo) {
        base (_("Similar to %s").printf(photo_title(source_photo)));
        
        this.source_photo = source_photo;
        this.service = SearchService.get_instance();
        
        build_header();
        init_page_context_menu("/CollectionContextMenu");
        
        connect_service();
        request_serial = service.similar_to(source_photo.get_photo_id().id, RESULT_LIMIT);
    }
    
    ~SimilarPage() {
        disconnect_service();
    }
    
    private void connect_service() {
        if (signals_connected)
            return;
        
        service.similar_ready.connect(on_similar_ready);
        service.similar_failed.connect(on_similar_failed);
        signals_connected = true;
    }
    
    private void disconnect_service() {
        if (!signals_connected)
            return;
        
        service.similar_ready.disconnect(on_similar_ready);
        service.similar_failed.disconnect(on_similar_failed);
        signals_connected = false;
    }
    
    public static void show_for_photo(LibraryPhoto photo) {
        // The toolbar is shared between pages and keeps camera/date tokens,
        // text, rating and media filters.  A similar page always starts with
        // all of its results visible, so clear those filters before requesting
        // the new result set (reset cancels any in-flight content/similar job).
        LibraryWindow.get_app().reset_search_filters();

        // Reuse the live page.  Closing and destroying it here would run on a
        // callback owned by that same page when Find Similar is invoked from
        // inside the similar view.
        if (current_page != null && !current_page.page_destroyed) {
            current_page.switch_to_photo(photo);
            LibraryWindow.get_app().switch_to_page(current_page);
            
            return;
        }
        
        current_page = new SimilarPage(photo);
        LibraryWindow.get_app().show_transient_page(current_page);
    }
    
    /**
     * Retargets a live similar page at another photo.  Any in-flight request is
     * invalidated before the result set is cleared so its late response cannot
     * repopulate the view.
     */
    public void switch_to_photo(LibraryPhoto photo) {
        if (page_destroyed)
            return;
        
        request_serial = 0;
        source_photo = photo;
        
        string title = _("Similar to %s").printf(photo_title(photo));
        set_page_name(title);
        title_label.set_markup("<b>%s</b>".printf(guarded_markup_escape_text(title)));
        header_cover.set_photo(photo.get_photo_id().id);
        count_label.set_text(_("Finding similar photos..."));
        
        stop_result_monitoring();
        result_ids.clear();
        get_view().clear();
        get_view().set_comparator(similar_comparator, null);
        
        request_serial = service.similar_to(photo.get_photo_id().id, RESULT_LIMIT);
    }
    
    private static string photo_title(LibraryPhoto photo) {
        string? title = photo.get_title();
        if (title == null || title.strip() == "")
            return photo.get_name();
        
        return title;
    }
    
    public override Gtk.Widget? get_page_header() {
        return header;
    }
    
    private void build_header() {
        header = new Gtk.HBox(false, 10);
        header.set_border_width(12);
        
        header_cover = new RoundedCover(42);
        header_cover.set_photo(source_photo.get_photo_id().id);
        header.pack_start(header_cover, false, false, 0);
        
        Gtk.VBox text = new Gtk.VBox(false, 2);
        title_label = new Gtk.Label(null);
        title_label.set_markup("<b>%s</b>".printf(guarded_markup_escape_text(
            _("Similar to %s").printf(photo_title(source_photo)))));
        title_label.set_alignment(0, 0.5f);
        text.pack_start(title_label, false, false, 0);
        
        count_label = new Gtk.Label(_("Finding similar photos..."));
        count_label.set_alignment(0, 0.5f);
        text.pack_start(count_label, false, false, 0);
        header.pack_start(text, true, true, 0);
        
        Gtk.Button close = new Gtk.Button.with_mnemonic(_("_Close"));
        close.clicked.connect(() => {
            // Removing the page from the notebook does not destroy it, so make
            // sure this page stops listening before it is gone for good.  Clear
            // the static first: a Find Similar invoked before the deferred
            // destroy runs must create a fresh page rather than switch to one
            // that is no longer in the notebook.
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
    
    private void on_similar_ready(SimilarResponse response) {
        if (page_destroyed || current_page != this || response.serial != request_serial)
            return;
        
        result_ids.clear();
        foreach (SearchResult result in response.results)
            result_ids.add(result.photo_id);
        
        // A single request owns at most one monitor.  Replace the previous one
        // rather than layering another manager over the same view.
        stop_result_monitoring();
        result_monitor = get_view().monitor_source_collection(LibraryPhoto.global,
            new SimilarViewManager(this, result_ids), new Alteration("metadata", "similar-results"));
        get_view().set_comparator(similar_comparator, null);
        
        if (result_ids.size == 0)
            count_label.set_text(_("No similar photos found."));
        else
            count_label.set_text(ngettext("%d similar photo", "%d similar photos",
                result_ids.size).printf(result_ids.size));
    }
    
    private void on_similar_failed(uint serial, int64 photo_id, string message) {
        if (page_destroyed || current_page != this || serial != request_serial)
            return;
        
        count_label.set_text(_("No similar photos found."));
    }
    
    private void stop_result_monitoring() {
        if (result_monitor == null)
            return;
        
        get_view().halt_monitoring(result_monitor);
        result_monitor = null;
    }
    
    private static int64 similar_comparator(void *a, void *b) {
        Thumbnail thumbnail_a = (Thumbnail) a;
        Thumbnail thumbnail_b = (Thumbnail) b;
        MediaSource? source_a = thumbnail_a.get_media_source();
        MediaSource? source_b = thumbnail_b.get_media_source();
        if (!(source_a is Photo) || !(source_b is Photo))
            return 0;
        
        float score_a = SearchService.get_instance().get_similar_score(
            ((Photo) source_a).get_photo_id().id);
        float score_b = SearchService.get_instance().get_similar_score(
            ((Photo) source_b).get_photo_id().id);
        if (score_a > score_b)
            return -1;
        if (score_a < score_b)
            return 1;
        
        return 0;
    }
    
    public override void destroy() {
        page_destroyed = true;
        // Invalidate any in-flight response before the widget goes away.
        request_serial = 0;
        disconnect_service();
        // ViewCollection.close() (called by Page.destroy) clears monitoring.
        result_monitor = null;
        
        if (current_page == this)
            current_page = null;
        
        base.destroy();
    }
    
    protected override void get_config_photos_sort(out bool sort_order, out int sort_by) {
        Config.get_instance().get_library_photos_sort(out sort_order, out sort_by);
    }
    
    protected override void set_config_photos_sort(bool sort_order, int sort_by) {
        // A transient similar page always starts in best-match order.
    }
    
    protected override string get_view_empty_message() {
        return _("No similar photos");
    }
    
    protected override string get_filter_no_match_message() {
        return _("No similar photos match the current filters");
    }
}

}
