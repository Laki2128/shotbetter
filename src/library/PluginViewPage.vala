/* SPDX-License-Identifier: GPL-3.0-or-later
 * Copyright 2026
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

/**
 * A normal Page that hosts the widget supplied by a Spit.Views plugin.
 *
 * Keeping the Page object in the host means plugin views get the same window,
 * keyboard, toolbar and teardown behaviour as built-in pages, while the plugin
 * only owns ordinary GTK widgets.
 */
private class PluginViewSearchFilter : SearchViewFilter {
    private uint criteria;
    
    public PluginViewSearchFilter(uint criteria) {
        this.criteria = criteria;
    }
    
    public override uint get_criteria() {
        return criteria;
    }
    
    public override bool predicate(DataView view) {
        // The plugin view owns its own presentation; this filter exists so the
        // shared search toolbar can be shown with the requested controls.
        return true;
    }
}

private class LibraryViewHost : Plugins.StandardHostInterface,
    Spit.Views.HostInterface {
    public LibraryViewHost(Spit.Pluggable pluggable) {
        base (pluggable, "views");
    }
    
    public Spit.Views.PersonSummary[] get_people() {
        Gee.ArrayList<Spit.Views.PersonSummary> people =
            new Gee.ArrayList<Spit.Views.PersonSummary>();
        
        Gee.HashMap<int64?, FaceDetectionRow> covers =
            FaceDetectionTable.get_instance().get_cover_faces();
        foreach (PersonRow person in PersonTable.get_instance().get_people()) {
            if (person.face_count <= 0)
                continue;
            
            FaceDetectionRow? cover = covers.has_key(person.id)
                ? covers.get(person.id) : null;
            int64 cover_face_id = (cover != null) ? cover.id : -1;
            people.add(new Spit.Views.PersonSummary(person.id, person.name,
                cover_face_id, person.face_count));
        }
        
        return people.to_array();
    }
    
    public int64[] get_person_photo_ids(int64 person_id) {
        return FaceDetectionTable.get_instance().get_available_photo_ids_for_person(
            person_id);
    }
    
    public Gdk.Pixbuf? get_face_thumbnail(int64 face_id, int size) {
        FaceDetectionRow? face = FaceDetectionTable.get_instance().get(face_id);
        if (face == null || face.state == FaceState.REJECTED)
            return null;
        
        PhotoRow? row = PhotoTable.get_instance().get_row(PhotoID(face.photo_id));
        if (row == null || !is_row_available(row))
            return null;

        LibraryPhoto? photo = LibraryPhoto.global.fetch(PhotoID(face.photo_id));
        if (photo == null)
            return null;

        // Face boxes are stored in EXIF-corrected master coordinates; map them
        // through the current orientation/crop before cropping the displayed
        // thumbnail, matching PersonSource.
        photo.has_transformations();
        Dimensions master = photo.get_master_dimensions();
        Dimensions displayed = photo.get_dimensions();
        if (master.width <= 0 || master.height <= 0 || displayed.width <= 0
            || displayed.height <= 0)
            return null;

        int left = (int) Math.round(face.x * master.width);
        int top = (int) Math.round(face.y * master.height);
        int right = left + (int) Math.round(face.width * master.width) - 1;
        int bottom = top + (int) Math.round(face.height * master.height) - 1;
        Box display_box;
        if (!photo.master_to_display_box(new Box(left, top, right, bottom),
            out display_box))
            return null;

        double nx = (double) display_box.left / (double) displayed.width;
        double ny = (double) display_box.top / (double) displayed.height;
        double nw = (double) display_box.get_width() / (double) displayed.width;
        double nh = (double) display_box.get_height() / (double) displayed.height;

        try {
            Gdk.Pixbuf? thumbnail = photo.get_thumbnail(ThumbnailCache.Size.BIG);
            if (thumbnail == null)
                return null;

            int x = (int) Math.round(nx * thumbnail.get_width());
            int y = (int) Math.round(ny * thumbnail.get_height());
            int width = (int) Math.round(nw * thumbnail.get_width());
            int height = (int) Math.round(nh * thumbnail.get_height());

            // Make a square crop centred on the face.
            int side = int.max(width, height);
            x -= (side - width) / 2;
            y -= (side - height) / 2;

            x = int.max(0, x);
            y = int.max(0, y);
            side = int.min(side, int.min(thumbnail.get_width() - x,
                thumbnail.get_height() - y));

            if (side <= 0)
                return null;

            Gdk.Pixbuf cropped = new Gdk.Pixbuf.subpixbuf(thumbnail, x, y, side, side);

            return cropped.scale_simple(size, size, Gdk.InterpType.BILINEAR);
        } catch (Error err) {
            return null;
        }
    }
    
    public Gdk.Pixbuf? get_photo_thumbnail(int64 photo_id, int size) {
        LibraryPhoto photo = LibraryPhoto.global.fetch(PhotoID(photo_id));
        if (photo == null)
            return null;
        
        try {
            Gdk.Pixbuf? thumbnail = photo.get_thumbnail(size);
            
            return (thumbnail != null) ? make_square_thumbnail(thumbnail, size) : null;
        } catch (Error err) {
            return null;
        }
    }
    
    private static Gdk.Pixbuf make_square_thumbnail(Gdk.Pixbuf thumbnail, int size) {
        int width = thumbnail.get_width();
        int height = thumbnail.get_height();
        int side = int.min(width, height);
        int x = (width - side) / 2;
        int y = (height - side) / 2;
        
        Gdk.Pixbuf cropped = new Gdk.Pixbuf.subpixbuf(thumbnail, x, y, side, side);
        
        return cropped.scale_simple(size, size, Gdk.InterpType.BILINEAR);
    }
    
    public void rename_person(int64 person_id, string? name) {
        try {
            string? cleaned = (name != null && name.strip() != "")
                ? name.strip() : null;
            PersonTable.get_instance().set_name(person_id, cleaned);
            Analysis.FaceIndexer.get_instance().changed();
            People.Notifier.get_instance().changed();
        } catch (DatabaseError err) {
            warning("Unable to rename person: %s", err.message);
        }
    }
    
    public void merge_people(int64 target_person_id, int64 source_person_id) {
        AppWindow.get_command_manager().execute(new People.MergePeopleCommand(
            target_person_id, source_person_id));
    }
    
    public void delete_person(int64 person_id) {
        // Unassign the person's faces and remove the person row; the photos
        // remain untouched in the library.  The command is undoable and
        // updates the new FaceDetectionTable-based pipeline.
        AppWindow.get_command_manager().execute(new People.DeletePersonCommand(
            person_id));
    }
    
    public void open_photo(int64 photo_id) {
        LibraryWindow.get_app().open_photo_by_id(photo_id);
    }
    
    public Spit.Views.DuplicateGroup[] get_duplicate_groups() {
        Gee.HashMap<string, Gee.ArrayList<Spit.Views.DuplicatePhoto>> exact_by_hash =
            new Gee.HashMap<string, Gee.ArrayList<Spit.Views.DuplicatePhoto>>();
        Gee.HashMap<string, Gee.ArrayList<Spit.Views.DuplicatePhoto>> preview_by_hash =
            new Gee.HashMap<string, Gee.ArrayList<Spit.Views.DuplicatePhoto>>();
        
        foreach (PhotoRow? row in PhotoTable.get_instance().get_all()) {
            if (row == null)
                continue;
            
            if (!is_row_available(row))
                continue;
            
            Spit.Views.DuplicatePhoto duplicate = new Spit.Views.DuplicatePhoto(
                row.photo_id.id, is_string_empty(row.title) ? null : row.title,
                row.master.filepath ?? "", row.master.filesize,
                (int64) row.time_created);
            
            if (!is_string_empty(row.md5)) {
                Gee.ArrayList<Spit.Views.DuplicatePhoto>? photos =
                    exact_by_hash.get(row.md5);
                if (photos == null) {
                    photos = new Gee.ArrayList<Spit.Views.DuplicatePhoto>();
                    exact_by_hash.set(row.md5, photos);
                }
                photos.add(duplicate);
            }
            
            if (!is_string_empty(row.thumbnail_md5)) {
                Gee.ArrayList<Spit.Views.DuplicatePhoto>? photos =
                    preview_by_hash.get(row.thumbnail_md5);
                if (photos == null) {
                    photos = new Gee.ArrayList<Spit.Views.DuplicatePhoto>();
                    preview_by_hash.set(row.thumbnail_md5, photos);
                }
                photos.add(duplicate);
            }
        }
        
        Gee.ArrayList<Spit.Views.DuplicateGroup> groups =
            new Gee.ArrayList<Spit.Views.DuplicateGroup>();
        Gee.HashSet<int64?> claimed = new Gee.HashSet<int64?>(
            Int64Keys.hash, Int64Keys.equal);
        
        // Prefer the preview hash first.  It groups exact copies too, and it
        // keeps a third visually identical copy with a different full-file
        // hash in the same group as two byte-identical copies.
        append_groups(preview_by_hash, "preview", claimed, groups);
        append_groups(exact_by_hash, "exact", claimed, groups);
        
        return groups.to_array();
    }
    
    private static void append_groups(
        Gee.HashMap<string, Gee.ArrayList<Spit.Views.DuplicatePhoto>> by_hash,
        string kind, Gee.HashSet<int64?> claimed,
        Gee.ArrayList<Spit.Views.DuplicateGroup> groups) {
        foreach (string hash in by_hash.keys) {
            Gee.ArrayList<Spit.Views.DuplicatePhoto> all = by_hash.get(hash);
            Gee.ArrayList<Spit.Views.DuplicatePhoto> photos =
                new Gee.ArrayList<Spit.Views.DuplicatePhoto>();
            foreach (Spit.Views.DuplicatePhoto photo in all) {
                if (!claimed.contains(photo.id))
                    photos.add(photo);
            }
            
            if (photos.size < 2)
                continue;
            
            foreach (Spit.Views.DuplicatePhoto photo in photos)
                claimed.add(photo.id);
            
            groups.add(new Spit.Views.DuplicateGroup(kind, hash, photos.to_array()));
        }
    }
    
    public void trash_photos(int64[] photo_ids) {
        Gee.ArrayList<MediaSource> sources = new Gee.ArrayList<MediaSource>();
        foreach (int64 photo_id in photo_ids) {
            LibraryPhoto photo = LibraryPhoto.global.fetch(PhotoID(photo_id));
            if (photo != null && !photo.is_trashed())
                sources.add(photo);
        }
        
        if (sources.size > 0)
            AppWindow.get_command_manager().execute(
                new TrashUntrashPhotosCommand(sources, true));
    }
    
    public Spit.Views.UndatedPhoto[] get_undated_photos() {
        Gee.ArrayList<Spit.Views.UndatedPhoto> undated =
            new Gee.ArrayList<Spit.Views.UndatedPhoto>();
        
        foreach (PhotoRow? row in PhotoTable.get_instance().get_undated()) {
            if (row == null || LibraryPhoto.is_trashed_flags(row.flags))
                continue;
            
            string path = row.master.filepath ?? "";
            int64 file_timestamp = (int64) row.master.timestamp;
            if (!is_string_empty(path)) {
                try {
                    FileInfo info = File.new_for_path(path).query_info(
                        FileAttribute.TIME_MODIFIED, FileQueryInfoFlags.NONE, null);
                    file_timestamp = (int64) info.get_modification_time().tv_sec;
                } catch (Error err) {
                    // Fall back to the modification time recorded during the last scan.
                }
            }
            
            undated.add(new Spit.Views.UndatedPhoto(row.photo_id.id,
                is_string_empty(row.title) ? null : row.title, path, file_timestamp));
        }
        
        return undated.to_array();
    }
    
    private bool is_row_available(PhotoRow row) {
        if (LibraryPhoto.is_trashed_flags(row.flags) || LibraryPhoto.is_offline_flags(row.flags))
            return false;
        if (row.master.file_format == PhotoFileFormat.RAW)
            return false;
        if (row.master.filepath == null
            || Config.get_instance().is_file_blocked(File.new_for_path(row.master.filepath)))
            return false;

        return true;
    }

    public Spit.Views.GeoPhoto[] get_geotagged_photos() {
        Gee.ArrayList<Spit.Views.GeoPhoto> result =
            new Gee.ArrayList<Spit.Views.GeoPhoto>();

        foreach (PhotoRow? row in PhotoTable.get_instance().get_all()) {
            if (row == null || !is_row_available(row) || !row.has_gps())
                continue;

            result.add(new Spit.Views.GeoPhoto(row.photo_id.id, row.gps_latitude,
                row.gps_longitude, (int64) row.exposure_time,
                is_string_empty(row.title) ? null : row.title));
        }

        return result.to_array();
    }

    public void start_location_scan() {
        LocationIndexer.get_instance().start();
    }

    public int get_location_scan_remaining() {
        return LocationIndexer.get_instance().get_remaining();
    }

    public int get_available_photo_count() {
        int count = 0;
        foreach (PhotoRow? row in PhotoTable.get_instance().get_all()) {
            if (row != null && is_row_available(row))
                count++;
        }

        return count;
    }

    public void set_photo_dates(int64[] photo_ids, int64[] timestamps) {
        if (photo_ids.length == 0 || photo_ids.length != timestamps.length)
            return;
        
        LibraryPhoto[] photos = new LibraryPhoto[0];
        time_t[] times = new time_t[0];
        for (int i = 0; i < photo_ids.length; i++) {
            LibraryPhoto photo = LibraryPhoto.global.fetch(PhotoID(photo_ids[i]));
            if (photo == null || photo.is_trashed())
                continue;
            
            photos += photo;
            times += (time_t) timestamps[i];
        }
        
        if (photos.length > 0)
            AppWindow.get_command_manager().execute(new SetPhotoDatesCommand(photos, times));
    }
}

