/* SPDX-License-Identifier: GPL-3.0-or-later
 * Copyright 2011 Yorba Foundation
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

// GModule doesn't have a truly generic way to determine if a file is a shared library by extension,
// so these are hard-coded
private const string[] SHARED_LIB_EXTS = { "so", "la" };

// Although not expecting this system to last very long, these ranges declare what versions of this
// interface are supported by the current implementation.
private const int MIN_SPIT_INTERFACE = 0;
private const int MAX_SPIT_INTERFACE = 0;

public class ExtensionPoint {
    public GLib.Type pluggable_type { get; private set; }
    // name is user-visible
    public string name { get; private set; }
    public string? icon_name { get; private set; }
    public string[]? core_ids { get; private set; }
    // Optional user-visible explanation of what belongs in this extension point.
    public string? description { get; private set; }
    // Domain used for pluggable settings, matching the host interface used at runtime.
    public string config_domain { get; private set; }

    public ExtensionPoint(Type pluggable_type, string name, string? icon_name, string[]? core_ids,
        string? description = null, string? config_domain = null) {
        this.pluggable_type = pluggable_type;
        this.name = name;
        this.icon_name = icon_name;
        this.core_ids = core_ids;
        this.description = description;
        this.config_domain = (config_domain != null) ? config_domain : "plugins";
    }
}

// Describes a plugin that could not be loaded.  The plugin preferences page uses
// this to tell the user about broken or incompatible plugins instead of silently
// hiding them.
public class LoadError {
    public File file { get; private set; }
    public string message { get; private set; }

    public LoadError(File file, string message) {
        this.file = file;
        this.message = message;
    }
}

private class ModuleRep {
    public File file;
    public Module? module;
    public Spit.Module? spit_module = null;
    public int spit_interface = Spit.UNSUPPORTED_INTERFACE;
    public string? id = null;

    private ModuleRep(File file) {
        this.file = file;

        module = Module.open(file.get_path(), ModuleFlags.BIND_LAZY);
    }

    ~ModuleRep() {
        // ensure that the Spit.Module is destroyed before the GLib.Module
        spit_module = null;
    }

    // Have to use this funky static factory because GModule is a compact class and has no copy
    // constructor.  The handle must be kept open for the lifetime of the application (or until
    // the module is ready to be discarded), as dropping the reference will unload the binary.
    public static ModuleRep? open(File file) {
        ModuleRep module_rep = new ModuleRep(file);

        return (module_rep.module != null) ? module_rep : null;
    }
}

// When an older settings file has several pluggables in one exclusive group
// enabled, keep a deterministic choice instead of depending on hash-table
// order.  Tesseract is preferred because it has the lighter dependency set.
private const string[] EXCLUSIVE_GROUP_PREFERENCE_IDS = {
    "org.laki.shotbetter.ocr.tesseract"
};

private class PluggableRep {
    public Spit.Pluggable pluggable { get; private set; }
    public string id { get; private set; }
    public bool is_core { get; private set; default = false; }
    public bool activated { get; private set; default = false; }

    private bool enabled = false;

    // Note that creating a PluggableRep does not activate it.
    public PluggableRep(Spit.Pluggable pluggable) {
        this.pluggable = pluggable;
        id = pluggable.get_id();
    }

    public void activate() {
        // An extension point may be registered after modules are loaded, and a
        // pluggable can theoretically implement more than one extension point.
        // Activation is purely informational, so only deliver it once.
        if (activated)
            return;

        // determine if a core pluggable (which is only known after all the extension points
        // register themselves)
        is_core = is_core_pluggable(pluggable);

        // enabled defaults to false unless this Pluggable is core, in which case default is true
        enabled = Config.get_instance().is_plugin_enabled(id, is_core);

        // inform the plugin of its activation state
        pluggable.activation(enabled);

        activated = true;
    }

    public bool is_enabled() {
        return enabled;
    }

    // Returns true if value changed, false otherwise
    public bool set_enabled(bool enabled) {
        bool changed = false;
        {
            MutexLocker locker = new MutexLocker(registry_mutex);
            if (enabled != this.enabled) {
                this.enabled = enabled;
                changed = true;
            }
        }
        if (!changed)
            return false;

        Config.get_instance().set_plugin_enabled(id, enabled);
        pluggable.activation(enabled);

        return true;
    }
}

private File[] search_dirs;
private Mutex registry_mutex;
private Gee.HashMap<string, ModuleRep> module_table;
private Gee.HashMap<string, PluggableRep> pluggable_table;
private Gee.HashMap<Type, ExtensionPoint> extension_points;
private Gee.HashSet<string> core_ids;
private Gee.ArrayList<LoadError> load_errors;

public void warm_up_types() {
    Application.ensure_type(typeof(ExtensionPoint));
    Application.ensure_type(typeof(LoadError));
    Application.ensure_type(typeof(Notifier));
    Application.ensure_type(typeof(ModuleRep));
    Application.ensure_type(typeof(PluggableRep));
    Application.ensure_type(typeof(ManifestWidgetMediator));
    Application.ensure_type(typeof(StoreUrl));
    Application.ensure_type(typeof(StoreVersion));
    PluginArchive.warm_up_types();
    PluginBundleInfo.warm_up_types();
}

public void init() throws Error {
    registry_mutex = new Mutex();
    search_dirs = new File[0];
    search_dirs += AppDirs.get_user_plugins_dir();
    search_dirs += AppDirs.get_system_plugins_dir();

    module_table = new Gee.HashMap<string, ModuleRep>();
    pluggable_table = new Gee.HashMap<string, PluggableRep>();
    extension_points = new Gee.HashMap<Type, ExtensionPoint>();
    core_ids = new Gee.HashSet<string>();
    load_errors = new Gee.ArrayList<LoadError>();

    // do this after constructing member variables so accessors don't blow up if GModule isn't
    // supported
    if (!Module.supported()) {
        warning("Plugins not support: GModule not supported on this platform.");

        return;
    }

    foreach (File dir in search_dirs) {
        try {
            search_for_plugins(dir);
        } catch (Error err) {
            debug("Unable to search directory %s for plugins: %s", dir.get_path(), err.message);
        }
    }
}

public void terminate() {
    search_dirs = null;
    pluggable_table = null;
    module_table = null;
    extension_points = null;
    core_ids = null;
    load_errors = null;
}

public class Notifier {
    private static Notifier? instance = null;

    public signal void pluggable_activation(Spit.Pluggable pluggable, bool enabled);

    private Notifier() {
    }

    public static Notifier get_instance() {
        if (instance == null)
            instance = new Notifier();

        return instance;
    }
}

public void register_extension_point(Type type, string name, string? icon_name, string[]? core_ids,
    string? description = null, string? config_domain = null) {
    // if this assertion triggers, it means this extension point has already registered
    assert(!extension_points.has_key(type));

    extension_points.set(type, new ExtensionPoint(type, name, icon_name, core_ids, description,
        config_domain));

    // add core IDs to master list
    if (core_ids != null) {
        foreach (string core_id in core_ids)
            Plugins.core_ids.add(core_id);
    }

    // activate all the pluggables for this extension point
    foreach (PluggableRep pluggable_rep in snapshot_pluggable_reps()) {
        if (!pluggable_rep.pluggable.get_type().is_a(type))
            continue;

        pluggable_rep.activate();
        Notifier.get_instance().pluggable_activation(pluggable_rep.pluggable, pluggable_rep.is_enabled());
    }

    // A settings file written by an older build may have both members of an
    // exclusive group enabled.  Normalise now that their activation states are
    // known, then refresh the notification so the UI sees the final state.
    normalize_exclusive_groups();
}

private string? get_exclusive_group(Spit.Pluggable pluggable) {
    Spit.ExclusiveGroup? group = pluggable as Spit.ExclusiveGroup;
    if (group == null)
        return null;

    string name = group.get_exclusive_group();

    return is_string_empty(name) ? null : name;
}

private void normalize_exclusive_groups() {
    Gee.HashMap<string, Gee.ArrayList<PluggableRep>> groups =
        new Gee.HashMap<string, Gee.ArrayList<PluggableRep>>();
    foreach (PluggableRep pluggable_rep in snapshot_pluggable_reps()) {
        if (!pluggable_rep.activated || !pluggable_rep.is_enabled())
            continue;

        string? group = get_exclusive_group(pluggable_rep.pluggable);
        if (group == null)
            continue;

        Gee.ArrayList<PluggableRep>? members = groups.get(group);
        if (members == null) {
            members = new Gee.ArrayList<PluggableRep>();
            groups.set(group, members);
        }
        members.add(pluggable_rep);
    }

    foreach (string group in groups.keys) {
        Gee.ArrayList<PluggableRep> members = groups.get(group);
        if (members.size < 2)
            continue;

        PluggableRep keep = members[0];
        foreach (PluggableRep member in members) {
            if (member.id.collate(keep.id) < 0)
                keep = member;
        }
        foreach (string preferred_id in EXCLUSIVE_GROUP_PREFERENCE_IDS) {
            foreach (PluggableRep member in members) {
                if (member.id == preferred_id) {
                    keep = member;
                    break;
                }
            }
            if (keep.id == preferred_id)
                break;
        }

        foreach (PluggableRep member in members) {
            if (member == keep)
                continue;

            warning("Disabling %s: exclusive group \"%s\" already has %s enabled",
                member.id, group, keep.id);
            if (member.set_enabled(false))
                Notifier.get_instance().pluggable_activation(member.pluggable, false);
        }
    }
}

// Gee.HashMap.values lazily creates a weakly cached collection that is not
// thread-safe.  Copy the registry entry under the mutex before iterating so
// workers reading capabilities cannot race the UI or each other.
private Gee.ArrayList<PluggableRep> snapshot_pluggable_reps() {
    Gee.ArrayList<PluggableRep> result = new Gee.ArrayList<PluggableRep>();
    {
        MutexLocker locker = new MutexLocker(registry_mutex);
        foreach (PluggableRep pluggable_rep in pluggable_table.values)
            result.add(pluggable_rep);
    }

    return result;
}

private Gee.ArrayList<Spit.Pluggable> snapshot_pluggables(Type? type, bool include_disabled) {
    Gee.ArrayList<Spit.Pluggable> result = new Gee.ArrayList<Spit.Pluggable>();
    {
        MutexLocker locker = new MutexLocker(registry_mutex);
        foreach (PluggableRep pluggable_rep in pluggable_table.values) {
            if (!pluggable_rep.activated)
                continue;
            if (!include_disabled && !pluggable_rep.is_enabled())
                continue;
            if (type != null && !pluggable_rep.pluggable.get_type().is_a(type))
                continue;
            result.add(pluggable_rep.pluggable);
        }
    }

    return result;
}

public Gee.Collection<Spit.Pluggable> get_pluggables(bool include_disabled = false) {
    Gee.Collection<Spit.Pluggable> all = new Gee.HashSet<Spit.Pluggable>();
    foreach (Spit.Pluggable pluggable in snapshot_pluggables(null, include_disabled))
        all.add(pluggable);

    return all;
}

public bool is_core_pluggable(Spit.Pluggable pluggable) {
    return core_ids.contains(pluggable.get_id());
}

private Gee.ArrayList<ModuleRep> snapshot_module_reps() {
    Gee.ArrayList<ModuleRep> result = new Gee.ArrayList<ModuleRep>();
    {
        MutexLocker locker = new MutexLocker(registry_mutex);
        foreach (ModuleRep module_rep in module_table.values)
            result.add(module_rep);
    }

    return result;
}

private ModuleRep? get_module_for_pluggable(Spit.Pluggable needle) {
    foreach (ModuleRep module_rep in snapshot_module_reps()) {
        Spit.Pluggable[]? pluggables = module_rep.spit_module.get_pluggables();
        if (pluggables != null) {
            foreach (Spit.Pluggable pluggable in pluggables) {
                if (pluggable == needle)
                    return module_rep;
            }
        }
    }

    return null;
}

public string? get_pluggable_module_id(Spit.Pluggable needle) {
    ModuleRep? module_rep = get_module_for_pluggable(needle);

    return (module_rep != null) ? module_rep.spit_module.get_id() : null;
}

public Gee.Collection<ExtensionPoint> get_extension_points(CompareFunc? compare_func = null) {
    Gee.Collection<ExtensionPoint> sorted = new Gee.TreeSet<ExtensionPoint>(compare_func);
    Gee.ArrayList<ExtensionPoint> points = new Gee.ArrayList<ExtensionPoint>();
    {
        MutexLocker locker = new MutexLocker(registry_mutex);
        foreach (ExtensionPoint extension_point in extension_points.values)
            points.add(extension_point);
    }
    sorted.add_all(points);

    return sorted;
}

public ExtensionPoint? get_extension_point_for_pluggable(Spit.Pluggable pluggable) {
    Gee.ArrayList<ExtensionPoint> points = new Gee.ArrayList<ExtensionPoint>();
    {
        MutexLocker locker = new MutexLocker(registry_mutex);
        foreach (ExtensionPoint extension_point in extension_points.values)
            points.add(extension_point);
    }
    foreach (ExtensionPoint extension_point in points) {
        if (pluggable.get_type().is_a(extension_point.pluggable_type))
            return extension_point;
    }

    return null;
}

private PluggableRep? lookup_pluggable_rep(string id) {
    PluggableRep? result = null;
    {
        MutexLocker locker = new MutexLocker(registry_mutex);
        result = pluggable_table.get(id);
    }

    return result;
}

public Spit.Pluggable? get_pluggable(string id) {
    PluggableRep? pluggable_rep = lookup_pluggable_rep(id);
    if (pluggable_rep == null || !pluggable_rep.activated)
        return null;

    return pluggable_rep.pluggable;
}

public Gee.Collection<LoadError> get_load_errors() {
    return load_errors;
}

public Gee.Collection<Spit.Pluggable> get_pluggables_for_type(Type type,
    CompareFunc? compare_func = null, bool include_disabled = false) {
    // if this triggers it means the extension point didn't register itself at init() time
    bool registered;
    {
        MutexLocker locker = new MutexLocker(registry_mutex);
        registered = extension_points.has_key(type);
    }
    assert(registered);

    Gee.Collection<Spit.Pluggable> for_type = new Gee.TreeSet<Spit.Pluggable>(compare_func);
    foreach (Spit.Pluggable pluggable in snapshot_pluggables(type, include_disabled))
        for_type.add(pluggable);

    return for_type;
}

public string? get_pluggable_name(string id) {
    PluggableRep? pluggable_rep = lookup_pluggable_rep(id);
    if (pluggable_rep == null || !pluggable_rep.activated)
        return null;

    return pluggable_rep.pluggable.get_pluggable_name();
}

public bool get_pluggable_info(string id, out Spit.PluggableInfo info) {
    info = Spit.PluggableInfo();
    PluggableRep? pluggable_rep = lookup_pluggable_rep(id);
    if (pluggable_rep == null || !pluggable_rep.activated)
        return false;

    pluggable_rep.pluggable.get_info(out info);

    return true;
}

public bool get_pluggable_enabled(string id, out bool enabled) {
    enabled = false;
    PluggableRep? pluggable_rep = lookup_pluggable_rep(id);
    if (pluggable_rep == null || !pluggable_rep.activated)
        return false;

    {
        MutexLocker locker = new MutexLocker(registry_mutex);
        enabled = pluggable_rep.is_enabled();
    }

    return true;
}

public void set_pluggable_enabled(string id, bool enabled) {
    PluggableRep? pluggable_rep = lookup_pluggable_rep(id);
    if (pluggable_rep == null || !pluggable_rep.activated)
        return;

    // Enforce the exclusive group before enabling the requested pluggable so
    // persisted state and activation callbacks are consistent for both rows.
    if (enabled)
        disable_exclusive_siblings(pluggable_rep);

    if (pluggable_rep.set_enabled(enabled))
        Notifier.get_instance().pluggable_activation(pluggable_rep.pluggable, enabled);
}

private void disable_exclusive_siblings(PluggableRep target) {
    string? group = get_exclusive_group(target.pluggable);
    if (group == null)
        return;

    foreach (PluggableRep pluggable_rep in snapshot_pluggable_reps()) {
        if (pluggable_rep == target || !pluggable_rep.activated || !pluggable_rep.is_enabled())
            continue;

        if (get_exclusive_group(pluggable_rep.pluggable) != group)
            continue;

        if (pluggable_rep.set_enabled(false)) {
            Notifier.get_instance().pluggable_activation(pluggable_rep.pluggable, false);
        }
    }
}

public File get_pluggable_module_file(Spit.Pluggable pluggable) {
    ModuleRep? module_rep = get_module_for_pluggable(pluggable);

    return (module_rep != null) ? module_rep.file : null;
}

public int compare_pluggable_names(void *a, void *b) {
    Spit.Pluggable *apluggable = (Spit.Pluggable *) a;
    Spit.Pluggable *bpluggable = (Spit.Pluggable *) b;

    return apluggable->get_pluggable_name().collate(bpluggable->get_pluggable_name());
}

public int compare_extension_point_names(void *a, void *b) {
    ExtensionPoint *apoint = (ExtensionPoint *) a;
    ExtensionPoint *bpoint = (ExtensionPoint *) b;

    return apoint->name.collate(bpoint->name);
}

private bool is_shared_library(File file) {
    string name, ext;
    disassemble_filename(file.get_basename(), out name, out ext);

    foreach (string shared_ext in SHARED_LIB_EXTS) {
        if (ext == shared_ext)
            return true;
    }

    // Also accept versioned libraries such as libexample.so.1.
    return name.contains(".so.") || file.get_basename().contains(".so.");
}

private void search_for_plugins(File dir) throws Error {
    debug("Searching %s for plugins ...", dir.get_path());

    // build a set of module names sans file extension ... this is to deal with the question of
    // .so vs. .la existing in the same directory (and letting GModule deal with the problem)
    FileEnumerator enumerator = dir.enumerate_children(Util.FILE_ATTRIBUTES,
        FileQueryInfoFlags.NONE, null);
    for (;;) {
        FileInfo? info = enumerator.next_file(null);
        if (info == null)
            break;

        if (info.get_is_hidden())
            continue;

        File file = dir.get_child(info.get_name());

        switch (info.get_file_type()) {
            case FileType.DIRECTORY:
                // Archived plugins live under plugins/old and must never be
                // loaded, even if a stale build product is still on disk.
                if (info.get_name() == "old")
                    break;

                try {
                    search_for_plugins(file);
                } catch (Error err) {
                    warning("Unable to search directory %s for plugins: %s", file.get_path(), err.message);
                }
            break;

            case FileType.REGULAR:
                if (is_shared_library(file))
                    load_module(file);
            break;

            default:
                // ignored
            break;
        }
    }
}

private void load_module(File file) {
    ModuleRep? module_rep = ModuleRep.open(file);
    if (module_rep == null) {
        string message = "Unable to load module: %s".printf(Module.error());
        critical("%s (%s)", message, file.get_path());
        load_errors.add(new LoadError(file, message));

        return;
    }

    // look for the well-known entry point
    void *entry;
    if (!module_rep.module.symbol(Spit.ENTRY_POINT_NAME, out entry)) {
        string message = "Well-known entry point %s not found".printf(Spit.ENTRY_POINT_NAME);
        critical("Unable to load module %s: %s", file.get_path(), message);
        load_errors.add(new LoadError(file, message));

        return;
    }

    Spit.EntryPoint spit_entry_point = (Spit.EntryPoint) entry;

    assert(MIN_SPIT_INTERFACE <= Spit.CURRENT_INTERFACE && Spit.CURRENT_INTERFACE <= MAX_SPIT_INTERFACE);
    Spit.EntryPointParams params = Spit.EntryPointParams();
    params.host_min_spit_interface = MIN_SPIT_INTERFACE;
    params.host_max_spit_interface = MAX_SPIT_INTERFACE;
    params.module_spit_interface = Spit.UNSUPPORTED_INTERFACE;
    params.module_file = file;

    module_rep.spit_module = spit_entry_point(&params);
    if (params.module_spit_interface == Spit.UNSUPPORTED_INTERFACE) {
        string message = "No support for SPIT interfaces %d to %d".printf(MIN_SPIT_INTERFACE,
            MAX_SPIT_INTERFACE);
        critical("Unable to load module %s: module reports %s", file.get_path(), message);
        load_errors.add(new LoadError(file, message));

        return;
    }

    if (params.module_spit_interface < MIN_SPIT_INTERFACE || params.module_spit_interface > MAX_SPIT_INTERFACE) {
        string message = "Unsupported SPIT version %d (out of range %d to %d)".printf(
            params.module_spit_interface, MIN_SPIT_INTERFACE, MAX_SPIT_INTERFACE);
        critical("Unable to load module %s: %s", file.get_path(), message);
        load_errors.add(new LoadError(file, message));

        return;
    }

    module_rep.spit_interface = params.module_spit_interface;

    // verify type (as best as possible; still potential to segfault inside GType here)
    if (!(module_rep.spit_module is Spit.Module))
        module_rep.spit_module = null;

    if (module_rep.spit_module == null) {
        string message = "No spit module returned";
        critical("Unable to load module %s (SPIT %d): %s", file.get_path(),
            module_rep.spit_interface, message);
        load_errors.add(new LoadError(file, message));

        return;
    }

    // if module has already been loaded, drop this one (search path is set up to load user-installed
    // binaries prior to system binaries)
    module_rep.id = prepare_input_text(module_rep.spit_module.get_id(), PrepareInputTextOptions.DEFAULT, -1);
    if (is_string_empty(module_rep.id)) {
        string message = "Invalid or empty module name";
        critical("Unable to load module %s (SPIT %d): %s", file.get_path(),
            module_rep.spit_interface, message);
        load_errors.add(new LoadError(file, message));

        return;
    }

    if (module_table.has_key(module_rep.id)) {
        critical("Not loading module %s (SPIT %d): module with name \"%s\" already loaded",
            file.get_path(), module_rep.spit_interface, module_rep.id);

        return;
    }

    debug("Loaded SPIT module \"%s %s\" (%s) [%s]", module_rep.spit_module.get_module_name(),
        module_rep.spit_module.get_version(), module_rep.id, file.get_path());

    // stash in module table by their ID
    module_table.set(module_rep.id, module_rep);

    // stash pluggables in pluggable table by their ID
    Spit.Pluggable[]? pluggables = module_rep.spit_module.get_pluggables();
    if (pluggables == null)
        return;

    foreach (Spit.Pluggable pluggable in pluggables) {
        unowned string pluggable_id = pluggable.get_id();
        if (is_string_empty(pluggable_id)) {
            warning("Ignoring plugin in module %s: empty pluggable ID", module_rep.id);

            continue;
        }

        if (pluggable_table.has_key(pluggable_id)) {
            warning("Ignoring plugin in module %s: duplicate pluggable ID %s", module_rep.id,
                pluggable_id);

            continue;
        }

        pluggable_table.set(pluggable_id, new PluggableRep(pluggable));
    }
}

}

