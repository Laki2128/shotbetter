/* SPDX-License-Identifier: GPL-3.0-or-later
 * Copyright 2009-2011 Yorba Foundation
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

class AppDirs {
    private const string DEFAULT_DATA_DIR = ".shotbetter";
    
    private static File exec_dir;
    private static File data_dir = null;
    private static File? resolved_install_dir = null;
    
    // Because this is called prior to Debug.init(), this function cannot do any logging calls
    public static void init(string arg0) {
        File exec_file = File.new_for_path(Environment.find_program_in_path(arg0));
        exec_dir = exec_file.get_parent();
    }
    
    // Because this *may* be called prior to Debug.init(), this function cannot do any logging
    // calls
    public static void terminate() {
    }
    
    public static File get_home_dir() {
        return File.new_for_path(Environment.get_home_dir());
    }
    
    // This can only be called once, and it better be called at startup
    public static void set_data_dir(string user_data_dir) requires (!is_string_empty(user_data_dir)) {
        assert(data_dir == null);
        
        // fix up to absolute path
        string path = strip_pretty_path(user_data_dir);
        if (!Path.is_absolute(path))
            data_dir = get_home_dir().get_child(path);
        else
            data_dir = File.new_for_path(path);
        
        message("Setting private data directory to %s", data_dir.get_path());
    }
    
    private const int PRIVATE_DIR_MODE = 0700;

    // Create a private directory with mode 0700 and tighten an existing one.
    // Data directories may be reached through a user-owned symlink, but
    // per-process temporary directories must be real directories owned by us.
    private static void prepare_private_dir(File dir, bool reject_symlink) {
        string path = dir.get_path();
        if (DirUtils.create_with_parents(path, PRIVATE_DIR_MODE) != 0) {
            AppWindow.panic(_("Unable to create private directory %s: %s").printf(path,
                Posix.strerror(Posix.errno)));
            return;
        }

        Posix.Stat st;
        int stat_result;
        if (reject_symlink)
            stat_result = Posix.lstat(path, out st);
        else
            stat_result = Posix.stat(path, out st);

        if (stat_result != 0 || !Posix.S_ISDIR(st.st_mode)) {
            AppWindow.panic(_("Private directory %s is not a directory").printf(path));
            return;
        }
        if (st.st_uid != Posix.getuid()) {
            AppWindow.panic(_("Refusing to use private directory %s: it is not owned by the current user").printf(path));
            return;
        }
        if (Posix.chmod(path, PRIVATE_DIR_MODE) != 0) {
            AppWindow.panic(_("Unable to secure private directory %s: %s").printf(path,
                Posix.strerror(Posix.errno)));
        }
    }

    public static void verify_data_dir() {
        prepare_private_dir(get_data_dir(), false);
    }
    
    // Return the directory in which Shotbetter is installed, or null if uninstalled.
    // The relative check makes tarball/AppImage-style layouts and staged package
    // builds work regardless of the prefix the binary was compiled with.
    public static File? get_install_dir() {
        // This is called for every resource, icon and plugin lookup.  Resolve
        // it once so a bundle on slow storage does not stat the same directory
        // hundreds of times during startup.
        if (resolved_install_dir != null)
            return resolved_install_dir;

        File? prefix = exec_dir.get_parent();
        if (prefix != null) {
            File share_dir = prefix.get_child("share").get_child("shotbetter");
            if (share_dir.query_exists(null)) {
                resolved_install_dir = prefix;

                return resolved_install_dir;
            }
        }

        resolved_install_dir = get_sys_install_dir(exec_dir);

        return resolved_install_dir;
    }
    
    public static File get_data_dir() {
        return (data_dir == null) ? get_home_dir().get_child(DEFAULT_DATA_DIR) : data_dir;
    }
    
    // The "import directory" is the same as the library directory, and are often used
    // interchangeably throughout the code.
    public static File get_import_dir() {
        string path = Config.get_instance().get_import_dir();
        if (!is_string_empty(path)) {
            // tilde -> home directory
            path = strip_pretty_path(path);
            
            // if non-empty and relative, make it relative to the user's home directory
            if (!Path.is_absolute(path)) 
                return get_home_dir().get_child(path);
            
            // non-empty and absolute, it's golden
            return File.new_for_path(path);
        }
        
        // Empty path, use XDG Pictures directory
        path = Environment.get_user_special_dir(UserDirectory.PICTURES);
        if (!is_string_empty(path))
            return File.new_for_path(path);
        
        // If XDG yarfed, use ~/Pictures
        return get_home_dir().get_child(_("Pictures"));
    }
    
    // Library folder + photo folder, based on user's prefered directory pattern.
    public static File get_baked_import_dir(time_t tm) {
        string default_pattern = "%Y" + Path.DIR_SEPARATOR_S + "%m"
            + Path.DIR_SEPARATOR_S + "%d";
        string? pattern = Config.get_instance().get_directory_pattern();
        if (is_string_empty(pattern))
            pattern = Config.get_instance().get_directory_pattern_custom();
        if (is_string_empty(pattern))
            pattern = default_pattern;

        string? baked = ImportHygiene.safe_import_directory_pattern(pattern, tm);
        if (baked == null)
            baked = ImportHygiene.safe_import_directory_pattern(default_pattern, tm);
        if (baked == null)
            baked = "1970" + Path.DIR_SEPARATOR_S + "01" + Path.DIR_SEPARATOR_S + "01";

        // Build the child path component by component so an unsafe pattern can
        // never escape the import root even if validation grows more relaxed.
        File dir = get_import_dir();
        foreach (string component in baked.split(Path.DIR_SEPARATOR_S))
            dir = dir.get_child(component);

        return dir;
    }
    
    // Returns true if the File is in or is equal to the library/import directory.
    public static bool is_in_import_dir(File file) {
        File import_dir = get_import_dir();
        
        return file.has_prefix(import_dir) || file.equal(import_dir);
    }

    public static void set_import_dir(string path) {
        Config.get_instance().set_import_dir(path);
    }
    
    public static File get_exec_dir() {
        return exec_dir;
    }
    
    public static File get_temp_dir() {
        // Because multiple instances of the app can run at the same time, place temp files in
        // subdir named after process ID.  Both directories must be real, user-owned 0700
        // directories so another local user cannot pre-create a symlink or read temp files.
        File tmp_root = File.new_for_path(Environment.get_tmp_dir()).get_child(
            "shotbetter-%d".printf((int) Posix.getuid()));
        prepare_private_dir(tmp_root, true);
        File tmp_dir = tmp_root.get_child("%d".printf((int) Posix.getpid()));
        prepare_private_dir(tmp_dir, true);

        return tmp_dir;
    }
    
    public static File get_data_subdir(string name, string? subname = null) {
        File root = get_data_dir();
        prepare_private_dir(root, false);

        File subdir = root.get_child(name);
        prepare_private_dir(subdir, false);
        if (subname != null) {
            subdir = subdir.get_child(subname);
            prepare_private_dir(subdir, false);
        }

        return subdir;
    }
    
    public static File get_resources_dir() {
        File? install_dir = get_install_dir();
        
        return (install_dir != null) ? install_dir.get_child("share").get_child("shotbetter")
            : get_exec_dir();
    }
    
    public static File get_lib_dir() {
        File? install_dir = get_install_dir();
        
        return (install_dir != null) ? install_dir.get_child(Resources.LIB).get_child("shotbetter")
            : get_exec_dir();
    }
    
    public static File get_system_plugins_dir() {
        return get_lib_dir().get_child("plugins");
    }
    
    public static File get_user_plugins_dir() {
        return get_home_dir().get_child(".gnome2").get_child("shotbetter").get_child("plugins");
    }
    
    public static File? get_log_file() {
        if (Environment.get_variable("SHOTBETTER_LOG_FILE") != null) {
            if (Environment.get_variable("SHOTBETTER_LOG_FILE") == ":console:") {
                return null;
            } else {
                return File.new_for_path(Environment.get_variable("SHOTBETTER_LOG_FILE"));
            }
        } else {
            return File.new_for_path(Environment.get_user_cache_dir()).
                get_child("shotbetter").get_child("shotbetter.log");
        }
    }
    
    public static File get_thumbnailer_bin() {
        const string filename = "shotbetter-video-thumbnailer";
        File f = File.new_for_path(AppDirs.get_exec_dir().get_path() + "/thumbnailer/" + filename);
        if (!f.query_exists()) {
            // If we're running installed.
            f = File.new_for_path(AppDirs.get_exec_dir().get_path() + "/" + filename);
        }
        return f;
    }
}

