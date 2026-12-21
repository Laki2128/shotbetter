/* SPDX-License-Identifier: GPL-3.0-or-later
 *
 * SQLite tests for the shared keyed-photo ledger table base.
 */

private int failures = 0;
private int checks = 0;
private int64 clock_value = 100;

private void check(bool condition, string what) {
    checks++;
    if (condition)
        stdout.printf("ok   - %s\n", what);
    else {
        failures++;
        stderr.printf("FAIL - %s\n", what);
    }
}

// Minimal stand-ins for symbols referenced by DatabaseTable that this test
// does not exercise.
private ulong now_sec() {
    clock_value++;
    return (ulong) clock_value;
}

namespace Db {
    public const string IN_MEMORY_NAME = ":memory:";
}

namespace Backup {
    public static bool copy_file(File source, File destination, out string? error_message) {
        error_message = null;
        return true;
    }
}

public class AppWindow : Object {
    public static void panic(string message) {
        error("%s", message);
    }
}

public class Int64Keys {
#if GEE_0_8
    public static uint hash(int64? key) {
        return (uint) (key ?? 0);
    }

    public static bool equal(int64? a, int64? b) {
        return (a ?? 0) == (b ?? 0);
    }
#else
    public static uint hash(void *key) {
        return (uint) (*(int64*) key);
    }

    public static bool equal(void *a, void *b) {
        return *(int64*) a == *(int64*) b;
    }
#endif
}

private class TestLedger : KeyedPhotoLedgerTable {
    public TestLedger() {
        base("TestLedger", "key_name", "made_at", "TestLedgerKeyIndex", "key_name");
    }

    public void mark(int64 photo_id, string key) throws DatabaseError {
        mark_keyed(photo_id, key, "TestLedger.mark");
    }

    public new void remove_for_photo(int64 photo_id) throws DatabaseError {
        base.remove_for_photo(photo_id);
    }

    public new void remove_all() throws DatabaseError {
        base.remove_all();
    }
}

private int main(string[] args) {
    DatabaseTable.init(Db.IN_MEMORY_NAME);
    TestLedger ledger = new TestLedger();

    check(!ledger.is_keyed(1, "a"), "unmarked key is absent");
    check(ledger.count_rows() == 0, "empty ledger counts zero");

    try {
        ledger.mark(1, "a");
        ledger.mark(1, "b");
        ledger.mark(2, "a");
    } catch (DatabaseError err) {
        stderr.printf("FAIL - marking rows: %s\n", err.message);
        return 1;
    }

    check(ledger.is_keyed(1, "a"), "marked key is present");
    check(ledger.is_keyed(1, "b"), "second key for same photo is present");
    check(!ledger.is_keyed(2, "b"), "unmarked key on another photo is absent");
    check(ledger.count_rows() == 3, "count rows matches inserted rows");

    Gee.HashSet<int64?> ids = ledger.get_keyed_photo_ids("a");
    check(ids.size == 2 && ids.contains(1) && ids.contains(2),
        "photo ids for a key include all matching photos");
    check(ledger.get_latest_key() == "a", "latest key follows insertion order");

    // Re-marking replaces the row instead of duplicating it.
    try {
        ledger.mark(1, "a");
    } catch (DatabaseError err) {
        stderr.printf("FAIL - replacing row: %s\n", err.message);
        return 1;
    }
    check(ledger.count_rows() == 3, "re-marking does not duplicate rows");
    check(ledger.get_latest_key() == "a", "re-marked key becomes latest");

    try {
        ledger.remove_for_photo(1);
    } catch (DatabaseError err) {
        stderr.printf("FAIL - removing rows for photo: %s\n", err.message);
        return 1;
    }
    check(!ledger.is_keyed(1, "a") && !ledger.is_keyed(1, "b"),
        "remove for photo removes every key for that photo");
    check(ledger.is_keyed(2, "a") && ledger.count_rows() == 1,
        "remove for photo keeps other photos");

    try {
        ledger.remove_all();
    } catch (DatabaseError err) {
        stderr.printf("FAIL - removing all: %s\n", err.message);
        return 1;
    }
    check(ledger.count_rows() == 0, "remove all clears the ledger");
    check(ledger.get_latest_key() == null, "empty ledger has no latest key");

    DatabaseTable.terminate();

    stdout.printf("\n%d checks, %d failures\n", checks, failures);
    return failures == 0 ? 0 : 1;
}
