/* Copyright 2011 Yorba Foundation
 *
 * This software is licensed under the GNU LGPL (version 2.1 or later).
 * See the COPYING file in this distribution. 
 */

// Bitfield values used to specify which search bar features we want.
[Flags]
public enum SearchFilterCriteria {
    NONE = 0,
    RECURSIVE,
    TEXT,
    FLAG,
    MEDIA,
    RATING,
    // Plain name search (people, albums, events).  The text box stays visible
    // but content-scope, sensitivity and media/rating controls are hidden.
    NAME,
    ALL = 0xFFFFFFFF
}

/**
 * Where a free-text search looks.  The toolbar only offers the scopes whose
 * providers are available; the filter still has to behave safely if a stored
 * scope outlives its provider.
 */
public enum SearchScope {
    EVERYTHING,
    TEXT_IN_PHOTOS,
    VISUAL_LABELS,
    TEXT_AND_LABELS
}

public enum RatingFilter {
    NO_FILTER = 0,
    REJECTED_OR_HIGHER = 1,
    UNRATED_OR_HIGHER = 2,
    ONE_OR_HIGHER = 3,
    TWO_OR_HIGHER = 4,
    THREE_OR_HIGHER = 5,
    FOUR_OR_HIGHER = 6,
    FIVE_OR_HIGHER = 7,
    REJECTED_ONLY = 8,
    UNRATED_ONLY = 9,
    ONE_ONLY = 10,
    TWO_ONLY = 11,
    THREE_ONLY = 12,
    FOUR_ONLY = 13,
    FIVE_ONLY = 14
}

// Canonical text used by `type:` searches and by the search completion.  The
// enum names are internal, so JFIF must match a user's `jpeg` without leaking
// the enum spelling into the UI.
private static string search_format_token(PhotoFileFormat format) {
    switch (format) {
        case PhotoFileFormat.JFIF:
            return "jpeg";

        case PhotoFileFormat.RAW:
            return "raw";

        case PhotoFileFormat.PNG:
            return "png";

        case PhotoFileFormat.TIFF:
            return "tiff";

        case PhotoFileFormat.BMP:
            return "bmp";

        case PhotoFileFormat.GIF:
            return "gif";

        case PhotoFileFormat.WEBP:
            return "webp";

        case PhotoFileFormat.AVIF:
            return "avif";

        case PhotoFileFormat.HEIF:
            return "heif";

        case PhotoFileFormat.JPEGXL:
            return "jpegxl";

        case PhotoFileFormat.UNKNOWN:
        default:
            return "unknown";
    }
}

 // Handles filtering via rating and text.
public abstract class SearchViewFilter : ViewFilter {
    // If this is true, allow the current rating or higher.
    private bool rating_allow_higher = true;
    
    // Rating to filter by.
    private Rating rating = Rating.REJECTED;
    private RatingFilter rating_filter = RatingFilter.REJECTED_OR_HIGHER;
    
    // Show flagged only if set to true.
    public bool flagged { get; set; default = false; }
    
    // Media types.
    public bool show_media_video { get; set; default = true; }
    public bool show_media_photos { get; set; default = true; }
    public bool show_media_raw { get; set; default = true; }
    
    // Search text filter.  Should only be set to lower-case.
    private string? search_filter = null;
    private string[]? search_filter_words = null;
    protected ContentSearch.SearchQuery search_query = new ContentSearch.SearchQuery();
    
    // "Photos with text" smart filter: only photos with a stored OCR line for
    // the active engine.
    protected bool require_ocr_text = false;
    private Gee.HashSet<int64?>? ocr_text_photo_ids = null;
    
    // Cached person-name search.  A photo can match any named person in it.
    private string? face_search_word = null;
    private Gee.HashSet<int64?>? face_search_matches = null;
    
    // Content-search matches for the current query.  These are a union with the
    // keyword predicates: a photo may match either source.
    private Gee.HashSet<int64?>? content_search_matches = null;
    private string? content_search_key = null;
    
    // Search scope selected by the toolbar.
    private SearchScope search_scope = SearchScope.EVERYTHING;
    
    // OCR keyword cache.  Row lookups are per word for the active engine, so the
    // same set can serve every photo in the view.
    private bool ocr_engine_resolved = false;
    private string? ocr_engine_key = null;
    private bool ocr_index_has_text = false;
    private Gee.HashMap<string, Gee.HashSet<int64?>>? ocr_word_cache = null;
    
    // True while a content query is in flight.  The page keeps the previous
    // result set visible and shows a searching message instead of the empty
    // state until the new results arrive.
    private bool search_pending = false;
    
    // Returns a bitmask of SearchFilterCriteria.
    // IMPORTANT: There is no signal on this, changing this value after the
    // view filter is installed will NOT update the GUI.
    public abstract uint get_criteria();
    
    // Optional tooltip for the search entry.  Directory pages that only search
    // names use this to explain the reduced toolbar.
    public virtual string? get_search_tooltip() {
        return null;
    }
    
    public void set_rating_filter(RatingFilter rf) {
        rating_filter = rf;
        switch (rating_filter) {
            case RatingFilter.REJECTED_ONLY:
                rating = Rating.REJECTED;
                rating_allow_higher = false;
            break;
            
            case RatingFilter.REJECTED_OR_HIGHER:
                rating = Rating.REJECTED;
                rating_allow_higher = true;
            break;
            
            case RatingFilter.ONE_OR_HIGHER:
                rating = Rating.ONE;
                rating_allow_higher = true;
            break;
            
            case RatingFilter.ONE_ONLY:
                rating = Rating.ONE;
                rating_allow_higher = false;
            break;
            
            case RatingFilter.TWO_OR_HIGHER:
                rating = Rating.TWO;
                rating_allow_higher = true;
            break;
            
             case RatingFilter.TWO_ONLY:
                rating = Rating.TWO;
                rating_allow_higher = false;
            break;
            
            case RatingFilter.THREE_OR_HIGHER:
                rating = Rating.THREE;
                rating_allow_higher = true;
            break;
            
            case RatingFilter.THREE_ONLY:
                rating = Rating.THREE;
                rating_allow_higher = false;
            break;
            
            case RatingFilter.FOUR_OR_HIGHER:
                rating = Rating.FOUR;
                rating_allow_higher = true;
            break;
            
            case RatingFilter.FOUR_ONLY:
                rating = Rating.FOUR;
                rating_allow_higher = false;
            break;
            
            case RatingFilter.FIVE_OR_HIGHER:
                rating = Rating.FIVE;
                rating_allow_higher = true;
            break;
            
            case RatingFilter.FIVE_ONLY:
                rating = Rating.FIVE;
                rating_allow_higher = false;
            break;
            
            case RatingFilter.UNRATED_OR_HIGHER:
            default:
                rating = Rating.UNRATED;
                rating_allow_higher = true;
            break;
        }
    }
    
    public bool has_search_filter() {
        return search_query.has_any();
    }
    
    public unowned string? get_search_filter() {
        return search_filter;
    }
       
    public unowned string[]? get_search_filter_words() {
        return search_filter_words;
    }
    
    public void set_search_filter(string? text) {
        search_filter = !is_string_empty(text) ? text.strip().down() : null;
        search_query = ContentSearch.SearchQuery.parse(search_filter);
        search_filter_words = collect_plain_words();
        face_search_word = null;
        face_search_matches = null;
        ocr_word_cache = null;
    }
    
    private string[]? collect_plain_words() {
        if (!search_query.has_plain_terms())
            return null;
        
        string[] words = new string[0];
        foreach (ContentSearch.SearchTerm term in search_query.terms) {
            if (term.source == ContentSearch.SearchTermSource.ANY && !term.is_qualifier())
                words += term.text;
        }
        
        return words;
    }
    
    public void clear_search_filter() {
        search_filter = null;
        search_filter_words = null;
        search_query = new ContentSearch.SearchQuery();
        face_search_word = null;
        face_search_matches = null;
        ocr_word_cache = null;
    }
    
    public void set_require_ocr_text(bool require) {
        if (require_ocr_text == require)
            return;
        
        require_ocr_text = require;
        ocr_text_photo_ids = null;
    }
    
    public bool get_require_ocr_text() {
        return require_ocr_text;
    }
    
    public void set_search_scope(SearchScope scope) {
        if (search_scope == scope)
            return;
        
        search_scope = scope;
        ocr_word_cache = null;
    }
    
    public SearchScope get_search_scope() {
        return search_scope;
    }
    
    /**
     * Drops the cached OCR engine key and per-word result sets.  The toolbar
     * calls this when the active provider or its index changes.
     */
    public void invalidate_ocr_cache() {
        ocr_engine_resolved = false;
        ocr_engine_key = null;
        ocr_index_has_text = false;
        ocr_word_cache = null;
        ocr_text_photo_ids = null;
    }
    
    public void set_content_search_matches(Gee.Collection<int64?> matches, string query_key) {
        content_search_matches = new Gee.HashSet<int64?>(Int64Keys.hash, Int64Keys.equal);
        foreach (int64? photo_id in matches)
            content_search_matches.add(photo_id);
        content_search_key = query_key;
    }
    
    public void clear_content_search_matches() {
        content_search_matches = null;
        content_search_key = null;
    }
    
    public bool has_content_search_matches() {
        return content_search_matches != null && !content_search_matches.is_empty;
    }
    
    public unowned string? get_content_search_key() {
        return content_search_key;
    }
    
    public void set_search_pending(bool pending) {
        search_pending = pending;
    }
    
    public bool is_search_pending() {
        return search_pending;
    }
    
    protected bool matches_content_search(MediaSource source) {
        if (!(source is Photo) || content_search_matches == null)
            return false;
        
        return content_search_matches.contains(((Photo) source).get_photo_id().id);
    }
    
    /**
     * Resolves the one active OCR engine and whether its index has any rows.
     * Cached per filter because it is consulted for every photo in the view.
     */
    private unowned string? get_ocr_engine_key() {
        if (ocr_engine_resolved)
            return ocr_engine_key;
        
        ocr_engine_resolved = true;
        if ((Analysis.get_capabilities() & Spit.MediaAnalysis.Capabilities.OCR) == 0)
            return null;
        
        ocr_engine_key = Analysis.OcrIndexer.get_instance().get_active_engine_key();
        if (ocr_engine_key != null)
            ocr_index_has_text = OcrLineTable.get_instance().has_any(ocr_engine_key);
        
        return ocr_engine_key;
    }
    
    private Gee.HashSet<int64?> get_ocr_word_matches(string word, string engine_key) {
        if (ocr_word_cache == null)
            ocr_word_cache = new Gee.HashMap<string, Gee.HashSet<int64?>>();
        
        double min_confidence = Config.get_instance().get_ocr_min_confidence();
        string cache_key = "%s\x1f%f".printf(word, min_confidence);
        Gee.HashSet<int64?>? matches = ocr_word_cache.get(cache_key);
        if (matches != null)
            return matches;
        
        matches = OcrLineTable.get_instance().search(word, engine_key, min_confidence);
        ocr_word_cache.set(cache_key, matches);
        
        return matches;
    }
    
    /**
     * True when the photo's OCR text for the active engine contains the word.
     * Short terms are skipped because the trigram index cannot serve them.
     */
    protected bool matches_ocr_word(MediaSource source, string word) {
        if (!(source is Photo) || word.char_count() < 3)
            return false;
        
        unowned string? engine_key = get_ocr_engine_key();
        if (engine_key == null || !ocr_index_has_text)
            return false;
        
        return get_ocr_word_matches(word, engine_key).contains(
            ((Photo) source).get_photo_id().id);
    }
    
    /**
     * True when every plain and explicit OCR term appears in the same photo's
     * OCR text.  Label terms are not OCR terms and are ignored here.
     */
    protected bool matches_ocr(MediaSource source) {
        if (!(source is Photo))
            return false;
        
        bool matched_term = false;
        foreach (ContentSearch.SearchTerm term in search_query.terms) {
            if (term.source == ContentSearch.SearchTermSource.LABEL || term.is_qualifier())
                continue;
            
            if (!matches_ocr_word(source, term.text))
                return false;
            
            matched_term = true;
        }
        
        return matched_term;
    }
    
