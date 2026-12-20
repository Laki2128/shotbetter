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

// Structured search criteria used by camera/date search tokens and the recent
// search history.  This file deliberately has no GTK dependencies so it can be
// compiled by the pure-logic test suite.

public class SearchCamera : Object {
    public string key { get; private set; }
    public string label { get; private set; }

    public SearchCamera(string key, string label) {
        this.key = key;
        this.label = label;
    }

    public static SearchCamera? from_exif(string? make, string? model) {
        string? key = CameraInfo.get_key(make, model);
        string? label = CameraInfo.get_display_label(make, model);
        if (key == null || label == null)
            return null;

        return new SearchCamera(key, label);
    }

    public SearchCamera copy() {
        return new SearchCamera(key, label);
    }
}

// Day-first date text accepted by the date choosers.  This deliberately does
// not depend on the user's locale: the fields are labelled DD/MM/YYYY.
public class DateText : Object {
    public static bool parse_dd_mm_yyyy(string text, out int year, out int month,
        out int day) {
        year = 0;
        month = 0;
        day = 0;

        string[] parts = text.strip().split("/");
        if (parts.length != 3)
            return false;

        int parsed_day = 0, parsed_month = 0, parsed_year = 0;
        if (!parse_number(parts[0], 1, 2, out parsed_day) ||
            !parse_number(parts[1], 1, 2, out parsed_month) ||
            !parse_number(parts[2], 4, 4, out parsed_year))
            return false;

        if (parsed_year < 1 || parsed_year > 9999 ||
            parsed_month < 1 || parsed_month > 12 ||
            parsed_day < 1 || parsed_day > days_in_month(parsed_year, parsed_month))
            return false;

        year = parsed_year;
        month = parsed_month;
        day = parsed_day;
        return true;
    }

    public static string format_dd_mm_yyyy(int year, int month, int day) {
        return "%02d/%02d/%04d".printf(day, month, year);
    }

    private static bool parse_number(string part, int min_digits, int max_digits,
        out int value) {
        value = 0;
        if (part.length < min_digits || part.length > max_digits)
            return false;

        int parsed = 0;
        for (int i = 0; i < part.length; i++) {
            char c = part[i];
            if (c < '0' || c > '9')
                return false;
            parsed = parsed * 10 + (c - '0');
        }

        value = parsed;
        return true;
    }

    private static int days_in_month(int year, int month) {
        switch (month) {
            case 2:
                return is_leap_year(year) ? 29 : 28;

            case 4:
            case 6:
            case 9:
            case 11:
                return 30;

            default:
                return 31;
        }
    }

    private static bool is_leap_year(int year) {
        return (year % 4 == 0 && year % 100 != 0) || year % 400 == 0;
    }
}

public class SearchDate : Object {
    public enum Kind {
        DAY,
        MONTH,
        YEAR,
        RANGE,
        RELATIVE_DAY,
        LAST_DAYS,
        THIS_MONTH,
        THIS_YEAR
    }

    public Kind kind { get; private set; }
    public int year { get; private set; }
    public int month { get; private set; }
    public int day { get; private set; }
    public int end_year { get; private set; }
    public int end_month { get; private set; }
    public int end_day { get; private set; }
    // Day offset for RELATIVE_DAY (Today = 0, Yesterday = -1), or the number of
    // days for LAST_DAYS.
    public int amount { get; private set; }

    private SearchDate(Kind kind) {
        this.kind = kind;
    }

    public static SearchDate day_date(int year, int month, int day) {
        SearchDate result = new SearchDate(Kind.DAY);
        result.year = year;
        result.month = month;
        result.day = day;
        return result;
    }

    public static SearchDate month_date(int year, int month) {
        SearchDate result = new SearchDate(Kind.MONTH);
        result.year = year;
        result.month = month;
        return result;
    }

    public static SearchDate year_date(int year) {
        SearchDate result = new SearchDate(Kind.YEAR);
        result.year = year;
        return result;
    }

    public static SearchDate range_date(int start_year, int start_month, int start_day,
        int end_year, int end_month, int end_day) {
        SearchDate result = new SearchDate(Kind.RANGE);
        if (compare_dates(start_year, start_month, start_day,
            end_year, end_month, end_day) > 0) {
            result.year = end_year;
            result.month = end_month;
            result.day = end_day;
            result.end_year = start_year;
            result.end_month = start_month;
            result.end_day = start_day;
        } else {
            result.year = start_year;
            result.month = start_month;
            result.day = start_day;
            result.end_year = end_year;
            result.end_month = end_month;
            result.end_day = end_day;
        }
        return result;
    }

