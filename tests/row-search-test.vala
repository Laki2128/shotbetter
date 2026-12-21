/* SPDX-License-Identifier: GPL-3.0-or-later
 *
 * Pure-logic tests for checkerboard row lookup.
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

private int main(string[] args) {
    int[] empty_tops = {};
    int[] empty_heights = {};
    check(RowSearch.find_row(0, empty_tops, empty_heights) == -1,
        "empty row list returns no row");

    int[] tops = { 10, 110, 210 };
    int[] heights = { 90, 90, 50 };
    check(RowSearch.find_row(0, tops, heights) == -1,
        "above the first row returns no row");
    check(RowSearch.find_row(10, tops, heights) == 0,
        "top edge of first row matches");
    check(RowSearch.find_row(100, tops, heights) == 0,
        "bottom edge of first row matches");
    check(RowSearch.find_row(105, tops, heights) == -1,
        "gap between rows returns no row");
    check(RowSearch.find_row(110, tops, heights) == 1,
        "second row matches");
    check(RowSearch.find_row(250, tops, heights) == 2,
        "last row matches");
    check(RowSearch.find_row(261, tops, heights) == -1,
        "below the last row returns no row");

    // A full number of items leaves a trailing null layout row (height -1).
    int[] exact_tops = { 10, 110, 0 };
    int[] exact_heights = { 90, 90, -1 };
    check(RowSearch.find_row(150, exact_tops, exact_heights) == 1,
        "row before a trailing null row matches");
    check(RowSearch.find_row(1000, exact_tops, exact_heights) == -1,
        "below a trailing null row returns no row instead of reading out of bounds");

    int[] gap_tops = { 10, 0, 210 };
    int[] gap_heights = { 90, -1, 50 };
    check(RowSearch.find_row(50, gap_tops, gap_heights) == 0,
        "row before an absent row matches");
    check(RowSearch.find_row(230, gap_tops, gap_heights) == 2,
        "row after an absent row matches");
    check(RowSearch.find_row(150, gap_tops, gap_heights) == -1,
        "absent row is skipped safely");

    stdout.printf("\n%d checks, %d failures\n", checks, failures);
    return failures == 0 ? 0 : 1;
}
