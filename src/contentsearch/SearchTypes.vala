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
