/* Copyright 2026
 *
 * This software is licensed under the GNU Lesser General Public License
 * (version 2.1 or later).  See the COPYING file in this distribution.
 */

namespace People {

/**
 * People overview: one circular tile per person, plus scan progress and the
 * empty state.  The structure intentionally mirrors Albums.DirectoryPage.
 */
public class DirectoryPage : CheckerboardPage {
    public const string NAME = _("People");
    
    private Gee.HashMap<int64?, PersonItem> item_map =
        new Gee.HashMap<int64?, PersonItem>(Int64Keys.hash, Int64Keys.equal);
    private Gtk.Box header_box;
    private Gtk.Label summary_label;
    private Gtk.Box progress_row;
    private Gtk.ProgressBar progress_bar;
    private Gtk.Label progress_label;
    private Gtk.Button pause_button;
    private Gtk.Box empty_box;
    private Gtk.Label empty_label;
    private Gtk.Label empty_hint;
    private Gtk.Button scan_button;
    private Gtk.Box suggestion_box;
    private Gtk.Label suggestion_label;
    private Gtk.Button review_button;
    private Gtk.Box filter_row;
    private Gtk.Label filter_label;
    private Gtk.Button show_all_button;
    private int64 suggestion_person_id = -1;
    private bool signals_connected = false;
    private bool reload_scheduled = false;
    private bool show_all_unnamed = false;
    private int? cached_face_count = null;
    private int64 drag_person_id = -1;

    // One filter instance shared by the toolbar and the view, so typed text
    // actually reaches the predicate that filters tiles.
    private PersonSearchViewFilter search_filter = new PersonSearchViewFilter();

    // Named people are always shown.  An unnamed cluster needs at least the
    // configured number of distinct photos before it earns a tile; the filter
    // row tells the user how many were held back and offers Show All.
    private const int FALLBACK_MIN_UNNAMED_PHOTOS = 4;
    
    private const Gtk.TargetEntry[] PERSON_DRAG_TARGETS = {
        { "text/plain", Gtk.TargetFlags.SAME_APP, 0 }
    };
    
    public DirectoryPage() {
        base (NAME);
        
        get_view().set_comparator(person_comparator, null);
        
        init_item_context_menu("/PeopleDirectoryContextMenu");
        init_page_context_menu("/PeopleDirectoryContextMenu");
        
        setup_chrome();
        setup_drag_merge();
        reload("initial");
        
        People.Notifier.get_instance().changed.connect(on_people_changed);
        Analysis.FaceIndexer.get_instance().started.connect(on_scan_started);
        Analysis.FaceIndexer.get_instance().progress.connect(on_scan_progress);
        Analysis.FaceIndexer.get_instance().finished.connect(on_scan_finished);
        Analysis.FaceIndexer.get_instance().paused_changed.connect(on_scan_paused);
        signals_connected = true;
        
        update_scan_ui();
    }
    
    public override Gtk.Widget? get_page_header() {
        return header_box;
    }
    
    public override void switched_to() {
        base.switched_to();
        update_scan_ui();
    }
    
    ~DirectoryPage() {
        disconnect_signals();
    }
    
    public override void destroy() {
        disconnect_signals();
        
        base.destroy();
    }
    
    private void disconnect_signals() {
        if (!signals_connected)
            return;
        
        People.Notifier.get_instance().changed.disconnect(on_people_changed);
        Analysis.FaceIndexer.get_instance().started.disconnect(on_scan_started);
        Analysis.FaceIndexer.get_instance().progress.disconnect(on_scan_progress);
        Analysis.FaceIndexer.get_instance().finished.disconnect(on_scan_finished);
        Analysis.FaceIndexer.get_instance().paused_changed.disconnect(on_scan_paused);
        signals_connected = false;
    }
    
