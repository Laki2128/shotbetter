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

/**
 * One person's photos, with a header showing their key face and editable name.
 */
public class PersonPage : CollectionPage {
    private const int KEY_FACE_SIZE = 96;
    private const int KEY_FACE_SCALE = 96;
    
    private int64 person_id;
    private Gtk.Image key_image;
    private Gtk.Entry name_entry;
    private Gtk.Label count_label;
    private Gtk.MenuItem not_this_item;
    private Gtk.MenuItem set_key_item;
    private Gtk.Widget? header_box;
    private bool updating_name = false;
    private bool connected = false;
    private bool refresh_scheduled = false;
    private uint refresh_source_id = 0;
    private bool page_destroyed = false;
    private int key_face_generation = 0;
    private Cancellable? key_face_cancellable = null;
    private Gee.ArrayList<int64?> loaded_photo_ids = new Gee.ArrayList<int64?>();
    private Gee.HashMap<int64?, Thumbnail> loaded_photo_map =
        new Gee.HashMap<int64?, Thumbnail>(Int64Keys.hash, Int64Keys.equal);
    private ViewportPreserver viewport_preserver = new ViewportPreserver();
    private bool photos_loaded = false;
    
    public PersonPage(int64 person_id) {
        base (get_person_name(person_id));
        
        this.person_id = person_id;
        
        setup_header();
        append_photo_context_items();
        
        People.Notifier.get_instance().changed.connect(on_people_changed);
        People.Notifier.get_instance().photos_changed.connect(on_people_changed);
        connected = true;
        
        refresh();
    }
    
    public override Gtk.Widget? get_page_header() {
        return header_box;
    }
    
    ~PersonPage() {
        disconnect_signals();
    }
    
    public override void destroy() {
        page_destroyed = true;
        if (refresh_source_id != 0) {
            Source.remove(refresh_source_id);
            refresh_source_id = 0;
        }
        refresh_scheduled = false;
        disconnect_signals();
        cancel_key_face();
        
        base.destroy();
    }

    protected override string get_view_empty_message() {
        return _("No available photos for this person. Their photos may be offline, in the trash, or unsupported RAW files.");
    }
    
    protected override string get_filter_no_match_message() {
        return _("No photos of this person match the current search or filter.");
    }

    private void disconnect_signals() {
        if (!connected)
            return;
        
        People.Notifier.get_instance().changed.disconnect(on_people_changed);
        People.Notifier.get_instance().photos_changed.disconnect(on_people_changed);
        connected = false;
    }
    
    public int64 get_person_id() {
        return person_id;
    }
    
    private static string get_person_name(int64 person_id) {
        PersonRow? person = PersonTable.get_instance().get_person(person_id);
        string? name = (person != null) ? person.name : null;
        
        return is_string_empty(name) ? _("Person") : name;
    }
    
    protected override void get_config_photos_sort(out bool sort_order, out int sort_by) {
        Config.get_instance().get_event_photos_sort(out sort_order, out sort_by);
    }
    
    protected override void set_config_photos_sort(bool sort_order, int sort_by) {
        Config.get_instance().set_event_photos_sort(sort_order, sort_by);
    }
    
    private void setup_header() {
        Gtk.HBox header = new Gtk.HBox(false, 12);
        header.set_border_width(10);
        
        key_image = new Gtk.Image();
        key_image.set_size_request(KEY_FACE_SIZE, KEY_FACE_SIZE);
        header.pack_start(key_image, false, false, 0);
        
        Gtk.VBox text_box = new Gtk.VBox(false, 4);
        name_entry = new Gtk.Entry();
        name_entry.set_has_frame(false);
        name_entry.set_tooltip_text(_("Click to rename this person"));
        name_entry.activate.connect(on_name_activated);
        name_entry.focus_out_event.connect(on_name_focus_out);
        text_box.pack_start(name_entry, false, false, 0);
        
        count_label = new Gtk.Label("");
        count_label.set_alignment(0, 0.5f);
        text_box.pack_start(count_label, false, false, 0);
        header.pack_start(text_box, true, true, 0);
        
        header.show_all();
        
        header_box = header;
        header.show_all();
    }
    
