/* Copyright 2026
 *
 * This software is licensed under the GNU Lesser General Public License
 * (version 2.1 or later).  See the COPYING file in this distribution.
 */

// Native GTK2 date chooser and per-library recent-search history for the
// camera/date filter menu.  Everything here uses stock GTK widgets so the
// interface follows the active theme.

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
        Gtk.Label single_hint = new Gtk.Label(_("Photos taken on this day:"));
        single_hint.set_alignment(0.0f, 0.5f);
        Gtk.Calendar single_calendar = new Gtk.Calendar();
        select_calendar_date(single_calendar, today.get_year(), today.get_month(),
            today.get_day_of_month());
        single_box.pack_start(single_hint, false, false, 0);
        single_box.pack_start(single_calendar, true, true, 0);
        notebook.append_page(single_box, new Gtk.Label(_("Single day")));

        // Date range page.
        Gtk.HBox range_box = new Gtk.HBox(true, 12);
        Gtk.VBox from_box = new Gtk.VBox(false, 6);
        Gtk.Label from_label = new Gtk.Label(_("From"));
        from_label.set_alignment(0.0f, 0.5f);
        Gtk.Calendar from_calendar = new Gtk.Calendar();
        GLib.DateTime default_start = today.add_days(-6);
        select_calendar_date(from_calendar, default_start.get_year(),
            default_start.get_month(), default_start.get_day_of_month());
        from_box.pack_start(from_label, false, false, 0);
        from_box.pack_start(from_calendar, true, true, 0);

        Gtk.VBox to_box = new Gtk.VBox(false, 6);
        Gtk.Label to_label = new Gtk.Label(_("To"));
        to_label.set_alignment(0.0f, 0.5f);
        Gtk.Calendar to_calendar = new Gtk.Calendar();
        select_calendar_date(to_calendar, today.get_year(), today.get_month(),
            today.get_day_of_month());
        to_box.pack_start(to_label, false, false, 0);
        to_box.pack_start(to_calendar, true, true, 0);

        range_box.pack_start(from_box, true, true, 0);
        range_box.pack_start(to_box, true, true, 0);
        notebook.append_page(range_box, new Gtk.Label(_("Date range")));

        Gtk.Label hint = new Gtk.Label(_("Calendar days are inclusive and use the stored exposure date."));
        hint.set_alignment(0.0f, 0.5f);
        hint.set_line_wrap(true);

        Gtk.VBox content = new Gtk.VBox(false, 8);
        content.pack_start(notebook, true, true, 0);
        content.pack_start(hint, false, false, 0);
        dialog.vbox.pack_start(content, true, true, 0);
        dialog.vbox.set_spacing(6);
        dialog.show_all();

        SearchDate? result = null;
        int response = dialog.run();
        if (response == Gtk.ResponseType.OK) {
            if (notebook.get_current_page() == 0) {
                int year, month, day;
                get_calendar_date(single_calendar, out year, out month, out day);
                result = SearchDate.day_date(year, month, day);
            } else {
                int sy, sm, sd;
                int ey, em, ed;
                get_calendar_date(from_calendar, out sy, out sm, out sd);
                get_calendar_date(to_calendar, out ey, out em, out ed);
                result = SearchDate.range_date(sy, sm, sd, ey, em, ed);
            }
        }

        dialog.destroy();
        return result;
    }

    private static void select_calendar_date(Gtk.Calendar calendar, int year,
        int month, int day) {
        calendar.select_month((uint) (month - 1), (uint) year);
        calendar.select_day((uint) day);
    }

    private static void get_calendar_date(Gtk.Calendar calendar, out int year,
        out int month, out int day) {
        uint gtk_year, gtk_month, gtk_day;
        calendar.get_date(out gtk_year, out gtk_month, out gtk_day);
        year = (int) gtk_year;
        month = (int) gtk_month + 1;
        day = (int) gtk_day;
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
