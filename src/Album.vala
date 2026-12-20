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

public class AlbumCollection : Object {
    private Gee.HashMap<string, Album> album_map = new Gee.HashMap<string, Album>();
    private Gee.HashMap<string, Album> name_map = new Gee.HashMap<string, Album>(
        Album.hash_name_string, Album.equal_name_strings);

    public signal void album_added(Album album);
    public signal void album_removed(Album album);
    public signal void album_renamed(Album album, string old_name);

    private static string album_key(AlbumID album_id) {
        return album_id.id.to_string();
    }

    public Gee.Collection<Album> get_all() {
        return album_map.values.read_only_view;
    }

    public Album? fetch(AlbumID album_id) {
        return album_map.get(album_key(album_id));
    }

    public Album? fetch_by_name(string name) {
        return name_map.get(name);
    }

    public bool exists(string name) {
        return name_map.has_key(name);
    }

    public Album? create(string name, Gee.Collection<string>? source_ids = null,
        time_t time_created = 0) {
        string? prepped = Album.prep_album_name(name);
        if (prepped == null || exists(prepped))
            return null;

        try {
            AlbumRow row = AlbumTable.get_instance().add(prepped, time_created);
            if (source_ids != null) {
                foreach (string source_id in source_ids)
                    AlbumTable.get_instance().add_source(row.album_id, source_id);
            }

            Album album = new Album(row, source_ids);
            add_album(album);

            return album;
        } catch (DatabaseError err) {
            AppWindow.database_error(err);

            return null;
        }
    }

    // Recreates an album with its original ID for undo/redo.
    public Album? restore(AlbumID album_id, string name, Gee.Collection<string> source_ids,
        time_t time_created) {
        if (album_map.has_key(album_key(album_id)))
            return album_map.get(album_key(album_id));

        string? prepped = Album.prep_album_name(name);
        if (prepped == null || exists(prepped))
            return null;

        try {
            AlbumRow row = AlbumRow();
            row.album_id = album_id;
            row.name = prepped;
            row.time_created = time_created;

            AlbumTable.get_instance().create_from_row(row);
            foreach (string source_id in source_ids)
                AlbumTable.get_instance().add_source(album_id, source_id);

            Album album = new Album(row, source_ids);
            add_album(album);

            return album;
        } catch (DatabaseError err) {
            AppWindow.database_error(err);

            return null;
        }
    }

    public bool destroy(AlbumID album_id) {
        Album? album = fetch(album_id);
        if (album == null)
            return false;

        bool removed = album_map.unset(album_key(album_id));
        assert(removed);
        name_map.unset(album.get_name());

        // Let the sidebar discard the album's page before tearing down the model.
        album_removed(album);
        album.destroy();

        return true;
    }

    internal void notify_renamed(Album album, string old_name) {
        name_map.unset(old_name);
        name_map.set(album.get_name(), album);

        album_renamed(album, old_name);
    }

    private void add_album(Album album) {
        album_map.set(album_key(album.get_album_id()), album);
        name_map.set(album.get_name(), album);

        album_added(album);
    }

    internal void add_loaded(Album album) {
        album_map.set(album_key(album.get_album_id()), album);
        name_map.set(album.get_name(), album);
    }
}

public class Album : ThumbnailSource {
    public const string TYPENAME = "album";

    public static AlbumCollection global = null;

    private AlbumRow row;
    private ViewCollection media_views;
    private string? name_collation_key = null;
    private bool terminating = false;

    public signal void renamed();
    public signal void contents_changed();

    internal Album(AlbumRow row, Gee.Collection<string>? source_ids) {
        this.row = row;
        this.row.source_id_list = new Gee.HashSet<string>();

        if (source_ids != null)
            this.row.source_id_list.add_all(source_ids);

        // Resolve source IDs before the view starts notifying, so loading an album does not
        // rewrite its membership.
        Gee.ArrayList<ThumbnailView> thumbnail_views = new Gee.ArrayList<ThumbnailView>();
        Gee.HashSet<string> resolved_ids = new Gee.HashSet<string>();
        foreach (string source_id in this.row.source_id_list) {
            MediaSource? source =
                (MediaSource?) MediaCollectionRegistry.get_instance().fetch_media(source_id);
            if (source == null)
                continue;

            resolved_ids.add(source_id);
            thumbnail_views.add(new ThumbnailView(source));
        }

        media_views = new ViewCollection("ViewCollection for album %s".printf(
            row.album_id.id.to_string()));
        media_views.add_many(thumbnail_views);

        // Drop references to media that no longer exists in the library.
        if (resolved_ids.size != this.row.source_id_list.size) {
            this.row.source_id_list = resolved_ids;
            try {
                AlbumTable.get_instance().set_sources(row.album_id, resolved_ids);
            } catch (DatabaseError err) {
                AppWindow.database_error(err);
            }
        }

        media_views.contents_altered.connect(on_media_views_contents_altered);
        LibraryPhoto.global.items_destroyed.connect(on_sources_destroyed);
        Video.global.items_destroyed.connect(on_sources_destroyed);
        LibraryPhoto.global.items_altered.connect(on_media_altered);
        Video.global.items_altered.connect(on_media_altered);
    }