    /**
     * "Photos with text" filter: the photo has at least one stored line for the
     * active engine above the configured confidence floor.
     */
    protected bool matches_ocr_text_filter(MediaSource source) {
        if (!(source is Photo))
            return false;
        
        unowned string? engine_key = get_ocr_engine_key();
        if (engine_key == null)
            return false;
        
        if (ocr_text_photo_ids == null) {
            ocr_text_photo_ids = new Gee.HashSet<int64?>(Int64Keys.hash, Int64Keys.equal);
            double min_confidence = Config.get_instance().get_ocr_min_confidence();
            foreach (int64? photo_id in OcrLineTable.get_instance().get_indexed_photo_ids(
                engine_key, min_confidence)) {
                if (photo_id != null)
                    ocr_text_photo_ids.add(photo_id);
            }
        }
        
        return ocr_text_photo_ids.contains(((Photo) source).get_photo_id().id);
    }
    
    protected bool matches_face_person(MediaSource source, string word) {
        if (!(source is LibraryPhoto))
            return false;
        
        if (face_search_word != word) {
            face_search_word = word;
            face_search_matches = new Gee.HashSet<int64?>(Int64Keys.hash, Int64Keys.equal);
            foreach (int64 photo_id in PersonTable.get_instance().search_photos(word))
                face_search_matches.add(photo_id);
        }
        
        return face_search_matches != null
            && face_search_matches.contains(((Photo) source).get_photo_id().id);
    }
    
    protected bool matches_qualifier_terms(MediaSource source) {
        foreach (ContentSearch.SearchTerm term in search_query.terms) {
            switch (term.qualifier) {
                case ContentSearch.SearchQualifier.NONE:
                    continue;

                case ContentSearch.SearchQualifier.PERSON:
                    if (!matches_face_person(source, term.text))
                        return false;
                    break;

                case ContentSearch.SearchQualifier.TAG:
                    if (!matches_tag_name(source, term.text))
                        return false;
                    break;

                case ContentSearch.SearchQualifier.DATE:
                    ContentSearch.SearchDateRange? range = term.date_range;
                    if (range == null || !range.matches(source.get_exposure_time()))
                        return false;
                    break;

                case ContentSearch.SearchQualifier.TYPE:
                    ContentSearch.SearchMediaTypeSpec? type_spec = term.type_spec;
                    if (type_spec == null || !matches_media_type_spec(source, type_spec))
                        return false;
                    break;

                case ContentSearch.SearchQualifier.RATING:
                    ContentSearch.SearchRatingSpec? rating_spec = term.rating_spec;
                    if (rating_spec == null
                        || !rating_spec.matches(source.get_rating().serialize()))
                        return false;
                    break;
            }
        }

        return true;
    }

    private bool matches_tag_name(MediaSource source, string word) {
        Gee.List<Tag>? tags = Tag.global.fetch_for_source(source);
        if (tags == null)
            return false;

        foreach (Tag tag in tags) {
            if (tag.get_name().down().contains(word))
                return true;
        }

        return false;
    }

    private bool matches_media_type_spec(MediaSource source,
        ContentSearch.SearchMediaTypeSpec spec) {
        bool is_video = source is VideoSource;
        bool is_photo = source is Photo;
        if (!is_video && !is_photo)
            return false;

        switch (spec.kind) {
            case ContentSearch.SearchMediaKind.PHOTO:
                return is_photo && ((Photo) source).get_master_file_format() != PhotoFileFormat.RAW;

            case ContentSearch.SearchMediaKind.IMAGE:
                return is_photo;

            case ContentSearch.SearchMediaKind.VIDEO:
                return is_video;

            case ContentSearch.SearchMediaKind.RAW:
                return is_photo && ((Photo) source).get_master_file_format() == PhotoFileFormat.RAW;

            case ContentSearch.SearchMediaKind.FORMAT:
                return is_photo && search_format_token(
                    ((Photo) source).get_master_file_format()) == spec.format;
        }

        return false;
    }

    public bool get_rating_allow_higher() {
        return rating_allow_higher;
    }
    
    public Rating get_rating() {
        return rating;
    }
    
    public bool filter_by_media_type() {
        return ((show_media_video || show_media_photos || show_media_raw) && 
            !(show_media_video && show_media_photos && show_media_raw));
    }
}

// This class provides a default predicate implementation used for CollectionPage
// as well as Trash and Offline.
public abstract class DefaultSearchViewFilter : SearchViewFilter {
    public override bool predicate(DataView view) {
        MediaSource source = ((Thumbnail) view).get_media_source();
        uint criteria = get_criteria();
        
        // Ratings filter
        if ((SearchFilterCriteria.RATING & criteria) != 0) {
            if (get_rating_allow_higher() && source.get_rating() < get_rating())
                return false;
            else if (!get_rating_allow_higher() && source.get_rating() != get_rating())
                return false;
        }
        
        // Flag state.
        if ((SearchFilterCriteria.FLAG & criteria) != 0) {
            if (flagged && source is Flaggable && !((Flaggable) source).is_flagged())
                return false;
        }
        
        // Media type.
        if (((SearchFilterCriteria.MEDIA & criteria) != 0) && filter_by_media_type()) {
            if (source is VideoSource) {
                if (!show_media_video)
                    return false;
            } else if (source is Photo) {
                if (((Photo) source).get_master_file_format() == PhotoFileFormat.RAW) {
                    if (!show_media_photos && !show_media_raw)
                        return false;
                } else if (!show_media_photos)
                    return false;
            }
        }
        
        if (require_ocr_text && !matches_ocr_text_filter(source))
            return false;
        
        if (((SearchFilterCriteria.TEXT & criteria) != 0) && has_search_filter()) {
            if (!matches_qualifier_terms(source))
                return false;

            // A qualifier-only query has no free text to route through OCR or
            // the content index.
            if (!search_query.has_text_terms())
                return true;

            SearchScope scope = get_search_scope();
            
            // Scopes that do not include ordinary keywords replace the whole
            // keyword predicate with their explicit source(s).
            switch (scope) {
                case SearchScope.TEXT_IN_PHOTOS:
                    return matches_ocr(source);
                
                case SearchScope.VISUAL_LABELS:
                    return matches_content_search(source);
                
                case SearchScope.TEXT_AND_LABELS:
                    return matches_content_search(source) || matches_ocr(source);
                
                case SearchScope.EVERYTHING:
                default:
                break;
            }
            
            // Explicit OCR operators must hold even when the label query found
            // the photo through its visual content.
            bool ocr_terms_match = true;
            foreach (ContentSearch.SearchTerm term in search_query.terms) {
                if (term.source != ContentSearch.SearchTermSource.OCR || term.is_qualifier())
                    continue;
                
                if (!matches_ocr_word(source, term.text)) {
                    ocr_terms_match = false;
                    
                    break;
                }
            }
            
            if (matches_content_search(source) && ocr_terms_match)
                return true;
            
            // A label operator can only be answered by the content index.
            if (search_query.has_label_terms())
                return false;
            
            unowned string? media_keywords = source.get_indexable_keywords();
            
            unowned string? event_keywords = null;
            Event? event = source.get_event();
            if (event != null)
                event_keywords = event.get_indexable_keywords();
            
            Gee.List<Tag>? tags = Tag.global.fetch_for_source(source);
            int tags_size = (tags != null) ? tags.size : 0;
            
            bool keyword_match = true;
            foreach (ContentSearch.SearchTerm term in search_query.terms) {
                if (term.source != ContentSearch.SearchTermSource.ANY || term.is_qualifier())
                    continue;
                
                string word = term.text;
                if (media_keywords != null && media_keywords.contains(word))
                    continue;
                
                if (event_keywords != null && event_keywords.contains(word))
                    continue;
                
                if (tags_size > 0) {
                    bool found = false;
                    for (int ctr = 0; ctr < tags_size; ctr++) {
                        unowned string? tag_keywords = tags[ctr].get_indexable_keywords();
                        if (tag_keywords != null && tag_keywords.contains(word)) {
                            found = true;
                            
                            break;
                        }
                    }
                    
                    if (found)
                        continue;
                }
                
                if (matches_face_person(source, word))
                    continue;
                
                if (matches_ocr_word(source, word))
                    continue;
                
                // failed all keyword tests; content search may still include it
                keyword_match = false;
                
                break;
            }
            
            if (!keyword_match || !ocr_terms_match)
                return false;
        }
        
        return true;
    }
}

public class TextAction {
    public string? value {
        get {
            return text;
        }
    }
    
    private string? text = null;
    private bool sensitive = true;
    private bool visible = true;
    
    public signal void text_changed(string? text);
    
    public signal void sensitivity_changed(bool sensitive);
    
    public signal void visibility_changed(bool visible);
    
    public TextAction(string? init = null) {
        text = init;
    }
    
    public void set_text(string? text) {
        if (this.text != text) {
            this.text = text;
            text_changed(text);
        }
    }
    
    public void clear() {
        set_text(null);
    }
    
    public bool is_sensitive() {
        return sensitive;
    }
    
    public void set_sensitive(bool sensitive) {
        if (this.sensitive != sensitive) {
            this.sensitive = sensitive;
            sensitivity_changed(sensitive);
        }
    }
    
    public bool is_visible() {
        return visible;
    }
    
    public void set_visible(bool visible) {
        if (this.visible != visible) {
            this.visible = visible;
            visibility_changed(visible);
        }
    }
}

public class TextActionEntry : Gtk.Entry {
    private TextAction action;
    
    public TextActionEntry(TextAction action) {
        this.action = action;
        
        set_nullable_text(action.value);
        
        action.text_changed.connect(on_action_text_changed);
        action.sensitivity_changed.connect(on_sensitivity_changed);
        action.visibility_changed.connect(on_visibility_changed);
        
        buffer.deleted_text.connect(on_entry_changed);
        buffer.inserted_text.connect(on_entry_changed);
    }
    
    ~TextActionEntry() {
        action.text_changed.disconnect(on_action_text_changed);
        action.sensitivity_changed.disconnect(on_sensitivity_changed);
        action.visibility_changed.disconnect(on_visibility_changed);
        
        buffer.deleted_text.disconnect(on_entry_changed);
        buffer.inserted_text.disconnect(on_entry_changed);
    }
    
    public TextAction get_text_action() {
        return action;
    }
    
    private void on_action_text_changed(string? text) {
        buffer.deleted_text.disconnect(on_entry_changed);
        buffer.inserted_text.disconnect(on_entry_changed);
        set_nullable_text(text);
        buffer.deleted_text.connect(on_entry_changed);
        buffer.inserted_text.connect(on_entry_changed);
    }
    
    private void on_entry_changed() {
        action.text_changed.disconnect(on_action_text_changed);
        action.set_text(get_text());
        action.text_changed.connect(on_action_text_changed);
    }
    
    private void on_sensitivity_changed(bool sensitive) {
        this.sensitive = sensitive;
    }
    
    private void on_visibility_changed(bool visible) {
        ((Gtk.Widget) this).visible = visible;
    }
    
    private void set_nullable_text(string? text) {
        set_text(text != null ? text : "");
    }
}

public class SearchFilterActions {
    public unowned Gtk.ToggleAction? flagged {
        get {
            return get_action("CommonDisplayFlagged") as Gtk.ToggleAction;
        }
    }
    
    public unowned Gtk.ToggleAction? photos {
        get {
            return get_action("CommonDisplayPhotos") as Gtk.ToggleAction;
        }
    }
    
    public unowned Gtk.ToggleAction? videos {
        get {
            return get_action("CommonDisplayVideos") as Gtk.ToggleAction;
        }
    }
    
    public unowned Gtk.ToggleAction? raw {
        get {
            return get_action("CommonDisplayRaw") as Gtk.ToggleAction;
        }
    }
    
    public unowned Gtk.RadioAction? rating {
        get {
            return get_action("CommonDisplayUnratedOrHigher") as Gtk.RadioAction;
        }
    }
    
    public unowned TextAction text {
        get {
            assert(_text != null);
            return _text;
        }
    }
    
    private Gtk.ActionGroup action_group = new Gtk.ActionGroup("SearchFilterActionGroup");
    private SearchFilterCriteria criteria = SearchFilterCriteria.ALL;
    private TextAction? _text = null;
    private bool has_flagged = true;
    private bool has_photos = true;
    private bool has_videos = true;
    private bool has_raw = true;
    
    public signal void flagged_toggled(bool on);
    
    public signal void photos_toggled(bool on);
    
    public signal void videos_toggled(bool on);
    
    public signal void raw_toggled(bool on);
    
    public signal void rating_changed(RatingFilter filter);
    
    public signal void text_changed(string? text);
    
