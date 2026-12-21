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
 * Records which photos have been analysed by which face model.
 *
 * A row is written even when no faces were found, so an empty photo is not
 * scanned again.  A different model_id marks the photo as unscanned because
 * embeddings from different models cannot be compared.
 */
public class FaceScanTable : KeyedPhotoLedgerTable {
    private static FaceScanTable? instance = null;
    
    private FaceScanTable() {
        base("FaceScanTable", "model_id", "scanned_at");
    }
    
    public static FaceScanTable get_instance() {
        if (instance == null)
            instance = new FaceScanTable();
        
        return instance;
    }
    
    public bool is_scanned(PhotoID photo_id, string model_id) {
        return is_keyed(photo_id.id, model_id);
    }

    /** Returns all photo ids already scanned for a model in one query. */
    public Gee.HashSet<int64?> get_scanned_photo_ids(string model_id) {
        return get_keyed_photo_ids(model_id);
    }
    
    public void mark_scanned(PhotoID photo_id, string model_id) throws DatabaseError {
        mark_keyed(photo_id.id, model_id, "FaceScanTable.mark_scanned");
    }
    
    public void remove_for_photo(PhotoID photo_id) throws DatabaseError {
        base.remove_for_photo(photo_id.id);
    }
    
    public new void remove_all() throws DatabaseError {
        base.remove_all();
    }
    
    public int count() {
        return count_rows();
    }
}
