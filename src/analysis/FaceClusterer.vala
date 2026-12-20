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

namespace Analysis {

/**
 * Host-side face clustering.
 *
 * Clustering is deliberately conservative:
 *   - confirmed faces are never moved;
 *   - ignored faces are never reconsidered;
 *   - an unassigned face is attached to an existing person only above the
 *     high threshold;
 *   - medium-confidence matches become suggestions and stay unassigned;
 *   - leftover faces are grouped only when a group has at least
 *     min_cluster_size faces.
 *
 * The algorithm is greedy over cluster centroids, so it is linear in the
 * number of existing people plus unassigned faces, not quadratic over the
 * whole library.
 */
public class FaceClusterer : Object {
    private const string FACE_PLUGIN_ID =
        "org.laki.shotbetter.face-analysis.detector";
    private const string THRESHOLD_KEY = "cluster_threshold";
    private const string SUGGESTION_THRESHOLD_KEY = "suggestion_threshold";
    private const string MIN_GROUP_KEY = "min_cluster_size";
    
    private const double DEFAULT_THRESHOLD = 0.45;
    private const double DEFAULT_SUGGESTION_THRESHOLD = 0.35;
    private const int DEFAULT_MIN_GROUP_SIZE = 2;
    
    private class CandidateCluster : Object {
        public double[] centroid = new double[0];
        public Gee.ArrayList<FaceRow> faces = new Gee.ArrayList<FaceRow>();
        
        public CandidateCluster(FaceRow face) {
            centroid = normalize(face.embedding);
            faces.add(face);
        }
        
        public void add(FaceRow face) {
            int count = faces.size;
            double[] sum = new double[face.embedding.length];
            for (int ctr = 0; ctr < face.embedding.length; ctr++) {
                double previous = (ctr < centroid.length) ? centroid[ctr] * count : 0.0;
                sum[ctr] = previous + face.embedding[ctr];
            }
            
            centroid = normalize(sum);
            faces.add(face);
        }
    }
    
    /**
     * Re-evaluates every unassigned, unconfirmed, non-ignored face.  Safe to
     * call repeatedly; it never changes an existing confirmed assignment.
     */
    public static void recluster() throws DatabaseError {
        Gee.ArrayList<FaceRow> faces = FaceTable.get_instance().get_unassigned();
        if (faces.size == 0)
            return;
        
        double threshold = get_threshold();
        double suggestion_threshold = get_suggestion_threshold();
        int min_group_size = get_min_group_size();
        
        Gee.ArrayList<PersonRow> people = PersonTable.get_instance().get_all(true);
        Gee.ArrayList<FaceRow> leftovers = new Gee.ArrayList<FaceRow>();
        
        foreach (FaceRow face in faces) {
            PersonRow? best_person = null;
            double best_score = -2.0;
            
            foreach (PersonRow person in people) {
                if (person.centroid.length != face.embedding.length)
                    continue;
                
                double score = PersonTable.cosine(person.centroid, face.embedding);
                if (score > best_score) {
                    best_score = score;
                    best_person = person;
                }
            }
            
            if (best_person != null && best_score >= threshold) {
                PersonTable.get_instance().add_existing_face(best_person.id,
                    face.embedding);
                FaceTable.get_instance().assign_person(face.id, best_person.id, false);
                add_to_person_centroid(best_person, face.embedding);
                
                continue;
            }
            
            if (best_person != null && best_score >= suggestion_threshold)
                FaceTable.get_instance().set_suggestion(face.id, best_person.id,
                    best_score);
            
            leftovers.add(face);
        }
        
        cluster_leftovers(leftovers, threshold, min_group_size);
    }
    
    private static void cluster_leftovers(Gee.ArrayList<FaceRow> faces, double threshold,
        int min_group_size) throws DatabaseError {
        Gee.ArrayList<CandidateCluster> clusters = new Gee.ArrayList<CandidateCluster>();
        
        foreach (FaceRow face in faces) {
            CandidateCluster? best_cluster = null;
            double best_score = -2.0;
            
            foreach (CandidateCluster cluster in clusters) {
                if (cluster.centroid.length != face.embedding.length)
                    continue;
                
                double score = PersonTable.cosine(cluster.centroid, face.embedding);
                if (score > best_score) {
                    best_score = score;
                    best_cluster = cluster;
                }
            }
            
            if (best_cluster != null && best_score >= threshold)
                best_cluster.add(face);
            else
                clusters.add(new CandidateCluster(face));
        }
        
        foreach (CandidateCluster cluster in clusters) {
            if (cluster.faces.size < min_group_size)
                continue;
            
            int64 person_id = PersonTable.get_instance().create_group(null,
                cluster.centroid, cluster.faces.size);
            foreach (FaceRow face in cluster.faces)
                FaceTable.get_instance().assign_person(face.id, person_id, false);
        }
    }
    
    private static void add_to_person_centroid(PersonRow person, double[] embedding) {
        int count = person.face_count;
        double[] sum = new double[embedding.length];
        for (int ctr = 0; ctr < embedding.length; ctr++) {
            double previous = (ctr < person.centroid.length)
                ? person.centroid[ctr] * count : 0.0;
            sum[ctr] = previous + embedding[ctr];
        }
        
        person.centroid = normalize(sum);
        person.face_count = count + 1;
    }
    
    private static double get_threshold() {
        return Config.get_instance().get_plugin_double("analysis", FACE_PLUGIN_ID,
            THRESHOLD_KEY, DEFAULT_THRESHOLD).clamp(0.0, 1.0);
    }
    
    private static double get_suggestion_threshold() {
        double threshold = get_threshold();
        
        return Config.get_instance().get_plugin_double("analysis", FACE_PLUGIN_ID,
            SUGGESTION_THRESHOLD_KEY, DEFAULT_SUGGESTION_THRESHOLD)
            .clamp(0.0, threshold);
    }
    
    private static int get_min_group_size() {
        return Config.get_instance().get_plugin_int("analysis", FACE_PLUGIN_ID,
            MIN_GROUP_KEY, DEFAULT_MIN_GROUP_SIZE).clamp(1, 10);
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
}

}
