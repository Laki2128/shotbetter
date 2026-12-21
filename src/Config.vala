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

public errordomain ConfigurationError {
    SCHEMA_NOT_AVAILABLE,
    KEY_NOT_WRITEABLE,
    KEY_NOT_AVAILABLE
}

private class GSettingsAdapter {
    public static string DESKTOP_BACKGROUND_SCHEMA_NAME = "org.gnome.desktop.background";
    public static string DESKTOP_BACKGROUND_URI_KEY_NAME = "picture-uri";
    public static string DESKTOP_BACKGROUND_MODE_KEY_NAME = "picture-options";

    private static GSettingsAdapter instance = null;

    private Gee.Set<string> available_schemas;
    
    private GSettingsAdapter() {
        this.available_schemas = new Gee.HashSet<string>();

        foreach (string current_schema in Settings.list_schemas())
            available_schemas.add(current_schema);
    }
    
    public static GSettingsAdapter get_instance() {
        if (instance == null)
            instance = new GSettingsAdapter();

        return instance;
    }
    
    public bool is_schema_available(string schema_name) {
        return available_schemas.contains(schema_name);
    }
    
    public bool does_schema_have_key(string schema, string key) throws ConfigurationError {
        if (!is_schema_available(schema))
            throw new ConfigurationError.SCHEMA_NOT_AVAILABLE("schema '%s' is not available".printf(
                schema));
        
        Settings settings = new Settings(schema);
        
        foreach(string current_key in settings.list_keys())
            if (current_key == key)
                return true;

        return false;
    }
    
    public void set_string(string schema, string key, string value) throws ConfigurationError {
        if (!is_schema_available(schema))
            throw new ConfigurationError.SCHEMA_NOT_AVAILABLE("schema '%s' is not available".printf(
                schema));

        Settings settings = new Settings(schema);
        

        bool success = settings.set_string(key, value);
        if (!success)
            throw new ConfigurationError.KEY_NOT_WRITEABLE("key '%s' is not writeable".printf(
                key));
    }
    
    public string get_string(string schema, string key) throws ConfigurationError {
        if (!does_schema_have_key(schema, key))
            throw new ConfigurationError.KEY_NOT_AVAILABLE(("key '%s' in schema '%s' is not " +
                "available").printf(key, schema));

        Settings settings = new Settings(schema);       

        return settings.get_string(key);
    }
}

// Shotbetter stores its configuration in a simple keyfile; the old GConf
// backend is no longer available on current distributions.
private class SettingsStore : GLib.Object {
    private const string GROUP = "shotbetter";
    private GLib.KeyFile keyfile = new GLib.KeyFile();
    private string filename;
    private GLib.Mutex mutex = GLib.Mutex();

    public SettingsStore() {
        string config_dir = GLib.Environment.get_user_config_dir();
        filename = GLib.Path.build_filename(config_dir, "shotbetter", "settings.ini");

        try {
            keyfile.load_from_file(filename, GLib.KeyFileFlags.NONE);
        } catch (GLib.Error err) {
            // A missing file is normal on first run.
        }
    }

    private void persist() {
        try {
            string dir = GLib.Path.get_dirname(filename);
            if (!GLib.FileUtils.test(dir, GLib.FileTest.IS_DIR))
                GLib.DirUtils.create_with_parents(dir, 0700);

            // Write to a temporary file and rename it into place.  Writing the
            // real file directly can leave a truncated settings file if the
            // process dies during the save.
            size_t length;
            string data = keyfile.to_data(out length);
            GLib.FileUtils.set_contents_full(filename, data, (ssize_t) length,
                GLib.FileSetContentsFlags.CONSISTENT, 0600);
        } catch (GLib.Error err) {
            GLib.warning("Unable to save Shotbetter settings: %s", err.message);
        }
    }

    public bool has(string path) throws GLib.Error {
        lock (mutex)
            return keyfile.has_key(GROUP, path);
    }

    public bool get_bool(string path) throws GLib.Error {
        lock (mutex)
            return keyfile.get_boolean(GROUP, path);
    }

    public int get_int(string path) throws GLib.Error {
        lock (mutex)
            return keyfile.get_integer(GROUP, path);
    }

    public double get_double(string path) throws GLib.Error {
        lock (mutex)
            return keyfile.get_double(GROUP, path);
    }

    public string get_string(string path) throws GLib.Error {
        lock (mutex)
            return keyfile.get_string(GROUP, path);
    }

    public void set_bool(string path, bool value) throws GLib.Error {
        lock (mutex) {
            keyfile.set_boolean(GROUP, path, value);
            persist();
        }
    }

    public void set_int(string path, int value) throws GLib.Error {
        lock (mutex) {
            keyfile.set_integer(GROUP, path, value);
            persist();
        }
    }

    public void set_double(string path, double value) throws GLib.Error {
        lock (mutex) {
            keyfile.set_double(GROUP, path, value);
            persist();
        }
    }

    public void set_string(string path, string value) throws GLib.Error {
        lock (mutex) {
            keyfile.set_string(GROUP, path, value);
            persist();
        }
    }

    public bool unset(string path) throws GLib.Error {
        lock (mutex) {
            bool existed = keyfile.has_key(GROUP, path);
            if (existed) {
                keyfile.remove_key(GROUP, path);
                persist();
            }
            return existed;
        }
    }
}

public class Config {
    public const string PATH_SHOTBETTER = "/apps/shotbetter";
    public const string PATH_SHOTBETTER_PREFS = PATH_SHOTBETTER + "/preferences";
    