public class PluginViewPage : Page, SearchablePage {
    private PluginViewSearchFilter search_filter;
    private Spit.Views.Refreshable? refreshable = null;
    private bool refresh_signals_connected = false;
    private uint refresh_source_id = 0;
    
    public PluginViewPage(Spit.Views.Descriptor descriptor) {
        base (descriptor.get_view_name());
        
        search_filter = new PluginViewSearchFilter(
            map_search_capabilities(descriptor.get_search_capabilities()));
        
        set_border_width(0);
        set_shadow_type(Gtk.ShadowType.NONE);

        Gtk.Widget widget = descriptor.create_view_widget(new LibraryViewHost(descriptor));
        refreshable = widget as Spit.Views.Refreshable;
        if (refreshable != null)
            connect_refresh_signals();
        if (descriptor is Spit.Views.FillView) {
            // Maps and other full-canvas views own their drags and wheel
            // events; a viewport would turn them into page scrolling.
            set_policy(Gtk.PolicyType.NEVER, Gtk.PolicyType.NEVER);
            add_with_viewport(widget);
        } else {
            set_policy(Gtk.PolicyType.AUTOMATIC, Gtk.PolicyType.AUTOMATIC);
            add_with_viewport(widget);
        }
    }

    private void connect_refresh_signals() {
        if (refresh_signals_connected)
            return;
        refresh_signals_connected = true;
        foreach (MediaSourceCollection media_sources in
            MediaCollectionRegistry.get_instance().get_all()) {
            media_sources.contents_altered.connect(on_library_contents_altered);
            media_sources.items_altered.connect(on_library_items_altered);
        }
        Config.get_instance().blocked_folders_changed.connect(
            on_blocked_folders_changed);
    }

