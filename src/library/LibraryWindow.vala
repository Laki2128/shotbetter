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

public class LibraryWindow : AppWindow {
    public const int SIDEBAR_MIN_WIDTH = 200;
    public const int SIDEBAR_MAX_WIDTH = 320;
    
    public static int PAGE_MIN_WIDTH {
        get {
            return Thumbnail.MAX_SCALE + (CheckerboardLayout.COLUMN_GUTTER_PADDING * 2);
        }
    }
    
    public const int SORT_EVENTS_ORDER_ASCENDING = 0;
    public const int SORT_EVENTS_ORDER_DESCENDING = 1;
    
    private const string[] SUPPORTED_MOUNT_SCHEMES = {
        "gphoto2:",
        "disk:",
        "file:"
    };
    
    private const int BACKGROUND_PROGRESS_PULSE_MSEC = 250;
    
    // these values reflect the priority various background operations have when reporting
    // progress to the LibraryWindow progress bar ... higher values give priority to those reports
    private const int STARTUP_SCAN_PROGRESS_PRIORITY =      35;
    private const int REALTIME_UPDATE_PROGRESS_PRIORITY =   40;
    private const int REALTIME_IMPORT_PROGRESS_PRIORITY =   50;
    private const int METADATA_WRITER_PROGRESS_PRIORITY =   30;
    private const int MIMIC_MANAGER_PROGRESS_PRIORITY =     20;
    private const int FACE_PROGRESS_PRIORITY =              14;
    
    // This lists the order of the toplevel items in the sidebar.  New toplevel items should be
    // added here in the position they should appear in the sidebar.  To re-order, simply move
    // the item in this list to a new position.  These numbers should *not* persist anywhere
    // outside the app.
    private enum SidebarRootPosition {
        LIBRARY,
        FAVORITES,
        PLUGIN_VIEWS,
        LAST_IMPORTED,
        CAMERAS,
        IMPORT_QUEUE,
        SAVED_SEARCH,
        EVENTS,
        PEOPLE,
        ALBUMS,
        OCR_TEXT,
        TAGS,
        TRASH,
        OFFLINE
    }
    
    protected enum TargetType {
        URI_LIST,
        MEDIA_LIST
    }
    
    private const Gtk.TargetEntry[] DEST_TARGET_ENTRIES = {
        { "text/uri-list", Gtk.TargetFlags.OTHER_APP, TargetType.URI_LIST },
        { "shotbetter/media-id-atom", Gtk.TargetFlags.SAME_APP, TargetType.MEDIA_LIST }
    };
    
    // special Yorba-selected sidebar background color for standard themes (humanity,
    // clearlooks, etc.); dark themes use the theme's native background color
    public static Gdk.Color SIDEBAR_STANDARD_BG_COLOR = parse_color("#EEE");
    
    // Max brightness value to trigger SIDEBAR_STANDARD_BG_COLOR 
    public const uint16 STANDARD_COMPONENT_MINIMUM = 0xe000;
    
    private class PageLayout : Gtk.VBox {
        private string page_name;
        private Gtk.Toolbar toolbar;
        private Gtk.Widget? header;
        private Page page;
        
        public PageLayout(Page page) {
            page_name = page.get_page_name();
            toolbar = page.get_toolbar();
            this.page = page;
            
            set_homogeneous(false);
            set_spacing(0);
            
            header = page.get_page_header();
            if (header != null) {
                header.show_all();
                pack_start(header, false, false, 0);
            }
            
            pack_start(page, true, true, 0);
            pack_end(toolbar, false, false, 0);
        }
        
        ~PageLayout() {
#if TRACE_DTORS
            debug("DTOR: PageLayout for %s", page_name);
#endif
        }
        
        public void set_toolbar_visible(bool visible) {
            if (toolbar is Gtk.Widget)
                toolbar.visible = visible;
        }
        
        public void set_header_visible(bool visible) {
            if (header != null)
                header.visible = visible;
        }

        public bool keeps_toolbar_in_fullscreen() {
            return page.keeps_toolbar_in_fullscreen();
        }

        public override void destroy() {
            // because Page destroys all its own widgets, need to prevent a double-destroy on
            // the toolbar
            if (toolbar is Gtk.Widget)
                remove(toolbar);
            toolbar = null;
            
            // because the appropriate Branch creates the Page, it is up to it to call destroy,
            // so remove that as well
            if (page is Gtk.Widget)
                remove(page);
            page = null;
            
            base.destroy();
        }
    }

    private string import_dir = Environment.get_home_dir();

    private Gtk.VPaned sidebar_paned = new Gtk.VPaned();
    private Gtk.HPaned client_paned = new Gtk.HPaned();
    private Gtk.Frame bottom_frame = new Gtk.Frame(null);
    
    private Gtk.ActionGroup common_action_group = new Gtk.ActionGroup("LibraryWindowGlobalActionGroup");
    
    private OneShotScheduler properties_scheduler = null;
    private bool notify_library_is_home_dir = true;
    
    // Sidebar tree and roots (ordered by SidebarRootPosition)
    private Sidebar.Tree sidebar_tree;
    private Library.Branch library_branch = new Library.Branch();
    private Tags.Branch tags_branch = new Tags.Branch();
    private Library.TrashBranch trash_branch = new Library.TrashBranch();
    private Events.Branch events_branch = new Events.Branch();
    private People.Branch people_branch = new People.Branch();
    private Gee.HashMap<int64?, People.PersonPage> person_pages =
        new Gee.HashMap<int64?, People.PersonPage>(Int64Keys.hash, Int64Keys.equal);
    private Albums.Branch albums_branch = new Albums.Branch();
    private Library.OcrTextBranch ocr_text_branch = new Library.OcrTextBranch();
    private Library.OfflineBranch offline_branch = new Library.OfflineBranch();
    private Library.FavoritesBranch favorites_branch = new Library.FavoritesBranch();
    private Gee.HashMap<string, PluginViewBranch> plugin_view_branches =
        new Gee.HashMap<string, PluginViewBranch>();
    private Library.LastImportBranch last_import_branch = new Library.LastImportBranch();
    private Library.ImportQueueBranch import_queue_branch = new Library.ImportQueueBranch();
    private Camera.Branch camera_branch = new Camera.Branch();
    private Searches.Branch saved_search_branch = new Searches.Branch();
    
    private Gee.HashMap<Page, Sidebar.Entry> page_map = new Gee.HashMap<Page, Sidebar.Entry>();
    private Gee.HashMap<Sidebar.Branch, string> sidebar_branch_keys =
        new Gee.HashMap<Sidebar.Branch, string>();
    private Gee.HashMap<string, Sidebar.Branch> sidebar_branches =
        new Gee.HashMap<string, Sidebar.Branch>();
    private Gee.ArrayList<string> sidebar_branch_order = new Gee.ArrayList<string>();
    private Gee.HashMap<string, int> sidebar_branch_positions = new Gee.HashMap<string, int>();
    private Gee.HashSet<string> hidden_sidebar_keys = new Gee.HashSet<string>();
    private bool browser_fullscreen = false;
    
    // Dynamically added/removed pages
    private Gee.HashMap<Page, PageLayout> page_layouts = new Gee.HashMap<Page, PageLayout>();
    private LibraryPhotoPage photo_page = null;
    private Library.VideoPlayerPage? video_page = null;
    private Page? video_return_page = null;
    private File? video_temp_file = null;
    
    // this is to keep track of cameras which initiate the app
    private static Gee.HashSet<string> initial_camera_uris = new Gee.HashSet<string>();
    
    private bool is_search_toolbar_visible = true;
    private bool is_sidebar_visible = true;
    private bool is_bottom_bar_visible = true;
    private bool updating_ocr_text_toggle = false;
    
    // Want to instantiate this in the constructor rather than here because the search bar has its
    // own UIManager which will suck up the accelerators, and we want them to be associated with
    // AppWindows instead.
    private SearchFilterActions search_actions = new SearchFilterActions();
    private SearchFilterToolbar search_toolbar;
    
    private Gtk.VBox top_section = new Gtk.VBox(false, 0);
    private Gtk.Frame background_progress_frame = new Gtk.Frame(null);
    private Gtk.ProgressBar background_progress_bar = new Gtk.ProgressBar();
    private bool background_progress_displayed = false;
    
    private BasicProperties basic_properties = new BasicProperties();
    private ExtendedPropertiesWindow extended_properties;
    
    private Gtk.Notebook notebook = new Gtk.Notebook();
    private Gtk.HPaned content_paned = new Gtk.HPaned();
    private Gtk.Box layout = new Gtk.VBox(false, 0);
    
    private int current_progress_priority = 0;
    private uint background_progress_pulse_id = 0;
    
