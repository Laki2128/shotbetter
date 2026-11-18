/* Copyright 2026
 *
 * This software is licensed under the GNU Lesser General Public License
 * (version 2.1 or later).  See the COPYING file in this distribution.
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
    
    private LibraryPhoto source_photo;
    private Gee.HashSet<int64?> result_ids = new Gee.HashSet<int64?>(Int64Keys.hash, Int64Keys.equal);
    private uint request_serial = 0;
    private Gtk.HBox header;
    private Gtk.Label count_label;
    private RoundedCover header_cover;
    private SearchService service;
    
    private SimilarPage(LibraryPhoto source_photo) {
        base (_("Similar to %s").printf(photo_title(source_photo)));
        
        this.source_photo = source_photo;
        this.service = SearchService.get_instance();
        
        build_header();
        init_page_context_menu("/CollectionContextMenu");
        
        service.similar_ready.connect(on_similar_ready);
        service.similar_failed.connect(on_similar_failed);
        request_serial = service.similar_to(source_photo.get_photo_id().id, 50);
    }
    
    ~SimilarPage() {
        service.similar_ready.disconnect(on_similar_ready);
        service.similar_failed.disconnect(on_similar_failed);
        get_view().halt_all_monitoring();
    }
    
    public static void show_for_photo(LibraryPhoto photo) {
        if (current_page != null) {
            LibraryWindow.get_app().close_transient_page(current_page);
            current_page = null;
        }
        
        current_page = new SimilarPage(photo);
        LibraryWindow.get_app().show_transient_page(current_page);
    }
    
    private static string photo_title(LibraryPhoto photo) {
        string title = photo.get_title();
        if (title.strip() == "")
            title = photo.get_name();
        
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
        Gtk.Label title = new Gtk.Label(null);
        title.set_markup("<b>%s</b>".printf(guarded_markup_escape_text(
            _("Similar to %s").printf(photo_title(source_photo)))));
        title.set_alignment(0, 0.5f);
        text.pack_start(title, false, false, 0);
        
        count_label = new Gtk.Label(_("Finding similar photos..."));
        count_label.set_alignment(0, 0.5f);
        text.pack_start(count_label, false, false, 0);
        header.pack_start(text, true, true, 0);
        
        Gtk.Button close = new Gtk.Button.with_mnemonic(_("_Close"));
        close.clicked.connect(() => {
            LibraryWindow.get_app().close_transient_page(this);
        });
        header.pack_end(close, false, false, 0);
        header.show_all();
    }
    
    private void on_similar_ready(SimilarResponse response) {
        if (response.serial != request_serial)
            return;
        
        result_ids.clear();
        foreach (SearchResult result in response.results)
            result_ids.add(result.photo_id);
        
        get_view().halt_all_monitoring();
        get_view().monitor_source_collection(LibraryPhoto.global,
            new SimilarViewManager(this, result_ids), new Alteration("metadata", "similar-results"));
        get_view().set_comparator(similar_comparator, null);
        
        if (result_ids.size == 0)
            count_label.set_text(_("No similar photos found."));
        else
            count_label.set_text(ngettext("%d similar photo", "%d similar photos",
                result_ids.size).printf(result_ids.size));
    }
    
    private void on_similar_failed(uint serial, int64 photo_id, string message) {
        if (serial != request_serial)
            return;
        
        count_label.set_text(_("No similar photos found."));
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
        return _("No similar photos");
    }
}

}
