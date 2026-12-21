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

namespace People {

    private enum PersonNameFilter {
        ALL,
        NAMED,
        UNNAMED
    }
    
    private enum PersonSortMode {
        NAME,
        PHOTO_COUNT
    }

/**
 * People overview: one circular tile per person, plus scan progress and the
 * empty state.  The structure intentionally mirrors Albums.DirectoryPage.
 */
public class DirectoryPage : CheckerboardPage {
    public const string NAME = _("People");
    
    private Gee.HashMap<int64?, PersonItem> item_map =
        new Gee.HashMap<int64?, PersonItem>(Int64Keys.hash, Int64Keys.equal);
    private Gtk.Box header_box;
    private Gtk.Box empty_box;
    private Gtk.Label empty_label;
    private Gtk.Label empty_hint;
    private Gtk.Button scan_button;
    private Gee.ArrayList<Gtk.ToolItem> search_bar_items =
        new Gee.ArrayList<Gtk.ToolItem>();
    private Gtk.ToolItem search_status_item;
    private Gtk.Label search_status_label;
    private Gtk.ComboBox name_filter_combo;
    private Gtk.ComboBox sort_combo;
    private Gtk.ToggleToolButton hidden_tool_button;
    private Gtk.ToggleAction? show_hidden_action = null;
    private bool syncing_hidden_toggle = false;
    private Gtk.ToolButton show_all_tool_button;
    private Gtk.ToolButton review_tool_button;
    private Gtk.ToolButton scan_tool_button;
    private PersonSortMode sort_mode = PersonSortMode.PHOTO_COUNT;
    private int64 suggestion_person_id = -1;
    private bool signals_connected = false;
    private bool reload_scheduled = false;
    private bool show_all_unnamed = false;
    private int? cached_face_count = null;
    private int last_held_back = 0;
    private int last_min_unnamed_photos = FALLBACK_MIN_UNNAMED_PHOTOS;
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
        
        get_view().set_comparator(person_photo_count_comparator, null);
        
        init_item_context_menu("/PeopleDirectoryContextMenu");
        init_page_context_menu("/PeopleDirectoryContextMenu");
        
        setup_chrome();
        setup_search_bar_items();
        setup_search_status();
        setup_drag_merge();
        reload("initial");
        
        People.Notifier.get_instance().changed.connect(on_people_changed);
        People.Notifier.get_instance().photos_changed.connect(on_people_changed);
        get_view().items_visibility_changed.connect(on_view_visibility_changed);
        Analysis.FaceIndexer.get_instance().started.connect(on_scan_started);
        Analysis.FaceIndexer.get_instance().progress.connect(on_scan_progress);
        Analysis.FaceIndexer.get_instance().finished.connect(on_scan_finished);
        Analysis.FaceIndexer.get_instance().paused_changed.connect(on_scan_paused);
        Config.get_instance().bool_changed.connect(on_config_bool_changed);
        Config.get_instance().int_changed.connect(on_config_int_changed);
        Config.get_instance().double_changed.connect(on_config_double_changed);
        signals_connected = true;
        
        update_scan_ui();
    }
    
    public override Gtk.Widget? get_page_header() {
        return header_box;
    }
    
    public override Gee.Collection<Gtk.ToolItem>? get_search_bar_items() {
        return search_bar_items;
    }
    
    public override Gtk.ToolItem? get_search_bar_status() {
        return search_status_item;
    }

    public override void switched_to() {
        base.switched_to();
        update_scan_ui();
    }
    
    ~DirectoryPage() {
        if (show_hidden_action != null)
            show_hidden_action.toggled.disconnect(on_show_hidden_action_toggled);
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
        People.Notifier.get_instance().photos_changed.disconnect(on_people_changed);
        get_view().items_visibility_changed.disconnect(on_view_visibility_changed);
        Analysis.FaceIndexer.get_instance().started.disconnect(on_scan_started);
        Analysis.FaceIndexer.get_instance().progress.disconnect(on_scan_progress);
        Analysis.FaceIndexer.get_instance().finished.disconnect(on_scan_finished);
        Analysis.FaceIndexer.get_instance().paused_changed.disconnect(on_scan_paused);
        Config.get_instance().bool_changed.disconnect(on_config_bool_changed);
        Config.get_instance().int_changed.disconnect(on_config_int_changed);
        Config.get_instance().double_changed.disconnect(on_config_double_changed);
        signals_connected = false;
    }