    public const string BOOL_COMMIT_METADATA_TO_MASTERS = PATH_SHOTBETTER_PREFS + "/files/commit_metadata";
    public const string BOOL_AUTO_IMPORT_FROM_LIBRARY = PATH_SHOTBETTER_PREFS + "/files/auto_import";
    public const string BOOL_USE_FILE_DATE_FOR_UNDATED =
        PATH_SHOTBETTER_PREFS + "/files/use_file_date_for_undated";
    public const string STRING_IMPORT_DIRECTORY = PATH_SHOTBETTER_PREFS + "/files/import_dir";
    public const string STRING_BG_COLOR = PATH_SHOTBETTER_PREFS + "/ui/background_color";
    public const string BOOL_SORT_EVENTS_ASCENDING = PATH_SHOTBETTER_PREFS + "/ui/events_sort_ascending";
    public const string BOOL_ALBUMS_SHOW_MULTIPLE_IMAGES = PATH_SHOTBETTER_PREFS + "/ui/albums_show_multiple_images";
    public const string BOOL_SEARCH_BAR_VISIBLE = PATH_SHOTBETTER_PREFS + "/ui/search_bar_visible";
    public const string STRING_BLOCKED_FOLDERS = PATH_SHOTBETTER_PREFS + "/files/blocked_folders";
    public const string STRING_SIDEBAR_ORDER = PATH_SHOTBETTER_PREFS + "/ui/sidebar_order";
    public const string STRING_SIDEBAR_HIDDEN = PATH_SHOTBETTER_PREFS + "/ui/sidebar_hidden";
    public const string BOOL_SHOW_SIDEBAR = PATH_SHOTBETTER_PREFS + "/ui/show_sidebar";
    public const string BOOL_SHOW_BOTTOM_BAR = PATH_SHOTBETTER_PREFS + "/ui/show_bottom_bar";
    
    // Defaults for people grouping.  The live values live in the people
    // config keys and are snapshotted into People.ClusteringSettings.
    public const int DEFAULT_PEOPLE_MIN_NEW_PERSON_PHOTOS = 4;
    public const double DEFAULT_PEOPLE_ASSIGN_THRESHOLD = 0.45;
    public const double DEFAULT_PEOPLE_UNNAMED_MERGE_THRESHOLD = 0.55;
    
    public const double SLIDESHOW_DELAY_MAX = 30.0;
    public const double SLIDESHOW_DELAY_MIN = 1.0;
    public const double SLIDESHOW_DELAY_DEFAULT = 3.0;
    public const double SLIDESHOW_TRANSITION_DELAY_MAX = 1.0;
    public const double SLIDESHOW_TRANSITION_DELAY_MIN = 0.1;
    public const double SLIDESHOW_TRANSITION_DELAY_DEFAULT = 0.3;
    public const int WIDTH_DEFAULT = 1024;
    public const int HEIGHT_DEFAULT = 768;
    public const int SIDEBAR_MIN_POSITION = 180;
    public const int SIDEBAR_MAX_POSITION = 1000;
    public const string DEFAULT_BG_COLOR = "#444";
    public const int NO_VIDEO_INTERPRETER_STATE = -1;
    
    private const uint BLACK_THRESHOLD = 40000;
    private const string DARK_SELECTED_COLOR = "#0AD";
    private const string LIGHT_SELECTED_COLOR = "#2DF";
    private const string DARK_UNSELECTED_COLOR = "#000";
    private const string LIGHT_UNSELECTED_COLOR = "#FFF";
    private const string DARK_BORDER_COLOR = "#666";
    private const string LIGHT_BORDER_COLOR = "#AAA";
    private const string DARK_UNFOCUSED_SELECTED_COLOR = "#6fc4dd";
    private const string LIGHT_UNFOCUSED_SELECTED_COLOR = "#99efff";
    
    private string bg_color = null;
    private string selected_color = null;
    private string unselected_color = null;
    private string unfocused_selected_color = null;
    private string border_color = null;
    
    private static Config instance = null;
    
    private SettingsStore client;
    private GSettingsAdapter gsettings;
    private Gee.Map<string, bool> bool_defaults = new Gee.HashMap<string, bool>();
    private Gee.ArrayList<string>? blocked_folder_cache = null;
    private GLib.Mutex blocked_folder_mutex = GLib.Mutex();

    // Read inside per-item date helpers and comparators; cached so sorting does
    // not take the SettingsStore mutex or parse the key file per comparison.
    private bool? use_file_date_for_undated_cache = null;
    
    public signal void colors_changed();
    
    public signal void external_app_changed();
    
    public signal void bool_changed(string path, bool value);

    public signal void int_changed(string path, int value);
    
    public signal void string_changed(string path, string value);
    
    public signal void double_changed(string path, double value);

    public signal void blocked_folders_changed();
    
    private Config() {
        client = new SettingsStore();

        gsettings = GSettingsAdapter.get_instance();
        
        // register values
        register_bool(BOOL_COMMIT_METADATA_TO_MASTERS, false);
        register_bool(BOOL_AUTO_IMPORT_FROM_LIBRARY, false);
        register_bool(BOOL_USE_FILE_DATE_FOR_UNDATED, false);
        register_bool(BOOL_SEARCH_BAR_VISIBLE, true);
    }
    
    public static Config get_instance() {
        if (instance == null)
            instance = new Config();
        
        return instance;
    }
    
    private void report_read_error(string path, Error err) {
        warning("Unable to read Shotbetter setting %s: %s", path, err.message);
    }
    
    private void report_write_error(string path, Error err) {
        warning("Unable to write Shotbetter setting %s: %s", path, err.message);
    }
    
    private bool unset(string path) {
        try {
            return client.unset(path);
        } catch (Error err) {
            report_read_error(path, err);
            return false;
        }
    }
    
    private bool get_bool(string path, bool def) {
        try {
            if (!client.has(path))
                return def;
            
            return client.get_bool(path);
        } catch (Error err) {
            report_read_error(path, err);
            
            return def;
        }
    }
    
    private bool set_bool(string path, bool value) {
        try {
            client.set_bool(path, value);

            if (path == BOOL_USE_FILE_DATE_FOR_UNDATED)
                use_file_date_for_undated_cache = value;

            bool_changed(path, value);
            
            return true;
        } catch (Error err) {
            report_write_error(path, err);
            
            return false;
        }
    }
    
    private bool is_registered_bool(string path) {
        return bool_defaults.has_key(path);
    }
    
    private bool get_registered_bool(string path) {
        assert(is_registered_bool(path));
        
        return get_bool(path, bool_defaults.get(path));
    }
    
