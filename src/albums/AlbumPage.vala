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

public class Albums.AlbumPage : CollectionPage {
    private Album album;

    public AlbumPage(Album album) {
        base (album.get_name());

        this.album = album;

        album.mirror_sources(get_view(), create_thumbnail);
        album.renamed.connect(on_album_renamed);

        init_page_context_menu("/AlbumContextMenu");
    }

    ~AlbumPage() {
        album.renamed.disconnect(on_album_renamed);
        get_view().halt_mirroring();
    }

    public Album get_album() {
        return album;
    }

    protected override void init_collect_ui_filenames(Gee.List<string> ui_filenames) {
        base.init_collect_ui_filenames(ui_filenames);
        ui_filenames.add("albums.ui");
    }

    protected override void get_config_photos_sort(out bool sort_order, out int sort_by) {
        Config.get_instance().get_event_photos_sort(out sort_order, out sort_by);
    }

    protected override void set_config_photos_sort(bool sort_order, int sort_by) {
        Config.get_instance().set_event_photos_sort(sort_order, sort_by);
    }

    protected override Gtk.ActionEntry[] init_collect_action_entries() {
        Gtk.ActionEntry[] actions = base.init_collect_action_entries();

        Gtk.ActionEntry rename_album = { "RenameAlbum", null, TRANSLATABLE, null, null,
            on_rename_album };
        actions += rename_album;

        Gtk.ActionEntry delete_album = { "DeleteAlbum", null, TRANSLATABLE, null, null,
            on_delete_album };
        actions += delete_album;

        Gtk.ActionEntry remove_from_album = { "RemoveFromAlbum", null, TRANSLATABLE, null, null,
            on_remove_from_album };
        actions += remove_from_album;

        return actions;
    }

    private void on_album_renamed() {
        set_page_name(album.get_name());
        update_actions(get_view().get_selected_count(), get_view().get_count());
    }

    protected override void update_actions(int selected_count, int count) {
        string name = album.get_name();

        set_action_details("RenameAlbum", Resources.rename_album_menu(name),
            Resources.rename_album_tooltip(name), true);
        set_action_details("DeleteAlbum", Resources.delete_album_menu(name),
            Resources.delete_album_tooltip(name, album.get_sources_count()), true);
        set_action_details("RemoveFromAlbum",
            Resources.remove_from_album_menu(name, selected_count),
            Resources.remove_from_album_tooltip(name, selected_count), selected_count > 0);

        base.update_actions(selected_count, count);
    }

    private void on_rename_album() {
        LibraryWindow.get_app().rename_album_in_sidebar(album);
    }

    private void on_delete_album() {
        if (Dialogs.confirm_delete_album(album))
            get_command_manager().execute(new DeleteAlbumCommand(album));
    }

    private void on_remove_from_album() {
        if (get_view().get_selected_count() == 0)
            return;

        get_command_manager().execute(new AlbumAddRemoveSourcesCommand(album,
            Album.source_ids_of((Gee.Collection<MediaSource>) get_view().get_selected_sources()),
            false));
    }
}