    private void disconnect_refresh_signals() {
        if (!refresh_signals_connected)
            return;
        refresh_signals_connected = false;
        foreach (MediaSourceCollection media_sources in
            MediaCollectionRegistry.get_instance().get_all()) {
            media_sources.contents_altered.disconnect(on_library_contents_altered);
            media_sources.items_altered.disconnect(on_library_items_altered);
        }
        Config.get_instance().blocked_folders_changed.disconnect(
            on_blocked_folders_changed);
    }

    private void on_library_contents_altered(Gee.Iterable<DataObject>? added,
        Gee.Iterable<DataObject>? removed) {
        schedule_refresh();
    }

    private void on_library_items_altered(Gee.Map<DataObject, Alteration> items) {
        schedule_refresh();
    }

    private void on_blocked_folders_changed() {
        schedule_refresh();
    }

    private void schedule_refresh() {
        if (refreshable == null || refresh_source_id != 0)
            return;
        if (LibraryWindow.get_app().get_current_page() != this)
            return;
        refresh_source_id = Idle.add(() => {
            refresh_source_id = 0;
            if (refreshable != null
                && LibraryWindow.get_app().get_current_page() == this)
                refreshable.refresh();
            return false;
        });
    }

    public override void switched_to() {
        base.switched_to();
        if (refreshable != null)
            refreshable.refresh();
    }
    
