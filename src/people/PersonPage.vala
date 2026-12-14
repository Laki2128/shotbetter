/* Copyright 2026
 *
 * This software is licensed under the GNU Lesser General Public License
 * (version 2.1 or later).  See the COPYING file in this distribution.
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
    
    public PersonPage(int64 person_id) {
        base (get_person_name(person_id));
        
        this.person_id = person_id;
        
        setup_header();
        append_photo_context_items();
        
        People.Notifier.get_instance().changed.connect(on_people_changed);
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
        disconnect_signals();
        
        base.destroy();
    }
    
    private void disconnect_signals() {
        if (!connected)
            return;
        
        People.Notifier.get_instance().changed.disconnect(on_people_changed);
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
        set_action_sensitive("SetPersonCover", photo != null);
        set_action_sensitive("NamePerson", true);
        set_action_sensitive("MergePerson", true);
        set_action_sensitive("HidePerson", true);
        set_action_sensitive("DeletePerson", true);
        
        if (not_this_item != null)
            not_this_item.set_sensitive(has_face);
        if (set_key_item != null)
            set_key_item.set_sensitive(photo != null);
        
        base.update_actions(selected_count, count);
    }
    
    private void refresh() {
        PersonRow? person = PersonTable.get_instance().get_person(person_id);
        if (person == null) {
            LibraryWindow.get_app().switch_to_people();
            
            return;
        }
        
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
    
    private void load_key_face(PersonRow person) {
        Gee.ArrayList<FaceDetectionRow> faces =
            FaceDetectionTable.get_instance().get_for_person(person.id);
        FaceDetectionRow? cover = choose_cover(person, faces);
        
        try {
            PersonSource source = new PersonSource(person.id, cover);
            Gdk.Pixbuf? pixbuf = source.get_thumbnail(KEY_FACE_SCALE);
            if (pixbuf != null) {
                Gdk.Pixbuf? scaled = (pixbuf.width == KEY_FACE_SIZE
                    && pixbuf.height == KEY_FACE_SIZE) ? pixbuf
                    : pixbuf.scale_simple(KEY_FACE_SIZE, KEY_FACE_SIZE,
                        Gdk.InterpType.BILINEAR);
                if (scaled != null) {
                    Gdk.Pixbuf? circular = circle_pixbuf(scaled);
                    if (circular != null) {
                        key_image.set_from_pixbuf(circular);
                        
                        return;
                    }
                }
            }
        } catch (Error err) {
            warning("Unable to load person key face: %s", err.message);
        }
        
        key_image.clear();
    }
    
    private static Gdk.Pixbuf? circle_pixbuf(Gdk.Pixbuf square) {
        int size = square.get_width();
        if (size != square.get_height() || size <= 0)
            return null;
        
        Gdk.Pixbuf result = new Gdk.Pixbuf(Gdk.Colorspace.RGB, true, 8, size, size);
        result.fill(0x00000000);
        
        int src_channels = square.get_n_channels();
        int src_stride = square.get_rowstride();
        int dst_stride = result.get_rowstride();
        unowned uint8[] src = square.get_pixels();
        unowned uint8[] dst = result.get_pixels();
        double radius = size / 2.0;
        double radius_squared = radius * radius;
        
        for (int y = 0; y < size; y++) {
            for (int x = 0; x < size; x++) {
                double dx = (x + 0.5) - radius;
                double dy = (y + 0.5) - radius;
                if ((dx * dx) + (dy * dy) > radius_squared)
                    continue;
                
                int src_offset = (y * src_stride) + (x * src_channels);
                int dst_offset = (y * dst_stride) + (x * 4);
                dst[dst_offset] = src[src_offset];
                dst[dst_offset + 1] = src[src_offset + 1];
                dst[dst_offset + 2] = src[src_offset + 2];
                dst[dst_offset + 3] = (src_channels >= 4) ? src[src_offset + 3] : 255;
            }
        }
        
        return result;
    }
    
    private static FaceDetectionRow? choose_cover(PersonRow person,
        Gee.ArrayList<FaceDetectionRow> faces) {
        if (faces.size == 0)
            return null;
        
        if (person.cover_face_id >= 0) {
            foreach (FaceDetectionRow face in faces) {
                if (face.id == person.cover_face_id)
                    return face;
            }
        }
        
        FaceDetectionRow best = faces[0];
        foreach (FaceDetectionRow face in faces) {
            if (face.quality > best.quality
                || (face.quality == best.quality && face.confidence > best.confidence))
                best = face;
        }
        
        return best;
    }
    
    private void load_photos() {
        get_view().clear();
        
        // Boxed int64 keys need value hashing; the default identity hash makes
        // contains() fail, which used to add one view per face instead of one
        // per photo and left duplicate sources in the ViewCollection.
        Gee.HashSet<int64?> photo_ids = new Gee.HashSet<int64?>(int64_hash, int64_equal);
        foreach (FaceDetectionRow face in
            FaceDetectionTable.get_instance().get_for_person(person_id)) {
            if (!photo_ids.contains(face.photo_id))
                photo_ids.add(face.photo_id);
        }
        
        foreach (int64? photo_id in photo_ids) {
            LibraryPhoto? photo = LibraryPhoto.global.fetch(PhotoID(photo_id));
            if (photo == null || photo.is_trashed())
                continue;
            
            get_view().add(new Thumbnail(photo, get_thumb_size()));
        }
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
            if (face.person_id != person_id)
                continue;
            
            if (best == null || face.quality > best.quality
                || (face.quality == best.quality && face.confidence > best.confidence))
                best = face;
        }
        
        return best;
    }
    
    private void on_people_changed() {
        if (refresh_scheduled)
            return;
        
        refresh_scheduled = true;
        Idle.add(() => {
            refresh_scheduled = false;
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
        if (source == null || !confirm_merge(source.name, target.name))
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
        
        LibraryPhoto? photo = selected_photo();
        FaceDetectionRow? face = (photo != null) ? find_face_in_photo(photo) : null;
        if (face != null) {
            AppWindow.get_command_manager().execute(new SetPersonCoverCommand(person_id,
                face.id));
            
            return;
        }
        
        KeyPhotoDialog dialog = new KeyPhotoDialog(person_id);
        int64? face_id = dialog.execute();
        if (face_id != null) {
            AppWindow.get_command_manager().execute(new SetPersonCoverCommand(person_id,
                face_id));
        }
    }
    
    private void on_set_cover_from_photo() {
        on_set_cover();
    }
    
    private void on_remove_face_from_person() {
        LibraryPhoto? photo = selected_photo();
        if (photo == null)
            return;
        
        FaceDetectionRow? face = find_face_in_photo(photo);
        if (face == null)
            return;
        
        AppWindow.get_command_manager().execute(new RemoveFaceFromPersonCommand(face.id,
            person_id));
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
