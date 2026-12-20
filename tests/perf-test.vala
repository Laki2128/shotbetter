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
 * Pure-logic performance probes used by tools/perf-bench.sh.
 *
 * These are not correctness tests.  They time the pieces the efficiency plan
 * touches (embedding scoring, row decode, duplicate lookup, keyword building
 * and the pairwise clustering pass) so a run before and after a phase can be
 * compared on the same machine.
 *
 * Compile with tests/perf-tests.sh; run the result with an optional photo
 * count argument.
 */

private int failures = 0;
private uint64 checksum = 0;

private void record(string name, int n, double seconds) {
    stdout.printf("perf %-24s n=%-7d ms=%10.2f\n", name, n, seconds * 1000.0);
}

private void mix(uint64 value) {
    // Keep computed values observable so the compiler cannot discard a probe.
    checksum = checksum * 31 + value;
}

private int64 now_usec() {
    return GLib.get_monotonic_time();
}

private double elapsed_ms(int64 started) {
    return (double) (GLib.get_monotonic_time() - started) / 1000.0;
}

private float[] make_vector(int dim, uint seed) {
    float[] vector = new float[dim];
    uint state = seed | 1;
    double norm = 0.0;
    for (int ctr = 0; ctr < dim; ctr++) {
        // Cheap deterministic pseudo-random values in [-1, 1].
        state = state * 1664525u + 1013904223u;
        float value = ((float) (state >> 8) / 8388608.0f) - 1.0f;
        vector[ctr] = value;
        norm += (double) value * value;
    }
    norm = Math.sqrt(norm);
    if (norm > 0.0) {
        for (int ctr = 0; ctr < dim; ctr++)
            vector[ctr] = (float) (vector[ctr] / norm);
    }
    return vector;
}

private void probe_embedding_search(int count, int dim) {
    int64 started = now_usec();
    ContentSearch.EmbeddingVectors data = new ContentSearch.EmbeddingVectors();
    data.model_id = "perf";
    data.dim = dim;
    data.count = count;
    data.photo_ids = new int64[count];
    data.vectors = new float[count * dim];
    for (int ctr = 0; ctr < count; ctr++) {
        data.photo_ids[ctr] = ctr + 1;
        float[] vector = make_vector(dim, (uint) ctr + 7);
        for (int d = 0; d < dim; d++)
            data.vectors[ctr * dim + d] = vector[d];
    }
    uint64 build_usec = (uint64) (GLib.get_monotonic_time() - started);
    stdout.printf("perf %-24s n=%-7d bytes=%10" + int64.FORMAT_MODIFIER + "d "
        + "ms=%10.2f\n", "embedding_build", count,
        (int64) (data.vectors.length * sizeof(float)), (double) build_usec / 1000.0);

    started = now_usec();
    ContentSearch.SearchIndex index = new ContentSearch.SearchIndex();
    index.install(data);
    record("index_install", count, (double) (GLib.get_monotonic_time() - started) / 1000000.0);

    float[] query = make_vector(dim, 424242);
    started = now_usec();
    ContentSearch.ScoreSnapshot? snapshot = index.score(query);
    record("index_score", count, (double) (GLib.get_monotonic_time() - started) / 1000000.0);
    if (snapshot == null) {
        failures++;
        stderr.printf("FAIL - index_score returned no snapshot\n");
        return;
    }
    mix((uint64) snapshot.scores.length);

    started = now_usec();
    ContentSearch.ScoredSelection selection = ContentSearch.select_matches(
        snapshot, ContentSearch.Sensitivity.BALANCED);
    record("select_matches", snapshot.scores.length, elapsed_ms(started) / 1000.0);
    mix((uint64) selection.results.size);

    started = now_usec();
    ContentSearch.ScoredSelection broad = ContentSearch.select_matches(
        snapshot, ContentSearch.Sensitivity.BROAD);
    record("select_matches_broad", snapshot.scores.length, elapsed_ms(started) / 1000.0);
    mix((uint64) broad.results.size);
}

private struct DecodedRow {
    public int64 id;
    public string filename;
    public int width;
    public int height;
    public int64 filesize;
    public int64 timestamp;
    public int64 exposure_time;
    public int orientation;
    public int64 import_id;
    public int64 event_id;
    public string? transformations;
    public string? md5;
    public string? thumbnail_md5;
    public string? exif_md5;
    public int64 time_created;
    public int64 flags;
    public int rating;
    public int file_format;
    public string? title;
    public string? backlinks;
    public int64 time_reimported;
    public int64 editable_id;
    public int metadata_dirty;
}