    private void setup_drag_merge() {
        Gtk.Widget? event_source = get_event_source();
        if (event_source == null)
            return;
        
        Gtk.drag_source_set(event_source, Gdk.ModifierType.BUTTON1_MASK,
            PERSON_DRAG_TARGETS, Gdk.DragAction.MOVE);
        event_source.drag_begin.connect(on_drag_begin);
        event_source.drag_data_get.connect(on_drag_data_get);
        event_source.drag_end.connect(on_drag_end);
        
        Gtk.drag_dest_set(event_source, Gtk.DestDefaults.ALL, PERSON_DRAG_TARGETS,
            Gdk.DragAction.MOVE);
        event_source.drag_motion.connect(on_drag_motion);
        event_source.drag_drop.connect(on_drag_drop);
    }
    
    private void on_drag_begin(Gdk.DragContext context) {
        PersonItem? item = selected_item();
        drag_person_id = (item != null) ? item.person.id : -1;
        
        if (item != null) {
            Gdk.Pixbuf? image = item.get_image();
            if (image != null)
                Gtk.drag_source_set_icon_pixbuf(get_event_source(), image);
        }
    }
    
    private void on_drag_data_get(Gdk.DragContext context, Gtk.SelectionData data,
        uint info, uint time) {
        if (drag_person_id >= 0) {
            data.set_text(drag_person_id.to_string(), -1);
        }
    }
    
    private void on_drag_end(Gdk.DragContext context) {
        drag_person_id = -1;
    }
    
    private bool on_drag_motion(Gdk.DragContext context, int x, int y, uint time) {
        PersonItem? target = get_item_at_pixel(x, y) as PersonItem;
        bool valid = target != null && drag_person_id >= 0
            && target.person.id != drag_person_id;
        
        Gdk.drag_status(context, valid ? Gdk.DragAction.MOVE : 0, time);
        
        return true;
    }
    
    private bool on_drag_drop(Gdk.DragContext context, int x, int y, uint time) {
        PersonItem? target = get_item_at_pixel(x, y) as PersonItem;
        if (target == null || drag_person_id < 0 || target.person.id == drag_person_id) {
            Gtk.drag_finish(context, false, false, time);
            
            return true;
        }
        
        merge_people(drag_person_id, target.person.id);
        Gtk.drag_finish(context, true, false, time);
        
        return true;
    }
    
    private void setup_chrome() {
        header_box = new Gtk.VBox(false, 4);
        header_box.set_border_width(8);
        
        summary_label = new Gtk.Label("");
        summary_label.set_alignment(0, 0.5f);
        summary_label.set_line_wrap(true);
        header_box.pack_start(summary_label, false, false, 0);
        
        suggestion_box = new Gtk.HBox(false, 6);
        suggestion_box.set_border_width(6);
        suggestion_box.set_no_show_all(true);
        suggestion_label = new Gtk.Label("");
        suggestion_label.set_alignment(0, 0.5f);
        review_button = new Gtk.Button.with_mnemonic(_("_Review"));
        review_button.clicked.connect(on_review_suggestions);
        suggestion_box.pack_start(suggestion_label, true, true, 0);
        suggestion_box.pack_start(review_button, false, false, 0);
        header_box.pack_start(suggestion_box, false, false, 0);
        
        filter_row = new Gtk.HBox(false, 6);
        filter_row.set_no_show_all(true);
        filter_label = new Gtk.Label("");
        filter_label.set_alignment(0, 0.5f);
        show_all_button = new Gtk.Button.with_mnemonic(_("Show _All"));
        show_all_button.clicked.connect(on_show_all_unnamed);
        filter_row.pack_start(filter_label, true, true, 0);
        filter_row.pack_start(show_all_button, false, false, 0);
        header_box.pack_start(filter_row, false, false, 0);
        
        progress_row = new Gtk.HBox(false, 6);
        progress_row.set_no_show_all(true);
        progress_label = new Gtk.Label("");
        progress_label.set_alignment(0, 0.5f);
        progress_bar = new Gtk.ProgressBar();
        progress_bar.set_fraction(0.0);
        pause_button = new Gtk.Button.with_mnemonic(_("_Pause"));
        pause_button.clicked.connect(on_pause_clicked);
        progress_row.pack_start(progress_label, true, true, 0);
        progress_row.pack_start(progress_bar, true, true, 0);
        progress_row.pack_start(pause_button, false, false, 0);
        header_box.pack_start(progress_row, false, false, 0);
        
        empty_box = new Gtk.VBox(false, 6);
        empty_box.set_border_width(18);
        empty_label = new Gtk.Label(_("People will appear here after photos are scanned."));
        empty_label.set_alignment(0.5f, 0.5f);
        empty_label.set_line_wrap(true);
        empty_box.pack_start(empty_label, false, false, 0);
        
        empty_hint = new Gtk.Label(
            _("Face analysis runs locally on this computer.  Scan your library to get started."));
        empty_hint.set_alignment(0.5f, 0.5f);
        empty_hint.set_line_wrap(true);
        empty_box.pack_start(empty_hint, false, false, 0);
        
        scan_button = new Gtk.Button.with_mnemonic(_("_Scan Library"));
        scan_button.clicked.connect(on_scan_clicked);
        Gtk.Alignment scan_align = new Gtk.Alignment(0.5f, 0.5f, 0, 0);
        scan_align.add(scan_button);
        empty_box.pack_start(scan_align, false, false, 6);
        header_box.pack_start(empty_box, false, false, 0);
        
        header_box.show_all();
    }
    