    public static void init(ProgressMonitor? monitor) {
        global = new AlbumCollection();

        Gee.List<AlbumRow?> rows = null;
        Gee.HashMap<string, Gee.HashSet<string>> memberships = null;
        try {
            rows = AlbumTable.get_instance().get_all_rows();
            memberships = AlbumTable.get_instance().get_all_memberships();
        } catch (DatabaseError err) {
            AppWindow.database_error(err);

            return;
        }

        int count = rows.size;
        for (int ctr = 0; ctr < count; ctr++) {
            AlbumRow row = rows.get(ctr);
            Gee.HashSet<string>? source_ids = memberships.get(row.album_id.id.to_string());
            if (source_ids == null)
                source_ids = new Gee.HashSet<string>();

            global.add_loaded(new Album(row, source_ids));

            if (monitor != null)
                monitor(ctr + 1, count);
        }
    }

    public static void terminate() {
    }

    public static int compare_names(void *a, void *b) {
        Album *aalbum = (Album *) a;
        Album *balbum = (Album *) b;

        return String.precollated_compare(aalbum->get_name(), aalbum->get_name_collation_key(),
            balbum->get_name(), balbum->get_name_collation_key());
    }

    public static uint hash_name_string(void *a) {
        return String.collated_hash(a);
    }

    public static bool equal_name_strings(void *a, void *b) {
        return String.collated_equals(a, b);
    }

    public static string? prep_album_name(string name) {
        string? prepped = prepare_input_text(name, PrepareInputTextOptions.DEFAULT,
            DEFAULT_USER_TEXT_INPUT_LENGTH);

        return (is_string_empty(prepped)) ? null : prepped;
    }

    public static Gee.ArrayList<string> source_ids_of(Gee.Collection<MediaSource> sources) {
        Gee.ArrayList<string> source_ids = new Gee.ArrayList<string>();
        foreach (MediaSource source in sources)
            source_ids.add(source.get_source_id());

        return source_ids;
    }

    public AlbumID get_album_id() {
        return row.album_id;
    }

    public override string get_name() {
        return row.name;
    }

    public string get_name_collation_key() {
        if (name_collation_key == null)
            name_collation_key = row.name.collate_key();

        return name_collation_key;
    }

    public time_t get_time_created() {
        return row.time_created;
    }

    public override string get_typename() {
        return TYPENAME;
    }

    public override int64 get_instance_id() {
        return row.album_id.id;
    }

    public override Gdk.Pixbuf? get_thumbnail(int scale) throws Error {
        MediaSource? cover = get_cover_source();

        return (cover != null) ? cover.get_thumbnail(scale) : null;
    }

    public override Gdk.Pixbuf? create_thumbnail(int scale) throws Error {
        MediaSource? cover = get_cover_source();

        return (cover != null) ? cover.create_thumbnail(scale) : null;
    }

    public override PhotoFileFormat get_preferred_thumbnail_format() {
        MediaSource? cover = get_cover_source();

        return (cover != null) ? cover.get_preferred_thumbnail_format()
            : PhotoFileFormat.get_system_default_format();
    }

    public MediaSource? get_cover_source() {
        Gee.ArrayList<MediaSource> covers = get_cover_sources(1);

        return (covers.size > 0) ? covers[0] : null;
    }

    // Returns up to limit media sources ordered by exposure time, most recent first.  Used for
    // single-image and collage album covers.
    public Gee.ArrayList<MediaSource> get_cover_sources(int limit) {
        Gee.ArrayList<MediaSource> covers = new Gee.ArrayList<MediaSource>();
        if (limit <= 0)
            return covers;

        foreach (MediaSource source in get_sources()) {
            time_t source_time = get_effective_exposure_time(source);

            int index = 0;
            for (; index < covers.size; index++) {
                MediaSource other = covers.get(index);
                time_t other_time = get_effective_exposure_time(other);
                if (source_time > other_time)
                    break;
            }

            covers.insert(index, source);
            if (covers.size > limit)
                covers.remove_at(limit);
        }

        return covers;
    }

