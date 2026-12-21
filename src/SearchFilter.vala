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

// Bitfield values used to specify which search bar features we want.
[Flags]
public enum SearchFilterCriteria {
    NONE = 0,
    RECURSIVE,
    TEXT,
    FLAG,
    MEDIA,
    RATING,
    // Camera/date token search from the search menu.
    TOKENS,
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
    private uint64 face_search_generation = 0;
    
    // Content-search matches for the current query.  These are a union with the
    // keyword predicates: a photo may match either source.
    private Gee.HashSet<int64?>? content_search_matches = null;
    private string? content_search_key = null;
    
    // Search scope selected by the toolbar.
    private SearchScope search_scope = SearchScope.EVERYTHING;

    // Structured camera/date tokens.  Text and these conditions are ANDed.
    private Gee.ArrayList<SearchCamera> camera_tokens = new Gee.ArrayList<SearchCamera>();
    private Gee.ArrayList<SearchDate> date_tokens = new Gee.ArrayList<SearchDate>();
    // Interval bounds for the date tokens, recomputed at most once a minute
    // instead of constructing GLib.DateTime objects for every photo.
    private Gee.ArrayList<SearchDateBounds> date_bounds =
        new Gee.ArrayList<SearchDateBounds>();
    private int date_bounds_day = -1;
    private int64 date_bounds_checked_at = 0;
    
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
            if (term.source == ContentSearch.SearchTermSource.ANY)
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

    public void set_camera_tokens(Gee.List<SearchCamera> tokens) {
        camera_tokens.clear();
        foreach (SearchCamera token in tokens)
            camera_tokens.add(token.copy());
    }

    public void set_date_tokens(Gee.List<SearchDate> tokens) {
        date_tokens.clear();
        foreach (SearchDate token in tokens)
            date_tokens.add(token.copy());
        date_bounds_day = -1;
        date_bounds_checked_at = 0;
    }

    private void ensure_date_bounds() {
        time_t now_seconds = time_t();
        int64 now_value = (int64) now_seconds;
        if (date_bounds_day >= 0 && now_value >= date_bounds_checked_at
            && now_value - date_bounds_checked_at < 60) {
            return;
        }

        GLib.DateTime now = new GLib.DateTime.now_local();
        int day_key = now.get_year() * 10000 + now.get_month() * 100 + now.get_day_of_month();
        date_bounds_checked_at = now_value;
        if (date_bounds_day == day_key)
            return;

        date_bounds_day = day_key;
        date_bounds.clear();
        int64 now_unix = now.to_unix();
        foreach (SearchDate token in date_tokens) {
            int64 start_unix, end_unix;
            SearchDateBounds bounds = new SearchDateBounds();
            bounds.valid = token.get_bounds(now_unix, out start_unix, out end_unix);
            bounds.start = start_unix;
            bounds.end = end_unix;
            date_bounds.add(bounds);
        }
    }

    public bool has_structured_filter() {
        return camera_tokens.size > 0 || date_tokens.size > 0;
    }

