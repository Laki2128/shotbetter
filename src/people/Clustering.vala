/* Copyright 2026
 *
 * This software is licensed under the GNU Lesser General Public License
 * (version 2.1 or later).  See the COPYING file in this distribution.
 */

namespace People {

/**
 * Default thresholds for automatic grouping.  The live values are read from
 * Config on the GTK loop and passed to the worker through ClusteringSettings,
 * so incremental assignment, suggestions and batch clustering cannot drift
 * apart.
 */
public const double DEFAULT_ASSIGN_THRESHOLD = 0.45;
public const double SUGGESTION_THRESHOLD = 0.36;
public const double DEFAULT_BATCH_MERGE_THRESHOLD = 0.45;
public const double DEFAULT_UNNAMED_MERGE_THRESHOLD = 0.55;
public const int DEFAULT_MIN_NEW_PERSON_PHOTOS = 4;
public const int MIN_BATCH_GROUP_SIZE = 3;
// Exact average-linkage is O(n^3) in the simple implementation below.  Use it
// for small leftovers, but switch to a centroid pass for large libraries so a
// first scan of thousands of faces does not stall for hours.
private const int EXACT_BATCH_LIMIT = 96;

/**
 * Immutable snapshot of the user's grouping preferences.  Built on the GTK
 * loop because Config is not safe to read from the clustering worker.
 */
public class ClusteringSettings : Object {
    public int min_new_person_photos = DEFAULT_MIN_NEW_PERSON_PHOTOS;
    public double assign_threshold = DEFAULT_ASSIGN_THRESHOLD;
    public double merge_threshold = DEFAULT_BATCH_MERGE_THRESHOLD;
    public double unnamed_merge_threshold = DEFAULT_UNNAMED_MERGE_THRESHOLD;
    
    public static ClusteringSettings from_config() {
        ClusteringSettings settings = new ClusteringSettings();
        settings.min_new_person_photos =
            Config.get_instance().get_people_min_new_person_photos();
        settings.assign_threshold =
            Config.get_instance().get_people_assign_threshold();
        settings.merge_threshold = settings.assign_threshold;
        settings.unnamed_merge_threshold =
            Config.get_instance().get_people_unnamed_merge_threshold();
        
        return settings;
    }
}

public class PersonMerge : Object {
    public int64 target_id;
    public int64 source_id;
    
    public PersonMerge(int64 target_id, int64 source_id) {
        this.target_id = target_id;
        this.source_id = source_id;
    }
}

public class PersonAssignment : Object {
    public int64 person_id;
    public Gee.ArrayList<int64?> face_ids = new Gee.ArrayList<int64?>();
    
    public PersonAssignment(int64 person_id) {
        this.person_id = person_id;
    }
}

public class PersonSuggestion : Object {
    public int64 face_id;
    public int64 person_id;
    public double score;
    
    public PersonSuggestion(int64 face_id, int64 person_id, double score) {
        this.face_id = face_id;
        this.person_id = person_id;
        this.score = score;
    }
}

public class NewPersonGroup : Object {
    public Gee.ArrayList<int64?> face_ids = new Gee.ArrayList<int64?>();
}

public class ClusteringPlan : Object {
    public Gee.ArrayList<PersonAssignment> assignments =
        new Gee.ArrayList<PersonAssignment>();
    public Gee.ArrayList<PersonSuggestion> suggestions =
        new Gee.ArrayList<PersonSuggestion>();
    public Gee.ArrayList<NewPersonGroup> new_people =
        new Gee.ArrayList<NewPersonGroup>();
    public Gee.ArrayList<PersonMerge> merges = new Gee.ArrayList<PersonMerge>();
    public Gee.ArrayList<int64?> suggestion_clears = new Gee.ArrayList<int64?>();
    
