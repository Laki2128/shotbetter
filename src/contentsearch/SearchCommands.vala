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

namespace ContentSearch {

private static int64[] photo_ids_of(Gee.Collection<LibraryPhoto> photos) {
    int64[] ids = new int64[0];
    foreach (LibraryPhoto photo in photos)
        ids += photo.get_photo_id().id;
    
    return ids;
}

private static string query_key_or_raw(string query) {
    string? normalized = normalize_query(query);
    
    return (normalized != null) ? normalized : query.strip().down();
}

/**
 * Marks photos as "not a match" for a query.  The rows survive re-embedding
 * and model changes; undo restores the previous rejection state.
 */
public class RejectSearchMatchCommand : Command {
    private int64[] photo_ids;
    private string query_key;
    
    public RejectSearchMatchCommand(Gee.Collection<LibraryPhoto> photos, string query) {
        base (ngettext("This Is Not a Match", "These Are Not Matches", photos.size),
            _("Reject the selected photos for this search"));
        
        photo_ids = photo_ids_of(photos);
        query_key = query_key_or_raw(query);
    }
    
    public override void execute() {
        apply(true);
    }
    
    public override void undo() {
        apply(false);
    }
    
    private void apply(bool reject) {
        try {
            foreach (int64 photo_id in photo_ids) {
                if (reject)
                    SearchRejectionTable.get_instance().reject(PhotoID(photo_id), query_key);
                else
                    SearchRejectionTable.get_instance().restore(PhotoID(photo_id), query_key);
            }
        } catch (DatabaseError err) {
            warning("Unable to update search rejections: %s", err.message);
        }
        
        SearchService.get_instance().notify_rejections_changed(query_key);
    }
}

/**
 * The inverse operation: restores photos that were previously rejected.
 */
public class RestoreSearchMatchCommand : Command {
    private int64[] photo_ids;
    private string query_key;
    
    public RestoreSearchMatchCommand(Gee.Collection<LibraryPhoto> photos, string query) {
        base (ngettext("Restore Search Match", "Restore Search Matches", photos.size),
            _("Allow the selected photos to match this search again"));
        
        photo_ids = photo_ids_of(photos);
        query_key = query_key_or_raw(query);
    }
    
    public override void execute() {
        apply(false);
    }
    
    public override void undo() {
        apply(true);
    }
    
    private void apply(bool reject) {
        try {
            foreach (int64 photo_id in photo_ids) {
                if (reject)
                    SearchRejectionTable.get_instance().reject(PhotoID(photo_id), query_key);
                else
                    SearchRejectionTable.get_instance().restore(PhotoID(photo_id), query_key);
            }
        } catch (DatabaseError err) {
            warning("Unable to update search rejections: %s", err.message);
        }
        
        SearchService.get_instance().notify_rejections_changed(query_key);
    }
}

/**
 * Removes every rejection for one query.  Undo re-applies exactly the rows
 * that existed before the reset.
 */
public class ResetSearchRejectionsCommand : Command {
    private int64[] photo_ids;
    private string query_key;
    
    public ResetSearchRejectionsCommand(string query) {
        base (_("Reset Search Corrections"), _("Restore all rejected photos for this search"));
        
        query_key = query_key_or_raw(query);
        Gee.HashSet<int64?> rejected = SearchRejectionTable.get_instance()
            .get_rejected_photo_ids(query_key);
        photo_ids = new int64[0];
        foreach (int64? photo_id in rejected) {
            if (photo_id != null)
                photo_ids += photo_id;
        }
    }
    
    public override void execute() {
        try {
            SearchRejectionTable.get_instance().remove_all_for_query(query_key);
        } catch (DatabaseError err) {
            warning("Unable to reset search corrections: %s", err.message);
        }
        
        SearchService.get_instance().notify_rejections_changed(query_key);
    }
    
    public override void undo() {
        try {
            foreach (int64 photo_id in photo_ids)
                SearchRejectionTable.get_instance().reject(PhotoID(photo_id), query_key);
        } catch (DatabaseError err) {
            warning("Unable to restore search corrections: %s", err.message);
        }
        
        SearchService.get_instance().notify_rejections_changed(query_key);
    }
}

}
