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

public class Ui : Object {
    public static Gdk.Pixbuf? circle_pixbuf(Gdk.Pixbuf square) {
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
    
    public static Gdk.Pixbuf? face_placeholder(int size) {
        Gdk.Pixbuf placeholder = PersonSource.create_placeholder_pixbuf(size);

        return circle_pixbuf(placeholder);
    }

    private static Gdk.Pixbuf? scaled_circular(Gdk.Pixbuf pixbuf, int size) {
        Gdk.Pixbuf? scaled = (pixbuf.width == size && pixbuf.height == size)
            ? pixbuf : pixbuf.scale_simple(size, size, Gdk.InterpType.HYPER);

        return (scaled != null) ? circle_pixbuf(scaled) : null;
    }

    public static Gdk.Pixbuf? face_pixbuf(int64 person_id, FaceDetectionRow? face, int size) {
        if (face == null)
            return null;
        
        PersonSource source = new PersonSource(person_id, face);
        Gdk.Pixbuf? pixbuf = source.fetch_cached(size);
        if (pixbuf == null)
            return null;

        return scaled_circular(pixbuf, size);
    }

    public delegate void FaceImageLoaded();

    /**
     * Shows a cached face immediately, otherwise a placeholder followed by the
     * asynchronously generated crop.  Dialogs can keep running their GTK loop
     * while the crop is generated on a worker.
     */
    public static void load_face_image(Gtk.Image image, int64 person_id,
        FaceDetectionRow? face, int size, Cancellable? cancellable = null,
        FaceImageLoaded? on_loaded = null) {
        if (face == null) {
            image.set_from_pixbuf(face_placeholder(size));
            if (on_loaded != null)
                on_loaded();
            return;
        }

        PersonSource source = new PersonSource(person_id, face);
        Gdk.Pixbuf? cached = source.fetch_cached(size);
        if (cached != null) {
            Gdk.Pixbuf? circular = scaled_circular(cached, size);
            if (circular != null) {
                image.set_from_pixbuf(circular);
                if (on_loaded != null)
                    on_loaded();
                return;
            }
        }

        image.set_from_pixbuf(face_placeholder(size));
        source.fetch_async(size, (pixbuf, err) => {
            if (cancellable != null && cancellable.is_cancelled())
                return;
            if (image.get_parent() == null)
                return;

            Gdk.Pixbuf? circular = (pixbuf != null)
                ? scaled_circular(pixbuf, size) : face_placeholder(size);
            if (circular != null)
                image.set_from_pixbuf(circular);
            if (on_loaded != null)
                on_loaded();
        }, cancellable);
    }
}

public class SuggestionReviewDialog : Object {
    private Gtk.Dialog dialog;
    private Gtk.Image candidate_image;
    private Gtk.Image person_image;
    private Gtk.Label question;
    private Gtk.Label person_label;
    private Gtk.Label candidate_label;
    private int64 person_id;
    private Gee.ArrayList<FaceDetectionRow> suggestions = new Gee.ArrayList<FaceDetectionRow>();
    private FaceDetectionRow? cover_face = null;
    private Cancellable? image_cancellable = null;
    
    public SuggestionReviewDialog(int64 person_id) {
        this.person_id = person_id;
        dialog = new Gtk.Dialog.with_buttons(_("Review Suggestions"),
            AppWindow.get_instance(), Gtk.DialogFlags.MODAL,
            _("_No"), Gtk.ResponseType.NO,
            _("_Skip"), Gtk.ResponseType.APPLY,
            _("_Yes"), Gtk.ResponseType.YES, null);
        dialog.set_default_response(Gtk.ResponseType.YES);
        
        Gtk.VBox content = dialog.get_content_area() as Gtk.VBox;
        content.set_spacing(8);
        content.set_border_width(12);
        
        question = new Gtk.Label(_("Is this the same person?"));
        question.set_markup("<b>%s</b>".printf(
            guarded_markup_escape_text(_("Is this the same person?"))));
        content.pack_start(question, false, false, 0);
        
        Gtk.HBox images = new Gtk.HBox(true, 18);
        candidate_image = new Gtk.Image();
        person_image = new Gtk.Image();
        candidate_label = new Gtk.Label(_("Photo face"));
        person_label = new Gtk.Label("");
        
        Gtk.VBox candidate_box = new Gtk.VBox(false, 4);
        candidate_box.pack_start(candidate_image, false, false, 0);
        candidate_box.pack_start(candidate_label, false, false, 0);
        
        Gtk.VBox person_box = new Gtk.VBox(false, 4);
        person_box.pack_start(person_image, false, false, 0);
        person_box.pack_start(person_label, false, false, 0);
        
        images.pack_start(candidate_box, true, true, 0);
        images.pack_start(person_box, true, true, 0);
        content.pack_start(images, false, false, 0);
        
        content.show_all();
    }
    