    private void register_bool(string path, bool def) {
        bool_defaults.set(path, def);
    }
    
    private int get_int(string path, int def) {
        try {
            if (!client.has(path))
                return SettingsRules.resolve_int(false, 0, def);
            
            int value = client.get_int(path);
            
            return SettingsRules.resolve_int(true, value, def);
        } catch (GLib.Error err) {
            report_read_error(path, err);
            
            return def;
        } 
    }
    
    private bool set_int(string path, int value) {
        try {
            client.set_int(path, value);

            int_changed(path, value);
            
            return true;
        } catch (GLib.Error err) {
            report_write_error(path, err);
            
            return false;
        }
    }
    
    private double get_double(string path, double def) {
        try {
            if (!client.has(path))
                return SettingsRules.resolve_double(false, 0.0, def);
            
            double value = client.get_double(path);
            
            return SettingsRules.resolve_double(true, value, def);
        } catch (GLib.Error err) {
            report_read_error(path, err);
            
            return def;
        } 
    }
    
    private bool set_double(string path, double value) {
        try {
            client.set_double(path, value);

            double_changed(path, value);
            
            return true;
        } catch (GLib.Error err) {
            report_write_error(path, err);
            
            return false;
        }
    }
    
    private string? get_string(string path, string? def = null) {
        try {
            if (!client.has(path))
                return def;
            
            string stored = client.get_string(path);
            
            return is_string_empty(stored) ? null : stored;
        } catch (Error err) {
            report_read_error(path, err);
            
            return def;
        }
    }

    private bool set_string(string path, string value) {
        try {
            client.set_string(path, value);
            
            string_changed(path, value);
            
            return true;
        } catch (Error err) {
            report_write_error(path, err);
            
            return false;
        }
    }

    public bool clear_flickr_auth_token() {
        return set_flickr_auth_token("");
    }

    public bool set_flickr_auth_token(string token) {
    	return set_string("/apps/shotbetter/sharing/flickr/auth_token", token);
    }

    public string? get_flickr_auth_token() {
            string stored_value = get_string("/apps/shotbetter/sharing/flickr/auth_token");
            return (stored_value != "") ? stored_value : null;
    }

    public bool clear_flickr_username() {
        return set_flickr_username("");
    }

    public bool set_flickr_username(string username) {
		return set_string("/apps/shotbetter/sharing/flickr/username", username);
    }

    public string? get_flickr_username() {
        string stored_value = get_string("/apps/shotbetter/sharing/flickr/username");
        return (stored_value != "") ? stored_value : null;
    }

    public bool set_flickr_default_size(int sizecode) {
        return set_int("/apps/shotbetter/sharing/flickr/default_size", sizecode + 1);
    }

    public int get_flickr_default_size() {
        return get_int("/apps/shotbetter/sharing/flickr/default_size", 2) - 1;
    }

    public bool set_flickr_visibility(int viscode) {
        return set_int("/apps/shotbetter/sharing/flickr/visibility", viscode + 1);
    }

    public int get_flickr_visibility() {
        return get_int("/apps/shotbetter/sharing/flickr/visibility", 1) - 1;
    }

    public bool set_last_used_service(string service_name) {
        return set_string("/apps/shotbetter/sharing/last_used_service", service_name);
    }

    public string get_last_used_service() {
        return get_string("/apps/shotbetter/sharing/last_used_service");
    }

    public bool set_picasa_default_size(int default_size) {
        return set_int("/apps/shotbetter/sharing/picasa/default_size", default_size + 1);
    }

    public int get_picasa_default_size() {
        return get_int("/apps/shotbetter/sharing/picasa/default_size", 3) - 1;
    }
    
    public static string? clean_plugin_id(string id) {
        string cleaned = id.replace("/", "_");
        cleaned = cleaned.strip();
        
        return !is_string_empty(cleaned) ? cleaned : null;
    }
    
    private static string make_plugin_path(string domain, string id, string key) {
        string? cleaned_id = clean_plugin_id(id);
        if (cleaned_id == null)
            cleaned_id = "default";
        
        return "%s/%s/%s/%s".printf(PATH_SHOTBETTER, domain, cleaned_id, key);
    }
    
    public bool get_plugin_bool(string domain, string id, string key, bool def) {
        return get_bool(make_plugin_path(domain, id, key), def);
    }
    
    public void set_plugin_bool(string domain, string id, string key, bool val) {
        set_bool(make_plugin_path(domain, id, key), val);
    }
    
    public int get_plugin_int(string domain, string id, string key, int def) {
        return get_int(make_plugin_path(domain, id, key), def);
    }
    
    public void set_plugin_int(string domain, string id, string key, int val) {
        set_int(make_plugin_path(domain, id, key), val);
    }
    
    public string? get_plugin_string(string domain, string id, string key, string? def) {
        return get_string(make_plugin_path(domain, id, key), def);
    }
    
    public void set_plugin_string(string domain, string id, string key, string? val) {
        set_string(make_plugin_path(domain, id, key), val);
    }
    
    public double get_plugin_double(string domain, string id, string key, double def) {
        return get_double(make_plugin_path(domain, id, key), def);
    }
    
    public void set_plugin_double(string domain, string id, string key, double val) {
        set_double(make_plugin_path(domain, id, key), val);
    }
    
    public void unset_plugin_key(string domain, string id, string key) {
        unset(make_plugin_path(domain, id, key));
    }
    
    public bool is_plugin_enabled(string id, bool def) {
        return get_bool("/apps/shotbetter/plugins/%s/enabled".printf(clean_plugin_id(id)), def);
    }
    
    public void set_plugin_enabled(string id, bool enabled) {
        set_bool("/apps/shotbetter/plugins/%s/enabled".printf(clean_plugin_id(id)), enabled);
    }
    
    public bool set_printing_content_layout(int layout_code) {
        return set_int("/apps/shotbetter/printing/content_layout", layout_code + 1);
    }

    public int get_printing_content_layout() {
        return get_int("/apps/shotbetter/printing/content_layout", 1) - 1;
    }

