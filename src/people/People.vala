/* Copyright 2026
 *
 * This software is licensed under the GNU Lesser General Public License
 * (version 2.1 or later).  See the COPYING file in this distribution.
 */

namespace People {

internal Icon people_icon;
internal Icon people_open_icon;

private ClusteringCoordinator? coordinator = null;
private bool faces_finished_connected = false;
private bool notifier_connected = false;


public class Notifier : Object {
    private static Notifier? instance = null;
    
    public signal void changed();
    
    public static Notifier get_instance() {
        if (instance == null)
            instance = new Notifier();
        
        return instance;
    }
}

/**
 * Finds photos for a person-name search.
 *
 * The face scan can leave a strongly similar group unnamed, for example after
 * a rescan or when the grouping threshold changed.  Showing only faces
 * explicitly assigned to the named person makes a name search look incomplete,
 * so a matching unnamed cluster is included when its centroid is close enough
 * to the named person's centroid under the user's unnamed-merge threshold.
 * Named people are never mixed: user-assigned identities always win.
 */
public class FaceSearch : Object {
    private static Gee.ArrayList<UnnamedCluster>? unnamed_clusters = null;
    
    private class UnnamedCluster : Object {
        public int64 person_id = -1;
        public string model_id = "";
        public double[] centroid = new double[0];
        public int64[] photo_ids = new int64[0];
    }
    
    private class ModelCentroid : Object {
        public string model_id = "";
        public double[] centroid = new double[0];
    }
    
    public static void invalidate() {
        unnamed_clusters = null;
    }
    
    public static int64[] search_photos(string word) {
        Gee.HashSet<int64?> photos = new Gee.HashSet<int64?>(Int64Keys.hash,
            Int64Keys.equal);
        foreach (int64 photo_id in PersonTable.get_instance().search_photos(word))
            photos.add(photo_id);
        
        Gee.ArrayList<PersonRow> people =
            PersonTable.get_instance().search_people(word);
        if (people.size == 0)
            return to_photo_ids(photos);
        
        ensure_unnamed_clusters();
        if (unnamed_clusters == null || unnamed_clusters.size == 0)
            return to_photo_ids(photos);
        
        double threshold = Config.get_instance().get_people_unnamed_merge_threshold();
        foreach (PersonRow person in people) {
            Gee.ArrayList<ModelCentroid> centroids = centroids_by_model(person.id);
            foreach (ModelCentroid model_centroid in centroids) {
                foreach (UnnamedCluster cluster in unnamed_clusters) {
                    if (cluster.model_id != model_centroid.model_id)
                        continue;
                    
                    if (Clustering.dot(model_centroid.centroid,
                        cluster.centroid) < threshold)
                        continue;
                    
                    foreach (int64 photo_id in cluster.photo_ids)
                        photos.add(photo_id);
                }
            }
        }
        
        return to_photo_ids(photos);
    }
    
    private static int64[] to_photo_ids(Gee.HashSet<int64?> photos) {
        int64[] result = new int64[photos.size];
        int index = 0;
        foreach (int64? photo_id in photos) {
            if (photo_id != null)
                result[index++] = photo_id;
        }
        
        return result;
    }
    
    private static Gee.ArrayList<ModelCentroid> centroids_by_model(int64 person_id) {
        Gee.HashMap<string, Gee.ArrayList<FaceDetectionRow>> groups =
            new Gee.HashMap<string, Gee.ArrayList<FaceDetectionRow>>();
        foreach (FaceDetectionRow face in
            FaceDetectionTable.get_instance().get_for_person(person_id)) {
            if (face.embedding.length == 0 || is_string_empty(face.model_id))
                continue;
            
            Gee.ArrayList<FaceDetectionRow>? group = groups.get(face.model_id);
            if (group == null) {
                group = new Gee.ArrayList<FaceDetectionRow>();
                groups.set(face.model_id, group);
            }
            group.add(face);
        }
        
        Gee.ArrayList<ModelCentroid> centroids = new Gee.ArrayList<ModelCentroid>();
        foreach (string model_id in groups.keys) {
            double[] centroid = Clustering.centroid_for(groups.get(model_id));
            if (centroid.length == 0)
                continue;
            
            ModelCentroid model_centroid = new ModelCentroid();
            model_centroid.model_id = model_id;
            model_centroid.centroid = centroid;
            centroids.add(model_centroid);
        }
        
        return centroids;
    }
    