    public bool is_empty() {
        return assignments.size == 0 && suggestions.size == 0 && new_people.size == 0
            && merges.size == 0 && suggestion_clears.size == 0;
    }
}

private class FaceCluster : Object {
    public string model_id;
    public Gee.ArrayList<FaceDetectionRow> faces = new Gee.ArrayList<FaceDetectionRow>();
    public double[] centroid;
    
    public FaceCluster(FaceDetectionRow face) {
        model_id = face.model_id;
        faces.add(face);
        centroid = face.embedding;
    }
    
    public void add(FaceDetectionRow face) {
        faces.add(face);
        centroid = Clustering.centroid_for(faces);
    }
    
    public void merge(FaceCluster other) {
        faces.add_all(other.faces);
        centroid = Clustering.centroid_for(faces);
    }
}

/**
 * A person-shaped cluster during the unnamed consolidation pass.  It is either
 * an existing unnamed person (person_id >= 0) or a batch group that will become
 * a new person (person_id < 0).
 */
private class MergeCluster : Object {
    public int64 person_id = -1;
    public string model_id = "";
    public Gee.ArrayList<FaceDetectionRow> faces = new Gee.ArrayList<FaceDetectionRow>();
    public double[] centroid;
    
    public static MergeCluster? from_faces(Gee.ArrayList<FaceDetectionRow> faces,
        int64 person_id) {
        if (faces.size == 0)
            return null;
        
        MergeCluster cluster = new MergeCluster();
        cluster.person_id = person_id;
        cluster.model_id = faces[0].model_id;
        foreach (FaceDetectionRow face in faces) {
            // Different embedding spaces cannot be compared; leave the person
            // out of consolidation entirely.
            if (face.model_id != cluster.model_id)
                return null;
            
            cluster.faces.add(face);
        }
        cluster.centroid = Clustering.centroid_for(cluster.faces);
        
        return cluster;
    }
}

/**
 * Pure clustering logic.  It reads current rows, computes a plan, and never
 * writes to the database itself; the coordinator applies the plan from the GTK
 * loop.
 */
public class Clustering : Object {
    public static ClusteringPlan compute(ClusteringSettings settings)
        throws DatabaseError {
        ClusteringPlan plan = new ClusteringPlan();
        
        Gee.ArrayList<FaceDetectionRow> all_faces =
            FaceDetectionTable.get_instance().get_all();
        Gee.ArrayList<PersonRow> people = PersonTable.get_instance().get_people(true);
        
        Gee.HashMap<int64?, PersonRow> people_by_id =
            new Gee.HashMap<int64?, PersonRow>(Int64Keys.hash, Int64Keys.equal);
        Gee.HashMap<int64?, Gee.ArrayList<FaceDetectionRow>> person_faces =
            new Gee.HashMap<int64?, Gee.ArrayList<FaceDetectionRow>>(Int64Keys.hash,
                Int64Keys.equal);
        Gee.HashMap<int64?, Gee.HashSet<int64?>> same_links =
            new Gee.HashMap<int64?, Gee.HashSet<int64?>>(Int64Keys.hash,
                Int64Keys.equal);
        Gee.HashMap<int64?, Gee.HashSet<int64?>> not_same_links =
            new Gee.HashMap<int64?, Gee.HashSet<int64?>>(Int64Keys.hash,
                Int64Keys.equal);
        Gee.ArrayList<FaceDetectionRow> unassigned = new Gee.ArrayList<FaceDetectionRow>();
        Gee.HashSet<int64?> assigned_this_run = new Gee.HashSet<int64?>(
            Int64Keys.hash, Int64Keys.equal);
        
        foreach (PersonRow person in people) {
            people_by_id.set(person.id, person);
            person_faces.set(person.id, new Gee.ArrayList<FaceDetectionRow>());
        }
        
        foreach (FaceDetectionRow face in all_faces) {
            if (face.person_id >= 0) {
                Gee.ArrayList<FaceDetectionRow>? list = person_faces.get(face.person_id);
                if (list != null)
                    list.add(face);
            } else if (face.state == FaceState.AUTO) {
                unassigned.add(face);
            }
        }
        
        load_constraints(same_links, not_same_links);
        
        // Incremental assignment against existing people.
        foreach (FaceDetectionRow face in unassigned) {
            PersonRow? best_person = null;
            double best_score = -2.0;
            
            foreach (PersonRow person in people) {
                Gee.ArrayList<FaceDetectionRow>? faces = person_faces.get(person.id);
                if (faces == null || faces.size == 0)
                    continue;
                
                if (has_constraint(not_same_links, face.id, faces))
                    continue;
                
                bool forced = has_constraint(same_links, face.id, faces);
                double score = forced ? 1.0 : similarity_to_person(face, faces);
                if (score > best_score) {
                    best_score = score;
                    best_person = person;
                }
            }
            
            if (best_person != null && best_score >= settings.assign_threshold) {
                PersonAssignment assignment = find_or_add_assignment(plan,
                    best_person.id);
                assignment.face_ids.add(face.id);
                assigned_this_run.add(face.id);
                
                Gee.ArrayList<FaceDetectionRow>? faces = person_faces.get(best_person.id);
                if (faces != null)
                    faces.add(face);
            } else if (best_person != null && best_score >= SUGGESTION_THRESHOLD) {
                plan.suggestions.add(new PersonSuggestion(face.id, best_person.id,
                    best_score));
            } else if (face.suggested_person_id >= 0) {
                plan.suggestion_clears.add(face.id);
            }
        }
        
        // Batch the remaining faces with average-linkage agglomerative clustering.
        Gee.ArrayList<FaceDetectionRow> leftovers = new Gee.ArrayList<FaceDetectionRow>();
        Gee.HashMap<int64?, FaceDetectionRow> leftover_faces =
            new Gee.HashMap<int64?, FaceDetectionRow>(Int64Keys.hash,
                Int64Keys.equal);
        foreach (FaceDetectionRow face in unassigned) {
            if (!assigned_this_run.contains(face.id)) {
                leftovers.add(face);
                leftover_faces.set(face.id, face);
            }
        }
        
        if (leftovers.size >= MIN_BATCH_GROUP_SIZE) {
            Gee.ArrayList<FaceCluster> clusters;
            if (leftovers.size <= EXACT_BATCH_LIMIT) {
                clusters = new Gee.ArrayList<FaceCluster>();
                foreach (FaceDetectionRow face in leftovers)
                    clusters.add(new FaceCluster(face));
                
                while (true) {
                    int best_a = -1;
                    int best_b = -1;
                    double best_score = -2.0;
                    
                    for (int a = 0; a < clusters.size; a++) {
                        for (int b = a + 1; b < clusters.size; b++) {
                            if (clusters[a].model_id != clusters[b].model_id)
                                continue;
                            
                            double score = cluster_similarity(clusters[a], clusters[b],
                                same_links, not_same_links);
                            if (score > best_score) {
                                best_score = score;
                                best_a = a;
                                best_b = b;
                            }
                        }
                    }
                    
                    if (best_a < 0 || best_score < settings.merge_threshold)
                        break;
                    
                    clusters[best_a].merge(clusters[best_b]);
                    clusters.remove_at(best_b);
                }
            } else {
                clusters = cluster_greedy(leftovers, same_links, not_same_links,
                    settings.merge_threshold);
            }
            
            foreach (FaceCluster cluster in clusters) {
                if (cluster.faces.size < MIN_BATCH_GROUP_SIZE)
                    continue;
                
                NewPersonGroup group = new NewPersonGroup();
                foreach (FaceDetectionRow face in cluster.faces)
                    group.face_ids.add(face.id);
                
                plan.new_people.add(group);
            }
        }
        
        // Consolidate existing unnamed people and this run's batch groups.  Named
        // people, people with confirmed faces and not-same pairs are untouched.
        consolidate_unnamed(plan, people, person_faces, not_same_links,
            leftover_faces, settings);
        
        // A suggestion is useful only if the face is still unassigned after the
        // merge pass.
        Gee.HashSet<int64?> grouped = new Gee.HashSet<int64?>(Int64Keys.hash,
            Int64Keys.equal);
        foreach (NewPersonGroup group in plan.new_people) {
            foreach (int64? face_id in group.face_ids)
                grouped.add(face_id);
        }
        Gee.ArrayList<PersonSuggestion> filtered = new Gee.ArrayList<PersonSuggestion>();
        foreach (PersonSuggestion suggestion in plan.suggestions) {
            if (!grouped.contains(suggestion.face_id))
                filtered.add(suggestion);
        }
        plan.suggestions = filtered;
        
        log_plan(people, person_faces, plan);
        
        return plan;
    }
    