    public LibraryWindow(ProgressMonitor progress_monitor) {
        // prep sidebar and add roots
        sidebar_tree = new Sidebar.Tree(DEST_TARGET_ENTRIES, Gdk.DragAction.ASK,
            external_drop_handler);
        
        sidebar_tree.page_created.connect(on_page_created);
        sidebar_tree.destroying_page.connect(on_destroying_page);
        sidebar_tree.entry_selected.connect(on_sidebar_entry_selected);
        sidebar_tree.selected_entry_removed.connect(on_sidebar_selected_entry_removed);
        log_startup_stage("LibraryWindow: sidebar tree");
        
        hidden_sidebar_keys.add_all(Config.get_instance().get_sidebar_hidden());
        
        graft_sidebar_branch("library", library_branch, SidebarRootPosition.LIBRARY);
        graft_sidebar_branch("tags", tags_branch, SidebarRootPosition.TAGS);
        graft_sidebar_branch("trash", trash_branch, SidebarRootPosition.TRASH);
        graft_sidebar_branch("events", events_branch, SidebarRootPosition.EVENTS);
        graft_sidebar_branch("albums", albums_branch, SidebarRootPosition.ALBUMS);
        graft_sidebar_branch("offline", offline_branch, SidebarRootPosition.OFFLINE);
        graft_sidebar_branch("favorites", favorites_branch, SidebarRootPosition.FAVORITES);
        graft_sidebar_branch("last-import", last_import_branch, SidebarRootPosition.LAST_IMPORTED);
        graft_sidebar_branch("import-queue", import_queue_branch, SidebarRootPosition.IMPORT_QUEUE);
        graft_sidebar_branch("cameras", camera_branch, SidebarRootPosition.CAMERAS);
        graft_sidebar_branch("saved-search", saved_search_branch, SidebarRootPosition.SAVED_SEARCH);
        
        Plugins.Notifier.get_instance().pluggable_activation.connect(on_pluggable_activation);
        update_plugin_views();
        update_people_branch();
        update_ocr_text_branch();
        apply_sidebar_order();
        log_startup_stage("LibraryWindow: sidebar branches");
        
        // create and connect extended properties window
        extended_properties = new ExtendedPropertiesWindow(this);
        extended_properties.hide.connect(hide_extended_properties);
        extended_properties.show.connect(show_extended_properties);
        
        properties_scheduler = new OneShotScheduler("LibraryWindow properties",
            on_update_properties_now);
        
        // setup search bar and add its accelerators to the window
        search_toolbar = new SearchFilterToolbar(search_actions);
        
        // create the main layout & start at the Library page
        Library.SidebarEntry library_entry = (Library.SidebarEntry) library_branch.get_root();
        Library.MainPage start_page = (Library.MainPage) library_entry.get_page();
        ensure_page_registered(library_entry, start_page);
        create_layout(start_page);
        log_startup_stage("LibraryWindow: layout");
        
        // settings that should persist between sessions
        load_configuration();
        log_startup_stage("LibraryWindow: load configuration");
        
        foreach (MediaSourceCollection media_sources in MediaCollectionRegistry.get_instance().get_all()) {
            media_sources.trashcan_contents_altered.connect(on_trashcan_contents_altered);
            media_sources.items_altered.connect(on_media_altered);
        }
        
        // set up main window as a drag-and-drop destination (rather than each page; assume
        // a drag and drop is for general library import, which means it goes to library_page)
        Gtk.drag_dest_set(this, Gtk.DestDefaults.ALL, DEST_TARGET_ENTRIES,
            Gdk.DragAction.COPY | Gdk.DragAction.LINK | Gdk.DragAction.ASK);
        
        MetadataWriter.get_instance().progress.connect(on_metadata_writer_progress);
        LibraryPhoto.mimic_manager.progress.connect(on_mimic_manager_progress);
        Analysis.FaceIndexer.get_instance().started.connect(on_face_started);
        Analysis.FaceIndexer.get_instance().progress.connect(on_face_progress);
        Analysis.FaceIndexer.get_instance().finished.connect(on_face_finished);
        
        LibraryMonitor? monitor = LibraryMonitorPool.get_instance().get_monitor();
        if (monitor != null)
            on_library_monitor_installed(monitor);
        
        LibraryMonitorPool.get_instance().monitor_installed.connect(on_library_monitor_installed);
        LibraryMonitorPool.get_instance().monitor_destroyed.connect(on_library_monitor_destroyed);
        
        CameraTable.get_instance().camera_added.connect(on_camera_added);
        CameraTable.get_instance().initialization_failed.connect(on_camera_table_failed);
        People.Notifier.get_instance().changed.connect(on_people_changed);
        log_startup_stage("LibraryWindow: ready");
    }
    
    ~LibraryWindow() {
        sidebar_tree.page_created.disconnect(on_page_created);
        sidebar_tree.destroying_page.disconnect(on_destroying_page);
        sidebar_tree.entry_selected.disconnect(on_sidebar_entry_selected);
        sidebar_tree.selected_entry_removed.disconnect(on_sidebar_selected_entry_removed);
        
        unsubscribe_from_basic_information(get_current_page());

        extended_properties.hide.disconnect(hide_extended_properties);
        extended_properties.show.disconnect(show_extended_properties);
        
        foreach (MediaSourceCollection media_sources in MediaCollectionRegistry.get_instance().get_all()) {
            media_sources.trashcan_contents_altered.disconnect(on_trashcan_contents_altered);
            media_sources.items_altered.disconnect(on_media_altered);
        }
        
        MetadataWriter.get_instance().progress.disconnect(on_metadata_writer_progress);
        LibraryPhoto.mimic_manager.progress.disconnect(on_mimic_manager_progress);
        Analysis.FaceIndexer.get_instance().started.disconnect(on_face_started);
        Analysis.FaceIndexer.get_instance().progress.disconnect(on_face_progress);
        Analysis.FaceIndexer.get_instance().finished.disconnect(on_face_finished);
        
        LibraryMonitor? monitor = LibraryMonitorPool.get_instance().get_monitor();
        if (monitor != null)
            on_library_monitor_destroyed(monitor);
        
        LibraryMonitorPool.get_instance().monitor_installed.disconnect(on_library_monitor_installed);
        LibraryMonitorPool.get_instance().monitor_destroyed.disconnect(on_library_monitor_destroyed);
        
        CameraTable.get_instance().camera_added.disconnect(on_camera_added);
        CameraTable.get_instance().initialization_failed.disconnect(on_camera_table_failed);
        People.Notifier.get_instance().changed.disconnect(on_people_changed);
        
        Plugins.Notifier.get_instance().pluggable_activation.disconnect(on_pluggable_activation);
        
        plugin_view_branches.clear();
    }
    
    private void on_pluggable_activation(Spit.Pluggable pluggable, bool enabled) {
        update_plugin_views();
        update_people_branch();
        update_ocr_text_branch();
    }

    private void on_people_changed() {
        if (person_pages.size == 0)
            return;

        Gee.ArrayList<int64?> stale_ids = new Gee.ArrayList<int64?>();
        foreach (int64? person_id in person_pages.keys) {
            if (PersonTable.get_instance().get_person(person_id) == null)
                stale_ids.add(person_id);
        }

        foreach (int64? person_id in stale_ids) {
            People.PersonPage? page = person_pages.has_key(person_id)
                ? person_pages.get(person_id) : null;
            person_pages.unset(person_id);
            if (page == null)
                continue;
            if (page == get_current_page())
                switch_to_people();
            if (page_layouts.has_key(page))
                remove_from_notebook(page);
            else
                page.destroy();
        }
    }
    
    private void register_sidebar_branch(string key, Sidebar.Branch branch, int position) {
        if (!sidebar_branch_keys.has_key(branch))
            branch.entry_removed.connect(on_sidebar_branch_entry_removed);
        sidebar_branches.set(key, branch);
        sidebar_branch_keys.set(branch, key);
        sidebar_branch_positions.set(key, position);
        if (!sidebar_branch_order.contains(key))
            sidebar_branch_order.add(key);
    }
    
    private void on_sidebar_branch_entry_removed(Sidebar.Branch branch, Sidebar.Entry entry) {
        if (sidebar_tree.has_branch(branch))
            return;

        Sidebar.PageRepresentative? pageable = entry as Sidebar.PageRepresentative;
        if (pageable != null && pageable.has_page())
            pageable.destroy_page();
    }

    private void graft_sidebar_branch(string key, Sidebar.Branch branch, int position) {
        register_sidebar_branch(key, branch, position);
        if (!hidden_sidebar_keys.contains(key))
            sidebar_tree.graft(branch, position);
    }
    
    private void update_people_branch() {
        bool enabled = (Analysis.get_capabilities()
            & Spit.MediaAnalysis.Capabilities.FACES) != 0;
        
        if (!enabled) {
            if (sidebar_tree.has_branch(people_branch)) {
                if (get_current_page() is People.PersonPage)
                    switch_to_library_page();
                
                sidebar_tree.prune(people_branch);
            }
            
            if (sidebar_branch_keys.has_key(people_branch)) {
                sidebar_branches.unset("people");
                sidebar_branch_keys.unset(people_branch);
            }
            
            return;
        }
        
        register_sidebar_branch("people", people_branch, SidebarRootPosition.PEOPLE);
        
        if (!hidden_sidebar_keys.contains("people") && !sidebar_tree.has_branch(people_branch)) {
            sidebar_tree.graft(people_branch, SidebarRootPosition.PEOPLE);
            apply_sidebar_order();
        }
    }
    
    private void update_ocr_text_branch() {
        bool enabled = (Analysis.get_capabilities()
            & Spit.MediaAnalysis.Capabilities.OCR) != 0;

        if (!enabled) {
            if (sidebar_tree.has_branch(ocr_text_branch)) {
                if (get_current_page() is Library.OcrTextPage)
                    switch_to_library_page();

                sidebar_tree.prune(ocr_text_branch);
            }

            if (sidebar_branch_keys.has_key(ocr_text_branch)) {
                sidebar_branches.unset("ocr-text");
                sidebar_branch_keys.unset(ocr_text_branch);
            }
            
            sync_ocr_text_toggle();
            apply_sidebar_menu_visibility_to_pages();
            return;
        }

        // Unlike the other branches, "Text in Photos" is opt-in: the config key
        // decides its initial visibility and the hidden set is kept in sync so
        // Preferences > Sidebar shows the right state.
        if (Config.get_instance().get_show_ocr_text_branch())
            hidden_sidebar_keys.remove("ocr-text");
        else
            hidden_sidebar_keys.add("ocr-text");

        register_sidebar_branch("ocr-text", ocr_text_branch, SidebarRootPosition.OCR_TEXT);

        if (!hidden_sidebar_keys.contains("ocr-text")
            && !sidebar_tree.has_branch(ocr_text_branch)) {
            sidebar_tree.graft(ocr_text_branch, SidebarRootPosition.OCR_TEXT);
            apply_sidebar_order();
        }
        
        sync_ocr_text_toggle();
        apply_sidebar_menu_visibility_to_pages();
    }

    // Add/remove plugin-provided sidebar views.  A view that declares required
    // media-analysis capabilities is only present while an enabled analyzer
    // supplies all of them; this is what keeps the People view hidden unless
    // face detection is on.
    private void update_plugin_views() {
        Gee.HashSet<string> active_ids = new Gee.HashSet<string>();
        Spit.MediaAnalysis.Capabilities capabilities = Analysis.get_capabilities();
        
        Gee.Collection<Spit.Pluggable> pluggables = Plugins.get_pluggables_for_type(
            typeof(Spit.Views.Descriptor));
        foreach (Spit.Pluggable pluggable in pluggables) {
            Spit.Views.Descriptor? descriptor = pluggable as Spit.Views.Descriptor;
            if (descriptor == null)
                continue;
            
            Spit.MediaAnalysis.Capabilities required = descriptor.get_required_capabilities();
            if (required != Spit.MediaAnalysis.Capabilities.NONE
                && (capabilities & required) != required) {
                continue;
            }
            
            string id = descriptor.get_id();
            active_ids.add(id);
            
            if (!plugin_view_branches.has_key(id)) {
                PluginViewBranch branch = new PluginViewBranch(descriptor);
                plugin_view_branches.set(id, branch);
                register_sidebar_branch("plugin:" + id, branch, SidebarRootPosition.PLUGIN_VIEWS);
            }
            
            PluginViewBranch branch = plugin_view_branches.get(id);
            if (!hidden_sidebar_keys.contains("plugin:" + id)
                && !sidebar_tree.has_branch(branch)) {
                sidebar_tree.graft(branch, SidebarRootPosition.PLUGIN_VIEWS);
                apply_sidebar_order();
            }
        }
        
        Gee.ArrayList<string> stale_ids = new Gee.ArrayList<string>();
        foreach (string id in plugin_view_branches.keys) {
            if (!active_ids.contains(id))
                stale_ids.add(id);
        }
        
        foreach (string id in stale_ids) {
            PluginViewBranch branch = plugin_view_branches.get(id);
            
            if (sidebar_tree.is_selected(branch.get_root()))
                switch_to_library_page();
            
            if (sidebar_tree.has_branch(branch))
                sidebar_tree.prune(branch);
            
            plugin_view_branches.unset(id);
            sidebar_branches.unset("plugin:" + id);
            sidebar_branch_keys.unset(branch);
        }
    }
    