    protected override void init_collect_ui_filenames(Gee.List<string> ui_filenames) {
        base.init_collect_ui_filenames(ui_filenames);
        ui_filenames.add("people_directory.ui");
    }
    
    protected override Gtk.ActionEntry[] init_collect_action_entries() {
        Gtk.ActionEntry[] actions = base.init_collect_action_entries();
        
        Gtk.ActionEntry file = { "FileMenu", null, TRANSLATABLE, null, null, null };
        file.label = _("_File");
        actions += file;
        
        Gtk.ActionEntry edit = { "EditMenu", null, TRANSLATABLE, null, null, null };
        edit.label = _("_Edit");
        actions += edit;
        
        Gtk.ActionEntry view = { "ViewMenu", null, TRANSLATABLE, null, null, null };
        view.label = _("_View");
        actions += view;
        
        Gtk.ActionEntry people = { "PeopleMenu", null, TRANSLATABLE, null, null, null };
        people.label = _("_People");
        actions += people;
        
        Gtk.ActionEntry help = { "HelpMenu", null, TRANSLATABLE, null, null, null };
        help.label = _("_Help");
        actions += help;
        
        Gtk.ActionEntry scan = { "PeopleScanLibrary", null, TRANSLATABLE, null, TRANSLATABLE,
            on_scan_action };
        scan.label = _("_Scan Library");
        actions += scan;
        
        Gtk.ActionEntry name_person = { "NamePerson", null, TRANSLATABLE, null, TRANSLATABLE,
            on_name_person };
        name_person.label = _("Name Person...");
        actions += name_person;
        
        Gtk.ActionEntry merge = { "MergePerson", null, TRANSLATABLE, null, TRANSLATABLE,
            on_merge_person };
        merge.label = _("Merge With...");
        actions += merge;
        
        Gtk.ActionEntry hide = { "HidePerson", null, TRANSLATABLE, null, TRANSLATABLE,
            on_hide_person };
        hide.label = _("Hide Person");
        actions += hide;
        
        Gtk.ActionEntry cover = { "SetPersonCover", null, TRANSLATABLE, null, TRANSLATABLE,
            on_set_cover };
        cover.label = _("Set Key Photo...");
        actions += cover;
        
        Gtk.ActionEntry delete_person = { "DeletePerson", null, TRANSLATABLE, null, TRANSLATABLE,
            on_delete_person };
        delete_person.label = _("Delete Person");
        actions += delete_person;
        
        return actions;
    }
    
