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

// A face must be at least this similar to the average existing member, not
// just to a normalised centroid, before it can join a person.  Diffuse
// over-merged clusters have low member-average similarity (often ~0.2) even
// when their centroid is close to many unrelated faces.
public const double COHESION_FLOOR = 0.30;

/**
 * Weighted embedding summary for average-linkage clustering.
 *
 * The plain centroid similarity used by earlier grouping code lets a large,
 * diffuse cluster attract unrelated faces: averaging many different people
 * produces a generic direction, and normalising that average hides how little
 * the members actually agree.  This class keeps the unnormalised weighted sum
 * as well as the normalised centroid so callers can use the true average
 * similarity to the cluster members:
 *
 *     average similarity = dot(embedding, sum) / weight
 *
 * That value shrinks naturally for mixed clusters and is what prevents a
 * single borderline link from chaining hundreds of unrelated photos together.
 * The maths lives here without database or GTK dependencies so it can be unit
 * tested.
 */
public class LinkageCluster : Object {
    public string model_id = "";
    public Gee.ArrayList<int64?> face_ids = new Gee.ArrayList<int64?>();
    public Gee.HashSet<int64?> photo_ids = new Gee.HashSet<int64?>(
        Int64Keys.hash, Int64Keys.equal);
    public double[] sum = new double[0];
    public double weight = 0.0;
    public double norm_sum = 0.0;
    public double[] centroid = new double[0];

    public static double face_weight(double quality) {
        if (quality <= 0.0)
            return 1.0;
        return (quality < 0.1) ? 0.1 : quality;
    }

    public static double[] normalize(double[] values) {
        double squared = 0.0;
        for (int ctr = 0; ctr < values.length; ctr++)
            squared += values[ctr] * values[ctr];
        if (squared <= 0.0)
            return new double[0];

        double norm = Math.sqrt(squared);
        double[] result = new double[values.length];
        for (int ctr = 0; ctr < values.length; ctr++)
            result[ctr] = values[ctr] / norm;

        return result;
    }

    public static double dot(double[] a, double[] b) {
        if (a.length != b.length || a.length == 0)
            return -2.0;

        double total = 0.0;
        for (int ctr = 0; ctr < a.length; ctr++)
            total += a[ctr] * b[ctr];

        return total;
    }

    public void add(double[] embedding, double quality, int64 face_id,
        int64 photo_id, string face_model_id) {
        if (sum.length == 0 && embedding.length > 0) {
            sum = new double[embedding.length];
            model_id = face_model_id;
        }
        if (embedding.length != sum.length || embedding.length == 0)
            return;

        double face_weight = LinkageCluster.face_weight(quality);
        weight += face_weight;
        for (int ctr = 0; ctr < embedding.length; ctr++)
            sum[ctr] += embedding[ctr] * face_weight;

        face_ids.add(face_id);
        photo_ids.add(photo_id);
        update_centroid();
    }

    public void add_cluster(LinkageCluster other) {
        if (other.sum.length == 0)
            return;
        if (sum.length == 0) {
            sum = new double[other.sum.length];
            model_id = other.model_id;
        }
        if (other.sum.length != sum.length)
            return;

        foreach (int64? face_id in other.face_ids)
            face_ids.add(face_id);
        foreach (int64? photo_id in other.photo_ids)
            photo_ids.add(photo_id);

        weight += other.weight;
        for (int ctr = 0; ctr < sum.length; ctr++)
            sum[ctr] += other.sum[ctr];
        update_centroid();
    }

    private void update_centroid() {
        double squared = 0.0;
        for (int ctr = 0; ctr < sum.length; ctr++)
            squared += sum[ctr] * sum[ctr];

        norm_sum = Math.sqrt(squared);
        if (norm_sum <= 0.0) {
            centroid = new double[0];
            return;
        }

        if (centroid.length != sum.length)
            centroid = new double[sum.length];
        for (int ctr = 0; ctr < sum.length; ctr++)
            centroid[ctr] = sum[ctr] / norm_sum;
    }

    /** Weighted average similarity of an embedding to this cluster's members. */
    public double average_similarity(double[] embedding) {
        if (weight <= 0.0 || embedding.length != sum.length || sum.length == 0)
            return -2.0;

        return LinkageCluster.dot(embedding, sum) / weight;
    }

    /** Similarity to the normalised centroid (the old clustering score). */
    public double centroid_similarity(double[] embedding) {
        if (centroid.length == 0 || embedding.length != centroid.length)
            return -2.0;

        return LinkageCluster.dot(embedding, centroid);
    }

    /**
     * True weighted average cross-similarity between two clusters.  Unlike
     * comparing normalised centroids, this stays low for diffuse clusters and
     * therefore cannot merge two unrelated groups just because both are broad.
     */
    public double average_similarity_to(LinkageCluster other) {
        if (weight <= 0.0 || other.weight <= 0.0
            || sum.length != other.sum.length || sum.length == 0)
            return -2.0;

        return LinkageCluster.dot(sum, other.sum) / (weight * other.weight);
    }

    public bool has_photo(int64 photo_id) {
        return photo_ids.contains(photo_id);
    }
}

}
