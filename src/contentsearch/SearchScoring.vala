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

public class ScoredSelection : Object {
    public Gee.ArrayList<SearchResult> results = new Gee.ArrayList<SearchResult>();
    public int strict_count = 0;
    public int balanced_count = 0;
    public int broad_count = 0;
    public int64 cutoff_photo_id = -1;
    public float cutoff_score = 0.0f;
}

/**
 * Applies the relative rule to a score snapshot.  This is deliberately pure
 * and can run on a worker thread.
 */
public static ScoredSelection select_matches(ScoreSnapshot snapshot, Sensitivity sensitivity) {
    ScoredSelection selection = new ScoredSelection();
    if (snapshot.photo_ids.length != snapshot.scores.length || snapshot.scores.length == 0)
        return selection;
    
    float best = snapshot.scores[0];
    for (int ctr = 1; ctr < snapshot.scores.length; ctr++) {
        if (snapshot.scores[ctr] > best)
            best = snapshot.scores[ctr];
    }
    
    selection.strict_count = count_matches(snapshot.scores, best, Sensitivity.STRICT);
    selection.balanced_count = count_matches(snapshot.scores, best, Sensitivity.BALANCED);
    selection.broad_count = count_matches(snapshot.scores, best, Sensitivity.BROAD);
    
    float abs_min;
    float margin;
    get_thresholds(sensitivity, out abs_min, out margin);
    float threshold = float.max(abs_min, best - margin);
    
    Gee.ArrayList<SearchScore> candidates = new Gee.ArrayList<SearchScore>();
    int relative_count = 0;
    int above_abs_count = 0;
    for (int ctr = 0; ctr < snapshot.scores.length; ctr++) {
        float score = snapshot.scores[ctr];
        if (score >= abs_min) {
            above_abs_count++;
            candidates.add(new SearchScore(snapshot.photo_ids[ctr], score));
        }
        if (score >= threshold)
            relative_count++;
    }
    
    candidates.sort(compare_scores);
    
    int selected_count = int.max(relative_count, int.min(MIN_RESULTS, above_abs_count));
    selected_count = int.min(selected_count, MAX_RESULTS);
    selected_count = int.min(selected_count, candidates.size);
    
    for (int ctr = 0; ctr < selected_count; ctr++) {
        SearchScore candidate = candidates[ctr];
        selection.results.add(new SearchResult(candidate.photo_id, candidate.score));
    }
    
    if (selected_count > 0 && selected_count < candidates.size) {
        SearchScore next = candidates[selected_count];
        // Only call a photo "cut off by the margin" when it still clears the
        // absolute floor.  Otherwise it was rejected by ABS_MIN, not the
        // relative margin.
        if (next.score >= abs_min) {
            selection.cutoff_photo_id = next.photo_id;
            selection.cutoff_score = next.score;
        }
    }
    
    return selection;
}

public static ScoredSelection select_similar(ScoreSnapshot snapshot, int64 source_photo_id,
    int limit) {
    ScoredSelection selection = new ScoredSelection();
    if (snapshot.photo_ids.length != snapshot.scores.length || snapshot.scores.length == 0)
        return selection;
    
    bool have_best = false;
    float best = 0.0f;
    for (int ctr = 0; ctr < snapshot.scores.length; ctr++) {
        if (snapshot.photo_ids[ctr] == source_photo_id)
            continue;
        if (!have_best || snapshot.scores[ctr] > best) {
            best = snapshot.scores[ctr];
            have_best = true;
        }
    }
    if (!have_best)
        return selection;
    
    float threshold = float.max(SIMILAR_ABS_MIN, best - SIMILAR_MARGIN);
    Gee.ArrayList<SearchScore> candidates = new Gee.ArrayList<SearchScore>();
    int relative_count = 0;
    int above_abs_count = 0;
    for (int ctr = 0; ctr < snapshot.scores.length; ctr++) {
        if (snapshot.photo_ids[ctr] == source_photo_id)
            continue;
        
        float score = snapshot.scores[ctr];
        if (score >= SIMILAR_ABS_MIN) {
            above_abs_count++;
            candidates.add(new SearchScore(snapshot.photo_ids[ctr], score));
        }
        if (score >= threshold)
            relative_count++;
    }
    
    candidates.sort(compare_scores);
    
    int selected_count = int.max(relative_count,
        int.min(SIMILAR_MIN_RESULTS, above_abs_count));
    selected_count = int.min(selected_count, int.min(limit, SIMILAR_MAX_RESULTS));
    selected_count = int.min(selected_count, candidates.size);
    
    for (int ctr = 0; ctr < selected_count; ctr++) {
        SearchScore candidate = candidates[ctr];
        selection.results.add(new SearchResult(candidate.photo_id, candidate.score));
    }
    
    if (selected_count > 0 && selected_count < candidates.size) {
        SearchScore next = candidates[selected_count];
        if (next.score >= SIMILAR_ABS_MIN) {
            selection.cutoff_photo_id = next.photo_id;
            selection.cutoff_score = next.score;
        }
    }
    
    return selection;
}

#if GEE_0_8
private static int compare_scores(SearchScore first, SearchScore second) {
#else
private static int compare_scores(void *a, void *b) {
    SearchScore first = (SearchScore) a;
    SearchScore second = (SearchScore) b;
#endif
    if (first.score > second.score)
        return -1;
    if (first.score < second.score)
        return 1;
    
    return 0;
}

private static int count_matches(float[] scores, float best, Sensitivity sensitivity) {
    float abs_min;
    float margin;
    get_thresholds(sensitivity, out abs_min, out margin);
    float threshold = float.max(abs_min, best - margin);
    
    int relative = 0;
    int above_abs = 0;
    for (int ctr = 0; ctr < scores.length; ctr++) {
        if (scores[ctr] >= abs_min)
            above_abs++;
        if (scores[ctr] >= threshold)
            relative++;
    }
    
    int count = int.max(relative, int.min(MIN_RESULTS, above_abs));
    
    return int.min(count, MAX_RESULTS);
}

}
