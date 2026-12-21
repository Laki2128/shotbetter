/* SPDX-License-Identifier: GPL-3.0-or-later
 *
 * Pure-logic tests for import-directory cleanup helpers.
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

private void remove_tree(File file) {
    try {
        FileType type = file.query_file_type(FileQueryInfoFlags.NOFOLLOW_SYMLINKS, null);
        if (type == FileType.DIRECTORY) {
            FileEnumerator enumerator = file.enumerate_children("standard::name",
                FileQueryInfoFlags.NOFOLLOW_SYMLINKS, null);
            FileInfo info;
            while ((info = enumerator.next_file(null)) != null)
                remove_tree(file.get_child(info.get_name()));
        }
        file.delete(null);
    } catch (Error err) {
        warning("cleanup failed for %s: %s", file.get_path(), err.message);
    }
}

private int main(string[] args) {
    File tmp = File.new_for_path(DirUtils.make_tmp("shotbetter-file-hygiene-XXXXXX"));
    check(tmp.query_file_type(FileQueryInfoFlags.NONE, null) == FileType.DIRECTORY,
        "temporary root exists");
    if (!tmp.query_exists(null))
        return 1;

    File root = tmp.get_child("library");
    check(root.make_directory_with_parents(null), "import root created");

    // Nested imported file: cleaning removes empty parents but preserves root and file.
    File nested_dir = root.get_child("2026").get_child("12").get_child("21");
    check(nested_dir.make_directory_with_parents(null), "nested import directory created");
    File nested_file = nested_dir.get_child("photo.jpg");
    check(nested_file.create(FileCreateFlags.NONE, null) != null, "nested file created");
    // Simulate delete_original_file moving the photo to trash before cleanup.
    nested_file.delete(null);
    delete_empty_parent_directories(nested_file, root);
    check(root.query_exists(null), "import root survives nested cleanup");
    check(!nested_dir.query_exists(null), "empty nested directory is removed");
    check(!root.get_child("2026").query_exists(null), "empty ancestor is removed up to root");

    // Directly under the import root: cleanup must not remove the root.
    File direct_file = root.get_child("direct.jpg");
    check(direct_file.create(FileCreateFlags.NONE, null) != null, "direct file created");
    delete_empty_parent_directories(direct_file, root);
    check(root.query_exists(null), "import root survives direct cleanup");
    check(direct_file.query_exists(null), "direct file remains");

    // Non-empty ancestor stops cleanup.
    File blocked_dir = root.get_child("keep").get_child("inner");
    check(blocked_dir.make_directory_with_parents(null), "non-empty branch created");
    File changing = blocked_dir.get_child("photo.jpg");
    File keep = blocked_dir.get_child("keep.txt");
    check(changing.create(FileCreateFlags.NONE, null) != null, "changing file created");
    check(keep.create(FileCreateFlags.NONE, null) != null, "keep file created");
    delete_empty_parent_directories(changing, root);
    check(blocked_dir.query_exists(null), "non-empty directory stops cleanup");
    check(root.get_child("keep").query_exists(null), "parent of non-empty directory remains");

    // Outside the import root: no cleanup at all.
    File outside_dir = tmp.get_child("outside");
    check(outside_dir.make_directory_with_parents(null), "outside directory created");
    File outside_file = outside_dir.get_child("photo.jpg");
    check(outside_file.create(FileCreateFlags.NONE, null) != null, "outside file created");
    delete_empty_parent_directories(outside_file, root);
    check(outside_dir.query_exists(null), "outside empty directory is not removed");

    check(ensure_file_extension("/tmp/backup", ".sbb") == "/tmp/backup.sbb",
        "backup filename receives .sbb extension");
    check(ensure_file_extension("/tmp/backup.sbb", ".sbb") == "/tmp/backup.sbb",
        "backup filename keeps an existing .sbb extension");
    check(ensure_file_extension("/tmp/backup.SBB", ".sbb") == "/tmp/backup.SBB",
        "backup extension check ignores case");
    check(ensure_file_extension("/tmp/backup.v1", ".sbb") == "/tmp/backup.v1.sbb",
        "backup filename with another dot still receives .sbb");
    check(ensure_file_extension("/tmp/backup", "sbb") == "/tmp/backup.sbb",
        "extension argument works without a leading dot");

    remove_tree(tmp);

    stdout.printf("\n%d checks, %d failures\n", checks, failures);
    return failures == 0 ? 0 : 1;
}