    public override string to_string() {
        return "Album %s (%d sources)".printf(row.name, media_views.get_count());
    }

    public bool rename(string name) {
        string? prepped = prep_album_name(name);
        if (prepped == null)
            return false;

        if (prepped == row.name)
            return true;

        Album? existing = global.fetch_by_name(prepped);
        if (existing != null && existing != this)
            return false;

        try {
            AlbumTable.get_instance().rename(row.album_id, prepped);
        } catch (DatabaseError err) {
            AppWindow.database_error(err);

            return false;
        }

        string old_name = row.name;
        row.name = prepped;
        name_collation_key = null;

        global.notify_renamed(this, old_name);
        renamed();

        return true;
    }

    public void attach(MediaSource source) {
        if (!media_views.has_view_for_source(source))
            media_views.add(new ThumbnailView(source));
    }

    public void attach_many(Gee.Collection<MediaSource> sources) {
        Gee.ArrayList<ThumbnailView> view_list = new Gee.ArrayList<ThumbnailView>();
        foreach (MediaSource source in sources) {
            if (!media_views.has_view_for_source(source))
                view_list.add(new ThumbnailView(source));
        }

        if (view_list.size > 0)
            media_views.add_many(view_list);
    }

    public bool detach(MediaSource source) {
        DataView? view = media_views.get_view_for_source(source);
        if (view == null)
            return false;

        media_views.remove_marked(media_views.mark(view));

        return true;
    }

    public int detach_many(Gee.Collection<MediaSource> sources) {
        int count = 0;

        Marker marker = media_views.start_marking();
        foreach (MediaSource source in sources) {
            DataView? view = media_views.get_view_for_source(source);
            if (view == null)
                continue;

            marker.mark(view);
            count++;
        }

        media_views.remove_marked(marker);

        return count;
    }

    public bool contains(MediaSource source) {
        return media_views.has_view_for_source(source);
    }

    public int get_sources_count() {
        return media_views.get_count();
    }

    public Gee.Collection<MediaSource> get_sources() {
        return (Gee.Collection<MediaSource>) media_views.get_sources();
    }

    public Gee.ArrayList<string> get_source_ids() {
        Gee.ArrayList<string> source_ids = new Gee.ArrayList<string>();
        source_ids.add_all(row.source_id_list);

        return source_ids;
    }

    public void mirror_sources(ViewCollection view, CreateView mirroring_ctor) {
        view.mirror(media_views, mirroring_ctor, null);
    }

    public override void destroy() {
        if (terminating)
            return;

        terminating = true;

        media_views.contents_altered.disconnect(on_media_views_contents_altered);
        LibraryPhoto.global.items_destroyed.disconnect(on_sources_destroyed);
        Video.global.items_destroyed.disconnect(on_sources_destroyed);
        LibraryPhoto.global.items_altered.disconnect(on_media_altered);
        Video.global.items_altered.disconnect(on_media_altered);

        media_views.clear();

        try {
            AlbumTable.get_instance().remove(row.album_id);
        } catch (DatabaseError err) {
            AppWindow.database_error(err);
        }

        internal_mark_for_destroy();
        base.destroy();
    }

    private void on_media_views_contents_altered(Gee.Iterable<DataView>? added,
        Gee.Iterable<DataView>? removed) {
        if (added != null) {
            foreach (DataView view in added) {
                string source_id = ((MediaSource) view.get_source()).get_source_id();
                if (row.source_id_list.contains(source_id))
                    continue;

                try {
                    AlbumTable.get_instance().add_source(row.album_id, source_id);
                    row.source_id_list.add(source_id);
                } catch (DatabaseError err) {
                    AppWindow.database_error(err);
                }
            }
        }

        if (removed != null) {
            foreach (DataView view in removed) {
                string source_id = ((MediaSource) view.get_source()).get_source_id();
                if (!row.source_id_list.contains(source_id))
                    continue;

                try {
                    AlbumTable.get_instance().remove_source(row.album_id, source_id);
                    row.source_id_list.remove(source_id);
                } catch (DatabaseError err) {
                    AppWindow.database_error(err);
                }
            }
        }

        if (added != null || removed != null)
            contents_changed();
    }

    private void on_media_altered(Gee.Map<DataObject, Alteration> altered) {
        foreach (DataObject object in altered.keys) {
            if (!media_views.has_view_for_source((DataSource) object))
                continue;

            if (!altered.get(object).has_subject("image")
                && !altered.get(object).has_detail("metadata", "orientation"))
                continue;

            contents_changed();

            break;
        }
    }

    private void on_sources_destroyed(Gee.Collection<DataSource> sources) {
        detach_many((Gee.Collection<MediaSource>) sources);
    }
}