    // Ticket #3290 - Hide some search bar fields when they
    // cannot be used.
    // Part 1 - we use this to announce when the criteria have changed,
    // and the toolbar can listen for it and hide or show widgets accordingly.
    public signal void criteria_changed();
    
    public SearchFilterActions() {
        // the getters defined above should not be used until register() returns
        register();
        
        text.text_changed.connect(on_text_changed);
    }
    
    public Gtk.ActionGroup get_action_group() {
        return action_group;
    }
    
    public SearchFilterCriteria get_criteria() {
        return criteria;
    }
    
    public unowned Gtk.Action? get_action(string name) {
        return action_group.get_action(name);
    }
    
    public void set_action_sensitive(string name, bool sensitive) {
        Gtk.Action? action = get_action(name);
        if (action != null)
            action.sensitive = sensitive;
    }
    
    public void reset() {
        flagged.active = false;
        photos.active = false;
        raw.active = false;
        videos.active = false;
        rating.current_value = RatingFilter.UNRATED_OR_HIGHER;
        text.set_text(null);
    }
    
    public void set_sensitive_for_search_criteria(SearchFilterCriteria criteria) {
        this.criteria = criteria;
        update_sensitivities();
        
        // Announce that we've gotten a new criteria...
        criteria_changed();
    }
    
    public void monitor_page_contents(Page? old_page, Page? new_page) {
        CheckerboardPage? old_tracked_page = old_page as CheckerboardPage;
        if (old_tracked_page != null) {
            Core.ViewTracker? tracker = old_tracked_page.get_view_tracker();
            if (tracker is MediaViewTracker)
                tracker.updated.disconnect(on_media_tracker_updated);
            else if (tracker is CameraViewTracker)
                tracker.updated.disconnect(on_camera_tracker_updated);
        }
        
        CheckerboardPage? new_tracked_page = new_page as CheckerboardPage;
        if (new_tracked_page != null) {
            Core.ViewTracker? tracker = new_tracked_page.get_view_tracker();
            if (tracker is MediaViewTracker) {
                tracker.updated.connect(on_media_tracker_updated);
                on_media_tracker_updated(tracker);
                
                return;
            } else if (tracker is CameraViewTracker) {
                tracker.updated.connect(on_camera_tracker_updated);
                on_camera_tracker_updated(tracker);
                
                return;
            }
        }
        
        // go with default behavior of making none of the filters available.
        has_flagged = false;
        has_photos = false;
        has_videos = false;
        has_raw = false;
        
        update_sensitivities();
    }
    
    private void on_media_tracker_updated(Core.Tracker t) {
        MediaViewTracker tracker = (MediaViewTracker) t;
        
        has_flagged = tracker.all.flagged > 0;
        has_photos = tracker.all.photos > 0;
        has_videos = tracker.all.videos > 0;
        has_raw = tracker.all.raw > 0;
        
        update_sensitivities();
    }
    
    private void on_camera_tracker_updated(Core.Tracker t) {
        CameraViewTracker tracker = (CameraViewTracker) t;
        
        has_flagged = false;
        has_photos = tracker.all.photos > 0;
        has_videos = tracker.all.videos > 0;
        has_raw = tracker.all.raw > 0;

        update_sensitivities();
    }
    
    private void update_sensitivities() {
        flagged.set_stock_id(((SearchFilterCriteria.FLAG & criteria) != 0 && has_flagged) ?
            Resources.ICON_FILTER_FAVORITE : Resources.ICON_FILTER_FAVORITE_DISABLED);
        
        bool allow_media = (SearchFilterCriteria.MEDIA & criteria) != 0;
        videos.set_stock_id((allow_media && has_videos) ?
             Resources.ICON_FILTER_VIDEOS :  Resources.ICON_FILTER_VIDEOS_DISABLED);
        photos.set_stock_id((allow_media && has_photos) ?
             Resources.ICON_FILTER_PHOTOS :  Resources.ICON_FILTER_PHOTOS_DISABLED);
        raw.set_stock_id((allow_media && has_raw) ?
             Resources.ICON_FILTER_RAW :  Resources.ICON_FILTER_RAW_DISABLED);
        
        bool allow_ratings = (SearchFilterCriteria.RATING & criteria) != 0;
        set_action_sensitive("CommonDisplayRejectedOnly", allow_ratings);
        set_action_sensitive("CommonDisplayRejectedOrHigher", allow_ratings);
        set_action_sensitive("CommonDisplayUnratedOrHigher", allow_ratings);
        set_action_sensitive("CommonDisplayOneOrHigher", allow_ratings);
        set_action_sensitive("CommonDisplayTwoOrHigher", allow_ratings);
        set_action_sensitive("CommonDisplayThreeOrHigher", allow_ratings);
        set_action_sensitive("CommonDisplayFourOrHigher", allow_ratings);
        set_action_sensitive("CommonDisplayFiveOrHigher", allow_ratings);
        set_action_sensitive("CommonDisplayOneOnly", allow_ratings);
        set_action_sensitive("CommonDisplayTwoOnly", allow_ratings);
        set_action_sensitive("CommonDisplayThreeOnly", allow_ratings);
        set_action_sensitive("CommonDisplayFourOnly", allow_ratings);
        set_action_sensitive("CommonDisplayFiveOnly", allow_ratings);
        
        // Ticket #3343 - Don't disable the text field, even
        // when no searchable items are available.
        text.set_sensitive(true);
    }
    
    private void on_text_changed(TextAction action, string? text) {
        text_changed(text);
    }
    
    private void register() {
        _text = new TextAction();
        
        Gtk.RadioActionEntry[] view_filter_actions = new Gtk.RadioActionEntry[0];
        
        Gtk.RadioActionEntry rejected_only = { "CommonDisplayRejectedOnly", null, TRANSLATABLE,
            "<Ctrl>8", TRANSLATABLE, RatingFilter.REJECTED_ONLY };
        rejected_only.label = Resources.DISPLAY_REJECTED_ONLY_MENU;
        rejected_only.tooltip = Resources.DISPLAY_REJECTED_ONLY_TOOLTIP;
        view_filter_actions += rejected_only;
        
        Gtk.RadioActionEntry rejected_or_higher = { "CommonDisplayRejectedOrHigher", null, TRANSLATABLE,
            "<Ctrl>9", TRANSLATABLE, RatingFilter.REJECTED_OR_HIGHER };
        rejected_or_higher.label = Resources.DISPLAY_REJECTED_OR_HIGHER_MENU;
        rejected_or_higher.tooltip = Resources.DISPLAY_REJECTED_OR_HIGHER_TOOLTIP;
        view_filter_actions += rejected_or_higher;
        
        Gtk.RadioActionEntry unrated_or_higher = { "CommonDisplayUnratedOrHigher", null, TRANSLATABLE, 
            "<Ctrl>0", TRANSLATABLE, RatingFilter.UNRATED_OR_HIGHER };
        unrated_or_higher.label = Resources.DISPLAY_UNRATED_OR_HIGHER_MENU;
        unrated_or_higher.tooltip = Resources.DISPLAY_UNRATED_OR_HIGHER_TOOLTIP;
        view_filter_actions += unrated_or_higher;
        
        Gtk.RadioActionEntry one_or_higher = { "CommonDisplayOneOrHigher", null, TRANSLATABLE,
            "<Ctrl>1", TRANSLATABLE, RatingFilter.ONE_OR_HIGHER };
        one_or_higher.label = Resources.DISPLAY_ONE_OR_HIGHER_MENU;
        one_or_higher.tooltip = Resources.DISPLAY_ONE_OR_HIGHER_TOOLTIP;
        view_filter_actions += one_or_higher;
        
        Gtk.RadioActionEntry two_or_higher = { "CommonDisplayTwoOrHigher", null, TRANSLATABLE,
            "<Ctrl>2", TRANSLATABLE, RatingFilter.TWO_OR_HIGHER };
        two_or_higher.label = Resources.DISPLAY_TWO_OR_HIGHER_MENU;
        two_or_higher.tooltip = Resources.DISPLAY_TWO_OR_HIGHER_TOOLTIP;
        view_filter_actions += two_or_higher;
        
        Gtk.RadioActionEntry three_or_higher = { "CommonDisplayThreeOrHigher", null, TRANSLATABLE,
            "<Ctrl>3", TRANSLATABLE, RatingFilter.THREE_OR_HIGHER };
        three_or_higher.label = Resources.DISPLAY_THREE_OR_HIGHER_MENU;
        three_or_higher.tooltip = Resources.DISPLAY_THREE_OR_HIGHER_TOOLTIP;
        view_filter_actions += three_or_higher;
        
        Gtk.RadioActionEntry four_or_higher = { "CommonDisplayFourOrHigher", null, TRANSLATABLE,
            "<Ctrl>4", TRANSLATABLE, RatingFilter.FOUR_OR_HIGHER };
        four_or_higher.label = Resources.DISPLAY_FOUR_OR_HIGHER_MENU;
        four_or_higher.tooltip = Resources.DISPLAY_FOUR_OR_HIGHER_TOOLTIP;
        view_filter_actions += four_or_higher;
        
        Gtk.RadioActionEntry five_or_higher = { "CommonDisplayFiveOrHigher", null, TRANSLATABLE,
            "<Ctrl>5", TRANSLATABLE, RatingFilter.FIVE_OR_HIGHER };
        five_or_higher.label = Resources.DISPLAY_FIVE_OR_HIGHER_MENU;
        five_or_higher.tooltip = Resources.DISPLAY_FIVE_OR_HIGHER_TOOLTIP;
        view_filter_actions += five_or_higher;
        
        // Star-only rating filters used by the search bar.
        Gtk.RadioActionEntry one_only = { "CommonDisplayOneOnly", null, TRANSLATABLE,
            null, TRANSLATABLE, RatingFilter.ONE_ONLY };
        one_only.label = _("1 Star Only");
        one_only.tooltip = _("Only show 1-star photos");
        view_filter_actions += one_only;
        
        Gtk.RadioActionEntry two_only = { "CommonDisplayTwoOnly", null, TRANSLATABLE,
            null, TRANSLATABLE, RatingFilter.TWO_ONLY };
        two_only.label = _("2 Stars Only");
        two_only.tooltip = _("Only show 2-star photos");
        view_filter_actions += two_only;
        
        Gtk.RadioActionEntry three_only = { "CommonDisplayThreeOnly", null, TRANSLATABLE,
            null, TRANSLATABLE, RatingFilter.THREE_ONLY };
        three_only.label = _("3 Stars Only");
        three_only.tooltip = _("Only show 3-star photos");
        view_filter_actions += three_only;
        
        Gtk.RadioActionEntry four_only = { "CommonDisplayFourOnly", null, TRANSLATABLE,
            null, TRANSLATABLE, RatingFilter.FOUR_ONLY };
        four_only.label = _("4 Stars Only");
        four_only.tooltip = _("Only show 4-star photos");
        view_filter_actions += four_only;
        
        Gtk.RadioActionEntry five_only = { "CommonDisplayFiveOnly", null, TRANSLATABLE,
            null, TRANSLATABLE, RatingFilter.FIVE_ONLY };
        five_only.label = _("5 Stars Only");
        five_only.tooltip = _("Only show 5-star photos");
        view_filter_actions += five_only;
        
        action_group.add_radio_actions(view_filter_actions, RatingFilter.UNRATED_OR_HIGHER,
            on_rating_changed);
        
        Gtk.ToggleActionEntry[] toggle_actions = new Gtk.ToggleActionEntry[0];
        
        Gtk.ToggleActionEntry flagged_action = { "CommonDisplayFlagged", Resources.ICON_FILTER_FAVORITE,
            TRANSLATABLE, null, TRANSLATABLE, on_flagged_toggled, false };
        flagged_action.label = _("Favorites");
        flagged_action.tooltip = _("Favorites");
        toggle_actions += flagged_action;
        
        Gtk.ToggleActionEntry photos_action = { "CommonDisplayPhotos", Resources.ICON_FILTER_PHOTOS,
            TRANSLATABLE, null, TRANSLATABLE, on_photos_toggled, false };
        photos_action.label = _("Photos");
        photos_action.tooltip = _("Photos");
        toggle_actions += photos_action;
        
        Gtk.ToggleActionEntry videos_action = { "CommonDisplayVideos", Resources.ICON_FILTER_VIDEOS,
            TRANSLATABLE, null, TRANSLATABLE, on_videos_toggled, false };
        videos_action.label = _("Videos");
        videos_action.tooltip = _("Videos");
        toggle_actions += videos_action;
        
        Gtk.ToggleActionEntry raw_action = { "CommonDisplayRaw", Resources.ICON_FILTER_RAW, TRANSLATABLE,
            null, TRANSLATABLE, on_raw_toggled, false };
        raw_action.label = _("RAW Photos");
        raw_action.tooltip = _("RAW photos");
        toggle_actions += raw_action;
        
        action_group.add_toggle_actions(toggle_actions, this);
    }
    