    private bool load() {
        PersonRow? person = PersonTable.get_instance().get_person(person_id);
        if (person == null) {
            AppWindow.error_message(_("This person no longer exists."));
            return false;
        }
        
        suggestions = FaceDetectionTable.get_instance().get_suggestions_for_person(
            person_id);
        Gee.ArrayList<FaceDetectionRow> available_suggestions =
            new Gee.ArrayList<FaceDetectionRow>();
        foreach (FaceDetectionRow face in suggestions) {
            LibraryPhoto? photo = LibraryPhoto.global.fetch(PhotoID(face.photo_id));
            if (photo == null || photo.is_trashed() || photo.is_offline()
                || photo.get_file_format() == PhotoFileFormat.RAW) {
                warning("Skipping suggestion face %lld whose photo %lld is unavailable",
                    face.id, face.photo_id);
                continue;
            }
            available_suggestions.add(face);
        }
        suggestions = available_suggestions;
        if (suggestions.size == 0)
            return false;
        
        Gee.ArrayList<FaceDetectionRow> faces =
            FaceDetectionTable.get_instance().get_available_for_person(person_id);
        cover_face = FaceDetectionTable.choose_cover_face(person, faces);
        
        string name = is_string_empty(person.name) ? _("this person") : person.name;
        person_label.set_text(name);
        
        return true;
    }
    
    public void run() {
        if (!load()) {
            dialog.destroy();
            return;
        }
        
        int index = 0;
        while (index < suggestions.size) {
            FaceDetectionRow candidate = suggestions[index];
            if (image_cancellable != null)
                image_cancellable.cancel();
            image_cancellable = new Cancellable();
            Gtk.Widget? no_button = dialog.get_widget_for_response(
                Gtk.ResponseType.NO);
            Gtk.Widget? skip_button = dialog.get_widget_for_response(
                Gtk.ResponseType.APPLY);
            Gtk.Widget? yes_button = dialog.get_widget_for_response(
                Gtk.ResponseType.YES);
            if (no_button != null)
                no_button.set_sensitive(false);
            if (skip_button != null)
                skip_button.set_sensitive(false);
            if (yes_button != null)
                yes_button.set_sensitive(false);
            Cancellable current_cancellable = image_cancellable;
            int loaded = 0;
            Ui.FaceImageLoaded image_loaded = () => {
                if (current_cancellable.is_cancelled())
                    return;
                loaded++;
                if (loaded < 2)
                    return;
                if (no_button != null)
                    no_button.set_sensitive(true);
                if (skip_button != null)
                    skip_button.set_sensitive(true);
                if (yes_button != null)
                    yes_button.set_sensitive(true);
            };
            Ui.load_face_image(candidate_image, person_id, candidate, 128,
                image_cancellable, image_loaded);
            Ui.load_face_image(person_image, person_id, cover_face, 128,
                image_cancellable, image_loaded);
            question.set_markup("<b>%s</b>".printf(guarded_markup_escape_text(
                _("Is this the same person?"))));
            dialog.show_all();
            
            int response = dialog.run();
            if (response == Gtk.ResponseType.YES) {
                AppWindow.get_command_manager().execute(new ConfirmSuggestionCommand(
                    candidate.id, person_id));
                index++;
            } else if (response == Gtk.ResponseType.NO) {
                AppWindow.get_command_manager().execute(new RejectSuggestionCommand(
                    candidate.id, person_id));
                index++;
            } else if (response == Gtk.ResponseType.APPLY) {
                index++;
            } else {
                break;
            }
        }
        
        if (image_cancellable != null)
            image_cancellable.cancel();
        dialog.destroy();
    }
}

public class PersonNameDialog : TextEntryDialogMediator {
    public PersonNameDialog(string? initial_name = null) {
        base (_("Name Person"), _("Name:"), initial_name);
    }
    
