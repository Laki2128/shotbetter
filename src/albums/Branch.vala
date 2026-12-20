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

public class Albums.Branch : Sidebar.Branch {
    private Gee.HashMap<Album, Albums.SidebarEntry> entry_map =
        new Gee.HashMap<Album, Albums.SidebarEntry>();

    public Branch() {
        base (new Albums.MasterDirectoryEntry(),
            Sidebar.Branch.Options.AUTO_OPEN_ON_NEW_CHILD
                | Sidebar.Branch.Options.STARTUP_EXPAND_TO_FIRST_CHILD,
            comparator);

        foreach (Album album in Album.global.get_all())
            add_album(album);

        Album.global.album_added.connect(on_album_added);
        Album.global.album_removed.connect(on_album_removed);
        Album.global.album_renamed.connect(on_album_renamed);
    }

    ~Branch() {
        Album.global.album_added.disconnect(on_album_added);
        Album.global.album_removed.disconnect(on_album_removed);
        Album.global.album_renamed.disconnect(on_album_renamed);
    }

    public Albums.SidebarEntry? get_entry_for_album(Album album) {
        return entry_map.get(album);
    }

    private static int comparator(Sidebar.Entry a, Sidebar.Entry b) {
        if (a == b)
            return 0;

        return Album.compare_names(((Albums.SidebarEntry) a).for_album(),
            ((Albums.SidebarEntry) b).for_album());
    }

    private void add_album(Album album) {
        Albums.SidebarEntry entry = new Albums.SidebarEntry(album);
        entry_map.set(album, entry);
        graft(get_root(), entry);
    }

    private void on_album_added(Album album) {
        add_album(album);
    }

    private void on_album_removed(Album album) {
        Albums.SidebarEntry? entry = entry_map.get(album);
        assert(entry != null);

        bool removed = entry_map.unset(album);
        assert(removed);

        prune(entry);
    }

    private void on_album_renamed(Album album, string old_name) {
        Albums.SidebarEntry? entry = entry_map.get(album);
        assert(entry != null);

        entry.sidebar_name_changed(album.get_name());
        entry.sidebar_tooltip_changed(entry.get_sidebar_tooltip());
        reorder(entry);
    }
}

public class Albums.MasterDirectoryEntry : Sidebar.SimplePageEntry, Sidebar.ExpandableEntry,
    Sidebar.InternalDropTargetEntry {
    public MasterDirectoryEntry() {
    }

    public override string get_sidebar_name() {
        return Albums.DirectoryPage.NAME;
    }

    public override Icon? get_sidebar_icon() {
        return Albums.albums_icon;
    }

    public Icon? get_sidebar_open_icon() {
        return Albums.albums_open_icon;
    }

    public Icon? get_sidebar_closed_icon() {
        return Albums.albums_closed_icon;
    }

    protected override Page create_page() {
        return new Albums.DirectoryPage();
    }

    public bool internal_drop_received(Gee.List<MediaSource> media) {
        return LibraryWindow.get_app().create_album(media);
    }
}

public class Albums.SidebarEntry : Sidebar.SimplePageEntry, Sidebar.RenameableEntry,
    Sidebar.DestroyableEntry, Sidebar.InternalDropTargetEntry {
    private Album album;

    public SidebarEntry(Album album) {
        this.album = album;
    }

    public Album for_album() {
        return album;
    }

    public override string get_sidebar_name() {
        return album.get_name();
    }

    public override Icon? get_sidebar_icon() {
        return Albums.album_icon;
    }

    protected override Page create_page() {
        return new Albums.AlbumPage(album);
    }

    public void rename(string new_name) {
        string? prepped = Album.prep_album_name(new_name);
        if (prepped == null || prepped == album.get_name())
            return;

        if (Album.global.exists(prepped))
            AppWindow.error_message(Resources.rename_album_exists_message(prepped));
        else
            AppWindow.get_command_manager().execute(new RenameAlbumCommand(album, prepped));
    }

    public void destroy_source() {
        if (Dialogs.confirm_delete_album(album))
            AppWindow.get_command_manager().execute(new DeleteAlbumCommand(album));
    }

    public bool internal_drop_received(Gee.List<MediaSource> media) {
        AppWindow.get_command_manager().execute(new AlbumAddRemoveSourcesCommand(album,
            Album.source_ids_of(media), true));

        return true;
    }
}
