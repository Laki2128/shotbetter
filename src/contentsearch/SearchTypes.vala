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

public class SearchTerm : Object {
    public string text;
    public SearchTermSource source;
    
    public SearchTerm(string text, SearchTermSource source) {
        this.text = text;
        this.source = source;
    }
}

/**
 * Parses the search box into plain terms plus the optional `ocr:` and `label:`
 * operators.  Double-quoted phrases are kept as one term, including their
 * spaces.  The parser is pure logic so it can be unit-tested without GTK.
 *
 * Examples:
 *   total due            -> ANY "total", ANY "due"
 *   "total due"          -> ANY "total due"
 *   ocr:"total due"      -> OCR "total due"
 *   label:dog            -> LABEL "dog"
 */
public class SearchQuery : Object {
    public Gee.ArrayList<SearchTerm> terms = new Gee.ArrayList<SearchTerm>();
    
    public static SearchQuery parse(string? raw) {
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
            string remainder = raw.substring(offset);
            if (remainder.down().has_prefix("ocr:")) {
                source = SearchTermSource.OCR;
                offset += 4;
            } else if (remainder.down().has_prefix("label:")) {
                source = SearchTermSource.LABEL;
                offset += 6;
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
            if (text != "")
                query.terms.add(new SearchTerm(text, source));
        }
        
        return query;
    }
    
    public bool has_any() {
        return terms.size > 0;
    }
    
    public bool has_plain_terms() {
        return has_source(SearchTermSource.ANY);
    }
    
    public bool has_ocr_terms() {
        return has_source(SearchTermSource.OCR);
    }
    
    public bool has_label_terms() {
        return has_source(SearchTermSource.LABEL);
    }
    
    private bool has_source(SearchTermSource source) {
        foreach (SearchTerm term in terms) {
            if (term.source == source)
                return true;
        }
        
        return false;
    }
    
    /**
     * Text sent to the label/CLIP search.  Explicit OCR terms are dropped; the
     * label search cannot answer them and including them would pollute the
     * embedding query.  Returns null when nothing is left.
     */
    public string? content_text() {
        StringBuilder builder = new StringBuilder();
        foreach (SearchTerm term in terms) {
            if (term.source == SearchTermSource.OCR)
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
