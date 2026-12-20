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
    check(Plugins.PluginArchive.is_safe_archive_path("plugin/bin/helper"), "archive: normal path");
    check(Plugins.PluginArchive.is_safe_archive_path("./plugin/manifest.json"), "archive: dot prefix");
    check(!Plugins.PluginArchive.is_safe_archive_path("../evil"), "archive: parent path rejected");
    check(!Plugins.PluginArchive.is_safe_archive_path("/etc/passwd"), "archive: absolute path rejected");
    check(!Plugins.PluginArchive.is_safe_archive_path("plugin/../../evil"),
        "archive: nested parent rejected");
    check(!Plugins.PluginArchive.is_safe_archive_path("plugin\\evil"), "archive: backslash rejected");
}

private int main(string[] args) {
    test_versions();
    test_parse();
    test_bad_schema();
    test_bundle_manifest();

    stdout.printf("\n%d checks, %d failures\n", checks, failures);

    return failures == 0 ? 0 : 1;
}