    public string? execute() {
        string? text = _execute();
        if (text == null)
            return null;
        
        text = text.strip();
        
        return (text != "") ? text : null;
    }
}

public enum FaceActionKind {
    CANCEL,
    ASSIGN_EXISTING,
    CREATE_NEW,
    REMOVE_FROM_PERSON,
    RENAME_PERSON,
    REJECT_FACE
}

/**
 * Actions for a clicked face overlay box.  The dialog only gathers the user's
 * choice; PhotoPage executes the matching undoable PeopleCommand.
 */
public class FaceActionDialog : Object {
    private const int RESPONSE_ASSIGN = 100;
    private const int RESPONSE_CREATE = 101;
    private const int RESPONSE_REMOVE = 102;
    private const int RESPONSE_RENAME = 103;
    private const int RESPONSE_REJECT = 104;

    private FaceDetectionRow face;
    private Gtk.Dialog dialog;
    private Gtk.ComboBox person_combo = null;
    private Gtk.Entry new_name_entry = null;
    private Gee.ArrayList<PersonRow> people = new Gee.ArrayList<PersonRow>();

    public FaceActionKind action = FaceActionKind.CANCEL;
    public int64 selected_person_id = -1;
    public string? entered_name = null;

    public FaceActionDialog(FaceDetectionRow face) {
        this.face = face;
        dialog = new Gtk.Dialog.with_buttons(_("Face Actions"),
            AppWindow.get_instance(), Gtk.DialogFlags.MODAL,
            Gtk.Stock.CANCEL, Gtk.ResponseType.CANCEL, null);
        dialog.set_default_response(Gtk.ResponseType.CANCEL);

        Gtk.VBox content = dialog.get_content_area() as Gtk.VBox;
        content.set_spacing(6);
        content.set_border_width(12);

        Gtk.Label heading = new Gtk.Label(
            (face.person_id >= 0) ? _("Face actions") : _("Assign this face"));
        heading.set_alignment(0, 0.5f);
        content.pack_start(heading, false, false, 0);

        if (face.person_id >= 0) {
            PersonRow? person = PersonTable.get_instance().get_person(face.person_id);
            string name = (person != null && !is_string_empty(person.name))
                ? person.name : _("Unnamed person");
            Gtk.Label current = new Gtk.Label(name);
            current.set_alignment(0, 0.5f);
            content.pack_start(current, false, false, 0);

            Gtk.Button rename_button = new Gtk.Button.with_label(_("Rename Person..."));
            rename_button.clicked.connect(() => {
                dialog.response(RESPONSE_RENAME);
            });
            content.pack_start(rename_button, false, false, 0);

            Gtk.Button remove_button = new Gtk.Button.with_label(
                _("This Is Not This Person"));
            remove_button.clicked.connect(() => {
                dialog.response(RESPONSE_REMOVE);
            });
            content.pack_start(remove_button, false, false, 0);
        } else {
            Gtk.Label choose = new Gtk.Label(_("Existing person:"));
            choose.set_alignment(0, 0.5f);
            content.pack_start(choose, false, false, 0);

            person_combo = new Gtk.ComboBox.text();
            foreach (PersonRow person in PersonTable.get_instance().get_people(true)) {
                string name = is_string_empty(person.name) ? _("Unnamed person")
                    : person.name;
                person_combo.append_text("%s (%d)".printf(name, person.photo_count));
                people.add(person);
            }
            if (people.size > 0)
                person_combo.set_active(0);
            content.pack_start(person_combo, false, false, 0);

            Gtk.HBox assign_row = new Gtk.HBox(false, 6);
            Gtk.Button assign_button = new Gtk.Button.with_label(_("Assign"));
            assign_button.set_sensitive(people.size > 0);
            assign_button.clicked.connect(() => {
                dialog.response(RESPONSE_ASSIGN);
            });
            assign_row.pack_start(assign_button, false, false, 0);

            Gtk.Label or_label = new Gtk.Label(_("or new person:"));
            assign_row.pack_start(or_label, false, false, 0);
            new_name_entry = new Gtk.Entry();
            assign_row.pack_start(new_name_entry, true, true, 0);
            Gtk.Button create_button = new Gtk.Button.with_label(_("Create"));
            create_button.set_sensitive(false);
            new_name_entry.changed.connect(() => {
                create_button.set_sensitive(new_name_entry.get_text().strip() != "");
            });
            new_name_entry.activate.connect(() => {
                if (new_name_entry.get_text().strip() != "")
                    dialog.response(RESPONSE_CREATE);
            });
            create_button.clicked.connect(() => {
                if (new_name_entry.get_text().strip() != "")
                    dialog.response(RESPONSE_CREATE);
            });
            assign_row.pack_start(create_button, false, false, 0);
            content.pack_start(assign_row, false, false, 0);
        }

        Gtk.Button reject_button = new Gtk.Button.with_label(_("Not a Face"));
        reject_button.clicked.connect(() => {
            dialog.response(RESPONSE_REJECT);
        });
        content.pack_start(reject_button, false, false, 0);

        content.show_all();
    }