    /**
     * Merges unnamed people whose centroids are close enough.  It only ever
     * touches automatic, unnamed clusters: named people, hidden people and
     * anyone carrying a confirmed face are left alone, and a not-same pair
     * anywhere between two clusters blocks the merge.
     */
    private static void consolidate_unnamed(ClusteringPlan plan,
        Gee.ArrayList<PersonRow> people,
        Gee.HashMap<int64?, Gee.ArrayList<FaceDetectionRow>> person_faces,
        Gee.HashMap<int64?, Gee.HashSet<int64?>> not_same_links,
        Gee.HashMap<int64?, FaceDetectionRow> leftover_faces,
        ClusteringSettings settings) {
        Gee.ArrayList<MergeCluster> clusters = new Gee.ArrayList<MergeCluster>();
        
        foreach (PersonRow person in people) {
            if (!is_string_empty(person.name) || person.hidden)
                continue;
            
            Gee.ArrayList<FaceDetectionRow>? faces = person_faces.get(person.id);
            if (faces == null || faces.size == 0)
                continue;
            
            bool has_confirmed = false;
            foreach (FaceDetectionRow face in faces) {
                if (face.state == FaceState.CONFIRMED) {
                    has_confirmed = true;
                    break;
                }
            }
            if (has_confirmed)
                continue;
            
            MergeCluster? cluster = MergeCluster.from_faces(faces, person.id);
            if (cluster != null)
                clusters.add(cluster);
        }
        
        foreach (NewPersonGroup group in plan.new_people) {
            Gee.ArrayList<FaceDetectionRow> faces = new Gee.ArrayList<FaceDetectionRow>();
            foreach (int64? face_id in group.face_ids) {
                FaceDetectionRow? face = leftover_faces.get(face_id);
                if (face != null)
                    faces.add(face);
            }
            
            MergeCluster? cluster = MergeCluster.from_faces(faces, -1);
            if (cluster != null)
                clusters.add(cluster);
        }
        
        while (clusters.size > 1) {
            int best_a = -1;
            int best_b = -1;
            double best_score = -2.0;
            
            for (int a = 0; a < clusters.size; a++) {
                for (int b = a + 1; b < clusters.size; b++) {
                    if (clusters[a].model_id != clusters[b].model_id)
                        continue;
                    if (clusters[a].person_id >= 0
                        && clusters[a].person_id == clusters[b].person_id)
                        continue;
                    if (has_not_same_link(not_same_links, clusters[a].faces,
                        clusters[b].faces))
                        continue;
                    
                    double score = dot(clusters[a].centroid, clusters[b].centroid);
                    if (score > best_score) {
                        best_score = score;
                        best_a = a;
                        best_b = b;
                    }
                }
            }
            
            if (best_a < 0 || best_score < settings.unnamed_merge_threshold)
                break;
            
            MergeCluster a = clusters[best_a];
            MergeCluster b = clusters[best_b];
            if (a.person_id < 0 && b.person_id >= 0) {
                // Absorb the new batch group into the existing person instead of
                // creating a duplicate person for the same faces.
                a.person_id = b.person_id;
            } else if (a.person_id >= 0 && b.person_id >= 0) {
                plan.merges.add(new PersonMerge(a.person_id, b.person_id));
            }
            
            a.faces.add_all(b.faces);
            a.centroid = centroid_for(a.faces);
            clusters.remove_at(best_b);
        }
        
        plan.new_people = new Gee.ArrayList<NewPersonGroup>();
        foreach (MergeCluster cluster in clusters) {
            if (cluster.person_id < 0) {
                int photos = count_distinct_photos(cluster.faces);
                if (photos < settings.min_new_person_photos)
                    continue;
                
                NewPersonGroup group = new NewPersonGroup();
                foreach (FaceDetectionRow face in cluster.faces)
                    group.face_ids.add(face.id);
                
                plan.new_people.add(group);
            } else {
                foreach (FaceDetectionRow face in cluster.faces) {
                    if (face.person_id < 0) {
                        find_or_add_assignment(plan, cluster.person_id).face_ids.add(
                            face.id);
                    }
                }
            }
        }
        
        // Suggestions that pointed at a merged-away person follow the survivor.
        Gee.HashMap<int64?, int64?> retarget = new Gee.HashMap<int64?, int64?>(
            Int64Keys.hash, Int64Keys.equal);
        foreach (PersonMerge merge in plan.merges)
            retarget.set(merge.source_id, merge.target_id);
        foreach (PersonSuggestion suggestion in plan.suggestions) {
            if (retarget.has_key(suggestion.person_id))
                suggestion.person_id = retarget.get(suggestion.person_id);
        }
    }
    
