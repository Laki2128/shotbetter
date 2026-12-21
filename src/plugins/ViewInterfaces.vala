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
 * The library-view extension point.
 *
 * Image-intelligence features often need a dedicated place in the sidebar, but
 * they should remain optional plugins.  A provider implements this interface
 * and returns a self-contained GTK widget; the host wraps it in a normal Page
 * and creates a sidebar entry.
 *
 * Views can declare a media-analysis capability requirement.  The host only
 * adds the view while an enabled analyzer supplies those capabilities, which
 * keeps, for example, a People view out of the sidebar until face detection is
 * available.
 */
namespace Spit.Views {

public const int CURRENT_INTERFACE = 4;

/**
 * A lightweight person record for views.  The host owns the database and
 * passes plain values so view plugins never need application-only types.
 */
public class PersonSummary : Object {
    public int64 id { get; private set; }
    public string? name { get; private set; }
    public int64 cover_face_id { get; private set; }
    public int face_count { get; private set; }
    
    public PersonSummary(int64 id, string? name, int64 cover_face_id, int face_count) {
        this.id = id;
        this.name = name;
        this.cover_face_id = cover_face_id;
        this.face_count = face_count;
    }
}


/**
 * One photo in a duplicate group.
 */
public class DuplicatePhoto : Object {
    public int64 id { get; private set; }
    public string? title { get; private set; }
    public string path { get; private set; }
    public int64 filesize { get; private set; }
    public int64 time_created { get; private set; }
    
    public DuplicatePhoto(int64 id, string? title, string path, int64 filesize,
        int64 time_created) {
        this.id = id;
        this.title = title;
        this.path = path;
        this.filesize = filesize;
        this.time_created = time_created;
    }
}

/**
 * One photo that has no exposure date in the library.
 *
 * The host supplies the plain values so a view can present the photo and offer
 * a quick way to assign a date without touching the database directly.
 */
public class UndatedPhoto : Object {
    public int64 id { get; private set; }
    public string? title { get; private set; }
    public string path { get; private set; }
    // File modification time at the last scan, or 0 when it is unavailable.
    public int64 file_timestamp { get; private set; }
    
    public UndatedPhoto(int64 id, string? title, string path, int64 file_timestamp) {
        this.id = id;
        this.title = title;
        this.path = path;
        this.file_timestamp = file_timestamp;
    }
}

/**
 * A group of photos with identical file-content hashes.
 */
public class DuplicateGroup : Object {
    // "exact" for identical files, "preview" for photos that share the same
    // embedded image preview but differ in file bytes or metadata.
    public string kind { get; private set; }
    public string hash { get; private set; }
    public DuplicatePhoto[] photos { get; private set; }
    
    public DuplicateGroup(string kind, string hash, DuplicatePhoto[] photos) {
        this.kind = kind;
        this.hash = hash;
        this.photos = photos;
    }
}

/**
 * A photo with a validated geographic location, for map views.
 */
public class GeoPhoto : Object {
    public int64 id { get; private set; }
    public double latitude { get; private set; }
    public double longitude { get; private set; }
    public int64 exposure_time { get; private set; }
    public string? title { get; private set; }

    public GeoPhoto(int64 id, double latitude, double longitude,
        int64 exposure_time, string? title) {
        this.id = id;
        this.latitude = latitude;
        this.longitude = longitude;
        this.exposure_time = exposure_time;
        this.title = title;
    }
}

/**
 * Optional marker for a view descriptor whose widget wants the whole page
 * rather than a scrolling viewport.  Map views implement this so drags and
 * wheel events belong to the map.
 */
public interface FillView : Object {
}

/**
 * Optional interface for a view widget that can reload its data when the
 * library changes while the page is open.  The host calls refresh() on the
 * GTK loop after library membership or item changes.
 */
public interface Refreshable : Object {
    public abstract void refresh();
}

/**
 * Host services offered to library views that present library data.
 */
public interface HostInterface : Spit.HostInterface {
    public abstract PersonSummary[] get_people();
    public abstract int64[] get_person_photo_ids(int64 person_id);
    public abstract Gdk.Pixbuf? get_face_thumbnail(int64 face_id, int size);
    public abstract Gdk.Pixbuf? get_photo_thumbnail(int64 photo_id, int size);
    public abstract void rename_person(int64 person_id, string? name);
    public abstract void merge_people(int64 target_person_id, int64 source_person_id);
    public abstract void delete_person(int64 person_id);
    public abstract void open_photo(int64 photo_id);
    public abstract DuplicateGroup[] get_duplicate_groups();
    public abstract void trash_photos(int64[] photo_ids);
    