    // Returns all registered sidebar keys in their effective order: saved order
    // first, then unsaved branches in their default tree position.  Using the
    // default positions rather than registration order keeps hidden branches
    // aligned with the tree and restores them in the right place.
    private Gee.List<string> get_ordered_sidebar_keys() {
        Gee.ArrayList<string> order = new Gee.ArrayList<string>();
        Gee.HashSet<string> added = new Gee.HashSet<string>();

        foreach (string key in Config.get_instance().get_sidebar_order()) {
            if (sidebar_branches.has_key(key) && added.add(key))
                order.add(key);
        }

        Gee.ArrayList<string> remaining = new Gee.ArrayList<string>();
        foreach (string key in sidebar_branch_order) {
            if (sidebar_branches.has_key(key) && !added.contains(key))
                remaining.add(key);
        }

        while (remaining.size > 0) {
            int best_index = 0;
            int best_position = sidebar_branch_positions.get(remaining[0]);
            for (int i = 1; i < remaining.size; i++) {
                int position = sidebar_branch_positions.get(remaining[i]);
                if (position < best_position) {
                    best_position = position;
                    best_index = i;
                }
            }

            order.add(remaining.remove_at(best_index));
        }

        return order;
    }

    // Applies the saved root order to the grafted sidebar branches.  Keys for
    // branches that are not currently grafted are ignored until they appear.
    private void apply_sidebar_order() {
        Gee.HashMap<string, Sidebar.Branch> by_key =
            new Gee.HashMap<string, Sidebar.Branch>();
        foreach (Sidebar.Branch branch in sidebar_tree.get_root_branches()) {
            string? key = sidebar_branch_keys.get(branch);
            if (key != null)
                by_key.set(key, branch);
        }
        
        Gee.ArrayList<Sidebar.Branch> ordered = new Gee.ArrayList<Sidebar.Branch>();
        foreach (string key in get_ordered_sidebar_keys()) {
            Sidebar.Branch? branch = by_key.get(key);
            if (branch != null)
                ordered.add(branch);
        }
        
        sidebar_tree.reorder_roots(ordered);
    }
    
    public Gee.List<Sidebar.Branch> get_sidebar_root_branches() {
        return sidebar_tree.get_root_branches();
    }
    
    public string? get_sidebar_branch_key(Sidebar.Branch branch) {
        return sidebar_branch_keys.get(branch);
    }
    
    public void set_sidebar_order(Gee.List<string> keys) {
        Config.get_instance().set_sidebar_order(keys);
        apply_sidebar_order();
    }
    
    public Gee.List<Sidebar.SectionInfo> get_sidebar_sections() {
        Gee.ArrayList<Sidebar.SectionInfo> sections =
            new Gee.ArrayList<Sidebar.SectionInfo>();
        
        foreach (string key in get_ordered_sidebar_keys()) {
            Sidebar.Branch? branch = sidebar_branches.get(key);
            if (branch == null)
                continue;
            
            sections.add(new Sidebar.SectionInfo(key, branch.get_root().get_sidebar_name(),
                !hidden_sidebar_keys.contains(key)));
        }
        
        return sections;
    }
    
    public void set_sidebar_section_visible(string key, bool visible) {
        if (visible)
            hidden_sidebar_keys.remove(key);
        else
            hidden_sidebar_keys.add(key);
        
        Config.get_instance().set_sidebar_hidden(hidden_sidebar_keys);
        
        apply_sidebar_menu_visibility_to_pages();

        Page? current_page = get_current_page();
        if (current_page != null)
            update_common_actions(current_page, current_page.get_view().get_selected_count(),
                current_page.get_view().get_count());

        if (key == "ocr-text")
            Config.get_instance().set_show_ocr_text_branch(visible);

        Sidebar.Branch? branch = sidebar_branches.get(key);
        if (branch == null) {
            if (key == "ocr-text")
                sync_ocr_text_toggle();
            return;
        }
        
        bool grafted = sidebar_tree.has_branch(branch);
        if (visible && !grafted) {
            int position = get_ordered_sidebar_keys().index_of(key);
            sidebar_tree.graft(branch, position >= 0 ? position : 0);
            apply_sidebar_order();
        } else if (!visible && grafted) {
            if (sidebar_tree.is_selected(branch.get_root()))
                switch_to_library_page();
            
            sidebar_tree.prune(branch);
            apply_sidebar_order();
        }
        
        if (key == "ocr-text")
            sync_ocr_text_toggle();
    }
    
    public void apply_view_options() {
        sidebar_paned.visible = !browser_fullscreen && Config.get_instance().get_show_sidebar();
        
        bool toolbar_enabled = Config.get_instance().get_show_bottom_bar();
        foreach (PageLayout layout in page_layouts.values) {
            layout.set_toolbar_visible(toolbar_enabled
                && (!browser_fullscreen || layout.keeps_toolbar_in_fullscreen()));
            layout.set_header_visible(!browser_fullscreen);
        }
        
        Page? page = get_current_page();
        if (page != null)
            page.get_menubar().visible = !browser_fullscreen;
        
        toggle_search_bar(should_show_search_bar(), page);
    }
    
    private void on_display_sidebar(Gtk.Action action) {
        is_sidebar_visible = ((Gtk.ToggleAction) action).get_active();
        Config.get_instance().set_show_sidebar(is_sidebar_visible);
        apply_view_options();
    }
    
    private void on_display_bottom_bar(Gtk.Action action) {
        is_bottom_bar_visible = ((Gtk.ToggleAction) action).get_active();
        Config.get_instance().set_show_bottom_bar(is_bottom_bar_visible);
        apply_view_options();
    }
    
    private void on_show_ocr_text(Gtk.Action action) {
        if (updating_ocr_text_toggle)
            return;
        
        bool visible = ((Gtk.ToggleAction) action).get_active();
        bool enabled = (Analysis.get_capabilities()
            & Spit.MediaAnalysis.Capabilities.OCR) != 0;
        if (visible && !enabled) {
            sync_ocr_text_toggle();
            return;
        }
        
        set_sidebar_section_visible("ocr-text", visible);
    }
    
    // Keeps the View toggle in step with the config key and the sidebar branch
    // without re-entering on_show_ocr_text().
    private void sync_ocr_text_toggle() {
        bool enabled = (Analysis.get_capabilities()
            & Spit.MediaAnalysis.Capabilities.OCR) != 0;
        Gtk.ToggleAction? action = get_common_action("CommonShowOcrText") as Gtk.ToggleAction;
        if (action == null)
            return;
        
        set_common_action_visible("CommonShowOcrText", enabled);
        
        updating_ocr_text_toggle = true;
        action.set_active(enabled && Config.get_instance().get_show_ocr_text_branch());
        updating_ocr_text_toggle = false;
    }
    
    public bool is_browser_fullscreen() {
        return browser_fullscreen;
    }
    
    public void set_browser_fullscreen(bool active) {
        if (browser_fullscreen == active)
            return;
        
        browser_fullscreen = active;
        if (active)
            fullscreen();
        else
            unfullscreen();
        
        apply_view_options();
    }
    
    private void on_library_monitor_installed(LibraryMonitor monitor) {
        debug("on_library_monitor_installed");
        
        monitor.discovery_started.connect(on_library_monitor_discovery_started);
        monitor.discovery_completed.connect(on_library_monitor_discovery_completed);
        monitor.closed.connect(on_library_monitor_discovery_completed);
        monitor.auto_update_progress.connect(on_library_monitor_auto_update_progress);
        monitor.auto_import_preparing.connect(on_library_monitor_auto_import_preparing);
        monitor.auto_import_progress.connect(on_library_monitor_auto_import_progress);
    }
    
    private void on_library_monitor_destroyed(LibraryMonitor monitor) {
        debug("on_library_monitor_destroyed");
        
        monitor.discovery_started.disconnect(on_library_monitor_discovery_started);
        monitor.discovery_completed.disconnect(on_library_monitor_discovery_completed);
        monitor.closed.disconnect(on_library_monitor_discovery_completed);
        monitor.auto_update_progress.disconnect(on_library_monitor_auto_update_progress);
        monitor.auto_import_preparing.disconnect(on_library_monitor_auto_import_preparing);
        monitor.auto_import_progress.disconnect(on_library_monitor_auto_import_progress);
    }
    
    private Gtk.ActionEntry[] create_common_actions() {
        Gtk.ActionEntry[] actions = new Gtk.ActionEntry[0];
        
        Gtk.ActionEntry import = { "CommonFileImport", Resources.IMPORT,
            TRANSLATABLE, "<Ctrl>I", TRANSLATABLE, on_file_import };
        import.label = _("_Import From Folder...");
        import.tooltip = _("Import photos from disk to library");
        actions += import;

        Gtk.ActionEntry sort = { "CommonSortEvents", null, TRANSLATABLE, null, null, null };
        sort.label = _("Sort _Events");
        actions += sort;

        Gtk.ActionEntry preferences = { "CommonPreferences", Gtk.Stock.PREFERENCES, TRANSLATABLE,
            null, TRANSLATABLE, on_preferences };
        preferences.label = Resources.PREFERENCES_MENU;
        actions += preferences;
        
        Gtk.ActionEntry empty = { "CommonEmptyTrash", Gtk.Stock.CLEAR, TRANSLATABLE, null, null,
            on_empty_trash };
        empty.label = _("Empty T_rash");
        empty.tooltip = _("Delete all photos in the trash");
        actions += empty;
        
        Gtk.ActionEntry jump_to_event = { "CommonJumpToEvent", null, TRANSLATABLE, null,
            TRANSLATABLE, on_jump_to_event };
        jump_to_event.label = _("View Eve_nt for Photo");
        actions += jump_to_event;
        
        Gtk.ActionEntry find = { "CommonFind", Gtk.Stock.FIND, TRANSLATABLE, null, null,
            on_find };
        find.label = _("_Find");
        find.tooltip = _("Find photos and videos by search criteria");
        actions += find;
        
        // add the common action for the FilterPhotos submenu (the submenu contains items from
        // SearchFilterActions)
        Gtk.ActionEntry filter_photos = { "CommonFilterPhotos", null, TRANSLATABLE, null, null, null };
        filter_photos.label = Resources.FILTER_PHOTOS_MENU;
        actions += filter_photos;
        
        Gtk.ActionEntry new_search = { "CommonNewSearch", null, TRANSLATABLE, "<Ctrl>S", null, 
            on_new_search };
        new_search.label =  _("Ne_w Search...");
        actions += new_search;
        
        return actions;
    }
    
