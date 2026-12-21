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

// Native GTK2 date chooser and per-library recent-search history for the
// camera/date filter menu.  Everything here uses stock GTK widgets so the
// interface follows the active theme.

// Calendar plus a DD/MM/YYYY text field.  The calendar is the source of truth;
// a complete, valid typed date updates it immediately.  Invalid text is not
// rewritten while typing and is reported once the field is left or submitted.
public class DateEntryField : Gtk.VBox {
    public Gtk.Entry entry { get; private set; }
    public Gtk.Calendar calendar { get; private set; }

    private Gtk.Label error_label;
    private bool updating = false;
    private bool valid = true;

    public signal void date_changed();
    public signal void validity_changed(bool valid);

    public DateEntryField(string caption, int year, int month, int day) {
        set_homogeneous(false);
        set_spacing(4);

        Gtk.Label caption_label = new Gtk.Label(caption);
        caption_label.set_alignment(0.0f, 0.5f);
        pack_start(caption_label, false, false, 0);

        calendar = new Gtk.Calendar();
        pack_start(calendar, false, false, 0);

        entry = new Gtk.Entry();
        entry.set_width_chars(12);
        entry.set_max_length(32);
        entry.set_activates_default(true);
        entry.set_tooltip_text(_("Enter a date as DD/MM/YYYY, for example 31/12/2024."));
        pack_start(entry, false, false, 0);

        error_label = new Gtk.Label(_("Invalid date"));
        error_label.set_alignment(0.0f, 0.5f);
        error_label.set_no_show_all(true);
        error_label.hide();
        pack_start(error_label, false, false, 0);

        calendar.day_selected.connect(on_calendar_changed);
        calendar.month_changed.connect(on_calendar_changed);
        calendar.next_month.connect(on_calendar_changed);
        calendar.prev_month.connect(on_calendar_changed);
        calendar.next_year.connect(on_calendar_changed);
        calendar.prev_year.connect(on_calendar_changed);

        entry.changed.connect(on_entry_changed);
        entry.activate.connect(on_entry_activate);
        entry.focus_out_event.connect(on_entry_focus_out);

        set_date(year, month, day);
    }

    public bool is_valid() {
        return valid;
    }

    public void set_date(int year, int month, int day) {
        updating = true;
        calendar.select_month((uint) (month - 1), (uint) year);
        calendar.select_day((uint) day);
        entry.set_text(DateText.format_dd_mm_yyyy(year, month, day));
        updating = false;

        set_valid(true);
    }

    public void get_date(out int year, out int month, out int day) {
        uint gtk_year, gtk_month, gtk_day;
        calendar.get_date(out gtk_year, out gtk_month, out gtk_day);
        year = (int) gtk_year;
        month = (int) gtk_month + 1;
        day = (int) gtk_day;
    }

    private void on_entry_changed() {
        if (updating)
            return;

        int year, month, day;
        if (!DateText.parse_dd_mm_yyyy(entry.get_text(), out year, out month, out day)) {
            set_valid(false);
            return;
        }

        set_valid(true);

        int current_year, current_month, current_day;
        get_date(out current_year, out current_month, out current_day);
        if (year != current_year || month != current_month || day != current_day) {
            updating = true;
            calendar.select_month((uint) (month - 1), (uint) year);
            calendar.select_day((uint) day);
            updating = false;
            date_changed();
        }
    }

    private bool normalize_entry() {
        int year, month, day;
        if (!DateText.parse_dd_mm_yyyy(entry.get_text(), out year, out month, out day)) {
            set_valid(false);
            error_label.show();
            return false;
        }

        string canonical = DateText.format_dd_mm_yyyy(year, month, day);
        if (entry.get_text() != canonical) {
            updating = true;
            entry.set_text(canonical);
            updating = false;
        }

        set_valid(true);
        return true;
    }

    private void on_entry_activate() {
        normalize_entry();
    }

    private bool on_entry_focus_out(Gdk.EventFocus event) {
        normalize_entry();
        return false;
    }

    private void on_calendar_changed() {
        if (updating)
            return;

        int year, month, day;
        get_date(out year, out month, out day);
        string formatted = DateText.format_dd_mm_yyyy(year, month, day);
        if (entry.get_text() != formatted) {
            updating = true;
            entry.set_text(formatted);
            updating = false;
        }

        set_valid(true);
        date_changed();
    }

    private void set_valid(bool value) {
        if (value)
            error_label.hide();

        if (valid == value)
            return;

        valid = value;
        validity_changed(value);
    }
}

