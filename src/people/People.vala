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

internal Icon people_icon;
internal Icon people_open_icon;

private ClusteringCoordinator? coordinator = null;
private bool faces_finished_connected = false;
private bool notifier_connected = false;
private bool photo_signals_connected = false;
private bool config_connected = false;

// Photos whose keyword cache last included person names.  Kept so deleting
// all face data (which removes every face row) can still clear stale names.
private Gee.HashSet<int64?>? people_keyword_photo_ids = null;


public class Notifier : Object {
    private static Notifier? instance = null;
    
    /** Person names, faces, assignments or clustering changed. */
    public signal void changed();
    
    /** Only library photo membership changed (for example an import). */
    public signal void photos_changed();

    public static Notifier get_instance() {
        if (instance == null)
            instance = new Notifier();
        
        return instance;
    }
}

public void init() throws Error {
    if (people_keyword_photo_ids == null) {
        people_keyword_photo_ids = new Gee.HashSet<int64?>(Int64Keys.hash,
            Int64Keys.equal);
    }
    people_icon = new ThemedIcon("system-users");
    people_open_icon = new ThemedIcon("system-users");
    
    Analysis.FaceIndexer.get_instance().finished.connect(on_face_indexing_finished);
    faces_finished_connected = true;
    Notifier.get_instance().changed.connect(on_people_changed);
    notifier_connected = true;
    Config.get_instance().blocked_folders_changed.connect(on_blocked_folders_changed);
    config_connected = true;
    
    // Settle faces written by an earlier build and print the startup summary.
    Idle.add(() => {
        ensure_photo_signals_connected();
        log_debug_summary();
        if (FaceDetectionTable.get_instance().has_unassigned_auto())
            recluster();
        
        return false;
    });
}

public void terminate() {
    if (faces_finished_connected) {
        Analysis.FaceIndexer.get_instance().finished.disconnect(on_face_indexing_finished);
        faces_finished_connected = false;
    }
    
    if (notifier_connected) {
        Notifier.get_instance().changed.disconnect(on_people_changed);
        notifier_connected = false;
    }

    if (config_connected) {
        Config.get_instance().blocked_folders_changed.disconnect(on_blocked_folders_changed);
        config_connected = false;
    }

    if (photo_signals_connected && LibraryPhoto.global != null) {
        LibraryPhoto.global.items_altered.disconnect(on_library_photos_altered);
        LibraryPhoto.global.contents_altered.disconnect(on_library_contents_altered);
        photo_signals_connected = false;
    }
    
    if (people_keyword_photo_ids != null)
        people_keyword_photo_ids.clear();
    people_keyword_photo_ids = null;
    coordinator = null;
    people_icon = null;
    people_open_icon = null;
}

/**
 * Watches library photo edits and flag changes so People tiles/headers refresh
 * and key-face revision keys invalidate stale crops.  Connected lazily after
 * LibraryPhoto.init() because People.init() runs earlier in startup.
 */
internal void ensure_photo_signals_connected() {
    if (photo_signals_connected || LibraryPhoto.global == null)
        return;

    photo_signals_connected = true;
    LibraryPhoto.global.items_altered.connect(on_library_photos_altered);
    LibraryPhoto.global.contents_altered.connect(on_library_contents_altered);
}

private void on_library_photos_altered(Gee.Map<DataObject, Alteration> items) {
    bool changed = false;
    foreach (DataObject object in items.keys) {
        Alteration alteration = items.get(object);
        if (alteration.has_subject("image")
            || alteration.has_detail("metadata", "flags")) {
            changed = true;
        }
    }

    if (changed)
        Notifier.get_instance().changed();
}

private void on_library_contents_altered(Gee.Iterable<DataObject>? added,
    Gee.Iterable<DataObject>? removed) {
    // Newly imported photos have no face detections yet, so rebuilding search
    // keywords for every face-bearing photo in the library here would be pure
    // waste (and stalls import badly on large libraries).  Faces, names and
    // clustering use Notifier.changed; photo membership only refreshes views.
    if (added != null || removed != null)
        Notifier.get_instance().photos_changed();
}

