/* Copyright 2026
 *
 * This software is licensed under the GNU Lesser General Public License
 * (version 2.1 or later).  See the COPYING file in this distribution.
 */

namespace People {

public class PersonNameDialog : TextEntryDialogMediator {
    public PersonNameDialog(string? initial_name = null) {
        base (_("Name Person"), _("_Name:"), initial_name);
    }
    
    public string? execute() {
        string? text = _execute();
        if (text == null)
            return null;
        
        text = text.strip();
        
        return (text != "") ? text : null;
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
            combo.append_text("%s (%d)".printf(name, person.face_count));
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
        foreach (FaceDetectionRow face in
            FaceDetectionTable.get_instance().get_for_person(person_id)) {
            LibraryPhoto? photo = LibraryPhoto.global.fetch(PhotoID(face.photo_id));
            string name = (photo != null) ? photo.get_name() : _("Unknown photo");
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

}