    public bool set_printing_content_ppi(int content_ppi) {
        return set_int("/apps/shotbetter/printing/content_ppi", content_ppi);
    }

    public int get_printing_content_ppi() {
        return get_int("/apps/shotbetter/printing/content_ppi", 600);
    }

    public bool set_printing_content_width(double content_width) {
        return set_double("/apps/shotbetter/printing/content_width", content_width);
    }

    public double get_printing_content_width() {
        return get_double("/apps/shotbetter/printing/content_width", 7.0);
    }

    public bool set_printing_content_height(double content_height) {
        return set_double("/apps/shotbetter/printing/content_height", content_height);
    }

    public double get_printing_content_height() {
        return get_double("/apps/shotbetter/printing/content_height", 5.0);
    }

    public bool set_printing_content_units(int units_code) {
        return set_int("/apps/shotbetter/printing/content_units", units_code + 1);
    }

    public int get_printing_content_units() {
        return get_int("/apps/shotbetter/printing/content_units", 1) - 1;
    }

    public bool set_printing_size_selection(int size_code) {
        return set_int("/apps/shotbetter/printing/size_selection", size_code + 1);
    }

    public int get_printing_size_selection() {
        return get_int("/apps/shotbetter/printing/size_selection", 1) - 1;
    }

    public bool set_image_per_page_selection(int image_per_page) {
        return set_int("/apps/shotbetter/printing/image_per_page_selection", image_per_page + 1);
    }

    public int get_image_per_page_selection() {
        return get_int("/apps/shotbetter/printing/image_per_page_selection", 1) - 1;
    }

    public bool set_printing_match_aspect_ratio(bool match_aspect_ratio) {
        return set_bool("/apps/shotbetter/printing/match_aspect_ratio", match_aspect_ratio);
    }

    public bool get_printing_match_aspect_ratio() {
        return get_bool("/apps/shotbetter/printing/match_aspect_ratio", true);
    }

    public bool set_printing_print_titles(bool print_titles) {
        return set_bool("/apps/shotbetter/printing/print_titles", print_titles);
    }

    public bool get_printing_print_titles() {
        return get_bool("/apps/shotbetter/printing/print_titles", true);
    }

    public bool set_printing_print_titles_font(string font_name) {
        return set_string("/apps/shotbetter/printing/print_titles_font", font_name);
    }

    public string get_printing_print_titles_font() {
        return get_string("/apps/shotbetter/printing/print_titles_font", "Sans Bold 12");
    }

    public bool set_display_basic_properties(bool display) {
        return set_bool("/apps/shotbetter/preferences/ui/display_basic_properties", display);
    }

    public bool get_display_basic_properties() {
        return get_bool("/apps/shotbetter/preferences/ui/display_basic_properties", true);
    }
    
    public bool set_display_search_bar(bool display) {
        return set_bool(BOOL_SEARCH_BAR_VISIBLE, display);
    }
    
    public bool get_display_search_bar() {
        return get_bool(BOOL_SEARCH_BAR_VISIBLE, true);
    }
    
    public Gee.List<string> get_blocked_folders() {
        Gee.ArrayList<string> result = new Gee.ArrayList<string>();
        lock (blocked_folder_mutex) {
            if (blocked_folder_cache == null) {
                blocked_folder_cache = new Gee.ArrayList<string>();
                
                string? stored = get_string(STRING_BLOCKED_FOLDERS);
                if (stored != null) {
                    foreach (string line in stored.split("\n")) {
                        string path = line.strip();
                        if (!is_string_empty(path))
                            blocked_folder_cache.add(path);
                    }
                }
            }
            result.add_all(blocked_folder_cache);
        }
        
        return result;
    }
    
    public bool set_blocked_folders(Gee.Collection<string> folders) {
        Gee.ArrayList<string> paths = new Gee.ArrayList<string>();
        StringBuilder text = new StringBuilder();
        
        foreach (string folder in folders) {
            string path = folder.strip();
            if (is_string_empty(path) || paths.contains(path))
                continue;
            
            if (text.len > 0)
                text.append("\n");
            text.append(path);
            paths.add(path);
        }
        
        if (!set_string(STRING_BLOCKED_FOLDERS, text.str))
            return false;
        
        lock (blocked_folder_mutex)
            blocked_folder_cache = paths;
        BlockedFoldersFilter.get_instance().refresh();
        blocked_folders_changed();
        
        return true;
    }
    
    public bool add_blocked_folder(string path) {
        Gee.ArrayList<string> folders = new Gee.ArrayList<string>();
        folders.add_all(get_blocked_folders());
        folders.add(path);
        
        return set_blocked_folders(folders);
    }
    
    public bool remove_blocked_folder(string path) {
        Gee.ArrayList<string> folders = new Gee.ArrayList<string>();
        foreach (string folder in get_blocked_folders()) {
            if (folder != path)
                folders.add(folder);
        }
        
        return set_blocked_folders(folders);
    }
    
    public Gee.List<string> get_sidebar_order() {
        Gee.ArrayList<string> order = new Gee.ArrayList<string>();
        
        string? stored = get_string(STRING_SIDEBAR_ORDER);
        if (stored != null) {
            foreach (string item in stored.split(";")) {
                string key = item.strip();
                if (!is_string_empty(key) && !order.contains(key))
                    order.add(key);
            }
        }
        
        return order;
    }
    
    public bool set_sidebar_order(Gee.Collection<string> order) {
        Gee.ArrayList<string> keys = new Gee.ArrayList<string>();
        StringBuilder text = new StringBuilder();
        
        foreach (string key in order) {
            string stripped = key.strip();
            if (is_string_empty(stripped) || keys.contains(stripped))
                continue;
            
            if (text.len > 0)
                text.append(";");
            text.append(stripped);
            keys.add(stripped);
        }
        
        return set_string(STRING_SIDEBAR_ORDER, text.str);
    }
    
