/* Copyright 2026
 *
 * This software is licensed under the GNU Lesser General Public License
 * (version 2.1 or later).  See the COPYING file in this distribution.
 */

namespace ContentSearch {

/**
 * Calibration is deliberately relative: raw CLIP cosine scores are not
 * probabilities and their useful range changes with the model and the query.
 * A photo matches when its score is at least the larger of an absolute floor
 * and the best score minus a margin.
 *
 * Keep every tuning value here together.  Changing a preset only requires
 * re-scoring the cached query vector; no image or text embedding is rerun.
 */
public const int MIN_QUERY_LENGTH = 2;
// Keep malformed or pasted input from building arbitrarily large helper
// requests.  The tokenizer still truncates to the model's context length.
public const int MAX_QUERY_CHARS = 512;
public const int MIN_RESULTS = 12;
public const int MAX_RESULTS = 2000;
public const int QUERY_CACHE_CAPACITY = 100;

/**
 * A stable identity for the shipped category vocabulary.
 *
 * Category label vectors are only reusable while the ids (and therefore the
 * prompts) are unchanged.  Hashing the ordered ids lets the cache detect a
 * vocabulary update without reading every label definition back from disk.
 */
public static string category_vocabulary_hash(string[] stable_ids) {
    StringBuilder builder = new StringBuilder();
    foreach (string id in stable_ids) {
        builder.append(id);
        builder.append_c('\n');
    }

    return Checksum.compute_for_string(ChecksumType.SHA256, builder.str);
}

/**
 * The cache key for one label vector.  Kept as a helper so tests and storage
 * cannot drift apart.
 */
public static string category_label_cache_key(string model_id,
    string vocabulary_hash, string label_id) {
    return "%s\n%s\n%s".printf(model_id, vocabulary_hash, label_id);
}

// Absolute floors are calibrated for INT8 CLIP packs: quantized ViT-B/32
// scores sit roughly in 0.15..0.32, so a 0.255 floor (valid for float32
// ViT-L/14) silently rejects almost every query.  The relative margin still
// keeps irrelevant photos from riding along with the best match.
public const float STRICT_ABS_MIN = 0.265f;
public const float STRICT_MARGIN = 0.02f;
public const float BALANCED_ABS_MIN = 0.22f;
public const float BALANCED_MARGIN = 0.04f;
public const float BROAD_ABS_MIN = 0.16f;
public const float BROAD_MARGIN = 0.07f;

// Find-similar has its own scale because the query vector is an image rather
// than a text prompt.
public const float SIMILAR_ABS_MIN = 0.20f;
public const float SIMILAR_MARGIN = 0.08f;
public const int SIMILAR_MIN_RESULTS = 5;
public const int SIMILAR_MAX_RESULTS = 50;

public enum Sensitivity {
    STRICT,
    BALANCED,
    BROAD
}

public class SearchResult : Object {
    public int64 photo_id;
    public float score;
    
    public SearchResult(int64 photo_id, float score) {
        this.photo_id = photo_id;
        this.score = score;
    }
}

/**
 * One completed query.  Results are already filtered through the rejection
 * table and are ordered best-first.
 */
public class SearchResponse : Object {
    public uint serial = 0;
    public string query = "";
    public string query_key = "";
    public string model_id = "";
    public Sensitivity sensitivity = Sensitivity.BALANCED;
    public Gee.ArrayList<SearchResult> results = new Gee.ArrayList<SearchResult>();
    public int strict_count = 0;
    public int balanced_count = 0;
    public int broad_count = 0;
    public float text_ms = 0.0f;
    public float scoring_ms = 0.0f;
    public int64 cutoff_photo_id = -1;
    public float cutoff_score = 0.0f;
    public int rejected_count = 0;
}

public class SimilarResponse : Object {
    public uint serial = 0;
    public int64 source_photo_id = 0;
    public string model_id = "";
    public Gee.ArrayList<SearchResult> results = new Gee.ArrayList<SearchResult>();
    public float scoring_ms = 0.0f;
}

public class SearchScore {
    public int64 photo_id;
    public float score;
    
