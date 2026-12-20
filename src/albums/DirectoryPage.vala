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

public class Albums.DirectoryPage : CheckerboardPage {
    public const string NAME = _("Albums");

    private class AlbumSearchViewFilter : SearchViewFilter {
        public override uint get_criteria() {
            return SearchFilterCriteria.NAME;
        }
        
        public override string? get_search_tooltip() {
            return _("Search albums by name");
        }
        
        public override bool predicate(DataView view) {
            Album? album = view.get_source() as Album;
            if (album == null)
                return false;

            if (is_string_empty(get_search_filter()))
                return true;

            string name = album.get_name().down();
            foreach (unowned string word in get_search_filter_words()) {
                if (!name.contains(word))
                    return false;
            }

            return true;
        }
    }

    private Gee.HashMap<Album, Albums.DirectoryItem> item_map =
        new Gee.HashMap<Album, Albums.DirectoryItem>();
    private AlbumSearchViewFilter search_filter = new AlbumSearchViewFilter();

    public DirectoryPage() {
        base (NAME);

        get_view().set_comparator(album_comparator, null);

        foreach (Album album in Album.global.get_all())
            add_album(album);

        Album.global.album_added.connect(on_album_added);
        Album.global.album_removed.connect(on_album_removed);
        Album.global.album_renamed.connect(on_album_renamed);

        init_item_context_menu("/AlbumsDirectoryContextMenu");
        init_page_context_menu("/AlbumsDirectoryContextMenu");
    }

    ~DirectoryPage() {
        Album.global.album_added.disconnect(on_album_added);
        Album.global.album_removed.disconnect(on_album_removed);
        Album.global.album_renamed.disconnect(on_album_renamed);
    }

    protected override void init_collect_ui_filenames(Gee.List<string> ui_filenames) {
        ui_filenames.add("albums_directory.ui");
        base.init_collect_ui_filenames(ui_filenames);
    }

    protected override Gtk.ActionEntry[] init_collect_action_entries() {
        Gtk.ActionEntry[] actions = base.init_collect_action_entries();

        Gtk.ActionEntry file = { "FileMenu", null, TRANSLATABLE, null, null, null };
        file.label = _("_File");
        actions += file;

        Gtk.ActionEntry edit = { "EditMenu", null, TRANSLATABLE, null, null, null };
        edit.label = _("_Edit");
        actions += edit;

        Gtk.ActionEntry view = { "ViewMenu", null, TRANSLATABLE, null, null, null };
        view.label = _("_View");
        actions += view;

        Gtk.ActionEntry albums = { "AlbumsMenu", null, TRANSLATABLE, null, null, null };
        albums.label = Resources.ALBUMS_MENU;
        actions += albums;

        Gtk.ActionEntry help = { "HelpMenu", null, TRANSLATABLE, null, null, null };
        help.label = _("_Help");
        actions += help;

        Gtk.ActionEntry new_album = { "NewAlbum", null, TRANSLATABLE, null, TRANSLATABLE,
            on_new_album };
        new_album.label = Resources.NEW_ALBUM_MENU;
        actions += new_album;

        Gtk.ActionEntry rename_album = { "RenameAlbum", null, TRANSLATABLE, "F2", TRANSLATABLE,
            on_rename_album };
        rename_album.label = Resources.RENAME_ALBUM_TITLE;
        actions += rename_album;

        Gtk.ActionEntry delete_album = { "DeleteAlbum", null, TRANSLATABLE, null, TRANSLATABLE,
            on_delete_album };
        delete_album.label = Resources.DELETE_ALBUM_TITLE;
        actions += delete_album;

        return actions;
    }

    protected override Gtk.ToggleActionEntry[] init_collect_toggle_action_entries() {
        Gtk.ToggleActionEntry[] actions = base.init_collect_toggle_action_entries();

        Gtk.ToggleActionEntry multiple = { "ShowMultipleAlbumImages", null, TRANSLATABLE, null,
            TRANSLATABLE, on_show_multiple_images,
            Config.get_instance().get_albums_show_multiple_images() };
        multiple.label = Resources.ALBUM_MULTIPLE_IMAGES_MENU;
        multiple.tooltip = Resources.ALBUM_MULTIPLE_IMAGES_TOOLTIP;
        actions += multiple;

        return actions;
    }

    protected override void update_actions(int selected_count, int count) {
        set_action_sensitive("RenameAlbum", selected_count == 1);
        set_action_sensitive("DeleteAlbum", selected_count == 1);

        base.update_actions(selected_count, count);
    }

    protected override string get_view_empty_message() {
        return _("No albums");
    }

    protected override string get_filter_no_match_message() {
        return _("No albums found");
    }

    public override void on_item_activated(CheckerboardItem item, CheckerboardPage.Activator
        activator, CheckerboardPage.KeyboardModifiers modifiers) {
        Albums.DirectoryItem album_item = (Albums.DirectoryItem) item;
        LibraryWindow.get_app().switch_to_album(album_item.album);
    }

    public override SearchViewFilter get_search_view_filter() {
        return search_filter;
    }

    private static int64 album_comparator(void *a, void *b) {
        Albums.DirectoryItem *a_item = (Albums.DirectoryItem *) a;
        Albums.DirectoryItem *b_item = (Albums.DirectoryItem *) b;

        return (int64) String.precollated_compare(a_item->album.get_name(),
            a_item->album.get_name_collation_key(), b_item->album.get_name(),
            b_item->album.get_name_collation_key());
    }

    private void add_album(Album album) {
        if (item_map.has_key(album))
            return;

        Albums.DirectoryItem item = new Albums.DirectoryItem(album);
        item_map.set(album, item);
        get_view().add(item);
    }

    private void on_album_added(Album album) {
        add_album(album);
    }

    private void on_album_removed(Album album) {
        Albums.DirectoryItem? item = item_map.get(album);
        if (item == null)
            return;

        item_map.unset(album);

        DataView? view = get_view().get_view_for_source(album);
        if (view != null) {
            Marker marker = get_view().start_marking();
            marker.mark(view);
            get_view().remove_marked(marker);
        }
    }

    private void on_album_renamed(Album album, string old_name) {
        get_view().set_comparator(album_comparator, null);
    }

    private void on_show_multiple_images(Gtk.Action action) {
        bool show = ((Gtk.ToggleAction) action).get_active();
        Config.get_instance().set_albums_show_multiple_images(show);

        foreach (Albums.DirectoryItem item in item_map.values)
            item.refresh_cover();
    }

    private void on_new_album() {
        LibraryWindow.get_app().create_album();
    }

    private void on_rename_album() {
        if (get_view().get_selected_count() != 1)
            return;

        Albums.DirectoryItem item = (Albums.DirectoryItem) get_view().get_selected_at(0);
        AlbumNameDialog dialog = new AlbumNameDialog(Resources.RENAME_ALBUM_TITLE,
            item.album.get_name());
        string? name = dialog.execute();
        if (name == null || name == item.album.get_name())
            return;

        if (Album.global.exists(name)) {
            AppWindow.error_message(Resources.rename_album_exists_message(name));

            return;
        }

        get_command_manager().execute(new RenameAlbumCommand(item.album, name));
    }

    private void on_delete_album() {
        if (get_view().get_selected_count() != 1)
            return;

        Albums.DirectoryItem item = (Albums.DirectoryItem) get_view().get_selected_at(0);
        if (Dialogs.confirm_delete_album(item.album))
            get_command_manager().execute(new DeleteAlbumCommand(item.album));
    }
}