    private Gtk.ToggleActionEntry[] create_common_toggle_actions() {
        Gtk.ToggleActionEntry[] actions = new Gtk.ToggleActionEntry[0];
        
        Gtk.ToggleActionEntry basic_props = { "CommonDisplayBasicProperties", null,
            TRANSLATABLE, "<Ctrl><Shift>I", TRANSLATABLE, on_display_basic_properties, false };
        basic_props.label = _("_Basic Information");
        basic_props.tooltip = _("Display basic information for the selection");
        actions += basic_props;

        Gtk.ToggleActionEntry extended_props = { "CommonDisplayExtendedProperties", null,
            TRANSLATABLE, "<Ctrl><Shift>X", TRANSLATABLE, on_display_extended_properties, false };
        extended_props.label = _("E_xtended Information");
        extended_props.tooltip = _("Display extended information for the selection");
        actions += extended_props;
        
        Gtk.ToggleActionEntry searchbar = { "CommonDisplaySearchbar", Gtk.Stock.FIND, TRANSLATABLE,
            "F8", TRANSLATABLE, on_display_searchbar, is_search_toolbar_visible };
        searchbar.label = _("_Search Bar");
        searchbar.tooltip = _("Display the search bar");
        actions += searchbar;
        
        Gtk.ToggleActionEntry sidebar = { "CommonDisplaySidebar", null, TRANSLATABLE, null,
            TRANSLATABLE, on_display_sidebar, is_sidebar_visible };
        sidebar.label = _("_Sidebar");
        sidebar.tooltip = _("Display the sidebar");
        actions += sidebar;
        
        Gtk.ToggleActionEntry bottom_bar = { "CommonDisplayBottomBar", null, TRANSLATABLE, null,
            TRANSLATABLE, on_display_bottom_bar, is_bottom_bar_visible };
        bottom_bar.label = _("_Bottom Bar");
        bottom_bar.tooltip = _("Display the bottom bar");
        actions += bottom_bar;
        
        Gtk.ToggleActionEntry show_ocr_text = { "CommonShowOcrText", null, TRANSLATABLE, null,
            TRANSLATABLE, on_show_ocr_text, false };
        show_ocr_text.label = _("Text in Photos");
        show_ocr_text.tooltip = _("Display the Text in Photos sidebar entry");
        actions += show_ocr_text;
        
        return actions;
    }
    
    private void add_common_radio_actions(Gtk.ActionGroup group) {
        Gtk.RadioActionEntry[] actions = new Gtk.RadioActionEntry[0];
        
        Gtk.RadioActionEntry ascending = { "CommonSortEventsAscending",
            Gtk.Stock.SORT_ASCENDING, TRANSLATABLE, null, TRANSLATABLE,
            SORT_EVENTS_ORDER_ASCENDING };
        ascending.label = _("_Ascending");
        ascending.tooltip = _("Sort photos in an ascending order");
        actions += ascending;

        Gtk.RadioActionEntry descending = { "CommonSortEventsDescending",
            Gtk.Stock.SORT_DESCENDING, TRANSLATABLE, null, TRANSLATABLE,
            SORT_EVENTS_ORDER_DESCENDING };
        descending.label = _("D_escending");
        descending.tooltip = _("Sort photos in a descending order");
        actions += descending;
        
        group.add_radio_actions(actions, SORT_EVENTS_ORDER_ASCENDING, on_events_sort_changed);
    }
    
    protected override Gtk.ActionGroup[] create_common_action_groups() {
        Gtk.ActionGroup[] groups = base.create_common_action_groups();
        
        common_action_group.add_actions(create_common_actions(), this);
        common_action_group.add_toggle_actions(create_common_toggle_actions(), this);
        add_common_radio_actions(common_action_group);
        
        Gtk.Action? action = common_action_group.get_action("CommonDisplaySearchbar");
        if (action != null) {
            action.short_label = Resources.FIND_LABEL;
            action.is_important = true;
        }
        
        groups += common_action_group;
        groups += search_actions.get_action_group();
        
        return groups;
    }
    
    protected override void switched_pages(Page? old_page, Page? new_page) {
        base.switched_pages(old_page, new_page);
        
        // monitor when the ViewFilter is changed in any page
        if (old_page != null) {
            old_page.get_view().view_filter_installed.disconnect(on_view_filter_installed);
            old_page.get_view().view_filter_removed.disconnect(on_view_filter_removed);
        }
        
        if (new_page != null) {
            new_page.get_view().view_filter_installed.connect(on_view_filter_installed);
            new_page.get_view().view_filter_removed.connect(on_view_filter_removed);
        }
        
        search_actions.monitor_page_contents(old_page, new_page);
    }
    
    private void on_view_filter_installed(ViewFilter filter) {
        filter.refresh.connect(on_view_filter_refreshed);
    }
    
    private void on_view_filter_removed(ViewFilter filter) {
        filter.refresh.disconnect(on_view_filter_refreshed);
    }
    
    private void on_view_filter_refreshed() {
        // if view filter is reset to show all items, do nothing (leave searchbar in current
        // state)
        if (!get_current_page().get_view().are_items_filtered_out())
            return;
        
        // always show the searchbar when items are filtered
        Gtk.ToggleAction? display_searchbar = get_common_action("CommonDisplaySearchbar")
            as Gtk.ToggleAction;
        if (display_searchbar != null)
            display_searchbar.active = true;
    }
    
    // show_all() may make visible certain items we wish to keep programmatically hidden
    public override void show_all() {
        base.show_all();
        
        Gtk.ToggleAction? basic_properties_action = get_current_page().get_common_action(
            "CommonDisplayBasicProperties") as Gtk.ToggleAction;
        assert(basic_properties_action != null);
        
        if (!basic_properties_action.get_active())
            bottom_frame.hide();
        
        Gtk.ToggleAction? searchbar_action = get_current_page().get_common_action(
            "CommonDisplaySearchbar") as Gtk.ToggleAction;
        assert(searchbar_action != null);
        
        toggle_search_bar(should_show_search_bar(), get_current_page());
        
        // show_all() can reveal menu items that were hidden before the window
        // was mapped, so restore the saved sidebar and analysis visibility.
        apply_sidebar_menu_visibility_to_pages();
        
        apply_view_options();
    }
    
    public static LibraryWindow get_app() {
        assert(instance is LibraryWindow);
        
        return (LibraryWindow) instance;
    }
    
    // This may be called before Debug.init(), so no error logging may be made
    public static bool is_mount_uri_supported(string uri) {
        foreach (string scheme in SUPPORTED_MOUNT_SCHEMES) {
            if (uri.has_prefix(scheme))
                return true;
        }
        
        return false;
    }
    
    public override string get_app_role() {
        return Resources.APP_LIBRARY_ROLE;
    }
    
    public void rename_tag_in_sidebar(Tag tag) {
        Tags.SidebarEntry? entry = tags_branch.get_entry_for_tag(tag);
        if (entry != null)
            sidebar_tree.rename_entry_in_place(entry);
        else
            debug("No tag entry found for rename");
    }

    public void rename_album_in_sidebar(Album album) {
        Albums.SidebarEntry? entry = albums_branch.get_entry_for_album(album);
        if (entry != null)
            sidebar_tree.rename_entry_in_place(entry);
        else
            debug("No album entry found for rename");
    }

    public bool create_album(Gee.Collection<MediaSource>? sources = null) {
        AlbumNameDialog dialog = new AlbumNameDialog(Resources.NEW_ALBUM_TITLE);
        string? name = dialog.execute();
        if (name == null)
            return false;

        if (Album.global.exists(name)) {
            AppWindow.error_message(Resources.album_exists_message(name));

            return false;
        }

        Gee.ArrayList<string>? source_ids = (sources != null) ? Album.source_ids_of(sources) : null;
        AppWindow.get_command_manager().execute(new NewAlbumCommand(name, source_ids));

        Album? album = Album.global.fetch_by_name(name);
        if (album == null)
            return false;

        switch_to_album(album);

        return true;
    }
    
    public void rename_event_in_sidebar(Event event) {
        Events.EventEntry? entry = events_branch.get_entry_for_event(event);
        if (entry != null)
            sidebar_tree.rename_entry_in_place(entry);
        else
            debug("No event entry found for rename");
    }
    
    public void rename_search_in_sidebar(SavedSearch search) {
        Searches.SidebarEntry? entry = saved_search_branch.get_entry_for_saved_search(search);
        if (entry != null)
            sidebar_tree.rename_entry_in_place(entry);
        else
            debug("No search entry found for rename");
    }
    
    protected override void on_quit() {
        Config.get_instance().set_library_window_state(maximized,
            get_window_dimensions_for_save());

        Config.get_instance().set_sidebar_position(client_paned.position);

        Config.get_instance().set_photo_thumbnail_scale(MediaPage.get_global_thumbnail_scale());
        
        base.on_quit();
    }
    
    protected override void on_fullscreen() {
        set_browser_fullscreen(!browser_fullscreen);
    }
    
    private void on_file_import() {
        Gtk.FileChooserDialog import_dialog = new Gtk.FileChooserDialog(_("Import From Folder"), this,
            Gtk.FileChooserAction.SELECT_FOLDER, Gtk.Stock.CANCEL, Gtk.ResponseType.CANCEL, 
            Gtk.Stock.OK, Gtk.ResponseType.OK);
        import_dialog.set_local_only(false);
        import_dialog.set_select_multiple(true);
        import_dialog.set_current_folder(import_dir);
        
        int response = import_dialog.run();

        // Copy everything needed from the chooser before destroying it.  The
        // copy/move prompt must not open while the modal chooser is still
        // visible, or window managers may stack the prompt behind it.
        GLib.SList<string>? uris = null;
        string? current_folder = import_dialog.get_current_folder();
        bool all_inside_library = true;

        if (response == Gtk.ResponseType.OK) {
            uris = import_dialog.get_uris();
            foreach (string uri in uris) {
                if (!AppDirs.is_in_import_dir(File.new_for_uri(uri))) {
                    all_inside_library = false;
                    break;
                }
            }
        }

        import_dialog.destroy();

        if (response == Gtk.ResponseType.OK && uris != null) {
            // Force file linking if every selected directory is inside the
            // current library directory.
            Gtk.ResponseType copy_files_response = all_inside_library
                ? Gtk.ResponseType.REJECT : copy_files_dialog();
            
            if (copy_files_response != Gtk.ResponseType.CANCEL) {
                dispatch_import_jobs(uris, "folders",
                    copy_files_response == Gtk.ResponseType.ACCEPT);
            }
        }

        if (current_folder != null)
            import_dir = current_folder;
    }
    
    protected override void update_common_action_availability(Page? old_page, Page? new_page) {
        base.update_common_action_availability(old_page, new_page);
        
        bool is_checkerboard = new_page is CheckerboardPage;
        
        set_common_action_sensitive("CommonDisplaySearchbar", new_page is SearchablePage);
        set_common_action_sensitive("CommonFind", is_checkerboard);
    }
    