    private static bool has_not_same_link(
        Gee.HashMap<int64?, Gee.HashSet<int64?>> links,
        Gee.ArrayList<FaceDetectionRow> a, Gee.ArrayList<FaceDetectionRow> b) {
        foreach (FaceDetectionRow face_a in a) {
            Gee.HashSet<int64?>? linked = links.get(face_a.id);
            if (linked == null)
                continue;
            
            foreach (FaceDetectionRow face_b in b) {
                if (linked.contains(face_b.id))
                    return true;
            }
        }
        
        return false;
    }
    
    private static int count_distinct_photos(Gee.ArrayList<FaceDetectionRow> faces) {
        Gee.HashSet<int64?> photos = new Gee.HashSet<int64?>(Int64Keys.hash,
            Int64Keys.equal);
        foreach (FaceDetectionRow face in faces)
            photos.add(face.photo_id);
        
        return photos.size;
    }
    
    private static void log_plan(Gee.ArrayList<PersonRow> people,
        Gee.HashMap<int64?, Gee.ArrayList<FaceDetectionRow>> person_faces,
        ClusteringPlan plan) {
        if (Environment.get_variable("SHOTBETTER_DEBUG_PEOPLE") != "1")
            return;
        
        int unnamed = 0;
        int singletons = 0;
        foreach (PersonRow person in people) {
            if (!is_string_empty(person.name))
                continue;
            
            unnamed++;
            Gee.ArrayList<FaceDetectionRow>? faces = person_faces.get(person.id);
            if (faces == null || faces.size <= 1)
                singletons++;
        }
        
        debug("People clustering: %d people, %d unnamed, %d singleton(s), "
            + "%d merge(s) planned", people.size, unnamed, singletons,
            plan.merges.size);
    }
    