    public Gee.Set<string> get_sidebar_hidden() {
        Gee.HashSet<string> hidden = new Gee.HashSet<string>();
        
        string? stored = get_string(STRING_SIDEBAR_HIDDEN);
        if (stored != null) {
            foreach (string item in stored.split(";")) {
                string key = item.strip();
                if (!is_string_empty(key))
                    hidden.add(key);
            }
        }
        
        return hidden;
    }
    
    public bool set_sidebar_hidden(Gee.Collection<string> hidden) {
        Gee.ArrayList<string> keys = new Gee.ArrayList<string>();
        StringBuilder text = new StringBuilder();
        
        foreach (string key in hidden) {
            string stripped = key.strip();
            if (is_string_empty(stripped) || keys.contains(stripped))
                continue;
            
            if (text.len > 0)
                text.append(";");
            text.append(stripped);
            keys.add(stripped);
        }
        
        return set_string(STRING_SIDEBAR_HIDDEN, text.str);
    }
    
    public bool get_show_sidebar() {
        return get_bool(BOOL_SHOW_SIDEBAR, true);
    }
    
    public bool set_show_sidebar(bool show) {
        return set_bool(BOOL_SHOW_SIDEBAR, show);
    }
    
    public bool get_show_bottom_bar() {
        return get_bool(BOOL_SHOW_BOTTOM_BAR, true);
    }
    
    public bool set_show_bottom_bar(bool show) {
        return set_bool(BOOL_SHOW_BOTTOM_BAR, show);
    }
    
    public bool is_file_blocked(File file) {
        foreach (string path in get_blocked_folders()) {
            File folder = File.new_for_path(path);
            if (file.equal(folder) || file.has_prefix(folder))
                return true;
        }
        
        return false;
    }

    /**
     * SQL fragment excluding photos under configured blocked folders for a
     * query that exposes the photo filename expression (for example
     * "ph.filename").  Uses the same prefix semantics as is_file_blocked() and
     * is safe to build from a worker thread because the folder list is cached
     * under a mutex.
     */
    public string blocked_folder_sql_condition(string filename_expression) {
        return BlockedFolderPaths.sql_condition(filename_expression,
            get_blocked_folders());
    }

    /**
     * SQL predicate matching photos under configured blocked folders.  Paired
     * with blocked_folder_sql_condition(), which excludes them from queries.
     * Safe to build from a worker thread.
     */
    public string blocked_folder_match_condition(string filename_expression) {
        return BlockedFolderPaths.sql_blocked_condition(filename_expression,
            get_blocked_folders());
    }

    public bool set_display_extended_properties(bool display) {
        return set_bool("/apps/shotbetter/preferences/ui/display_extended_properties", display);
    }

    public bool get_display_extended_properties() {
        return get_bool("/apps/shotbetter/preferences/ui/display_extended_properties", false);
    }

    public bool set_display_photo_titles(bool display) {
        return set_bool("/apps/shotbetter/preferences/ui/display_photo_titles", display);
    }

    public bool get_display_photo_titles() {
        return get_bool("/apps/shotbetter/preferences/ui/display_photo_titles", false);
    }
    
    public bool get_display_photo_tags() {
        return get_bool("/apps/shotbetter/preferences/ui/display_photo_tags", true);
    }
    
    public bool set_display_photo_tags(bool display) {
        return set_bool("/apps/shotbetter/preferences/ui/display_photo_tags", display);
    }

    public bool get_display_photo_ratings() {
        return get_bool("/apps/shotbetter/preferences/ui/display_photo_ratings", true);
    }
    
    public bool set_display_photo_ratings(bool display) {
        return set_bool("/apps/shotbetter/preferences/ui/display_photo_ratings", display);
    }
    
    public bool set_slideshow_delay(double delay) {
        return set_double("/apps/shotbetter/preferences/slideshow/delay", delay);
    }

    public double get_slideshow_delay() {
        return get_double("/apps/shotbetter/preferences/slideshow/delay", SLIDESHOW_DELAY_DEFAULT).clamp(
            SLIDESHOW_DELAY_MIN, SLIDESHOW_DELAY_MAX);
    }
    
    public bool set_slideshow_transition_delay(double delay) {
        return set_double("/apps/shotbetter/preferences/slideshow_transition/delay", delay);
    }

    public double get_slideshow_transition_delay() {
        return get_double("/apps/shotbetter/preferences/slideshow_transition/delay", SLIDESHOW_TRANSITION_DELAY_DEFAULT).clamp(
            SLIDESHOW_TRANSITION_DELAY_MIN, SLIDESHOW_TRANSITION_DELAY_MAX);
    }
    
    public bool set_slideshow_transition_effect_id(string id) {
        return set_string("/apps/shotbetter/preferences/slideshow_transition/name", id);
    }
    
    public string get_slideshow_transition_effect_id() {
        return get_string("/apps/shotbetter/preferences/slideshow_transition/name", TransitionEffectsManager.NULL_EFFECT_ID);
    }

    public void get_library_window_state(out bool maximize, out Dimensions dimensions) {
        maximize = get_bool("/apps/shotbetter/preferences/window/library_maximize", false);
        dimensions = Dimensions(get_int("/apps/shotbetter/preferences/window/library_width", WIDTH_DEFAULT),
            get_int("/apps/shotbetter/preferences/window/library_height", HEIGHT_DEFAULT));

    }

    public bool set_library_window_state(bool maximize, Dimensions dimensions) {
        return set_bool("/apps/shotbetter/preferences/window/library_maximize", maximize)
            && set_int("/apps/shotbetter/preferences/window/library_width", dimensions.width)
            && set_int("/apps/shotbetter/preferences/window/library_height", dimensions.height);
    }

    public void get_direct_window_state(out bool maximize, out Dimensions dimensions) {
        maximize = get_bool("/apps/shotbetter/preferences/window/direct_maximize", false);
        dimensions = Dimensions(get_int("/apps/shotbetter/preferences/window/direct_width", WIDTH_DEFAULT),
            get_int("/apps/shotbetter/preferences/window/direct_height", HEIGHT_DEFAULT));

    }

