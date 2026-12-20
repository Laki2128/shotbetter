/* SPDX-License-Identifier: GPL-3.0-or-later
 * Copyright 2010-2011 Yorba Foundation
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

public class FavoritesPage : CollectionPage {
    public const string NAME = _("Favorites");
    
    private class FavoritesViewManager : CollectionViewManager {
        public FavoritesViewManager(FavoritesPage owner) {
            base (owner);
        }
        
        public override bool include_in_view(DataSource source) {
            Flaggable? flaggable = source as Flaggable;
            
            return (flaggable != null) && flaggable.is_flagged();
        }
    }
    
    private class FavoritesSearchViewFilter : CollectionPage.CollectionSearchViewFilter {
        public override uint get_criteria() {
            return SearchFilterCriteria.TEXT | SearchFilterCriteria.MEDIA | 
                SearchFilterCriteria.RATING | SearchFilterCriteria.TOKENS;
        }
    }
    
    private ViewManager view_manager;
    private Alteration prereq = new Alteration("metadata", "flagged");
    private FavoritesSearchViewFilter search_filter = new FavoritesSearchViewFilter();
    
    public FavoritesPage() {
        base (NAME);
        
        view_manager = new FavoritesViewManager(this);
        
        foreach (MediaSourceCollection sources in MediaCollectionRegistry.get_instance().get_all())
            get_view().monitor_source_collection(sources, view_manager, prereq);
    }
    
    protected override void get_config_photos_sort(out bool sort_order, out int sort_by) {
        Config.get_instance().get_library_photos_sort(out sort_order, out sort_by);
    }

    protected override void set_config_photos_sort(bool sort_order, int sort_by) {
        Config.get_instance().set_library_photos_sort(sort_order, sort_by);
    }
    
    public override SearchViewFilter get_search_view_filter() {
        return search_filter;
    }
}
