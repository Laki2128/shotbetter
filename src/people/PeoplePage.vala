/* Copyright 2026
 *
 * This software is licensed under the GNU Lesser General Public License
 * (version 2.1 or later).  See the COPYING file in this distribution.
 */

/**
 * Barebones People view.
 *
 * The page is wired into the sidebar and the normal collection UI so the
 * upcoming face-detection and clustering work has a stable place to render
 * people.  It intentionally contains no source collection yet: a real
 * implementation should monitor face/person data and display one tile per
 * clustered person, opening a filtered photo page when activated.
 */
public class PeoplePage : CollectionPage {
    public const string NAME = _("People");
    
    public PeoplePage() {
        base (NAME);
        
        // TODO: monitor a People/Face collection here and populate the view with
        // person tiles (or a dedicated PeopleDirectoryItem) instead of photos.
    }
    
    protected override string get_view_empty_message() {
        return _("No people yet. Face detection and clustering are not implemented.");
    }
    
    protected override string get_filter_no_match_message() {
        return _("No matching people");
    }
    
    protected override void get_config_photos_sort(out bool sort_order, out int sort_by) {
        Config.get_instance().get_library_photos_sort(out sort_order, out sort_by);
    }
    
    protected override void set_config_photos_sort(bool sort_order, int sort_by) {
        Config.get_instance().set_library_photos_sort(sort_order, sort_by);
    }
}
