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

/*
 * Pure-logic tests for the content-search subsystem.
 *
 * These compile without the application, GTK or a database: only
 * src/util/Util.vala, src/util/Float32Codec.vala and the content-search
 * sources listed in run-tests.sh are needed.  Run with ./build.sh check or
 * tests/run-tests.sh.
 */

private int failures = 0;
private int checks = 0;

private void check(bool condition, string what) {
    checks++;
    if (condition) {
        stdout.printf("ok   - %s\n", what);
    } else {
        failures++;
        stderr.printf("FAIL - %s\n", what);
    }
}

private void check_int(int64 actual, int64 expected, string what) {
    check(actual == expected, "%s (expected %s, got %s)".printf(what,
        expected.to_string(), actual.to_string()));
}

private void check_float(float actual, float expected, float epsilon, string what) {
    check(Math.fabs(actual - expected) <= epsilon, "%s (expected %f, got %f)".printf(what,
        expected, actual));
}

private void check_double(double actual, double expected, double epsilon, string what) {
    check(Math.fabs(actual - expected) <= epsilon, "%s (expected %f, got %f)".printf(what,
        expected, actual));
}

private void test_normalize_query() {
    check(ContentSearch.normalize_query(null) == null, "normalize: null is rejected");
    check(ContentSearch.normalize_query("") == null, "normalize: empty is rejected");
    check(ContentSearch.normalize_query(" a ") == null, "normalize: one character is rejected");
    check(ContentSearch.normalize_query("  Red \t CAR\n") == "red car",
        "normalize: whitespace collapses and text lowercases");
    check(ContentSearch.normalize_query("ÄÖÜ") == "äöü", "normalize: unicode lowercases");

    StringBuilder builder = new StringBuilder();
    for (int ctr = 0; ctr < ContentSearch.MAX_QUERY_CHARS + 100; ctr++)
        builder.append_c('x');
    string? truncated = ContentSearch.normalize_query(builder.str);
    check(truncated != null && truncated.char_count() == ContentSearch.MAX_QUERY_CHARS,
        "normalize: long queries are truncated to MAX_QUERY_CHARS");
}

private void test_category_vocabulary_hash() {
    string[] ids = { "dog", "cat", "car" };
    string first = ContentSearch.category_vocabulary_hash(ids);
    check(first == ContentSearch.category_vocabulary_hash(ids),
        "category hash: stable for the same ordered ids");
    check_int(first.length, 64, "category hash: SHA-256 is rendered as hex");

    string[] reordered = { "cat", "dog", "car" };
    check(first != ContentSearch.category_vocabulary_hash(reordered),
        "category hash: order changes the vocabulary identity");

    string[] changed = { "dog", "cat", "boat" };
    check(first != ContentSearch.category_vocabulary_hash(changed),
        "category hash: changed labels invalidate the cache");

    check_int(ContentSearch.category_vocabulary_hash(new string[0]).length, 64,
        "category hash: an empty vocabulary still hashes");

    string key = ContentSearch.category_label_cache_key("model-a", first, "dog");
    check(key != ContentSearch.category_label_cache_key("model-b", first, "dog"),
        "category cache key: the model is part of the key");
    check(key != ContentSearch.category_label_cache_key("model-a", first, "cat"),
        "category cache key: the label id is part of the key");
    check(key != ContentSearch.category_label_cache_key("model-a",
        ContentSearch.category_vocabulary_hash(changed), "dog"),
        "category cache key: the vocabulary hash is part of the key");
}

private void test_sensitivity() {
    check(ContentSearch.sensitivity_to_string(ContentSearch.Sensitivity.STRICT) == "strict",
        "sensitivity: STRICT serializes as strict");
    check(ContentSearch.sensitivity_to_string(ContentSearch.Sensitivity.BROAD) == "broad",
        "sensitivity: BROAD serializes as broad");
    check(ContentSearch.sensitivity_from_string("BALANCED") == ContentSearch.Sensitivity.BALANCED,
        "sensitivity: parsing is case-insensitive");
    check(ContentSearch.sensitivity_from_string("nonsense") == ContentSearch.Sensitivity.BALANCED,
        "sensitivity: unknown values fall back to balanced");
    check(ContentSearch.sensitivity_from_string(null) == ContentSearch.Sensitivity.BALANCED,
        "sensitivity: null falls back to balanced");

    float abs_min;
    float margin;
    ContentSearch.get_thresholds(ContentSearch.Sensitivity.STRICT, out abs_min, out margin);
    check_float(abs_min, ContentSearch.STRICT_ABS_MIN, 0.000001f, "thresholds: strict abs_min");
    check_float(margin, ContentSearch.STRICT_MARGIN, 0.000001f, "thresholds: strict margin");

    ContentSearch.get_thresholds(ContentSearch.Sensitivity.BROAD, out abs_min, out margin);
    check_float(abs_min, ContentSearch.BROAD_ABS_MIN, 0.000001f, "thresholds: broad abs_min");
    check_float(margin, ContentSearch.BROAD_MARGIN, 0.000001f, "thresholds: broad margin");
}