    private void on_rating_changed(Gtk.Action action, Gtk.Action current) {
        rating_changed((RatingFilter) ((Gtk.RadioAction) current).get_current_value());
    }
    
    private void on_flagged_toggled(Gtk.Action action) {
        flagged_toggled(((Gtk.ToggleAction) action).active);
    }
    
    private void on_photos_toggled(Gtk.Action action) {
        photos_toggled(((Gtk.ToggleAction) action).active);
    }
    
    private void on_videos_toggled(Gtk.Action action) {
        videos_toggled(((Gtk.ToggleAction) action).active);
    }
    
    private void on_raw_toggled(Gtk.Action action) {
        raw_toggled(((Gtk.ToggleAction) action).active);
    }
}

public class SearchFilterToolbar : Gtk.Toolbar {
    private const int FILTER_BUTTON_MARGIN = 12; // the distance between icon and edge of button
    private const float FILTER_ICON_STAR_SCALE = 0.65f; // changes the size of the filter icon
    private const float FILTER_ICON_SCALE = 0.75f; // changes the size of the all photos icon
    
    // filter_icon_base_width is the width (in px) of a single filter icon such as one star or an "X"
    private const int FILTER_ICON_BASE_WIDTH = 30;
    // filter_icon_plus_width is the width (in px) of the plus icon
    private const int FILTER_ICON_PLUS_WIDTH = 20;
    
    // Content search waits for the typing to settle before asking the model.
    private const uint CONTENT_SEARCH_DEBOUNCE_MS = 350;
    
    private class LabelToolItem : Gtk.ToolItem {
        private Gtk.Label label;
        
        public LabelToolItem(string s, int left_padding = 0, int right_padding = 0) {
            label = new Gtk.Label(s);
            if (left_padding != 0 || right_padding != 0) {
                Gtk.Alignment alignment = new Gtk.Alignment(0, 0.5f, 0, 0);
                alignment.add(label);
                alignment.left_padding = left_padding;
                alignment.right_padding = right_padding;
                add(alignment);
            } else {
                add(label);
            }
        }
        
        public void set_color(Gdk.Color color) {
            label.modify_fg(Gtk.StateType.NORMAL, color);
        }
        
        public void set_text(string text) {
            label.set_text(text);
        }
        
        public void set_ellipsized() {
            label.set_ellipsize(Pango.EllipsizeMode.END);
            label.set_max_width_chars(42);
        }
    }
    
    private class ToggleActionToolButton : Gtk.ToggleToolButton {
        public ToggleActionToolButton(Gtk.Action action) {
            set_related_action(action);
        }
    }
    
    // Ticket #3260 - Add a 'close' context menu to
    // the searchbar.
    // The close menu. Populated below in the constructor.
    private Gtk.Menu close_menu = new Gtk.Menu();
    private Gtk.ImageMenuItem close_item = new Gtk.ImageMenuItem.from_stock(Gtk.Stock.CLOSE, null);
   
    // A completion popup for the search entry.  The model is rebuilt for the
    // token under the cursor: qualifier prefixes offer the available search
    // filters, while `person:`, `tag:`, `date:`, `type:` and `rating:` offer
    // their known values.
    private class SearchCompletionItem : Object {
        public Gdk.Pixbuf icon;
        public string label;
        public string insertion;

        public SearchCompletionItem(Gdk.Pixbuf icon, string label, string insertion) {
            this.icon = icon;
            this.label = label;
            this.insertion = insertion;
        }
    }

    private class SearchCompletion : Gtk.EntryCompletion {
        private const int MAX_VALUE_SUGGESTIONS = 40;
        private const int COMPLETION_ICON_SIZE = 16;

        private Gtk.Entry entry;
        private Gtk.ListStore store;
        private bool enabled = true;
        private bool suppress_changed = false;
        private ContentSearch.SearchSuggestionContext? context = null;

        private Gdk.Pixbuf? fallback_icon = null;
        private Gdk.Pixbuf? person_icon = null;
        private Gdk.Pixbuf? tag_icon = null;
        private Gdk.Pixbuf? date_icon = null;
        private Gdk.Pixbuf? type_icon = null;
        private Gdk.Pixbuf? video_icon = null;
        private Gdk.Pixbuf? rating_icon = null;
        private Gdk.Pixbuf? unrated_icon = null;
        private Gdk.Pixbuf? rejected_icon = null;

        private string[]? people_names = null;
        private string[]? tag_names = null;

        public SearchCompletion(Gtk.Entry entry) {
            this.entry = entry;

            store = new Gtk.ListStore(3, typeof(Gdk.Pixbuf), typeof(string), typeof(string));
            set_model(store);
            Gtk.CellRendererPixbuf icon_renderer = new Gtk.CellRendererPixbuf();
            pack_start(icon_renderer, false);
            add_attribute(icon_renderer, "pixbuf", 0);
            set_text_column(1);
            set_minimum_key_length(0);
            set_inline_completion(false);
            set_inline_selection(false);
            set_popup_completion(true);
            set_popup_single_match(true);
            set_popup_set_width(true);
            set_match_func(on_match);
            match_selected.connect(on_match_selected);

            load_icons();

            entry.changed.connect(on_entry_changed);
            entry.focus_in_event.connect(on_entry_focus_in);
        }

        public void set_enabled(bool enabled) {
            if (this.enabled == enabled)
                return;

            this.enabled = enabled;
            context = null;
            store.clear();

            if (enabled) {
                set_model(store);
            } else {
                set_model(null);
            }
        }

        private void load_icons() {
            fallback_icon = make_fallback_icon();
            person_icon = load_themed_icon("system-users");
            if (person_icon == null)
                person_icon = load_themed_icon("avatar-default");
            tag_icon = Resources.load_icon(Resources.ICON_ONE_TAG + ".png",
                COMPLETION_ICON_SIZE);
            date_icon = load_themed_icon("x-office-calendar");
            if (date_icon == null)
                date_icon = load_themed_icon("appointment-new");
            type_icon = Resources.load_icon(Resources.ICON_FILTER_PHOTOS + ".png",
                COMPLETION_ICON_SIZE);
            video_icon = Resources.load_icon(Resources.ICON_FILTER_VIDEOS + ".png",
                COMPLETION_ICON_SIZE);
            rating_icon = Resources.load_icon(Resources.ICON_RATING_ONE,
                COMPLETION_ICON_SIZE);
            unrated_icon = Resources.load_icon(Resources.ICON_FILTER_UNRATED_OR_BETTER,
                COMPLETION_ICON_SIZE);
            rejected_icon = Resources.load_icon(Resources.ICON_RATING_REJECTED,
                COMPLETION_ICON_SIZE);
        }

        private Gdk.Pixbuf icon_or_fallback(Gdk.Pixbuf? icon) {
            if (icon != null)
                return icon;

            Gdk.Pixbuf? fallback = fallback_icon;
            if (fallback == null) {
                fallback = make_fallback_icon();
                fallback_icon = fallback;
            }

            return fallback;
        }

        private static Gdk.Pixbuf make_fallback_icon() {
            Gdk.Pixbuf? loaded = Resources.load_icon(Resources.ICON_APP16,
                COMPLETION_ICON_SIZE);
            if (loaded != null)
                return loaded;

            Gdk.Pixbuf blank = new Gdk.Pixbuf(Gdk.Colorspace.RGB, true, 8,
                COMPLETION_ICON_SIZE, COMPLETION_ICON_SIZE);
            blank.fill(0x00000000);

            return blank;
        }

        private static Gdk.Pixbuf? load_themed_icon(string name) {
            try {
                return Gtk.IconTheme.get_default().load_icon(name, COMPLETION_ICON_SIZE, 0);
            } catch (Error err) {
                return null;
            }
        }

        private void on_entry_changed() {
            if (!enabled || suppress_changed)
                return;

            // The entry's cursor position is not final until the current key
            // event has finished, so defer reading it by one idle turn.
            Idle.add(() => {
                if (enabled && !suppress_changed)
                    update_completion();

                return false;
            });
        }

        private bool on_entry_focus_in(Gdk.EventFocus event) {
            if (enabled)
                update_completion();

            return false;
        }

        private bool on_match(Gtk.EntryCompletion completion, string key, Gtk.TreeIter iter) {
            return context != null;
        }

        private void update_completion() {
            if (!enabled)
                return;

            context = ContentSearch.SearchSuggestionContext.find(entry.get_text(),
                entry.get_position());
            if (context == null) {
                store.clear();
                set_model(null);
                return;
            }

            Gee.ArrayList<SearchCompletionItem> items =
                new Gee.ArrayList<SearchCompletionItem>();
            if (context.show_filters)
                add_filter_items(context.value, items);
            else
                add_value_items(context.qualifier, context.value, items);

            store.clear();
            foreach (SearchCompletionItem item in items) {
                Gtk.TreeIter iter;
                store.append(out iter);
                store.set(iter, 0, item.icon, 1, item.label, 2, item.insertion, -1);
            }

            if (items.size == 0) {
                set_model(null);
                return;
            }

            set_model(store);
            complete();
        }

        private void add_filter_items(string typed, Gee.ArrayList<SearchCompletionItem> items) {
            maybe_add_filter(typed, "person:", _("Person name"),
                icon_or_fallback(person_icon), items);
            maybe_add_filter(typed, "tag:", _("Tag"),
                icon_or_fallback(tag_icon), items);
            maybe_add_filter(typed, "date:", _("Date"),
                icon_or_fallback(date_icon), items);
            maybe_add_filter(typed, "type:", _("Media type"),
                icon_or_fallback(type_icon), items);
            maybe_add_filter(typed, "rating:", _("Rating"),
                icon_or_fallback(rating_icon), items);
        }

        private void maybe_add_filter(string typed, string qualifier, string label,
            Gdk.Pixbuf icon, Gee.ArrayList<SearchCompletionItem> items) {
            if (typed != "" && !qualifier.has_prefix(typed))
                return;

            items.add(new SearchCompletionItem(icon,
                "%s  %s".printf(qualifier, label), qualifier));
        }

        private void add_value_items(ContentSearch.SearchQualifier qualifier,
            string typed, Gee.ArrayList<SearchCompletionItem> items) {
            switch (qualifier) {
                case ContentSearch.SearchQualifier.PERSON:
                    add_person_items(typed, items);
                    break;

                case ContentSearch.SearchQualifier.TAG:
                    add_tag_items(typed, items);
                    break;

                case ContentSearch.SearchQualifier.DATE:
                    add_date_items(typed, items);
                    break;

                case ContentSearch.SearchQualifier.TYPE:
                    add_type_items(typed, items);
                    break;

                case ContentSearch.SearchQualifier.RATING:
                    add_rating_items(typed, items);
                    break;

                default:
                    break;
            }
        }

        private void add_person_items(string typed,
            Gee.ArrayList<SearchCompletionItem> items) {
            foreach (string name in get_people_names()) {
                add_value_item(typed, name, name,
                    "person:" + quote_value(name), icon_or_fallback(person_icon), items);
            }
        }

        private void add_tag_items(string typed,
            Gee.ArrayList<SearchCompletionItem> items) {
            foreach (string name in get_tag_names()) {
                add_value_item(typed, name, name,
                    "tag:" + quote_value(name), icon_or_fallback(tag_icon), items);
            }
        }

        private void add_date_items(string typed,
            Gee.ArrayList<SearchCompletionItem> items) {
            time_t now = (time_t) (GLib.get_real_time() / 1000000);
            Time today = Time.local(now);
            int year = today.year + 1900;
            int month = today.month + 1;

            add_value_item(typed, "today", _("Today"), "date:today",
                icon_or_fallback(date_icon), items);
            add_value_item(typed, "this-day", _("This day"), "date:this-day",
                icon_or_fallback(date_icon), items);
            add_value_item(typed, "this-month", _("This month"), "date:this-month",
                icon_or_fallback(date_icon), items);
            add_value_item(typed, "this-year", _("This year"), "date:this-year",
                icon_or_fallback(date_icon), items);
            add_value_item(typed, year.to_string(), year.to_string(),
                "date:" + year.to_string(), icon_or_fallback(date_icon), items);
            add_value_item(typed, "%d-%02d".printf(year, month),
                "%d-%02d".printf(year, month),
                "date:%d-%02d".printf(year, month), icon_or_fallback(date_icon), items);
        }

