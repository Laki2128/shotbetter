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
 * A user action that changes people or face assignments.  All commands are
 * transactional and restore the previous state from undo().
 */
private class FacePair : Object {
    public int64 a;
    public int64 b;
    
    public FacePair(int64 a, int64 b) {
        this.a = a;
        this.b = b;
    }
}

private class RemovedFaceState : Object {
    public int64 face_id;
    public int64 old_person_id = -1;
    public FaceState old_state = FaceState.AUTO;
    public int64 old_suggestion_id = -1;
    public double old_suggestion_score = 0.0;
}

public abstract class PeopleCommand : Command {
    protected PeopleCommand(string name, string explanation) {
        base (name, explanation);
    }
    
    protected bool begin() {
        DatabaseTable.begin_transaction();
        
        return true;
    }
    
    protected void finish(bool success) {
        try {
            if (success) {
                DatabaseTable.commit_transaction();
                Notifier.get_instance().changed();
            } else {
                DatabaseTable.rollback_transaction();
            }
        } catch (DatabaseError err) {
            warning("Unable to complete people command: %s", err.message);
            
            try {
                DatabaseTable.rollback_transaction();
            } catch (DatabaseError rollback_err) {
                warning("Unable to roll back people command: %s", rollback_err.message);
            }
        }
    }
}

public class RenamePersonCommand : PeopleCommand {
    private int64 person_id;
    private string? old_name;
    private string? new_name;
    
    public RenamePersonCommand(int64 person_id, string? new_name) {
        base (_("Rename Person"), _("Rename a person without confirming automatic faces"));
        
        this.person_id = person_id;
        this.new_name = new_name;
        PersonRow? person = PersonTable.get_instance().get_person(person_id);
        old_name = (person != null) ? person.name : null;
    }
    
    public override void execute() {
        begin();
        bool success = false;
        try {
            PersonTable.get_instance().set_name(person_id, new_name);
            success = true;
        } catch (DatabaseError err) {
            warning("Unable to rename person: %s", err.message);
        } finally {
            finish(success);
        }
    }
    
    public override void undo() {
        begin();
        bool success = false;
        try {
            PersonTable.get_instance().set_name(person_id, old_name);
            success = true;
        } catch (DatabaseError err) {
            warning("Unable to undo person rename: %s", err.message);
        } finally {
            finish(success);
        }
    }
}

public class MergePeopleCommand : PeopleCommand {
    private int64 target_id;
    private int64 source_id;
    private PersonRow? source_person;
    private string? target_old_name;
    private int64 target_old_cover;
    private Gee.ArrayList<FaceDetectionRow> source_faces = new Gee.ArrayList<FaceDetectionRow>();
    private Gee.ArrayList<int64?> target_face_ids = new Gee.ArrayList<int64?>();
    private Gee.ArrayList<FacePair> added_same = new Gee.ArrayList<FacePair>();
    private Gee.ArrayList<FacePair> removed_not_same = new Gee.ArrayList<FacePair>();
    
    public MergePeopleCommand(int64 target_id, int64 source_id) {
        base (_("Merge People"), _("Merge two people"));
        
        this.target_id = target_id;
        this.source_id = source_id;
        source_person = PersonTable.get_instance().get_person(source_id);
        PersonRow? target = PersonTable.get_instance().get_person(target_id);
        target_old_name = (target != null) ? target.name : null;
        target_old_cover = (target != null) ? target.cover_face_id : -1;
        
        source_faces = FaceDetectionTable.get_instance().get_for_person(source_id);
        foreach (int64 face_id in FaceDetectionTable.get_instance().get_face_ids_for_person(
            target_id)) {
            target_face_ids.add(face_id);
        }
    }
    
