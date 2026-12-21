/* SPDX-License-Identifier: GPL-3.0-or-later
 * Copyright 2026
 *
 * Plugin store index model and parser.  Kept free of GTK, libsoup and host
 * state so it can be covered by the pure-logic tests.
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

internal const string STORE_SCHEMA = "shotbetter-plugin-store";
internal const int STORE_SCHEMA_VERSION = 1;


public class StoreVariant : Object {
    public string name { get; private set; }
    public string label { get; private set; }
    public string asset { get; private set; }
    public int64 size { get; private set; }
    public string sha256 { get; private set; }
    public string? runtime { get; private set; }
    public string[] system_requires { get; private set; }

    public StoreVariant(string name, string label, string asset, int64 size, string sha256,
        string? runtime, string[] system_requires) {
        this.name = name;
        this.label = label;
        this.asset = asset;
        this.size = size;
        this.sha256 = sha256;
        this.runtime = runtime;
        this.system_requires = system_requires;
    }

    public bool requires_system_libraries() {
        return system_requires.length > 0;
    }

    public string requirement_text() {
        StringBuilder builder = new StringBuilder();
        foreach (string requirement in system_requires) {
            if (builder.len > 0)
                builder.append(", ");
            builder.append(requirement);
        }

        return builder.str;
    }
}

public class StorePlugin : Object {
    public string id { get; private set; }
    public string name { get; private set; }
    public string summary { get; private set; }
    public string description { get; private set; }
    public string version { get; private set; }
    public string module_id { get; private set; }
    public string[] pluggable_ids { get; private set; }
    public string extension_point { get; private set; }
    public string license { get; private set; }
    public string? min_app_version { get; private set; }
    public StoreVariant[] variants { get; private set; }

    public StorePlugin(string id, string name, string summary, string description, string version,
        string module_id, string[] pluggable_ids, string extension_point, string license,
        string? min_app_version, StoreVariant[] variants) {
        this.id = id;
        this.name = name;
        this.summary = summary;
        this.description = description;
        this.version = version;
        this.module_id = module_id;
        this.pluggable_ids = pluggable_ids;
        this.extension_point = extension_point;
        this.license = license;
        this.min_app_version = min_app_version;
        this.variants = variants;
    }

    public StoreVariant? get_variant(string name) {
        foreach (StoreVariant variant in variants) {
            if (variant.name == name)
                return variant;
        }

        return null;
    }

    public StoreVariant get_default_variant() {
        // Prefer a variant whose system requirements are already met; fall
        // back to the first variant when none are.
        foreach (StoreVariant variant in variants) {
            if (!variant.requires_system_libraries())
                return variant;
        }

        return variants[0];
    }
}

public class StoreRuntime : Object {
    public string id { get; private set; }
    public string version { get; private set; }
    public string arch { get; private set; }
    public string asset { get; private set; }
    public int64 size { get; private set; }
    public string sha256 { get; private set; }

    public StoreRuntime(string id, string version, string arch, string asset, int64 size,
        string sha256) {
        this.id = id;
        this.version = version;
        this.arch = arch;
        this.asset = asset;
        this.size = size;
        this.sha256 = sha256;
    }
}

public class StoreIndex : Object {
    public int schema_version { get; private set; }
    public StorePlugin[] plugins { get; private set; }
    public StoreRuntime[] runtimes { get; private set; }

    public StoreIndex(int schema_version, StorePlugin[] plugins, StoreRuntime[] runtimes) {
        this.schema_version = schema_version;
        this.plugins = plugins;
        this.runtimes = runtimes;
    }

    public StoreRuntime? get_runtime(string? id) {
        if (id == null)
            return null;

        foreach (StoreRuntime runtime in runtimes) {
            if (runtime.id == id)
                return runtime;
        }

        return null;
    }

    public static StoreIndex? parse(string text, out string? error) throws Error {
        error = null;

        Json.Parser parser = new Json.Parser();
        parser.load_from_data(text);

        Json.Node? root_node = parser.get_root();
        if (root_node == null || root_node.get_node_type() != Json.NodeType.OBJECT) {
            error = "store index is not a JSON object";
            return null;
        }

        Json.Object root = root_node.get_object();
        if (!root.has_member("schema") || !root.has_member("schema_version")) {
            error = "store index has no schema header";
            return null;
        }

        if (root.get_string_member("schema") != STORE_SCHEMA) {
            error = "unknown store schema";
            return null;
        }

        int schema_version = (int) root.get_int_member("schema_version");
        if (schema_version > STORE_SCHEMA_VERSION) {
            error = "store index requires a newer Shotbetter";
            return null;
        }

        StorePlugin[] plugins = new StorePlugin[0];
        if (root.has_member("plugins")) {
            Json.Array array = root.get_array_member("plugins");
            for (uint i = 0; i < array.get_length(); i++) {
                Json.Node? node = array.get_element(i);
                if (node == null || node.get_node_type() != Json.NodeType.OBJECT)
                    continue;

                StorePlugin? plugin = parse_plugin(node.get_object());
                if (plugin != null)
                    plugins += plugin;
            }
        }

        StoreRuntime[] runtimes = new StoreRuntime[0];
        if (root.has_member("runtimes")) {
            Json.Array array = root.get_array_member("runtimes");
            for (uint i = 0; i < array.get_length(); i++) {
                Json.Node? node = array.get_element(i);
                if (node == null || node.get_node_type() != Json.NodeType.OBJECT)
                    continue;

                Json.Object obj = node.get_object();
                if (!obj.has_member("id") || !obj.has_member("asset")
                    || !obj.has_member("sha256")) {
                    continue;
                }

                runtimes += new StoreRuntime(obj.get_string_member("id"),
                    obj.has_member("version") ? obj.get_string_member("version") : "1",
                    obj.has_member("arch") ? obj.get_string_member("arch") : "x86_64",
                    obj.get_string_member("asset"),
                    obj.has_member("size") ? (int64) obj.get_int_member("size") : 0,
                    obj.get_string_member("sha256"));
            }
        }

        return new StoreIndex(schema_version, plugins, runtimes);
    }

    private static StorePlugin? parse_plugin(Json.Object obj) {
        foreach (string required in new string[] { "id", "name", "version", "module_id" }) {
            if (!obj.has_member(required))
                return null;
        }

        StoreVariant[] variants = new StoreVariant[0];
        if (obj.has_member("variants")) {
            Json.Array array = obj.get_array_member("variants");
            for (uint i = 0; i < array.get_length(); i++) {
                Json.Node? node = array.get_element(i);
                if (node == null || node.get_node_type() != Json.NodeType.OBJECT)
                    continue;

                Json.Object vobj = node.get_object();
                if (!vobj.has_member("asset") || !vobj.has_member("sha256"))
                    continue;

                string[] requires = new string[0];
                if (vobj.has_member("system_requires")) {
                    Json.Array reqs = vobj.get_array_member("system_requires");
                    for (uint r = 0; r < reqs.get_length(); r++) {
                        Json.Node? req_node = reqs.get_element(r);
                        if (req_node != null && req_node.get_node_type() == Json.NodeType.VALUE)
                            requires += req_node.get_string();
                    }
                }

                string name = vobj.has_member("name") ? vobj.get_string_member("name") : "default";
                variants += new StoreVariant(name,
                    vobj.has_member("label") ? vobj.get_string_member("label") : name,
                    vobj.get_string_member("asset"),
                    vobj.has_member("size") ? (int64) vobj.get_int_member("size") : 0,
                    vobj.get_string_member("sha256"),
                    vobj.has_member("runtime") ? vobj.get_string_member("runtime") : null,
                    requires);
            }
        }

        if (variants.length == 0)
            return null;

        string[] pluggable_ids = new string[0];
        if (obj.has_member("pluggable_ids")) {
            Json.Array ids = obj.get_array_member("pluggable_ids");
            for (uint i = 0; i < ids.get_length(); i++) {
                Json.Node? node = ids.get_element(i);
                if (node != null && node.get_node_type() == Json.NodeType.VALUE)
                    pluggable_ids += node.get_string();
            }
        }

        return new StorePlugin(obj.get_string_member("id"),
            obj.get_string_member("name"),
            obj.has_member("summary") ? obj.get_string_member("summary") : "",
            obj.has_member("description") ? obj.get_string_member("description") : "",
            obj.get_string_member("version"),
            obj.get_string_member("module_id"),
            pluggable_ids,
            obj.has_member("extension_point") ? obj.get_string_member("extension_point") : "",
            obj.has_member("license") ? obj.get_string_member("license") : "",
            obj.has_member("min_app_version") ? obj.get_string_member("min_app_version") : null,
            variants);
    }
}

public class StoreUrl {
    // Only HTTPS is allowed, except plain HTTP to an exact loopback host
    // (localhost, 127.0.0.1, ::1).  Parse with GLib.Uri rather than prefix
    // matching so lookalike hosts such as localhost.attacker are rejected.
    public static bool is_secure(string url) {
        if (url == null || url == "" || url != url.strip()
            || url.contains("\\") || url.contains("\n") || url.contains("\r"))
            return false;

        Uri uri;
        try {
            uri = Uri.parse(url, UriFlags.NONE);
        } catch (Error err) {
            return false;
        }

        if (uri == null)
            return false;
        string scheme = uri.get_scheme().down();
        string? host = uri.get_host();
        if (host == null || host == "")
            return false;
        if (uri.get_userinfo() != null)
            return false;
        if (uri.get_fragment() != null)
            return false;

        int port = uri.get_port();
        if (port != -1 && (port <= 0 || port > 65535))
            return false;

        string normalized_host = host.down();
        bool loopback = normalized_host == "localhost" || normalized_host == "127.0.0.1"
            || normalized_host == "::1";
        if (scheme == "https")
            return true;
        if (scheme == "http")
            return loopback;

        return false;
    }
}

public class StoreVersion {
    // Compare dotted numeric versions.  A leading "v" and a trailing
    // "-revision" are accepted.  Returns <0, 0 or >0.
    public static int compare(string a, string b) {
        string[] ap = normalize(a).split(".");
        string[] bp = normalize(b).split(".");
        int count = int.max(ap.length, bp.length);

        for (int i = 0; i < count; i++) {
            int av = (i < ap.length) ? parse_component(ap[i]) : 0;
            int bv = (i < bp.length) ? parse_component(bp[i]) : 0;
            if (av != bv)
                return (av < bv) ? -1 : 1;
        }

        return 0;
    }

    private static string normalize(string value) {
        string v = value.strip();
        if (v.has_prefix("v") || v.has_prefix("V"))
            v = v.substring(1);
        int dash = v.index_of("-");
        if (dash >= 0)
            v = v.substring(0, dash);
        return v;
    }

    private static int parse_component(string value) {
        int result = 0;
        for (int i = 0; i < value.length && value[i].isdigit(); i++)
            result = (result * 10) + (value[i] - '0');

        return result;
    }
}

}