private void on_face_indexing_finished(int total) {
    ClusteringCoordinator.get_instance().schedule();
}

/**
 * Schedules clustering for existing unassigned faces.  The People overview
 * calls this after Scan Library even when every photo is already scanned, so
 * already-detected faces still get grouped.
 */
public void recluster() {
    ClusteringCoordinator.get_instance().schedule();
}

/**
 * Rebuilds automatic people from scratch using the current stricter matching
 * rules, keeping confirmed faces and user constraints.  This is the repair
 * path for libraries grouped by earlier builds.
 */
public void regroup_people() {
    ClusteringCoordinator.get_instance().regroup();
}

private void on_blocked_folders_changed() {
    Notifier.get_instance().changed();
}

private void on_people_changed() {
    // Person names and assignments feed the per-photo search keywords.  Only
    // photos that actually carry a detected face can be affected, so never
    // walk the whole library here.  Keep the previous set too: after "Delete
    // All Face Data" the current query is empty, but the old face-bearing
    // photos still need their cached names cleared.
    PersonTable.get_instance().invalidate_names_cache();
    Gee.HashSet<int64?> current_ids =
        PersonTable.get_instance().get_photo_ids_with_faces();
    if (people_keyword_photo_ids == null) {
        people_keyword_photo_ids = new Gee.HashSet<int64?>(Int64Keys.hash,
            Int64Keys.equal);
    }
    Gee.HashSet<int64?> photo_ids = new Gee.HashSet<int64?>(Int64Keys.hash,
        Int64Keys.equal);
    photo_ids.add_all(current_ids);
    photo_ids.add_all(people_keyword_photo_ids);
    people_keyword_photo_ids.clear();
    people_keyword_photo_ids.add_all(current_ids);
    if (photo_ids.size == 0 || LibraryPhoto.global == null)
        return;

    // Coalesce keyword alterations into one collection notification instead
    // of firing one items_altered signal per face-bearing photo.
    LibraryPhoto.global.freeze_notifications();
    try {
        foreach (DataObject object in LibraryPhoto.global.get_all()) {
            LibraryPhoto? photo = object as LibraryPhoto;
            if (photo != null && photo_ids.contains(photo.get_photo_id().id))
                photo.refresh_people_keywords();
        }
    } finally {
        LibraryPhoto.global.thaw_notifications();
    }
}

private Gee.ArrayList<FaceDetectionRow> lowest_faces(
    Gee.ArrayList<FaceDetectionRow> faces, double[] centroid, int count) {
    Gee.ArrayList<FaceDetectionRow> remaining = new Gee.ArrayList<FaceDetectionRow>();
    remaining.add_all(faces);
    Gee.ArrayList<FaceDetectionRow> result = new Gee.ArrayList<FaceDetectionRow>();
    
    while (result.size < count && remaining.size > 0) {
        int best_index = 0;
        double best_score = Clustering.dot(remaining[0].embedding, centroid);
        for (int ctr = 1; ctr < remaining.size; ctr++) {
            double score = Clustering.dot(remaining[ctr].embedding, centroid);
            if (score < best_score) {
                best_score = score;
                best_index = ctr;
            }
        }
        
        result.add(remaining[best_index]);
        remaining.remove_at(best_index);
    }
    
    return result;
}

/**
 * Logs a human-readable summary when SHOTBETTER_DEBUG_PEOPLE=1.  It is also
 * used by the verification harness.
 */