private void test_int64_keys() {
    // libgee 0.6 compares boxed keys by pointer; these are the functions every
    // int64-keyed container relies on.
    Gee.HashMap<int64?, int> map =
        new Gee.HashMap<int64?, int>(Int64Keys.hash, Int64Keys.equal);
    int64 one = 1;
    int64 two = 2;
    map.set(one, 10);
    map.set(two, 20);
    check_int(map.size, 2, "int64 keys: map stores two entries");
    check(map.has_key(one), "int64 keys: map finds an equal key");
    check_int(map.get(one), 10, "int64 keys: map returns the value");
    map.set(one, 99);
    check_int(map.size, 2, "int64 keys: replacing a key does not grow the map");
    check_int(map.get(one), 99, "int64 keys: replacement is visible");

    Gee.HashSet<int64?> set =
        new Gee.HashSet<int64?>(Int64Keys.hash, Int64Keys.equal);
    set.add(one);
    set.add(two);
    set.add(one);
    check_int(set.size, 2, "int64 keys: set de-duplicates equal values");
    check(set.contains(two), "int64 keys: set contains an equal value");
    set.remove(one);
    check(!set.contains(one), "int64 keys: set removes an equal value");
}

private void test_float32_codec() {
    double[] values = { 1.0, -2.5 };
    uint8[] bytes = Float32Codec.encode(values);
    check_int(bytes.length, 8, "float32: encode writes four bytes per value");
    check(bytes[0] == 0x00 && bytes[1] == 0x00 && bytes[2] == 0x80 && bytes[3] == 0x3F,
        "float32: 1.0 is little-endian 0x3F800000");

    float[] decoded = new float[2];
    int written = Float32Codec.decode(bytes, bytes.length, 2, decoded, 0);
    check_int(written, 2, "float32: decode reports every value");
    check_float(decoded[0], 1.0f, 0.000001f, "float32: 1.0 round-trips");
    check_float(decoded[1], -2.5f, 0.000001f, "float32: -2.5 round-trips");

    float[] offset = new float[3];
    Float32Codec.decode(bytes, bytes.length, 2, offset, 1);
    check_float(offset[1], 1.0f, 0.000001f, "float32: decode honours destination offset");
    check_float(offset[2], -2.5f, 0.000001f, "float32: offset decode keeps later values");

    float[] short_buffer = new float[2];
    check_int(Float32Codec.decode(bytes, 4, 2, short_buffer, 0), 1,
        "float32: a short blob decodes only complete values");
    check_int(Float32Codec.decode(null, 8, 2, short_buffer, 0), 0,
        "float32: a null blob decodes nothing");

    double[] doubles = Float32Codec.decode_doubles(bytes, bytes.length);
    check_int(doubles.length, 2, "float32: decode_doubles reports every value");
    check_double(doubles[0], 1.0, 0.000001, "float32: double decode round-trips 1.0");
    check_double(doubles[1], -2.5, 0.000001, "float32: double decode round-trips -2.5");
    check_int(Float32Codec.decode_doubles(null, 8).length, 0,
        "float32: null blob decodes no doubles");
    check_int(Float32Codec.decode_doubles(bytes, 6).length, 1,
        "float32: short blob decodes only complete doubles");
}

private ContentSearch.EmbeddingVectors make_vectors(string model_id, int64[] ids,
    float[] vectors) {
    ContentSearch.EmbeddingVectors data = new ContentSearch.EmbeddingVectors();
    data.model_id = model_id;
    data.dim = (ids.length > 0) ? vectors.length / ids.length : 0;
    data.count = ids.length;
    data.photo_ids = ids;
    data.vectors = vectors;
    for (int ctr = 0; ctr < ids.length; ctr++)
        data.positions.set(ids[ctr], ctr);

    return data;
}