private Sqlite.Database open_memory(out bool ok) {
    Sqlite.Database database;
    ok = Sqlite.Database.open(":memory:", out database) == Sqlite.OK;
    return database;
}

private void probe_row_decode(int count) {
    bool ok;
    Sqlite.Database database = open_memory(out ok);
    if (!ok) {
        failures++;
        stderr.printf("FAIL - could not open in-memory sqlite database\n");
        return;
    }

    string create = "CREATE TABLE PhotoTable (id INTEGER PRIMARY KEY, filename TEXT, "
        + "width INTEGER, height INTEGER, filesize INTEGER, timestamp INTEGER, "
        + "exposure_time INTEGER, orientation INTEGER, import_id INTEGER, event_id INTEGER, "
        + "transformations TEXT, md5 TEXT, thumbnail_md5 TEXT, exif_md5 TEXT, "
        + "time_created INTEGER, flags INTEGER, rating INTEGER, file_format INTEGER, "
        + "title TEXT, backlinks TEXT, time_reimported INTEGER, editable_id INTEGER, "
        + "metadata_dirty INTEGER)";
    if (database.exec(create) != Sqlite.OK) {
        failures++;
        stderr.printf("FAIL - row decode schema: %s\n", database.errmsg());
        return;
    }

    int64 started = now_usec();
    database.exec("BEGIN");
    Sqlite.Statement insert;
    database.prepare_v2("INSERT INTO PhotoTable (filename, width, height, filesize, timestamp, "
        + "exposure_time, orientation, import_id, event_id, md5, thumbnail_md5, exif_md5, "
        + "time_created, flags, rating, file_format, title, editable_id, metadata_dirty) "
        + "VALUES (?, 4000, 3000, 123456, ?, ?, 1, 1, 1, ?, ?, ?, ?, 0, 0, 2, ?, -1, 0)",
        -1, out insert);
    for (int ctr = 0; ctr < count; ctr++) {
        string name = "/tmp/perf/photo_%06d.jpg".printf(ctr);
        insert.reset();
        insert.bind_text(1, name);
        insert.bind_int64(2, 1300000000 + ctr);
        insert.bind_int64(3, 1300000000 + ctr);
        insert.bind_text(4, "%032x".printf(ctr));
        insert.bind_text(5, "%032x".printf(ctr + 1));
        insert.bind_text(6, "%032x".printf(ctr + 2));
        insert.bind_int64(7, 1300000000);
        insert.bind_text(8, "Perf photo %d".printf(ctr));
        insert.step();
    }
    database.exec("COMMIT");
    record("row_insert", count, elapsed_ms(started) / 1000.0);

    started = now_usec();
    Sqlite.Statement select;
    database.prepare_v2("SELECT id, filename, width, height, filesize, timestamp, exposure_time, "
        + "orientation, import_id, event_id, transformations, md5, thumbnail_md5, exif_md5, "
        + "time_created, flags, rating, file_format, title, backlinks, time_reimported, "
        + "editable_id, metadata_dirty FROM PhotoTable", -1, out select);
    int rows = 0;
    while (select.step() == Sqlite.ROW) {
        DecodedRow row = DecodedRow();
        row.id = select.column_int64(0);
        row.filename = select.column_text(1);
        row.width = select.column_int(2);
        row.height = select.column_int(3);
        row.filesize = select.column_int64(4);
        row.timestamp = select.column_int64(5);
        row.exposure_time = select.column_int64(6);
        row.orientation = select.column_int(7);
        row.import_id = select.column_int64(8);
        row.event_id = select.column_int64(9);
        row.transformations = select.column_text(10);
        row.md5 = select.column_text(11);
        row.thumbnail_md5 = select.column_text(12);
        row.exif_md5 = select.column_text(13);
        row.time_created = select.column_int64(14);
        row.flags = select.column_int64(15);
        row.rating = select.column_int(16);
        row.file_format = select.column_int(17);
        row.title = select.column_text(18);
        row.backlinks = select.column_text(19);
        row.time_reimported = select.column_int64(20);
        row.editable_id = select.column_int64(21);
        row.metadata_dirty = select.column_int(22);
        mix((uint64) row.id);
        rows++;
    }
    record("row_decode", rows, elapsed_ms(started) / 1000.0);
    mix((uint64) rows);
}