        private void add_type_items(string typed,
            Gee.ArrayList<SearchCompletionItem> items) {
            add_value_item(typed, "photo", _("Photos"), "type:photo",
                icon_or_fallback(type_icon), items);
            add_value_item(typed, "video", _("Videos"), "type:video",
                icon_or_fallback(video_icon), items);

            foreach (PhotoFileFormat format in PhotoFileFormat.get_supported()) {
                string token = search_format_token(format);
                add_value_item(typed, token, format_display_name(token),
                    "type:" + token, icon_or_fallback(type_icon), items);
            }
        }

        private void add_rating_items(string typed,
            Gee.ArrayList<SearchCompletionItem> items) {
            add_value_item(typed, "unrated", _("Unrated"), "rating:unrated",
                icon_or_fallback(unrated_icon), items);
            add_value_item(typed, "rejected", _("Rejected"), "rating:rejected",
                icon_or_fallback(rejected_icon), items);

            for (int rating = 1; rating <= 5; rating++) {
                add_value_item(typed, rating.to_string(),
                    ngettext("%d star", "%d stars", rating).printf(rating),
                    "rating:%d".printf(rating), icon_or_fallback(rating_icon), items);
            }

            add_value_item(typed, ">=3", _("3 or more stars"), "rating:>=3",
                icon_or_fallback(rating_icon), items);
        }

        private void add_value_item(string typed, string match_text, string label,
            string insertion, Gdk.Pixbuf icon, Gee.ArrayList<SearchCompletionItem> items) {
            if (items.size >= MAX_VALUE_SUGGESTIONS)
                return;

            if (typed != "" && !match_text.down().contains(typed)
                && !label.down().contains(typed))
                return;

            items.add(new SearchCompletionItem(icon, label, insertion));
        }

        private string[] get_people_names() {
            string[]? names = people_names;
            if (names == null) {
                Gee.ArrayList<string> list = new Gee.ArrayList<string>();
                foreach (PersonRow person in PersonTable.get_instance().get_all()) {
                    if (!is_string_empty(person.name))
                        list.add(person.name);
                }

                names = list.to_array();
                people_names = names;
            }

            return names;
        }

        private string[] get_tag_names() {
            string[]? names = tag_names;
            if (names == null) {
                Gee.ArrayList<string> list = new Gee.ArrayList<string>();
                foreach (string name in Tag.global.get_all_names())
                    list.add(name);

                list.sort((a, b) => utf8_cs_compare(a, b));
                names = list.to_array();
                tag_names = names;
            }

            return names;
        }

        private static string quote_value(string value) {
            if (value.contains(" ") || value.contains("\t")
                || value.contains("\"") || value.contains("'"))
                return "\"" + value.replace("\"", "") + "\"";

            return value;
        }

        private static string format_display_name(string token) {
            switch (token) {
                case "jpeg":
                    return "JPEG";

                case "jpegxl":
                    return "JPEG XL";

                case "webp":
                    return "WebP";

                case "tiff":
                    return "TIFF";

                case "heif":
                    return "HEIF";

                default:
                    return token.up();
            }
        }

        private bool on_match_selected(Gtk.TreeModel model, Gtk.TreeIter iter) {
            if (context == null)
                return false;

            string insertion;
            model.get(iter, 2, out insertion);
            if (insertion == "")
                return false;

            string raw = entry.get_text();
            if (context.start_byte > raw.length || context.end_byte > raw.length)
                return false;

            string prefix = raw.substring(0, context.start_byte);
            string suffix = raw.substring(context.end_byte);
            bool opens_values = insertion.has_suffix(":");
            string replacement = insertion;
            if (!opens_values && (suffix == "" || !suffix.has_prefix(" ")))
                replacement += " ";

            string updated = prefix + replacement + suffix;
            suppress_changed = true;
            entry.set_text(updated);
            entry.set_position((prefix + replacement).char_count());
            suppress_changed = false;
            entry.grab_focus();

            if (opens_values) {
                Timeout.add(50, () => {
                    update_completion();
                    return false;
                });
            }

            return true;
        }
    }

    // Text search box.
    protected class SearchBox : Gtk.ToolItem {
        public signal void focused();
        
        private TextActionEntry entry;
        private SearchCompletion completion;
        
        public SearchBox(TextAction action) {
            entry = new TextActionEntry(action);
            
            entry.primary_icon_stock = Resources.SEARCHBOX_FIND;
            entry.primary_icon_activatable = false;
            entry.secondary_icon_stock = Resources.SEARCHBOX_CLEAR;
            entry.secondary_icon_activatable = true;
            entry.width_chars = 25;
            entry.icon_release.connect(on_icon_release);
            entry.key_press_event.connect(on_escape_key);
            entry.focus_in_event.connect(on_focus_in);
            
            completion = new SearchCompletion(entry);
            entry.set_completion(completion);

            // Give the text entry some breathing room inside the toolbar.
            Gtk.Alignment alignment = new Gtk.Alignment(0, 0.5f, 1, 0);
            alignment.left_padding = 10;
            alignment.right_padding = 10;
            alignment.add(entry);
            add(alignment);
        }
        
        ~SearchBox() {
            entry.icon_release.disconnect(on_icon_release);
            entry.key_press_event.disconnect(on_escape_key);
            entry.focus_in_event.disconnect(on_focus_in);
        }
        
        public void set_completion_enabled(bool enabled) {
            completion.set_enabled(enabled);
        }

        private void on_icon_release(Gtk.EntryIconPosition pos, Gdk.Event event) {
            if (Gtk.EntryIconPosition.SECONDARY == pos)
                entry.get_text_action().clear();
        }
        
        private bool on_focus_in(Gdk.EventFocus event) {
            focused();
            
            return false;
        }
        
        public void get_focus() {
            entry.has_focus = true;
        }
        
        // Ticket #3124 - user should be able to clear 
        // the search textbox by typing 'Esc'. 
        private bool on_escape_key(Gdk.EventKey e) { 
            if(Gdk.keyval_name(e.keyval) == "Escape")
                entry.get_text_action().clear(); 
            
            // Continue processing this event, since the 
            // text entry functionality needs to see it too. 
            return false; 
        }
        
        public void set_bg_color(Gtk.StateType state, Gdk.Color? color) {
            entry.modify_bg(state, color);
        }
        
        public void set_search_tooltip(string? text) {
            entry.set_tooltip_text(text);
        }
    }
    
    // Star buttons for exact rating filters (1 star only, 2 stars only, etc.).
    private class RatingStarToolButton : Gtk.ToolItem {
        public signal void selected();
        
        private Gtk.Action action;
        private Gtk.ToggleButton button = new Gtk.ToggleButton();
        private int star_count;
        private bool updating = false;
        
        public RatingStarToolButton(Gtk.Action action, int star_count) {
            this.action = action;
            this.star_count = star_count;
            
            button.set_label(null);
            button.set_relief(Gtk.ReliefStyle.NONE);
            button.set_focus_on_click(false);
            button.set_tooltip_text(action.tooltip);
            
            int icon_size = (int) (FILTER_ICON_BASE_WIDTH * FILTER_ICON_STAR_SCALE);
            button.set_image(new Gtk.Image.from_pixbuf(
                Resources.load_icon(Resources.ICON_RATING_ONE, icon_size)));
            
            button.clicked.connect(on_clicked);
            add(button);
        }
        
        private void on_clicked() {
            // Setting button.active from set_highlighted() can emit "clicked" in
            // GTK2, so ignore those emissions and only react to real clicks.
            if (updating)
                return;
            
            ((Gtk.ToggleAction) action).set_active(true);
            selected();
        }
        
        public void set_highlighted(bool highlighted) {
            updating = true;
            button.active = highlighted;
            updating = false;
        }
    }
    
    // Text buttons for the all/rejected rating filters, with their original icons.
    private class RatingFilterToolButton : Gtk.ToggleToolButton {
        public RatingFilterToolButton(Gtk.Action action, RatingFilter filter) {
            set_related_action(action);
            
            string filename = Resources.ICON_FILTER_UNRATED_OR_BETTER;
            int icon_size = Resources.ICON_FILTER_UNRATED_OR_BETTER_FIXED_SIZE;
            
            switch (filter) {
                case RatingFilter.REJECTED_OR_HIGHER:
                    filename = Resources.ICON_FILTER_REJECTED_OR_BETTER;
                    icon_size = Resources.ICON_FILTER_REJECTED_OR_BETTER_FIXED_SIZE;
                break;
                
                case RatingFilter.REJECTED_ONLY:
                    filename = Resources.ICON_RATING_REJECTED;
                    icon_size = (int) (FILTER_ICON_BASE_WIDTH * FILTER_ICON_STAR_SCALE);
                break;
                
                case RatingFilter.UNRATED_OR_HIGHER:
                default:
                break;
            }
            
            set_icon_widget(new Gtk.Image.from_pixbuf(Resources.load_icon(filename, icon_size)));
            set_homogeneous(false);
        }
    }
    
    // Used to disable the toolbar.
    private class DisabledViewFilter : SearchViewFilter {
        public override bool predicate(DataView view) {
            return true;
        }
        
        public override uint get_criteria() {
            return SearchFilterCriteria.NONE;
        }
    }
    
    public Gtk.UIManager ui = new Gtk.UIManager();
    
    private SearchFilterActions actions;
    private SearchBox search_box;
    private Gtk.SizeGroup search_height_group;
    private Gee.ArrayList<Gtk.ToolItem> extra_items = new Gee.ArrayList<Gtk.ToolItem>();
    private Gtk.SeparatorToolItem? extra_separator = null;
    private Gtk.ToolItem? page_status_item = null;
    private SearchViewFilter? search_filter = null;
    private LabelToolItem label_rating;
    private ToggleActionToolButton toolbtn_photos;
    private ToggleActionToolButton toolbtn_videos;
    private ToggleActionToolButton toolbtn_raw;
    private ToggleActionToolButton toolbtn_flag;
    private RatingStarToolButton toolbtn_rating_one;
    private RatingStarToolButton toolbtn_rating_two;
    private RatingStarToolButton toolbtn_rating_three;
    private RatingStarToolButton toolbtn_rating_four;
    private RatingStarToolButton toolbtn_rating_five;
    private RatingFilterToolButton toolbtn_rating_all;
    private RatingFilterToolButton toolbtn_rating_all_rejected;
    private RatingFilterToolButton toolbtn_rating_rejected;
    private Gtk.SeparatorToolItem sepr_mediatype_flagged;
    private Gtk.SeparatorToolItem sepr_flagged_rating;
    private Gtk.SeparatorToolItem sepr_search_content;
    private Gtk.SeparatorToolItem sepr_content_media;
    private LabelToolItem content_status;
    private Gtk.ToolItem content_sensitivity_item;
    private Gtk.ComboBox content_sensitivity_combo;
    private Gtk.ToolItem search_scope_item;
    private Gtk.ComboBox search_scope_combo;
    private Gtk.ListStore search_scope_store;
    private Gtk.ToggleToolButton toolbtn_ocr_text;
    private bool require_ocr_text_filter = false;
    private bool updating_ocr_text_toggle = false;
    private Gee.ArrayList<SearchScope> search_scope_options =
        new Gee.ArrayList<SearchScope>();
    private bool rebuilding_search_scope = false;
    private bool scope_built = false;
    private bool scope_had_ocr = false;
    private bool scope_had_labels = false;
    private string? scope_fallback_notice = null;
    private ContentSearch.SearchService content_service;
    private uint content_debounce_id = 0;
    private uint content_serial = 0;
    private string? content_query = null;
    private bool content_searching = false;
    private bool content_failed = false;
    private Gee.ArrayList<int64?>? last_content_ids = null;
    