    public bool set_direct_window_state(bool maximize, Dimensions dimensions) {
        return set_bool("/apps/shotbetter/preferences/window/direct_maximize", maximize)
            && set_int("/apps/shotbetter/preferences/window/direct_width", dimensions.width)
            && set_int("/apps/shotbetter/preferences/window/direct_height", dimensions.height);
    }

    public int get_sidebar_position() {
        return get_int("/apps/shotbetter/preferences/window/pane_position", SIDEBAR_MIN_POSITION).clamp(SIDEBAR_MIN_POSITION, SIDEBAR_MAX_POSITION);
    }
    
    public bool set_sidebar_position(int position) {
        return set_int("/apps/shotbetter/preferences/window/pane_position", position);
    }

    public bool get_events_sort_ascending() {
        return get_bool(BOOL_SORT_EVENTS_ASCENDING, false);
    }
    
    public bool set_events_sort_ascending(bool sort) {
        return set_bool(BOOL_SORT_EVENTS_ASCENDING, sort);
    }

    public bool get_show_face_boxes() {
        return get_bool("/apps/shotbetter/preferences/ui/show_face_boxes", false);
    }
    
    public bool set_show_face_boxes(bool show) {
        return set_bool("/apps/shotbetter/preferences/ui/show_face_boxes", show);
    }
    
    public bool get_show_photo_text() {
        return get_bool("/apps/shotbetter/preferences/ui/show_photo_text", false);
    }
    
    public bool set_show_photo_text(bool show) {
        return set_bool("/apps/shotbetter/preferences/ui/show_photo_text", show);
    }
    
    public bool get_show_ocr_text_branch() {
        return get_bool("/apps/shotbetter/preferences/ui/show_ocr_text_branch", false);
    }
    
    public bool set_show_ocr_text_branch(bool show) {
        return set_bool("/apps/shotbetter/preferences/ui/show_ocr_text_branch", show);
    }
    
    public bool get_show_ocr_boxes() {
        return get_bool("/apps/shotbetter/preferences/ui/show_ocr_boxes", false);
    }
    
    public bool set_show_ocr_boxes(bool show) {
        return set_bool("/apps/shotbetter/preferences/ui/show_ocr_boxes", show);
    }
    
    /**
     * Minimum line confidence (0..1) shown in the Text panel and used by OCR
     * search.  Zero keeps every recognized line.
     */
    public double get_ocr_min_confidence() {
        return get_double("/apps/shotbetter/analysis/ocr/min_confidence", 0.0).clamp(
            0.0, 1.0);
    }
    
    public bool set_ocr_min_confidence(double confidence) {
        return set_double("/apps/shotbetter/analysis/ocr/min_confidence",
            confidence.clamp(0.0, 1.0));
    }
    
    /**
     * Queue screenshot-like imports before other photos during automatic OCR.
     */
    public bool get_ocr_prefer_screenshots() {
        return get_bool("/apps/shotbetter/analysis/ocr/prefer_screenshots", false);
    }
    
    public bool set_ocr_prefer_screenshots(bool prefer) {
        return set_bool("/apps/shotbetter/analysis/ocr/prefer_screenshots", prefer);
    }
    
    public bool get_people_show_hidden() {
        return get_bool("/apps/shotbetter/people/show_hidden", false);
    }
    
    public bool set_people_show_hidden(bool show) {
        return set_bool("/apps/shotbetter/people/show_hidden", show);
    }
    
    /**
     * Minimum number of distinct photos an unnamed cluster needs before it is
     * stored as a new automatic person during a grouping pass.  Faces below
     * the threshold stay unassigned instead of producing one-person tiles.
     */
    public int get_people_min_new_person_photos() {
        return get_int("/apps/shotbetter/people/min_new_person_photos",
            DEFAULT_PEOPLE_MIN_NEW_PERSON_PHOTOS).clamp(1, 50);
    }
    
    public bool set_people_min_new_person_photos(int photos) {
        return set_int("/apps/shotbetter/people/min_new_person_photos",
            photos.clamp(1, 50));
    }
    
    /**
     * Similarity required to assign a face to an existing person (and to merge
     * faces during the batch pass).  The default keeps the historical 0.45.
     */
    public double get_people_assign_threshold() {
        return get_double("/apps/shotbetter/people/assign_threshold",
            DEFAULT_PEOPLE_ASSIGN_THRESHOLD).clamp(0.0, 1.0);
    }
    
    public bool set_people_assign_threshold(double threshold) {
        return set_double("/apps/shotbetter/people/assign_threshold",
            threshold.clamp(0.0, 1.0));
    }
    
    /**
     * Higher similarity used when consolidating existing unnamed people after
     * the batch pass.  Merging whole people is more destructive than assigning
     * a single face, so this is deliberately above the assignment threshold.
     */
    public double get_people_unnamed_merge_threshold() {
        return get_double("/apps/shotbetter/people/unnamed_merge_threshold",
            DEFAULT_PEOPLE_UNNAMED_MERGE_THRESHOLD).clamp(0.0, 1.0);
    }
    
    public bool set_people_unnamed_merge_threshold(double threshold) {
        return set_double("/apps/shotbetter/people/unnamed_merge_threshold",
            threshold.clamp(0.0, 1.0));
    }
    
    public bool get_albums_show_multiple_images() {
        return get_bool(BOOL_ALBUMS_SHOW_MULTIPLE_IMAGES, true);
    }

    public bool set_albums_show_multiple_images(bool show) {
        return set_bool(BOOL_ALBUMS_SHOW_MULTIPLE_IMAGES, show);
    }

    public void get_library_photos_sort(out bool sort_order, out int sort_by) {
        sort_order = get_bool("/apps/shotbetter/preferences/ui/library_photos_sort_ascending", false);
        sort_by = get_int("/apps/shotbetter/preferences/ui/library_photos_sort_by", MediaPage.SortBy.EXPOSURE_DATE);
        sort_by = sort_by.clamp(MediaPage.SortBy.MIN, MediaPage.SortBy.MAX);
    }
    
    public bool set_library_photos_sort(bool sort_order, int sort_by) {
        return set_bool("/apps/shotbetter/preferences/ui/library_photos_sort_ascending", sort_order) &&
             set_int("/apps/shotbetter/preferences/ui/library_photos_sort_by", sort_by);
    }

