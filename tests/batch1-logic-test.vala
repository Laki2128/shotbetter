/* SPDX-License-Identifier: GPL-3.0-or-later
 *
 * Pure-logic tests for Batch 1 state-safety helpers.
 */

private int failures = 0;
private int checks = 0;

private void check(bool condition, string what) {
    checks++;
    if (condition)
        stdout.printf("ok   - %s\n", what);
    else {
        failures++;
        stderr.printf("FAIL - %s\n", what);
    }
}

private void test_settings() {
    check(SettingsRules.resolve_int(true, 0, 42) == 0,
        "stored integer zero is preserved");
    check(SettingsRules.resolve_int(false, 0, 42) == 42,
        "missing integer uses default");
    check(SettingsRules.resolve_double(true, 0.0, 1.5) == 0.0,
        "stored double zero is preserved");
    check(SettingsRules.resolve_double(false, 0.0, 1.5) == 1.5,
        "missing double uses default");
}

private void test_date_adjust() {
    check(DateAdjust.shift_for(1000, 100) == 900, "date shift is relative");
    check(DateAdjust.shift_for(100, 1000) == -900, "negative date shift is relative");
    check(DateAdjust.batch_target(0, 500, true, 1700000000) == 1700000000,
        "undated first photo uses absolute target");
    check(DateAdjust.batch_target(100, 50, false, 0) == 150,
        "dated first photo keeps relative target");
    check(DateAdjust.adjusted_time(50, 20, true, 999) == 70,
        "dated photo shifts with relativity");
    check(DateAdjust.adjusted_time(0, 20, true, 999) == 999,
        "undated photo receives batch target");
    check(DateAdjust.adjusted_time(50, 20, false, 999) == 999,
        "batch set-all receives batch target");
}

private void test_pan_geometry() {
    int sx, sy, dx, dy, w, h;
    check(PanGeometry.compute_copy_rects(100, 100, 200, 150, 150, 120, 200, 150,
        out sx, out sy, out dx, out dy, out w, out h),
        "overlapping pan rectangles intersect");
    check(sx == 50 && sy == 20 && dx == 0 && dy == 0 && w == 150 && h == 130,
        "pan intersection maps source and destination correctly");
    check(!PanGeometry.compute_copy_rects(0, 0, 100, 100, 200, 0, 100, 100,
        out sx, out sy, out dx, out dy, out w, out h),
        "disjoint horizontal pan has no overlap");
    check(!PanGeometry.compute_copy_rects(0, 0, 100, 100, 0, 200, 100, 100,
        out sx, out sy, out dx, out dy, out w, out h),
        "disjoint vertical pan has no overlap");
    check(PanGeometry.compute_copy_rects(0, 0, 100, 100, 0, 0, 100, 100,
        out sx, out sy, out dx, out dy, out w, out h)
        && sx == 0 && sy == 0 && dx == 0 && dy == 0 && w == 100 && h == 100,
        "identical pan rectangles copy the whole view");
    check(PanGeometry.compute_copy_rects(100, 100, 100, 100, 50, 100, 100, 100,
        out sx, out sy, out dx, out dy, out w, out h)
        && sx == 0 && sy == 0 && dx == 50 && dy == 0 && w == 50 && h == 100,
        "negative pan offset maps destination correctly");
}

private void test_schema_and_ocr() {
    check(SchemaUpgrade.should_remove_legacy_ocr(17), "schema 17 drops legacy OCR");
    check(!SchemaUpgrade.should_remove_legacy_ocr(18), "schema 18 preserves OCR");
    check(!SchemaUpgrade.should_remove_legacy_ocr(19), "schema 19 preserves OCR");
    check(!SchemaUpgrade.should_remove_legacy_ocr(20), "schema 20 preserves OCR");

    check(OcrResultPolicy.should_store_result(false, false, true),
        "successful empty OCR result is recorded");
    check(!OcrResultPolicy.should_store_result(false, true, true),
        "failed OCR result is not recorded");
    check(!OcrResultPolicy.should_store_result(false, false, false),
        "unsupported OCR result is not recorded");
    check(!OcrResultPolicy.should_store_result(true, false, true),
        "cancelled OCR result is not recorded");
}

private void test_wal_checkpoint() {
    string path = Path.build_filename(Environment.get_tmp_dir(),
        "shotbetter-batch1-wal-%s.db".printf(get_real_time().to_string()));
    Sqlite.Database db;
    int res = Sqlite.Database.open_v2(path, out db,
        Sqlite.OPEN_READWRITE | Sqlite.OPEN_CREATE, null);
    check(res == Sqlite.OK, "WAL test database opens");
    if (res != Sqlite.OK)
        return;

    int busy = -1, log_frames = -1, checkpointed = -1;
    check(!WalCheckpoint.checkpoint(null, out busy, out log_frames, out checkpointed)
        && busy == -1, "checkpoint rejects a null database");

    db.exec("PRAGMA journal_mode=WAL");
    db.exec("CREATE TABLE t (x INTEGER)");
    db.exec("INSERT INTO t VALUES (1)");
    check(WalCheckpoint.checkpoint(db, out busy, out log_frames, out checkpointed)
        && busy == 0, "WAL checkpoint reports a successful non-busy result");

    Sqlite.Database reader;
    check(Sqlite.Database.open_v2(path, out reader, Sqlite.OPEN_READWRITE, null) == Sqlite.OK,
        "second WAL connection opens");
    reader.exec("BEGIN TRANSACTION");
    reader.exec("SELECT * FROM t");
    db.exec("INSERT INTO t VALUES (2)");
    check(!WalCheckpoint.checkpoint(db, out busy, out log_frames, out checkpointed)
        && busy != 0, "WAL checkpoint reports busy when a reader blocks truncation");
    reader.exec("ROLLBACK TRANSACTION");
    reader = null;

    db = null;
    FileUtils.remove(path);
    FileUtils.remove(path + "-wal");
    FileUtils.remove(path + "-shm");
}

private int main(string[] args) {
    test_settings();
    test_date_adjust();
    test_pan_geometry();
    test_schema_and_ocr();
    test_wal_checkpoint();

    stdout.printf("\n%d checks, %d failures\n", checks, failures);
    return failures == 0 ? 0 : 1;
}