    public override void execute() {
        if (source_person == null)
            return;
        
        begin();
        bool success = false;
        try {
            foreach (FaceDetectionRow face in source_faces) {
                FaceDetectionTable.get_instance().set_person(face.id, target_id,
                    face.state);
            }
            
            foreach (FaceDetectionRow source_face in source_faces) {
                foreach (int64? target_face_id in target_face_ids) {
                    if (target_face_id == null)
                        continue;
                    
                    int64 other_id = (int64) target_face_id;
                    if (FaceConstraintTable.get_instance().has(source_face.id,
                        other_id, FaceConstraintKind.NOT_SAME_PERSON)) {
                        FaceConstraintTable.get_instance().remove(source_face.id,
                            other_id, FaceConstraintKind.NOT_SAME_PERSON);
                        removed_not_same.add(new FacePair(source_face.id, other_id));
                    }
                    
                    if (FaceConstraintTable.get_instance().add(source_face.id,
                        other_id, FaceConstraintKind.SAME_PERSON)) {
                        added_same.add(new FacePair(source_face.id, other_id));
                    }
                }
            }
            
            if (is_string_empty(target_old_name) && !is_string_empty(source_person.name))
                PersonTable.get_instance().set_name(target_id, source_person.name);
            
            if (target_old_cover < 0 && source_person.cover_face_id >= 0) {
                PersonTable.get_instance().set_cover(target_id,
                    source_person.cover_face_id);
            }
            
            PersonTable.get_instance().delete_person_row(source_id);
            success = true;
        } catch (DatabaseError err) {
            warning("Unable to merge people: %s", err.message);
        } finally {
            finish(success);
        }
    }
    
    public override void undo() {
        if (source_person == null)
            return;
        
        begin();
        bool success = false;
        try {
            PersonTable.get_instance().set_name(target_id, target_old_name);
            PersonTable.get_instance().set_cover(target_id, target_old_cover);
            PersonTable.get_instance().restore_person(source_id, source_person.name,
                source_person.hidden, source_person.cover_face_id,
                source_person.created_at);
            
            foreach (FaceDetectionRow face in source_faces) {
                FaceDetectionTable.get_instance().set_person(face.id, source_id,
                    face.state);
                if (face.suggested_person_id >= 0) {
                    FaceDetectionTable.get_instance().set_suggestion(face.id,
                        face.suggested_person_id, face.suggestion_score);
                }
            }
            
            foreach (FacePair pair in added_same)
                FaceConstraintTable.get_instance().remove(pair.a, pair.b,
                    FaceConstraintKind.SAME_PERSON);
            
            foreach (FacePair pair in removed_not_same)
                FaceConstraintTable.get_instance().add(pair.a, pair.b,
                    FaceConstraintKind.NOT_SAME_PERSON);
            
            success = true;
        } catch (DatabaseError err) {
            warning("Unable to undo people merge: %s", err.message);
        } finally {
            finish(success);
        }
    }
}

public class RemoveFaceFromPersonCommand : PeopleCommand {
    private Gee.ArrayList<int64?> face_ids = new Gee.ArrayList<int64?>();
    private Gee.ArrayList<RemovedFaceState> removed_faces =
        new Gee.ArrayList<RemovedFaceState>();
    private int64 person_id;
    private Gee.ArrayList<int64?> person_face_ids = new Gee.ArrayList<int64?>();
    private Gee.ArrayList<FacePair> added_not_same = new Gee.ArrayList<FacePair>();
    private Gee.ArrayList<FacePair> removed_same = new Gee.ArrayList<FacePair>();
    
    public RemoveFaceFromPersonCommand(int64 face_id, int64 person_id) {
        base (_("Remove Face From Person"), _("Mark a face as not this person"));

        init(face_id, person_id);
    }

    public RemoveFaceFromPersonCommand.for_faces(int64[] faces, int64 person_id) {
        base (_("Remove Face From Person"), _("Mark faces as not this person"));

        init_many(person_id, faces);
    }

    private void init(int64 face_id, int64 person_id) {
        init_many(person_id, new int64[] { face_id });
    }