private void test_search_index() {
    int64[] ids = { 1, 2, 3 };
    float[] vectors = {
        1.0f, 0.0f, 0.0f, 0.0f,
        0.0f, 1.0f, 0.0f, 0.0f,
        0.0f, 0.0f, 1.0f, 0.0f
    };
    ContentSearch.SearchIndex index = new ContentSearch.SearchIndex();
    index.install(make_vectors("model-a", ids, vectors));
    check(index.get_model_id() == "model-a", "index: model id is installed");
    check_int(index.get_dim(), 4, "index: dimension is installed");
    check_int(index.get_count(), 3, "index: count is installed");

    float[] query = { 1.0f, 0.0f, 0.0f, 0.0f };
    ContentSearch.ScoreSnapshot? snapshot = index.score(query);
    check(snapshot != null, "index: score returns a snapshot");
    if (snapshot != null) {
        check_int(snapshot.scores.length, 3, "index: snapshot covers every vector");
        check_float(snapshot.scores[0], 1.0f, 0.000001f, "index: matching vector scores 1");
        check_float(snapshot.scores[1], 0.0f, 0.000001f, "index: orthogonal vector scores 0");
        check_int(snapshot.photo_ids[2], 3, "index: photo ids stay parallel to scores");
    }

    float[] replacement = { 0.0f, 0.0f, 0.0f, 1.0f };
    index.update(1, "model-a", replacement);
    check_int(index.get_count(), 3, "index: updating a photo does not duplicate it");
    float[]? updated = index.get_vector(1);
    check(updated != null, "index: updated vector is readable");
    if (updated != null)
        check_float(updated[3], 1.0f, 0.000001f, "index: update replaces the vector");

    float[] extra = { 0.5f, 0.5f, 0.0f, 0.0f };
    index.update(4, "model-a", extra);
    check_int(index.get_count(), 4, "index: a new photo extends the index");
    check(index.get_vector(4) != null, "index: the new photo is readable");

    index.remove(2);
    check_int(index.get_count(), 3, "index: removal shrinks the index");
    check(index.get_vector(2) == null, "index: removed photo is gone");
    check(index.get_vector(3) != null, "index: swap-removal keeps the last photo");

    float[] wrong_dim = { 1.0f, 2.0f };
    index.update(5, "model-a", wrong_dim);
    check_int(index.get_count(), 3, "index: wrong-dimension updates are ignored");
    index.update(5, "model-b", extra);
    check_int(index.get_count(), 3, "index: updates for another model are ignored");

    float[] wrong_query = { 1.0f, 2.0f };
    check(index.score(wrong_query) == null, "index: wrong-dimension queries return null");

    ContentSearch.SearchIndex empty = new ContentSearch.SearchIndex();
    check(empty.score(query) == null, "index: an empty index scores nothing");
}