    private void append_photo_context_items() {
        Gtk.Menu? menu = get_item_context_menu();
        if (menu == null)
            return;
        
        Gtk.SeparatorMenuItem separator = new Gtk.SeparatorMenuItem();
        separator.show();
        menu.append(separator);
        
        not_this_item = new Gtk.MenuItem.with_label(_("This Is Not This Person"));
        not_this_item.activate.connect(on_remove_face_from_person);
        not_this_item.show();
        menu.append(not_this_item);
        
        set_key_item = new Gtk.MenuItem.with_mnemonic(_("Set Key _Photo"));
        set_key_item.activate.connect(on_set_cover_from_photo);
        set_key_item.show();
        menu.append(set_key_item);
    }
    
    protected override void init_collect_ui_filenames(Gee.List<string> ui_filenames) {
        base.init_collect_ui_filenames(ui_filenames);
        ui_filenames.add("people_person.ui");
    }
    
    protected override Gtk.ActionEntry[] init_collect_action_entries() {
        Gtk.ActionEntry[] actions = base.init_collect_action_entries();
        
        Gtk.ActionEntry people = { "PeopleMenu", null, TRANSLATABLE, null, null, null };
        people.label = _("_People");
        actions += people;
        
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
        
        Gtk.ActionEntry remove_face = { "RemoveFaceFromPerson", null, TRANSLATABLE, null,
            TRANSLATABLE, on_remove_face_from_person };
        remove_face.label = _("This Is Not This Person");
        actions += remove_face;
        
        Gtk.ActionEntry delete_person = { "DeletePerson", null, TRANSLATABLE, null, TRANSLATABLE,
            on_delete_person };
        delete_person.label = _("Delete Person");
        actions += delete_person;
        
        return actions;
    }
    
    protected override void update_actions(int selected_count, int count) {
        PersonRow? person = PersonTable.get_instance().get_person(person_id);
        if (person != null) {
            set_action_details("HidePerson",
                person.hidden ? _("Unhide Person") : _("Hide Person"), null, true);
            if (not_this_item != null)
                not_this_item.set_label(_("This Is Not %s").printf(
                    is_string_empty(person.name) ? _("This Person") : person.name));
        }
        
        LibraryPhoto? photo = selected_photo();
        bool has_face = photo != null && find_face_in_photo(photo) != null;
        set_action_sensitive("RemoveFaceFromPerson", has_face);
        set_action_sensitive("SetPersonCover",
            person != null && person.photo_count > 0);
        set_action_sensitive("NamePerson", person != null);
        set_action_sensitive("MergePerson", person != null);
        set_action_sensitive("HidePerson", person != null);
        set_action_sensitive("DeletePerson", person != null);
        
        if (not_this_item != null)
            not_this_item.set_sensitive(has_face);
        if (set_key_item != null)
            set_key_item.set_sensitive(photo != null && has_face);
        
        base.update_actions(selected_count, count);
    }
    
    private void refresh() {
        if (page_destroyed)
            return;

        PersonRow? person = PersonTable.get_instance().get_person(person_id);
        if (person == null)
            return;
        
        string display_name = is_string_empty(person.name) ? _("Person") : person.name;
        set_page_name(display_name);
        
        updating_name = true;
        if (!name_entry.has_focus)
            name_entry.set_text(is_string_empty(person.name) ? "" : person.name);
        updating_name = false;
        
        string count_text = ngettext("%d Photo", "%d Photos", person.photo_count).printf(
            person.photo_count);
        count_label.set_text(count_text);
        
        load_key_face(person);
        load_photos();
        update_actions(get_view().get_selected_count(), get_view().get_count());
    }
    
    private void cancel_key_face() {
        key_face_generation++;
        if (key_face_cancellable != null) {
            key_face_cancellable.cancel();
            key_face_cancellable = null;
        }
    }
    