    private void init_many(int64 person_id, int64[] faces) {
        this.person_id = person_id;
        Gee.HashSet<int64?> removed_ids = new Gee.HashSet<int64?>(
            Int64Keys.hash, Int64Keys.equal);
        foreach (int64 face_id in faces) {
            if (removed_ids.contains(face_id))
                continue;
            FaceDetectionRow? face =
                FaceDetectionTable.get_instance().get(face_id);
            if (face == null)
                continue;
            removed_ids.add(face_id);
            face_ids.add(face_id);
            RemovedFaceState state = new RemovedFaceState();
            state.face_id = face_id;
            state.old_person_id = face.person_id;
            state.old_state = face.state;
            state.old_suggestion_id = face.suggested_person_id;
            state.old_suggestion_score = face.suggestion_score;
            removed_faces.add(state);
        }

        foreach (FaceDetectionRow face in
            FaceDetectionTable.get_instance().get_for_person(person_id)) {
            if (!removed_ids.contains(face.id))
                person_face_ids.add(face.id);
        }
    }
    
    public override void execute() {
        begin();
        bool success = false;
        try {
            foreach (RemovedFaceState state in removed_faces)
                FaceDetectionTable.get_instance().set_person(state.face_id, -1,
                    FaceState.AUTO);

            foreach (RemovedFaceState state in removed_faces) {
                foreach (int64? other_id in person_face_ids) {
                    if (other_id == null)
                        continue;

                    int64 person_face_id = (int64) other_id;
                    if (FaceConstraintTable.get_instance().has(state.face_id,
                        person_face_id, FaceConstraintKind.SAME_PERSON)) {
                        FaceConstraintTable.get_instance().remove(state.face_id,
                            person_face_id, FaceConstraintKind.SAME_PERSON);
                        removed_same.add(new FacePair(state.face_id,
                            person_face_id));
                    }

                    if (FaceConstraintTable.get_instance().add(state.face_id,
                        person_face_id, FaceConstraintKind.NOT_SAME_PERSON)) {
                        added_not_same.add(new FacePair(state.face_id,
                            person_face_id));
                    }
                }
            }
            
            success = true;
        } catch (DatabaseError err) {
            warning("Unable to remove face from person: %s", err.message);
        } finally {
            finish(success);
        }
    }
    
    public override void undo() {
        begin();
        bool success = false;
        try {
            foreach (FacePair pair in added_not_same)
                FaceConstraintTable.get_instance().remove(pair.a, pair.b,
                    FaceConstraintKind.NOT_SAME_PERSON);
            
            foreach (FacePair pair in removed_same)
                FaceConstraintTable.get_instance().add(pair.a, pair.b,
                    FaceConstraintKind.SAME_PERSON);
            
            foreach (RemovedFaceState state in removed_faces) {
                FaceDetectionTable.get_instance().set_person(state.face_id,
                    person_id, state.old_state);
                if (state.old_suggestion_id >= 0) {
                    FaceDetectionTable.get_instance().set_suggestion(state.face_id,
                        state.old_suggestion_id, state.old_suggestion_score);
                }
            }
            success = true;
        } catch (DatabaseError err) {
            warning("Unable to undo removing face from person: %s", err.message);
        } finally {
            finish(success);
        }
    }
}

public class ConfirmSuggestionCommand : PeopleCommand {
    private int64 face_id;
    private int64 person_id;
    private int64 old_person_id;
    private FaceState old_state;
    private int64 old_suggestion_id;
    private double old_suggestion_score;
    
    public ConfirmSuggestionCommand(int64 face_id, int64 person_id) {
        base (_("Confirm Person"), _("Confirm that this face belongs to the person"));
        
        this.face_id = face_id;
        this.person_id = person_id;
        FaceDetectionRow? face = FaceDetectionTable.get_instance().get(face_id);
        if (face != null) {
            old_person_id = face.person_id;
            old_state = face.state;
            old_suggestion_id = face.suggested_person_id;
            old_suggestion_score = face.suggestion_score;
        }
    }
    
    public override void execute() {
        begin();
        bool success = false;
        try {
            FaceDetectionTable.get_instance().set_person(face_id, person_id,
                FaceState.CONFIRMED);
            success = true;
        } catch (DatabaseError err) {
            warning("Unable to confirm person suggestion: %s", err.message);
        } finally {
            finish(success);
        }
    }
    