    /**
     * Applies a plan atomically from the GTK loop.
     */
    public static void apply(ClusteringPlan plan) throws DatabaseError {
        if (plan.is_empty())
            return;
        
        DatabaseTable.begin_transaction();
        try {
            foreach (PersonAssignment assignment in plan.assignments) {
                foreach (int64? face_id in assignment.face_ids)
                    FaceDetectionTable.get_instance().assign_person(face_id,
                        assignment.person_id);
            }
            
            foreach (NewPersonGroup group in plan.new_people) {
                int64 person_id = PersonTable.get_instance().create_person(null);
                foreach (int64? face_id in group.face_ids)
                    FaceDetectionTable.get_instance().assign_person(face_id, person_id);
            }
            
            // Consolidate unnamed people after the batch pass.  Source faces keep
            // their AUTO state; automatic merges never confirm an identity.
            foreach (PersonMerge merge in plan.merges) {
                foreach (FaceDetectionRow face in
                    FaceDetectionTable.get_instance().get_for_person(merge.source_id)) {
                    FaceDetectionTable.get_instance().assign_person(face.id,
                        merge.target_id);
                }
                PersonTable.get_instance().delete_person_row(merge.source_id);
            }
            
            foreach (PersonSuggestion suggestion in plan.suggestions) {
                FaceDetectionTable.get_instance().set_suggestion(suggestion.face_id,
                    suggestion.person_id, suggestion.score);
            }
            
            foreach (int64? face_id in plan.suggestion_clears) {
                if (face_id != null)
                    FaceDetectionTable.get_instance().clear_suggestion(face_id);
            }
            
            // A forced rescan replaces auto faces, which can leave an unnamed,
            // automatic person with no members.  Named people are never removed.
            foreach (PersonRow person in PersonTable.get_instance().get_people(true)) {
                if (is_string_empty(person.name) && !person.hidden
                    && person.face_count == 0) {
                    PersonTable.get_instance().delete_person_row(person.id);
                }
            }
            
            DatabaseTable.commit_transaction();
        } catch (DatabaseError err) {
            try {
                DatabaseTable.rollback_transaction();
            } catch (DatabaseError rollback_err) {
                warning("Unable to roll back clustering transaction: %s",
                    rollback_err.message);
            }
            
            throw err;
        }
    }
    