    /**
     * Returns the photos whose library exposure time is still unset (zero).
     */
    public abstract UndatedPhoto[] get_undated_photos();
    
    /**
     * Assigns exposure times to photos.  The two arrays must have the same
     * length; each timestamp is applied to the matching photo ID.  The host
     * performs the change on the GTK thread as one undoable command and
     * attaches photos that had no event to a suitable event.
     */
    public abstract void set_photo_dates(int64[] photo_ids, int64[] timestamps);

    /**
     * Returns available photos with a stored location.  Trashed, offline and
     * blocked-folder photos are excluded.
     */
    public abstract GeoPhoto[] get_geotagged_photos();

    /**
     * Starts a background metadata pass for photos not yet inspected for GPS.
     * Calling it repeatedly while a pass is running is harmless.
     */
    public abstract void start_location_scan();

    /**
     * Number of photos still waiting to be inspected for GPS.
     */
    public abstract int get_location_scan_remaining();

    /**
     * Number of available photos in the library, for empty-state context.
     */
    public abstract int get_available_photo_count();
    
    //
    // For future expansion.
    //
    protected virtual void reserved0() {}
    protected virtual void reserved1() {}
    protected virtual void reserved2() {}
    protected virtual void reserved3() {}
    protected virtual void reserved4() {}
    protected virtual void reserved5() {}
    protected virtual void reserved6() {}
    protected virtual void reserved7() {}
}

/**
 * Search controls a view wants the host to show.  The names mirror the host's
 * SearchFilterCriteria but are kept in the Spit namespace so plugins do not
 * depend on application-only types.
 */
[Flags]
public enum SearchCapabilities {
    NONE = 0,
    TEXT = 1 << 0,
    FLAG = 1 << 1,
    MEDIA = 1 << 2,
    RATING = 1 << 3,
    ALL = 0x7FFFFFFF
}

public interface Descriptor : Object, Spit.Pluggable {
    /**
     * User-visible name for the sidebar entry and page title.
     */
    public abstract unowned string get_view_name();
    
    /**
     * Icon name for the sidebar entry, or null for the host default.
     */
    public abstract string? get_view_icon_name();
    
    /**
     * Capabilities that must be available from enabled media analyzers before
     * this view is shown.  Use Spit.MediaAnalysis.Capabilities.NONE for an
     * unconditional view.
     */
    public abstract Spit.MediaAnalysis.Capabilities get_required_capabilities();
    
    /**
     * Search controls to show for this view.  The People overview, for
     * example, asks for TEXT only; a future person detail view can request ALL.
     */
    public abstract SearchCapabilities get_search_capabilities();
    
    /**
     * Creates the widget shown by the host.  Called on the GTK main thread.
     * The returned widget is owned by the host after return.
     */
    public abstract Gtk.Widget create_view_widget(HostInterface host);
    
    //
    // For future expansion.
    //
    protected virtual void reserved0() {}
    protected virtual void reserved1() {}
    protected virtual void reserved2() {}
    protected virtual void reserved3() {}
    protected virtual void reserved4() {}
    protected virtual void reserved5() {}
    protected virtual void reserved6() {}
    protected virtual void reserved7() {}
}

}
