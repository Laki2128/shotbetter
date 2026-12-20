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
    public Gee.ArrayList<int64?> unassign_face_ids = new Gee.ArrayList<int64?>();
    
    public bool is_empty() {
        return assignments.size == 0 && suggestions.size == 0 && new_people.size == 0
            && merges.size == 0 && suggestion_clears.size == 0
            && unassign_face_ids.size == 0;
    }
}

private class NamedAutoPerson : Object {
    public int64 person_id;
    public Gee.ArrayList<int64?> face_ids = new Gee.ArrayList<int64?>();
}

private class PersonPrototype : Object {
    public LinkageCluster linkage = new LinkageCluster();
}

private class FaceCluster : Object {
    public string model_id;
    public Gee.ArrayList<FaceDetectionRow> faces = new Gee.ArrayList<FaceDetectionRow>();
    public LinkageCluster linkage = new LinkageCluster();
    
    public FaceCluster(FaceDetectionRow face) {
        model_id = face.model_id;
        add_face(face);
    }
    
    public void add_face(FaceDetectionRow face) {
        faces.add(face);
        linkage.add(face.embedding, face.quality, face.id, face.photo_id,
            face.model_id);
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
    public LinkageCluster linkage = new LinkageCluster();
    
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
            
            cluster.add_face(face);
        }
        