    private static PersonAssignment find_or_add_assignment(ClusteringPlan plan,
        int64 person_id) {
        foreach (PersonAssignment assignment in plan.assignments) {
            if (assignment.person_id == person_id)
                return assignment;
        }
        
        PersonAssignment assignment = new PersonAssignment(person_id);
        plan.assignments.add(assignment);
        
        return assignment;
    }
    
    private static void load_constraints(Gee.HashMap<int64?, Gee.HashSet<int64?>> same,
        Gee.HashMap<int64?, Gee.HashSet<int64?>> not_same) {
        foreach (FaceConstraintRow row in FaceConstraintTable.get_instance().get_all()) {
            if (row.kind == FaceConstraintKind.SAME_PERSON)
                add_link(same, row.face_a, row.face_b);
            else
                add_link(not_same, row.face_a, row.face_b);
        }
    }
    
    private static void add_link(Gee.HashMap<int64?, Gee.HashSet<int64?>> links,
        int64 a, int64 b) {
        Gee.HashSet<int64?>? a_links = links.get(a);
        if (a_links == null) {
            a_links = new Gee.HashSet<int64?>(Int64Keys.hash, Int64Keys.equal);
            links.set(a, a_links);
        }
        a_links.add(b);
        
        Gee.HashSet<int64?>? b_links = links.get(b);
        if (b_links == null) {
            b_links = new Gee.HashSet<int64?>(Int64Keys.hash, Int64Keys.equal);
            links.set(b, b_links);
        }
        b_links.add(a);
    }
    
    private static bool has_constraint(Gee.HashMap<int64?, Gee.HashSet<int64?>> links,
        int64 face_id, Gee.ArrayList<FaceDetectionRow> faces) {
        Gee.HashSet<int64?>? linked = links.get(face_id);
        if (linked == null)
            return false;
        
        foreach (FaceDetectionRow face in faces) {
            if (linked.contains(face.id))
                return true;
        }
        
        return false;
    }
    
    private static double similarity_to_person(FaceDetectionRow face,
        Gee.ArrayList<FaceDetectionRow> faces) {
        Gee.ArrayList<FaceDetectionRow> same_model = new Gee.ArrayList<FaceDetectionRow>();
        Gee.ArrayList<FaceDetectionRow> confirmed = new Gee.ArrayList<FaceDetectionRow>();
        foreach (FaceDetectionRow candidate in faces) {
            if (candidate.model_id != face.model_id)
                continue;
            
            same_model.add(candidate);
            if (candidate.state == FaceState.CONFIRMED)
                confirmed.add(candidate);
        }
        
        Gee.ArrayList<FaceDetectionRow> source = confirmed.size > 0
            ? confirmed : same_model;
        if (source.size == 0)
            return -2.0;
        
        double[] centroid = centroid_for(source);
        
        return dot(face.embedding, centroid);
    }
    