    public static SearchDate today() {
        SearchDate result = new SearchDate(Kind.RELATIVE_DAY);
        result.amount = 0;
        return result;
    }

    public static SearchDate yesterday() {
        SearchDate result = new SearchDate(Kind.RELATIVE_DAY);
        result.amount = -1;
        return result;
    }

    public static SearchDate last_days(int days) {
        SearchDate result = new SearchDate(Kind.LAST_DAYS);
        result.amount = days < 1 ? 1 : days;
        return result;
    }

    public static SearchDate this_month() {
        return new SearchDate(Kind.THIS_MONTH);
    }

    public static SearchDate this_year() {
        return new SearchDate(Kind.THIS_YEAR);
    }

    private static int compare_dates(int y1, int m1, int d1, int y2, int m2, int d2) {
        if (y1 != y2)
            return y1 < y2 ? -1 : 1;
        if (m1 != m2)
            return m1 < m2 ? -1 : 1;
        if (d1 != d2)
            return d1 < d2 ? -1 : 1;
        return 0;
    }

    public string get_key() {
        switch (kind) {
            case Kind.DAY:
                return "day:%04d-%02d-%02d".printf(year, month, day);

            case Kind.MONTH:
                return "month:%04d-%02d".printf(year, month);

            case Kind.YEAR:
                return "year:%04d".printf(year);

            case Kind.RANGE:
                return "range:%04d-%02d-%02d..%04d-%02d-%02d".printf(
                    year, month, day, end_year, end_month, end_day);

            case Kind.RELATIVE_DAY:
                return "relative-day:%d".printf(amount);

            case Kind.LAST_DAYS:
                return "last-days:%d".printf(amount);

            case Kind.THIS_MONTH:
                return "this-month";

            case Kind.THIS_YEAR:
                return "this-year";
        }

        return "";
    }

    private static string month_name(int year, int month) {
        return new GLib.DateTime.local(year, month, 1, 0, 0, 0).format("%B");
    }

    private static string month_abbreviation(int year, int month) {
        return new GLib.DateTime.local(year, month, 1, 0, 0, 0).format("%b");
    }

    public string get_label() {
        switch (kind) {
            case Kind.DAY:
                return "%s %d, %d".printf(month_abbreviation(year, month), day, year);

            case Kind.MONTH:
                return "%s %d".printf(month_name(year, month), year);

            case Kind.YEAR:
                return "%d".printf(year);

            case Kind.RANGE:
                if (year == end_year && month == end_month) {
                    if (day == end_day)
                        return "%s %d, %d".printf(month_abbreviation(year, month), day, year);

                    return "%s %d–%d, %d".printf(month_abbreviation(year, month),
                        day, end_day, year);
                }

                if (year == end_year) {
                    return "%s %d – %s %d, %d".printf(
                        month_abbreviation(year, month), day,
                        month_abbreviation(end_year, end_month), end_day, year);
                }

                return "%s %d, %d – %s %d, %d".printf(
                    month_abbreviation(year, month), day, year,
                    month_abbreviation(end_year, end_month), end_day, end_year);

            case Kind.RELATIVE_DAY:
                if (amount == 0)
                    return _("Today");

                if (amount == -1)
                    return _("Yesterday");

                return _("%d days ago").printf(-amount);

            case Kind.LAST_DAYS:
                return _("Last %d days").printf(amount);

            case Kind.THIS_MONTH:
                return _("This month");

            case Kind.THIS_YEAR:
                return _("This year");
        }

        return "";
    }

    private static bool valid_date(int year, int month, int day) {
        if (year < 1 || year > 9999 || month < 1 || month > 12 || day < 1)
            return false;

        int[] month_days = { 31, 28, 31, 30, 31, 30, 31, 31, 30, 31, 30, 31 };
        int days = month_days[month - 1];
        bool leap = (year % 4 == 0 && year % 100 != 0) || year % 400 == 0;
        if (month == 2 && leap)
            days = 29;

        return day <= days;
    }

    private static GLib.DateTime? local_midnight(int year, int month, int day) {
        if (!valid_date(year, month, day))
            return null;

        return new GLib.DateTime.local(year, month, day, 0, 0, 0);
    }