    public void get_event_photos_sort(out bool sort_order, out int sort_by) {
        sort_order = get_bool("/apps/shotbetter/preferences/ui/event_photos_sort_ascending", true);
        sort_by = get_int("/apps/shotbetter/preferences/ui/event_photos_sort_by", MediaPage.SortBy.EXPOSURE_DATE);
        sort_by = sort_by.clamp(MediaPage.SortBy.MIN, MediaPage.SortBy.MAX);
    }
    
    public bool set_event_photos_sort(bool sort_order, int sort_by) {
        return set_bool("/apps/shotbetter/preferences/ui/event_photos_sort_ascending", sort_order) &&
             set_int("/apps/shotbetter/preferences/ui/event_photos_sort_by", sort_by);
    }

    public bool get_24_hr_time() {
        return get_bool("/apps/shotbetter/preferences/ui/twentyfour_hr_time",
            is_twentyfour_hr_time_system());
    }
    
    public bool set_24_hr_time(bool twentyfour_hr_time) {
        return set_bool("/apps/shotbetter/preferences/ui/twentyfour_hr_time", twentyfour_hr_time);
    }

    public bool get_keep_relativity() {
        return get_bool("/apps/shotbetter/preferences/ui/keep_relativity", true);
    }
    
    public bool set_keep_relativity(bool keep_relativity) {
        return set_bool("/apps/shotbetter/preferences/ui/keep_relativity", keep_relativity);
    }

    public bool get_modify_originals() {
        return get_bool("/apps/shotbetter/preferences/ui/modify_originals", false);
    }
    
    public bool set_modify_originals(bool modify_originals) {
        return set_bool("/apps/shotbetter/preferences/ui/modify_originals", modify_originals);
    }

    public bool set_video_interpreter_state_cookie(int state_cookie) {
        return set_int("/apps/shotbetter/video/interpreter_state_cookie", state_cookie);
    }

    public int get_video_interpreter_state_cookie() {
        return get_int("/apps/shotbetter/video/interpreter_state_cookie", NO_VIDEO_INTERPRETER_STATE);
    }

    public string? get_background() {
        try {
            if (gsettings.does_schema_have_key(GSettingsAdapter.DESKTOP_BACKGROUND_SCHEMA_NAME,
                GSettingsAdapter.DESKTOP_BACKGROUND_URI_KEY_NAME)) {
                string background_uri = gsettings.get_string(
                    GSettingsAdapter.DESKTOP_BACKGROUND_SCHEMA_NAME,
                    GSettingsAdapter.DESKTOP_BACKGROUND_URI_KEY_NAME);

                if (background_uri != null && background_uri.has_prefix("file://"))
                    return background_uri.substring(7, -1);
            }
        } catch (ConfigurationError err) {
            debug("couldn't get desktop background URI via GSettings: " + err.message + ".");
        }

        return null;
    }

    public bool set_background(string filename) {
        try {
            gsettings.set_string(GSettingsAdapter.DESKTOP_BACKGROUND_SCHEMA_NAME,
                GSettingsAdapter.DESKTOP_BACKGROUND_URI_KEY_NAME, "file://" + filename);
            gsettings.set_string(GSettingsAdapter.DESKTOP_BACKGROUND_SCHEMA_NAME,
                GSettingsAdapter.DESKTOP_BACKGROUND_MODE_KEY_NAME, "zoom");
            return true;
        } catch (ConfigurationError err) {
            warning("couldn't set desktop background URI via GSettings: " + err.message + ".");
            return false;
        }
    }

    public bool get_show_welcome_dialog() {
        return get_bool("/apps/shotbetter/preferences/ui/show_welcome_dialog", true);
    }
    
    public bool set_show_welcome_dialog(bool show) {
        return set_bool("/apps/shotbetter/preferences/ui/show_welcome_dialog", show);
    }

    public bool set_photo_thumbnail_scale(int scale) {
        return set_int("/apps/shotbetter/preferences/ui/photo_thumbnail_scale", scale);
    }

    public int get_photo_thumbnail_scale() {
        return get_int("/apps/shotbetter/preferences/ui/photo_thumbnail_scale",
            Thumbnail.DEFAULT_SCALE).clamp(
            Thumbnail.MIN_SCALE, Thumbnail.MAX_SCALE);
    }

    private void get_colors() {
        bg_color = get_string("/apps/shotbetter/preferences/ui/background_color", DEFAULT_BG_COLOR);
        
        if (!is_color_parsable(bg_color))
            bg_color = DEFAULT_BG_COLOR;

        set_text_colors(parse_color(bg_color));
    }

    public Gdk.Color get_bg_color() {
        if (is_string_empty(bg_color))
            get_colors();

        return parse_color(bg_color);
    }

    public Gdk.Color get_selected_color(bool in_focus = true) {
        if (in_focus) {
            if (is_string_empty(selected_color))
                get_colors();

            return parse_color(selected_color);
        } else {
            if (is_string_empty(unfocused_selected_color))
                get_colors();

            return parse_color(unfocused_selected_color);
        }
    }
    
    public Gdk.Color get_unselected_color() {
        if (is_string_empty(unselected_color))
            get_colors();

        return parse_color(unselected_color);
    }

    public Gdk.Color get_border_color() {
        if (is_string_empty(border_color))
            get_colors();

        return parse_color(border_color);
    }

    private void set_text_colors(Gdk.Color bg_color) {
        // since bg color is greyscale, we only need to compare the red value to the threshold,
        // which determines whether the background is dark enough to need light text and selection
        // colors or vice versa
        if (bg_color.red > BLACK_THRESHOLD) {
            selected_color = DARK_SELECTED_COLOR;
            unselected_color = DARK_UNSELECTED_COLOR;
            unfocused_selected_color = DARK_UNFOCUSED_SELECTED_COLOR;
            border_color = DARK_BORDER_COLOR;
        } else {
            selected_color = LIGHT_SELECTED_COLOR;
            unselected_color = LIGHT_UNSELECTED_COLOR;
            unfocused_selected_color = LIGHT_UNFOCUSED_SELECTED_COLOR;
            border_color = LIGHT_BORDER_COLOR;
        }
    }
    