    private void load_key_face(PersonRow person) {
        cancel_key_face();
        Cancellable cancellable = new Cancellable();
        key_face_cancellable = cancellable;
        int generation = key_face_generation;

        Gee.ArrayList<FaceDetectionRow> available =
            FaceDetectionTable.get_instance().get_available_for_person(person.id);
        Gee.ArrayList<FaceDetectionRow> candidates =
            FaceDetectionTable.order_cover_candidates(person, available);
        load_key_face_candidate(person.id, candidates, 0, generation,
            cancellable);
    }

    private void load_key_face_candidate(int64 person_id,
        Gee.ArrayList<FaceDetectionRow> candidates, int index, int generation,
        Cancellable cancellable) {
        if (generation != key_face_generation || cancellable.is_cancelled())
            return;

        if (index >= candidates.size) {
            set_key_face_placeholder();
            return;
        }

        FaceDetectionRow face = candidates[index];
        PersonSource source = new PersonSource(person_id, face);

        // Already rendered at this exact size: paint immediately.
        Gdk.Pixbuf? rendered = source.fetch_rendered(KEY_FACE_SCALE);
        if (rendered != null && set_key_face_image(rendered))
            return;

        Gdk.Pixbuf? cached = source.fetch_cached(KEY_FACE_SCALE);
        if (cached != null) {
            if (set_key_face_image(cached))
                return;
            load_key_face_candidate(person_id, candidates, index + 1, generation,
                cancellable);
            return;
        }

        if (index == 0)
            set_key_face_placeholder();

        source.fetch_async(KEY_FACE_SCALE, (pixbuf, err) => {
            if (generation != key_face_generation || cancellable.is_cancelled())
                return;

            if (pixbuf != null && set_key_face_image(pixbuf))
                return;
            // Rendering this candidate failed (unreadable/corrupt source); try
            // the next-best available face before falling back to a placeholder.
            load_key_face_candidate(person_id, candidates, index + 1, generation,
                cancellable);
        }, cancellable);
    }

    private bool set_key_face_image(Gdk.Pixbuf pixbuf) {
        Gdk.Pixbuf? scaled = (pixbuf.width == KEY_FACE_SIZE
            && pixbuf.height == KEY_FACE_SIZE) ? pixbuf
            : pixbuf.scale_simple(KEY_FACE_SIZE, KEY_FACE_SIZE,
                Gdk.InterpType.HYPER);
        if (scaled == null)
            return false;

        Gdk.Pixbuf? circular = Ui.circle_pixbuf(scaled);
        if (circular == null)
            return false;

        key_image.set_from_pixbuf(circular);

        return true;
    }

    private void set_key_face_placeholder() {
        Gdk.Pixbuf placeholder = PersonSource.create_placeholder_pixbuf(
            KEY_FACE_SIZE);
        Gdk.Pixbuf? circular = Ui.circle_pixbuf(placeholder);
        if (circular != null)
            key_image.set_from_pixbuf(circular);
        else
            key_image.clear();
    }
    
    private static int64 thumbnail_photo_id(Thumbnail thumbnail) {
        LibraryPhoto? photo = thumbnail.get_media_source() as LibraryPhoto;

        return (photo != null) ? photo.get_photo_id().id : -1;
    }

    private static bool contains_photo_id(Gee.ArrayList<int64?> ids, int64 photo_id) {
        for (int i = 0; i < ids.size; i++) {
            int64 id = ids.get(i);
            if (id == photo_id)
                return true;
        }

        return false;
    }

    private static void remove_photo_id(Gee.ArrayList<int64?> ids, int64 photo_id) {
        for (int i = 0; i < ids.size; i++) {
            int64 id = ids.get(i);
            if (id == photo_id) {
                ids.remove_at(i);

                return;
            }
        }
    }