    protected override Gtk.ToggleActionEntry[] init_collect_toggle_action_entries() {
        Gtk.ToggleActionEntry[] actions = base.init_collect_toggle_action_entries();
        
        Gtk.ToggleActionEntry show_hidden = { "ShowHiddenPeople", null, TRANSLATABLE, null,
            TRANSLATABLE, on_show_hidden,
            Config.get_instance().get_people_show_hidden() };
        show_hidden.label = _("Show Hidden People");
        actions += show_hidden;
        
        return actions;
    }
    
    protected override void update_actions(int selected_count, int count) {
        bool one = selected_count == 1;
        set_action_sensitive("NamePerson", one);
        set_action_sensitive("MergePerson", one);
        set_action_sensitive("HidePerson", one);
        set_action_sensitive("SetPersonCover", one);
        set_action_sensitive("DeletePerson", one);
        
        PersonItem? item = selected_item();
        if (item != null) {
            set_action_details("HidePerson",
                item.person.hidden ? _("Unhide Person") : _("Hide Person"), null, true);
        }
        
        base.update_actions(selected_count, count);
    }
    
    public override void on_item_activated(CheckerboardItem item,
        CheckerboardPage.Activator activator, CheckerboardPage.KeyboardModifiers modifiers) {
        PersonItem person_item = (PersonItem) item;
        LibraryWindow.get_app().switch_to_person(person_item.person.id);
    }
    
    protected override string get_view_empty_message() {
        return "";
    }
    
    public override SearchViewFilter get_search_view_filter() {
        return search_filter;
    }
    
    private class PersonSearchViewFilter : SearchViewFilter {
        public override uint get_criteria() {
            return SearchFilterCriteria.NAME;
        }
        
        public override string? get_search_tooltip() {
            return _("Search people by name");
        }
        
        public override bool predicate(DataView view) {
            if (is_string_empty(get_search_filter()))
                return true;
            
            PersonItem? item = view as PersonItem;
            if (item == null)
                return false;
            
            string name = (item.person.name ?? _("Add Name")).down();
            foreach (unowned string word in get_search_filter_words()) {
                if (!name.contains(word))
                    return false;
            }
            
            return true;
        }
    }
    
    private static int64 person_comparator(void *a, void *b) {
        PersonItem *a_item = (PersonItem *) a;
        PersonItem *b_item = (PersonItem *) b;
        string a_name = a_item->person.name ?? "";
        string b_name = b_item->person.name ?? "";
        bool a_named = a_name != "";
        bool b_named = b_name != "";
        
        if (a_named != b_named)
            return a_named ? -1 : 1;
        
        if (a_item->person.photo_count != b_item->person.photo_count)
            return b_item->person.photo_count - a_item->person.photo_count;
        
        int name_order = a_name.collate(b_name);
        if (name_order != 0)
            return name_order;
        
        return (int64) (a_item->person.id - b_item->person.id);
    }
    