    public SearchScore(int64 photo_id, float score) {
        this.photo_id = photo_id;
        this.score = score;
    }
}

/**
 * Collapses whitespace and lowercases the query.  Returns null for queries
 * that are too short to be useful.
 */
public static string? normalize_query(string? raw) {
    if (raw == null)
        return null;
    
    StringBuilder builder = new StringBuilder();
    bool pending_space = false;
    int offset = 0;
    unichar character;
    while (raw.get_next_char(ref offset, out character)) {
        if (character == ' ' || character == '\t' || character == '\n'
            || character == '\r' || character == '\f' || character == '\v') {
            pending_space = builder.len > 0;
            continue;
        }
        
        if (pending_space) {
            builder.append_c(' ');
            pending_space = false;
        }
        
        builder.append_unichar(character.tolower());
    }
    
    string normalized = builder.str.strip();
    if (normalized.char_count() < MIN_QUERY_LENGTH)
        return null;
    
    if (normalized.char_count() > MAX_QUERY_CHARS) {
        int byte_length = normalized.index_of_nth_char(MAX_QUERY_CHARS);
        normalized = normalized.substring(0, byte_length).strip();
    }
    
    return normalized;
}

/**
 * Which source an explicit search operator targets.
 */
public enum SearchTermSource {
    ANY,
    OCR,
    LABEL
}

/**
 * Structural filters understood by the unified search box.  These stay out of
 * the keyword and label queries; SearchViewFilter evaluates them against the
 * media source.  `ocr:` and `label:` remain ordinary sources rather than
 * qualifiers because the label search consumes them directly.
 */
public enum SearchQualifier {
    NONE,
    PERSON,
    TAG,
    DATE,
    TYPE,
    RATING
}

/**
 * An inclusive local-calendar date range.  A single year, month or day is
 * expanded to its full calendar span, and `start..end` ranges accept the same
 * forms.  Missing endpoints make the range open-ended.
 */
public class SearchDateRange : Object {
    public bool has_start = true;
    public bool has_end = true;
    public time_t start_time = 0;
    public time_t end_time = 0;

    public bool matches(time_t when) {
        if (has_start && when < start_time)
            return false;

        if (has_end && when >= end_time)
            return false;

        return true;
    }

    public static SearchDateRange? parse(string raw, time_t now) {
        string text = raw.strip().down();
        if (text == "")
            return null;

        SearchDateRange range = new SearchDateRange();
        int separator = text.index_of("..");
        if (separator >= 0) {
            string left = text.substring(0, separator).strip();
            string right = text.substring(separator + 2).strip();

            time_t start;
            time_t end;
            if (left != "") {
                if (!parse_bounds(left, now, out start, out end))
                    return null;
                range.start_time = start;
            } else {
                range.has_start = false;
            }

            if (right != "") {
                if (!parse_bounds(right, now, out start, out end))
                    return null;
                range.end_time = end;
            } else {
                range.has_end = false;
            }

            if (!range.has_start && !range.has_end)
                return null;

            return range;
        }

        time_t start;
        time_t end;
        if (!parse_bounds(text, now, out start, out end))
            return null;

        range.start_time = start;
        range.end_time = end;

        return range;
    }

    private static bool parse_bounds(string raw, time_t now, out time_t start,
        out time_t end) {
        start = 0;
        end = 0;

        string text = raw.strip().down();
        Time today = Time.local(now);
        int current_year = today.year + 1900;
        int current_month = today.month + 1;
        int current_day = today.day;

        switch (text) {
            case "today":
            case "this-day":
                start = make_time(current_year, current_month, current_day);
                end = make_time(current_year, current_month, current_day + 1);
                return true;

            case "this-month":
                start = make_time(current_year, current_month, 1);
                end = month_end(current_year, current_month);
                return true;

            case "this-year":
                start = make_time(current_year, 1, 1);
                end = make_time(current_year + 1, 1, 1);
                return true;

            default:
            break;
        }

        int year;
        int month;
        int day;
        int precision;
        if (!parse_point(text, out year, out month, out day, out precision))
            return false;

        start = point_start(year, month, day, precision);
        end = point_end(year, month, day, precision);

        return true;
    }

