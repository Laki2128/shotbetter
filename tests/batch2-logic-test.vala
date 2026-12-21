/* SPDX-License-Identifier: GPL-3.0-or-later
 *
 * Pure-logic tests for selection restoration helpers.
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

int main(string[] args) {
    string[] keys = { "a", "b", "c" };
    check(SelectionRestore.index_of(keys, "b") == 1, "index: existing");
    check(SelectionRestore.index_of(keys, "z") == -1, "index: missing");
    check(SelectionRestore.contains(keys, "c"), "contains: present");
    check(!SelectionRestore.contains(keys, "d"), "contains: absent");

    string[] selected = { "c", "a", "z" };
    string[] available = { "a", "b", "c" };
    string[] kept = SelectionRestore.retained(selected, available);
    check(kept.length == 2 && kept[0] == "c" && kept[1] == "a",
        "retained: preserves selection order and drops missing");

    bool[] survives = { true, false, true, true };
    check(SelectionRestore.nearest_surviving_index(1, survives) == 2,
        "nearest surviving: prefers following entry on tie");
    check(SelectionRestore.nearest_surviving_index(2, survives) == 2,
        "nearest surviving: keeps surviving entry");
    bool[] only_left = { true, false, false };
    check(SelectionRestore.nearest_surviving_index(1, only_left) == 0,
        "nearest surviving: falls back to left entry");
    bool[] none = { false, false };
    check(SelectionRestore.nearest_surviving_index(0, none) == -1,
        "nearest surviving: none available");

    check(SelectionRestore.nearest_index(4, 3) == 2, "nearest index: clamps");
    check(SelectionRestore.nearest_index(-1, 3) == 0, "nearest index: no old selection");
    check(SelectionRestore.nearest_index(0, 0) == -1, "nearest index: empty list");

    stdout.printf("%d checks, %d failures\n", checks, failures);

    return failures == 0 ? 0 : 1;
}