// Native GTK2 date chooser for an exact day or an inclusive range.  Calendar
// months are zero-based in GTK and one-based in SearchDate.
public class SearchDateDialog : Object {
    public static SearchDate? run_dialog(Gtk.Window? parent) {
        Gtk.Dialog dialog = new Gtk.Dialog.with_buttons(_("Choose Date"), parent,
            Gtk.DialogFlags.MODAL | Gtk.DialogFlags.DESTROY_WITH_PARENT,
            _("_Cancel"), Gtk.ResponseType.CANCEL,
            _("_Add Date"), Gtk.ResponseType.OK, null);
        dialog.set_default_response(Gtk.ResponseType.OK);
        dialog.set_default_size(430, 360);

        GLib.DateTime today = new GLib.DateTime.now_local();
        Gtk.Notebook notebook = new Gtk.Notebook();
        notebook.set_border_width(10);

        // Single day page.
        Gtk.VBox single_box = new Gtk.VBox(false, 8);
        DateEntryField single_date = new DateEntryField(
            _("Photos taken on this day (DD/MM/YYYY):"), today.get_year(),
            today.get_month(), today.get_day_of_month());
        single_box.pack_start(single_date, false, false, 0);
        notebook.append_page(single_box, new Gtk.Label(_("Single day")));

        // Date range page.
        Gtk.HBox range_box = new Gtk.HBox(true, 12);
        GLib.DateTime default_start = today.add_days(-6);
        DateEntryField from_date = new DateEntryField(_("From (DD/MM/YYYY):"),
            default_start.get_year(), default_start.get_month(),
            default_start.get_day_of_month());
        DateEntryField to_date = new DateEntryField(_("To (DD/MM/YYYY):"),
            today.get_year(), today.get_month(), today.get_day_of_month());
        range_box.pack_start(from_date, true, true, 0);
        range_box.pack_start(to_date, true, true, 0);
        notebook.append_page(range_box, new Gtk.Label(_("Date range")));

        Gtk.Label hint = new Gtk.Label(
            _("Calendar days are inclusive and use the effective display date, including " +
            "the file-date fallback for undated media when enabled."));
        hint.set_alignment(0.0f, 0.5f);
        hint.set_line_wrap(true);

        Gtk.VBox content = new Gtk.VBox(false, 8);
        content.pack_start(notebook, true, true, 0);
        content.pack_start(hint, false, false, 0);
        dialog.vbox.pack_start(content, true, true, 0);
        dialog.vbox.set_spacing(6);

        Gtk.Widget? ok_button = dialog.get_widget_for_response(Gtk.ResponseType.OK);
        single_date.validity_changed.connect((valid) => {
            update_accept_sensitivity(ok_button, single_date, from_date, to_date,
                notebook.get_current_page());
        });
        from_date.validity_changed.connect((valid) => {
            update_accept_sensitivity(ok_button, single_date, from_date, to_date,
                notebook.get_current_page());
        });
        to_date.validity_changed.connect((valid) => {
            update_accept_sensitivity(ok_button, single_date, from_date, to_date,
                notebook.get_current_page());
        });
        notebook.switch_page.connect((page, page_num) => {
            update_accept_sensitivity(ok_button, single_date, from_date, to_date,
                (int) page_num);
        });
        update_accept_sensitivity(ok_button, single_date, from_date, to_date,
            notebook.get_current_page());

        dialog.show_all();

        SearchDate? result = null;
        int response = dialog.run();
        if (response == Gtk.ResponseType.OK) {
            if (notebook.get_current_page() == 0) {
                int year, month, day;
                single_date.get_date(out year, out month, out day);
                result = SearchDate.day_date(year, month, day);
            } else {
                int sy, sm, sd;
                int ey, em, ed;
                from_date.get_date(out sy, out sm, out sd);
                to_date.get_date(out ey, out em, out ed);
                result = SearchDate.range_date(sy, sm, sd, ey, em, ed);
            }
        }

        dialog.destroy();
        return result;
    }

    private static void update_accept_sensitivity(Gtk.Widget? ok_button,
        DateEntryField single_date, DateEntryField from_date,
        DateEntryField to_date, int page_num) {
        if (ok_button == null)
            return;

        bool can_accept;
        if (page_num == 0)
            can_accept = single_date.is_valid();
        else
            can_accept = from_date.is_valid() && to_date.is_valid();

        ok_button.set_sensitive(can_accept);
    }
}

// Per-library recent searches.  Kept outside photo.db and backups; the file
// is small, local-only convenience data that can be cleared from the menu.
public class RecentSearchStore : Object {
    private const string FILENAME = "recent_searches.json";

    private static RecentSearchStore? instance = null;
    private SearchHistory history = new SearchHistory();
    private string filename;

    public signal void changed();

    private RecentSearchStore() {
        filename = AppDirs.get_data_dir().get_child(FILENAME).get_path();
        load();
    }

    public static RecentSearchStore get_instance() {
        if (instance == null)
            instance = new RecentSearchStore();

        return instance;
    }

    private void load() {
        if (!GLib.FileUtils.test(filename, GLib.FileTest.EXISTS))
            return;

        string data;
        try {
            if (!GLib.FileUtils.get_contents(filename, out data)) {
                warning("Unable to read recent searches from %s", filename);
                return;
            }
        } catch (Error err) {
            warning("Unable to read recent searches from %s: %s", filename, err.message);
            return;
        }

        history = SearchHistory.from_json(data);
    }

    private void save() {
        try {
            GLib.FileUtils.set_contents_full(filename, history.to_json(), -1,
                GLib.FileSetContentsFlags.CONSISTENT, 0600);
        } catch (Error err) {
            warning("Unable to save recent searches: %s", err.message);
        }
    }

    public Gee.ArrayList<SearchQuerySnapshot> get_entries() {
        return history.get_entries();
    }

    public void record(SearchQuerySnapshot snapshot) {
        if (snapshot.is_empty())
            return;

        history.record(snapshot);
        save();
        changed();
    }

    public void clear() {
        if (history.size() == 0)
            return;

        history.clear();
        save();
        changed();
    }
}