    // precision is 0 for a year, 1 for a month and 2 for a day.
    private static bool parse_point(string text, out int year, out int month,
        out int day, out int precision) {
        year = 0;
        month = 1;
        day = 1;
        precision = 2;

        string[] parts = text.split("-");
        if (parts.length < 1 || parts.length > 3)
            return false;

        if (!all_digits(parts[0], 4, 4))
            return false;

        year = int.parse(parts[0]);
        precision = 0;

        if (parts.length >= 2) {
            if (!all_digits(parts[1], 1, 2))
                return false;

            month = int.parse(parts[1]);
            if (month < 1 || month > 12)
                return false;

            precision = 1;
        }

        if (parts.length == 3) {
            if (!all_digits(parts[2], 1, 2))
                return false;

            day = int.parse(parts[2]);
            if (day < 1 || day > days_in_month(year, month))
                return false;

            precision = 2;
        }

        return true;
    }

    private static bool all_digits(string text, int min_length, int max_length) {
        int length = text.char_count();
        if (length < min_length || length > max_length)
            return false;

        for (int ctr = 0; ctr < text.length; ctr++) {
            char character = text[ctr];
            if (character < '0' || character > '9')
                return false;
        }

        return true;
    }

    private static time_t point_start(int year, int month, int day, int precision) {
        if (precision == 0)
            return make_time(year, 1, 1);

        if (precision == 1)
            return make_time(year, month, 1);

        return make_time(year, month, day);
    }

    private static time_t point_end(int year, int month, int day, int precision) {
        if (precision == 0)
            return make_time(year + 1, 1, 1);

        if (precision == 1)
            return month_end(year, month);

        return make_time(year, month, day + 1);
    }

    private static time_t month_end(int year, int month) {
        return (month == 12) ? make_time(year + 1, 1, 1)
            : make_time(year, month + 1, 1);
    }

    private static time_t make_time(int year, int month, int day) {
        Time tm = Time();
        tm.year = year - 1900;
        tm.month = month - 1;
        tm.day = day;
        tm.hour = 0;
        tm.minute = 0;
        tm.second = 0;
        tm.isdst = -1;

        return tm.mktime();
    }

    private static int days_in_month(int year, int month) {
        switch (month) {
            case 2:
                return is_leap_year(year) ? 29 : 28;

            case 4:
            case 6:
            case 9:
            case 11:
                return 30;

            default:
                return 31;
        }
    }

    private static bool is_leap_year(int year) {
        return (year % 4 == 0) && ((year % 100 != 0) || (year % 400 == 0));
    }
}

/**
 * Parsed `rating:` value.  Values use the serialized Rating scale, so -1 is
 * rejected, 0 is unrated and 1..5 are stars.
 */
public class SearchRatingSpec : Object {
    public int min_value = 0;
    public int max_value = 5;

    public bool matches(int value) {
        return value >= min_value && value <= max_value;
    }

    public static SearchRatingSpec? parse(string raw) {
        string text = raw.strip().down();
        if (text == "unrated") {
            SearchRatingSpec spec = new SearchRatingSpec();
            spec.min_value = 0;
            spec.max_value = 0;
            return spec;
        }

        if (text == "rejected") {
            SearchRatingSpec spec = new SearchRatingSpec();
            spec.min_value = -1;
            spec.max_value = -1;
            return spec;
        }

        bool at_least = text.has_prefix(">=");
        bool at_most = text.has_prefix("<=");
        if (at_least)
            text = text.substring(2).strip();
        else if (at_most)
            text = text.substring(2).strip();

        if (text == "" || text.length > 2)
            return null;

        for (int ctr = 0; ctr < text.length; ctr++) {
            char character = text[ctr];
            if (character < '0' || character > '9')
                return null;
        }

        int value = int.parse(text);
        if (value < 0 || value > 5)
            return null;

        SearchRatingSpec spec = new SearchRatingSpec();
        if (at_least)
            spec.min_value = value;
        else if (at_most)
            spec.max_value = value;
        else
            spec.min_value = spec.max_value = value;

        return spec;
    }
}

public enum SearchMediaKind {
    PHOTO,
    IMAGE,
    VIDEO,
    RAW,
    FORMAT
}

/**
 * Parsed `type:` value.  Format aliases are normalised here so the predicate
 * only has to compare a canonical token with the master file format.
 */
public class SearchMediaTypeSpec : Object {
    public SearchMediaKind kind = SearchMediaKind.PHOTO;
    public string format = "";