    public SearchFilterToolbar(SearchFilterActions actions) {
        this.actions = actions;
        search_box = new SearchBox(actions.text);
        content_service = ContentSearch.SearchService.get_instance();
        search_box.focused.connect(on_search_box_focused);
        
        set_name("search-filter-toolbar");
        set_icon_size(Gtk.IconSize.SMALL_TOOLBAR);
        
        File ui_file = Resources.get_ui("search_bar.ui");
        try {
            ui.add_ui_from_file(ui_file.get_path());
        } catch (Error err) {
            AppWindow.panic(_("Error loading UI file %s: %s").printf(
                ui_file.get_path(), err.message));
        }
        
        ui.insert_action_group(actions.get_action_group(), 0);
        
        // Ticket #3260 - Add a 'close' context menu to
        // the searchbar.
        // Prepare the close menu for use, but don't
        // display it yet; we'll connect it to secondary
        // click later on.
        ((Gtk.MenuItem) close_item).show();
        close_item.always_show_image = true;
        close_item.activate.connect(on_context_menu_close_chosen);
        close_menu.append(close_item);
       
        // Keep the text box first so the toolbar's overflow menu never hides it when the
        // window is narrow; filter buttons can move into the overflow menu instead.
        insert(search_box, -1);
        setup_search_scope_control();
        insert(search_scope_item, -1);
        rebuild_search_scope_control();
        
        toolbtn_ocr_text = new Gtk.ToggleToolButton();
        toolbtn_ocr_text.set_icon_name("insert-text");
        toolbtn_ocr_text.set_label(_("Has text"));
        toolbtn_ocr_text.set_tooltip_text(
            _("Show only photos that contain recognized text"));
        toolbtn_ocr_text.toggled.connect(on_ocr_text_toggled);
        toolbtn_ocr_text.visible = ocr_search_available();
        insert(toolbtn_ocr_text, -1);
        
        content_status = new LabelToolItem("");
        content_status.set_ellipsized();
        content_status.set_color(Config.get_instance().get_unselected_color());
        content_status.visible = false;
        insert(content_status, -1);
        
        sepr_search_content = new Gtk.SeparatorToolItem();
        sepr_search_content.set_no_show_all(true);
        insert(sepr_search_content, -1);
        setup_content_sensitivity_control();
        insert(content_sensitivity_item, -1);
        sepr_content_media = new Gtk.SeparatorToolItem();
        insert(sepr_content_media, -1);
        
        // Media type toggles
        toolbtn_photos = new ToggleActionToolButton(actions.photos); 
        toolbtn_videos = new ToggleActionToolButton(actions.videos);
        toolbtn_raw = new ToggleActionToolButton(actions.raw);
        
        // Keep the text box as tall as the filter buttons even on name-only
        // directory pages, where every button is hidden.  Otherwise the
        // toolbar collapses to the entry's natural height and looks shorter
        // than the one on the photo pages.  ignore_hidden=false makes the
        // hidden buttons still contribute their requisition.
        insert(toolbtn_photos, -1);
        search_height_group = new Gtk.SizeGroup(Gtk.SizeGroupMode.VERTICAL);
        search_height_group.set_ignore_hidden(false);
        search_height_group.add_widget(search_box);
        search_height_group.add_widget(toolbtn_photos);
        
        insert(toolbtn_videos, -1);
        // RAW photo filter disabled for now.
        // insert(toolbtn_raw, -1);
        
        // separator
        sepr_mediatype_flagged = new Gtk.SeparatorToolItem();
        insert(sepr_mediatype_flagged, -1);
        
        // Favorites toggle
        toolbtn_flag = new ToggleActionToolButton(actions.flagged);
        insert(toolbtn_flag, -1);
        
        // separator
        sepr_flagged_rating = new Gtk.SeparatorToolItem();
        insert(sepr_flagged_rating, -1);
        
        // Rating label, star-only filters, and all/rejected filters
        label_rating = new LabelToolItem(_("Rating:"));
        insert(label_rating, -1);
        
        toolbtn_rating_one = new RatingStarToolButton(
            actions.get_action("CommonDisplayOneOnly"), 1);
        toolbtn_rating_two = new RatingStarToolButton(
            actions.get_action("CommonDisplayTwoOnly"), 2);
        toolbtn_rating_three = new RatingStarToolButton(
            actions.get_action("CommonDisplayThreeOnly"), 3);
        toolbtn_rating_four = new RatingStarToolButton(
            actions.get_action("CommonDisplayFourOnly"), 4);
        toolbtn_rating_five = new RatingStarToolButton(
            actions.get_action("CommonDisplayFiveOnly"), 5);
        
        toolbtn_rating_one.selected.connect(on_star_selected);
        toolbtn_rating_two.selected.connect(on_star_selected);
        toolbtn_rating_three.selected.connect(on_star_selected);
        toolbtn_rating_four.selected.connect(on_star_selected);
        toolbtn_rating_five.selected.connect(on_star_selected);
        
        insert(toolbtn_rating_one, -1);
        insert(toolbtn_rating_two, -1);
        insert(toolbtn_rating_three, -1);
        insert(toolbtn_rating_four, -1);
        insert(toolbtn_rating_five, -1);
        
        toolbtn_rating_all = new RatingFilterToolButton(
            actions.get_action("CommonDisplayUnratedOrHigher"), RatingFilter.UNRATED_OR_HIGHER);
        toolbtn_rating_all_rejected = new RatingFilterToolButton(
            actions.get_action("CommonDisplayRejectedOrHigher"), RatingFilter.REJECTED_OR_HIGHER);
        toolbtn_rating_rejected = new RatingFilterToolButton(
            actions.get_action("CommonDisplayRejectedOnly"), RatingFilter.REJECTED_ONLY);
        
        insert(toolbtn_rating_all, -1);
        insert(toolbtn_rating_all_rejected, -1);
        insert(toolbtn_rating_rejected, -1);
        
        // Trailing spacer keeps the filters left-aligned.
        Gtk.SeparatorToolItem separator_align = new Gtk.SeparatorToolItem();
        separator_align.set_expand(true);
        separator_align.set_draw(false);
        insert(separator_align, -1);
        
        // Set background color of toolbar and update them when the configuration is updated
        recompute_style_cascade();       
        Config.get_instance().colors_changed.connect(on_colors_changed);
        Config.get_instance().string_changed.connect(on_config_string_changed);
        Config.get_instance().double_changed.connect(on_config_double_changed);
        on_colors_changed(); // Force color change on init.
        
        // hook up signals to actions to be notified when they change
        actions.flagged_toggled.connect(on_flagged_toggled);
        actions.photos_toggled.connect(on_photos_toggled);
        actions.videos_toggled.connect(on_videos_toggled);
        actions.raw_toggled.connect(on_raw_toggled);
        actions.rating_changed.connect(on_rating_changed);
        actions.text_changed.connect(on_search_text_changed);
        actions.criteria_changed.connect(on_criteria_changed);
        
        // Content search: the service owns model queries; the toolbar only
        // debounces text and applies the returned set to the active filter.
        content_service.results_ready.connect(on_content_results_ready);
        content_service.search_failed.connect(on_content_search_failed);
        Plugins.Notifier.get_instance().pluggable_activation.connect(
            on_content_plugin_activation);
        Analysis.LabelIndexer.get_instance().started.connect(on_content_index_started);
        Analysis.LabelIndexer.get_instance().progress.connect(on_content_index_progress);
        Analysis.LabelIndexer.get_instance().finished.connect(on_content_index_finished);
        Analysis.OcrIndexer.get_instance().changed.connect(on_ocr_index_changed);
        
        // #3260 part II Hook up close menu.
        popup_context_menu.connect(on_context_menu_requested);        
        
        // The toolbar is created before show_all(); refresh the optional scope
        // and status widgets now so they reflect the loaded plugins.
        update_content_status();
        Idle.add(() => {
            update_content_status();
            
            return false;
        });
    }
    
    ~SearchFilterToolbar() {
        Config.get_instance().colors_changed.disconnect(on_colors_changed);
        Config.get_instance().string_changed.disconnect(on_config_string_changed);
        Config.get_instance().double_changed.disconnect(on_config_double_changed);
        
        toolbtn_ocr_text.toggled.disconnect(on_ocr_text_toggled);
        
        search_box.focused.disconnect(on_search_box_focused);

        actions.flagged_toggled.disconnect(on_flagged_toggled);actions.photos_toggled.disconnect(on_photos_toggled);
        actions.videos_toggled.disconnect(on_videos_toggled);
        actions.raw_toggled.disconnect(on_raw_toggled);
        actions.rating_changed.disconnect(on_rating_changed);
        actions.text_changed.disconnect(on_search_text_changed);
        actions.criteria_changed.disconnect(on_criteria_changed);
        
        if (content_debounce_id != 0)
            Source.remove(content_debounce_id);
        content_service.results_ready.disconnect(on_content_results_ready);
        content_service.search_failed.disconnect(on_content_search_failed);
        Plugins.Notifier.get_instance().pluggable_activation.disconnect(
            on_content_plugin_activation);
        Analysis.LabelIndexer.get_instance().started.disconnect(on_content_index_started);
        Analysis.LabelIndexer.get_instance().progress.disconnect(on_content_index_progress);
        Analysis.LabelIndexer.get_instance().finished.disconnect(on_content_index_finished);
        Analysis.OcrIndexer.get_instance().changed.disconnect(on_ocr_index_changed);
        
        popup_context_menu.disconnect(on_context_menu_requested); 
    }
    
    private void on_colors_changed() {
        modify_bg(Gtk.StateType.NORMAL, Config.get_instance().get_bg_color());
        modify_base(Gtk.StateType.NORMAL, Config.get_instance().get_bg_color());
        search_box.set_bg_color(Gtk.StateType.NORMAL, Config.get_instance().get_bg_color());
        label_rating.set_color(Config.get_instance().get_unselected_color());
        content_status.set_color(Config.get_instance().get_unselected_color());
    }
    
    private void recompute_style_cascade() {
        string toolbar_style = """
            style "search-filter-toolbar-style"
            {
                GtkToolbar::shadow-type = GTK_SHADOW_IN
                
                color["search_background"] = "%s"
                
                bg[NORMAL] = @search_background
                bg[PRELIGHT] = shade(1.02, @search_background)
                bg[ACTIVE] = shade(0.85, @search_background)
                
                fg[NORMAL] = "#ccc"
                text[NORMAL] = "#ccc"
            }

            widget_class "*<SearchFilterToolbar>*" style "search-filter-toolbar-style"
        """.printf(Config.get_instance().get_bg_color().to_string());
        Gtk.rc_parse_string(toolbar_style);
    }
    
    private void on_config_string_changed(string path, string value) {
        if (path == Config.STRING_BG_COLOR) {
            recompute_style_cascade();
            this.reset_rc_styles();
        }
    }
    
    private void on_config_double_changed(string path, double value) {
        if (path != "/apps/shotbetter/analysis/ocr/min_confidence")
            return;
        
        DefaultSearchViewFilter? filter = get_default_search_filter();
        if (filter == null)
            return;
        
        filter.invalidate_ocr_cache();
        if (!filter.is_search_pending() && filter.has_search_filter())
            filter.refresh();
    }
    
    private void on_ocr_text_toggled() {
        if (updating_ocr_text_toggle)
            return;
        
        require_ocr_text_filter = toolbtn_ocr_text.active;
        DefaultSearchViewFilter? filter = get_default_search_filter();
        if (filter != null) {
            filter.set_require_ocr_text(require_ocr_text_filter);
            filter.refresh();
        }
    }
    
    public string? get_search_text() {
        return actions.text.value;
    }
    
    // Ticket #3260 part IV - display the context menu on secondary click
    private bool on_context_menu_requested(int x, int y, int button) { 
        close_menu.popup(null, null, null, button, Gtk.get_current_event_time()); 
        return false;
    }
    
    // Ticket #3260 part III - this runs whenever 'close'
    // is chosen in the context menu.
    private void on_context_menu_close_chosen() { 
        AppWindow aw = LibraryWindow.get_app();        
        
        // Try to obtain the action for toggling the searchbar.  If
        // it's null, then we're probably in direct edit mode, and 
        // shouldn't do anything anyway.
        Gtk.ToggleAction searchbar_toggle = aw.get_common_action("CommonDisplaySearchbar") as Gtk.ToggleAction;
        
        // Could we find the appropriate action?
        if(searchbar_toggle != null) {
            // Yes, hide the search bar.
            searchbar_toggle.set_active(false);
        }
    }
    
    private void on_flagged_toggled() {
        update();
    }
    
    private void on_videos_toggled() {
        update();
    }
    
    private void on_photos_toggled() {
        update();
    }
    
    private void on_raw_toggled() {
        update();
    }
    
