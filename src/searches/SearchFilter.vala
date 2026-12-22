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
    
    
    public void set_require_ocr_text(bool require) {
        if (require_ocr_text == require)
            return;
        
        require_ocr_text = require;
        ocr_text_photo_ids = null;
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

private class SearchDateBounds : Object {
    public int64 start = 0;
    public int64 end = 0;
    public bool valid = false;
}
