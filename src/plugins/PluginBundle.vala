/* SPDX-License-Identifier: GPL-3.0-or-later
 * Copyright 2026
 *
 * Local plugin bundle metadata and safe archive extraction.  This file has no
 * GTK or network dependency so the manifest and path rules can be unit tested.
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

namespace Plugins {

private const int64 BUNDLE_MAX_BYTES = (int64) 2 * 1024 * 1024 * 1024;
private const int BUNDLE_MAX_FILES = 100000;

public class PluginBundleInfo : Object {
    public static void warm_up_types() {
        ensure_type(typeof(PluginBundleInfo));
    }

    public static void ensure_type(GLib.Type type) {
    }

    public string id { get; private set; }
    public string name { get; private set; }
    public string version { get; private set; }
    public string module_id { get; private set; }
    public string[] pluggable_ids { get; private set; }
    public string extension_point { get; private set; }
    public string license { get; private set; }
    public string? min_app_version { get; private set; }
    public string? arch { get; private set; }
    public string? runtime { get; private set; }

    public PluginBundleInfo(string id, string name, string version, string module_id,
        string[] pluggable_ids, string extension_point, string license,
        string? min_app_version, string? arch, string? runtime) {
        this.id = id;
        this.name = name;
        this.version = version;
        this.module_id = module_id;
        this.pluggable_ids = pluggable_ids;
        this.extension_point = extension_point;
        this.license = license;
        this.min_app_version = min_app_version;
        this.arch = arch;
        this.runtime = runtime;
    }

    public static PluginBundleInfo? parse_text(string text, out string? error) {
        error = null;
        try {
            Json.Parser parser = new Json.Parser();
            parser.load_from_data(text);
            Json.Node? root = parser.get_root();
            if (root == null || root.get_node_type() != Json.NodeType.OBJECT) {
                error = "bundle manifest is invalid";
                return null;
            }

            Json.Object obj = root.get_object();
            if (!obj.has_member("module_id")) {
                error = "bundle has no module_id";
                return null;
            }

            string module_id = obj.get_string_member("module_id");
            if (!is_safe_component(module_id)) {
                error = "bundle module id is unsafe";
                return null;
            }

            string id = obj.has_member("id") ? obj.get_string_member("id") : module_id;
            string name = obj.has_member("name") ? obj.get_string_member("name").strip() : "";
            if (name == "")
                name = module_id;
            string version = obj.has_member("version") ? obj.get_string_member("version") : "";

            string[] pluggable_ids = new string[0];
            if (obj.has_member("pluggable_ids")) {
                Json.Array ids = obj.get_array_member("pluggable_ids");
                for (uint i = 0; i < ids.get_length(); i++) {
                    Json.Node? node = ids.get_element(i);
                    if (node != null && node.get_node_type() == Json.NodeType.VALUE)
                        pluggable_ids += node.get_string();
                }
            }

            string? runtime = optional_nullable_string(obj, "runtime");
            if (runtime != null && !is_safe_component(runtime)) {
                error = "bundle runtime id is unsafe";
                return null;
            }

            return new PluginBundleInfo(id, name, version, module_id, pluggable_ids,
                optional_string(obj, "extension_point"),
                optional_string(obj, "license"),
                optional_nullable_string(obj, "min_app_version"),
                optional_nullable_string(obj, "arch"),
                runtime);
        } catch (Error err) {
            error = "unable to read bundle manifest: %s".printf(err.message);
            return null;
        }
    }

    private static string optional_string(Json.Object obj, string member) {
        if (!obj.has_member(member))
            return "";
        Json.Node? node = obj.get_member(member);
        if (node == null || node.get_node_type() != Json.NodeType.VALUE)
            return "";
        return node.get_string();
    }

    private static string? optional_nullable_string(Json.Object obj, string member) {
        if (!obj.has_member(member))
            return null;
        Json.Node? node = obj.get_member(member);
        if (node == null || node.get_node_type() != Json.NodeType.VALUE)
            return null;
        string value = node.get_string().strip();
        return (value == "") ? null : value;
    }

    public static bool is_safe_component(string value) {
        if (value == null || value == "" || value == "." || value == ".."
            || value.contains("..") || value.contains("/") || value.contains("\\"))
            return false;
        return true;
    }

    public static PluginBundleInfo? from_directory(File root, out string? error) {
        error = null;
        try {
            File manifest = root.get_child("manifest.json");
            if (!manifest.query_exists(null)) {
                error = "bundle has no manifest.json";
                return null;
            }

            string text;
            if (!FileUtils.get_contents(manifest.get_path(), out text)) {
                error = "unable to read bundle manifest";
                return null;
            }

            PluginBundleInfo? info = parse_text(text, out error);
            if (info == null)
                return null;

            if (!has_module(root)) {
                error = "bundle contains no plugin module";
                return null;
            }

            return info;
        } catch (Error err) {
            error = err.message;
            return null;
        }
    }

    private static bool has_module(File root) throws Error {
        FileEnumerator enumerator = root.enumerate_children("standard::name,standard::type",
            FileQueryInfoFlags.NOFOLLOW_SYMLINKS, null);
        FileInfo? info;
        while ((info = enumerator.next_file(null)) != null) {
            if (info.get_file_type() == FileType.REGULAR && info.get_name().has_suffix(".so"))
                return true;
        }
        return false;
    }
}

public class PluginArchive : Object {
    public static void warm_up_types() {
        ensure_type(typeof(PluginArchive));
        ensure_type(typeof(TreeStats));
    }

    public static void ensure_type(GLib.Type type) {
    }

    private class TreeStats {
        public int64 bytes = 0;
        public int files = 0;
    }

    private static bool run(string[] argv, out string stdout_text, out string stderr_text,
        out int status) {
        stdout_text = "";
        stderr_text = "";
        status = -1;
        try {
            return Process.spawn_sync(null, argv, null, SpawnFlags.SEARCH_PATH, null,
                out stdout_text, out stderr_text, out status);
        } catch (Error err) {
            stderr_text = err.message;
            return false;
        }
    }

    public static bool is_within_limits(int files, int64 bytes) {
        return files >= 0 && bytes >= 0 && files <= BUNDLE_MAX_FILES && bytes <= BUNDLE_MAX_BYTES;
    }

    public static bool is_safe_archive_path(string raw) {
        string path = raw;
        while (path.has_prefix("./"))
            path = path.substring(2);
        while (path.has_suffix("/"))
            path = path.substring(0, path.length - 1);
        if (path == "" || path == ".")
            return true;
        if (path.has_prefix("/") || path.contains("\\") || path.contains("\n"))
            return false;

        string[] components = path.split("/");
        foreach (string component in components) {
            if (component == "" || component == "." || component == "..")
                return false;
        }
        return true;
    }

    private static bool validate_names(string listing, out string? error) {
        error = null;
        string[] seen = new string[0];
        string[] lines = listing.split("\n");
        foreach (string raw in lines) {
            string entry = raw.strip();
            if (entry == "")
                continue;
            if (!is_safe_archive_path(entry)) {
                error = "unsafe path in archive: %s".printf(entry);
                return false;
            }

            string normalized = entry;
            while (normalized.has_prefix("./"))
                normalized = normalized.substring(2);
            while (normalized.has_suffix("/"))
                normalized = normalized.substring(0, normalized.length - 1);
            if (normalized == "" || normalized == ".")
                continue;
            foreach (string prior in seen) {
                if (prior == normalized) {
                    error = "duplicate path in archive: %s".printf(normalized);
                    return false;
                }
            }
            seen += normalized;
        }
        return true;
    }

    private static bool token_at(string line, int token_index, out string token) {
        token = "";
        int index = 0;
        for (int current = 0; current <= token_index; current++) {
            while (index < line.length && line[index].isspace())
                index++;
            int start = index;
            while (index < line.length && !line[index].isspace())
                index++;
            if (start == index)
                return false;
            if (current == token_index)
                token = line.substring(start, index - start);
        }

        return true;
    }

    private static bool parse_listing_size(string line, int token_index, out int64 size) {
        size = 0;
        string token;
        if (!token_at(line, token_index, out token) || token == "")
            return false;

        for (int i = 0; i < token.length; i++) {
            if (!token[i].isdigit())
                return false;
        }

        return int64.try_parse(token, out size) && size >= 0;
    }

    private static bool check_listed_entry(char type, int64 size, ref int files,
        ref int64 bytes, out string? error) {
        error = null;
        if (type != '-' && type != 'd') {
            error = "archive contains a link or special file";
            return false;
        }

        if (type == '-') {
            files++;
            if (size > int64.MAX - bytes)
                bytes = int64.MAX;
            else
                bytes += size;
        }

        if (!is_within_limits(files, bytes)) {
            if (files > BUNDLE_MAX_FILES)
                error = "archive contains too many files";
            else
                error = "archive expands to more than %s".printf(
                    GLib.format_size(BUNDLE_MAX_BYTES));
            return false;
        }

        return true;
    }

    // Parses the output of `tar -tvzf` before extraction, rejecting links or
    // special files and enforcing the expanded size/file limits up front.
    public static bool parse_tar_listing(string verbose, out int files, out int64 bytes,
        out string? error) {
        files = 0;
        bytes = 0;
        error = null;

        foreach (string raw in verbose.split("\n")) {
            string line = raw.strip();
            if (line == "")
                continue;

            int64 size;
            if (!parse_listing_size(line, 2, out size)) {
                error = "invalid archive listing";
                return false;
            }
            if (!check_listed_entry(line[0], size, ref files, ref bytes, out error))
                return false;
        }

        return true;
    }

    // Parses the output of `zipinfo -l` before extraction, rejecting links or
    // special files and enforcing the expanded size/file limits up front.
    public static bool parse_zip_listing(string verbose, out int files, out int64 bytes,
        out string? error) {
        files = 0;
        bytes = 0;
        error = null;

        foreach (string raw in verbose.split("\n")) {
            string line = raw.strip();
            if (line == "")
                continue;
            if (line.has_prefix("Archive:") || line.has_prefix("Zip file size:")
                || line.contains(" bytes uncompressed,"))
                continue;

            string kind;
            if (!token_at(line, 2, out kind) || kind != "unx") {
                error = "invalid archive listing";
                return false;
            }
            int64 size;
            if (!parse_listing_size(line, 3, out size)) {
                error = "invalid archive listing";
                return false;
            }
            if (!check_listed_entry(line[0], size, ref files, ref bytes, out error))
                return false;
        }

        return true;
    }

    private static bool archive_kind(File archive, out bool zip) throws Error {
        zip = false;
        FileInputStream input = archive.read(null);
        uint8[] magic = new uint8[4];
        ssize_t count = input.read(magic, null);
        input.close(null);
        if (count >= 2 && magic[0] == 0x1f && magic[1] == 0x8b)
            return true;
        if (count >= 2 && magic[0] == 'P' && magic[1] == 'K') {
            zip = true;
            return true;
        }
        return false;
    }

    public static bool extract(File archive, File destination, out string? error) {
        error = null;
        try {
            if (!destination.query_exists(null))
                destination.make_directory_with_parents(null);

            bool zip;
            if (!archive_kind(archive, out zip)) {
                error = "not a zip or gzip-compressed tar bundle";
                return false;
            }

            string stdout_text, stderr_text;
            int status;
            if (zip) {
                if (!run(new string[] { "zipinfo", "-1", archive.get_path() },
                    out stdout_text, out stderr_text, out status) || status != 0) {
                    error = "invalid zip archive: %s".printf(stderr_text.strip());
                    return false;
                }
                if (!validate_names(stdout_text, out error))
                    return false;

                if (!run(new string[] { "zipinfo", "-l", archive.get_path() },
                    out stdout_text, out stderr_text, out status) || status != 0) {
                    error = "invalid zip archive: %s".printf(stderr_text.strip());
                    return false;
                }
                int listed_files;
                int64 listed_bytes;
                if (!parse_zip_listing(stdout_text, out listed_files, out listed_bytes,
                    out error))
                    return false;

                if (!run(new string[] { "unzip", "-qq", "-o", archive.get_path(),
                    "-d", destination.get_path() }, out stdout_text, out stderr_text,
                    out status) || status != 0) {
                    error = "unable to extract archive: %s".printf(stderr_text.strip());
                    return false;
                }
            } else {
                if (!run(new string[] { "tar", "-tzf", archive.get_path() },
                    out stdout_text, out stderr_text, out status) || status != 0) {
                    error = "invalid archive: %s".printf(stderr_text.strip());
                    return false;
                }
                if (!validate_names(stdout_text, out error))
                    return false;

                if (!run(new string[] { "tar", "-tvzf", archive.get_path() },
                    out stdout_text, out stderr_text, out status) || status != 0) {
                    error = "invalid archive: %s".printf(stderr_text.strip());
                    return false;
                }
                int listed_files;
                int64 listed_bytes;
                if (!parse_tar_listing(stdout_text, out listed_files, out listed_bytes,
                    out error))
                    return false;

                if (!run(new string[] { "tar", "-xzf", archive.get_path(),
                    "-C", destination.get_path(), "--no-same-owner",
                    "--no-same-permissions" }, out stdout_text, out stderr_text,
                    out status) || status != 0) {
                    error = "unable to extract archive: %s".printf(stderr_text.strip());
                    return false;
                }
            }

            TreeStats stats = new TreeStats();
            if (!check_tree(destination, stats, out error))
                return false;
            if (!is_within_limits(stats.files, stats.bytes)) {
                if (stats.files > BUNDLE_MAX_FILES)
                    error = "archive contains too many files";
                else
                    error = "archive expands to more than %s".printf(
                        GLib.format_size(BUNDLE_MAX_BYTES));
                return false;
            }
            return true;
        } catch (Error err) {
            error = err.message;
            return false;
        }
    }

    private static bool check_tree(File directory, TreeStats stats, out string? error)
        throws Error {
        error = null;
        FileEnumerator enumerator = directory.enumerate_children(
            "standard::name,standard::type,standard::size,standard::is-symlink,unix::mode",
            FileQueryInfoFlags.NOFOLLOW_SYMLINKS, null);
        FileInfo? info;
        while ((info = enumerator.next_file(null)) != null) {
            if (info.get_is_symlink()) {
                error = "archive contains a symbolic link";
                return false;
            }
            File child = directory.get_child(info.get_name());
            FileType type = info.get_file_type();
            if (type == FileType.DIRECTORY) {
                if (!check_tree(child, stats, out error))
                    return false;
            } else if (type == FileType.REGULAR) {
                stats.files++;
                stats.bytes += info.get_size();
                if (!is_within_limits(stats.files, stats.bytes)) {
                    if (stats.files > BUNDLE_MAX_FILES)
                        error = "archive contains too many files";
                    else
                        error = "archive expands to more than %s".printf(
                            GLib.format_size(BUNDLE_MAX_BYTES));
                    return false;
                }
                uint mode = info.get_attribute_uint32("unix::mode");
                if ((mode & 06000) != 0) {
                    // Never preserve setuid/setgid bits from a bundle.
                    child.set_attribute_uint32("unix::mode", mode & 0777,
                        FileQueryInfoFlags.NOFOLLOW_SYMLINKS, null);
                }
            } else {
                error = "archive contains a special file";
                return false;
            }
        }
        return true;
    }

    public static File? find_root(File extraction, out string? error) {
        error = null;
        if (extraction.get_child("manifest.json").query_exists(null))
            return extraction;

        try {
            FileEnumerator enumerator = extraction.enumerate_children(
                "standard::name,standard::type", FileQueryInfoFlags.NOFOLLOW_SYMLINKS, null);
            FileInfo? info;
            File? single_directory = null;
            while ((info = enumerator.next_file(null)) != null) {
                string name = info.get_name();
                if (name == ".DS_Store" || name == "__MACOSX")
                    continue;
                if (info.get_file_type() == FileType.DIRECTORY && single_directory == null) {
                    single_directory = extraction.get_child(name);
                    continue;
                }
                error = "bundle must have manifest.json at its root or in one top-level folder";
                return null;
            }

            if (single_directory != null
                && single_directory.get_child("manifest.json").query_exists(null))
                return single_directory;

            error = "bundle has no manifest.json";
            return null;
        } catch (Error err) {
            error = err.message;
            return null;
        }
    }

    public static PluginBundleInfo? inspect(File archive, File destination,
        out File? root, out string? error) {
        root = null;
        error = null;
        if (!extract(archive, destination, out error))
            return null;

        root = find_root(destination, out error);
        if (root == null)
            return null;

        PluginBundleInfo? info = PluginBundleInfo.from_directory(root, out error);
        if (info == null)
            return null;

        return info;
    }
}

}