    private static GLib.DateTime? date_midnight(GLib.DateTime date) {
        return local_midnight(date.get_year(), date.get_month(), date.get_day_of_month());
    }

    // Half-open local-time bounds [start, end).  A null result means the clause
    // is malformed (only possible from a hand-edited history file).
    public bool get_bounds(int64 now_unix, out int64 start_unix, out int64 end_unix) {
        start_unix = 0;
        end_unix = 0;

        GLib.DateTime? now = new GLib.DateTime.from_unix_local(now_unix);
        if (now == null)
            return false;

        GLib.DateTime? start = null;
        GLib.DateTime? end = null;

        switch (kind) {
            case Kind.DAY:
                start = local_midnight(year, month, day);
                if (start != null)
                    end = start.add_days(1);
                break;

            case Kind.MONTH:
                start = local_midnight(year, month, 1);
                if (start != null)
                    end = start.add_months(1);
                break;

            case Kind.YEAR:
                start = local_midnight(year, 1, 1);
                if (start != null)
                    end = start.add_years(1);
                break;

            case Kind.RANGE:
                start = local_midnight(year, month, day);
                GLib.DateTime? last_day = local_midnight(end_year, end_month, end_day);
                if (last_day != null)
                    end = last_day.add_days(1);
                break;

            case Kind.RELATIVE_DAY:
                GLib.DateTime? relative = date_midnight(now.add_days(amount));
                if (relative != null) {
                    start = relative;
                    end = relative.add_days(1);
                }
                break;

            case Kind.LAST_DAYS:
                GLib.DateTime? first = date_midnight(now.add_days(-(amount - 1)));
                GLib.DateTime? after_today = date_midnight(now.add_days(1));
                if (first != null && after_today != null) {
                    start = first;
                    end = after_today;
                }
                break;

            case Kind.THIS_MONTH:
                start = local_midnight(now.get_year(), now.get_month(), 1);
                if (start != null)
                    end = start.add_months(1);
                break;

            case Kind.THIS_YEAR:
                start = local_midnight(now.get_year(), 1, 1);
                if (start != null)
                    end = start.add_years(1);
                break;
        }

        if (start == null || end == null)
            return false;

        start_unix = start.to_unix();
        end_unix = end.to_unix();
        return end_unix > start_unix;
    }

    public bool matches(time_t timestamp) {
        return matches_at(timestamp, (int64) time_t());
    }

    public bool matches_at(time_t timestamp, int64 now_unix) {
        if (timestamp <= 0)
            return false;

        int64 start_unix;
        int64 end_unix;
        if (!get_bounds(now_unix, out start_unix, out end_unix))
            return false;

        int64 value = (int64) timestamp;
        return value >= start_unix && value < end_unix;
    }

    // Resolve the date used by search filters from the stored exposure time and
    // the file timestamp.  Mirrors get_effective_exposure_time() without
    // depending on Config so the rule can be unit tested.
    public static time_t resolve_timestamp(time_t exposure_time, time_t file_timestamp,
        bool use_file_date) {
        if (exposure_time != 0 || !use_file_date)
            return exposure_time;

        return file_timestamp > 0 ? file_timestamp : 0;
    }

    public bool write_json(Json.Builder builder) {
        builder.begin_object();
        builder.set_member_name("kind");
        builder.add_string_value(kind_to_string(kind));

        switch (kind) {
            case Kind.DAY:
                add_date_members(builder, "y", "m", "d", year, month, day);
                break;

            case Kind.MONTH:
                add_int_member(builder, "y", year);
                add_int_member(builder, "m", month);
                break;

            case Kind.YEAR:
                add_int_member(builder, "y", year);
                break;

            case Kind.RANGE:
                add_int_member(builder, "y", year);
                add_int_member(builder, "m", month);
                add_int_member(builder, "d", day);
                add_int_member(builder, "ey", end_year);
                add_int_member(builder, "em", end_month);
                add_int_member(builder, "ed", end_day);
                break;

            case Kind.RELATIVE_DAY:
            case Kind.LAST_DAYS:
                add_int_member(builder, "n", amount);
                break;

            case Kind.THIS_MONTH:
            case Kind.THIS_YEAR:
                break;
        }

        builder.end_object();
        return true;
    }

    private static void add_int_member(Json.Builder builder, string name, int value) {
        builder.set_member_name(name);
        builder.add_int_value(value);
    }