    /**
     * Camera tokens match a Photo by exact canonical camera key; photos without
     * camera metadata (and videos) do not match.  Date tokens use the stored
     * exposure time, never the display-only file-date fallback.  All clauses
     * must hold; several camera tokens are alternatives (OR) because a photo
     * has one camera.
     */
    protected bool matches_structured(MediaSource source) {
        if (camera_tokens.size > 0) {
            if (!(source is Photo))
                return false;

            Photo photo = (Photo) source;
            string? key = photo.get_camera_key();
            if (key == null)
                return false;

            bool camera_match = false;
            foreach (SearchCamera token in camera_tokens) {
                if (token.key == key) {
                    camera_match = true;
                    break;
                }
            }

            if (!camera_match)
                return false;
        }

        if (date_tokens.size > 0) {
            time_t timestamp = SearchDate.resolve_timestamp(
                source.get_exposure_time(), source.get_timestamp(),
                Config.get_instance().get_use_file_date_for_undated());
            if (timestamp <= 0)
                return false;

            ensure_date_bounds();
            int64 value = (int64) timestamp;
            foreach (SearchDateBounds bounds in date_bounds) {
                if (!bounds.valid || value < bounds.start || value >= bounds.end)
                    return false;
            }
        }

        return true;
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
            if (term.source == ContentSearch.SearchTermSource.LABEL)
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
        
        uint64 generation = PersonTable.get_instance().get_names_generation();
        if (face_search_word != word || face_search_matches == null
            || face_search_generation != generation) {
            face_search_word = word;
            face_search_generation = generation;
            face_search_matches = new Gee.HashSet<int64?>(Int64Keys.hash, Int64Keys.equal);
            foreach (int64 photo_id in PersonTable.get_instance().search_photos(word))
                face_search_matches.add(photo_id);
        }
        
        return face_search_matches != null
            && face_search_matches.contains(((Photo) source).get_photo_id().id);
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
        
        if ((SearchFilterCriteria.TOKENS & criteria) != 0
            && !matches_structured(source)) {
            return false;
        }

        if (require_ocr_text && !matches_ocr_text_filter(source))
            return false;
        
        if (((SearchFilterCriteria.TEXT & criteria) != 0) && has_search_filter()) {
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
                if (term.source != ContentSearch.SearchTermSource.OCR)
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
                if (term.source != ContentSearch.SearchTermSource.ANY)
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

private class SearchDateBounds : Object {
    public int64 start = 0;
    public int64 end = 0;
    public bool valid = false;
}

private class SearchCameraChoice : Object {
    public string key;
    public string label;
    public int count;

    public SearchCameraChoice(string key, string label, int count) {
        this.key = key;
        this.label = label;
        this.count = count;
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

        public void set_tooltip(string? text) {
            label.set_tooltip_text(text);
        }

        public void set_ellipsized() {
            label.set_ellipsize(Pango.EllipsizeMode.END);
            label.set_max_width_chars(26);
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
   
    // Text search box.
    protected class SearchBox : Gtk.ToolItem {
        public signal void focused();
        public signal void activated();
        
        private TextActionEntry entry;
        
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
            entry.activate.connect(on_entry_activate);
            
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
            entry.activate.disconnect(on_entry_activate);
        }
        
        private void on_icon_release(Gtk.EntryIconPosition pos, Gdk.Event event) {
            if (Gtk.EntryIconPosition.SECONDARY == pos)
                entry.get_text_action().clear();
        }
        
        private void on_entry_activate() {
            activated();
        }

        private bool on_focus_in(Gdk.EventFocus event) {
            focused();
            
            return false;
        }
        
        public void get_focus() {
            entry.has_focus = true;
        }
        
        // Ticket #3124 - user should be able to clear 
        // the search textbox by typing 'Esc'.  Consume the key so it only
        // clears typed text and does not reset separate toolbar filters.
        private bool on_escape_key(Gdk.EventKey e) { 
            if (Gdk.keyval_name(e.keyval) == "Escape") {
                entry.get_text_action().clear();
                return true;
            }
            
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
    private Gtk.ToolItem filter_item;
    private Gtk.ToggleButton filter_button;
    private Gee.ArrayList<SearchCamera> camera_tokens = new Gee.ArrayList<SearchCamera>();
    private Gee.ArrayList<SearchDate> date_tokens = new Gee.ArrayList<SearchDate>();
    private Gtk.Menu? open_filter_menu = null;
    private bool applying_query_state = false;
    private bool updating_filter_button = false;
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
    private Gtk.SeparatorToolItem sepr_filter_content;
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
    // Cached coverage summary, refreshed at scan boundaries rather than on
    // every progress signal.
    private Analysis.LabelIndexSummary? content_summary = null;
    private Gee.ArrayList<int64?>? last_content_ids = null;
    private bool updating_actions = false;
    
    public SearchFilterToolbar(SearchFilterActions actions) {
        this.actions = actions;
        search_box = new SearchBox(actions.text);
        content_service = ContentSearch.SearchService.get_instance();
        search_box.focused.connect(on_search_box_focused);
        search_box.activated.connect(on_search_box_activated);
        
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
        setup_filter_button();
        insert(filter_item, -1);
        sepr_filter_content = new Gtk.SeparatorToolItem();
        sepr_filter_content.set_no_show_all(true);
        insert(sepr_filter_content, -1);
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
        Config.get_instance().bool_changed.connect(on_config_bool_changed);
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
        CameraIndexer.get_instance().changed.connect(on_camera_index_changed);
        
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
        Config.get_instance().bool_changed.disconnect(on_config_bool_changed);
        
        toolbtn_ocr_text.toggled.disconnect(on_ocr_text_toggled);
        
        search_box.focused.disconnect(on_search_box_focused);
        search_box.activated.disconnect(on_search_box_activated);
        filter_button.toggled.disconnect(on_filter_button_toggled);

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
        CameraIndexer.get_instance().changed.disconnect(on_camera_index_changed);
        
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
        // Derive the foreground from the configured background so labels stay
        // readable with light themes (such as Bluecurve) and custom
        // backgrounds instead of using a fixed, grey-looking colour.
        string foreground = Config.get_instance().get_unselected_color().to_string();
        string toolbar_style = """
            style "search-filter-toolbar-style"
            {
                GtkToolbar::shadow-type = GTK_SHADOW_IN
                
                color["search_background"] = "%s"
                color["search_foreground"] = "%s"
                
                bg[NORMAL] = @search_background
                bg[PRELIGHT] = shade(1.02, @search_background)
                bg[ACTIVE] = shade(0.85, @search_background)
                
                fg[NORMAL] = @search_foreground
                fg[PRELIGHT] = @search_foreground
                fg[ACTIVE] = @search_foreground
                fg[SELECTED] = @search_foreground
                text[NORMAL] = @search_foreground
                text[PRELIGHT] = @search_foreground
                text[ACTIVE] = @search_foreground
                text[SELECTED] = @search_foreground
            }

            widget_class "*<SearchFilterToolbar>*" style "search-filter-toolbar-style"
        """.printf(Config.get_instance().get_bg_color().to_string(), foreground);
        Gtk.rc_parse_string(toolbar_style);
    }
    
    private void on_config_string_changed(string path, string value) {
        if (path == Config.STRING_BG_COLOR) {
            recompute_style_cascade();
            this.reset_rc_styles();
        }
    }

    private void on_config_bool_changed(string path, bool value) {
        if (path != Config.BOOL_USE_FILE_DATE_FOR_UNDATED || date_tokens.size == 0)
            return;

        DefaultSearchViewFilter? filter = get_default_search_filter();
        if (filter != null && !filter.is_search_pending())
            filter.refresh();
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
        commit_recent_search();
    }

    private void on_search_box_activated() {
        commit_recent_search();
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
        if (applying_query_state)
            return;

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
    
    private void set_tool_separator_visible(Gtk.SeparatorToolItem? separator,
        bool visible) {
        if (separator == null)
            return;
        
        separator.set_no_show_all(!visible);
        separator.visible = visible;
    }

    // Keeps single separators between the search/filter group, the optional
    // scope/text/sensitivity controls, and the media/rating filters.
    private void update_search_control_separators() {
        bool token_supported = (actions.get_criteria() & SearchFilterCriteria.TOKENS) != 0;
        bool has_scope = search_scope_item != null && search_scope_item.visible;
        bool has_text_toggle = toolbtn_ocr_text != null && toolbtn_ocr_text.visible;
        bool has_status = content_status != null && content_status.visible;
        bool has_sensitivity = content_sensitivity_item != null
            && content_sensitivity_item.visible;
        bool has_search_options = has_scope || has_text_toggle || has_status
            || has_sensitivity;

        set_tool_separator_visible(sepr_filter_content,
            token_supported && has_search_options);
        set_tool_separator_visible(sepr_search_content,
            has_sensitivity && (has_scope || has_text_toggle || has_status));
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
        update_search_control_separators();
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

    // ---------------------------------------------------------------------
    // Camera/date filters and recent searches

    private void setup_filter_button() {
        filter_button = new Gtk.ToggleButton();
        filter_button.set_relief(Gtk.ReliefStyle.NONE);
        filter_button.set_focus_on_click(false);
        filter_button.set_can_focus(true);
        filter_button.set_size_request(28, 28);
        filter_button.add(create_filter_icon());
        filter_button.set_tooltip_text(_("Search filters"));
        filter_button.show_all();
        filter_button.toggled.connect(on_filter_button_toggled);

        // A plain ToggleButton centres its image and sits centred in the
        // toolbar via the alignment; Gtk.ToggleToolButton keeps the icon in
        // the top icon row used by labelled toolbar buttons.
        Gtk.Alignment alignment = new Gtk.Alignment(0.0f, 0.5f, 0.0f, 0.0f);
        alignment.add(filter_button);
        filter_item = new Gtk.ToolItem();
        filter_item.add(alignment);
        filter_item.set_no_show_all(true);
        filter_item.visible = false;
    }

    // Prefer the desktop's themed filter icon.  Some GTK2 icon themes do not
    // provide view-filter, so fall back to the app's matching funnel asset.
    private static Gtk.Widget create_filter_icon() {
        Gtk.IconTheme? theme = Gtk.IconTheme.get_default();
        if (theme != null && theme.has_icon("view-filter"))
            return new Gtk.Image.from_icon_name("view-filter", Gtk.IconSize.SMALL_TOOLBAR);

        Gdk.Pixbuf? pixbuf = Resources.load_icon(Resources.ICON_FILTER_SEARCH, 0);
        if (pixbuf != null)
            return new Gtk.Image.from_pixbuf(pixbuf);

        return new Gtk.Image.from_stock(Gtk.Stock.FIND, Gtk.IconSize.SMALL_TOOLBAR);
    }

    private void set_filter_button_visible(bool visible) {
        filter_item.set_no_show_all(!visible);
        filter_item.visible = visible;
    }

    private bool has_active_token_filters() {
        return camera_tokens.size > 0 || date_tokens.size > 0;
    }

    private string describe_active_filters() {
        string[] parts = new string[0];
        foreach (SearchCamera camera in camera_tokens)
            parts += camera.label;
        foreach (SearchDate date in date_tokens)
            parts += date.get_label();

        return string.joinv(", ", parts);
    }

    private void update_filter_button() {
        bool active = has_active_token_filters();
        updating_filter_button = true;
        filter_button.active = active;
        updating_filter_button = false;

        filter_button.set_tooltip_text(active
            ? _("Filters: %s").printf(describe_active_filters())
            : _("Search filters"));
    }

    private void on_filter_button_toggled() {
        if (updating_filter_button)
            return;

        // The button shows whether filters are active, not whether its menu is
        // open.  Undo the click's temporary toggle before showing the menu.
        updating_filter_button = true;
        filter_button.active = has_active_token_filters();
        updating_filter_button = false;
        show_filter_menu();
    }

    private SearchQuerySnapshot create_query_snapshot() {
        SearchQuerySnapshot snapshot = new SearchQuerySnapshot();
        snapshot.text = actions.text.value;
        snapshot.scope = scope_to_config(get_effective_search_scope());
        snapshot.has_ocr_text = require_ocr_text_filter;
        foreach (SearchCamera camera in camera_tokens)
            snapshot.cameras.add(camera.copy());
        foreach (SearchDate date in date_tokens)
            snapshot.dates.add(date.copy());

        return snapshot;
    }

    private void commit_recent_search() {
        if (applying_query_state)
            return;

        SearchQuerySnapshot snapshot = create_query_snapshot();
        if (!snapshot.is_empty())
            RecentSearchStore.get_instance().record(snapshot);
    }

    private void apply_token_change() {
        update();
    }

    private bool is_camera_active(string key) {
        foreach (SearchCamera camera in camera_tokens) {
            if (camera.key == key)
                return true;
        }

        return false;
    }

    private bool is_date_active(string key) {
        foreach (SearchDate date in date_tokens) {
            if (date.get_key() == key)
                return true;
        }

        return false;
    }

    private bool add_camera_token(SearchCamera camera) {
        foreach (SearchCamera existing in camera_tokens) {
            if (existing.key == camera.key)
                return false;
        }

        camera_tokens.add(camera.copy());
        apply_token_change();
        return true;
    }

    private bool remove_camera_token(string key) {
        for (int i = camera_tokens.size - 1; i >= 0; i--) {
            if (camera_tokens[i].key == key) {
                camera_tokens.remove_at(i);
                apply_token_change();
                return true;
            }
        }

        return false;
    }

    private bool add_date_token(SearchDate date) {
        string key = date.get_key();
        foreach (SearchDate existing in date_tokens) {
            if (existing.get_key() == key)
                return false;
        }

        date_tokens.add(date.copy());
        apply_token_change();
        return true;
    }

    private bool remove_date_token(string key) {
        for (int i = date_tokens.size - 1; i >= 0; i--) {
            if (date_tokens[i].get_key() == key) {
                date_tokens.remove_at(i);
                apply_token_change();
                return true;
            }
        }

        return false;
    }

    private void clear_token_filters() {
        if (!has_active_token_filters())
            return;

        camera_tokens.clear();
        date_tokens.clear();
        apply_token_change();
    }

    private void on_camera_index_changed() {
        DefaultSearchViewFilter? filter = get_default_search_filter();
        if (filter == null || camera_tokens.size == 0)
            return;

        // A content query pending keeps its previous result set until it
        // completes; the structured predicate is re-evaluated then.
        if (!filter.is_search_pending())
            filter.refresh();
    }

    private void refocus_search_box() {
        Idle.add(() => {
            LibraryWindow? window = LibraryWindow.get_app() as LibraryWindow;
            if (window != null && window.get_current_page() is MediaPage)
                search_box.get_focus();

            return false;
        });
    }

    private void apply_recent_search(SearchQuerySnapshot source) {
        SearchQuerySnapshot snapshot = source.copy();

        applying_query_state = true;
        Config.get_instance().set_search_scope(snapshot.scope);
        actions.text.set_text(snapshot.text != null && snapshot.text.strip() != ""
            ? snapshot.text : null);

        bool apply_has_text = snapshot.has_ocr_text && ocr_search_available();
        require_ocr_text_filter = apply_has_text;
        updating_ocr_text_toggle = true;
        toolbtn_ocr_text.active = apply_has_text;
        updating_ocr_text_toggle = false;

        camera_tokens.clear();
        foreach (SearchCamera camera in snapshot.cameras)
            camera_tokens.add(camera.copy());
        date_tokens.clear();
        foreach (SearchDate date in snapshot.dates)
            date_tokens.add(date.copy());

        rebuild_search_scope_control();
        applying_query_state = false;

        on_search_text_changed();
        RecentSearchStore.get_instance().record(snapshot);
        refocus_search_box();
    }

    private static Gtk.MenuItem create_menu_label_item(string text, bool sensitive = true) {
        Gtk.MenuItem item = new Gtk.MenuItem.with_label(text);
        item.set_sensitive(sensitive);
        return item;
    }

    private Gee.ArrayList<SearchCameraChoice> get_camera_choices() {
        Gee.HashMap<string, SearchCameraChoice> by_key =
            new Gee.HashMap<string, SearchCameraChoice>();
        Gee.ArrayList<SearchCameraChoice> choices =
            new Gee.ArrayList<SearchCameraChoice>();

        Page? page = LibraryWindow.get_app().get_current_page();
        MediaPage? media_page = page as MediaPage;
        if (media_page == null)
            return choices;

        Gee.Collection<DataSource> sources = media_page.get_view().get_sources();
        foreach (DataSource source in sources) {
            if (!(source is Photo))
                continue;

            Photo photo = (Photo) source;
            string? key = photo.get_camera_key();
            if (key == null)
                continue;

            SearchCameraChoice? choice = by_key.get(key);
            if (choice != null) {
                choice.count++;
            } else {
                string? label = photo.get_camera_label();
                if (label == null)
                    label = key;

                choice = new SearchCameraChoice(key, label, 1);
                by_key.set(key, choice);
                choices.add(choice);
            }
        }

        choices.sort(compare_camera_choices);

        return choices;
    }

#if GEE_0_8
    private static int compare_camera_choices(SearchCameraChoice a, SearchCameraChoice b) {
#else
    private static int compare_camera_choices(void *a, void *b) {
        SearchCameraChoice left = (SearchCameraChoice) a;
        SearchCameraChoice right = (SearchCameraChoice) b;
#endif
#if GEE_0_8
        SearchCameraChoice left = a;
        SearchCameraChoice right = b;
#endif
        int by_label = left.label.casefold().collate(right.label.casefold());
        return by_label != 0 ? by_label : strcmp(left.key, right.key);
    }

    private Gtk.Menu build_camera_submenu() {
        Gtk.Menu submenu = new Gtk.Menu();
        Gee.ArrayList<SearchCameraChoice> choices = get_camera_choices();
        Gee.HashSet<string> listed = new Gee.HashSet<string>();
        int item_count = 0;

        foreach (SearchCameraChoice choice in choices) {
            listed.add(choice.key);
            Gtk.CheckMenuItem item = new Gtk.CheckMenuItem.with_label(
                "%s (%d)".printf(choice.label, choice.count));
            item.set_active(is_camera_active(choice.key));
            SearchCamera camera = new SearchCamera(choice.key, choice.label);
            item.toggled.connect(() => {
                bool changed = item.active ? add_camera_token(camera)
                    : remove_camera_token(camera.key);
                if (changed)
                    commit_recent_search();
            });
            submenu.append(item);
            item_count++;
        }

        // A filter carried over from another page (or a camera that has since
        // disappeared) must still be visible and removable here.
        foreach (SearchCamera camera in camera_tokens) {
            if (listed.contains(camera.key))
                continue;

            SearchCamera captured = camera.copy();
            Gtk.CheckMenuItem item = new Gtk.CheckMenuItem.with_label(
                _("%s (not in this view)").printf(captured.label));
            item.set_active(true);
            item.toggled.connect(() => {
                bool changed = item.active ? add_camera_token(captured)
                    : remove_camera_token(captured.key);
                if (changed)
                    commit_recent_search();
            });
            submenu.append(item);
            item_count++;
        }

        CameraIndexer indexer = CameraIndexer.get_instance();
        if (indexer.is_running()) {
            if (item_count > 0)
                submenu.append(new Gtk.SeparatorMenuItem());
            submenu.append(create_menu_label_item(
                ngettext("Indexing camera metadata… %d photo left",
                    "Indexing camera metadata… %d photos left", indexer.get_remaining()).printf(
                    indexer.get_remaining()), false));
        } else if (item_count == 0) {
            submenu.append(create_menu_label_item(
                _("No camera information in this view"), false));
        }

        submenu.show_all();
        return submenu;
    }

    private Gtk.Menu build_date_submenu() {
        Gtk.Menu submenu = new Gtk.Menu();
        SearchDate[] presets = {
            SearchDate.today(),
            SearchDate.yesterday(),
            SearchDate.last_days(7),
            SearchDate.last_days(30),
            SearchDate.this_month(),
            SearchDate.this_year()
        };
        Gee.HashSet<string> preset_keys = new Gee.HashSet<string>();

        foreach (SearchDate preset in presets) {
            string key = preset.get_key();
            preset_keys.add(key);
            Gtk.CheckMenuItem item = new Gtk.CheckMenuItem.with_label(preset.get_label());
            item.set_active(is_date_active(key));
            SearchDate captured = preset;
            item.toggled.connect(() => {
                bool changed = item.active ? add_date_token(captured)
                    : remove_date_token(key);
                if (changed)
                    commit_recent_search();
            });
            submenu.append(item);
        }

        bool custom_separator_added = false;
        foreach (SearchDate date in date_tokens) {
            string key = date.get_key();
            if (preset_keys.contains(key))
                continue;

            if (!custom_separator_added) {
                submenu.append(new Gtk.SeparatorMenuItem());
                custom_separator_added = true;
            }

            SearchDate captured = date.copy();
            Gtk.CheckMenuItem item = new Gtk.CheckMenuItem.with_label(captured.get_label());
            item.set_active(true);
            item.toggled.connect(() => {
                bool changed = item.active ? add_date_token(captured)
                    : remove_date_token(key);
                if (changed)
                    commit_recent_search();
            });
            submenu.append(item);
        }

        submenu.append(new Gtk.SeparatorMenuItem());
        Gtk.MenuItem choose_item = create_menu_label_item(_("Choose Date…"));
        choose_item.activate.connect(() => {
            Idle.add(() => {
                SearchDate? picked = SearchDateDialog.run_dialog(LibraryWindow.get_app());
                if (picked != null) {
                    if (add_date_token(picked))
                        commit_recent_search();
                }
                refocus_search_box();

                return false;
            });
        });
        submenu.append(choose_item);
        submenu.show_all();

        return submenu;
    }

    private Gtk.Menu build_filter_menu() {
        Gtk.Menu menu = new Gtk.Menu();
        RecentSearchStore store = RecentSearchStore.get_instance();
        Gee.ArrayList<SearchQuerySnapshot> entries = store.get_entries();

        for (int i = 0; i < entries.size; i++) {
            SearchQuerySnapshot entry = entries[i];
            Gtk.MenuItem item = new Gtk.MenuItem.with_label(entry.get_summary());
            SearchQuerySnapshot captured = entry.copy();
            item.activate.connect(() => apply_recent_search(captured));
            menu.append(item);
        }

        if (entries.size > 0) {
            Gtk.MenuItem clear_recents = new Gtk.MenuItem.with_label(
                _("Clear Recent Searches"));
            clear_recents.activate.connect(() => store.clear());
            menu.append(clear_recents);
            menu.append(new Gtk.SeparatorMenuItem());
        }

        Gtk.MenuItem camera_item = new Gtk.MenuItem.with_label(_("Camera"));
        camera_item.set_submenu(build_camera_submenu());
        menu.append(camera_item);

        Gtk.MenuItem date_item = new Gtk.MenuItem.with_label(_("Date"));
        date_item.set_submenu(build_date_submenu());
        menu.append(date_item);

        menu.append(new Gtk.SeparatorMenuItem());

        Gtk.MenuItem clear_filters = new Gtk.MenuItem.with_label(_("Clear Filters"));
        clear_filters.set_sensitive(has_active_token_filters());
        clear_filters.activate.connect(clear_token_filters);
        menu.append(clear_filters);

        menu.show_all();
        return menu;
    }

    private void position_filter_menu(Gtk.Menu menu, ref int x, ref int y,
        out bool push_in) {
        push_in = false;
        Gtk.Widget top = filter_button.get_toplevel() as Gtk.Widget;
        if (top == null)
            return;

        Gdk.Window? window = top.get_window();
        if (window == null)
            return;

        int origin_x, origin_y;
        window.get_origin(out origin_x, out origin_y);
        int button_x, button_y;
        filter_button.translate_coordinates(top, 0, 0, out button_x, out button_y);
        Gtk.Allocation allocation;
        filter_button.get_allocation(out allocation);
        x = origin_x + button_x;
        y = origin_y + button_y + allocation.height + 2;
    }

    private void show_filter_menu() {
        if (open_filter_menu != null) {
            Gtk.Menu old_menu = open_filter_menu;
            open_filter_menu = null;
            old_menu.popdown();
        }

        // Lazy, like the map's location scan: only pay for the metadata pass
        // once the user actually opens the camera chooser.
        CameraIndexer.get_instance().start();

        Gtk.Menu menu = build_filter_menu();
        open_filter_menu = menu;
        menu.attach_to_widget(filter_button, null);
        menu.deactivate.connect(() => {
            if (open_filter_menu == menu) {
                open_filter_menu = null;
                menu.detach();
            }
        });
        menu.popup(null, null, position_filter_menu, 0, Gtk.get_current_event_time());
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
        debug("Content search: %d result(s)", response.results.size);
        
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

        if (!ocr_search_available() && require_ocr_text_filter) {
            require_ocr_text_filter = false;
            updating_ocr_text_toggle = true;
            toolbtn_ocr_text.active = false;
            updating_ocr_text_toggle = false;
            if (current_filter != null)
                current_filter.set_require_ocr_text(false);
        }
        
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
        content_summary = null;
        update_content_status();
    }
    
    private void on_ocr_index_changed() {
        DefaultSearchViewFilter? filter = get_default_search_filter();
        if (filter != null) {
            filter.invalidate_ocr_cache();
            if (!filter.is_search_pending()
                && (filter.has_search_filter() || filter.has_structured_filter()
                    || require_ocr_text_filter)) {
                filter.refresh();
            }
        }
        
        update_content_status();
    }
    
    private void on_content_index_started(int total) {
        content_summary = Analysis.LabelIndexer.get_instance().get_index_summary();
        update_content_status();
    }

    private void on_content_index_progress(int completed, int total) {
        // Uses the cached summary; no catalogue query per photo.
        update_content_status();
    }

    private void on_content_index_finished(int total) {
        content_summary = Analysis.LabelIndexer.get_instance().get_index_summary();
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
            update_search_control_separators();
            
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
            update_search_control_separators();
            
            return;
        }
        
        content_sensitivity_item.visible = labels;
        if (labels)
            content_sensitivity_combo.set_active((int) content_service.get_sensitivity());

        content_status.set_tooltip(null);
        
        if (!has_text) {
            if (scope_fallback_notice != null) {
                content_status.set_text(scope_fallback_notice);
                content_status.visible = true;
                update_search_control_separators();
            } else {
                content_status.visible = false;
                update_search_control_separators();
            }
            
            return;
        }
        
        if (content_failed) {
            content_status.set_text(_("Content search unavailable"));
            content_status.visible = true;
            update_search_control_separators();
            
            return;
        }
        
        if (content_searching) {
            content_status.set_text(_("Searching photos..."));
            content_status.visible = true;
            update_search_control_separators();
            
            return;
        }
        
        if (ocr && scope != SearchScope.VISUAL_LABELS) {
            Analysis.OcrIndexer indexer = Analysis.OcrIndexer.get_instance();
            if (indexer.is_active() && indexer.get_total() > 0) {
                content_status.set_text(_("Recognizing text: %d of %d photos").printf(
                    indexer.get_completed(), indexer.get_total()));
                content_status.visible = true;
                update_search_control_separators();
                
                return;
            }
            
            int failed = indexer.get_failed_count();
            if (failed > 0) {
                content_status.set_text(ngettext("OCR failed for %d photo",
                    "OCR failed for %d photos", failed).printf(failed));
                content_status.visible = true;
                update_search_control_separators();
                
                return;
            }
            
            string? engine_key = indexer.get_active_engine_key();
            if (engine_key != null
                && !OcrLineTable.get_instance().has_any(engine_key)) {
                content_status.set_text(_("No text index yet — scan the library"));
                content_status.visible = true;
                update_search_control_separators();
                
                return;
            }
        }
        
        if (labels && scope != SearchScope.TEXT_IN_PHOTOS) {
            Analysis.LabelIndexer indexer = Analysis.LabelIndexer.get_instance();
            if (indexer.is_active() && indexer.get_total() > 0) {
                content_status.set_text(_("Analysing %d of %d...").printf(
                    indexer.get_completed(), indexer.get_total()));
                content_status.set_tooltip(_("Analysing photos for content search: %d of %d").printf(
                    indexer.get_completed(), indexer.get_total()));
                content_status.visible = true;
                update_search_control_separators();

                return;
            }

            if (content_summary == null)
                content_summary = indexer.get_index_summary();

            if (content_summary.eligible > 0 && content_summary.unattempted > 0) {
                content_status.set_text(ngettext("%d photo not analysed",
                    "%d photos not analysed", content_summary.unattempted).printf(
                        content_summary.unattempted));
                content_status.set_tooltip(
                    _("Content search: %d of %d photos analysed").printf(
                        content_summary.analysed, content_summary.eligible)
                    + "\n" + _("Run Scan Existing Library in Preferences → Plugins → Label Analysis to analyse the rest."));
                content_status.visible = true;
                update_search_control_separators();

                return;
            }
        }
        
        content_status.visible = false;
        update_search_control_separators();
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
        
        // Transfer shared search state to the new filter before changing the
        // action criteria; criteria_changed refreshes the filter immediately.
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
        
        // Enable/disable toolbar features depending on what the filter offers
        actions.set_sensitive_for_search_criteria((SearchFilterCriteria) search_filter.get_criteria());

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
    
    /**
     * Clears photo-browser filters and selects every rating, including
     * rejected photos.  Used when opening a person page from the People
     * overview so the gallery matches the tile's available-photo count instead
     * of inheriting the default "Unrated or Higher" rating filter or a name
     * search from the directory.
     */
    public void reset_filters() {
        updating_actions = true;
        cancel_content_search_timeout();
        content_service.cancel_query();
        content_service.reset_query_state();
        content_serial++;
        content_searching = false;
        content_failed = false;
        content_query = null;
        last_content_ids = null;
        scope_fallback_notice = null;
        require_ocr_text_filter = false;

        updating_ocr_text_toggle = true;
        toolbtn_ocr_text.active = false;
        updating_ocr_text_toggle = false;

        actions.flagged.active = false;
        actions.photos.active = false;
        actions.videos.active = false;
        actions.raw.active = false;
        actions.rating.current_value = RatingFilter.UNRATED_OR_HIGHER;
        actions.text.set_text(null);
        camera_tokens.clear();
        date_tokens.clear();
        updating_actions = false;

        DefaultSearchViewFilter? filter = get_default_search_filter();
        if (filter != null) {
            filter.set_require_ocr_text(false);
            filter.set_search_pending(false);
            filter.clear_content_search_matches();
        }

        update_content_status();
        if (search_filter != null)
            update_from_actions();
    }

    public void reset_to_all_photos() {
        updating_actions = true;
        cancel_content_search_timeout();
        content_service.cancel_query();
        content_service.reset_query_state();
        content_serial++;
        content_searching = false;
        content_failed = false;
        content_query = null;
        last_content_ids = null;
        scope_fallback_notice = null;
        require_ocr_text_filter = false;

        updating_ocr_text_toggle = true;
        toolbtn_ocr_text.active = false;
        updating_ocr_text_toggle = false;

        actions.flagged.active = false;
        actions.photos.active = false;
        actions.videos.active = false;
        actions.raw.active = false;
        actions.rating.current_value = RatingFilter.REJECTED_OR_HIGHER;
        actions.text.set_text(null);
        camera_tokens.clear();
        date_tokens.clear();
        updating_actions = false;

        DefaultSearchViewFilter? filter = get_default_search_filter();
        if (filter != null) {
            filter.set_require_ocr_text(false);
            filter.set_search_pending(false);
            filter.clear_content_search_matches();
        }

        update_content_status();
        if (search_filter != null)
            update_from_actions();
    }

    // Forces an update of the search filter.
    public void update() {
        if (updating_actions)
            return;

        update_from_actions();
    }

    private void update_from_actions() {
        if (null == search_filter) {
            // Search bar isn't being shown, need to toggle it.
            LibraryWindow.get_app().show_search_bar(true);
        }
        
        assert(null != search_filter);
        
        search_filter.set_search_filter(actions.text.value);
        search_filter.set_require_ocr_text(require_ocr_text_filter);
        search_filter.flagged = actions.flagged.active;
        search_filter.show_media_video = actions.videos.active;
        search_filter.show_media_photos = actions.photos.active;
        search_filter.show_media_raw = actions.raw.active;
        
        RatingFilter filter = (RatingFilter) actions.rating.current_value;
        search_filter.set_rating_filter(filter);
        update_rating_stars(filter);
        search_filter.set_search_scope(get_effective_search_scope());
        search_filter.set_camera_tokens(camera_tokens);
        search_filter.set_date_tokens(date_tokens);
        
        // Ticket #3290, part III - check the current criteria
        // and show or hide widgets as needed.
        SearchFilterCriteria criteria = actions.get_criteria();
        bool name_only = (criteria & SearchFilterCriteria.NAME) != 0;
        bool allow_ratings = (criteria & SearchFilterCriteria.RATING) != 0;
        bool allow_flag = (criteria & SearchFilterCriteria.FLAG) != 0;
        bool allow_media = (criteria & SearchFilterCriteria.MEDIA) != 0;
        bool token_supported = (criteria & SearchFilterCriteria.TOKENS) != 0;
        
        set_filter_button_visible(token_supported);
        update_filter_button();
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
            sepr_content_media.visible = false;
        } else {
            // The content-scope selector only appears while an OCR provider is
            // enabled, even if visual labels are available.
            bool scope_visible = ocr_search_available();
            if (scope_visible && (!search_scope_item.visible
                || search_scope_options.size == 0)) {
                rebuild_search_scope_control();
            } else {
                set_search_scope_visible(scope_visible);
            }
            sepr_content_media.visible = true;
        }
        update_search_control_separators();
        search_box.set_search_tooltip(name_only
            ? search_filter.get_search_tooltip() : null);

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