    private bool selection_matches(Gee.ArrayList<DataView> desired) {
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

    private void load_photos() {
        // Boxed int64 keys need value hashing; the default identity hash makes
        // contains() fail, which used to add one view per face instead of one
        // per photo and left duplicate sources in the ViewCollection.
        int64[] available_ids =
            FaceDetectionTable.get_instance().get_available_photo_ids_for_person(person_id);
        Gee.ArrayList<int64?> desired_ids = new Gee.ArrayList<int64?>();
        Gee.ArrayList<LibraryPhoto> desired_photos = new Gee.ArrayList<LibraryPhoto>();
        Gee.HashSet<int64?> desired_set = new Gee.HashSet<int64?>(Int64Keys.hash,
            Int64Keys.equal);
        foreach (int64 raw_id in available_ids) {
            LibraryPhoto? photo = LibraryPhoto.global.fetch(PhotoID(raw_id));
            if (photo == null || photo.is_trashed() || photo.is_offline()
                || photo.get_file_format() == PhotoFileFormat.RAW) {
                warning("People: person %lld photo %lld passed the availability query but is not in LibraryPhoto.global; excluding it",
                    person_id, raw_id);
                continue;
            }

            desired_ids.add(raw_id);
            desired_photos.add(photo);
            desired_set.add(raw_id);
        }

        // The people notifier fires for renames, cover changes and unrelated
        // face work too.  Only update the photo grid when the set of photos
        // actually changed; otherwise keep the current views (and selection).
        bool unchanged = photos_loaded && desired_ids.size == loaded_photo_ids.size;
        if (unchanged) {
            foreach (int64? photo_id in loaded_photo_ids) {
                if (!desired_set.contains(photo_id)) {
                    unchanged = false;

                    break;
                }
            }
        }

        if (unchanged) {
            update_count_label();

            return;
        }

        Gee.ArrayList<int64?> old_order = new Gee.ArrayList<int64?>();
        foreach (DataObject object in get_view().get_all()) {
            Thumbnail? thumbnail = object as Thumbnail;
            if (thumbnail != null) {
                int64 id = thumbnail_photo_id(thumbnail);
                if (id >= 0)
                    old_order.add(id);
            }
        }

        Gee.ArrayList<int64?> previous_selected = new Gee.ArrayList<int64?>();
        foreach (DataView view in get_view().get_selected()) {
            Thumbnail? thumbnail = view as Thumbnail;
            if (thumbnail != null) {
                int64 id = thumbnail_photo_id(thumbnail);
                if (id >= 0)
                    previous_selected.add(id);
            }
        }

        Thumbnail? old_cursor = cursor as Thumbnail;
        Thumbnail? old_anchor = anchor as Thumbnail;
        int64 old_cursor_id = (old_cursor != null) ? thumbnail_photo_id(old_cursor) : -1;
        int64 old_anchor_id = (old_anchor != null) ? thumbnail_photo_id(old_anchor) : -1;
        viewport_preserver.capture(get_hadjustment(), get_vadjustment());

        Marker stale = get_view().start_marking();
        Gee.ArrayList<int64?> stale_ids = new Gee.ArrayList<int64?>();
        foreach (int64? photo_id in loaded_photo_ids) {
            if (desired_set.contains(photo_id))
                continue;

            Thumbnail? old_thumbnail = loaded_photo_map.get(photo_id);
            if (old_thumbnail != null) {
                stale.mark(old_thumbnail);
                stale_ids.add(photo_id);
            }
        }
        if (stale_ids.size > 0) {
            get_view().remove_marked(stale);
            foreach (int64? photo_id in stale_ids) {
                loaded_photo_map.unset(photo_id);
                remove_photo_id(loaded_photo_ids, photo_id);
            }
        }

        Gee.ArrayList<DataObject> added = new Gee.ArrayList<DataObject>();
        for (int i = 0; i < desired_ids.size; i++) {
            int64 photo_id = desired_ids.get(i);
            if (loaded_photo_map.has_key(photo_id))
                continue;

            Thumbnail thumbnail = new Thumbnail(desired_photos.get(i), get_thumb_size());
            loaded_photo_map.set(photo_id, thumbnail);
            loaded_photo_ids.add(photo_id);
            added.add(thumbnail);
        }
        if (added.size > 0)
            get_view().add_many(added);

        Gee.ArrayList<int64?> selected_ids = new Gee.ArrayList<int64?>();
        foreach (int64? photo_id in previous_selected) {
            if (desired_set.contains(photo_id) && !contains_photo_id(selected_ids, photo_id))
                selected_ids.add(photo_id);
        }

        if (selected_ids.size < previous_selected.size && old_order.size > 0) {
            bool[] survives = new bool[old_order.size];
            for (int i = 0; i < old_order.size; i++)
                survives[i] = desired_set.contains(old_order.get(i));

            foreach (int64? missing_id in previous_selected) {
                if (desired_set.contains(missing_id))
                    continue;

                int old_index = -1;
                for (int i = 0; i < old_order.size; i++) {
                    if (old_order.get(i) == missing_id) {
                        old_index = i;
                        break;
                    }
                }
                int neighbor_index =
                    SelectionRestore.nearest_surviving_index(old_index, survives);
                if (neighbor_index < 0)
                    continue;

                int64 neighbor_id = old_order.get(neighbor_index);
                if (!contains_photo_id(selected_ids, neighbor_id))
                    selected_ids.add(neighbor_id);
            }
        }

        Gee.ArrayList<DataView> selected_views = new Gee.ArrayList<DataView>();
        foreach (int64? photo_id in selected_ids) {
            Thumbnail? thumbnail = loaded_photo_map.get(photo_id);
            if (thumbnail != null)
                selected_views.add(thumbnail);
        }
        if (!selection_matches(selected_views)) {
            get_view().unselect_all();
            if (selected_views.size > 0) {
                Marker selection = get_view().start_marking();
                selection.mark_many(selected_views);
                get_view().select_marked(selection);
            }
        }

        Thumbnail? restored_cursor = (old_cursor_id >= 0
            && loaded_photo_map.has_key(old_cursor_id))
            ? loaded_photo_map.get(old_cursor_id) : null;
        Thumbnail? restored_anchor = (old_anchor_id >= 0
            && loaded_photo_map.has_key(old_anchor_id))
            ? loaded_photo_map.get(old_anchor_id) : null;
        if (restored_cursor == null && selected_views.size > 0)
            restored_cursor = selected_views.get(0) as Thumbnail;
        if (restored_anchor == null && restored_cursor != null)
            restored_anchor = restored_cursor;
        if (restored_cursor == null && restored_anchor != null)
            restored_cursor = restored_anchor;
        cursor = restored_cursor;
        anchor = restored_anchor;

        photos_loaded = true;

        int displayed_count = loaded_photo_ids.size;
        PersonRow? person = PersonTable.get_instance().get_person(person_id);
        int expected = (person != null) ? person.photo_count : displayed_count;
        if (expected != displayed_count) {
            warning("People: person %lld count mismatch (catalogue %d, displayed %d)",
                person_id, expected, displayed_count);
        }
        string count_text = ngettext("%d Photo", "%d Photos", displayed_count).printf(
            displayed_count);
        count_label.set_text(count_text);

        viewport_preserver.restore();
        viewport_preserver.restore_deferred();
    }

    private void update_count_label() {
        PersonRow? person = PersonTable.get_instance().get_person(person_id);
        int count = (person != null) ? person.photo_count : 0;
        count_label.set_text(ngettext("%d Photo", "%d Photos", count).printf(count));
    }
    
    private LibraryPhoto? selected_photo() {
        if (get_view().get_selected_count() != 1)
            return null;
        
        return get_view().get_selected_at(0).get_source() as LibraryPhoto;
    }
    
    private FaceDetectionRow? find_face_in_photo(LibraryPhoto photo) {
        FaceDetectionRow? best = null;
        foreach (FaceDetectionRow face in
            FaceDetectionTable.get_instance().get_for_photo(photo.get_photo_id())) {
            if (face.person_id != person_id || face.state == FaceState.REJECTED)
                continue;
            
            if (best == null || face.quality > best.quality
                || (face.quality == best.quality && face.confidence > best.confidence))
                best = face;
        }
        
        return best;
    }

    private int64[] find_faces_in_photo(LibraryPhoto photo) {
        int64[] ids = new int64[0];
        foreach (FaceDetectionRow face in
            FaceDetectionTable.get_instance().get_for_photo(photo.get_photo_id())) {
            if (face.person_id == person_id && face.state != FaceState.REJECTED)
                ids += face.id;
        }

        return ids;
    }
    
    private void on_people_changed() {
        if (page_destroyed || refresh_scheduled)
            return;
        
        refresh_scheduled = true;
        refresh_source_id = Idle.add(() => {
            refresh_source_id = 0;
            refresh_scheduled = false;
            if (!page_destroyed)
                refresh();
            
            return false;
        });
    }
    
    private void on_name_activated() {
        commit_name();
    }
    
    private bool on_name_focus_out(Gdk.EventFocus event) {
        commit_name();
        
        return false;
    }
    
    private void commit_name() {
        if (updating_name)
            return;
        
        PersonRow? person = PersonTable.get_instance().get_person(person_id);
        if (person == null)
            return;
        
        string name = name_entry.get_text().strip();
        string? old_name = person.name;
        if ((name == "" && is_string_empty(old_name)) || name == old_name)
            return;
        
        AppWindow.get_command_manager().execute(new RenamePersonCommand(person_id,
            name == "" ? null : name));
    }
    
    private void on_name_person() {
        PersonRow? person = PersonTable.get_instance().get_person(person_id);
        if (person == null)
            return;
        
        PersonNameDialog dialog = new PersonNameDialog(person.name);
        string? name = dialog.execute();
        if (name != null && name != person.name) {
            AppWindow.get_command_manager().execute(new RenamePersonCommand(person_id,
                name));
        }
    }
    
    private void on_merge_person() {
        PersonRow? person = PersonTable.get_instance().get_person(person_id);
        if (person == null)
            return;
        
        MergePersonDialog dialog = new MergePersonDialog(person_id);
        int64? target_id = dialog.execute();
        if (target_id == null)
            return;
        
        PersonRow? target = PersonTable.get_instance().get_person(target_id);
        if (target == null)
            return;
        
        int64 source_id = person_id;
        int64 merge_target = target_id;
        if (is_string_empty(target.name) && !is_string_empty(person.name)) {
            merge_target = source_id;
            source_id = target_id;
        }
        
        PersonRow? source = PersonTable.get_instance().get_person(source_id);
        PersonRow? final_target = PersonTable.get_instance().get_person(merge_target);
        if (source == null || final_target == null
            || !confirm_merge(source.name, final_target.name))
            return;
        
        AppWindow.get_command_manager().execute(new MergePeopleCommand(merge_target,
            source_id));
        LibraryWindow.get_app().switch_to_person(merge_target);
    }
    
    private void on_hide_person() {
        PersonRow? person = PersonTable.get_instance().get_person(person_id);
        if (person == null)
            return;
        
        AppWindow.get_command_manager().execute(new HidePersonCommand(person_id,
            !person.hidden));
    }
    
    private void on_set_cover() {
        PersonRow? person = PersonTable.get_instance().get_person(person_id);
        if (person == null)
            return;

        KeyPhotoDialog dialog = new KeyPhotoDialog(person_id);
        int64? face_id = dialog.execute();
        if (face_id != null) {
            AppWindow.get_command_manager().execute(new SetPersonCoverCommand(person_id,
                face_id));
        }
    }
    
    private void on_set_cover_from_photo() {
        LibraryPhoto? photo = selected_photo();
        FaceDetectionRow? face = (photo != null) ? find_face_in_photo(photo) : null;
        if (face == null) {
            on_set_cover();

            return;
        }

        AppWindow.get_command_manager().execute(new SetPersonCoverCommand(person_id,
            face.id));
    }
    
    private void on_remove_face_from_person() {
        LibraryPhoto? photo = selected_photo();
        if (photo == null)
            return;
        
        int64[] faces = find_faces_in_photo(photo);
        if (faces.length == 0)
            return;
        
        AppWindow.get_command_manager().execute(
            new RemoveFaceFromPersonCommand.for_faces(faces, person_id));
    }
    
    private void on_delete_person() {
        PersonRow? person = PersonTable.get_instance().get_person(person_id);
        if (person == null)
            return;
        
        if (!confirm_delete_person(person.name))
            return;
        
        AppWindow.get_command_manager().execute(new DeletePersonCommand(person_id));
        LibraryWindow.get_app().switch_to_people();
    }
}

}
