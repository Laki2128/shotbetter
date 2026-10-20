/* Copyright 2011 Yorba Foundation
 *
 * This software is licensed under the GNU Lesser General Public License
 * (version 2.1 or later).  See the COPYING file in this distribution. 
 */

public class Library.FavoritesBranch : Sidebar.RootOnlyBranch {
    public FavoritesBranch() {
        base (new Library.FavoritesSidebarEntry());
    }
}

public class Library.FavoritesSidebarEntry : Sidebar.SimplePageEntry,
    Sidebar.InternalDropTargetEntry {
    public FavoritesSidebarEntry() {
    }
    
    public override string get_sidebar_name() {
        return FavoritesPage.NAME;
    }
    
    public override Icon? get_sidebar_icon() {
        return new ThemedIcon(Resources.ICON_FAVORITE);
    }
    
    protected override Page create_page() {
        return new FavoritesPage();
    }
    
    public bool internal_drop_received(Gee.List<MediaSource> media) {
        AppWindow.get_command_manager().execute(new FlagUnflagCommand(media, true));
        
        return true;
    }
}
