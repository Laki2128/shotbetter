/* SPDX-License-Identifier: GPL-3.0-or-later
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

void assert_true(bool value, string message) {
    if (!value) {
        stderr.printf("FAIL: %s\n", message);
        Process.exit(1);
    }
}

static time_t local_time(int year, int month, int day, int hour = 12) {
    return (time_t) new GLib.DateTime.local(year, month, day, hour, 0, 0).to_unix();
}

int main(string[] args) {
    // Camera labels and canonical identities.
    assert_true(CameraInfo.get_display_label("Apple", "iPhone 15") == "Apple iPhone 15",
        "make and model are combined");
    assert_true(CameraInfo.get_display_label("Canon", "Canon EOS R5") == "Canon EOS R5",
        "repeated make is not duplicated");
    assert_true(CameraInfo.get_display_label("Canon", "Canon") == "Canon",
        "model equal to make is not duplicated");
    assert_true(CameraInfo.get_display_label("  Nikon\x00 ", " Z 6II\n") == "Nikon Z 6II",
        "padding, NULs and whitespace are cleaned up");
    assert_true(CameraInfo.get_key("Canon", "Canon EOS R5") ==
        CameraInfo.get_key("canon", "canon eos r5"), "camera keys ignore case and make duplication");
    assert_true(CameraInfo.get_key(null, null) == null, "empty camera metadata has no key");
    assert_true(CameraInfo.get_key("", "iPhone 15") != CameraInfo.get_key("Apple", "iPhone 15"),
        "missing and explicit makes remain distinct");

    SearchCamera? camera = SearchCamera.from_exif("Apple", "iPhone 15");
    assert_true(camera != null && camera.key == "apple iphone 15",
        "SearchCamera preserves the display label and key");

    // Typed dates use a strict day-first DD/MM/YYYY format.
    int parsed_year, parsed_month, parsed_day;
    assert_true(DateText.parse_dd_mm_yyyy("31/12/2024", out parsed_year,
        out parsed_month, out parsed_day), "padded DD/MM/YYYY date is accepted");
    assert_true(parsed_year == 2024 && parsed_month == 12 && parsed_day == 31,
        "DD/MM/YYYY components are parsed in day-first order");
    assert_true(DateText.parse_dd_mm_yyyy(" 1/2/2024 ", out parsed_year,
        out parsed_month, out parsed_day), "unpadded day and month are accepted with whitespace");
    assert_true(parsed_year == 2024 && parsed_month == 2 && parsed_day == 1,
        "unpadded date uses the same day-first order");
    assert_true(DateText.parse_dd_mm_yyyy("29/02/2024", out parsed_year,
        out parsed_month, out parsed_day), "leap day is accepted in a leap year");
    assert_true(!DateText.parse_dd_mm_yyyy("29/02/2023", out parsed_year,
        out parsed_month, out parsed_day), "leap day is rejected in a common year");
    assert_true(!DateText.parse_dd_mm_yyyy("31/04/2024", out parsed_year,
        out parsed_month, out parsed_day), "day beyond the month is rejected");
    assert_true(!DateText.parse_dd_mm_yyyy("00/01/2024", out parsed_year,
        out parsed_month, out parsed_day), "zero day is rejected");
    assert_true(!DateText.parse_dd_mm_yyyy("01/13/2024", out parsed_year,
        out parsed_month, out parsed_day), "month beyond December is rejected");
    assert_true(!DateText.parse_dd_mm_yyyy("01/01/24", out parsed_year,
        out parsed_month, out parsed_day), "two-digit year is rejected");
    assert_true(!DateText.parse_dd_mm_yyyy("2024-01-01", out parsed_year,
        out parsed_month, out parsed_day), "ISO separators are not accepted");
    assert_true(!DateText.parse_dd_mm_yyyy("01/01/2024 extra", out parsed_year,
        out parsed_month, out parsed_day), "trailing text is rejected");
    assert_true(!DateText.parse_dd_mm_yyyy("", out parsed_year,
        out parsed_month, out parsed_day), "empty date is rejected");
    assert_true(DateText.format_dd_mm_yyyy(2024, 2, 1) == "01/02/2024",
        "typed dates are displayed canonically as DD/MM/YYYY");

    // Date predicates use stored timestamps and local calendar days.
    SearchDate day = SearchDate.day_date(2024, 6, 8);
    time_t noon = local_time(2024, 6, 8);
    assert_true(day.matches(noon), "a day matches a time on that day");
    assert_true(!day.matches(local_time(2024, 6, 9)), "the following day is excluded");
    assert_true(!day.matches(0), "undated photos never match a date");
    assert_true(day.get_label() == "Jun 8, 2024", "day label is concise");

    SearchDate month = SearchDate.month_date(2024, 6);
    assert_true(month.matches(local_time(2024, 6, 1, 0)), "month includes its first day");
    assert_true(month.matches(local_time(2024, 6, 30, 23)), "month includes its last day");
    assert_true(!month.matches(local_time(2024, 7, 1, 0)), "month excludes the next month");
    assert_true(month.get_label() == "June 2024", "month label includes the year");

    SearchDate year = SearchDate.year_date(2024);
    assert_true(year.matches(local_time(2024, 1, 1, 0)), "year includes New Year's Day");
    assert_true(!year.matches(local_time(2023, 12, 31, 23)), "year excludes the previous year");

    SearchDate range = SearchDate.range_date(2024, 6, 8, 2024, 6, 23);
    assert_true(range.matches(local_time(2024, 6, 8, 0)), "range includes start day");
    assert_true(range.matches(local_time(2024, 6, 23, 23)), "range includes end day");
    assert_true(!range.matches(local_time(2024, 6, 7, 23)), "range excludes day before start");
    assert_true(!range.matches(local_time(2024, 6, 24, 0)), "range excludes day after end");
    assert_true(range.get_label() == "Jun 8–23, 2024", "same-month range label");
    assert_true(SearchDate.range_date(2024, 6, 30, 2024, 6, 1).get_key() ==
        SearchDate.range_date(2024, 6, 1, 2024, 6, 30).get_key(),
        "reversed range is normalized");
    assert_true(SearchDate.range_date(2023, 12, 30, 2024, 1, 2).get_label() ==
        "Dec 30, 2023 – Jan 2, 2024", "cross-year range label");

    // Relative predicates are resolved against the supplied "now".
    int64 now = (int64) local_time(2024, 6, 17, 15);
    assert_true(SearchDate.today().matches_at(local_time(2024, 6, 17, 1), now),
        "today matches the current local day");
    assert_true(!SearchDate.today().matches_at(local_time(2024, 6, 16), now),
        "today excludes yesterday");
    assert_true(SearchDate.yesterday().matches_at(local_time(2024, 6, 16, 23), now),
        "yesterday matches its local day");
    SearchDate last_seven = SearchDate.last_days(7);
    assert_true(last_seven.matches_at(local_time(2024, 6, 11, 0), now),
        "last 7 days includes the seventh day back");
    assert_true(!last_seven.matches_at(local_time(2024, 6, 10, 23), now),
        "last 7 days excludes the eighth day back");
    assert_true(last_seven.matches_at(local_time(2024, 6, 17, 23), now),
        "last 7 days includes today");
    assert_true(SearchDate.this_month().matches_at(local_time(2024, 6, 1, 0), now),
        "this month includes its first day");
    assert_true(!SearchDate.this_month().matches_at(local_time(2024, 5, 31, 23), now),
        "this month excludes the previous month");
    assert_true(SearchDate.this_year().matches_at(local_time(2024, 12, 31, 23), now),
        "this year includes its last day");
    assert_true(!SearchDate.this_year().matches_at(local_time(2023, 12, 31, 23), now),
        "this year excludes the previous year");

    // Date filters follow the display date preference for undated media.
    time_t stored_date = local_time(2024, 5, 10);
    time_t file_date = local_time(2024, 6, 12);
    assert_true(SearchDate.resolve_timestamp(stored_date, file_date, true) == stored_date,
        "a stored exposure time wins over the file date");
    assert_true(SearchDate.resolve_timestamp(0, file_date, true) == file_date,
        "undated media falls back to the file date when enabled");
    assert_true(SearchDate.resolve_timestamp(0, file_date, false) == 0,
        "undated media stays undated when the fallback is disabled");
    assert_true(SearchDate.resolve_timestamp(0, 0, true) == 0,
        "missing file dates stay undated");
    assert_true(SearchDate.this_month().matches_at(
        SearchDate.resolve_timestamp(0, file_date, true), now),
        "this month includes undated media via the file date fallback");

    // Snapshot identity, summaries and serialization.
    SearchQuerySnapshot snapshot = new SearchQuerySnapshot();
    snapshot.text = "  beach ";
    snapshot.scope = "everything";
    snapshot.cameras.add(SearchCamera.from_exif("Apple", "iPhone 15"));
    snapshot.dates.add(SearchDate.month_date(2024, 6));
    assert_true(snapshot.get_summary() == "beach · Apple iPhone 15 · June 2024",
        "summary joins text, camera and date labels");
    assert_true(!snapshot.is_empty(), "non-empty snapshot");
    assert_true(new SearchQuerySnapshot().is_empty(), "empty snapshot");

    SearchQuerySnapshot reordered = snapshot.copy();
    reordered.text = "BEACH";
    reordered.cameras.clear();
    reordered.cameras.add(SearchCamera.from_exif("Apple", "iPhone 15"));
    assert_true(snapshot.same_criteria(reordered),
        "deduplication ignores text case and token order");

    SearchQuerySnapshot? decoded = SearchQuerySnapshot.from_json(snapshot.to_json());
    assert_true(decoded != null, "snapshot JSON decodes");
    assert_true(decoded.get_summary() == snapshot.get_summary(), "decoded snapshot keeps criteria");
    assert_true(decoded.same_criteria(snapshot), "decoded snapshot has the same identity");

    // History deduplication, bound and JSON round-trip.
    SearchHistory history = new SearchHistory();
    for (int i = 0; i < SearchHistory.MAX_ENTRIES + 3; i++) {
        SearchQuerySnapshot entry = snapshot.copy();
        entry.text = "query %d".printf(i);
        history.record(entry);
    }
    assert_true(history.size() == SearchHistory.MAX_ENTRIES, "history is bounded");
    SearchQuerySnapshot? newest = history.get_entry(0);
    SearchQuerySnapshot? oldest = history.get_entry(history.size() - 1);
    bool newest_ok = false;
    if (newest != null)
        newest_ok = newest.text == "query 12";
    assert_true(newest_ok, "most recent entry is first");
    bool oldest_ok = false;
    if (oldest != null)
        oldest_ok = oldest.text == "query 3";
    assert_true(oldest_ok, "oldest entries are dropped");

    SearchQuerySnapshot duplicate = snapshot.copy();
    history.record(duplicate);
    assert_true(history.size() == SearchHistory.MAX_ENTRIES, "duplicate does not grow history");
    assert_true(history.get_entry(0).same_criteria(snapshot), "duplicate moves to the front");
    int matches = 0;
    for (int i = 0; i < history.size(); i++) {
        if (history.get_entry(i).same_criteria(snapshot))
            matches++;
    }
    assert_true(matches == 1, "history contains one copy of identical criteria");

    SearchHistory restored = SearchHistory.from_json(history.to_json());
    assert_true(restored.size() == history.size(), "history JSON keeps the entry count");
    SearchQuerySnapshot? restored_newest = restored.get_entry(0);
    SearchQuerySnapshot? original_newest = history.get_entry(0);
    bool restored_newest_ok = false;
    if (restored_newest != null && original_newest != null)
        restored_newest_ok = restored_newest.same_criteria(original_newest);
    assert_true(restored_newest_ok, "history JSON keeps the newest entry");
    bool restored_date_ok = false;
    if (restored_newest != null) {
        Gee.ArrayList<SearchDate> restored_dates = restored_newest.dates;
        if (restored_dates.size > 0) {
            SearchDate? first_date = restored_dates[0];
            if (first_date != null)
                restored_date_ok = first_date.get_key() == "month:2024-06";
        }
    }
    assert_true(restored_date_ok, "history JSON keeps date clauses");
    assert_true(SearchHistory.from_json("{not json").size() == 0, "malformed history is ignored");

    bool invalid_rejected = false;
    try {
        Json.Node? invalid_node = Json.from_string(
            "{\"kind\":\"day\",\"y\":2024,\"m\":2,\"d\":31}");
        if (invalid_node != null)
            invalid_rejected = SearchDate.from_json_object(invalid_node.get_object()) == null;
    } catch (Error err) {
        invalid_rejected = true;
    }
    assert_true(invalid_rejected, "invalid calendar dates in history are rejected");

    SearchQuerySnapshot relative_snapshot = new SearchQuerySnapshot();
    relative_snapshot.dates.add(SearchDate.last_days(7));
    SearchQuerySnapshot? relative_decoded =
        SearchQuerySnapshot.from_json(relative_snapshot.to_json());
    bool relative_ok = false;
    if (relative_decoded != null) {
        Gee.ArrayList<SearchDate> relative_dates = relative_decoded.dates;
        if (relative_dates.size == 1) {
            SearchDate? relative_date = relative_dates[0];
            if (relative_date != null)
                relative_ok = relative_date.get_key() == "last-days:7";
        }
    }
    assert_true(relative_ok, "relative date clauses survive history serialization");

    history.clear();
    assert_true(history.size() == 0, "clear empties history");

    print("Search query tests passed.\n");
    return 0;
}