    private static void add_date_members(Json.Builder builder, string y_name, string m_name,
        string d_name, int y, int m, int d) {
        add_int_member(builder, y_name, y);
        add_int_member(builder, m_name, m);
        add_int_member(builder, d_name, d);
    }

    private static int int_member(Json.Object object, string name, int fallback) {
        if (!object.has_member(name))
            return fallback;

        Json.Node? node = object.get_member(name);
        if (node == null || node.get_node_type() != Json.NodeType.VALUE)
            return fallback;

        return (int) object.get_int_member(name);
    }

    public static SearchDate? from_json_object(Json.Object object) {
        if (!object.has_member("kind"))
            return null;

        Json.Node? kind_node = object.get_member("kind");
        if (kind_node == null || kind_node.get_node_type() != Json.NodeType.VALUE)
            return null;

        string kind_text = object.get_string_member("kind");
        switch (kind_text) {
            case "day":
                int day_y = int_member(object, "y", 0);
                int day_m = int_member(object, "m", 0);
                int day_d = int_member(object, "d", 0);
                return valid_date(day_y, day_m, day_d)
                    ? day_date(day_y, day_m, day_d) : null;

            case "month":
                int month_y = int_member(object, "y", 0);
                int month_m = int_member(object, "m", 0);
                return (month_y >= 1 && month_y <= 9999 && month_m >= 1 && month_m <= 12)
                    ? month_date(month_y, month_m) : null;

            case "year":
                int year_y = int_member(object, "y", 0);
                return (year_y >= 1 && year_y <= 9999) ? year_date(year_y) : null;

            case "range":
                int sy = int_member(object, "y", 0);
                int sm = int_member(object, "m", 0);
                int sd = int_member(object, "d", 0);
                int ey = int_member(object, "ey", 0);
                int em = int_member(object, "em", 0);
                int ed = int_member(object, "ed", 0);
                if (!valid_date(sy, sm, sd) || !valid_date(ey, em, ed))
                    return null;
                return range_date(sy, sm, sd, ey, em, ed);

            case "relative-day":
                int offset = int_member(object, "n", 0);
                if (offset < -36500 || offset > 36500)
                    return null;
                if (offset == 0)
                    return today();
                if (offset == -1)
                    return yesterday();

                SearchDate relative = new SearchDate(Kind.RELATIVE_DAY);
                relative.amount = offset;
                return relative;

            case "last-days":
                int days = int_member(object, "n", 0);
                return days >= 1 ? last_days(days) : null;

            case "this-month":
                return this_month();

            case "this-year":
                return this_year();
        }

        return null;
    }

    private static string kind_to_string(Kind kind) {
        switch (kind) {
            case Kind.DAY: return "day";
            case Kind.MONTH: return "month";
            case Kind.YEAR: return "year";
            case Kind.RANGE: return "range";
            case Kind.RELATIVE_DAY: return "relative-day";
            case Kind.LAST_DAYS: return "last-days";
            case Kind.THIS_MONTH: return "this-month";
            case Kind.THIS_YEAR: return "this-year";
        }
        return "";
    }

    public SearchDate copy() {
        SearchDate result = new SearchDate(kind);
        result.year = year;
        result.month = month;
        result.day = day;
        result.end_year = end_year;
        result.end_month = end_month;
        result.end_day = end_day;
        result.amount = amount;
        return result;
    }
}

public class SearchQuerySnapshot : Object {
    public string? text = null;
    public string scope = "everything";
    public bool has_ocr_text = false;
    public Gee.ArrayList<SearchCamera> cameras = new Gee.ArrayList<SearchCamera>();
    public Gee.ArrayList<SearchDate> dates = new Gee.ArrayList<SearchDate>();

    public SearchQuerySnapshot() {
    }

    public bool is_empty() {
        if (text != null && text.strip() != "")
            return false;

        if (cameras.size > 0 || dates.size > 0 || has_ocr_text)
            return false;

        return true;
    }

    public SearchQuerySnapshot copy() {
        SearchQuerySnapshot result = new SearchQuerySnapshot();
        result.text = text;
        result.scope = scope;
        result.has_ocr_text = has_ocr_text;
        foreach (SearchCamera camera in cameras)
            result.cameras.add(camera.copy());
        foreach (SearchDate date in dates)
            result.dates.add(date.copy());
        return result;
    }