    public static SearchMediaTypeSpec? parse(string raw) {
        string text = raw.strip().down();
        if (text == "")
            return null;

        SearchMediaTypeSpec spec = new SearchMediaTypeSpec();
        switch (text) {
            case "photo":
                spec.kind = SearchMediaKind.PHOTO;
                return spec;

            case "image":
                spec.kind = SearchMediaKind.IMAGE;
                return spec;

            case "video":
                spec.kind = SearchMediaKind.VIDEO;
                return spec;

            case "raw":
                spec.kind = SearchMediaKind.RAW;
                return spec;

            default:
            break;
        }

        spec.kind = SearchMediaKind.FORMAT;
        spec.format = normalize_format(text);

        return spec;
    }

    private static string normalize_format(string text) {
        switch (text) {
            case "jpg":
            case "jpe":
            case "jpeg":
            case "jfif":
                return "jpeg";

            case "tif":
                return "tiff";

            case "jxl":
                return "jpegxl";

            case "heic":
                return "heif";

            default:
                return text;
        }
    }
}

public class SearchTerm : Object {
    public string text;
    public SearchTermSource source;
    public SearchQualifier qualifier;
    public SearchDateRange? date_range = null;
    public SearchRatingSpec? rating_spec = null;
    public SearchMediaTypeSpec? type_spec = null;

    public SearchTerm(string text, SearchTermSource source,
        SearchQualifier qualifier = SearchQualifier.NONE) {
        this.text = text;
        this.source = source;
        this.qualifier = qualifier;
    }

    public bool is_qualifier() {
        return qualifier != SearchQualifier.NONE;
    }
}

/**
 * The token around the cursor, used by the search-box completion popup.
 *
 * `show_filters` is true while the user is typing a qualifier name (or when the
 * box is empty), so the caller can offer person:/tag:/date:/type:/rating:.
 * Otherwise `qualifier` names the filter being filled in and `value` is the
 * partially typed value.  Offsets are UTF-8 safe: the byte offsets are for
 * substring replacement and the character offsets are for Gtk.Entry.
 */
public class SearchSuggestionContext : Object {
    public bool show_filters = false;
    public SearchQualifier qualifier = SearchQualifier.NONE;
    public string value = "";
    public int start_char = 0;
    public int end_char = 0;
    public int start_byte = 0;
    public int end_byte = 0;

    public static SearchSuggestionContext? find(string? raw, int cursor) {
        if (raw == null)
            return null;

        int total_chars = raw.char_count();
        if (cursor < 0)
            cursor = 0;
        if (cursor > total_chars)
            cursor = total_chars;

        int byte_pos = 0;
        int char_pos = 0;
        int token_start_char = 0;
        bool in_quotes = false;
        while (char_pos < cursor) {
            int next = byte_pos;
            unichar character;
            if (!raw.get_next_char(ref next, out character))
                break;

            if (!in_quotes && is_search_space(character))
                token_start_char = char_pos + 1;

            if (character == '"')
                in_quotes = !in_quotes;

            byte_pos = next;
            char_pos++;
        }

        int cursor_byte = (cursor >= total_chars) ? raw.length
            : raw.index_of_nth_char(cursor);
        int start_byte = (token_start_char >= total_chars) ? raw.length
            : raw.index_of_nth_char(token_start_char);
        int end_byte_pos = cursor_byte;
        int end_char = cursor;
        bool end_in_quotes = in_quotes;
        while (end_char < total_chars) {
            int next = end_byte_pos;
            unichar character;
            if (!raw.get_next_char(ref next, out character))
                break;

            if (!end_in_quotes && is_search_space(character))
                break;

            if (character == '"')
                end_in_quotes = !end_in_quotes;

            end_byte_pos = next;
            end_char++;
        }

        SearchSuggestionContext context = new SearchSuggestionContext();
        context.start_char = token_start_char;
        context.end_char = end_char;
        context.start_byte = start_byte;
        context.end_byte = end_byte_pos;

        string token = (cursor_byte > start_byte)
            ? raw.substring(start_byte, cursor_byte - start_byte) : "";
        string lower = token.down();
        if (lower == "") {
            // Only the empty box is a suggestion cue.  An empty token after a
            // space should not reopen the filter list after every word.
            if (token_start_char == 0 && raw.strip() == "")
                context.show_filters = true;

            return (context.show_filters) ? context : null;
        }

        int colon = lower.index_of(":");
        if (colon > 0) {
            SearchQualifier qualifier = qualifier_for_name(lower.substring(0, colon));
            if (qualifier == SearchQualifier.NONE)
                return null;

            string value = lower.substring(colon + 1);
            if (value.has_prefix("\""))
                value = value.substring(1);
            if (value.has_suffix("\""))
                value = value.substring(0, value.length - 1);

            context.qualifier = qualifier;
            context.value = value;

            return context;
        }

        if (is_filter_prefix(lower)) {
            context.show_filters = true;
            context.value = lower;

            return context;
        }

        return null;
    }

