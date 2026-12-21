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

/*
 * Pure-logic tests for average-linkage face clustering maths.  No GTK or
 * database dependencies.
 */

private int failures = 0;
private int checks = 0;

private void check(bool condition, string what) {
    checks++;
    if (condition)
        stdout.printf("ok   - %s\n", what);
    else {
        failures++;
        stderr.printf("FAIL - %s\n", what);
    }
}

private void check_close(double actual, double expected, double epsilon,
    string what) {
    check(Math.fabs(actual - expected) <= epsilon,
        "%s (expected %f, got %f)".printf(what, expected, actual));
}

private void test_diffuse_centroid_is_not_enough() {
    const int dimensions = 16;
    People.LinkageCluster cluster = new People.LinkageCluster();
    for (int index = 0; index < dimensions; index++) {
        double[] vector = new double[dimensions];
        vector[index] = 1.0;
        cluster.add(vector, 1.0, index, index, "test-model");
    }

    double[] average_direction = new double[dimensions];
    for (int index = 0; index < dimensions; index++)
        average_direction[index] = 1.0 / Math.sqrt((double) dimensions);

    check_close(cluster.centroid_similarity(average_direction), 1.0, 0.0001,
        "diffuse cluster: normalised centroid can look perfect");
    check(cluster.average_similarity(average_direction) < 0.35,
        "diffuse cluster: average member similarity exposes the mismatch");
    check(cluster.average_similarity(average_direction)
        < People.COHESION_FLOOR,
        "diffuse cluster: average member similarity is below cohesion floor");
}

private void test_bridge_chain_is_not_chained() {
    double[] a = { 1.0, 0.0 };
    double[] b = { 0.70710678, 0.70710678 };
    double[] c = { 0.0, 1.0 };

    People.LinkageCluster cluster = new People.LinkageCluster();
    cluster.add(a, 1.0, 1, 1, "test-model");
    cluster.add(b, 1.0, 2, 2, "test-model");

    check(People.LinkageCluster.dot(b, c) > 0.7,
        "bridge chain: consecutive faces are individually similar");
    check(cluster.average_similarity(c) < 0.4,
        "bridge chain: next face fails average-linkage to the whole cluster");
}

private void test_weighted_sum() {
    double[] a = { 1.0, 0.0 };
    double[] b = { 0.0, 1.0 };
    People.LinkageCluster cluster = new People.LinkageCluster();
    cluster.add(a, 0.25, 1, 1, "test-model");
    cluster.add(b, 1.0, 2, 2, "test-model");

    check_close(cluster.weight, 1.25, 0.0001, "weighted sum: quality weights");
    check_close(cluster.average_similarity(a), 0.25 / 1.25, 0.0001,
        "weighted sum: average similarity uses weighted members");
    check_close(cluster.average_similarity(b), 1.0 / 1.25, 0.0001,
        "weighted sum: second member average similarity");
    check_close(cluster.centroid_similarity(a), 0.25 / Math.sqrt(1.0625),
        0.0001, "weighted sum: centroid is normalised");
    check(People.LinkageCluster.face_weight(0.0) == 1.0,
        "weighted sum: legacy quality zero is neutral");
    check_close(People.LinkageCluster.face_weight(0.05), 0.1, 0.0001,
        "weighted sum: quality floor is applied");
}

private void test_cross_cluster_similarity() {
    double[] a = { 1.0, 0.0 };
    double[] b = { 0.0, 1.0 };
    double[] c = { 0.6, 0.8 };

    People.LinkageCluster first = new People.LinkageCluster();
    first.add(a, 1.0, 1, 1, "test-model");
    first.add(b, 1.0, 2, 2, "test-model");

    People.LinkageCluster second = new People.LinkageCluster();
    second.add(c, 1.0, 3, 3, "test-model");

    check_close(first.average_similarity_to(second), 0.7, 0.0001,
        "cross cluster: average pair similarity is preserved");
    check(first.average_similarity_to(second)
        < first.centroid_similarity(c),
        "cross cluster: diffuse average is lower than centroid score");
}

