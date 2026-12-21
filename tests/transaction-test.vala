/* SPDX-License-Identifier: GPL-3.0-or-later
 *
 * SQLite tests for nested transaction savepoints.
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

private int count_rows(Sqlite.Database db) {
    Sqlite.Statement stmt;
    int res = db.prepare_v2("SELECT COUNT(*) FROM items", -1, out stmt);
    if (res != Sqlite.OK)
        return -1;
    res = stmt.step();
    if (res != Sqlite.ROW)
        return -1;
    return stmt.column_int(0);
}

private int insert_item(Sqlite.Database db, int value) {
    return db.exec("INSERT INTO items VALUES (%d)".printf(value));
}

private int main(string[] args) {
    Sqlite.Database db;
    int res = Sqlite.Database.open_v2(":memory:", out db,
        Sqlite.OPEN_READWRITE | Sqlite.OPEN_CREATE, null);
    if (res != Sqlite.OK) {
        stderr.printf("FAIL - unable to open in-memory database\n");
        return 1;
    }

    check(db.exec("CREATE TABLE items (value INTEGER)") == Sqlite.OK, "test table created");

    TransactionManager manager = new TransactionManager(db);
    check(manager.depth == 0, "initial depth is zero");
    check(manager.commit() != Sqlite.OK && manager.depth == 0,
        "commit without transaction fails without nesting depth");
    check(manager.rollback() != Sqlite.OK && manager.depth == 0,
        "rollback without transaction fails without nesting depth");

    check(manager.begin() == Sqlite.OK && manager.depth == 1, "outer transaction begins");
    check(insert_item(db, 1) == Sqlite.OK, "outer insert succeeds");

    check(manager.begin() == Sqlite.OK && manager.depth == 2, "inner transaction begins");
    check(insert_item(db, 2) == Sqlite.OK, "inner insert succeeds");
    check(manager.rollback() == Sqlite.OK && manager.depth == 1,
        "inner rollback returns to outer depth");
    check(count_rows(db) == 1, "inner rollback discards only inner insert");

    check(manager.begin() == Sqlite.OK && manager.depth == 2, "second inner transaction begins");
    check(insert_item(db, 3) == Sqlite.OK, "second inner insert succeeds");
    check(manager.commit() == Sqlite.OK && manager.depth == 1,
        "inner commit returns to outer depth");
    check(count_rows(db) == 2, "inner commit keeps its insert");
    check(manager.commit() == Sqlite.OK && manager.depth == 0, "outer commit completes");
    check(count_rows(db) == 2, "outer commit persists nested work");

    // Three levels: rolling back the deepest level must leave the middle level intact.
    check(manager.begin() == Sqlite.OK, "outer transaction begins for deep nesting");
    check(insert_item(db, 4) == Sqlite.OK, "depth 1 insert succeeds");
    check(manager.begin() == Sqlite.OK, "depth 2 begins");
    check(insert_item(db, 5) == Sqlite.OK, "depth 2 insert succeeds");
    check(manager.begin() == Sqlite.OK, "depth 3 begins");
    check(insert_item(db, 6) == Sqlite.OK, "depth 3 insert succeeds");
    check(manager.rollback() == Sqlite.OK && manager.depth == 2,
        "depth 3 rollback returns to depth 2");
    check(count_rows(db) == 4, "depth 3 rollback removes only depth 3 insert");
    check(manager.commit() == Sqlite.OK && manager.depth == 1,
        "depth 2 commit merges into outer");
    check(manager.rollback() == Sqlite.OK && manager.depth == 0,
        "outer rollback after nested commit completes");
    check(count_rows(db) == 2, "outer rollback discards all work from that transaction");
    check(manager.begin() == Sqlite.OK && manager.depth == 1,
        "new transaction begins after rollback");
    check(manager.commit() == Sqlite.OK && manager.depth == 0,
        "new transaction commits after depth reset");

    // A failed outer COMMIT leaves the transaction open; keep the nesting
    // depth so a following rollback can still close it.
    check(db.exec("PRAGMA foreign_keys=ON") == Sqlite.OK, "foreign keys enabled");
    check(db.exec("CREATE TABLE parent (id INTEGER PRIMARY KEY)") == Sqlite.OK,
        "parent table created");
    check(db.exec("CREATE TABLE child (parent_id INTEGER REFERENCES parent(id) "
        + "DEFERRABLE INITIALLY DEFERRED)") == Sqlite.OK, "child table created");
    check(manager.begin() == Sqlite.OK && manager.depth == 1,
        "transaction with deferred violation begins");
    check(insert_item(db, 10) == Sqlite.OK, "existing table insert succeeds");
    check(db.exec("INSERT INTO child VALUES (999)") == Sqlite.OK,
        "deferred foreign-key child insert succeeds");
    int commit_res = manager.commit();
    check(commit_res != Sqlite.OK && manager.depth == 1,
        "failed commit keeps nesting depth");
    check(manager.rollback() == Sqlite.OK && manager.depth == 0,
        "rollback closes transaction after failed commit");

    check(manager.depth == 0, "depth is zero after all transactions");

    db = null;

    stdout.printf("\n%d checks, %d failures\n", checks, failures);
    return failures == 0 ? 0 : 1;
}