    private void reload(string reason = "manual") {
        int64 started = GLib.get_monotonic_time();
        cached_face_count = null;
        
        int64 selected_id = -1;
        PersonItem? selected = selected_item();
        if (selected != null)
            selected_id = selected.person.id;
        
        bool show_hidden = Config.get_instance().get_people_show_hidden();
        int min_unnamed_photos = Config.get_instance().get_people_min_new_person_photos();
        if (min_unnamed_photos < 1)
            min_unnamed_photos = FALLBACK_MIN_UNNAMED_PHOTOS;
        Gee.ArrayList<PersonRow> people =
            PersonTable.get_instance().get_people(show_hidden);
        Gee.HashMap<int64?, FaceDetectionRow> covers =
            FaceDetectionTable.get_instance().get_cover_faces();
        
        Gee.HashMap<int64?, PersonRow> desired =
            new Gee.HashMap<int64?, PersonRow>(Int64Keys.hash, Int64Keys.equal);
        int small_unnamed = 0;
        int unnamed_seen = 0;
        int named_shown = 0;
        int unnamed_shown = 0;
        foreach (PersonRow person in people) {
            if (person.photo_count == 0)
                continue;
            
            bool named = !is_string_empty(person.name);
            if (!named)
                unnamed_seen++;
            if (!named && !show_all_unnamed
                && person.photo_count < min_unnamed_photos) {
                small_unnamed++;
                continue;
            }
            
            desired.set(person.id, person);
            if (named)
                named_shown++;
            else
                unnamed_shown++;
        }
        
        // Remove tiles that disappeared without clearing the whole view.
        Marker stale = get_view().start_marking();
        Gee.ArrayList<int64?> stale_ids = new Gee.ArrayList<int64?>();
        foreach (int64? id in item_map.keys) {
            if (!desired.has_key(id)) {
                stale.mark(item_map.get(id));
                stale_ids.add(id);
            }
        }
        if (stale_ids.size > 0) {
            get_view().remove_marked(stale);
            foreach (int64? id in stale_ids)
                item_map.unset(id);
        }
        
        // Add new tiles and recreate only tiles whose painted state changed.
        Gee.ArrayList<DataObject> added = new Gee.ArrayList<DataObject>();
        foreach (int64? key in desired.keys) {
            int64 id = key;
            PersonRow person = desired.get(id);
            FaceDetectionRow? cover = covers.has_key(id) ? covers.get(id) : null;
            PersonItem? existing = item_map.has_key(id) ? item_map.get(id) : null;
            if (existing != null && existing.matches(person, cover))
                continue;
            
            if (existing != null)
                get_view().remove_marked(get_view().mark(existing));
            
            PersonItem item = new PersonItem(person, cover);
            item_map.set(id, item);
            added.add(item);
        }
        if (added.size > 0)
            get_view().add_many(added);
        if (selected_id >= 0 && get_view().get_selected_count() == 0)
            update_selection_after_reload(selected_id);
        
        update_filter_row(show_all_unnamed, small_unnamed, unnamed_seen,
            min_unnamed_photos);
        update_summary(named_shown, unnamed_shown, show_all_unnamed,
            min_unnamed_photos);
        update_scan_ui();
        update_suggestions();
        
        log_reload(reason, started, item_map.size, small_unnamed);
    }
    
    private void update_selection_after_reload(int64 selected_id) {
        if (selected_id < 0)
            return;
        
        PersonItem? item = item_map.has_key(selected_id)
            ? item_map.get(selected_id) : null;
        if (item == null)
            return;
        
        get_view().unselect_all();
        get_view().select_marked(get_view().mark(item));
    }
    
    private void update_filter_row(bool show_all, int small_unnamed, int unnamed_seen,
        int min_unnamed_photos) {
        if (show_all && unnamed_seen > 0) {
            filter_label.set_text(_("Showing every unnamed person."));
            show_all_button.set_label(_("Show Fewer"));
            filter_label.show();
            show_all_button.show();
            filter_row.show();
            header_box.show();
            header_box.queue_resize();
            
            return;
        }
        
        if (small_unnamed <= 0) {
            filter_row.hide();
            
            return;
        }
        
        filter_label.set_text(ngettext(
            "%d unnamed person has fewer than %d photos and is hidden.",
            "%d unnamed people have fewer than %d photos and are hidden.",
            small_unnamed).printf(small_unnamed, min_unnamed_photos));
        show_all_button.set_label(_("Show All"));
        filter_label.show();
        show_all_button.show();
        filter_row.show();
        header_box.show();
        header_box.queue_resize();
    }
    
    private void update_summary(int named, int unnamed, bool show_all,
        int min_unnamed_photos) {
        int total = named + unnamed;
        if (total == 0) {
            summary_label.hide();
            
            return;
        }
        
        string text = ngettext("%d person", "%d people", total).printf(total);
        text += " · " + _("%d named").printf(named);
        text += " · " + _("%d unnamed").printf(unnamed);
        if (!show_all)
            text += " · " + _("unnamed with %d+ photos").printf(min_unnamed_photos);
        
        summary_label.set_text(text);
        summary_label.show();
    }
    