    private static SearchQualifier qualifier_for_name(string name) {
        switch (name) {
            case "person":
                return SearchQualifier.PERSON;

            case "tag":
                return SearchQualifier.TAG;

            case "date":
                return SearchQualifier.DATE;

            case "type":
                return SearchQualifier.TYPE;

            case "rating":
                return SearchQualifier.RATING;

            default:
                return SearchQualifier.NONE;
        }
    }

    private static bool is_filter_prefix(string lower) {
        if (lower == "")
            return false;

        return "person".has_prefix(lower) || "tag".has_prefix(lower)
            || "date".has_prefix(lower) || "type".has_prefix(lower)
            || "rating".has_prefix(lower);
    }

    private static bool is_search_space(unichar character) {
        return character == ' ' || character == '\t' || character == '\n'
            || character == '\r' || character == '\f' || character == '\v';
    }
}


/**
 * Parses the search box into plain terms plus `ocr:`, `label:` and the
 * structural qualifiers.  Double-quoted phrases are kept as one term,
 * including their spaces.  The parser is pure logic so it can be unit-tested
 * without GTK.
 *
 * Examples:
 *   total due            -> ANY "total", ANY "due"
 *   "total due"          -> ANY "total due"
 *   ocr:"total due"      -> OCR "total due"
 *   label:dog            -> LABEL "dog"
 *   person:"Jane Doe"    -> PERSON "jane doe"
 *   date:2024-06         -> DATE "2024-06"
 */
public class SearchQuery : Object {
    public Gee.ArrayList<SearchTerm> terms = new Gee.ArrayList<SearchTerm>();
    
    public static SearchQuery parse(string? raw) {
        time_t now = (time_t) (GLib.get_real_time() / 1000000);

        return parse_at(raw, now);
    }

    public static SearchQuery parse_at(string? raw, time_t now) {
        SearchQuery query = new SearchQuery();
        if (raw == null)
            return query;
        
        int offset = 0;
        int length = raw.length;
        while (offset < length) {
            unichar character;
            int probe = offset;
            if (!raw.get_next_char(ref probe, out character))
                break;
            
            if (character == ' ' || character == '\t' || character == '\n'
                || character == '\r' || character == '\f' || character == '\v') {
                offset = probe;
                continue;
            }
            
            SearchTermSource source = SearchTermSource.ANY;
            SearchQualifier qualifier = SearchQualifier.NONE;
            string remainder = raw.substring(offset);
            string lower = remainder.down();
            if (lower.has_prefix("ocr:")) {
                source = SearchTermSource.OCR;
                offset += 4;
            } else if (lower.has_prefix("label:")) {
                source = SearchTermSource.LABEL;
                offset += 6;
            } else if (lower.has_prefix("person:")) {
                qualifier = SearchQualifier.PERSON;
                offset += 7;
            } else if (lower.has_prefix("tag:")) {
                qualifier = SearchQualifier.TAG;
                offset += 4;
            } else if (lower.has_prefix("date:")) {
                qualifier = SearchQualifier.DATE;
                offset += 5;
            } else if (lower.has_prefix("type:")) {
                qualifier = SearchQualifier.TYPE;
                offset += 5;
            } else if (lower.has_prefix("rating:")) {
                qualifier = SearchQualifier.RATING;
                offset += 7;
            }
            
            if (offset >= length)
                break;
            
            string text = "";
            if (raw[offset] == '"') {
                int close = raw.index_of("\"", offset + 1);
                if (close >= 0) {
                    text = raw.substring(offset + 1, close - offset - 1);
                    offset = close + 1;
                } else {
                    text = raw.substring(offset + 1);
                    offset = length;
                }
            } else {
                StringBuilder builder = new StringBuilder();
                while (offset < length) {
                    int next = offset;
                    unichar current;
                    if (!raw.get_next_char(ref next, out current))
                        break;
                    if (current == ' ' || current == '\t' || current == '\n'
                        || current == '\r' || current == '\f' || current == '\v')
                        break;
                    builder.append_unichar(current);
                    offset = next;
                }
                text = builder.str;
            }
            
            text = text.strip().down();
            if (text == "")
                continue;

            SearchTerm term = new SearchTerm(text, source, qualifier);
            switch (qualifier) {
                case SearchQualifier.DATE:
                    term.date_range = SearchDateRange.parse(text, now);
                    break;

                case SearchQualifier.TYPE:
                    term.type_spec = SearchMediaTypeSpec.parse(text);
                    break;

                case SearchQualifier.RATING:
                    term.rating_spec = SearchRatingSpec.parse(text);
                    break;

                default:
                    break;
            }

            query.terms.add(term);
        }
        
        return query;
    }
    