    public void set_bg_color(Gdk.Color color) {
        bg_color = color.to_string();

        set_text_colors(color);

        colors_changed();
    }
    
    public bool commit_bg_color() {
        return set_string(STRING_BG_COLOR, bg_color);
    }

    public const string STRING_CONTENT_SEARCH_SENSITIVITY =
        PATH_SHOTBETTER_PREFS + "/search/content_sensitivity";
    
    public const string STRING_SEARCH_SCOPE =
        PATH_SHOTBETTER_PREFS + "/search/scope";
    
    public string get_search_scope() {
        return get_string(STRING_SEARCH_SCOPE, "everything");
    }
    
    public void set_search_scope(string value) {
        set_string(STRING_SEARCH_SCOPE, value);
        string_changed(STRING_SEARCH_SCOPE, value);
    }
    
    public string get_content_search_sensitivity() {
        return get_string(STRING_CONTENT_SEARCH_SENSITIVITY, "balanced");
    }
    
    public void set_content_search_sensitivity(string value) {
        set_string(STRING_CONTENT_SEARCH_SENSITIVITY, value);
        string_changed(STRING_CONTENT_SEARCH_SENSITIVITY, value);
    }
    
    public bool get_content_search_category_hidden(string label_id) {
        return get_bool("/apps/shotbetter/preferences/search/categories/%s/hidden".printf(
            label_id), false);
    }
    
    public void set_content_search_category_hidden(string label_id, bool hidden) {
        set_bool("/apps/shotbetter/preferences/search/categories/%s/hidden".printf(
            label_id), hidden);
    }
    
    public bool get_content_search_show_hidden_categories() {
        return get_bool("/apps/shotbetter/preferences/search/categories/show_hidden", false);
    }
    
    public void set_content_search_show_hidden_categories(bool show) {
        set_bool("/apps/shotbetter/preferences/search/categories/show_hidden", show);
    }
    
    public string get_import_dir() {
        return get_string(STRING_IMPORT_DIRECTORY, null);
    }
    
    public void set_import_dir(string import_dir) {
        set_string(STRING_IMPORT_DIRECTORY, import_dir);
    }
    
    public string get_external_photo_app() {
        string external_app = get_string("/apps/shotbetter/preferences/editing/external_photo_editor", "");
        
        if (!is_string_empty(external_app))
            return external_app;
        
        Gee.ArrayList<string> preferred_apps = new Gee.ArrayList<string>();
        preferred_apps.add("GIMP");
        
        AppInfo? app = DesktopIntegration.get_default_app_for_mime_types(
            PhotoFileFormat.get_editable_mime_types(), preferred_apps);
        
        return (app != null) ? DesktopIntegration.get_app_open_command(app) : "";
    }
    
    public void set_external_photo_app(string external_photo_app) {
        set_string("/apps/shotbetter/preferences/editing/external_photo_editor",
            external_photo_app);
        external_app_changed();
    }

    public string get_external_raw_app() {
        string external_app = get_string("/apps/shotbetter/preferences/editing/external_raw_editor", "");
        
        if (!is_string_empty(external_app))
            return external_app;
        
        Gee.ArrayList<string> preferred_apps = new Gee.ArrayList<string>();
        preferred_apps.add("UFRaw");
        
        AppInfo? app = DesktopIntegration.get_default_app_for_mime_types(
            PhotoFileFormat.RAW.get_mime_types(), preferred_apps);
        
        return (app != null) ? DesktopIntegration.get_app_open_command(app) : "";
    }

    public void set_external_raw_app(string external_raw_app) {
        set_string("/apps/shotbetter/preferences/editing/external_raw_editor", external_raw_app);
        external_app_changed();
    }
    
    public bool get_auto_import_from_library() {
        return get_registered_bool(BOOL_AUTO_IMPORT_FROM_LIBRARY);
    }
    
    public void set_auto_import_from_library(bool auto_import) {
        set_bool(BOOL_AUTO_IMPORT_FROM_LIBRARY, auto_import);
    }
    
    public bool get_use_file_date_for_undated() {
        if (use_file_date_for_undated_cache == null)
            use_file_date_for_undated_cache =
                get_registered_bool(BOOL_USE_FILE_DATE_FOR_UNDATED);

        return use_file_date_for_undated_cache == true;
    }
    
    public void set_use_file_date_for_undated(bool use_file_date) {
        set_bool(BOOL_USE_FILE_DATE_FOR_UNDATED, use_file_date);
    }
    
    public bool get_commit_metadata_to_masters() {
        return get_registered_bool(BOOL_COMMIT_METADATA_TO_MASTERS);
    }
    
    public void set_commit_metadata_to_masters(bool commit_metadata) {
        set_bool(BOOL_COMMIT_METADATA_TO_MASTERS, commit_metadata);
    }
    
    public string? get_directory_pattern() {
        return (get_string(PATH_SHOTBETTER_PREFS + "/files/directory_pattern", null));
    }

    public bool set_directory_pattern(string s) {
        return set_string(PATH_SHOTBETTER_PREFS + "/files/directory_pattern", s);
    }
    
    public bool unset_directory_pattern() {
        return unset(PATH_SHOTBETTER_PREFS + "/files/directory_pattern");
    }
    
    public string get_directory_pattern_custom() {
        return (get_string(PATH_SHOTBETTER_PREFS + "/files/directory_pattern_custom", ""));
    }

    public bool set_directory_pattern_custom(string s) {
        return set_string(PATH_SHOTBETTER_PREFS + "/files/directory_pattern_custom", s);
    }
    
    public bool get_use_lowercase_filenames() {
        return get_bool(PATH_SHOTBETTER_PREFS + "/files/user_lowercase_filenames", false);
    }
    
    public void set_use_lowercase_filenames(bool b) {
        set_bool(PATH_SHOTBETTER_PREFS + "/files/user_lowercase_filenames", b);
    }
}