    private void log_reload(string reason, int64 started, int items, int small_unnamed) {
        if (Environment.get_variable("SHOTBETTER_DEBUG_PEOPLE") != "1")
            return;
        
        double elapsed_ms = (GLib.get_monotonic_time() - started) / 1000.0;
        message("People overview: reload (%s): %d tile(s), %d unnamed held back, %.2f ms",
            reason, items, small_unnamed, elapsed_ms);
    }
    
    private void on_show_all_unnamed() {
        show_all_unnamed = !show_all_unnamed;
        reload(show_all_unnamed ? "show all unnamed" : "hide small unnamed");
    }
    
    private void update_suggestions() {
        Gee.ArrayList<FaceDetectionRow> suggestion_faces =
            FaceDetectionTable.get_instance().get_suggestions();
        Gee.HashMap<string, int> counts = new Gee.HashMap<string, int>();
        foreach (FaceDetectionRow face in suggestion_faces) {
            string key = face.suggested_person_id.to_string();
            int count = counts.has_key(key) ? counts.get(key) : 0;
            counts.set(key, count + 1);
        }
        
        suggestion_person_id = -1;
        int best_count = 0;
        foreach (string key in counts.keys) {
            int64 id;
            if (!int64.try_parse(key, out id))
                continue;
            
            PersonRow? person = PersonTable.get_instance().get_person(id);
            if (person == null || person.hidden)
                continue;
            
            int count = counts.get(key);
            if (count > best_count) {
                best_count = count;
                suggestion_person_id = id;
            }
        }
        
        if (suggestion_person_id < 0) {
            suggestion_box.hide();
            
            return;
        }
        
        PersonRow? person = PersonTable.get_instance().get_person(suggestion_person_id);
        string name = (person != null && !is_string_empty(person.name))
            ? person.name : _("this person");
        suggestion_label.set_text(ngettext("%d photo might be %s",
            "%d photos might be %s", best_count).printf(best_count, name));
        suggestion_label.show();
        review_button.show();
        suggestion_box.show();

    }
    
    private void on_review_suggestions() {
        if (suggestion_person_id < 0)
            return;
        
        SuggestionReviewDialog dialog = new SuggestionReviewDialog(suggestion_person_id);
        dialog.run();
        schedule_reload();
    }
    
    private PersonItem? selected_item() {
        if (get_view().get_selected_count() != 1)
            return null;
        
        return get_view().get_selected_at(0) as PersonItem;
    }
    
    private void on_people_changed() {
        schedule_reload("people changed");
    }
    
    private void schedule_reload(string reason = "scheduled") {
        if (reload_scheduled)
            return;
        
        reload_scheduled = true;
        Idle.add(() => {
            reload_scheduled = false;
            reload(reason);
            
            return false;
        });
    }
    
    private void on_scan_action(Gtk.Action? action) {
        Analysis.FaceIndexer.get_instance().scan_existing_library();
        // If every photo is already in FaceScanTable, nothing is queued.  Still
        // run grouping so Scan Library can turn existing detections into people.
        People.recluster();
        update_scan_ui();
    }
    
    private void on_scan_clicked() {
        on_scan_action(null);
    }
    
    private void on_pause_clicked() {
        Analysis.FaceIndexer indexer = Analysis.FaceIndexer.get_instance();
        if (indexer.is_paused())
            indexer.resume();
        else
            indexer.pause();
        
        update_scan_ui();
    }
    
    private void on_scan_started(int total) {
        update_scan_ui();
    }
    
    private void on_scan_progress(int completed, int total) {
        update_scan_ui();
    }
    
    private void on_scan_finished(int total) {
        schedule_reload("scan finished");
    }
    
    private void on_scan_paused(bool paused) {
        update_scan_ui();
    }
    
