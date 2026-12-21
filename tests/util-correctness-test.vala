/* SPDX-License-Identifier: GPL-3.0-or-later
 *
 * Pure-logic tests for UTF-8 truncation and serialized buffer sizing.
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
    string? ascii = prepare_input_text("hello world", PrepareInputTextOptions.DEFAULT, 5);
    check(ascii == "hello", "ASCII text truncates at requested length");

    string? two_byte = prepare_input_text("aébc", PrepareInputTextOptions.DEFAULT, 2);
    check(two_byte == "a", "truncation does not split a two-byte character");
    check(two_byte != null && two_byte.validate(), "truncated two-byte result is valid UTF-8");

    string? exact = prepare_input_text("aébc", PrepareInputTextOptions.DEFAULT, 3);
    check(exact == "aé", "truncation ending after a multibyte character keeps it");

    string? four_byte = prepare_input_text("😀x", PrepareInputTextOptions.DEFAULT, 2);
    check(four_byte == "", "partial four-byte character is dropped");
    check(four_byte != null && four_byte.validate(), "truncated four-byte result is valid UTF-8");

    string? four_byte_whole = prepare_input_text("😀x", PrepareInputTextOptions.DEFAULT, 4);
    check(four_byte_whole == "😀", "whole four-byte character is kept");

    int count;
    check(SerializedArraySize.get_count(24, sizeof(int64), out count) && count == 3,
        "aligned size yields element count");
    check(!SerializedArraySize.get_count(17, sizeof(int64), out count) && count == 0,
        "unaligned size is rejected");
    check(!SerializedArraySize.get_count(0, sizeof(int64), out count) && count == 0,
        "zero size is rejected");
    check(!SerializedArraySize.get_count(-8, sizeof(int64), out count) && count == 0,
        "negative size is rejected");
    check(!SerializedArraySize.get_count((int) sizeof(int64), 0, out count) && count == 0,
        "zero element size is rejected");

    int64[] ids = { 42, -7, 1234567890123 };
    size_t raw_size = ids.length * sizeof(int64);
    uchar[] raw = new uchar[raw_size];
    Memory.copy(raw, ids, raw_size);
    check(SerializedArraySize.get_count((int) raw_size, sizeof(int64), out count) && count == 3,
        "round-trip buffer size is valid");
    int64[] decoded = new int64[count];
    Memory.copy(decoded, raw, (size_t) count * sizeof(int64));
    check(decoded[0] == 42 && decoded[1] == -7 && decoded[2] == 1234567890123,
        "round-trip preserves serialized values");

    stdout.printf("\n%d checks, %d failures\n", checks, failures);
    return failures == 0 ? 0 : 1;
}
