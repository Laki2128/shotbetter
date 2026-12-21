/* SPDX-License-Identifier: GPL-3.0-or-later
 *
 * Pure-logic tests for SortedList binary search bounds.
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

private int64 int_comparator(void *a, void *b) {
    int av = (int) a;
    int bv = (int) b;
    if (av < bv)
        return -1;
    if (av > bv)
        return 1;
    return 0;
}

private int main(string[] args) {
    SortedList<int> empty = new SortedList<int>(int_comparator);
    check(empty.index_of(1) == -1, "empty list returns no match");

    SortedList<int> list = new SortedList<int>(int_comparator);
    list.add(1);
    list.add(3);
    list.add(5);

    check(list.index_of(1) == 0, "first item matches");
    check(list.index_of(3) == 1, "middle item matches");
    check(list.index_of(5) == 2, "last item matches");
    check(list.index_of(7) == -1, "item after the last returns no match");
    check(list.index_of(0) == -1, "item before the first returns no match");
    check(list.index_of(4) == -1, "missing item between entries returns no match");

    SortedList<int> single = new SortedList<int>(int_comparator);
    single.add(10);
    check(single.index_of(20) == -1, "single-item list after match returns no match");
    check(single.index_of(10) == 0, "single-item list matches");

    stdout.printf("\n%d checks, %d failures\n", checks, failures);
    return failures == 0 ? 0 : 1;
}