    private static void ensure_unnamed_clusters() {
        if (unnamed_clusters != null)
            return;
        
        unnamed_clusters = new Gee.ArrayList<UnnamedCluster>();
        
        Gee.HashMap<int64?, Gee.ArrayList<FaceDetectionRow>> people =
            new Gee.HashMap<int64?, Gee.ArrayList<FaceDetectionRow>>(Int64Keys.hash,
                Int64Keys.equal);
        foreach (FaceDetectionRow face in
            FaceDetectionTable.get_instance().get_for_unnamed_people()) {
            if (face.embedding.length == 0 || is_string_empty(face.model_id))
                continue;
            
            Gee.ArrayList<FaceDetectionRow>? group = people.get(face.person_id);
            if (group == null) {
                group = new Gee.ArrayList<FaceDetectionRow>();
                people.set(face.person_id, group);
            }
            group.add(face);
        }
        
        foreach (int64? person_id in people.keys) {
            Gee.HashMap<string, Gee.ArrayList<FaceDetectionRow>> groups =
                new Gee.HashMap<string, Gee.ArrayList<FaceDetectionRow>>();
            foreach (FaceDetectionRow face in people.get(person_id)) {
                Gee.ArrayList<FaceDetectionRow>? group = groups.get(face.model_id);
                if (group == null) {
                    group = new Gee.ArrayList<FaceDetectionRow>();
                    groups.set(face.model_id, group);
                }
                group.add(face);
            }
            
            foreach (string model_id in groups.keys) {
                Gee.ArrayList<FaceDetectionRow> faces = groups.get(model_id);
                UnnamedCluster cluster = new UnnamedCluster();
                cluster.person_id = person_id;
                cluster.model_id = model_id;
                cluster.centroid = Clustering.centroid_for(faces);
                if (cluster.centroid.length == 0)
                    continue;
                
                Gee.HashSet<int64?> photo_ids = new Gee.HashSet<int64?>(Int64Keys.hash,
                    Int64Keys.equal);
                foreach (FaceDetectionRow face in faces)
                    photo_ids.add(face.photo_id);
                cluster.photo_ids = new int64[photo_ids.size];
                int index = 0;
                foreach (int64? photo_id in photo_ids) {
                    if (photo_id != null)
                        cluster.photo_ids[index++] = photo_id;
                }
                
                unnamed_clusters.add(cluster);
            }
        }
    }
}

public void init() throws Error {
    people_icon = new ThemedIcon("system-users");
    people_open_icon = new ThemedIcon("system-users");
    
    Analysis.FaceIndexer.get_instance().finished.connect(on_face_indexing_finished);
    faces_finished_connected = true;
    Notifier.get_instance().changed.connect(on_people_changed);
    notifier_connected = true;
    
    // Settle faces written by an earlier build and print the startup summary.
    Idle.add(() => {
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
    
    coordinator = null;
    people_icon = null;
    people_open_icon = null;
}

private void on_face_indexing_finished(int total) {
    FaceSearch.invalidate();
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

private void on_people_changed() {
    // Person names and assignments feed the per-photo search keywords.  Only
    // photos that actually carry a detected face can be affected, so never
    // walk the whole library here.
    FaceSearch.invalidate();
    PersonTable.get_instance().invalidate_names_cache();
    Gee.HashSet<int64?> photo_ids =
        PersonTable.get_instance().get_photo_ids_with_faces();
    if (photo_ids.size == 0)
        return;

    foreach (DataObject object in LibraryPhoto.global.get_all()) {
        LibraryPhoto? photo = object as LibraryPhoto;
        if (photo != null && photo_ids.contains(photo.get_photo_id().id))
            photo.refresh_people_keywords();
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
                person.name ?? "(unnamed)");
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
            person.id, person.name ?? "(unnamed)",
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
    
    public static ClusteringCoordinator get_instance() {
        if (instance == null)
            instance = new ClusteringCoordinator();
        
        return instance;
    }
    
    public void schedule() {
        if (running) {
            pending = true;
            
            return;
        }
        
        running = true;
        // Config must be read on the GTK loop; the worker only receives the
        // snapshot.
        workers.enqueue(new ClusteringJob(this, ClusteringSettings.from_config(),
            on_completed, on_cancelled));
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
            pending = false;
            schedule();
        }
    }
    
    private void on_cancelled(BackgroundJob background_job) {
        running = false;
        pending = false;
    }
}

private class ClusteringJob : BackgroundJob {
    public ClusteringPlan? plan = null;
    private ClusteringSettings settings;
    
    public ClusteringJob(Object owner, ClusteringSettings settings,
        CompletionCallback callback, CancellationCallback cancellation) {
        base (owner, callback, new Cancellable(), cancellation);
        this.settings = settings;
    }
    
    public override JobPriority get_priority() {
        return JobPriority.LOW;
    }
    
    public override void execute() {
        if (is_cancelled())
            return;
        
        try {
            plan = Clustering.compute(settings);
        } catch (DatabaseError err) {
            warning("Unable to compute people clustering: %s", err.message);
        }
    }
}

}