    private void on_search_text_changed() {
        cancel_content_search_timeout();
        content_failed = false;
        scope_fallback_notice = null;
        content_service.cancel_query();
        
        SearchScope scope = get_effective_search_scope();
        bool wants_labels = content_search_applies()
            && scope_uses_labels(scope) && content_search_available();
        
        // Start the embedding index load as soon as the user commits to a
        // search so it overlaps the debounce and the text encoder.
        if (wants_labels)
            content_service.prepare();
        
        DefaultSearchViewFilter? filter = get_default_search_filter();
        string? normalized = ContentSearch.normalize_query(ContentSearch.content_search_text(actions.text.value));
        
        if (filter != null && wants_labels && normalized != null) {
            // Keep the previous result set on screen while the debounced content
            // query runs.  Applying the keyword-only predicate here would blank
            // the page and then relayout again when the content results land.
            content_searching = true;
            filter.set_search_pending(true);
            update();
            update_content_status();
            schedule_content_search();
            
            return;
        }
        
        // No label query for this scope: clear the content union and apply the
        // keyword/OCR filtering immediately.  Text in photos updates without a
        // pending state.
        content_searching = false;
        content_service.reset_query_state();
        content_query = null;
        last_content_ids = null;
        
        if (filter != null) {
            filter.set_search_pending(false);
            filter.clear_content_search_matches();
        }
        
        // Keyword matches are shown immediately; content matches are added when
        // the debounced model query finishes.
        update();
        update_content_status();
        refresh_current_page_content_sort();
    }
    
    private bool scope_uses_labels(SearchScope scope) {
        return scope == SearchScope.EVERYTHING
            || scope == SearchScope.VISUAL_LABELS
            || scope == SearchScope.TEXT_AND_LABELS;
    }
    
    private bool ocr_search_available() {
        return (Analysis.get_capabilities() & Spit.MediaAnalysis.Capabilities.OCR) != 0;
    }
    
    private static string scope_to_config(SearchScope scope) {
        switch (scope) {
            case SearchScope.TEXT_IN_PHOTOS:
                return "text";
            
            case SearchScope.VISUAL_LABELS:
                return "labels";
            
            case SearchScope.TEXT_AND_LABELS:
                return "text_and_labels";
            
            case SearchScope.EVERYTHING:
            default:
                return "everything";
        }
    }
    
    private static SearchScope scope_from_config(string? value) {
        if (value == "text")
            return SearchScope.TEXT_IN_PHOTOS;
        if (value == "labels")
            return SearchScope.VISUAL_LABELS;
        if (value == "text_and_labels")
            return SearchScope.TEXT_AND_LABELS;
        
        return SearchScope.EVERYTHING;
    }
    
    /**
     * Returns the requested scope, downgraded to Everything when a provider it
     * needs is not available.  A stale stored scope is persisted as Everything
     * so a later restart does not keep falling back.
     */
    private SearchScope get_effective_search_scope() {
        SearchScope scope = scope_from_config(Config.get_instance().get_search_scope());
        bool ocr = ocr_search_available();
        bool labels = content_search_available();
        SearchScope effective = scope;
        
        if (scope == SearchScope.TEXT_IN_PHOTOS && !ocr)
            effective = SearchScope.EVERYTHING;
        else if (scope == SearchScope.VISUAL_LABELS && !labels)
            effective = SearchScope.EVERYTHING;
        else if (scope == SearchScope.TEXT_AND_LABELS && !(ocr && labels))
            effective = SearchScope.EVERYTHING;
        
        if (effective != scope)
            Config.get_instance().set_search_scope(scope_to_config(effective));
        
        return effective;
    }
    
    private void setup_search_scope_control() {
        Gtk.HBox box = new Gtk.HBox(false, 4);
        Gtk.Label label = new Gtk.Label(_("Search:"));
        label.set_alignment(0, 0.5f);
        box.pack_start(label, false, false, 0);
        
        search_scope_combo = new Gtk.ComboBox();
        search_scope_store = new Gtk.ListStore(2, typeof(int), typeof(string));
        search_scope_combo.set_model(search_scope_store);
        Gtk.CellRendererText renderer = new Gtk.CellRendererText();
        search_scope_combo.pack_start(renderer, true);
        search_scope_combo.add_attribute(renderer, "text", 1);
        search_scope_combo.changed.connect(on_search_scope_changed);
        search_scope_combo.set_tooltip_text(
            _("Choose whether text searches look at photo text, visual labels or both"));
        box.pack_start(search_scope_combo, false, false, 0);
        
        search_scope_item = new Gtk.ToolItem();
        search_scope_item.add(box);
        set_search_scope_visible(false);
    }
    
    // Dynamic toolbar items must opt out of show_all while hidden, otherwise
    // the window's initial show_all() makes them visible again.
    private void set_search_scope_visible(bool visible) {
        if (search_scope_item == null)
            return;
        
        search_scope_item.set_no_show_all(!visible);
        search_scope_item.visible = visible;
    }
    
    private void set_search_content_separator_visible(bool visible) {
        if (sepr_search_content == null)
            return;
        
        sepr_search_content.set_no_show_all(!visible);
        sepr_search_content.visible = visible;
    }
    
    private void rebuild_search_scope_control() {
        if (search_scope_item == null)
            return;
        
        bool ocr = ocr_search_available();
        bool labels = content_search_available();
        scope_built = true;
        scope_had_ocr = ocr;
        scope_had_labels = labels;
        // The scope selector is tied to OCR; visual-label search still works
        // through the default Everything scope when no OCR provider is active.
        set_search_scope_visible(ocr
            && (actions.get_criteria() & SearchFilterCriteria.NAME) == 0);
        set_search_content_separator_visible(search_scope_item.visible);
        if (!search_scope_item.visible) {
            rebuilding_search_scope = true;
            search_scope_store.clear();
            search_scope_options.clear();
            rebuilding_search_scope = false;
            
            return;
        }
        
        rebuilding_search_scope = true;
        search_scope_store.clear();
        search_scope_options.clear();
        
        add_search_scope_option(_("Everything"), SearchScope.EVERYTHING);
        if (ocr)
            add_search_scope_option(_("Text in photos"), SearchScope.TEXT_IN_PHOTOS);
        if (labels)
            add_search_scope_option(_("Visual labels"), SearchScope.VISUAL_LABELS);
        if (ocr && labels)
            add_search_scope_option(_("Text + labels"), SearchScope.TEXT_AND_LABELS);
        
        SearchScope effective = get_effective_search_scope();
        int active = search_scope_options.index_of(effective);
        search_scope_combo.set_active(active >= 0 ? active : 0);
        rebuilding_search_scope = false;
    }
    
    private void add_search_scope_option(string label, SearchScope scope) {
        Gtk.TreeIter iter;
        search_scope_store.append(out iter);
        search_scope_store.set(iter, 0, (int) scope, 1, label, -1);
        search_scope_options.add(scope);
    }
    
    private void on_search_scope_changed() {
        if (rebuilding_search_scope)
            return;
        
        int active = search_scope_combo.get_active();
        if (active < 0 || active >= search_scope_options.size)
            return;
        
        SearchScope scope = search_scope_options[active];
        Config.get_instance().set_search_scope(scope_to_config(scope));
        
        // Treat a scope change like a new query: cancel stale label work and
        // reapply the predicate in one pass.
        on_search_text_changed();
    }
    
    private void setup_content_sensitivity_control() {
        Gtk.HBox box = new Gtk.HBox(false, 4);
        Gtk.Label label = new Gtk.Label(_("Sensitivity:"));
        label.set_alignment(0, 0.5f);
        box.pack_start(label, false, false, 0);
        
        content_sensitivity_combo = new Gtk.ComboBox.text();
        content_sensitivity_combo.append_text(_("Strict"));
        content_sensitivity_combo.append_text(_("Balanced"));
        content_sensitivity_combo.append_text(_("Broad"));
        content_sensitivity_combo.set_active((int) content_service.get_sensitivity());
        content_sensitivity_combo.changed.connect(on_content_sensitivity_changed);
        content_sensitivity_combo.set_tooltip_text(
            _("Content search sensitivity: Strict, Balanced or Broad"));
        box.pack_start(content_sensitivity_combo, false, false, 0);
        
        content_sensitivity_item = new Gtk.ToolItem();
        content_sensitivity_item.add(box);
        content_sensitivity_item.visible = false;
    }
    
    private void on_content_sensitivity_changed() {
        int active = content_sensitivity_combo.get_active();
        if (active < 0)
            return;
        
        content_service.set_sensitivity((ContentSearch.Sensitivity) active);
        update_content_status();
    }
    
    private DefaultSearchViewFilter? get_default_search_filter() {
        return search_filter as DefaultSearchViewFilter;
    }
    
    private bool content_search_available() {
        Spit.MediaAnalysis.Capabilities capabilities = Analysis.get_capabilities();
        
        return (capabilities & (Spit.MediaAnalysis.Capabilities.OBJECT_LABELS
            | Spit.MediaAnalysis.Capabilities.SCENE_LABELS)) != 0;
    }
    
    // True on photo pages.  Name-only directory pages must never start a label
    // query or an embedding-index load.
    private bool content_search_applies() {
        SearchFilterCriteria criteria = actions.get_criteria();
        
        return (criteria & SearchFilterCriteria.TEXT) != 0
            && (criteria & SearchFilterCriteria.NAME) == 0;
    }
    
    private void on_search_box_focused() {
        if (content_search_applies() && content_search_available())
            content_service.prepare();
    }
    
    private void cancel_content_search_timeout() {
        if (content_debounce_id != 0) {
            Source.remove(content_debounce_id);
            content_debounce_id = 0;
        }
    }
    
    private void schedule_content_search() {
        cancel_content_search_timeout();
        
        if (!content_search_available() || get_default_search_filter() == null)
            return;
        
        string? normalized = ContentSearch.normalize_query(ContentSearch.content_search_text(actions.text.value));
        if (normalized == null)
            return;
        
        content_debounce_id = Timeout.add(CONTENT_SEARCH_DEBOUNCE_MS, () => {
            content_debounce_id = 0;
            string? current = ContentSearch.normalize_query(ContentSearch.content_search_text(actions.text.value));
            if (current == null) {
                // The text became too short while the timeout was queued.
                content_searching = false;
                DefaultSearchViewFilter? filter = get_default_search_filter();
                if (filter != null) {
                    filter.set_search_pending(false);
                    filter.clear_content_search_matches();
                    filter.refresh();
                }
                update_content_status();
                
                return false;
            }
            
            content_searching = true;
            content_failed = false;
            update_content_status();
            content_serial = content_service.search(current);
            
            return false;
        });
    }
    
    private void on_content_results_ready(ContentSearch.SearchResponse response) {
        string? current = ContentSearch.normalize_query(ContentSearch.content_search_text(actions.text.value));
        if (current == null || response.query != current)
            return;
        if (response.serial < content_serial)
            return;
        if (!scope_uses_labels(get_effective_search_scope()))
            return;
        
        content_serial = response.serial;
        content_searching = false;
        content_failed = false;
        content_query = current;
        debug("Content search: %d result(s) for \"%s\"", response.results.size, current);
        
        Gee.ArrayList<int64?> ids = new Gee.ArrayList<int64?>();
        foreach (ContentSearch.SearchResult result in response.results)
            ids.add(result.photo_id);
        last_content_ids = ids;
        
        DefaultSearchViewFilter? filter = get_default_search_filter();
        if (filter != null) {
            filter.set_search_pending(false);
            filter.set_content_search_matches(ids, current);
            filter.refresh();
        }
        
        update_content_status();
        refresh_current_page_content_sort();
    }
    
    private void on_content_search_failed(uint serial, string query, string message) {
        string? current = ContentSearch.normalize_query(ContentSearch.content_search_text(actions.text.value));
        if (serial < content_serial || current == null || query != current)
            return;
        
        content_searching = false;
        content_failed = true;
        last_content_ids = null;
        DefaultSearchViewFilter? filter = get_default_search_filter();
        if (filter != null) {
            filter.set_search_pending(false);
            filter.clear_content_search_matches();
            filter.refresh();
        }
        
        update_content_status();
        refresh_current_page_content_sort();
    }
    