public void log_debug_summary() {
    string? enabled = Environment.get_variable("SHOTBETTER_DEBUG_PEOPLE");
    if (enabled == null || enabled != "1")
        return;
    
    Gee.ArrayList<FaceDetectionRow> all_faces =
        FaceDetectionTable.get_instance().get_all();
    Gee.ArrayList<PersonRow> people = PersonTable.get_instance().get_people(true);
    
    int assigned = 0;
    foreach (FaceDetectionRow face in all_faces) {
        if (face.person_id >= 0)
            assigned++;
    }
    int unassigned = all_faces.size - assigned;
    
    StringBuilder builder = new StringBuilder();
    builder.append_printf("People: %d people, %d faces (%d assigned, %d unassigned)\n",
        people.size, all_faces.size, assigned, unassigned);
    
    foreach (PersonRow person in people) {
        Gee.ArrayList<FaceDetectionRow> faces =
            FaceDetectionTable.get_instance().get_for_person(person.id);
        if (faces.size == 0) {
            builder.append_printf("  person %lld (%s): 0 faces\n", person.id,
                person.name != null ? "named" : "unnamed");
            continue;
        }
        
        Gee.ArrayList<FaceDetectionRow> confirmed = new Gee.ArrayList<FaceDetectionRow>();
        string model_id = faces[0].model_id;
        Gee.ArrayList<FaceDetectionRow> model_faces = new Gee.ArrayList<FaceDetectionRow>();
        foreach (FaceDetectionRow face in faces) {
            if (face.model_id == model_id)
                model_faces.add(face);
            if (face.state == FaceState.CONFIRMED)
                confirmed.add(face);
        }
        
        Gee.ArrayList<FaceDetectionRow> centroid_faces = confirmed.size > 0
            ? confirmed : model_faces;
        double[] centroid = Clustering.centroid_for(centroid_faces);
        
        Gee.ArrayList<FaceDetectionRow> lowest = lowest_faces(model_faces, centroid, 3);
        
        builder.append_printf("  person %lld (%s, %s): %d faces; lowest:",
            person.id, person.name != null ? "named" : "unnamed",
            person.hidden ? "hidden" : "visible", faces.size);
        foreach (FaceDetectionRow face in lowest) {
            builder.append_printf(" face %lld %.3f", face.id,
                Clustering.dot(face.embedding, centroid));
        }
        builder.append_c('\n');
    }
    
    debug("%s", builder.str);
}

private class ClusteringCoordinator : Object {
    private static ClusteringCoordinator? instance = null;
    
    private Workers workers = new Workers(1, false);
    private bool running = false;
    private bool pending = false;
    private bool pending_regroup = false;
    
    public static ClusteringCoordinator get_instance() {
        if (instance == null)
            instance = new ClusteringCoordinator();
        
        return instance;
    }
    
    public void schedule() {
        enqueue(false);
    }
    
    public void regroup() {
        enqueue(true);
    }
    
    private void enqueue(bool regroup) {
        if (running) {
            pending = true;
            pending_regroup = pending_regroup || regroup;
            
            return;
        }
        
        running = true;
        // Config must be read on the GTK loop; the worker only receives the
        // snapshot.
        workers.enqueue(new ClusteringJob(this, ClusteringSettings.from_config(),
            regroup, on_completed, on_cancelled));
    }
    
    private void on_completed(BackgroundJob background_job) {
        ClusteringJob job = (ClusteringJob) background_job;
        running = false;
        
        if (!background_job.is_cancelled() && job.plan != null && !job.plan.is_empty()) {
            try {
                Clustering.apply(job.plan);
                Analysis.FaceIndexer.get_instance().changed();
                Notifier.get_instance().changed();
            } catch (DatabaseError err) {
                warning("Unable to store people clustering: %s", err.message);
            }
        }
        
        log_debug_summary();
        
        if (pending) {
            bool regroup = pending_regroup;
            pending = false;
            pending_regroup = false;
            enqueue(regroup);
        }
    }
    
    private void on_cancelled(BackgroundJob background_job) {
        running = false;
        pending = false;
        pending_regroup = false;
    }
}

private class ClusteringJob : BackgroundJob {
    public ClusteringPlan? plan = null;
    private ClusteringSettings settings;
    private bool regroup;
    
    public ClusteringJob(Object owner, ClusteringSettings settings, bool regroup,
        CompletionCallback callback, CancellationCallback cancellation) {
        base (owner, callback, new Cancellable(), cancellation);
        this.settings = settings;
        this.regroup = regroup;
    }
    
    public override JobPriority get_priority() {
        return JobPriority.LOW;
    }
    
    public override void execute() {
        if (is_cancelled())
            return;
        
        try {
            plan = regroup ? Clustering.compute_regroup(settings)
                : Clustering.compute(settings);
        } catch (DatabaseError err) {
            warning("Unable to compute people clustering: %s", err.message);
        }
    }
}

}