    protected override void update_common_actions(Page page, int selected_count, int count) {
        set_common_action_sensitive("CommonEmptyTrash", can_empty_trash());
        bool show_jump_to_event = !hidden_sidebar_keys.contains("events")
            && !(page is EventPage);
        set_common_action_visible("CommonJumpToEvent", show_jump_to_event);
        set_common_action_sensitive("CommonJumpToEvent", show_jump_to_event
            && can_jump_to_event());
        // Fullscreen is also available for the library grid itself, not only for a single photo.
        set_common_action_sensitive("CommonFullscreen", true);
        
        base.update_common_actions(page, selected_count, count);
    }
    
    private void on_trashcan_contents_altered() {
        set_common_action_sensitive("CommonEmptyTrash", can_empty_trash());
    }
    
    private bool can_empty_trash() {
        return (LibraryPhoto.global.get_trashcan_count() > 0) || (Video.global.get_trashcan_count() > 0);
    }
    
    private void on_empty_trash() {
        Gee.ArrayList<MediaSource> to_remove = new Gee.ArrayList<MediaSource>();
        to_remove.add_all(LibraryPhoto.global.get_trashcan_contents());
        to_remove.add_all(Video.global.get_trashcan_contents());
        
        if (remove_from_app(to_remove, _("Empty Trash"),  _("Emptying Trash...")))
            AppWindow.get_command_manager().reset();
    }
    
    private void on_new_search() {
        (new SavedSearchDialog()).show();
    }
    
    private bool can_jump_to_event() {
        ViewCollection view = get_current_page().get_view();
        if (view.get_selected_count() == 1) {
            DataSource selected_source = view.get_selected_source_at(0);
            if (selected_source is Event)
                return true;
            else if (selected_source is MediaSource)
                return ((MediaSource) view.get_selected_source_at(0)).get_event() != null;
            else
                return false;
        } else {
            return false;
        }
    }
    
    private void on_jump_to_event() {
        ViewCollection view = get_current_page().get_view();
        
        if (view.get_selected_count() != 1)
            return;
        
        MediaSource? media = view.get_selected_source_at(0) as MediaSource;
        if (media == null)
            return;
        
        if (media.get_event() != null)
            switch_to_event(media.get_event());
    }
    
    private void on_find() {
        Gtk.ToggleAction action = (Gtk.ToggleAction) get_current_page().get_common_action(
            "CommonDisplaySearchbar");
        action.active = true;
        
        // give it focus (which should move cursor to the text entry control)
        search_toolbar.take_focus();
    }
    
    /**
     * Current search-box text, used by the photo view to highlight matching
     * recognized lines.  Null when the search bar is empty.
     */
    public string? get_search_text() {
        return search_toolbar.get_search_text();
    }
    
    private void on_media_altered() {
        set_common_action_sensitive("CommonJumpToEvent", can_jump_to_event());
    }
    
    private void on_clear_search() {
        if (is_search_toolbar_visible)
            search_toolbar.reset_filters();
    }
    
    public int get_events_sort() {
        Gtk.RadioAction? action = get_common_action("CommonSortEventsAscending") as Gtk.RadioAction;
        
        return (action != null) ? action.current_value : SORT_EVENTS_ORDER_DESCENDING;
    }

    private void on_events_sort_changed(Gtk.Action action, Gtk.Action c) {
        Gtk.RadioAction current = (Gtk.RadioAction) c;
        
        Config.get_instance().set_events_sort_ascending(
            current.current_value == SORT_EVENTS_ORDER_ASCENDING);
    }
    
    private void on_preferences() {
        PreferencesDialog.show();
    }
    
    private void on_display_basic_properties(Gtk.Action action) {
        bool display = ((Gtk.ToggleAction) action).get_active();

        if (display) {
            basic_properties.update_properties(get_current_page());
            bottom_frame.show();
        } else {
            if (sidebar_paned.child2 != null) {
                bottom_frame.hide();
            }
        }

        // sync the setting so it will persist
        Config.get_instance().set_display_basic_properties(display);
    }

    private void on_display_extended_properties(Gtk.Action action) {
        bool display = ((Gtk.ToggleAction) action).get_active();

        if (display) {
            extended_properties.update_properties(get_current_page());
            extended_properties.show_all();
        } else {
            extended_properties.hide();
        }
    }
    
    private void on_display_searchbar(Gtk.Action action) {
        show_search_bar(((Gtk.ToggleAction) action).get_active());
    }
    
    public void show_search_bar(bool display) {
        // Remember the choice even if we're currently on a page that can't display the toolbar.
        // Otherwise the toggle can get out of sync with what is shown when returning to the library.
        is_search_toolbar_visible = display;
        Config.get_instance().set_display_search_bar(display);
        
        if (!(get_current_page() is SearchablePage))
            return;
            
        toggle_search_bar(should_show_search_bar(), get_current_page());
        if (!display)
            search_toolbar.reset_filters();
    }
    
    private void show_extended_properties() {
        sync_extended_properties(true);
    }

    private void hide_extended_properties() {
        sync_extended_properties(false);
    }

    private void sync_extended_properties(bool show) {
        Gtk.ToggleAction? extended_display_action = get_common_action("CommonDisplayExtendedProperties")
            as Gtk.ToggleAction;
        assert(extended_display_action != null);
        extended_display_action.set_active(show);

        // sync the setting so it will persist
        Config.get_instance().set_display_extended_properties(show);
    }

    public void enqueue_batch_import(BatchImport batch_import, bool allow_user_cancel) {
        import_queue_branch.enqueue_and_schedule(batch_import, allow_user_cancel);
    }
    
    private void import_reporter(ImportManifest manifest) {
        ImportUI.report_manifest(manifest, true);
    }
    
    private void dispatch_import_jobs(GLib.SList<string> uris, string job_name, bool copy_to_library) {
        if (AppDirs.get_import_dir().get_path() == Environment.get_home_dir() && notify_library_is_home_dir) {
            string message = _("Shotbetter is configured to import photos to your home directory.\n" +
                "We recommend changing this in <span weight=\"bold\">Edit %s Preferences</span>.\n" +
                "Do you want to continue importing photos?").printf("▸");
            Gtk.MessageDialog dialog = new Gtk.MessageDialog.with_markup(AppWindow.get_instance(),
                Gtk.DialogFlags.MODAL, Gtk.MessageType.QUESTION, Gtk.ButtonsType.NONE, "%s",
                message);
            dialog.title = Resources.APP_TITLE;
            dialog.add_buttons(_("Library Location"), Gtk.ResponseType.NO,
                _("_Import"), Gtk.ResponseType.YES,
                _("_Cancel"), Gtk.ResponseType.CANCEL);
            dialog.set_markup(message);
            dialog.use_markup = true;
            int response = dialog.run();
            dialog.destroy();
            
            if (response == Gtk.ResponseType.NO) {
                PreferencesDialog.show();
                return;
            }
            if (response != Gtk.ResponseType.YES)
                return;
            
            notify_library_is_home_dir = false;
        }
        
        Gee.ArrayList<FileImportJob> jobs = new Gee.ArrayList<FileImportJob>();
        foreach (string uri in uris) {
            File file_or_dir = File.new_for_uri(uri);
            if (file_or_dir.get_path() == null) {
                // TODO: Specify which directory/file.
                AppWindow.error_message(_("Photos cannot be imported from this directory."));
                
                continue;
            }

            jobs.add(new FileImportJob(file_or_dir, copy_to_library));
        }
        
        if (jobs.size > 0) {
            BatchImport batch_import = new BatchImport(jobs, job_name, import_reporter);
            enqueue_batch_import(batch_import, true);
            switch_to_import_queue_page();
        }
    }
    
    private Gdk.DragAction get_drag_action() {
        Gdk.ModifierType mask;
        
        window.get_pointer(null, null, out mask);

        bool ctrl = (mask & Gdk.ModifierType.CONTROL_MASK) != 0;
        bool alt = (mask & Gdk.ModifierType.MOD1_MASK) != 0;
        bool shift = (mask & Gdk.ModifierType.SHIFT_MASK) != 0;
        
        if (ctrl && !alt && !shift)
            return Gdk.DragAction.COPY;
        else if (!ctrl && alt && !shift)
            return Gdk.DragAction.ASK;
        else if (ctrl && !alt && shift)
            return Gdk.DragAction.LINK;
        else
            return Gdk.DragAction.DEFAULT;
    }
    
    public override bool drag_motion(Gdk.DragContext context, int x, int y, uint time) {
        Gdk.Atom target = Gtk.drag_dest_find_target(this, context, Gtk.drag_dest_get_target_list(this));
        if (((int) target) == ((int) Gdk.Atom.NONE)) {
            debug("drag target is GDK_NONE");
            Gdk.drag_status(context, 0, time);
            
            return true;
        }
        
        // internal drag
        if (Gtk.drag_get_source_widget(context) != null) {
            Gdk.drag_status(context, Gdk.DragAction.PRIVATE, time);
            
            return true;
        }
        
        // since we cannot set a default action, we must set it when we spy a drag motion
        Gdk.DragAction drag_action = get_drag_action();
        
        if (drag_action == Gdk.DragAction.DEFAULT)
            drag_action = Gdk.DragAction.ASK;
        
        Gdk.drag_status(context, drag_action, time);

        return true;
    }
    
    public override void drag_data_received(Gdk.DragContext context, int x, int y,
        Gtk.SelectionData selection_data, uint info, uint time) {
        if (selection_data.length < 0)
            debug("failed to retrieve SelectionData");
        
        // If an external drop, piggyback on the sidebar ExternalDropHandler, otherwise it's an
        // internal drop, which isn't handled by the main window
        if (Gtk.drag_get_source_widget(context) == null)
            external_drop_handler(context, null, selection_data, info, time);
        else
            Gtk.drag_finish(context, false, false, time);
    }
    
    private void external_drop_handler(Gdk.DragContext context, Sidebar.Entry? entry,
        Gtk.SelectionData data, uint info, uint time) {
        string[] uris_array = data.get_uris();
        
        GLib.SList<string> uris = new GLib.SList<string>();
        foreach (string uri in uris_array)
            uris.append(uri);
        
        if (context.action == Gdk.DragAction.ASK) {
            // Default action is to link, unless one or more URIs are external to the library
            Gtk.ResponseType result = Gtk.ResponseType.REJECT;
            foreach (string uri in uris) {
                if (!AppDirs.is_in_import_dir(File.new_for_uri(uri))) {
                    result = copy_files_dialog();
                    
                    break;
                }
            }
            
            switch (result) {
                case Gtk.ResponseType.ACCEPT:
                    context.action = Gdk.DragAction.COPY;
                break;
                
                case Gtk.ResponseType.REJECT:
                    context.action = Gdk.DragAction.LINK;
                break;
                
                default:
                    // cancelled
                    Gtk.drag_finish(context, false, false, time);
                    
                    return;
            }
        }
        
        dispatch_import_jobs(uris, "drag-and-drop", context.action == Gdk.DragAction.COPY);
        
        Gtk.drag_finish(context, true, false, time);
    }
    