    private void update_scan_ui() {
        Analysis.FaceIndexer indexer = Analysis.FaceIndexer.get_instance();
        bool active = indexer.is_active();
        int completed = indexer.get_completed();
        int total = indexer.get_total();
        
        if (active) {
            progress_label.set_text(_("Analysing photos: %d of %d").printf(completed, total));
            progress_bar.set_fraction(total > 0 ? (double) completed / (double) total : 0.0);
            pause_button.set_label(indexer.is_paused() ? _("_Resume") : _("_Pause"));
            progress_label.show();
            progress_bar.show();
            pause_button.show();
            progress_row.show();
            header_box.show();
            header_box.queue_resize();
        } else {
            progress_row.hide();
        }
        
        bool empty = item_map.size == 0 && !active;
        if (empty) {
            if (cached_face_count == null)
                cached_face_count = FaceDetectionTable.get_instance().count();
            int face_count = (cached_face_count != null) ? cached_face_count : 0;
            bool has_faces = face_count > 0;
            empty_label.set_text(has_faces
                ? _("Faces are detected. People will appear once they are grouped.")
                : _("People will appear here after photos are scanned."));
            empty_label.show();
            empty_hint.show();
            scan_button.show();
            empty_box.show();
            header_box.show();
            header_box.queue_resize();
        } else {
            empty_box.hide();
        }
        scan_button.set_sensitive((Analysis.get_capabilities()
            & Spit.MediaAnalysis.Capabilities.FACES) != 0);
    }
    
    private void on_show_hidden(Gtk.Action action) {
        bool show = ((Gtk.ToggleAction) action).active;
        Config.get_instance().set_people_show_hidden(show);
        reload("show hidden");
    }
    
    private void on_name_person() {
        PersonItem? item = selected_item();
        if (item == null)
            return;
        
        PersonNameDialog dialog = new PersonNameDialog(item.person.name);
        string? name = dialog.execute();
        if (name == null || name == item.person.name)
            return;
        
        AppWindow.get_command_manager().execute(new RenamePersonCommand(item.person.id,
            name));
    }
    
    private void on_merge_person() {
        PersonItem? item = selected_item();
        if (item == null)
            return;
        
        MergePersonDialog dialog = new MergePersonDialog(item.person.id);
        int64? target_id = dialog.execute();
        if (target_id == null)
            return;
        
        PersonRow? target = PersonTable.get_instance().get_person(target_id);
        if (target == null)
            return;
        
        merge_people(item.person.id, target_id);
    }
    
    private void merge_people(int64 source_id, int64 target_id) {
        PersonRow? source = PersonTable.get_instance().get_person(source_id);
        PersonRow? target = PersonTable.get_instance().get_person(target_id);
        if (source == null || target == null || source.id == target.id)
            return;
        
        int64 merge_target = target_id;
        int64 merge_source = source_id;
        if (is_string_empty(target.name) && !is_string_empty(source.name)) {
            merge_target = source_id;
            merge_source = target_id;
        }
        
        PersonRow? named_source = PersonTable.get_instance().get_person(merge_source);
        PersonRow? named_target = PersonTable.get_instance().get_person(merge_target);
        if (named_source == null || named_target == null)
            return;
        
        if (!confirm_merge(named_source.name, named_target.name))
            return;
        
        AppWindow.get_command_manager().execute(new MergePeopleCommand(merge_target,
            merge_source));
    }
    
    private void on_hide_person() {
        PersonItem? item = selected_item();
        if (item == null)
            return;
        
        AppWindow.get_command_manager().execute(new HidePersonCommand(item.person.id,
            !item.person.hidden));
    }
    
    private void on_set_cover() {
        PersonItem? item = selected_item();
        if (item == null)
            return;
        
        KeyPhotoDialog dialog = new KeyPhotoDialog(item.person.id);
        int64? face_id = dialog.execute();
        if (face_id != null) {
            AppWindow.get_command_manager().execute(new SetPersonCoverCommand(
                item.person.id, face_id));
        }
    }
    
    private void on_delete_person() {
        PersonItem? item = selected_item();
        if (item == null)
            return;
        
        if (!confirm_delete_person(item.person.name))
            return;
        
        AppWindow.get_command_manager().execute(new DeletePersonCommand(item.person.id));
    }
}

}