    private void on_content_plugin_activation(Spit.Pluggable pluggable, bool enabled) {
        SearchScope stored = scope_from_config(Config.get_instance().get_search_scope());
        SearchScope effective = get_effective_search_scope();
        if (stored != effective) {
            scope_fallback_notice = _("Search scope changed because a provider was disabled");
        }
        
        rebuild_search_scope_control();
        DefaultSearchViewFilter? current_filter = get_default_search_filter();
        if (current_filter != null)
            current_filter.invalidate_ocr_cache();
        
        if (!content_search_available()) {
            cancel_content_search_timeout();
            content_searching = false;
            content_failed = false;
            content_query = null;
            last_content_ids = null;
            content_service.reset_query_state();
            
            if (current_filter != null) {
                current_filter.set_search_pending(false);
                current_filter.clear_content_search_matches();
            }
        }
        
        if (current_filter != null)
            current_filter.refresh();
        
        refresh_current_page_content_sort();
        update_content_status();
    }
    
    private void on_ocr_index_changed() {
        DefaultSearchViewFilter? filter = get_default_search_filter();
        if (filter != null) {
            filter.invalidate_ocr_cache();
            if (!filter.is_search_pending() && filter.has_search_filter())
                filter.refresh();
        }
        
        update_content_status();
    }
    
    private void on_content_index_started(int total) {
        update_content_status();
    }
    
    private void on_content_index_progress(int completed, int total) {
        update_content_status();
    }
    
    private void on_content_index_finished(int total) {
        update_content_status();
    }
    
    private void update_content_status() {
        if (content_status == null)
            return;
        
        // Name-only directory pages (People, Albums, Events) never start a
        // content query, so none of the content controls may appear there.
        if ((actions.get_criteria() & SearchFilterCriteria.NAME) != 0) {
            set_search_scope_visible(false);
            content_sensitivity_item.visible = false;
            content_status.visible = false;
            toolbtn_ocr_text.visible = false;
            set_search_content_separator_visible(false);
            
            return;
        }
        
        bool ocr = ocr_search_available();
        bool labels = content_search_available();
        bool has_text = !is_string_empty(actions.text.value);
        DefaultSearchViewFilter? filter = get_default_search_filter();
        SearchScope scope = get_effective_search_scope();
        
        if (!scope_built || scope_had_ocr != ocr || scope_had_labels != labels)
            rebuild_search_scope_control();
        
        if (toolbtn_ocr_text != null)
            toolbtn_ocr_text.visible = ocr;
        
        if (filter == null || (!ocr && !labels)) {
            content_sensitivity_item.visible = false;
            content_status.visible = false;
            
            return;
        }
        
        content_sensitivity_item.visible = labels;
        if (labels)
            content_sensitivity_combo.set_active((int) content_service.get_sensitivity());
        
        if (!has_text) {
            if (scope_fallback_notice != null) {
                content_status.set_text(scope_fallback_notice);
                content_status.visible = true;
            } else {
                content_status.visible = false;
            }
            
            return;
        }
        
        if (content_failed) {
            content_status.set_text(_("Content search unavailable"));
            content_status.visible = true;
            
            return;
        }
        
        if (content_searching) {
            content_status.set_text(_("Searching photos..."));
            content_status.visible = true;
            
            return;
        }
        
        if (ocr && scope != SearchScope.VISUAL_LABELS) {
            Analysis.OcrIndexer indexer = Analysis.OcrIndexer.get_instance();
            if (indexer.is_active() && indexer.get_total() > 0) {
                content_status.set_text(_("Recognizing text: %d of %d photos").printf(
                    indexer.get_completed(), indexer.get_total()));
                content_status.visible = true;
                
                return;
            }
            
            int failed = indexer.get_failed_count();
            if (failed > 0) {
                content_status.set_text(_("OCR failed for %d photo(s)").printf(failed));
                content_status.visible = true;
                
                return;
            }
            
            string? engine_key = indexer.get_active_engine_key();
            if (engine_key != null
                && !OcrLineTable.get_instance().has_any(engine_key)) {
                content_status.set_text(_("No text index yet — scan the library"));
                content_status.visible = true;
                
                return;
            }
        }
        
        if (labels && scope != SearchScope.TEXT_IN_PHOTOS) {
            int total_photos = PhotoTable.get_instance().get_row_count();
            int analysed = PhotoEmbeddingTable.get_instance().count();
            if (total_photos > 0 && analysed < total_photos) {
                content_status.set_text(_("Content search: %d of %d photos analysed").printf(
                    analysed, total_photos));
                content_status.visible = true;
                
                return;
            }
        }
        
        content_status.visible = false;
    }
    
    private void refresh_current_page_content_sort() {
        Page? page = LibraryWindow.get_app().get_current_page();
        MediaPage? media_page = page as MediaPage;
        if (media_page != null)
            media_page.refresh_content_sort();
    }
    
    private void on_rating_changed() {
        update();
    }
    
    private void on_star_selected() {
        update_rating_stars((RatingFilter) actions.rating.current_value);
    }
    
    private void update_rating_stars(RatingFilter filter) {
        int star_count = 0;
        
        switch (filter) {
            case RatingFilter.ONE_ONLY:
            case RatingFilter.ONE_OR_HIGHER:
                star_count = 1;
            break;
            
            case RatingFilter.TWO_ONLY:
            case RatingFilter.TWO_OR_HIGHER:
                star_count = 2;
            break;
            
            case RatingFilter.THREE_ONLY:
            case RatingFilter.THREE_OR_HIGHER:
                star_count = 3;
            break;
            
            case RatingFilter.FOUR_ONLY:
            case RatingFilter.FOUR_OR_HIGHER:
                star_count = 4;
            break;
            
            case RatingFilter.FIVE_ONLY:
            case RatingFilter.FIVE_OR_HIGHER:
                star_count = 5;
            break;
            
            default:
                star_count = 0;
            break;
        }
        
        toolbtn_rating_one.set_highlighted(star_count >= 1);
        toolbtn_rating_two.set_highlighted(star_count >= 2);
        toolbtn_rating_three.set_highlighted(star_count >= 3);
        toolbtn_rating_four.set_highlighted(star_count >= 4);
        toolbtn_rating_five.set_highlighted(star_count >= 5);
    }
    
    // Ticket #3290, part II - listen for criteria change signals,
    // and show or hide widgets based on the criteria we just 
    // changed to.
    private void on_criteria_changed() {
        update();
    }
    
    public void set_view_filter(SearchViewFilter search_filter) {
        if (search_filter == this.search_filter)
            return;
        
        this.search_filter = search_filter;
        
        // Enable/disable toolbar features depending on what the filter offers
        actions.set_sensitive_for_search_criteria((SearchFilterCriteria) search_filter.get_criteria());
        
        // Keep the current content result union when switching between photo pages.
        DefaultSearchViewFilter? filter = get_default_search_filter();
        if (filter != null) {
            filter.set_require_ocr_text(require_ocr_text_filter);
            filter.set_search_pending(content_searching);
            if (last_content_ids != null && content_query != null
                && content_query == ContentSearch.normalize_query(ContentSearch.content_search_text(actions.text.value))) {
                filter.set_content_search_matches(last_content_ids, content_query);
            }
        }
        
        updating_ocr_text_toggle = true;
        toolbtn_ocr_text.active = require_ocr_text_filter;
        updating_ocr_text_toggle = false;
        
        update();
        update_content_status();
    }
    
    /**
     * Appends page-specific controls to the right of the text box.  People uses
     * this for its name filter, sort and scan actions; other pages pass null.
     */
    public void set_extra_items(Gee.Collection<Gtk.ToolItem>? items) {
        foreach (Gtk.ToolItem item in extra_items)
            remove(item);
        extra_items.clear();
        
        if (extra_separator != null) {
            remove(extra_separator);
            extra_separator = null;
        }
        
        if (items == null || items.size == 0)
            return;
        
        extra_separator = new Gtk.SeparatorToolItem();
        insert(extra_separator, 1);
        extra_separator.show();
        
        int position = 2;
        foreach (Gtk.ToolItem item in items) {
            insert(item, position++);
            extra_items.add(item);
        }
    }
    
    /**
     * Inserts the page's optional status item after the trailing spacer so it
     * sits at the right edge of the toolbar.  Passing null removes it.  The
     * page keeps ownership of the item, so switching pages can re-add the same
     * widget without destroying it.
     */
    public void set_page_status(Gtk.ToolItem? item) {
        if (page_status_item != null)
            remove(page_status_item);

        page_status_item = item;

        if (page_status_item == null)
            return;

        insert(page_status_item, -1);
        page_status_item.show_all();
    }

    public void unset_view_filter() {
        set_view_filter(new DisabledViewFilter());
    }
    
    // Forces an update of the search filter.
    public void update() {
        if (null == search_filter) {
            // Search bar isn't being shown, need to toggle it.
            LibraryWindow.get_app().show_search_bar(true);
        }
        
        assert(null != search_filter);
        
        search_filter.set_search_filter(actions.text.value);
        search_filter.flagged = actions.flagged.active;
        search_filter.show_media_video = actions.videos.active;
        search_filter.show_media_photos = actions.photos.active;
        search_filter.show_media_raw = actions.raw.active;
        
        RatingFilter filter = (RatingFilter) actions.rating.current_value;
        search_filter.set_rating_filter(filter);
        update_rating_stars(filter);
        search_filter.set_search_scope(get_effective_search_scope());
        
        // Ticket #3290, part III - check the current criteria
        // and show or hide widgets as needed.
        SearchFilterCriteria criteria = actions.get_criteria();
        bool name_only = (criteria & SearchFilterCriteria.NAME) != 0;
        bool allow_ratings = (criteria & SearchFilterCriteria.RATING) != 0;
        bool allow_flag = (criteria & SearchFilterCriteria.FLAG) != 0;
        bool allow_media = (criteria & SearchFilterCriteria.MEDIA) != 0;
        
        search_box.set_completion_enabled(!name_only);

        search_box.visible = ((criteria & (SearchFilterCriteria.TEXT
            | SearchFilterCriteria.NAME)) != 0);
        
        // Directory pages that only search names (People, Albums, Events) keep
        // the entry but hide every content-search and media control, including
        // the separators that would otherwise trail after it.
        if (name_only) {
            set_search_scope_visible(false);
            content_sensitivity_item.visible = false;
            content_status.visible = false;
            toolbtn_ocr_text.visible = false;
            set_search_content_separator_visible(false);
            sepr_content_media.visible = false;
        } else {
            // The content-scope selector and its separator only appear while
            // an OCR provider is enabled, even if visual labels are available.
            bool scope_visible = ocr_search_available();
            if (scope_visible && (!search_scope_item.visible
                || search_scope_options.size == 0)) {
                rebuild_search_scope_control();
            } else {
                set_search_scope_visible(scope_visible);
                set_search_content_separator_visible(scope_visible);
            }
            sepr_content_media.visible = true;
        }
        search_box.set_search_tooltip(name_only
            ? search_filter.get_search_tooltip()
            : _("Search text. Qualifiers: person:NAME, tag:TAG, date:2024, date:2024-06, date:2024-06-15, date:2020..2022, type:photo, type:video, type:jpeg, rating:3 or rating:>=3"));

        label_rating.visible = allow_ratings;
        toolbtn_rating_one.visible = allow_ratings;
        toolbtn_rating_two.visible = allow_ratings;
        toolbtn_rating_three.visible = allow_ratings;
        toolbtn_rating_four.visible = allow_ratings;
        toolbtn_rating_five.visible = allow_ratings;
        toolbtn_rating_all.visible = allow_ratings;
        toolbtn_rating_all_rejected.visible = allow_ratings;
        toolbtn_rating_rejected.visible = allow_ratings;
        
        toolbtn_flag.visible = allow_flag;
        
        toolbtn_photos.visible = allow_media;
        toolbtn_videos.visible = allow_media;
        // RAW photo filter disabled for now.
        // toolbtn_raw.visible = allow_media;

        // Ticket #3290, part IV - ensure that the separators
        // are shown and/or hidden as needed.
        sepr_mediatype_flagged.visible = (allow_media && allow_flag);
        sepr_flagged_rating.visible = ((allow_media || allow_flag) && allow_ratings);

        // Send update to view collection.  While a content query is pending the
        // last result set stays on screen and the page shows a searching message
        // instead of repainting with keyword-only matches.
        if (search_filter.is_search_pending()) {
            update_filter_message_for_current_page();
        } else {
            search_filter.refresh();
        }
    }
    
    private void update_filter_message_for_current_page() {
        Page? page = LibraryWindow.get_app().get_current_page();
        MediaPage? media_page = page as MediaPage;
        if (media_page != null)
            media_page.update_filter_message();
    }
    
    public void take_focus() {
        search_box.get_focus();
    }
}