    public override void undo() {
        begin();
        bool success = false;
        try {
            FaceDetectionTable.get_instance().set_person(face_id, old_person_id,
                old_state);
            if (old_suggestion_id >= 0) {
                FaceDetectionTable.get_instance().set_suggestion(face_id,
                    old_suggestion_id, old_suggestion_score);
            }
            success = true;
        } catch (DatabaseError err) {
            warning("Unable to undo person suggestion: %s", err.message);
        } finally {
            finish(success);
        }
    }
}

public class RejectSuggestionCommand : PeopleCommand {
    private int64 face_id;
    private int64 person_id;
    private int64 old_person_id;
    private FaceState old_state;
    private int64 old_suggestion_id;
    private double old_suggestion_score;
    private Gee.ArrayList<FacePair> added_not_same = new Gee.ArrayList<FacePair>();
    private Gee.ArrayList<FacePair> removed_same = new Gee.ArrayList<FacePair>();
    
    public RejectSuggestionCommand(int64 face_id, int64 person_id) {
        base (_("Reject Person Suggestion"), _("Mark that this face is not this person"));
        
        this.face_id = face_id;
        this.person_id = person_id;
        FaceDetectionRow? face = FaceDetectionTable.get_instance().get(face_id);
        if (face != null) {
            old_person_id = face.person_id;
            old_state = face.state;
            old_suggestion_id = face.suggested_person_id;
            old_suggestion_score = face.suggestion_score;
        }
    }
    
    public override void execute() {
        begin();
        bool success = false;
        try {
            FaceDetectionTable.get_instance().set_person(face_id, -1, FaceState.AUTO);
            
            foreach (int64 person_face_id in
                FaceDetectionTable.get_instance().get_face_ids_for_person(person_id)) {
                if (FaceConstraintTable.get_instance().has(face_id, person_face_id,
                    FaceConstraintKind.SAME_PERSON)) {
                    FaceConstraintTable.get_instance().remove(face_id, person_face_id,
                        FaceConstraintKind.SAME_PERSON);
                    removed_same.add(new FacePair(face_id, person_face_id));
                }
                
                if (FaceConstraintTable.get_instance().add(face_id, person_face_id,
                    FaceConstraintKind.NOT_SAME_PERSON)) {
                    added_not_same.add(new FacePair(face_id, person_face_id));
                }
            }
            
            success = true;
        } catch (DatabaseError err) {
            warning("Unable to reject person suggestion: %s", err.message);
        } finally {
            finish(success);
        }
    }
    
    public override void undo() {
        begin();
        bool success = false;
        try {
            foreach (FacePair pair in added_not_same)
                FaceConstraintTable.get_instance().remove(pair.a, pair.b,
                    FaceConstraintKind.NOT_SAME_PERSON);
            
            foreach (FacePair pair in removed_same)
                FaceConstraintTable.get_instance().add(pair.a, pair.b,
                    FaceConstraintKind.SAME_PERSON);
            
            FaceDetectionTable.get_instance().set_person(face_id, old_person_id,
                old_state);
            if (old_suggestion_id >= 0) {
                FaceDetectionTable.get_instance().set_suggestion(face_id,
                    old_suggestion_id, old_suggestion_score);
            }
            success = true;
        } catch (DatabaseError err) {
            warning("Unable to undo rejected suggestion: %s", err.message);
        } finally {
            finish(success);
        }
    }
}

public class AssignFaceToPersonCommand : PeopleCommand {
    private int64 face_id;
    private int64 person_id;
    private int64 old_person_id;
    private FaceState old_state;
    private int64 old_suggestion_id;
    private double old_suggestion_score;

    public AssignFaceToPersonCommand(int64 face_id, int64 person_id) {
        base (_("Assign Face"), _("Assign this face to an existing person"));

        this.face_id = face_id;
        this.person_id = person_id;
        FaceDetectionRow? face = FaceDetectionTable.get_instance().get(face_id);
        if (face != null) {
            old_person_id = face.person_id;
            old_state = face.state;
            old_suggestion_id = face.suggested_person_id;
            old_suggestion_score = face.suggestion_score;
        }
    }