    public string get_summary() {
        string[] parts = new string[0];
        if (text != null && text.strip() != "")
            parts += text.strip();

        foreach (SearchCamera camera in cameras)
            parts += camera.label;

        foreach (SearchDate date in dates)
            parts += date.get_label();

        if (has_ocr_text)
            parts += _("Has text");

        return string.joinv(" · ", parts);
    }

    // Identity used for recent-search deduplication.  Token order and text case
    // do not change the result set, so they do not create another history row.
    public string get_key() {
        string[] camera_keys = new string[0];
        foreach (SearchCamera camera in cameras)
            camera_keys += camera.key;
        sort_strings(ref camera_keys);

        string[] date_keys = new string[0];
        foreach (SearchDate date in dates)
            date_keys += date.get_key();
        sort_strings(ref date_keys);

        string text_key = text != null ? text.strip().casefold() : "";
        return "%s\x1f%s\x1f%s\x1f%s\x1f%s".printf(text_key, scope,
            has_ocr_text ? "1" : "0", string.joinv(",", camera_keys),
            string.joinv(",", date_keys));
    }

    private static void sort_strings(ref string[] values) {
        for (int i = 1; i < values.length; i++) {
            string current = values[i];
            int j = i - 1;
            while (j >= 0 && strcmp(values[j], current) > 0) {
                values[j + 1] = values[j];
                j--;
            }
            values[j + 1] = current;
        }
    }

    public bool same_criteria(SearchQuerySnapshot other) {
        return get_key() == other.get_key();
    }

    public string to_json() {
        Json.Builder builder = new Json.Builder();
        write_json(builder);
        Json.Generator generator = new Json.Generator();
        Json.Node? root = builder.get_root();
        if (root == null)
            return "";
        generator.set_root(root);
        return generator.to_data(null);
    }

    public void write_json(Json.Builder builder) {
        builder.begin_object();
        if (text != null) {
            builder.set_member_name("text");
            builder.add_string_value(text);
        }

        builder.set_member_name("scope");
        builder.add_string_value(scope);
        builder.set_member_name("has_text");
        builder.add_boolean_value(has_ocr_text);

        builder.set_member_name("cameras");
        builder.begin_array();
        foreach (SearchCamera camera in cameras) {
            builder.begin_object();
            builder.set_member_name("key");
            builder.add_string_value(camera.key);
            builder.set_member_name("label");
            builder.add_string_value(camera.label);
            builder.end_object();
        }
        builder.end_array();

        builder.set_member_name("dates");
        builder.begin_array();
        foreach (SearchDate date in dates)
            date.write_json(builder);
        builder.end_array();

        builder.end_object();
    }

    public static SearchQuerySnapshot? from_json(string json) {
        Json.Parser parser = new Json.Parser();
        try {
            parser.load_from_data(json);
        } catch (Error err) {
            return null;
        }

        Json.Node? root = parser.get_root();
        if (root == null || root.get_node_type() != Json.NodeType.OBJECT)
            return null;

        Json.Object object = root.get_object();
        if (!object.has_member("text") && !object.has_member("cameras")
            && !object.has_member("dates")) {
            return null;
        }

        return from_json_object(object);
    }

    public static SearchQuerySnapshot? from_json_object(Json.Object object) {
        SearchQuerySnapshot snapshot = new SearchQuerySnapshot();

        if (object.has_member("text")) {
            Json.Node? node = object.get_member("text");
            if (node != null && node.get_node_type() == Json.NodeType.VALUE)
                snapshot.text = object.get_string_member("text");
        }

        if (object.has_member("scope")) {
            Json.Node? node = object.get_member("scope");
            if (node != null && node.get_node_type() == Json.NodeType.VALUE)
                snapshot.scope = object.get_string_member("scope");
        }

        if (object.has_member("has_text")) {
            Json.Node? node = object.get_member("has_text");
            if (node != null && node.get_node_type() == Json.NodeType.VALUE)
                snapshot.has_ocr_text = object.get_boolean_member("has_text");
        }

        if (object.has_member("cameras")) {
            Json.Node? cameras_node = object.get_member("cameras");
            if (cameras_node != null && cameras_node.get_node_type() == Json.NodeType.ARRAY) {
                Json.Array array = cameras_node.get_array();
                for (uint i = 0; i < array.get_length(); i++) {
                    Json.Node? item_node = array.get_element(i);
                    if (item_node == null || item_node.get_node_type() != Json.NodeType.OBJECT)
                        continue;

                    Json.Object item = item_node.get_object();
                    if (!item.has_member("key"))
                        continue;

                    string key = item.get_string_member("key");
                    string label = item.has_member("label") ? item.get_string_member("label") : key;
                    if (key.strip() == "")
                        continue;

                    snapshot.cameras.add(new SearchCamera(key, label));
                }
            }
        }

        if (object.has_member("dates")) {
            Json.Node? dates_node = object.get_member("dates");
            if (dates_node != null && dates_node.get_node_type() == Json.NodeType.ARRAY) {
                Json.Array array = dates_node.get_array();
                for (uint i = 0; i < array.get_length(); i++) {
                    Json.Node? item_node = array.get_element(i);
                    if (item_node == null || item_node.get_node_type() != Json.NodeType.OBJECT)
                        continue;

                    SearchDate? date = SearchDate.from_json_object(item_node.get_object());
                    if (date != null)
                        snapshot.dates.add(date);
                }
            }
        }

        return snapshot;
    }
}