    public void switch_to_library_page() {
        Library.SidebarEntry entry = (Library.SidebarEntry) library_branch.get_root();
        Library.MainPage page = (Library.MainPage) entry.get_page();
        ensure_page_registered(entry, page);
        switch_to_page(page);
    }
    
    public void switch_to_event(Event event) {
        Events.EventEntry? entry = events_branch.get_entry_for_event(event);
        if (entry != null) {
            Page page = entry.get_page();
            ensure_page_registered(entry, page);
            switch_to_page(page);
        }
    }
    
    public void switch_to_tag(Tag tag) {
        Tags.SidebarEntry? entry = tags_branch.get_entry_for_tag(tag);
        if (entry != null) {
            Page page = entry.get_page();
            ensure_page_registered(entry, page);
            switch_to_page(page);
        }
    }

    public void switch_to_album(Album album) {
        Albums.SidebarEntry? entry = albums_branch.get_entry_for_album(album);
        if (entry != null) {
            Page page = entry.get_page();
            ensure_page_registered(entry, page);
            switch_to_page(page);
        }
    }
    
    public void switch_to_people() {
        People.MasterDirectoryEntry entry =
            (People.MasterDirectoryEntry) people_branch.get_root();
        Page page = entry.get_page();
        ensure_page_registered(entry, page);
        switch_to_page(page);
    }
    
    public void switch_to_person(int64 person_id) {
        if (PersonTable.get_instance().get_person(person_id) == null) {
            switch_to_people();
            
            return;
        }
        
        People.PersonPage? page = person_pages.get(person_id);
        if (page == null) {
            page = new People.PersonPage(person_id);
            person_pages.set(person_id, page);
            add_to_notebook(page);
            spin_event_loop();
        }
        
        // Opening a person should show every available photo, not inherit the
        // default rating filter or a People name search from the toolbar.
        if (page != get_current_page())
            reset_search_filters();

        switch_to_page(page);
    }

    /**
     * Clears every search/filter condition (text, ratings, flags, media type,
     * camera/date tokens and content-search state) from the shared toolbar.
     * Pages that present a computed result set use this before opening so an
     * active filter from the previous page cannot hide all of their results.
     */
    public void reset_search_filters() {
        search_toolbar.reset_to_all_photos();
    }
    
    public void switch_to_saved_search(SavedSearch search) {
        Searches.SidebarEntry? entry = saved_search_branch.get_entry_for_saved_search(search);
        if (entry != null) {
            Page page = entry.get_page();
            ensure_page_registered(entry, page);
            switch_to_page(page);
        }
    }
    
    public void switch_to_photo_page(CollectionPage controller, Photo current,
        Page? return_override = null, ViewCollection? view = null) {
        if (view == null)
            assert(controller.get_view().get_view_for_source(current) != null);
        if (photo_page == null) {
            photo_page = new LibraryPhotoPage();
            add_to_notebook(photo_page);
            
            // need to do this to allow the event loop a chance to map and realize the page
            // before switching to it
            spin_event_loop();
        }
        
        photo_page.display_for_collection(controller, current, view, return_override);
        switch_to_page(photo_page);
    }
    
    public void switch_to_import_queue_page() {
        switch_to_page(import_queue_branch.get_queue_page());
    }
    
    /** Shows a page that is not attached to a permanent sidebar entry. */
    public void show_transient_page(Page page) {
        add_to_notebook(page);
        switch_to_page(page);
    }
    
    public void close_transient_page(Page page, Page? return_page = null) {
        if (get_current_page() == page) {
            Page target = (return_page != null && page_layouts.has_key(return_page))
                ? return_page : library_branch.get_main_page();
            switch_to_page(target);
        }
        
        remove_from_notebook(page);
        page.destroy();
    }
    
    public void close_camera_preview(Page page, Page return_page) {
        close_transient_page(page, return_page);
    }
    
    private static void delete_temp_file(File? file) {
        if (file == null)
            return;
        
        try {
            file.delete(null);
        } catch (Error err) {
            message("Unable to delete temporary camera preview file: %s", err.message);
        }
    }
    
    private bool open_video_page(string path, string? title, Page? return_page, File? temp_file) {
        // A null return page means the page visible now.  When replacing the
        // video while the player is already shown, keep the page the user
        // originally came from rather than making the player its own target.
        Page? origin = return_page != null ? return_page : get_current_page();
        if (origin == video_page)
            origin = video_return_page;

        if (video_page != null) {
            File? old_temp = video_temp_file;
            video_return_page = origin;
            video_temp_file = temp_file;
            switch_to_page(video_page);
            video_page.open_path(path, title);
            delete_temp_file(old_temp);
            
            return true;
        }
        
        Spit.VideoPlayback.Descriptor? descriptor = find_video_playback_descriptor();
        if (descriptor == null)
            return false;
        
        Spit.VideoPlayback.Player? player = descriptor.create_player(
            new Plugins.StandardHostInterface(descriptor, "video"));
        if (player == null)
            return false;
        
        video_page = new Library.VideoPlayerPage(player);
        video_return_page = origin;
        video_temp_file = temp_file;
        Spit.VideoPlayback.PlayerInteraction? interaction =
            player as Spit.VideoPlayback.PlayerInteraction;
        if (interaction != null) {
            interaction.fullscreen_requested.connect(on_video_fullscreen_requested);
            interaction.close_requested.connect(on_video_close_requested);
        }
        show_transient_page(video_page);
        video_page.open_path(path, title);
        
        return true;
    }
    
    private void on_video_fullscreen_requested() {
        if (video_page != null && get_current_page() == video_page)
            set_browser_fullscreen(!browser_fullscreen);
    }

    private void on_video_close_requested() {
        if (video_page != null)
            close_video_page(video_page);
    }

    /**
     * Plays a video inside the main window when a video-playback plugin is
     * available, and falls back to the system default player otherwise.
     */
    public void play_video(Video video) {
        File file = video.get_file();
        string? path = file.get_path();
        if (path == null) {
            play_video_externally(video);

            return;
        }

        string title = video.get_title();
        if (is_string_empty(title))
            title = file.get_basename();

        if (!open_video_page(path, title, null, null))
            play_video_externally(video);
    }

    /**
     * Plays a temporary local video file and optionally returns to the page
     * that requested playback when the player is closed.
     */
    public void play_video_file(File file, string? title, Page return_page) {
        string? path = file.get_path();
        if (path == null) {
            AppWindow.error_message(_("Shotbetter was unable to play the selected video."));
            delete_temp_file(file);

            return;
        }

        if (open_video_page(path, title, return_page, file))
            return;

        try {
            AppInfo.launch_default_for_uri(file.get_uri(), null);
        } catch (Error e) {
            AppWindow.error_message(_("Shotbetter was unable to play the selected video:\n%s").printf(
                e.message));
            delete_temp_file(file);
        }
    }

    public void close_video_page(Library.VideoPlayerPage page) {
        Page? return_page = null;
        File? temp_file = null;
        if (video_page == page) {
            video_page = null;
            return_page = video_return_page;
            temp_file = video_temp_file;
            video_return_page = null;
            video_temp_file = null;
            if (get_current_page() == page && browser_fullscreen)
                set_browser_fullscreen(false);
        }

        close_transient_page(page, return_page);
        delete_temp_file(temp_file);
    }

    private static Spit.VideoPlayback.Descriptor? find_video_playback_descriptor() {
        Gee.Collection<Spit.Pluggable> pluggables = Plugins.get_pluggables_for_type(
            typeof(Spit.VideoPlayback.Descriptor), Plugins.compare_pluggable_names);
        foreach (Spit.Pluggable pluggable in pluggables) {
            Spit.VideoPlayback.Descriptor? descriptor =
                pluggable as Spit.VideoPlayback.Descriptor;
            if (descriptor != null && descriptor.is_available())
                return descriptor;
        }

        return null;
    }

    private static void play_video_externally(Video video) {
        try {
            AppInfo.launch_default_for_uri(video.get_file().get_uri(), null);
        } catch (Error e) {
            AppWindow.error_message(_("Shotbetter was unable to play the selected video:\n%s").printf(
                e.message));
        }
    }

    public void open_photo_by_id(int64 photo_id, bool show_text = false) {
        LibraryPhoto photo = LibraryPhoto.global.fetch(PhotoID(photo_id));
        if (photo == null)
            return;
        
        Page? origin = get_current_page();
        Library.MainPage page = library_branch.get_main_page();

        // The photo may not pass the library's current search/filter (for
        // example a map view can show a photo while the toolbar filters to
        // videos).  In that case display it from a one-photo view instead of
        // asserting that a filtered-out photo exists in the photo page copy.
        ViewCollection? direct_view = null;
        if (page.get_view().get_view_for_source_filtered(photo) == null) {
            direct_view = new ViewCollection("Photo");
            direct_view.add(new PhotoView(photo));
        }
        // Go straight to the photo page.  Activating the main Library page
        // first would flash it and briefly move the sidebar selection there.
        switch_to_photo_page(page, photo, origin, direct_view);
        
        if (show_text && photo_page != null)
            photo_page.set_photo_text_visible(true);
    }
    
    private void on_camera_table_failed() {
        // Without a working camera table no camera can ever appear.  Remove
        // the (empty) Cameras branch rather than leave a broken one behind.
        if (sidebar_tree.has_branch(camera_branch)) {
            if (get_current_page() is ImportPage)
                switch_to_library_page();
            
            sidebar_tree.prune(camera_branch);
        }
        
        sidebar_branches.unset("cameras");
        sidebar_branch_keys.unset(camera_branch);
    }
    
    private void on_camera_added(DiscoveredCamera camera) {
        // if this page is for a camera which initialized the app, we want to switch to that page
        if (!initial_camera_uris.contains(camera.uri))
            return;
        
        Camera.SidebarEntry? entry = camera_branch.get_entry_for_camera(camera);
        if (entry == null) {
            warning("Camera %s has no sidebar entry; not switching to it",
                camera.display_name);
            
            return;
        }
        
        Page? entry_page = entry.get_page();
        ImportPage? import_page = entry_page as ImportPage;
        if (import_page == null) {
            warning("Camera %s has no import page; not switching to it",
                camera.display_name);
            
            return;
        }
        
        ImportPage page = import_page;
        ensure_page_registered(entry, page);
        File uri_file = File.new_for_uri(camera.uri);
        
        // find the VFS mount point
        Mount mount = null;
        try {
            mount = uri_file.find_enclosing_mount(null);
        } catch (Error err) {
            // error means not mounted
        }
        
        // don't unmount mass storage cameras, as they are then unavailable to gPhoto
        if (mount != null && !camera.uri.has_prefix("file://")) {
            if (page.unmount_camera(mount))
                switch_to_page(page);
            else
                error_message("Unable to unmount the camera at this time.");
        } else {
            switch_to_page(page);
        }
    }
    
