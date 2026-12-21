/* SPDX-License-Identifier: GPL-3.0-or-later
 * Copyright 2026
 *
 * Pure-logic tests for the plugin store index.  No network, GTK or host state.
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

private void test_versions() {
    check(Plugins.StoreVersion.compare("1.0.0", "1.0.0") == 0, "version: equal");
    check(Plugins.StoreVersion.compare("1.2.0", "1.1.9") > 0, "version: minor newer");
    check(Plugins.StoreVersion.compare("v2.0", "1.99") > 0, "version: v prefix and length");
    check(Plugins.StoreVersion.compare("1.0.0-2", "1.0.0") == 0,
        "version: packaging revision ignored");
    check(Plugins.StoreVersion.compare("0.1", "0.1.0") == 0, "version: missing component");
}

private const string SAMPLE = """
{
  "schema": "shotbetter-plugin-store",
  "schema_version": 1,
  "plugins": [
    {
      "id": "org.example.plugin",
      "name": "Example",
      "summary": "Short",
      "description": "Long",
      "version": "1.2.3",
      "module_id": "org.example.plugin.module",
      "pluggable_ids": ["org.example.plugin.feature"],
      "extension_point": "Media Analysis",
      "license": "GPL-3.0-or-later",
      "min_app_version": "0.1",
      "variants": [
        {
          "name": "lean",
          "label": "Lean",
          "asset": "example-lean.tar.gz",
          "size": 42,
          "sha256": "abc",
          "system_requires": ["pkg:opencv4", "bin:tesseract"]
        },
        {
          "name": "full",
          "label": "Full",
          "asset": "example-full.tar.gz",
          "size": 84,
          "sha256": "def",
          "runtime": "ml-runtime-1"
        }
      ]
    }
  ],
  "runtimes": [
    {
      "id": "ml-runtime-1",
      "version": "1",
      "arch": "x86_64",
      "asset": "runtime.tar.gz",
      "size": 100,
      "sha256": "fed"
    }
  ]
}
""";

private void test_parse() {
    string? error = null;
    Plugins.StoreIndex? index = null;
    try {
        index = Plugins.StoreIndex.parse(SAMPLE, out error);
    } catch (Error err) {
        error = err.message;
    }

    check(error == null, "parse: no error");
    check(index != null, "parse: index returned");
    if (index == null)
        return;

    check(index.plugins.length == 1, "parse: one plugin");
    check(index.runtimes.length == 1, "parse: one runtime");

    Plugins.StorePlugin plugin = index.plugins[0];
    check(plugin.id == "org.example.plugin", "parse: plugin id");
    check(plugin.module_id == "org.example.plugin.module", "parse: module id");
    check(plugin.pluggable_ids.length == 1, "parse: pluggable ids");
    check(plugin.variants.length == 2, "parse: variants");

    Plugins.StoreVariant lean = plugin.get_variant("lean");
    check(lean != null, "parse: lean variant");
    if (lean != null) {
        check(lean.size == 42, "parse: variant size");
        check(lean.runtime == null, "parse: lean has no runtime");
        check(lean.system_requires.length == 2, "parse: lean requirements");
    }

    Plugins.StoreVariant full = plugin.get_variant("full");
    check(full != null, "parse: full variant");
    if (full != null)
        check(full.runtime == "ml-runtime-1", "parse: full runtime");

    Plugins.StoreRuntime? runtime = index.get_runtime("ml-runtime-1");
    check(runtime != null, "parse: runtime lookup");
    if (runtime != null)
        check(runtime.arch == "x86_64", "parse: runtime arch");
}

private void test_bad_schema() {
    string? error = null;
    Plugins.StoreIndex? index = null;
    try {
        index = Plugins.StoreIndex.parse("{ \"schema\": \"other\", \"schema_version\": 1 }",
            out error);
    } catch (Error err) {
        error = err.message;
    }

    check(index == null && error != null, "parse: unknown schema rejected");
}

private void test_bundle_manifest() {
    const string manifest = """
{
  "id": "org.example.local",
  "name": "Local Example",
  "version": "2.0",
  "module_id": "org.example.local.module",
  "pluggable_ids": ["org.example.local.feature"],
  "arch": "x86_64"
}
""";
    string? error = null;
    Plugins.PluginBundleInfo? info = Plugins.PluginBundleInfo.parse_text(manifest, out error);
    check(info != null && error == null, "bundle: manifest parses");
    if (info != null) {
        check(info.module_id == "org.example.local.module", "bundle: module id");
        check(info.name == "Local Example" && info.version == "2.0", "bundle: name and version");
        check(info.pluggable_ids.length == 1, "bundle: pluggable ids");
        check(info.arch == "x86_64", "bundle: arch");
    }

    check(Plugins.PluginBundleInfo.parse_text("{}", out error) == null
        && error != null, "bundle: missing module id rejected");
    check(Plugins.PluginBundleInfo.parse_text(
        "{ \"module_id\": \"../escape\" }", out error) == null
        && error != null, "bundle: unsafe module id rejected");
    check(Plugins.PluginBundleInfo.parse_text(
        "{ \"module_id\": \"ok\", \"runtime\": \"../escape\" }", out error) == null
        && error != null, "bundle: unsafe runtime id rejected");

    const string full_manifest = """
{
  "id": "org.example.full",
  "name": "Full Example",
  "version": "1.0",
  "module_id": "org.example.full.module",
  "pluggable_ids": ["org.example.full.feature"],
  "min_app_version": "0.2",
  "runtime": "ml-runtime-1",
  "arch": "x86_64"
}
""";
    Plugins.PluginBundleInfo? full =
        Plugins.PluginBundleInfo.parse_text(full_manifest, out error);
    check(full != null && error == null, "bundle: runtime manifest parses");
    if (full != null) {
        check(full.runtime == "ml-runtime-1", "bundle: runtime parsed");
        check(full.min_app_version == "0.2", "bundle: min_app_version parsed");
    }
    check(Plugins.PluginArchive.is_safe_archive_path("plugin/bin/helper"), "archive: normal path");
    check(Plugins.PluginArchive.is_safe_archive_path("./plugin/manifest.json"), "archive: dot prefix");
    check(!Plugins.PluginArchive.is_safe_archive_path("../evil"), "archive: parent path rejected");
    check(!Plugins.PluginArchive.is_safe_archive_path("/etc/passwd"), "archive: absolute path rejected");
    check(!Plugins.PluginArchive.is_safe_archive_path("plugin/../../evil"),
        "archive: nested parent rejected");
    check(!Plugins.PluginArchive.is_safe_archive_path("plugin\\evil"), "archive: backslash rejected");
}

private void test_urls() {
    check(Plugins.StoreUrl.is_secure("https://git.lakiweb.net/api/v1/repos/x/releases/latest"),
        "url: https accepted");
    check(Plugins.StoreUrl.is_secure("https://example.com/path?query=1"),
        "url: https with query accepted");
    check(Plugins.StoreUrl.is_secure("http://localhost/store.json"),
        "url: exact localhost accepted over http");
    check(Plugins.StoreUrl.is_secure("http://127.0.0.1:8080/store.json"),
        "url: exact 127.0.0.1 accepted over http");
    check(Plugins.StoreUrl.is_secure("http://[::1]:8080/store.json"),
        "url: exact ::1 accepted over http");

    check(!Plugins.StoreUrl.is_secure("http://localhost.attacker/store.json"),
        "url: localhost lookalike rejected");
    check(!Plugins.StoreUrl.is_secure("http://127.0.0.1.attacker/store.json"),
        "url: loopback lookalike rejected");
    check(!Plugins.StoreUrl.is_secure("http://[::1].attacker/store.json"),
        "url: ipv6 loopback lookalike rejected");
    check(!Plugins.StoreUrl.is_secure("http://example.com/store.json"),
        "url: plain http remote rejected");
    check(!Plugins.StoreUrl.is_secure("ftp://example.com/store.json"),
        "url: ftp rejected");
    check(!Plugins.StoreUrl.is_secure("file:///etc/passwd"),
        "url: file scheme rejected");
    check(!Plugins.StoreUrl.is_secure("https://user@example.com/store.json"),
        "url: userinfo rejected");
    check(!Plugins.StoreUrl.is_secure("https://user:pass@example.com/store.json"),
        "url: password rejected");
    check(!Plugins.StoreUrl.is_secure("http://localhost@attacker/store.json"),
        "url: userinfo displacement rejected");
    check(!Plugins.StoreUrl.is_secure("https://example.com/store.json#fragment"),
        "url: fragment rejected");
    check(!Plugins.StoreUrl.is_secure("https://example.com:99999/store.json"),
        "url: invalid port rejected");
    check(!Plugins.StoreUrl.is_secure("https:///store.json"),
        "url: missing host rejected");
    check(!Plugins.StoreUrl.is_secure(" https://example.com/store.json"),
        "url: leading whitespace rejected");
}

private bool run_command(string[] argv, out string stderr_text) {
    string stdout_text;
    int status;
    stderr_text = "";
    try {
        return Process.spawn_sync(null, argv, null, SpawnFlags.SEARCH_PATH, null,
            out stdout_text, out stderr_text, out status) && status == 0;
    } catch (Error err) {
        stderr_text = err.message;
        return false;
    }
}

private bool make_dir(string path) {
    return DirUtils.create(path, 0700) == 0;
}

private bool write_file(string path, string contents) {
    try {
        FileUtils.set_contents(path, contents);
        return true;
    } catch (Error err) {
        return false;
    }
}

private void remove_test_tree(File file) {
    try {
        FileType type = file.query_file_type(FileQueryInfoFlags.NOFOLLOW_SYMLINKS, null);
        if (type == FileType.DIRECTORY) {
            FileEnumerator entries = file.enumerate_children(
                "standard::name,standard::type", FileQueryInfoFlags.NOFOLLOW_SYMLINKS, null);
            FileInfo? info;
            while ((info = entries.next_file(null)) != null)
                remove_test_tree(file.get_child(info.get_name()));
        }
        file.delete(null);
    } catch (Error err) {
        // Best effort cleanup.
    }
}

private void test_archive_extraction() {
    string tmp = "";
    try {
        tmp = DirUtils.make_tmp("shotbetter-plugin-store-test-XXXXXX");
    } catch (Error err) {
        check(false, "archive: temporary directory created");
        return;
    }

    string bundle = Path.build_filename(tmp, "bundle");
    check(make_dir(bundle) && write_file(Path.build_filename(bundle, "manifest.json"),
        "{\"module_id\":\"org.example\"}"), "archive: fixture bundle created");
    string archive = Path.build_filename(tmp, "bundle.tar.gz");
    string err = "";
    check(run_command(new string[] { "tar", "-czf", archive, "-C", bundle, "." }, out err),
        "archive: tar fixture created");
    string out_dir = Path.build_filename(tmp, "out");
    string? error = null;
    bool ok = Plugins.PluginArchive.extract(File.new_for_path(archive),
        File.new_for_path(out_dir), out error);
    check(ok && error == null, "archive: valid tar bundle extracts");
    check(File.new_for_path(Path.build_filename(out_dir, "manifest.json")).query_exists(null),
        "archive: extracted manifest exists");

    string linked = Path.build_filename(tmp, "linked");
    check(make_dir(linked) && write_file(Path.build_filename(linked, "target.txt"), "x"),
        "archive: symlink fixture files created");
    bool link_created = false;
    try {
        link_created = File.new_for_path(Path.build_filename(linked, "link.txt"))
            .make_symbolic_link("target.txt", null);
    } catch (Error e) {
        link_created = false;
    }
    check(link_created, "archive: symlink fixture created");
    string link_archive = Path.build_filename(tmp, "link.tar.gz");
    check(run_command(new string[] { "tar", "-czf", link_archive, "-C", linked, "." }, out err),
        "archive: symlink tar created");
    error = null;
    ok = Plugins.PluginArchive.extract(File.new_for_path(link_archive),
        File.new_for_path(Path.build_filename(tmp, "link-out")), out error);
    check(!ok && error != null && error.contains("link or special"),
        "archive: tar symlink rejected");

    string dup = Path.build_filename(tmp, "dup");
    check(make_dir(dup) && write_file(Path.build_filename(dup, "a.txt"), "a")
        && write_file(Path.build_filename(dup, "b.txt"), "b"), "archive: duplicate fixture created");
    string dup_archive = Path.build_filename(tmp, "dup.tar.gz");
    check(run_command(new string[] { "tar", "-czf", dup_archive,
        "--transform", "s,^[ab]\\.txt$,same.txt,", "-C", dup, "a.txt", "b.txt" }, out err),
        "archive: duplicate tar created");
    error = null;
    ok = Plugins.PluginArchive.extract(File.new_for_path(dup_archive),
        File.new_for_path(Path.build_filename(tmp, "dup-out")), out error);
    check(!ok && error != null && error.contains("duplicate"),
        "archive: duplicate path rejected");

    string evil_archive = Path.build_filename(tmp, "evil.tar.gz");
    check(run_command(new string[] { "tar", "-czf", evil_archive,
        "--transform", "s,^a\\.txt$,../evil.txt,", "-C", dup, "a.txt" }, out err),
        "archive: unsafe path tar created");
    error = null;
    ok = Plugins.PluginArchive.extract(File.new_for_path(evil_archive),
        File.new_for_path(Path.build_filename(tmp, "evil-out")), out error);
    check(!ok && error != null && error.contains("unsafe path"),
        "archive: parent traversal path rejected");

    check(Plugins.PluginArchive.is_within_limits(100000, (int64) 2 * 1024 * 1024 * 1024),
        "archive: file and byte limits inclusive at boundary");
    check(!Plugins.PluginArchive.is_within_limits(100001, 1),
        "archive: file count limit enforced");
    check(!Plugins.PluginArchive.is_within_limits(1, (int64) 2 * 1024 * 1024 * 1024 + 1),
        "archive: expanded byte limit enforced");

    int listed_files = 0;
    int64 listed_bytes = 0;
    string? list_error = null;
    check(Plugins.PluginArchive.parse_tar_listing(
        "-rw-r--r-- user/group 10 2026-12-21 12:00 a.txt\n"
        + "drwxr-xr-x user/group 0 2026-12-21 12:00 dir/\n",
        out listed_files, out listed_bytes, out list_error)
        && listed_files == 1 && listed_bytes == 10,
        "archive: tar listing sums regular file sizes");
    check(!Plugins.PluginArchive.parse_tar_listing(
        "-rw-r--r-- user/group 2147483649 2026-12-21 12:00 big.bin\n",
        out listed_files, out listed_bytes, out list_error) && list_error != null,
        "archive: tar listing rejects oversized expanded size before extraction");
    check(Plugins.PluginArchive.parse_zip_listing(
        "Archive:  test.zip\nZip file size: 100 bytes, number of entries: 1\n"
        + "-rw-r--r--  3.0 unx       12 tx       8 defN 26-Dec-21 12:00 a.txt\n"
        + "1 file, 12 bytes uncompressed, 8 bytes compressed: 33.3%\n",
        out listed_files, out listed_bytes, out list_error)
        && listed_files == 1 && listed_bytes == 12,
        "archive: zip listing sums regular file sizes");
    check(!Plugins.PluginArchive.parse_zip_listing(
        "Archive:  test.zip\n"
        + "-rw-r--r--  3.0 unx 2147483649 tx 8 defN 26-Dec-21 12:00 big.bin\n",
        out listed_files, out listed_bytes, out list_error) && list_error != null,
        "archive: zip listing rejects oversized expanded size before extraction");
    check(!Plugins.PluginArchive.parse_zip_listing(
        "Archive:  test.zip\n"
        + "lrwxrwxrwx  3.0 unx        3 tx        3 stor 26-Dec-21 12:00 link\n",
        out listed_files, out listed_bytes, out list_error) && list_error != null,
        "archive: zip listing rejects links before extraction");

    remove_test_tree(File.new_for_path(tmp));
}

private int main(string[] args) {
    test_versions();
    test_parse();
    test_bad_schema();
    test_bundle_manifest();
    test_urls();
    test_archive_extraction();

    stdout.printf("\n%d checks, %d failures\n", checks, failures);

    return failures == 0 ? 0 : 1;
}