    public override void execute() {
        begin();
        bool success = false;
        try {
            FaceDetectionTable.get_instance().set_person(face_id, person_id,
                FaceState.CONFIRMED);
            success = true;
        } catch (DatabaseError err) {
            warning("Unable to assign face: %s", err.message);
        } finally {
            finish(success);
        }
    }

    public override void undo() {
        begin();
        bool success = false;
        try {
            FaceDetectionTable.get_instance().set_person(face_id, old_person_id,
                old_state);
            if (old_suggestion_id >= 0) {
                FaceDetectionTable.get_instance().set_suggestion(face_id,
                    old_suggestion_id, old_suggestion_score);
            }
            success = true;
        } catch (DatabaseError err) {
            warning("Unable to undo face assignment: %s", err.message);
        } finally {
            finish(success);
        }
    }
}

public class RejectFaceCommand : PeopleCommand {
    private int64 face_id;
    private int64 old_person_id;
    private FaceState old_state;
    private int64 old_suggestion_id;
    private double old_suggestion_score;

    public RejectFaceCommand(int64 face_id) {
        base (_("Not a Face"), _("Reject this detection as not a face"));

        this.face_id = face_id;
        FaceDetectionRow? face = FaceDetectionTable.get_instance().get(face_id);
        if (face != null) {
            old_person_id = face.person_id;
            old_state = face.state;
            old_suggestion_id = face.suggested_person_id;
            old_suggestion_score = face.suggestion_score;
        }
    }

    public override void execute() {
        begin();
        bool success = false;
        try {
            FaceDetectionTable.get_instance().set_person(face_id, -1,
                FaceState.REJECTED);
            success = true;
        } catch (DatabaseError err) {
            warning("Unable to reject face: %s", err.message);
        } finally {
            finish(success);
        }
    }

    public override void undo() {
        begin();
        bool success = false;
        try {
            FaceDetectionTable.get_instance().set_person(face_id, old_person_id,
                old_state);
            if (old_suggestion_id >= 0) {
                FaceDetectionTable.get_instance().set_suggestion(face_id,
                    old_suggestion_id, old_suggestion_score);
            }
            success = true;
        } catch (DatabaseError err) {
            warning("Unable to undo face rejection: %s", err.message);
        } finally {
            finish(success);
        }
    }
}

public class FaceNamingCommand : PeopleCommand {
    private int64 face_id;
    private string? name;
    private int64 old_person_id;
    private FaceState old_state;
    private int64 old_suggestion_id;
    private double old_suggestion_score;
    private int64 created_person_id = -1;
    
    public FaceNamingCommand(int64 face_id, string? name) {
        base (_("Name Face"), _("Create a person for this face"));
        
        this.face_id = face_id;
        this.name = name;
        FaceDetectionRow? face = FaceDetectionTable.get_instance().get(face_id);
        if (face != null) {
            old_person_id = face.person_id;
            old_state = face.state;
            old_suggestion_id = face.suggested_person_id;
            old_suggestion_score = face.suggestion_score;
        }
    }
    
    public override void execute() {
        begin();
        bool success = false;
        try {
            created_person_id = PersonTable.get_instance().create_person(name);
            FaceDetectionTable.get_instance().set_person(face_id, created_person_id,
                FaceState.CONFIRMED);
            success = true;
        } catch (DatabaseError err) {
            warning("Unable to name face: %s", err.message);
        } finally {
            finish(success);
        }
    }
    
    public override void undo() {
        begin();
        bool success = false;
        try {
            FaceDetectionTable.get_instance().set_person(face_id, old_person_id,
                old_state);
            if (old_suggestion_id >= 0) {
                FaceDetectionTable.get_instance().set_suggestion(face_id,
                    old_suggestion_id, old_suggestion_score);
            }
            if (created_person_id >= 0)
                PersonTable.get_instance().delete_person_row(created_person_id);
            success = true;
        } catch (DatabaseError err) {
            warning("Unable to undo naming face: %s", err.message);
        } finally {
            finish(success);
        }
    }
}