private void probe_duplicate_lookup(int count) {
    bool ok;
    Sqlite.Database database = open_memory(out ok);
    if (!ok) {
        failures++;
        stderr.printf("FAIL - could not open in-memory sqlite database\n");
        return;
    }

    database.exec("CREATE TABLE indexed (id INTEGER PRIMARY KEY, md5 TEXT)");
    database.exec("CREATE INDEX indexed_md5 ON indexed (md5)");
    database.exec("CREATE TABLE unindexed (id INTEGER PRIMARY KEY, md5 TEXT)");
    database.exec("BEGIN");
    Sqlite.Statement insert_indexed;
    Sqlite.Statement insert_unindexed;
    database.prepare_v2("INSERT INTO indexed (md5) VALUES (?)", -1, out insert_indexed);
    database.prepare_v2("INSERT INTO unindexed (md5) VALUES (?)", -1, out insert_unindexed);
    for (int ctr = 0; ctr < count; ctr++) {
        string value = "%032x".printf(ctr);
        insert_indexed.reset();
        insert_indexed.bind_text(1, value);
        insert_indexed.step();
        insert_unindexed.reset();
        insert_unindexed.bind_text(1, value);
        insert_unindexed.step();
    }
    database.exec("COMMIT");

    int lookups = int.min(count, 20000);
    int64 started = now_usec();
    Sqlite.Statement select_indexed;
    database.prepare_v2("SELECT id FROM indexed WHERE md5=?", -1, out select_indexed);
    for (int ctr = 0; ctr < lookups; ctr++) {
        string value = "%032x".printf(ctr);
        select_indexed.reset();
        select_indexed.bind_text(1, value);
        if (select_indexed.step() == Sqlite.ROW)
            mix((uint64) select_indexed.column_int64(0));
    }
    record("duplicate_indexed", lookups, elapsed_ms(started) / 1000.0);

    started = now_usec();
    Sqlite.Statement select_unindexed;
    database.prepare_v2("SELECT id FROM unindexed WHERE md5=?", -1, out select_unindexed);
    for (int ctr = 0; ctr < lookups; ctr++) {
        string value = "%032x".printf(ctr);
        select_unindexed.reset();
        select_unindexed.bind_text(1, value);
        if (select_unindexed.step() == Sqlite.ROW)
            mix((uint64) select_unindexed.column_int64(0));
    }
    record("duplicate_unindexed", lookups, elapsed_ms(started) / 1000.0);
}

private void probe_keyword_build(int count) {
    int64 started = now_usec();
    for (int ctr = 0; ctr < count; ctr++) {
        string title = "Holiday photo %d".printf(ctr);
        string basename = "IMG_%06d.JPG".printf(ctr);
        string extra = (ctr % 10 == 0) ? "Alice Bob Paris 2024" : "";
        // Mirrors MediaDataRepresentation.update_indexable_keywords: title,
        // basename and per-source extra text, lowercased and split on space.
        string lower = (title + " " + basename + " " + extra).down();
        string[] words = lower.split(" ");
        for (int w = 0; w < words.length; w++)
            mix((uint64) words[w].length);
    }
    record("keyword_build", count, elapsed_ms(started) / 1000.0);
}

private void probe_clustering(int count, int dim) {
    // Proxy for the pairwise pass in People.Clustering: build the vectors and
    // compute every pair similarity.  Phase 3.7 replaces the real path, so the
    // proxy keeps the same shape for before/after comparison.
    float[] vectors = new float[count * dim];
    for (int ctr = 0; ctr < count; ctr++) {
        float[] vector = make_vector(dim, (uint) ctr + 99);
        for (int d = 0; d < dim; d++)
            vectors[ctr * dim + d] = vector[d];
    }

    int64 started = now_usec();
    double total = 0.0;
    for (int a = 0; a < count; a++) {
        for (int b = a + 1; b < count; b++) {
            double score = 0.0;
            for (int d = 0; d < dim; d++)
                score += (double) vectors[a * dim + d] * vectors[b * dim + d];
            total += score;
        }
    }
    record("clustering_pairwise", count, elapsed_ms(started) / 1000.0);
    mix((uint64) (total * 1000000.0));
}

public static int main(string[] args) {
    int count = 50000;
    if (args.length > 1) {
        int parsed = int.parse(args[1]);
        if (parsed > 0)
            count = parsed;
    }

    stdout.printf("perf catalogue n=%d\n", count);
    probe_row_decode(count);
    probe_duplicate_lookup(count);
    probe_keyword_build(count);
    probe_embedding_search(count, 512);
    probe_clustering(int.min(count, 2000), 128);
    stdout.printf("perf checksum=%" + uint64.FORMAT_MODIFIER + "x\n", checksum);

    if (failures > 0) {
        stderr.printf("perf probes failed: %d\n", failures);
        return 1;
    }
    return 0;
}