    private static uint map_search_capabilities(Spit.Views.SearchCapabilities capabilities) {
        uint criteria = 0;
        
        if ((capabilities & Spit.Views.SearchCapabilities.TEXT) != 0)
            criteria |= (uint) SearchFilterCriteria.TEXT;
        if ((capabilities & Spit.Views.SearchCapabilities.FLAG) != 0)
            criteria |= (uint) SearchFilterCriteria.FLAG;
        if ((capabilities & Spit.Views.SearchCapabilities.MEDIA) != 0)
            criteria |= (uint) SearchFilterCriteria.MEDIA;
        if ((capabilities & Spit.Views.SearchCapabilities.RATING) != 0)
            criteria |= (uint) SearchFilterCriteria.RATING;
        
        return criteria;
    }
    
    public override SearchViewFilter get_search_view_filter() {
        return search_filter;
    }

    public override void destroy() {
        if (refresh_source_id != 0) {
            Source.remove(refresh_source_id);
            refresh_source_id = 0;
        }
        disconnect_refresh_signals();
        refreshable = null;
        // Map views can start the background location indexer; stop it when
        // the page goes away so a destroyed view cannot receive stale writes.
        LocationIndexer.get_instance().stop();
        base.destroy();
    }
    
    protected override void init_collect_ui_filenames(Gee.List<string> ui_filenames) {
        base.init_collect_ui_filenames(ui_filenames);
        
        ui_filenames.add("plugin_view.ui");
    }
    