public class HidePersonCommand : PeopleCommand {
    private int64 person_id;
    private bool old_hidden;
    private bool hidden;
    
    public HidePersonCommand(int64 person_id, bool hidden) {
        base (hidden ? _("Hide Person") : _("Unhide Person"),
            hidden ? _("Hide a person") : _("Show a hidden person"));
        
        this.person_id = person_id;
        this.hidden = hidden;
        PersonRow? person = PersonTable.get_instance().get_person(person_id);
        old_hidden = (person != null) ? person.hidden : false;
    }
    
    public override void execute() {
        set_hidden(hidden);
    }
    
    public override void undo() {
        set_hidden(old_hidden);
    }
    
    private void set_hidden(bool value) {
        begin();
        bool success = false;
        try {
            PersonTable.get_instance().set_hidden(person_id, value);
            success = true;
        } catch (DatabaseError err) {
            warning("Unable to change person visibility: %s", err.message);
        } finally {
            finish(success);
        }
    }
}

public class UnhidePersonCommand : HidePersonCommand {
    public UnhidePersonCommand(int64 person_id) {
        base (person_id, false);
    }
}

public class DeletePersonCommand : PeopleCommand {
    private PersonRow? person;
    private Gee.ArrayList<FaceDetectionRow> faces = new Gee.ArrayList<FaceDetectionRow>();
    
    public DeletePersonCommand(int64 person_id) {
        base (_("Delete Person"), _("Delete a person and unassign their faces"));
        
        person = PersonTable.get_instance().get_person(person_id);
        if (person != null)
            faces = FaceDetectionTable.get_instance().get_for_person(person.id);
    }
    
    public override void execute() {
        if (person == null)
            return;
        
        begin();
        bool success = false;
        try {
            foreach (FaceDetectionRow face in faces)
                FaceDetectionTable.get_instance().set_person(face.id, -1, FaceState.AUTO);
            
            PersonTable.get_instance().delete_person_row(person.id);
            success = true;
        } catch (DatabaseError err) {
            warning("Unable to delete person: %s", err.message);
        } finally {
            finish(success);
        }
    }
    
    public override void undo() {
        if (person == null)
            return;
        
        begin();
        bool success = false;
        try {
            PersonTable.get_instance().restore_person(person.id, person.name,
                person.hidden, person.cover_face_id, person.created_at);
            
            foreach (FaceDetectionRow face in faces) {
                FaceDetectionTable.get_instance().set_person(face.id, person.id,
                    face.state);
                if (face.suggested_person_id >= 0) {
                    FaceDetectionTable.get_instance().set_suggestion(face.id,
                        face.suggested_person_id, face.suggestion_score);
                }
            }
            
            success = true;
        } catch (DatabaseError err) {
            warning("Unable to undo person deletion: %s", err.message);
        } finally {
            finish(success);
        }
    }
}

public class SetPersonCoverCommand : PeopleCommand {
    private int64 person_id;
    private int64 old_cover;
    private int64 new_cover;
    
    public SetPersonCoverCommand(int64 person_id, int64 face_id) {
        base (_("Set Person Cover"), _("Choose a person's cover face"));
        
        this.person_id = person_id;
        this.new_cover = face_id;
        PersonRow? person = PersonTable.get_instance().get_person(person_id);
        old_cover = (person != null) ? person.cover_face_id : -1;
    }
    
    public override void execute() {
        set_cover(new_cover);
    }
    
    public override void undo() {
        set_cover(old_cover);
    }
    
    private void set_cover(int64 face_id) {
        begin();
        bool success = false;
        try {
            PersonTable.get_instance().set_cover(person_id, face_id);
            success = true;
        } catch (DatabaseError err) {
            warning("Unable to set person cover: %s", err.message);
        } finally {
            finish(success);
        }
    }
}

}