    private PageLayout? get_page_layout(Page page) {
        return page_layouts.get(page);
    }
    
    private PageLayout create_page_layout(Page page) {
        PageLayout layout = new PageLayout(page);
        page_layouts.set(page, layout);
        
        return layout;
    }
    
    private bool destroy_page_layout(Page page) {
        PageLayout? layout = get_page_layout(page);
        if (layout == null)
            return false;
        
        // destroy the layout, which destroys the page
        layout.destroy();
        
        bool unset = page_layouts.unset(page);
        assert(unset);
        
        return true;
    }
    
    // This should only be called by LibraryWindow and PageStub.
    public void add_to_notebook(Page page) {
        // get/create layout for this page (if the page is hidden the layout has already been
        // created)
        PageLayout? layout = get_page_layout(page);
        if (layout == null)
            layout = create_page_layout(page);
        
        // need to show all before handing over to notebook
        layout.show_all();
        
        int pos = notebook.append_page(layout, null);
        assert(pos >= 0);
        
        // need to show_all() after pages are added and removed
        notebook.show_all();
        apply_view_options();
    }
    
    private void remove_from_notebook(Page page) {
        notebook.remove_page(get_notebook_pos(page));
        destroy_page_layout(page);
        
        // need to show_all() after pages are added and removed
        notebook.show_all();
    }
    
    private int get_notebook_pos(Page page) {
        PageLayout? layout = get_page_layout(page);
        assert(layout != null);
        
        int pos = notebook.page_num(layout);
        assert(pos != -1);
        
        return pos;
    }
    
    // check for settings that should persist between instances
    private void load_configuration() {
        Gtk.ToggleAction? basic_display_action = get_common_action("CommonDisplayBasicProperties")
            as Gtk.ToggleAction;
        assert(basic_display_action != null);
        basic_display_action.set_active(Config.get_instance().get_display_basic_properties());

        Gtk.ToggleAction? extended_display_action = get_common_action("CommonDisplayExtendedProperties")
            as Gtk.ToggleAction;
        assert(extended_display_action != null);
        extended_display_action.set_active(Config.get_instance().get_display_extended_properties());

        Gtk.ToggleAction? searchbar_action = get_common_action("CommonDisplaySearchbar")
            as Gtk.ToggleAction;
        assert(searchbar_action != null);
        is_search_toolbar_visible = Config.get_instance().get_display_search_bar();
        searchbar_action.set_active(is_search_toolbar_visible);

        Gtk.ToggleAction? sidebar_action = get_common_action("CommonDisplaySidebar")
            as Gtk.ToggleAction;
        assert(sidebar_action != null);
        is_sidebar_visible = Config.get_instance().get_show_sidebar();
        sidebar_action.set_active(is_sidebar_visible);

        Gtk.ToggleAction? bottom_bar_action = get_common_action("CommonDisplayBottomBar")
            as Gtk.ToggleAction;
        assert(bottom_bar_action != null);
        is_bottom_bar_visible = Config.get_instance().get_show_bottom_bar();
        bottom_bar_action.set_active(is_bottom_bar_visible);

        Gtk.RadioAction? sort_events_action = get_common_action("CommonSortEventsAscending")
            as Gtk.RadioAction;
        assert(sort_events_action != null);
        
        // Ticket #3321 - Event sorting order wasn't saving on exit.
        // Instead of calling set_active against one of the toggles, call
        // set_current_value against the entire radio group...
        int event_sort_val = Config.get_instance().get_events_sort_ascending() ? SORT_EVENTS_ORDER_ASCENDING :
            SORT_EVENTS_ORDER_DESCENDING;
        
        sort_events_action.set_current_value(event_sort_val);
    }
    
    private void start_pulse_background_progress_bar(string label, int priority) {
        if (priority < current_progress_priority)
            return;
        
        stop_pulse_background_progress_bar(priority, false);
        
        current_progress_priority = priority;
        
        background_progress_bar.set_text(label);
        background_progress_bar.pulse();
        show_background_progress_bar();
        
        background_progress_pulse_id = Timeout.add(BACKGROUND_PROGRESS_PULSE_MSEC,
            on_pulse_background_progress_bar);
    }
    
    private bool on_pulse_background_progress_bar() {
        background_progress_bar.pulse();
        
        return true;
    }
    
    private void stop_pulse_background_progress_bar(int priority, bool clear) {
        if (priority < current_progress_priority)
            return;
        
        if (background_progress_pulse_id != 0) {
            Source.remove(background_progress_pulse_id);
            background_progress_pulse_id = 0;
        }
        
        if (clear)
            clear_background_progress_bar(priority);
    }
    
    private void update_background_progress_bar(string label, int priority, double count,
        double total) {
        if (priority < current_progress_priority)
            return;
        
        stop_pulse_background_progress_bar(priority, false);
        
        if (count <= 0.0 || total <= 0.0 || count >= total) {
            clear_background_progress_bar(priority);
            
            return;
        }
        
        current_progress_priority = priority;
        
        double fraction = count / total;
        background_progress_bar.set_fraction(fraction);
        background_progress_bar.set_text(_("%s (%d%%)").printf(label, (int) (fraction * 100.0)));
        show_background_progress_bar();
    }
    
    private void clear_background_progress_bar(int priority) {
        if (priority < current_progress_priority)
            return;
        
        stop_pulse_background_progress_bar(priority, false);
        
        current_progress_priority = 0;
        
        background_progress_bar.set_fraction(0.0);
        background_progress_bar.set_text("");
        hide_background_progress_bar();
    }
    
    private void show_background_progress_bar() {
        if (!background_progress_displayed) {
            top_section.pack_end(background_progress_frame, false, false, 0);
            background_progress_frame.show_all();
            background_progress_displayed = true;
        }
    }
    
    private void hide_background_progress_bar() {
        if (background_progress_displayed) {
            top_section.remove(background_progress_frame);
            background_progress_displayed = false;
        }
    }
    
    private void on_library_monitor_discovery_started() {
        start_pulse_background_progress_bar(_("Updating library..."), STARTUP_SCAN_PROGRESS_PRIORITY);
    }
    
    private void on_library_monitor_discovery_completed() {
        stop_pulse_background_progress_bar(STARTUP_SCAN_PROGRESS_PRIORITY, true);
    }
    
    private void on_library_monitor_auto_update_progress(int completed_files, int total_files) {
        update_background_progress_bar(_("Updating library..."), REALTIME_UPDATE_PROGRESS_PRIORITY,
            completed_files, total_files);
    }
    
    private void on_library_monitor_auto_import_preparing() {
        start_pulse_background_progress_bar(_("Preparing to auto-import photos..."),
            REALTIME_IMPORT_PROGRESS_PRIORITY);
    }
    
    private void on_library_monitor_auto_import_progress(uint64 completed_bytes, uint64 total_bytes) {
        update_background_progress_bar(_("Auto-importing photos..."),
            REALTIME_IMPORT_PROGRESS_PRIORITY, completed_bytes, total_bytes);
    }
    
    private void on_metadata_writer_progress(uint completed, uint total) {
        update_background_progress_bar(_("Writing metadata to files..."),
            METADATA_WRITER_PROGRESS_PRIORITY, completed, total);
    }
    
    private void on_mimic_manager_progress(int completed, int total) {
        update_background_progress_bar(_("Processing RAW files..."),
            MIMIC_MANAGER_PROGRESS_PRIORITY, completed, total);
    }
    
    private void on_face_started(int total) {
        start_pulse_background_progress_bar(_("Detecting faces..."), FACE_PROGRESS_PRIORITY);
    }
    
    private void on_face_progress(int completed, int total) {
        update_background_progress_bar(_("Detecting faces..."), FACE_PROGRESS_PRIORITY,
            completed, total);
    }
    
    private void on_face_finished(int total) {
        stop_pulse_background_progress_bar(FACE_PROGRESS_PRIORITY, true);
    }
    
    private void create_layout(Page start_page) {
        // use a Notebook to hold all the pages, which are switched when a sidebar child is selected
        notebook.set_show_tabs(false);
        notebook.set_show_border(false);
        
        Gtk.Settings settings = Gtk.Settings.get_default();
        HashTable<string, Gdk.Color?> color_table = settings.color_hash;
        Gdk.Color? base_color = color_table.lookup("base_color");
        if (base_color != null && (base_color.red > STANDARD_COMPONENT_MINIMUM &&
            base_color.green > STANDARD_COMPONENT_MINIMUM &&
            base_color.blue > STANDARD_COMPONENT_MINIMUM)) {
            // if the current theme is a standard theme (as opposed to a dark theme), then
            // use the specially-selected Yorba muted background color for the sidebar.
            // otherwise, use the theme's native background color.
            sidebar_tree.modify_base(Gtk.StateType.NORMAL, SIDEBAR_STANDARD_BG_COLOR);
        }
        
        // put the sidebar in a scrolling window
        Gtk.ScrolledWindow scrolled_sidebar = new Gtk.ScrolledWindow(null, null);
        scrolled_sidebar.set_policy(Gtk.PolicyType.NEVER, Gtk.PolicyType.AUTOMATIC);
        scrolled_sidebar.add(sidebar_tree);
        
        // divy the sidebar up into selection tree list, background progress bar, and properties
        Gtk.Frame top_frame = new Gtk.Frame(null);
        top_frame.add(scrolled_sidebar);
        top_frame.set_shadow_type(Gtk.ShadowType.IN);
        
        background_progress_frame.add(background_progress_bar);
        background_progress_frame.set_shadow_type(Gtk.ShadowType.IN);

        // pad the bottom frame (properties)
        Gtk.Alignment bottom_alignment = new Gtk.Alignment(0, 0.5f, 1, 0);
        bottom_alignment.set_padding(10, 10, 6, 0);
        bottom_alignment.add(basic_properties);

        bottom_frame.add(bottom_alignment);
        bottom_frame.set_shadow_type(Gtk.ShadowType.IN);
        
        // "attach" the progress bar to the sidebar tree, so the movable ridge is to resize the
        // top two and the basic information pane
        top_section.pack_start(top_frame, true, true, 0);

        sidebar_paned.pack1(top_section, true, false);
        sidebar_paned.pack2(bottom_frame, false, false);
        sidebar_paned.set_position(1000);

        // layout the selection tree to the left of the collection/toolbar box with an adjustable
        // gutter between them, framed for presentation
        Gtk.Frame right_frame = new Gtk.Frame(null);
        right_frame.set_shadow_type(Gtk.ShadowType.IN);
        
        Gtk.VBox right_vbox = new Gtk.VBox(false, 0);
        right_frame.add(right_vbox);
        right_vbox.pack_start(search_toolbar, false, false, 0);
        
        content_paned.pack1(notebook, true, false);
        right_vbox.pack_start(content_paned, true, true, 0);
        
        client_paned = new Gtk.HPaned();
        client_paned.pack1(sidebar_paned, false, false);
        sidebar_tree.set_size_request(SIDEBAR_MIN_WIDTH, -1);
        client_paned.pack2(right_frame, true, false);
        client_paned.set_position(Config.get_instance().get_sidebar_position());
        // TODO: Calc according to layout's size, to give sidebar a maximum width
        notebook.set_size_request(PAGE_MIN_WIDTH, -1);

        layout.pack_end(client_paned, true, true, 0);
        
        add(layout);
        
        apply_view_options();
        
        switch_to_page(start_page);
        start_page.grab_focus();
        
        // The first page may have been prepared before the saved sidebar
        // settings were applied, so make the menu bar match them now.
        apply_sidebar_menu_visibility_to_pages();
    }
    