    public bool has_any() {
        return terms.size > 0;
    }
    
    public bool has_plain_terms() {
        foreach (SearchTerm term in terms) {
            if (term.source == SearchTermSource.ANY && !term.is_qualifier())
                return true;
        }

        return false;
    }
    
    public bool has_ocr_terms() {
        return has_source(SearchTermSource.OCR);
    }
    
    public bool has_label_terms() {
        return has_source(SearchTermSource.LABEL);
    }
    
    public bool has_text_terms() {
        foreach (SearchTerm term in terms) {
            if (!term.is_qualifier())
                return true;
        }

        return false;
    }

    private bool has_source(SearchTermSource source) {
        foreach (SearchTerm term in terms) {
            if (term.source == source && !term.is_qualifier())
                return true;
        }
        
        return false;
    }
    
    /**
     * Text sent to the label/CLIP search.  Explicit OCR terms and structural
     * qualifiers are dropped; the label search cannot answer them and including
     * them would pollute the embedding query.  Returns null when nothing is
     * left.
     */
    public string? content_text() {
        StringBuilder builder = new StringBuilder();
        foreach (SearchTerm term in terms) {
            if (term.source == SearchTermSource.OCR || term.is_qualifier())
                continue;
            
            if (builder.len > 0)
                builder.append_c(' ');
            builder.append(term.text);
        }
        
        string text = builder.str.strip();
        
        return (text != "") ? text : null;
    }
}

/**
 * Returns the label-search text for a raw search-box value, or null when the
 * query has no label-relevant terms.  Convenience wrapper for UI code.
 */
public static string? content_search_text(string? raw) {
    return SearchQuery.parse(raw).content_text();
}

public static string sensitivity_to_string(Sensitivity sensitivity) {
    switch (sensitivity) {
        case Sensitivity.STRICT:
            return "strict";
        
        case Sensitivity.BROAD:
            return "broad";
        
        case Sensitivity.BALANCED:
        default:
            return "balanced";
    }
}

public static Sensitivity sensitivity_from_string(string? value) {
    if (value == null)
        return Sensitivity.BALANCED;
    
    switch (value.strip().down()) {
        case "strict":
            return Sensitivity.STRICT;
        
        case "broad":
            return Sensitivity.BROAD;
        
        case "balanced":
        default:
            return Sensitivity.BALANCED;
    }
}

public static void get_thresholds(Sensitivity sensitivity, out float abs_min, out float margin) {
    switch (sensitivity) {
        case Sensitivity.STRICT:
            abs_min = STRICT_ABS_MIN;
            margin = STRICT_MARGIN;
        break;
        
        case Sensitivity.BROAD:
            abs_min = BROAD_ABS_MIN;
            margin = BROAD_MARGIN;
        break;
        
        case Sensitivity.BALANCED:
        default:
            abs_min = BALANCED_ABS_MIN;
            margin = BALANCED_MARGIN;
        break;
    }
}

}