    public void run() {
        int response = dialog.run();
        dialog.destroy();

        if (response == RESPONSE_ASSIGN) {
            int active = (person_combo != null) ? person_combo.get_active() : -1;
            if (active >= 0 && active < people.size) {
                action = FaceActionKind.ASSIGN_EXISTING;
                selected_person_id = people[active].id;
            }
        } else if (response == RESPONSE_CREATE) {
            string? name = (new_name_entry != null) ? new_name_entry.get_text().strip() : null;
            if (!is_string_empty(name)) {
                action = FaceActionKind.CREATE_NEW;
                entered_name = name;
            }
        } else if (response == RESPONSE_REMOVE) {
            action = FaceActionKind.REMOVE_FROM_PERSON;
        } else if (response == RESPONSE_RENAME) {
            action = FaceActionKind.RENAME_PERSON;
        } else if (response == RESPONSE_REJECT) {
            action = FaceActionKind.REJECT_FACE;
        }
    }
}

public class MergePersonDialog : Object {
    private Gtk.Dialog dialog;
    private Gtk.ComboBox combo;
    private Gee.ArrayList<PersonRow> people = new Gee.ArrayList<PersonRow>();
    
    public MergePersonDialog(int64 source_id) {
        dialog = new Gtk.Dialog.with_buttons(_("Merge Person"), AppWindow.get_instance(),
            Gtk.DialogFlags.MODAL, Gtk.Stock.CANCEL, Gtk.ResponseType.CANCEL,
            _("_Merge"), Gtk.ResponseType.OK, null);
        dialog.set_default_response(Gtk.ResponseType.OK);
        
        Gtk.VBox content = dialog.get_content_area() as Gtk.VBox;
        content.set_spacing(6);
        content.set_border_width(12);
        
        Gtk.Label label = new Gtk.Label(_("Merge with:"));
        label.set_alignment(0, 0.5f);
        content.pack_start(label, false, false, 0);
        
        combo = new Gtk.ComboBox.text();
        foreach (PersonRow person in PersonTable.get_instance().get_people(true)) {
            if (person.id == source_id)
                continue;
            
            string name = is_string_empty(person.name) ? _("Unnamed person") : person.name;
            combo.append_text("%s (%d)".printf(name, person.photo_count));
            people.add(person);
        }
        if (people.size > 0)
            combo.set_active(0);
        content.pack_start(combo, false, false, 0);
        
        content.show_all();
    }
    