    private static Gee.ArrayList<FaceCluster> cluster_greedy(
        Gee.ArrayList<FaceDetectionRow> faces,
        Gee.HashMap<int64?, Gee.HashSet<int64?>> same_links,
        Gee.HashMap<int64?, Gee.HashSet<int64?>> not_same_links,
        double merge_threshold) {
        Gee.ArrayList<FaceCluster> clusters = new Gee.ArrayList<FaceCluster>();
        
        foreach (FaceDetectionRow face in faces) {
            FaceCluster? best = null;
            double best_score = -2.0;
            
            foreach (FaceCluster cluster in clusters) {
                if (cluster.model_id != face.model_id)
                    continue;
                if (has_constraint(not_same_links, face.id, cluster.faces))
                    continue;
                
                bool forced = has_constraint(same_links, face.id, cluster.faces);
                double score = forced ? 1.0 : dot(face.embedding, cluster.centroid);
                if (score > best_score) {
                    best_score = score;
                    best = cluster;
                }
            }
            
            if (best != null && best_score >= merge_threshold)
                best.add(face);
            else
                clusters.add(new FaceCluster(face));
        }
        
        return clusters;
    }
    
    private static double cluster_similarity(FaceCluster a, FaceCluster b,
        Gee.HashMap<int64?, Gee.HashSet<int64?>> same_links,
        Gee.HashMap<int64?, Gee.HashSet<int64?>> not_same_links) {
        bool has_same = false;
        double sum = 0.0;
        int count = 0;
        
        foreach (FaceDetectionRow face_a in a.faces) {
            foreach (FaceDetectionRow face_b in b.faces) {
                if (has_direct_link(not_same_links, face_a.id, face_b.id))
                    return -2.0;
                if (has_direct_link(same_links, face_a.id, face_b.id))
                    has_same = true;
                
                sum += dot(face_a.embedding, face_b.embedding);
                count++;
            }
        }
        
        if (has_same)
            return 1.0;
        
        return (count > 0) ? sum / count : -2.0;
    }
    
    private static bool has_direct_link(Gee.HashMap<int64?, Gee.HashSet<int64?>> links,
        int64 a, int64 b) {
        Gee.HashSet<int64?>? linked = links.get(a);
        
        return linked != null && linked.contains(b);
    }
    
    public static double[] centroid_for(Gee.ArrayList<FaceDetectionRow> faces) {
        double[] sum = new double[0];
        foreach (FaceDetectionRow face in faces) {
            if (sum.length == 0)
                sum = new double[face.embedding.length];
            if (face.embedding.length != sum.length)
                continue;
            
            for (int ctr = 0; ctr < sum.length; ctr++)
                sum[ctr] += face.embedding[ctr];
        }
        
        return normalize(sum);
    }
    
    private static double[] normalize(double[] values) {
        double sum = 0.0;
        for (int ctr = 0; ctr < values.length; ctr++)
            sum += values[ctr] * values[ctr];
        
        if (sum <= 0.0)
            return values;
        
        double norm = Math.sqrt(sum);
        double[] result = new double[values.length];
        for (int ctr = 0; ctr < values.length; ctr++)
            result[ctr] = values[ctr] / norm;
        
        return result;
    }
    
    public static double dot(double[] a, double[] b) {
        if (a.length != b.length || a.length == 0)
            return -2.0;
        
        double sum = 0.0;
        for (int ctr = 0; ctr < a.length; ctr++)
            sum += a[ctr] * b[ctr];
        
        return sum;
    }
}

}