// Bounded, deduplicated recent-search list.  File persistence lives in the UI
// layer so this class remains testable without a current library directory.
public class SearchHistory : Object {
    public const int MAX_ENTRIES = 10;
    public const int FORMAT_VERSION = 1;

    private Gee.ArrayList<SearchQuerySnapshot> entries = new Gee.ArrayList<SearchQuerySnapshot>();

    public int size() {
        return entries.size;
    }

    public SearchQuerySnapshot? get_entry(int index) {
        if (index < 0 || index >= entries.size)
            return null;

        return entries[index];
    }

    public Gee.ArrayList<SearchQuerySnapshot> get_entries() {
        return entries;
    }

    public void record(SearchQuerySnapshot snapshot) {
        if (snapshot.is_empty())
            return;

        SearchQuerySnapshot stored = snapshot.copy();
        string key = stored.get_key();
        for (int i = entries.size - 1; i >= 0; i--) {
            if (entries[i].get_key() == key)
                entries.remove_at(i);
        }

        entries.insert(0, stored);
        while (entries.size > MAX_ENTRIES)
            entries.remove_at(entries.size - 1);
    }

    public void clear() {
        entries.clear();
    }

    public string to_json() {
        Json.Builder builder = new Json.Builder();
        builder.begin_object();
        builder.set_member_name("version");
        builder.add_int_value(FORMAT_VERSION);
        builder.set_member_name("recent");
        builder.begin_array();
        foreach (SearchQuerySnapshot entry in entries)
            entry.write_json(builder);
        builder.end_array();
        builder.end_object();

        Json.Generator generator = new Json.Generator();
        Json.Node? root = builder.get_root();
        if (root == null)
            return "";

        generator.set_root(root);
        return generator.to_data(null);
    }

    public static SearchHistory from_json(string json) {
        SearchHistory history = new SearchHistory();
        Json.Parser parser = new Json.Parser();
        try {
            parser.load_from_data(json);
        } catch (Error err) {
            return history;
        }

        Json.Node? root = parser.get_root();
        if (root == null || root.get_node_type() != Json.NodeType.OBJECT)
            return history;

        Json.Object object = root.get_object();
        if (!object.has_member("version") || !object.has_member("recent"))
            return history;

        if ((int) object.get_int_member("version") > FORMAT_VERSION)
            return history;

        Json.Node? recent_node = object.get_member("recent");
        if (recent_node == null || recent_node.get_node_type() != Json.NodeType.ARRAY)
            return history;

        Json.Array array = recent_node.get_array();
        for (uint i = 0; i < array.get_length(); i++) {
            Json.Node? item_node = array.get_element(i);
            if (item_node == null || item_node.get_node_type() != Json.NodeType.OBJECT)
                continue;

            SearchQuerySnapshot? snapshot =
                SearchQuerySnapshot.from_json_object(item_node.get_object());
            if (snapshot == null || snapshot.is_empty())
                continue;

            bool duplicate = false;
            string key = snapshot.get_key();
            foreach (SearchQuerySnapshot existing in history.entries) {
                if (existing.get_key() == key) {
                    duplicate = true;
                    break;
                }
            }

            if (!duplicate && history.entries.size < MAX_ENTRIES)
                history.entries.add(snapshot);
        }

        return history;
    }
}
