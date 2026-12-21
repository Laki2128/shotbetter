/* SPDX-License-Identifier: GPL-3.0-or-later
 * Copyright 2026
 *
 * Host-side plugin store: fetch a release index, download and verify plugin
 * bundles, and install them into the user plugin directory.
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

private const string STORE_DEFAULT_URL =
    "https://git.lakiweb.net/api/v1/repos/laki/shotbetter-plugins/releases/latest";
private const string STORE_INDEX_ASSET = "store.json";
private const int STORE_MAX_INDEX_BYTES = 4 * 1024 * 1024;
private const int STORE_MAX_ASSET_BYTES = 1024 * 1024 * 1024;
// Downloads fill most of the bar; installation and extraction are shown as
// an indeterminate pulse because their duration is not known in advance.
private const double DOWNLOAD_PROGRESS_SHARE = 0.9;

public class StoreClient : Object {
    public signal void index_ready(StoreIndex? index, string? error);
    public signal void progress(double fraction, string message);
    public signal void install_finished(StorePlugin plugin, bool success, string message);
    public signal void remove_finished(PluginBundleInfo plugin, bool success, string message);
    public signal void inspect_finished(PluginBundleInfo? info, string? error);
    public signal void local_install_finished(PluginBundleInfo? info, bool success, string message);

    private string endpoint;
    private Gee.HashMap<string, string> asset_urls;
    private string? base_directory = null;
    private Mutex progress_mutex = Mutex();
    private bool progress_scheduled = false;
    private double pending_progress_fraction = 0.0;
    private string pending_progress_message = "";

    public StoreClient() {
        string? override = Environment.get_variable("SHOTBETTER_PLUGIN_STORE_URL");
        endpoint = (!is_string_empty(override)) ? override : STORE_DEFAULT_URL;
        asset_urls = new Gee.HashMap<string, string>();
    }

    public void fetch_index() {
        new Thread<void*>("shotbetter plugin store index", () => {
            StoreIndex? index = null;
            string? error = null;
            try {
                index = fetch_index_sync(out error);
            } catch (Error err) {
                error = err.message;
            }

            loaded_index = index;
            Idle.add(() => {
                index_ready(index, error);
                return false;
            });

            return null;
        });
    }

    private StoreIndex? fetch_index_sync(out string? error) throws Error {
        error = null;
        asset_urls.clear();

        string release_text = download_text(endpoint, STORE_MAX_INDEX_BYTES);
        string index_text = release_text;
        string? base_url = null;

        try {
            Json.Parser parser = new Json.Parser();
            parser.load_from_data(release_text);
            Json.Node? root = parser.get_root();
            if (root != null && root.get_node_type() == Json.NodeType.OBJECT) {
                Json.Object obj = root.get_object();
                if (obj.has_member("assets")) {
                    Json.Array assets = obj.get_array_member("assets");
                    string? index_url = null;
                    for (uint i = 0; i < assets.get_length(); i++) {
                        Json.Node? node = assets.get_element(i);
                        if (node == null || node.get_node_type() != Json.NodeType.OBJECT)
                            continue;

                        Json.Object asset = node.get_object();
                        if (!asset.has_member("name") || !asset.has_member("browser_download_url"))
                            continue;

                        string name = asset.get_string_member("name");
                        string url = asset.get_string_member("browser_download_url");
                        asset_urls.set(name, url);
                        if (name == STORE_INDEX_ASSET) {
                            index_url = url;
                            base_url = url;
                        }
                    }

                    if (index_url != null)
                        index_text = download_text(index_url, STORE_MAX_INDEX_BYTES);
                }
            }
        } catch (Error err) {
            // Not a release API response.  Treat the URL as a direct index.
            base_url = endpoint;
        }

        if (base_url == null)
            base_url = endpoint;
        if (!asset_urls.has_key(STORE_INDEX_ASSET))
            asset_urls.set(STORE_INDEX_ASSET, base_url);

        // For a direct index URL, resolve asset names against its directory.
        int slash = base_url.last_index_of("/");
        string directory = (slash > 0) ? base_url.substring(0, slash + 1) : base_url;
        base_directory = directory;
        foreach (string name in asset_urls.keys) {
            string url = asset_urls.get(name);
            if (!url.contains("://"))
                asset_urls.set(name, directory + url);
        }

        return StoreIndex.parse(index_text, out error);
    }

    private static void require_secure_url(string url) throws Error {
        if (StoreUrl.is_secure(url))
            return;

        throw new IOError.FAILED("refusing insecure plugin store URL: %s".printf(url));
    }

    private InputStream open_url(Soup.Session session, string url,
        out Soup.Message message) throws Error {
        string current = url;

        for (int redirects = 0; redirects < 6; redirects++) {
            require_secure_url(current);
            message = new Soup.Message("GET", current);
            InputStream input = session.send(message, null);
            Soup.Status status = message.get_status();

            if (status == Soup.Status.MOVED_PERMANENTLY || status == Soup.Status.FOUND
                || status == Soup.Status.MOVED_TEMPORARILY
                || status == Soup.Status.SEE_OTHER
                || status == Soup.Status.TEMPORARY_REDIRECT
                || status == Soup.Status.PERMANENT_REDIRECT) {
                string? location = message.get_response_headers().get_one("Location");
                if (location == null)
                    throw new IOError.FAILED("HTTP %u without a Location header".printf(
                        (uint) status));

                try {
                    current = Uri.resolve_relative(current, location, UriFlags.NONE);
                } catch (Error err) {
                    throw new IOError.FAILED("invalid redirect: %s".printf(err.message));
                }
                continue;
            }

            if (status != Soup.Status.OK)
                throw new IOError.FAILED("HTTP %u for %s".printf((uint) status, current));

            return input;
        }

        throw new IOError.FAILED("too many redirects for %s".printf(url));
    }

    private string download_text(string url, int limit) throws Error {
        Soup.Session session = new Soup.Session();
        session.set_timeout(30);
        session.set_user_agent("Shotbetter/" + _VERSION);

        Soup.Message message;
        InputStream input = open_url(session, url, out message);

        DataInputStream data = new DataInputStream(input);
        size_t length = 0;
        string? line;
        StringBuilder builder = new StringBuilder();
        while ((line = data.read_line_utf8(null)) != null) {
            length += line.length;
            if (length > limit)
                throw new IOError.FAILED("store index is too large");

            builder.append(line);
            builder.append_c('\n');
        }

        return builder.str;
    }

    private string? asset_url(string name) {
        if (asset_urls.has_key(name))
            return asset_urls.get(name);

        // A direct store.json URL has no asset map; resolve names beside it.
        if (base_directory != null)
            return base_directory + name;

        return null;
    }

    public void inspect_local(File archive) {
        new Thread<void*>("shotbetter plugin inspect", () => {
            PluginBundleInfo? info = null;
            string? error = null;
            File cache = File.new_for_path(Environment.get_user_cache_dir())
                .get_child("shotbetter").get_child("plugin-store");
            File temporary = cache.get_child("inspect-" + get_monotonic_time().to_string());
            try {
                cache.make_directory_with_parents(null);
                remove_tree(temporary);
                temporary.make_directory_with_parents(null);
                File? root;
                info = PluginArchive.inspect(archive, temporary, out root, out error);
            } catch (Error err) {
                error = err.message;
            } finally {
                remove_tree(temporary);
            }

            PluginBundleInfo? result = info;
            string? result_error = error;
            Idle.add(() => {
                inspect_finished(result, result_error);
                return false;
            });

            return null;
        });
    }

    public void install_local(File archive) {
        new Thread<void*>("shotbetter plugin local install", () => {
            PluginBundleInfo? info = null;
            bool success = false;
            string message = "";
            try {
                info = install_local_sync(archive);
                success = true;
                message = _("Installed %s").printf(info.name);
            } catch (Error err) {
                message = err.message;
            }

            PluginBundleInfo? result = info;
            bool result_success = success;
            string result_message = message;
            Idle.add(() => {
                local_install_finished(result, result_success, result_message);
                return false;
            });

            return null;
        });
    }

    private PluginBundleInfo install_local_sync(File archive) throws Error {
        File store_dir = AppDirs.get_user_plugins_dir();
        if (!store_dir.query_exists(null))
            store_dir.make_directory_with_parents(null);

        File staging = store_dir.get_child(".staging-local-" +
            get_monotonic_time().to_string());
        remove_tree(staging);
        staging.make_directory_with_parents(null);
        try {
            File? root;
            string? error;
            PluginBundleInfo? info = PluginArchive.inspect(archive, staging, out root, out error);
            if (info == null || root == null)
                throw new IOError.FAILED(error ?? "unable to inspect plugin bundle");

            if (info.arch != null && info.arch != current_arch())
                throw new IOError.FAILED(_("This bundle is for %s, but this computer is %s.")
                    .printf(info.arch, current_arch()));
            if (info.min_app_version != null
                && StoreVersion.compare(info.min_app_version, _VERSION) > 0)
                throw new IOError.FAILED(_("This bundle requires Shotbetter %s.")
                    .printf(info.min_app_version.dup()));
            if (info.runtime != null) {
                File marker = store_dir.get_child(".runtime").get_child(info.runtime)
                    .get_child(".installed");
                if (!marker.query_exists(null))
                    throw new IOError.FAILED(_("This bundle needs the shared runtime %s. "
                        + "Load the plugin from the Internet to install its runtime, or "
                        + "download a complete bundle.").printf(info.runtime.dup()));
            }

            report_progress(-1.0, _("Installing %s...").printf(info.name));
            commit(root, store_dir.get_child(info.module_id));
            return info;
        } finally {
            remove_tree(staging);
        }
    }

    public PluginBundleInfo[] list_installed() {
        PluginBundleInfo[] result = new PluginBundleInfo[0];
        File directory = AppDirs.get_user_plugins_dir();
        if (!directory.query_exists(null))
            return result;

        try {
            FileEnumerator entries = directory.enumerate_children(
                "standard::name,standard::type", FileQueryInfoFlags.NOFOLLOW_SYMLINKS, null);
            FileInfo? entry;
            while ((entry = entries.next_file(null)) != null) {
                if (entry.get_file_type() != FileType.DIRECTORY || entry.get_name().has_prefix("."))
                    continue;
                File plugin_dir = directory.get_child(entry.get_name());
                string? error;
                PluginBundleInfo? info = PluginBundleInfo.from_directory(plugin_dir, out error);
                if (info != null && info.module_id == entry.get_name())
                    result += info;
            }
        } catch (Error err) {
            // An unreadable plugin directory is simply not listed.
        }
        return result;
    }

    public static string current_arch() {
        string stdout_text, stderr_text;
        int status;
        string[] argv = { "uname", "-m" };
        try {
            Process.spawn_sync(null, argv, null, SpawnFlags.SEARCH_PATH, null,
                out stdout_text, out stderr_text, out status);
            if (status == 0 && stdout_text.strip() != "")
                return stdout_text.strip();
        } catch (Error err) {
            // Fall back to x86_64 below.
        }
        return "x86_64";
    }

    public void install(StorePlugin plugin, StoreVariant variant) {
        new Thread<void*>("shotbetter plugin install", () => {
            bool success = false;
            string message = "";
            try {
                install_sync(plugin, variant);
                success = true;
                message = _("Installed %s").printf(plugin.name);
            } catch (Error err) {
                message = err.message;
            }

            Idle.add(() => {
                install_finished(plugin, success, message);
                return false;
            });

            return null;
        });
    }

    private static bool is_safe_component(string value) {
        if (is_string_empty(value) || value == "." || value == ".." || value.contains(".."))
            return false;

        return !value.contains("/") && !value.contains("\\");
    }

    private void install_sync(StorePlugin plugin, StoreVariant variant) throws Error {
        if (!is_safe_component(plugin.module_id))
            throw new IOError.FAILED("invalid module id in the store");

        File store_dir = AppDirs.get_user_plugins_dir();
        if (!store_dir.query_exists(null))
            store_dir.make_directory_with_parents(null);

        StoreRuntime? runtime = null;
        bool needs_runtime = false;
        if (variant.runtime != null) {
            runtime = current_index().get_runtime(variant.runtime);
            if (runtime == null)
                throw new IOError.NOT_FOUND("runtime %s is not listed in the store".printf(
                    variant.runtime));

            needs_runtime = !runtime_installed(runtime, store_dir);
        }

        // Spread the progress over everything that will be downloaded so the
        // bar does not restart from zero when the runtime asset finishes.
        double runtime_span = 0.0;
        double plugin_base = 0.0;
        double plugin_span = DOWNLOAD_PROGRESS_SHARE;
        if (needs_runtime && runtime != null) {
            int64 runtime_size = (runtime.size > 0) ? runtime.size : 0;
            int64 plugin_size = (variant.size > 0) ? variant.size : 0;
            if (runtime_size > 0 && plugin_size > 0) {
                runtime_span = DOWNLOAD_PROGRESS_SHARE
                    * (double) runtime_size / (double) (runtime_size + plugin_size);
            } else {
                runtime_span = DOWNLOAD_PROGRESS_SHARE / 2.0;
            }
            plugin_base = runtime_span;
            plugin_span = DOWNLOAD_PROGRESS_SHARE - runtime_span;
        }

        if (needs_runtime && runtime != null)
            ensure_runtime(runtime, store_dir, 0.0, runtime_span);

        File downloaded = download_asset(variant.asset, variant.sha256, variant.size,
            plugin_base, plugin_span, plugin.name);
        report_progress(-1.0, _("Installing %s...").printf(plugin.name));
        File staging = store_dir.get_child(".staging-" + plugin.module_id + "-" +
            get_monotonic_time().to_string());
        remove_tree(staging);
        staging.make_directory_with_parents(null);

        try {
            extract(downloaded, staging);
            verify_bundle(staging, plugin);
            commit(staging, store_dir.get_child(plugin.module_id));
        } finally {
            remove_tree(staging);
            try {
                downloaded.delete(null);
            } catch (Error err) {
                // The cache can be cleaned later.
            }
        }

    }

    private StoreIndex? loaded_index = null;

    private StoreIndex current_index() throws Error {
        if (loaded_index == null)
            throw new IOError.FAILED("store index is not loaded");

        return loaded_index;
    }

    public void set_index(StoreIndex index) {
        loaded_index = index;
    }

    private void report_progress(double fraction, string message) {
        // A negative fraction asks the dialog to show an activity pulse.  A
        // download reads 128 KB chunks; coalesce them so at most one GTK idle
        // callback is queued until the latest progress is delivered.
        double value = (fraction > 1.0) ? 1.0 : fraction;

        lock (progress_mutex) {
            pending_progress_fraction = value;
            pending_progress_message = message;
            if (progress_scheduled)
                return;
            progress_scheduled = true;
        }

        Idle.add(() => {
            double delivered_fraction;
            string delivered_message;
            lock (progress_mutex) {
                delivered_fraction = pending_progress_fraction;
                delivered_message = pending_progress_message;
                progress_scheduled = false;
            }
            progress(delivered_fraction, delivered_message);
            return false;
        });
    }

    private static File runtime_marker(StoreRuntime runtime, File store_dir) {
        return store_dir.get_child(".runtime").get_child(runtime.id).get_child(".installed");
    }

    private static bool runtime_installed(StoreRuntime runtime, File store_dir) {
        return runtime_marker(runtime, store_dir).query_exists(null);
    }

    private void ensure_runtime(StoreRuntime runtime, File store_dir,
        double progress_base, double progress_span) throws Error {
        if (!is_safe_component(runtime.id))
            throw new IOError.FAILED("invalid runtime id in the store");

        if (runtime_installed(runtime, store_dir))
            return;

        File runtime_dir = store_dir.get_child(".runtime").get_child(runtime.id);
        File marker = runtime_marker(runtime, store_dir);

        File downloaded = download_asset(runtime.asset, runtime.sha256, runtime.size,
            progress_base, progress_span, _("runtime %s").printf(runtime.id));
        report_progress(-1.0, _("Installing runtime %s...").printf(runtime.id));
        File staging = store_dir.get_child(".runtime-staging-" + runtime.id);
        remove_tree(staging);
        staging.make_directory_with_parents(null);

        try {
            extract(downloaded, staging);
            if (!staging.query_exists(null))
                throw new IOError.FAILED("runtime bundle was empty");

            remove_tree(runtime_dir);
            runtime_dir.get_parent().make_directory_with_parents(null);
            if (!staging.move(runtime_dir, FileCopyFlags.NONE, null))
                throw new IOError.FAILED("unable to install runtime %s".printf(runtime.id));
            FileUtils.set_contents(marker.get_path(), runtime.version);
        } finally {
            remove_tree(staging);
            try {
                downloaded.delete(null);
            } catch (Error err) {
                // Ignore.
            }
        }
    }

    private static string download_message(string label, int64 done, int64 total) {
        if (total <= 0)
            return _("Downloading %s: %s").printf(label, GLib.format_size((uint64) done));

        return _("Downloading %s: %s / %s").printf(label,
            GLib.format_size((uint64) done), GLib.format_size((uint64) total));
    }

    private File download_asset(string name, string sha256, int64 expected_size,
        double progress_base, double progress_span, string progress_label) throws Error {
        if (!is_safe_component(name))
            throw new IOError.FAILED("invalid asset name in the store");

        string? url = asset_url(name);
        if (url == null)
            throw new IOError.NOT_FOUND("asset %s is not in the release".printf(name));
        require_secure_url(url);

        File cache = File.new_for_path(Environment.get_user_cache_dir())
            .get_child("shotbetter").get_child("plugin-store");
        if (!cache.query_exists(null))
            cache.make_directory_with_parents(null);
        File target = cache.get_child(name);

        Soup.Session session = new Soup.Session();
        session.set_timeout(120);
        session.set_user_agent("Shotbetter/" + _VERSION);

        Soup.Message message;
        InputStream input = open_url(session, url, out message);

        int64 total = message.get_response_headers().get_content_length();
        if (total <= 0 || total > STORE_MAX_ASSET_BYTES)
            total = expected_size;
        if (total > STORE_MAX_ASSET_BYTES)
            throw new IOError.FAILED("download is too large");

        FileOutputStream output = target.replace(null, false, FileCreateFlags.NONE);
        uint8[] buffer = new uint8[128 * 1024];
        int64 done = 0;
        try {
            ssize_t count;
            while ((count = input.read(buffer, null)) > 0) {
                if (count > STORE_MAX_ASSET_BYTES - done)
                    throw new IOError.FAILED("download is too large");
                output.write(buffer[0:(size_t) count], null);
                done += count;
                if (total > 0) {
                    double fraction = progress_base + progress_span
                        * ((double) done / (double) total);
                    report_progress(fraction, download_message(progress_label, done, total));
                }
            }
        } finally {
            try {
                output.close(null);
            } catch (Error err) {
                warning("Unable to close %s: %s", target.get_path(), err.message);
            }
        }

        if (total > 0)
            report_progress(progress_base + progress_span,
                download_message(progress_label, done, total));

        string actual = sha256_file(target);
        if (actual.down() != sha256.down())
            throw new IOError.FAILED("checksum mismatch for %s".printf(name));

        return target;
    }

    private static string sha256_file(File file) throws Error {
        FileInputStream input = file.read(null);
        Checksum checksum = new Checksum(ChecksumType.SHA256);
        uint8[] buffer = new uint8[128 * 1024];
        ssize_t count;
        while ((count = input.read(buffer, null)) > 0)
            checksum.update(buffer, (size_t) count);

        return checksum.get_string();
    }

    private void extract(File archive, File destination) throws Error {
        // Online bundles go through the same validation and extraction rules
        // as local bundles: archive type check, safe unique paths, no links or
        // special files, and expanded size/file-count limits.
        string? error = null;
        if (!PluginArchive.extract(archive, destination, out error)) {
            remove_tree(destination);
            throw new IOError.FAILED(error ?? "unable to extract archive");
        }
    }

    private void verify_bundle(File staging, StorePlugin plugin) throws Error {
        File manifest = staging.get_child("manifest.json");
        if (!manifest.query_exists(null))
            throw new IOError.FAILED("bundle has no manifest.json");

        string text;
        if (!FileUtils.get_contents(manifest.get_path(), out text))
            throw new IOError.FAILED("unable to read bundle manifest");

        Json.Parser parser = new Json.Parser();
        parser.load_from_data(text);
        Json.Node? root = parser.get_root();
        if (root == null || root.get_node_type() != Json.NodeType.OBJECT)
            throw new IOError.FAILED("bundle manifest is invalid");

        Json.Object obj = root.get_object();
        if (!obj.has_member("module_id")
            || obj.get_string_member("module_id") != plugin.module_id) {
            throw new IOError.FAILED("bundle module id does not match the store");
        }

        File module = staging.get_child(plugin.module_id + ".so");
        if (!module.query_exists(null)) {
            // Bundles may use the pluggable module file name instead.
            bool found = false;
            try {
                FileEnumerator enumerator = staging.enumerate_children(
                    "standard::name", FileQueryInfoFlags.NONE, null);
                FileInfo? info;
                while ((info = enumerator.next_file(null)) != null) {
                    if (info.get_name().has_suffix(".so")) {
                        found = true;
                        break;
                    }
                }
            } catch (Error err) {
                // Verified below.
            }

            if (!found)
                throw new IOError.FAILED("bundle contains no plugin module");
        }
    }

    private void commit(File staging, File target) throws Error {
        File backup = target.get_parent().get_child(".backup-" + target.get_basename());
        remove_tree(backup);

        if (target.query_exists(null)) {
            if (!target.move(backup, FileCopyFlags.NONE, null))
                throw new IOError.FAILED("unable to replace %s".printf(target.get_basename()));
        }

        try {
            if (!staging.move(target, FileCopyFlags.NONE, null))
                throw new IOError.FAILED("unable to install %s".printf(target.get_basename()));
        } catch (Error err) {
            if (backup.query_exists(null))
                backup.move(target, FileCopyFlags.NONE, null);
            throw err;
        }

        remove_tree(backup);
    }

    public void remove(PluginBundleInfo plugin) {
        new Thread<void*>("shotbetter plugin remove", () => {
            bool success = false;
            string message = "";
            try {
                if (!PluginBundleInfo.is_safe_component(plugin.module_id))
                    throw new IOError.FAILED("invalid module id");

                File target = AppDirs.get_user_plugins_dir().get_child(plugin.module_id);
                remove_tree(target);
                success = true;
                message = _("Removed %s").printf(plugin.name);
            } catch (Error err) {
                message = err.message;
            }

            Idle.add(() => {
                remove_finished(plugin, success, message);
                return false;
            });

            return null;
        });
    }

    public static string? installed_version(string module_id) {
        File manifest = AppDirs.get_user_plugins_dir().get_child(module_id)
            .get_child("manifest.json");
        if (!manifest.query_exists(null))
            return null;

        try {
            string text;
            if (!FileUtils.get_contents(manifest.get_path(), out text))
                return null;

            Json.Parser parser = new Json.Parser();
            parser.load_from_data(text);
            Json.Node? root = parser.get_root();
            if (root == null || root.get_node_type() != Json.NodeType.OBJECT)
                return null;

            Json.Object obj = root.get_object();

            return obj.has_member("version") ? obj.get_string_member("version") : null;
        } catch (Error err) {
            return null;
        }
    }

    public static bool is_installed(string module_id) {
        return AppDirs.get_user_plugins_dir().get_child(module_id).query_exists(null);
    }

    public static void remove_tree(File file) {
        if (!file.query_exists(null))
            return;

        try {
            FileType type = file.query_file_type(FileQueryInfoFlags.NOFOLLOW_SYMLINKS, null);
            if (type == FileType.DIRECTORY) {
                FileEnumerator enumerator = file.enumerate_children(
                    "standard::name,standard::type", FileQueryInfoFlags.NOFOLLOW_SYMLINKS, null);
                FileInfo? info;
                while ((info = enumerator.next_file(null)) != null) {
                    remove_tree(file.get_child(info.get_name()));
                }
            }
            file.delete(null);
        } catch (Error err) {
            warning("Unable to remove %s: %s", file.get_path(), err.message);
        }
    }
}

}