        return cluster;
    }
    
    public void add_face(FaceDetectionRow face) {
        faces.add(face);
        linkage.add(face.embedding, face.quality, face.id, face.photo_id,
            face.model_id);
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
        return compute_internal(settings, false);
    }

    /**
     * Rebuilds every automatic membership from the stored embeddings while
     * keeping confirmed faces pinned, rejected faces untouched and user
     * constraints in force.  Named people without confirmed faces keep their
     * name on the largest resulting subgroup of their old faces.
     */
    public static ClusteringPlan compute_regroup(ClusteringSettings settings)
        throws DatabaseError {
        return compute_internal(settings, true);
    }

    private static ClusteringPlan compute_internal(ClusteringSettings settings,
        bool regroup) throws DatabaseError {
        ClusteringPlan plan = new ClusteringPlan();

        Gee.ArrayList<FaceDetectionRow> all_faces =
            FaceDetectionTable.get_instance().get_all();
        Gee.ArrayList<PersonRow> people = PersonTable.get_instance().get_people(true);
        Gee.HashSet<int64?> blocked_photo_ids =
            PhotoTable.get_instance().get_blocked_photo_ids();

        Gee.HashMap<int64?, PersonRow> people_by_id =
            new Gee.HashMap<int64?, PersonRow>(Int64Keys.hash, Int64Keys.equal);
        Gee.HashMap<int64?, Gee.ArrayList<FaceDetectionRow>> person_faces =
            new Gee.HashMap<int64?, Gee.ArrayList<FaceDetectionRow>>(Int64Keys.hash,
                Int64Keys.equal);
        Gee.HashMap<int64?, Gee.ArrayList<int64?>> old_auto_by_person =
            new Gee.HashMap<int64?, Gee.ArrayList<int64?>>(Int64Keys.hash,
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
            if (blocked_photo_ids.contains(face.photo_id))
                continue;
            if (regroup) {
                if (face.person_id >= 0 && face.state == FaceState.CONFIRMED) {
                    Gee.ArrayList<FaceDetectionRow>? list =
                        person_faces.get(face.person_id);
                    if (list != null)
                        list.add(face);
                } else if (face.state == FaceState.AUTO) {
                    if (face.person_id >= 0) {
                        Gee.ArrayList<int64?>? old_ids =
                            old_auto_by_person.get(face.person_id);
                        if (old_ids == null) {
                            old_ids = new Gee.ArrayList<int64?>();
                            old_auto_by_person.set(face.person_id, old_ids);
                        }
                        old_ids.add(face.id);
                    }
                    unassigned.add(face);
                }
            } else {
                if (face.person_id >= 0) {
                    Gee.ArrayList<FaceDetectionRow>? list =
                        person_faces.get(face.person_id);
                    if (list != null)
                        list.add(face);
                } else if (face.state == FaceState.AUTO) {
                    unassigned.add(face);
                }
            }
        }

        Gee.ArrayList<NamedAutoPerson> named_auto_people =
            new Gee.ArrayList<NamedAutoPerson>();
        if (regroup) {
            foreach (PersonRow person in people) {
                if (is_string_empty(person.name))
                    continue;
                Gee.ArrayList<FaceDetectionRow>? pinned =
                    person_faces.get(person.id);
                if (pinned != null && pinned.size > 0)
                    continue;
                Gee.ArrayList<int64?>? old_ids =
                    old_auto_by_person.get(person.id);
                if (old_ids == null || old_ids.size == 0)
                    continue;
                NamedAutoPerson named = new NamedAutoPerson();
                named.person_id = person.id;
                named.face_ids.add_all(old_ids);
                named_auto_people.add(named);
            }
        }

        load_constraints(same_links, not_same_links);

        Gee.HashMap<int64?, FaceDetectionRow> all_faces_by_id =
            new Gee.HashMap<int64?, FaceDetectionRow>(Int64Keys.hash, Int64Keys.equal);
        foreach (FaceDetectionRow face in all_faces)
            all_faces_by_id.set(face.id, face);

        // Snapshot each person's source faces before incremental assignment.
        // For a person with confirmed faces only the confirmed samples define
        // the prototype; this keeps the old automatic members from diluting
        // the identity they belong to.
        Gee.HashMap<int64?, Gee.ArrayList<FaceDetectionRow>> person_snapshots =
            new Gee.HashMap<int64?, Gee.ArrayList<FaceDetectionRow>>(Int64Keys.hash,
                Int64Keys.equal);
        Gee.HashMap<int64?, Gee.HashSet<int64?>> person_photo_ids =
            new Gee.HashMap<int64?, Gee.HashSet<int64?>>(Int64Keys.hash,
                Int64Keys.equal);
        Gee.HashMap<string, PersonPrototype> person_prototypes =
            new Gee.HashMap<string, PersonPrototype>();
        foreach (int64? person_id in person_faces.keys) {
            Gee.ArrayList<FaceDetectionRow> source = person_faces.get(person_id);
            Gee.ArrayList<FaceDetectionRow> copy =
                new Gee.ArrayList<FaceDetectionRow>();
            copy.add_all(source);
            person_snapshots.set(person_id, copy);

            Gee.HashSet<int64?> photos = new Gee.HashSet<int64?>(Int64Keys.hash,
                Int64Keys.equal);
            foreach (FaceDetectionRow face in copy)
                photos.add(face.photo_id);
            person_photo_ids.set(person_id, photos);
        }
        build_person_prototypes(person_snapshots, person_prototypes);

        // Faces explicitly marked "not this person" act as negative prototypes
        // for future faces that resemble them.
        Gee.HashMap<int64?, Gee.ArrayList<FaceDetectionRow>> person_negatives =
            new Gee.HashMap<int64?, Gee.ArrayList<FaceDetectionRow>>(Int64Keys.hash,
                Int64Keys.equal);
        build_person_negatives(person_faces, all_faces_by_id, not_same_links,
            person_negatives);

        // Incremental assignment against existing prototypes.
        foreach (FaceDetectionRow face in unassigned) {
            PersonRow? best_person = null;
            double best_score = -2.0;
            bool face_has_same = same_links.has_key(face.id);
            bool face_has_not_same = not_same_links.has_key(face.id);

            foreach (PersonRow person in people) {
                Gee.ArrayList<FaceDetectionRow>? faces =
                    person_snapshots.get(person.id);
                if (faces == null || faces.size == 0)
                    continue;

                Gee.HashSet<int64?>? photo_ids = person_photo_ids.get(person.id);
                if (photo_ids != null && photo_ids.contains(face.photo_id))
                    continue;
                if (face_has_not_same && has_constraint(not_same_links, face.id,
                    faces))
                    continue;

                bool forced = face_has_same
                    && has_constraint(same_links, face.id, faces);
                double score = -2.0;
                if (forced) {
                    score = 1.0;
                } else {
                    PersonPrototype? prototype = get_person_prototype(
                        person_prototypes, person.id, face.model_id);
                    if (prototype != null) {
                        Gee.ArrayList<FaceDetectionRow>? negatives =
                            person_negatives.get(person.id);
                        score = similarity_to_prototype(face, prototype,
                            negatives, settings.assign_threshold);
                    }
                }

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

        // Batch the remaining faces with average-linkage clustering so a chain
        // of borderline similarities cannot merge unrelated people together.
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

        if (leftovers.size > 0) {
            Gee.ArrayList<FaceCluster> clusters = cluster_average_link(leftovers,
                same_links, not_same_links, settings.merge_threshold);

            // Keep small groups alive through consolidation; the minimum photo
            // count is applied after they have had a chance to join an existing
            // unnamed person or another batch group.
            foreach (FaceCluster cluster in clusters) {
                NewPersonGroup group = new NewPersonGroup();
                foreach (FaceDetectionRow face in cluster.faces)
                    group.face_ids.add(face.id);

                plan.new_people.add(group);
            }
        }

        // Consolidate existing unnamed people and this run's batch groups.
        consolidate_unnamed(plan, people, person_faces, not_same_links,
            leftover_faces, settings);

        if (regroup) {
            bool[] adopted_group = new bool[plan.new_people.size];
            foreach (NamedAutoPerson named in named_auto_people) {
                Gee.HashSet<int64?> old_ids = new Gee.HashSet<int64?>(
                    Int64Keys.hash, Int64Keys.equal);
                foreach (int64? face_id in named.face_ids)
                    old_ids.add(face_id);

                int best_group = -1;
                int best_overlap = 0;
                for (int group_index = 0;
                    group_index < plan.new_people.size; group_index++) {
                    if (adopted_group[group_index])
                        continue;
                    int overlap = 0;
                    foreach (int64? face_id in
                        plan.new_people[group_index].face_ids) {
                        if (face_id != null && old_ids.contains(face_id))
                            overlap++;
                    }
                    if (overlap > best_overlap) {
                        best_overlap = overlap;
                        best_group = group_index;
                    }
                }

                if (best_group >= 0 && best_overlap > 0) {
                    adopted_group[best_group] = true;
                    PersonAssignment assignment = new PersonAssignment(
                        named.person_id);
                    foreach (int64? face_id in
                        plan.new_people[best_group].face_ids) {
                        assignment.face_ids.add(face_id);
                    }
                    plan.assignments.add(assignment);
                }
            }

            Gee.ArrayList<NewPersonGroup> surviving =
                new Gee.ArrayList<NewPersonGroup>();
            for (int group_index = 0; group_index < plan.new_people.size;
                group_index++) {
                if (adopted_group[group_index])
                    continue;
                NewPersonGroup group = plan.new_people[group_index];
                int photos = count_group_photos(group, all_faces_by_id);
                if (photos >= settings.min_new_person_photos)
                    surviving.add(group);
            }
            plan.new_people = surviving;

            Gee.HashSet<int64?> handled = new Gee.HashSet<int64?>(
                Int64Keys.hash, Int64Keys.equal);
            foreach (PersonAssignment assignment in plan.assignments) {
                foreach (int64? face_id in assignment.face_ids) {
                    if (face_id != null)
                        handled.add(face_id);
                }
            }
            foreach (NewPersonGroup group in plan.new_people) {
                foreach (int64? face_id in group.face_ids) {
                    if (face_id != null)
                        handled.add(face_id);
                }
            }
            // Faces that did not end up in any surviving group or confirmed
            // anchor must be unassigned explicitly because regroup starts from
            // their old automatic person_id values.
            foreach (FaceDetectionRow face in unassigned) {
                if (!handled.contains(face.id))
                    plan.unassign_face_ids.add(face.id);
            }
        }

        // A suggestion is useful only if the face is still unassigned after the
        // merge pass.
        Gee.HashSet<int64?> grouped = new Gee.HashSet<int64?>(
            Int64Keys.hash, Int64Keys.equal);
        foreach (NewPersonGroup group in plan.new_people) {
            foreach (int64? face_id in group.face_ids) {
                if (face_id != null)
                    grouped.add(face_id);
            }
        }
        foreach (PersonAssignment assignment in plan.assignments) {
            foreach (int64? face_id in assignment.face_ids) {
                if (face_id != null)
                    grouped.add(face_id);
            }
        }
        foreach (int64? face_id in plan.unassign_face_ids) {
            if (face_id != null)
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
                        clusters[b].faces)
                        || has_photo_conflict_between(clusters[a].faces,
                            clusters[b].faces))
                        continue;
                    
                    double score = clusters[a].linkage.average_similarity_to(
                        clusters[b].linkage);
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
            
            foreach (FaceDetectionRow face in b.faces)
                a.add_face(face);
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
            foreach (int64? face_id in plan.unassign_face_ids) {
                if (face_id != null)
                    FaceDetectionTable.get_instance().unassign_face(face_id);
            }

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
    
    private static bool has_photo_conflict_between(Gee.ArrayList<FaceDetectionRow> a,
        Gee.ArrayList<FaceDetectionRow> b) {
        foreach (FaceDetectionRow face_a in a) {
            foreach (FaceDetectionRow face_b in b) {
                if (face_a.photo_id == face_b.photo_id)
                    return true;
            }
        }

        return false;
    }

    private static void build_person_negatives(
        Gee.HashMap<int64?, Gee.ArrayList<FaceDetectionRow>> person_faces,
        Gee.HashMap<int64?, FaceDetectionRow> all_faces,
        Gee.HashMap<int64?, Gee.HashSet<int64?>> not_same_links,
        Gee.HashMap<int64?, Gee.ArrayList<FaceDetectionRow>> output) {
        foreach (int64? person_id in person_faces.keys) {
            Gee.ArrayList<FaceDetectionRow>? faces = person_faces.get(person_id);
            if (faces == null || faces.size == 0)
                continue;

            Gee.HashMap<int64?, bool> seen = new Gee.HashMap<int64?, bool>(
                Int64Keys.hash, Int64Keys.equal);
            foreach (FaceDetectionRow face in faces)
                seen.set(face.id, true);

            Gee.ArrayList<FaceDetectionRow> negatives =
                new Gee.ArrayList<FaceDetectionRow>();
            foreach (FaceDetectionRow face in faces) {
                Gee.HashSet<int64?>? linked = not_same_links.get(face.id);
                if (linked == null)
                    continue;

                foreach (int64? other_id in linked) {
                    if (other_id == null || seen.contains(other_id))
                        continue;
                    FaceDetectionRow? negative = all_faces.get(other_id);
                    if (negative == null || negative.embedding.length == 0)
                        continue;

                    seen.set(other_id, true);
                    negatives.add(negative);
                }
            }

            if (negatives.size > 0)
                output.set(person_id, negatives);
        }
    }

    private static void build_person_prototypes(
        Gee.HashMap<int64?, Gee.ArrayList<FaceDetectionRow>> person_snapshots,
        Gee.HashMap<string, PersonPrototype> output) {
        foreach (int64? person_id in person_snapshots.keys) {
            Gee.ArrayList<FaceDetectionRow> faces = person_snapshots.get(person_id);
            if (faces == null || faces.size == 0)
                continue;

            Gee.HashMap<string, Gee.ArrayList<FaceDetectionRow>> by_model =
                new Gee.HashMap<string, Gee.ArrayList<FaceDetectionRow>>();
            foreach (FaceDetectionRow face in faces) {
                Gee.ArrayList<FaceDetectionRow>? group = by_model.get(face.model_id);
                if (group == null) {
                    group = new Gee.ArrayList<FaceDetectionRow>();
                    by_model.set(face.model_id, group);
                }
                group.add(face);
            }

            foreach (string model_id in by_model.keys) {
                Gee.ArrayList<FaceDetectionRow> model_faces = by_model.get(model_id);
                Gee.ArrayList<FaceDetectionRow> confirmed =
                    new Gee.ArrayList<FaceDetectionRow>();
                foreach (FaceDetectionRow face in model_faces) {
                    if (face.state == FaceState.CONFIRMED)
                        confirmed.add(face);
                }
                Gee.ArrayList<FaceDetectionRow> source = confirmed.size > 0
                    ? confirmed : model_faces;
                PersonPrototype prototype = new PersonPrototype();
                foreach (FaceDetectionRow face in source) {
                    prototype.linkage.add(face.embedding, face.quality, face.id,
                        face.photo_id, face.model_id);
                }
                output.set("%lld:%s".printf((int64) person_id, model_id),
                    prototype);
            }
        }
    }

    private static PersonPrototype? get_person_prototype(
        Gee.HashMap<string, PersonPrototype> prototypes, int64 person_id,
        string model_id) {
        return prototypes.get("%lld:%s".printf(person_id, model_id));
    }

    private static double similarity_to_prototype(FaceDetectionRow face,
        PersonPrototype prototype, Gee.ArrayList<FaceDetectionRow>? negatives,
        double penalty_floor) {
        double centroid_score = prototype.linkage.centroid_similarity(
            face.embedding);
        if (centroid_score <= -2.0)
            return -2.0;

        // Do not let a diffuse or over-merged person absorb new faces merely
        // because its normalised centroid happens to be close.  A coherent
        // person has a much higher average similarity to its members.
        double average_score = prototype.linkage.average_similarity(
            face.embedding);
        if (average_score < COHESION_FLOOR)
            return -2.0;

        double score = centroid_score;

        // Push future lookalikes away from faces explicitly marked "not this
        // person" instead of merely blocking the one constrained face ID.
        if (negatives != null) {
            double closest_negative = -2.0;
            foreach (FaceDetectionRow negative in negatives) {
                if (negative.model_id != face.model_id)
                    continue;
                double similarity = dot(face.embedding, negative.embedding);
                if (similarity > closest_negative)
                    closest_negative = similarity;
            }
            if (closest_negative > penalty_floor)
                score -= (closest_negative - penalty_floor) * 0.5;
        }

        return score;
    }

    /**
     * Sequential average-linkage clustering.  A face may join a cluster only
     * when its weighted average similarity to all existing members clears the
     * merge threshold.  This is deliberately not a connected-components graph:
     * one borderline link can no longer chain two unrelated identities into
     * one huge person.
     */
    private static Gee.ArrayList<FaceCluster> cluster_average_link(
        Gee.ArrayList<FaceDetectionRow> faces,
        Gee.HashMap<int64?, Gee.HashSet<int64?>> same_links,
        Gee.HashMap<int64?, Gee.HashSet<int64?>> not_same_links,
        double merge_threshold) {
        Gee.ArrayList<FaceCluster> clusters = new Gee.ArrayList<FaceCluster>();
        Gee.HashMap<int64?, FaceCluster> cluster_by_face =
            new Gee.HashMap<int64?, FaceCluster>(Int64Keys.hash,
                Int64Keys.equal);

        foreach (FaceDetectionRow face in faces) {
            FaceCluster? best = null;
            double best_score = -2.0;

            Gee.HashSet<int64?>? same = same_links.get(face.id);
            if (same != null) {
                foreach (int64? linked_id in same) {
                    if (linked_id == null)
                        continue;
                    FaceCluster? forced = cluster_by_face.get(linked_id);
                    if (forced == null || forced.model_id != face.model_id)
                        continue;
                    if (forced.linkage.has_photo(face.photo_id))
                        continue;
                    if (has_constraint(not_same_links, face.id, forced.faces))
                        continue;
                    best = forced;
                    break;
                }
            }

            if (best == null) {
                int cluster_count = clusters.size;
                for (int ctr = 0; ctr < cluster_count; ctr++) {
                    FaceCluster cluster = clusters[ctr];
                    if (cluster.model_id != face.model_id)
                        continue;
                    if (cluster.linkage.has_photo(face.photo_id))
                        continue;

                    double score = cluster.linkage.average_similarity(
                        face.embedding);
                    if (score < merge_threshold || score <= best_score)
                        continue;
                    if (has_constraint(not_same_links, face.id, cluster.faces))
                        continue;

                    best_score = score;
                    best = cluster;
                }
            }

            if (best != null) {
                best.add_face(face);
                cluster_by_face.set(face.id, best);
            } else {
                FaceCluster cluster = new FaceCluster(face);
                clusters.add(cluster);
                cluster_by_face.set(face.id, cluster);
            }
        }

        return clusters;
    }

    private static int count_group_photos(NewPersonGroup group,
        Gee.HashMap<int64?, FaceDetectionRow> faces_by_id) {
        Gee.HashSet<int64?> photos = new Gee.HashSet<int64?>(Int64Keys.hash,
            Int64Keys.equal);
        foreach (int64? face_id in group.face_ids) {
            if (face_id == null)
                continue;
            FaceDetectionRow? face = faces_by_id.get(face_id);
            if (face != null)
                photos.add(face.photo_id);
        }

        return photos.size;
    }

    public static double[] centroid_for(Gee.ArrayList<FaceDetectionRow> faces) {
        double[] sum = new double[0];
        double total_weight = 0.0;
        foreach (FaceDetectionRow face in faces) {
            if (sum.length == 0)
                sum = new double[face.embedding.length];
            if (face.embedding.length != sum.length)
                continue;
            
            // Quality defaults to zero on rows from older scans; treat those as
            // neutral rather than dropping them from the centroid.
            double weight = (face.quality > 0.0) ? face.quality : 1.0;
            if (weight < 0.1)
                weight = 0.1;
            total_weight += weight;
            for (int ctr = 0; ctr < sum.length; ctr++)
                sum[ctr] += face.embedding[ctr] * weight;
        }

        if (total_weight > 0.0) {
            for (int ctr = 0; ctr < sum.length; ctr++)
                sum[ctr] /= total_weight;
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