private void test_scoring() {
    int64[] ids = { 1, 2, 3, 4 };
    float[] scores = { 0.9f, 0.8f, 0.4f, 0.1f };
    ContentSearch.ScoreSnapshot snapshot =
        new ContentSearch.ScoreSnapshot("model-a", 4, ids, scores);

    ContentSearch.ScoredSelection selection = ContentSearch.select_matches(snapshot,
        ContentSearch.Sensitivity.BALANCED);
    // The reported counts include the minimum-results floor, so with only four
    // photos every preset reports the three that clear its absolute floor.
    check_int(selection.strict_count, 3, "scoring: strict count reports matches");
    check_int(selection.balanced_count, 3, "scoring: balanced count reports matches");
    check_int(selection.broad_count, 3, "scoring: broad count reports matches");
    check_int(selection.results.size, 3, "scoring: results include every photo above the floor");
    check_int(selection.results[0].photo_id, 1, "scoring: results are best-first");
    check_float(selection.results[0].score, 0.9f, 0.000001f,
        "scoring: the best score is preserved");
    check_int(selection.cutoff_photo_id, -1, "scoring: no cutoff when everything is selected");

    int64[] band_ids = { 1, 2, 3 };
    float[] band_scores = { 0.9f, 0.26f, 0.215f };
    ContentSearch.ScoreSnapshot band =
        new ContentSearch.ScoreSnapshot("model-a", 3, band_ids, band_scores);
    ContentSearch.ScoredSelection band_selection = ContentSearch.select_matches(band,
        ContentSearch.Sensitivity.BALANCED);
    check_int(band_selection.strict_count, 1,
        "scoring: strict count excludes scores below its floor");
    check_int(band_selection.balanced_count, 2,
        "scoring: balanced count includes mid-range scores");
    check_int(band_selection.broad_count, 3,
        "scoring: broad count includes low but usable scores");

    int64[] similar_ids = { 10, 11, 12, 13 };
    float[] similar_scores = { 1.0f, 0.5f, 0.3f, 0.05f };
    ContentSearch.ScoreSnapshot similar =
        new ContentSearch.ScoreSnapshot("model-a", 4, similar_ids, similar_scores);
    ContentSearch.ScoredSelection similar_selection = ContentSearch.select_similar(similar, 10, 10);
    check_int(similar_selection.results.size, 2,
        "similar: only photos above the absolute floor are returned");
    check_int(similar_selection.results[0].photo_id, 11, "similar: results are best-first");
    check_int(similar_selection.results[1].photo_id, 12, "similar: weaker matches follow");
    check(similar_selection.results[0].photo_id != 10, "similar: source photo is excluded");

    ContentSearch.ScoredSelection limited = ContentSearch.select_similar(similar, 10, 1);
    check_int(limited.results.size, 1, "similar: the caller's limit is honoured");

    ContentSearch.ScoreSnapshot empty =
        new ContentSearch.ScoreSnapshot("model-a", 0, new int64[0], new float[0]);
    check_int(ContentSearch.select_matches(empty,
        ContentSearch.Sensitivity.BALANCED).results.size, 0, "scoring: empty snapshot is safe");
}

private void test_search_query_operators() {
    ContentSearch.SearchQuery simple = ContentSearch.SearchQuery.parse("total due");
    check_int(simple.terms.size, 2, "query: words are separate terms");
    check(simple.terms[0].source == ContentSearch.SearchTermSource.ANY,
        "query: plain word has ANY source");
    check(simple.content_text() == "total due", "query: plain content text");

    ContentSearch.SearchQuery phrase = ContentSearch.SearchQuery.parse("\"total due\"");
    check_int(phrase.terms.size, 1, "query: quoted phrase stays one term");
    check(phrase.terms[0].text == "total due", "query: phrase keeps its space");
    check(phrase.content_text() == "total due", "query: phrase content text");

    ContentSearch.SearchQuery operators =
        ContentSearch.SearchQuery.parse("ocr:\"total due\" label:Dog invoice");
    check_int(operators.terms.size, 3, "query: operators parse into three terms");
    check(operators.terms[0].source == ContentSearch.SearchTermSource.OCR,
        "query: ocr operator source");
    check(operators.terms[0].text == "total due", "query: ocr operator phrase");
    check(operators.terms[1].source == ContentSearch.SearchTermSource.LABEL,
        "query: label operator source");
    check(operators.terms[1].text == "dog", "query: operator text is lowercased");
    check(operators.content_text() == "dog invoice",
        "query: OCR terms are removed from the label query (got %s)".printf(
        operators.content_text() ?? "null"));
    check(operators.has_ocr_terms(), "query: reports OCR terms");
    check(operators.has_label_terms(), "query: reports label terms");

    ContentSearch.SearchQuery ocr_only = ContentSearch.SearchQuery.parse("ocr:receipt");
    check(ocr_only.content_text() == null, "query: OCR-only query has no label text");

    ContentSearch.SearchQuery malformed = ContentSearch.SearchQuery.parse("\"unclosed");
    check_int(malformed.terms.size, 1, "query: unclosed quote is still a term");
    check(malformed.terms[0].text == "unclosed", "query: unclosed quote text");

    ContentSearch.SearchQuery empty = ContentSearch.SearchQuery.parse(null);
    check(!empty.has_any(), "query: null yields no terms");
}

int main() {
    test_normalize_query();
    test_search_query_operators();
    test_category_vocabulary_hash();
    test_sensitivity();
    test_int64_keys();
    test_float32_codec();
    test_search_index();
    test_scoring();

    stdout.printf("\n%d check(s), %d failure(s)\n", checks, failures);

    return (failures == 0) ? 0 : 1;
}