    private void on_config_bool_changed(string path, bool value) {
        if (path.has_prefix("/apps/shotbetter/people/"))
            schedule_reload("people setting changed");
    }

    private void on_config_int_changed(string path, int value) {
        if (path.has_prefix("/apps/shotbetter/people/")
            || path == Config.STRING_BLOCKED_FOLDERS)
            schedule_reload("people setting changed");
    }

    private void on_config_double_changed(string path, double value) {
        if (path.has_prefix("/apps/shotbetter/people/"))
            schedule_reload("people setting changed");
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
        header_box = new Gtk.VBox(false, 0);
        
        empty_box = new Gtk.VBox(false, 6);
        empty_box.set_border_width(18);
        empty_label = new Gtk.Label("");
        empty_label.set_alignment(0.5f, 0.5f);
        empty_label.set_line_wrap(true);
        empty_box.pack_start(empty_label, false, false, 0);
        
        empty_hint = new Gtk.Label("");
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
    
    private void set_empty_message(string title, string hint) {
        empty_label.set_markup("<b>%s</b>".printf(guarded_markup_escape_text(title)));
        empty_hint.set_text(hint);
    }

    private void setup_search_status() {
        search_status_label = new Gtk.Label("");
        search_status_label.set_alignment(1.0f, 0.5f);
        search_status_label.set_ellipsize(Pango.EllipsizeMode.END);
        search_status_label.set_max_width_chars(32);

        Gtk.Alignment alignment = new Gtk.Alignment(1.0f, 0.5f, 0, 0);
        alignment.set_padding(0, 0, 8, 8);
        alignment.add(search_status_label);

        search_status_item = new Gtk.ToolItem();
        search_status_item.add(alignment);
        search_status_item.show_all();
        search_status_item.hide();
    }

    private void setup_search_bar_items() {
        name_filter_combo = new Gtk.ComboBox.text();
        name_filter_combo.append_text(_("All"));
        name_filter_combo.append_text(_("Named"));
        name_filter_combo.append_text(_("Unnamed"));
        name_filter_combo.set_active(0);
        name_filter_combo.set_tooltip_text(
            _("Show all people, only named people, or only unnamed people"));
        name_filter_combo.changed.connect(on_name_filter_changed);
        search_bar_items.add(make_labeled_tool_item(Gtk.Stock.FIND,
            _("Filter:"), name_filter_combo));
        
        hidden_tool_button = new Gtk.ToggleToolButton();
        hidden_tool_button.set_stock_id(Resources.PEOPLE_HIDDEN);
        hidden_tool_button.set_label(_("Hidden"));
        hidden_tool_button.set_tooltip_text(_("Show hidden people"));
        hidden_tool_button.set_active(Config.get_instance().get_people_show_hidden());
        hidden_tool_button.toggled.connect(on_hidden_tool_toggled);
        show_hidden_action = ui.get_action("/MenuBar/ViewMenu/ShowHiddenPeople")
            as Gtk.ToggleAction;
        if (show_hidden_action != null) {
            hidden_tool_button.set_active(show_hidden_action.active);
            show_hidden_action.toggled.connect(on_show_hidden_action_toggled);
        }
        hidden_tool_button.show_all();
        search_bar_items.add(hidden_tool_button);
        
        sort_combo = new Gtk.ComboBox.text();
        sort_combo.append_text(_("Name"));
        sort_combo.append_text(_("Photo count"));
        sort_combo.set_active(1);
        sort_combo.set_tooltip_text(_("Sort people by name or by number of photos"));
        sort_combo.changed.connect(on_sort_changed);
        search_bar_items.add(make_labeled_tool_item(Gtk.Stock.SORT_ASCENDING,
            _("Sort:"), sort_combo));
        
        show_all_tool_button = new Gtk.ToolButton(null, _("Show All"));
        show_all_tool_button.set_stock_id(Gtk.Stock.GO_DOWN);
        show_all_tool_button.set_label(_("Show All"));
        show_all_tool_button.set_tooltip_text(
            _("Show unnamed people with fewer photos"));
        show_all_tool_button.clicked.connect(on_show_all_unnamed);
        show_all_tool_button.show_all();
        show_all_tool_button.hide();
        search_bar_items.add(show_all_tool_button);
        
        review_tool_button = new Gtk.ToolButton(null, _("Review"));
        review_tool_button.set_icon_widget(new Gtk.Image.from_stock(
            Gtk.Stock.DIALOG_QUESTION, Gtk.IconSize.SMALL_TOOLBAR));
        review_tool_button.set_tooltip_text(_("Review suggested people"));
        review_tool_button.clicked.connect(on_review_suggestions);
        review_tool_button.show_all();
        review_tool_button.hide();
        search_bar_items.add(review_tool_button);
        
        scan_tool_button = new Gtk.ToolButton(null, _("Scan"));
        scan_tool_button.set_stock_id(Gtk.Stock.REFRESH);
        scan_tool_button.set_label(_("Scan"));
        scan_tool_button.set_tooltip_text(_("Scan the library for faces and group them into people"));
        scan_tool_button.clicked.connect(on_scan_tool_clicked);
        scan_tool_button.show_all();
        search_bar_items.add(scan_tool_button);
    }
    
    private static Gtk.ToolItem make_labeled_tool_item(string stock_id,
        string label_text, Gtk.ComboBox combo) {
        Gtk.HBox box = new Gtk.HBox(false, 4);
        Gtk.Image image = new Gtk.Image.from_stock(stock_id, Gtk.IconSize.SMALL_TOOLBAR);
        Gtk.Label label = new Gtk.Label(label_text);
        label.set_alignment(0, 0.5f);
        box.pack_start(image, false, false, 0);
        box.pack_start(label, false, false, 0);
        box.pack_start(combo, false, false, 0);
        
        Gtk.ToolItem item = new Gtk.ToolItem();
        item.add(box);
        item.show_all();
        
        return item;
    }
    
    private void on_name_filter_changed() {
        if (name_filter_combo == null)
            return;
        
        PersonNameFilter filter = PersonNameFilter.ALL;
        int active = name_filter_combo.get_active();
        if (active == 1)
            filter = PersonNameFilter.NAMED;
        else if (active == 2)
            filter = PersonNameFilter.UNNAMED;
        
        search_filter.name_filter = filter;
        search_filter.refresh();
    }
    
    private void on_sort_changed() {
        if (sort_combo == null)
            return;
        
        sort_mode = (sort_combo.get_active() == 0)
            ? PersonSortMode.NAME : PersonSortMode.PHOTO_COUNT;
        if (sort_mode == PersonSortMode.NAME)
            get_view().set_comparator(person_name_comparator, null);
        else
            get_view().set_comparator(person_photo_count_comparator, null);
    }
    
    private void on_scan_tool_clicked() {
        Analysis.FaceIndexer indexer = Analysis.FaceIndexer.get_instance();
        if (!indexer.is_active()) {
            on_scan_action(null);
            
            return;
        }
        
        if (indexer.is_paused())
            indexer.resume();
        else
            indexer.pause();
        
        update_scan_ui();
    }
    
    private void on_hidden_tool_toggled() {
        if (syncing_hidden_toggle)
            return;
        
        if (show_hidden_action != null) {
            // The action owns the preference update and the reload.
            show_hidden_action.set_active(hidden_tool_button.active);
        } else {
            Config.get_instance().set_people_show_hidden(hidden_tool_button.active);
            reload("show hidden");
        }
    }
    
    private void on_show_hidden_action_toggled(Gtk.Action action) {
        syncing_hidden_toggle = true;
        hidden_tool_button.set_active(((Gtk.ToggleAction) action).active);
        syncing_hidden_toggle = false;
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

        Gtk.ActionEntry regroup = { "PeopleRegroup", null, TRANSLATABLE, null, TRANSLATABLE,
            on_regroup_action };
        regroup.label = _("_Regroup People...");
        actions += regroup;
        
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
    
    protected override string get_filter_no_match_message() {
        return _("No people found");
    }

    public override SearchViewFilter get_search_view_filter() {
        return search_filter;
    }
    
    private class PersonSearchViewFilter : SearchViewFilter {
        public PersonNameFilter name_filter { get; set; default = PersonNameFilter.ALL; }
        
        public override uint get_criteria() {
            return SearchFilterCriteria.NAME;
        }
        
        public override string? get_search_tooltip() {
            return _("Search people by name");
        }
        
        public override bool predicate(DataView view) {
            PersonItem? item = view as PersonItem;
            if (item == null)
                return false;
            
            bool named = !is_string_empty(item.person.name);
            if (name_filter == PersonNameFilter.NAMED && !named)
                return false;
            if (name_filter == PersonNameFilter.UNNAMED && named)
                return false;
            
            if (is_string_empty(get_search_filter()))
                return true;
            
            string name = (item.person.name ?? _("Add Name")).down();
            foreach (unowned string word in get_search_filter_words()) {
                if (!name.contains(word))
                    return false;
            }
            
            return true;
        }
    }
    
    private static int64 person_photo_count_comparator(void *a, void *b) {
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
    
    private static int64 person_name_comparator(void *a, void *b) {
        PersonItem *a_item = (PersonItem *) a;
        PersonItem *b_item = (PersonItem *) b;
        string a_name = a_item->person.name ?? "";
        string b_name = b_item->person.name ?? "";
        bool a_named = a_name != "";
        bool b_named = b_name != "";
        
        if (a_named != b_named)
            return a_named ? -1 : 1;
        
        int name_order = a_name.collate(b_name);
        if (name_order != 0)
            return name_order;
        
        return (int64) (a_item->person.id - b_item->person.id);
    }
    
    private void reload(string reason = "manual") {
        int64 started = GLib.get_monotonic_time();
        cached_face_count = null;
        
        Gee.ArrayList<int64?> selected_ids = new Gee.ArrayList<int64?>();
        foreach (DataView view in get_view().get_selected()) {
            PersonItem? item = view as PersonItem;
            if (item != null)
                selected_ids.add(item.person.id);
        }
        PersonItem? old_cursor = cursor as PersonItem;
        PersonItem? old_anchor = anchor as PersonItem;
        int64 old_cursor_id = (old_cursor != null) ? old_cursor.person.id : -1;
        int64 old_anchor_id = (old_anchor != null) ? old_anchor.person.id : -1;
        ViewportPreserver viewport_preserver = new ViewportPreserver();
        viewport_preserver.capture(get_hadjustment(), get_vadjustment());
        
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
        foreach (PersonRow person in people) {
            bool named = !is_string_empty(person.name);
            // Named people stay visible with an explicit "No available photos"
            // state even when all their photos are offline/trashed/RAW.
            if (!named && person.photo_count == 0)
                continue;
            if (!named)
                unnamed_seen++;
            if (!named && !show_all_unnamed
                && person.photo_count < min_unnamed_photos) {
                small_unnamed++;
                continue;
            }
            
            desired.set(person.id, person);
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

        Gee.ArrayList<DataView> selected_views = new Gee.ArrayList<DataView>();
        foreach (int64? id in selected_ids) {
            PersonItem? item = item_map.has_key(id) ? item_map.get(id) : null;
            if (item != null && get_view().contains(item))
                selected_views.add(item);
        }
        if (!directory_selection_matches(selected_views)) {
            get_view().unselect_all();
            if (selected_views.size > 0) {
                Marker selection = get_view().start_marking();
                selection.mark_many(selected_views);
                get_view().select_marked(selection);
            }
        }

        PersonItem? restored_cursor = (old_cursor_id >= 0 && item_map.has_key(old_cursor_id))
            ? item_map.get(old_cursor_id) : null;
        if (restored_cursor != null && !get_view().contains(restored_cursor))
            restored_cursor = null;
        PersonItem? restored_anchor = (old_anchor_id >= 0 && item_map.has_key(old_anchor_id))
            ? item_map.get(old_anchor_id) : null;
        if (restored_anchor != null && !get_view().contains(restored_anchor))
            restored_anchor = null;
        if (restored_cursor == null && selected_views.size > 0)
            restored_cursor = selected_views.get(0) as PersonItem;
        if (restored_anchor == null && restored_cursor != null)
            restored_anchor = restored_cursor;
        if (restored_cursor == null && restored_anchor != null)
            restored_cursor = restored_anchor;
        cursor = restored_cursor;
        anchor = restored_anchor;
        
        update_filter_row(show_all_unnamed, small_unnamed, unnamed_seen,
            min_unnamed_photos);
        last_held_back = show_all_unnamed ? 0 : small_unnamed;
        last_min_unnamed_photos = min_unnamed_photos;
        update_scan_ui();
        update_suggestions();
        update_status();
        
        log_reload(reason, started, item_map.size, small_unnamed);

        viewport_preserver.restore();
        viewport_preserver.restore_deferred();
    }

    private bool directory_selection_matches(Gee.ArrayList<DataView> desired) {
        if (get_view().get_selected_count() != desired.size)
            return false;

        Gee.HashSet<DataView> wanted = new Gee.HashSet<DataView>();
        wanted.add_all(desired);
        foreach (DataView view in get_view().get_selected()) {
            if (!wanted.contains(view))
                return false;
        }

        return true;
    }
    
    private void update_filter_row(bool show_all, int small_unnamed, int unnamed_seen,
        int min_unnamed_photos) {
        if (show_all_tool_button == null)
            return;
        
        bool show_all_available = (show_all && unnamed_seen > 0) || small_unnamed > 0;
        if (!show_all_available) {
            show_all_tool_button.hide();
            
            return;
        }
        
        bool showing_fewer = show_all && unnamed_seen > 0;
        show_all_tool_button.set_stock_id(showing_fewer
            ? Gtk.Stock.GO_UP : Gtk.Stock.GO_DOWN);
        if (showing_fewer) {
            show_all_tool_button.set_label(_("Show Fewer"));
            show_all_tool_button.set_tooltip_text(
                _("Hide unnamed people with fewer than %d photos").printf(
                min_unnamed_photos));
        } else {
            show_all_tool_button.set_label(_("Show All (%d)").printf(small_unnamed));
            show_all_tool_button.set_tooltip_text(ngettext(
                "%d unnamed person has fewer than %d photos and is hidden.  Click to show them.",
                "%d unnamed people have fewer than %d photos and are hidden.  Click to show them.",
                small_unnamed).printf(small_unnamed, min_unnamed_photos));
        }
        show_all_tool_button.show();
    }
    
    private void update_status() {
        if (search_status_item == null || search_status_label == null)
            return;

        int total = item_map.size + last_held_back;
        if (total <= 0) {
            search_status_label.set_text("");
            search_status_item.hide();
            
            return;
        }
        
        int visible = get_view().get_count();
        if (visible >= total) {
            search_status_label.set_text(ngettext("%d person", "%d people",
                total).printf(total));
            search_status_label.set_tooltip_text(_("People in your library"));
        } else {
            search_status_label.set_text(_("%d of %d people").printf(visible, total));
            string tooltip = _("Showing %d of %d people after filtering").printf(visible,
                total);
            if (last_held_back > 0) {
                tooltip += "\n" + ngettext(
                    "%d unnamed person with fewer than %d photos is hidden.",
                    "%d unnamed people with fewer than %d photos are hidden.",
                    last_held_back).printf(last_held_back, last_min_unnamed_photos);
            }
            search_status_label.set_tooltip_text(tooltip);
        }
        
        search_status_item.show_all();
    }

    private void on_view_visibility_changed(Gee.Collection<DataView> changed) {
        update_status();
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
        // One grouped count query instead of loading every suggestion row and
        // then looking up each person.
        Gee.HashMap<int64?, int> counts =
            FaceDetectionTable.get_instance().get_suggestion_counts();

        suggestion_person_id = -1;
        int best_count = 0;
        foreach (int64? key in counts.keys) {
            int count = counts.get(key);
            if (count > best_count) {
                best_count = count;
                suggestion_person_id = key;
            }
        }

        if (suggestion_person_id < 0) {
            if (review_tool_button != null)
                review_tool_button.hide();

            return;
        }

        PersonRow? person = PersonTable.get_instance().get_person(suggestion_person_id);
        string name = (person != null && !is_string_empty(person.name))
            ? person.name : _("this person");
        if (review_tool_button != null) {
            review_tool_button.set_label(_("Review (%d)").printf(best_count));
            review_tool_button.set_tooltip_text(ngettext(
                "%d photo might be %s.  Click to review it.",
                "%d photos might be %s.  Click to review them.",
                best_count).printf(best_count, name));
            review_tool_button.show();
        }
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

    private void on_regroup_action(Gtk.Action? action) {
        if (!confirm_regroup_people())
            return;

        People.regroup_people();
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
        bool paused = indexer.is_paused();
        int completed = indexer.get_completed();
        int total = indexer.get_total();
        bool can_scan = (Analysis.get_capabilities()
            & Spit.MediaAnalysis.Capabilities.FACES) != 0;
        
        bool empty = item_map.size == 0 && !active;
        if (empty) {
            if (last_held_back > 0) {
                set_empty_message(_("People are hidden"),
                    ngettext("%d unnamed person has fewer than %d photos.  Use Show All in the search bar to include them.",
                        "%d unnamed people have fewer than %d photos.  Use Show All in the search bar to include them.",
                        last_held_back).printf(last_held_back,
                        last_min_unnamed_photos));
            } else {
                if (cached_face_count == null)
                    cached_face_count = FaceDetectionTable.get_instance().count();
                int face_count = (cached_face_count != null) ? cached_face_count : 0;
                bool has_hidden_people =
                    PersonTable.get_instance().get_people(false).size == 0
                    && PersonTable.get_instance().get_people(true).size > 0;
                if (face_count > 0 && has_hidden_people) {
                    set_empty_message(_("People are hidden"),
                        _("All people are hidden.  Use Show Hidden in the search bar to include them."));
                } else if (face_count > 0) {
                    set_empty_message(_("Faces detected"),
                        _("People will appear once detected faces are grouped."));
                } else {
                    set_empty_message(_("No people yet"),
                        _("Face analysis runs locally on this computer.  Scan your library to get started."));
                }
            }
            empty_label.show();
            empty_hint.show();
            scan_button.show();
            empty_box.show();
            header_box.show_all();
            header_box.queue_resize();
        } else {
            empty_box.hide();
            header_box.hide();
        }
        scan_button.set_sensitive(can_scan);
        
        if (scan_tool_button != null) {
            scan_tool_button.set_sensitive(can_scan);
            if (active) {
                scan_tool_button.set_stock_id(paused
                    ? Gtk.Stock.MEDIA_PLAY : Gtk.Stock.MEDIA_PAUSE);
                scan_tool_button.set_label(paused ? _("Resume") : _("Pause"));
                scan_tool_button.set_tooltip_text(_("Analysing photos: %d of %d").printf(
                    completed, total));
            } else {
                scan_tool_button.set_stock_id(Gtk.Stock.REFRESH);
                scan_tool_button.set_label(_("Scan"));
                scan_tool_button.set_tooltip_text(
                    _("Scan the library for faces and group them into people"));
            }
        }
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