    public int64? execute() {
        if (people.size == 0) {
            dialog.destroy();
            AppWindow.error_message(_("There is no other person to merge with."));
            
            return null;
        }
        
        int64? result = null;
        if (dialog.run() == Gtk.ResponseType.OK) {
            int active = combo.get_active();
            if (active >= 0 && active < people.size)
                result = people[active].id;
        }
        
        dialog.destroy();
        
        return result;
    }
}

public class KeyPhotoDialog : Object {
    private Gtk.Dialog dialog;
    private Gtk.ComboBox combo;
    private Gee.ArrayList<FaceDetectionRow> faces = new Gee.ArrayList<FaceDetectionRow>();
    
    public KeyPhotoDialog(int64 person_id) {
        dialog = new Gtk.Dialog.with_buttons(_("Set Key Photo"), AppWindow.get_instance(),
            Gtk.DialogFlags.MODAL, Gtk.Stock.CANCEL, Gtk.ResponseType.CANCEL,
            Gtk.Stock.OK, Gtk.ResponseType.OK, null);
        dialog.set_default_response(Gtk.ResponseType.OK);
        
        Gtk.VBox content = dialog.get_content_area() as Gtk.VBox;
        content.set_spacing(6);
        content.set_border_width(12);
        
        Gtk.Label label = new Gtk.Label(_("Choose a photo for this person's key face:"));
        label.set_alignment(0, 0.5f);
        content.pack_start(label, false, false, 0);
        
        combo = new Gtk.ComboBox.text();
        PersonRow? person = PersonTable.get_instance().get_person(person_id);
        Gee.ArrayList<FaceDetectionRow> available =
            FaceDetectionTable.get_instance().get_available_for_person(person_id);
        if (person != null) {
            // Current key face first, then the same quality ordering used by
            // the person header and overview tiles.
            available = FaceDetectionTable.order_cover_candidates(person, available);
        }
        foreach (FaceDetectionRow face in available) {
            LibraryPhoto? photo = LibraryPhoto.global.fetch(PhotoID(face.photo_id));
            if (photo == null || photo.is_trashed() || photo.is_offline()
                || photo.get_file_format() == PhotoFileFormat.RAW) {
                warning("Skipping key-photo face %lld whose photo %lld is unavailable",
                    face.id, face.photo_id);
                continue;
            }
            string name = photo.get_name();
            combo.append_text("%s  (%.0f%%)".printf(name, face.confidence * 100.0));
            faces.add(face);
        }
        if (faces.size > 0)
            combo.set_active(0);
        content.pack_start(combo, false, false, 0);
        
        content.show_all();
    }
    
    public int64? execute() {
        if (faces.size == 0) {
            dialog.destroy();
            AppWindow.error_message(
                _("This person has no available photos to choose a key photo from."));

            return null;
        }
        
        int64? result = null;
        if (dialog.run() == Gtk.ResponseType.OK) {
            int active = combo.get_active();
            if (active >= 0 && active < faces.size)
                result = faces[active].id;
        }
        
        dialog.destroy();
        
        return result;
    }
}

public bool confirm_merge(string? source_name, string? target_name) {
    string source = is_string_empty(source_name) ? _("this person") : source_name;
    string target = is_string_empty(target_name) ? _("the other person") : target_name;
    
    return AppWindow.negate_affirm_question(
        _("Merge \"%s\" into \"%s\"?  The photos and face assignments will be combined.")
            .printf(source, target), _("_Cancel"), _("_Merge"), _("Merge People"));
}

public bool confirm_delete_person(string? name) {
    string display_name = is_string_empty(name) ? _("this person") : name;
    
    return AppWindow.negate_affirm_question(
        _("Delete \"%s\"?  Their photos stay in the library and their faces become unassigned.")
            .printf(display_name), _("_Cancel"), _("_Delete"), _("Delete Person"));
}

public bool confirm_regroup_people() {
    return AppWindow.negate_affirm_question(
        _("Rebuild automatic people from the stored face matches? Confirmed faces stay where they are and existing names stay on the largest matching group; automatic group assignments will be recomputed."),
        _("_Cancel"), _("_Regroup"), _("Regroup People"));
}

}