    public override void set_current_page(Page page) {
        // switch_to_page() will call base.set_current_page(), maintain the semantics of this call
        switch_to_page(page);
    }
    
    public void switch_to_page(Page page) {
        if (page == get_current_page())
            return;
        
        Page current_page = get_current_page();
        if (current_page != null) {
            current_page.switching_from();
            
            // see note below about why the sidebar is uneditable while the LibraryPhotoPage is
            // visible
            if (current_page is LibraryPhotoPage)
                sidebar_tree.enable_editing();
            
            Gtk.AccelGroup accel_group = current_page.ui.get_accel_group();
            if (accel_group != null)
                remove_accel_group(accel_group);
            
            // old page unsubscribes to these signals (new page subscribes below)
            unsubscribe_from_basic_information(current_page);
        }
        
        notebook.set_current_page(get_notebook_pos(page));
        
        // switch menus
        if (current_page != null)
            layout.remove(current_page.get_menubar());
        layout.pack_start(page.get_menubar(), false, false, 0);
        page.get_menubar().visible = !browser_fullscreen;
        
        // Keep the section menus in step with the saved sidebar settings, even
        // when this page was created in an earlier session or before the
        // preference was changed.
        apply_sidebar_menu_visibility(page);
        
        Gtk.AccelGroup accel_group = page.ui.get_accel_group();
        if (accel_group != null)
            add_accel_group(accel_group);
        
        // if the visible page is the LibraryPhotoPage, we need to prevent single-click inline
        // renaming in the sidebar because a single click while in the LibraryPhotoPage indicates
        // the user wants to return to the controlling page ... that is, in this special case, the
        // sidebar cursor is set not to the 'current' page, but the page the user came from
        if (page is LibraryPhotoPage)
            sidebar_tree.disable_editing();
        
        // do this prior to changing selection, as the change will fire a cursor-changed event,
        // which will then call this function again
        base.set_current_page(page);
        
        // Update search filter to new page.
        toggle_search_bar(should_show_search_bar(), page);
        
        // Not all pages have sidebar entries; hidden sidebar sections still allow
        // their pages to be shown, but have no tree row to select.
        Sidebar.Entry? entry = page_map.get(page);
        if (entry != null && sidebar_tree.has_entry(entry)) {
            sidebar_tree.expand_to_entry(entry);
            sidebar_tree.place_cursor(entry, true);
        }
        
        on_update_properties();
        
        page.show_all();
        
        // subscribe to these signals for each event page so basic properties display will update
        subscribe_for_basic_information(get_current_page());
        
        page.switched_to();
    }
    
    private bool should_show_search_bar() {
        return (get_current_page() is SearchablePage) ? is_search_toolbar_visible : false;
    }
    
    // Turns the search bar on or off.  Note that if show is true, page must not be null.
    private void toggle_search_bar(bool show, Page? page = null) {
        search_toolbar.visible = show && !browser_fullscreen;
        if (show) {
            assert(null != page);
            SearchablePage? searchable = page as SearchablePage;
            assert(searchable != null);
            
            search_toolbar.set_view_filter(searchable.get_search_view_filter());
            search_toolbar.set_extra_items(page.get_search_bar_items());
            search_toolbar.set_page_status(page.get_search_bar_status());
            page.get_view().install_view_filter(searchable.get_search_view_filter());
        } else {
            search_toolbar.set_extra_items(null);
            search_toolbar.set_page_status(null);
        }
    }
    
    private void on_page_created(Sidebar.PageRepresentative entry, Page page) {
        if (page_map.has_key(page))
            return;

        page_map.set(page, entry);
        
        apply_sidebar_menu_visibility(page);
        add_to_notebook(page);
    }
    
    private void ensure_page_registered(Sidebar.PageRepresentative entry, Page page) {
        if (page_map.has_key(page))
            return;

        // Pages belonging to a hidden sidebar section are not connected to the
        // tree, so listen directly for their destruction.
        entry.destroying_page.connect(on_destroying_page);
        on_page_created(entry, page);
    }

    private void apply_sidebar_menu_visibility_to_pages() {
        foreach (Page page in page_layouts.keys)
            apply_sidebar_menu_visibility(page);
    }
    
    private void apply_sidebar_menu_visibility(Page page) {
        bool show_events = !hidden_sidebar_keys.contains("events");
        bool show_tags = !hidden_sidebar_keys.contains("tags");
        bool show_albums = !hidden_sidebar_keys.contains("albums");

        Gtk.Action? events_menu = page.get_action("EventsMenu", false);
        if (events_menu != null)
            events_menu.visible = show_events;
        
        Gtk.Action? tags_menu = page.get_action("TagsMenu", false);
        if (tags_menu != null)
            tags_menu.visible = show_tags;
        
        Gtk.Action? albums_menu = page.get_action("AlbumsMenu", false);
        if (albums_menu != null)
            albums_menu.visible = show_albums;

        // Setting only GtkAction.visible left the already-built menubar proxy
        // visible, so hide the menubar item itself as well.
        Gtk.Widget? events_item = page.ui.get_widget("/MenuBar/EventsMenu");
        if (events_item != null)
            events_item.visible = show_events;

        Gtk.Widget? tags_item = page.ui.get_widget("/MenuBar/TagsMenu");
        if (tags_item != null)
            tags_item.visible = show_tags;

        Gtk.Widget? albums_item = page.ui.get_widget("/MenuBar/AlbumsMenu");
        if (albums_item != null)
            albums_item.visible = show_albums;
        
        // The shared action is hidden before the first page builds its menu, so
        // GTK can still show a proxy created later.  Apply the current state to
        // the page's own menu item as well.
        bool ocr_enabled = (Analysis.get_capabilities()
            & Spit.MediaAnalysis.Capabilities.OCR) != 0;
        Gtk.Widget? show_ocr_text = page.ui.get_widget("/MenuBar/ViewMenu/ShowOcrText");
        if (show_ocr_text != null)
            show_ocr_text.visible = ocr_enabled;
    }
    
    private void on_destroying_page(Sidebar.PageRepresentative entry, Page page) {
        if (!page_map.has_key(page))
            return;

        // if page is the current page, switch to fallback before destroying
        if (page == get_current_page())
            switch_to_library_page();
        
        remove_from_notebook(page);
        
        bool removed = page_map.unset(page);
        assert(removed);
    }
    
    private void on_sidebar_entry_selected(Sidebar.SelectableEntry selectable) {
        Sidebar.PageRepresentative? page_rep = selectable as Sidebar.PageRepresentative;
        if (page_rep != null)
            switch_to_page(page_rep.get_page());
    }
    
    private void on_sidebar_selected_entry_removed(Sidebar.SelectableEntry selectable) {
        // if the currently selected item is removed, want to jump to fallback page (which
        // depends on the item that was selected)
        
        // Importing... -> Last Import (if available)
        if (selectable is Library.ImportQueueSidebarEntry && last_import_branch.get_show_branch()) {
            switch_to_page(last_import_branch.get_main_entry().get_page());
            
            return;
        }
        
        // Event page -> Events (master event directory)
        if (selectable is Events.EventEntry && events_branch.get_show_branch()) {
            switch_to_page(events_branch.get_master_entry().get_page());
            
            return;
        }
        
        // Any event directory -> Events (master event directory)
        if (selectable is Events.DirectoryEntry && events_branch.get_show_branch()) {
            switch_to_page(events_branch.get_master_entry().get_page());
            
            return;
        }
        
        // basic all-around default: jump to the Library page
        switch_to_library_page();
    }
    
    private void subscribe_for_basic_information(Page page) {
        ViewCollection view = page.get_view();
        
        view.items_state_changed.connect(on_update_properties);
        view.items_altered.connect(on_update_properties);
        view.contents_altered.connect(on_update_properties);
        view.items_visibility_changed.connect(on_update_properties);
    }
    
    private void unsubscribe_from_basic_information(Page page) {
        ViewCollection view = page.get_view();
        
        view.items_state_changed.disconnect(on_update_properties);
        view.items_altered.disconnect(on_update_properties);
        view.contents_altered.disconnect(on_update_properties);
        view.items_visibility_changed.disconnect(on_update_properties);
    }
    
    private void on_update_properties() {
        properties_scheduler.at_idle();
    }
    
    private void on_update_properties_now() {
        if (bottom_frame.visible)
            basic_properties.update_properties(get_current_page());

        if (extended_properties.visible)
            extended_properties.update_properties(get_current_page());
    }
    
    public void mounted_camera_shell_notification(string uri, bool at_startup) {
        debug("mount point reported: %s", uri);
        
        // ignore unsupport mount URIs
        if (!is_mount_uri_supported(uri)) {
            debug("Unsupported mount scheme: %s", uri);
            
            return;
        }
        
        File uri_file = File.new_for_uri(uri);
        
        // find the VFS mount point
        Mount mount = null;
        try {
            mount = uri_file.find_enclosing_mount(null);
        } catch (Error err) {
            debug("%s", err.message);
            
            return;
        }
        
        // convert file: URIs into gphoto disk: URIs
        string alt_uri = null;
        if (uri.has_prefix("file://"))
            alt_uri = CameraTable.get_port_uri(uri.replace("file://", "disk:"));
        
        // we only add uris when the notification is called on startup
        if (at_startup) {
            if (!is_string_empty(uri))
                initial_camera_uris.add(uri);

            if (!is_string_empty(alt_uri))
                initial_camera_uris.add(alt_uri);
        }
    }
    
    public override bool key_press_event(Gdk.EventKey event) {
        if (sidebar_tree.has_focus && sidebar_tree.is_keypress_interpreted(event)
            && sidebar_tree.key_press_event(event)) {
            return true;
        }
        
        if (base.key_press_event(event))
            return true;
        
        if (Gdk.keyval_name(event.keyval) == "Escape") {
            on_clear_search();
            return true;
        }
        
        return false;
    }
}