    protected override Gtk.ActionEntry[] init_collect_action_entries() {
        Gtk.ActionEntry[] actions = base.init_collect_action_entries();
        
        // Plugin views share the common File/Edit/View/Help menu structure.  Page-specific
        // actions such as Export or Rotate do not apply here.
        Gtk.ActionEntry file = { "FileMenu", null, TRANSLATABLE, null, null, null };
        file.label = _("_File");
        actions += file;
        
        Gtk.ActionEntry edit = { "EditMenu", null, TRANSLATABLE, null, null, null };
        edit.label = _("_Edit");
        actions += edit;
        
        Gtk.ActionEntry view = { "ViewMenu", null, TRANSLATABLE, null, null, null };
        view.label = _("_View");
        actions += view;
        
        Gtk.ActionEntry help = { "HelpMenu", null, TRANSLATABLE, null, null, null };
        help.label = _("_Help");
        actions += help;
        
        return actions;
    }
}

public class PluginViewEntry : Sidebar.SimplePageEntry {
    private Spit.Views.Descriptor descriptor;
    private Icon? icon;
    
    public PluginViewEntry(Spit.Views.Descriptor descriptor) {
        this.descriptor = descriptor;
        
        string? icon_name = descriptor.get_view_icon_name();
        icon = (icon_name != null) ? new ThemedIcon(icon_name) : null;
    }
    
    public override string get_sidebar_name() {
        return descriptor.get_view_name();
    }
    
    public override Icon? get_sidebar_icon() {
        return icon;
    }
    
    protected override Page create_page() {
        return new PluginViewPage(descriptor);
    }
}

public class PluginViewBranch : Sidebar.RootOnlyBranch {
    private Spit.Views.Descriptor descriptor;
    
    public PluginViewBranch(Spit.Views.Descriptor descriptor) {
        base (new PluginViewEntry(descriptor));
        
        this.descriptor = descriptor;
    }
    
    public string get_view_id() {
        return descriptor.get_id();
    }
}