private void test_photo_and_face_membership() {
    double[] a = { 1.0, 0.0 };
    double[] b = { 0.9, 0.1 };
    People.LinkageCluster cluster = new People.LinkageCluster();
    cluster.add(a, 1.0, 11, 101, "test-model");
    cluster.add(b, 1.0, 12, 102, "test-model");

    check(cluster.has_photo(101), "membership: first photo is tracked");
    check(cluster.has_photo(102), "membership: second photo is tracked");
    check(!cluster.has_photo(103), "membership: unknown photo is absent");
    check(cluster.face_ids.size == 2, "membership: face ids are retained");
}

private void test_blocked_folder_sql_escaping() {
    Gee.ArrayList<string> folders = new Gee.ArrayList<string>();
    folders.add("/home/user/Pictures/Tax 100%_stuff/");
    folders.add("/home/user/O'Brien's photos");
    string condition = BlockedFolderPaths.sql_condition("ph.filename", folders);
    check(condition.contains("!= '/home/user/Pictures/Tax 100%_stuff'"),
        "blocked folders: trailing slash is stripped");
    check(condition.contains(
        "NOT LIKE '/home/user/Pictures/Tax 100\\%\\_stuff/%' ESCAPE '\\'"),
        "blocked folders: LIKE wildcards and slash boundary are escaped");
    check(condition.contains("!= '/home/user/O''Brien''s photos'"),
        "blocked folders: single quotes are SQL escaped");
    check(condition.contains(
        "NOT LIKE '/home/user/O''Brien''s photos/%' ESCAPE '\\'"),
        "blocked folders: directory prefix pattern is generated");
}

private void test_blocked_folder_sql_match() {
    Gee.ArrayList<string> folders = new Gee.ArrayList<string>();
    folders.add("/home/user/Pictures/Tax 100%_stuff/");
    folders.add("/home/user/O'Brien's photos");
    string condition = BlockedFolderPaths.sql_blocked_condition(
        "ph.filename", folders);
    check(condition.has_prefix("(") && condition.has_suffix(")"),
        "blocked folders: match predicate is parenthesised");
    check(condition.contains(
        "COALESCE(ph.filename, '') = '/home/user/Pictures/Tax 100%_stuff'"),
        "blocked folders: match includes the folder itself");
    check(condition.contains(
        "COALESCE(ph.filename, '') LIKE '/home/user/Pictures/Tax 100\\%\\_stuff/%' ESCAPE '\\'"),
        "blocked folders: match descendants with escaped LIKE pattern");
    check(condition.contains(
        "COALESCE(ph.filename, '') = '/home/user/O''Brien''s photos'"),
        "blocked folders: match quotes single quotes");
    check(condition.contains(") OR ("),
        "blocked folders: match conditions are ORed");
    Gee.ArrayList<string> empty = new Gee.ArrayList<string>();
    check(BlockedFolderPaths.sql_blocked_condition("ph.filename", empty) == "",
        "blocked folders: empty match predicate matches nothing");
}

private void test_zero_norm_inputs() {
    double[] zero = { 0.0, 0.0 };
    double[] kept = VectorMath.normalize(zero, false);
    check(kept.length == 2 && kept[0] == 0.0 && kept[1] == 0.0,
        "zero norm: person normalisation keeps the input vector");
    double[] empty = VectorMath.normalize(zero, true);
    check(empty.length == 0,
        "zero norm: linkage normalisation returns an empty vector");
    check(VectorMath.dot(zero, zero) == 0.0,
        "zero norm: dot product still sums zero vector values");
    check(VectorMath.cosine(zero, zero) == -2.0,
        "zero norm: cosine rejects zero vectors");
    double[] unit = { 1.0, 0.0 };
    check_close(VectorMath.cosine(unit, unit), 1.0, 0.0001,
        "zero norm: cosine of a unit vector with itself is one");
    double[] different = { 1.0 };
    check(VectorMath.dot(unit, different) == -2.0
        && VectorMath.cosine(unit, different) == -2.0,
        "zero norm: mismatched vector lengths are rejected");
}

private int main(string[] args) {
    test_diffuse_centroid_is_not_enough();
    test_zero_norm_inputs();
    test_bridge_chain_is_not_chained();
    test_weighted_sum();
    test_cross_cluster_similarity();
    test_photo_and_face_membership();
    test_blocked_folder_sql_escaping();
    test_blocked_folder_sql_match();

    stdout.printf("\n%d checks, %d failures\n", checks, failures);
    return failures == 0 ? 0 : 1;
}
