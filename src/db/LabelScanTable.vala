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
 * Records analysis attempts per content-search model.
 *
 * A successful embedding always writes a row.  A failed attempt also writes
 * one when a provider supported the photo (see LabelIndexer), so such photos
 * are not retried by every automatic pass; an explicit scan retries them
 * because they still have no embedding.  Attempts made while no provider
 * supports the photo write nothing, so installing a helper later still runs.
 * Changing the model ID makes the photo unscanned again because vectors from
 * different models cannot be compared.
 */
public class LabelScanTable : KeyedPhotoLedgerTable {
    private static LabelScanTable? instance = null;
    
    private LabelScanTable() {
        base("LabelScanTable", "model_id", "scanned_at",
            "LabelScanScannedAtIndex", "scanned_at");
    }
    
    public static LabelScanTable get_instance() {
        if (instance == null)
            instance = new LabelScanTable();
        
        return instance;
    }
    
    public bool is_scanned(PhotoID photo_id, string model_id) {
        return is_keyed(photo_id.id, model_id);
    }
    
    public void mark_scanned(PhotoID photo_id, string model_id) throws DatabaseError {
        mark_keyed(photo_id.id, model_id, "LabelScanTable.mark_scanned");
    }
    
    /**
     * Returns the model ID with the most recent successful scan, or null when
     * no photo has been embedded yet.
     */
    public string? get_latest_model_id() {
        return get_latest_key();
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

    /**
     * Distinct analysable photos attempted for this model, including attempts
     * that produced no embedding.  See count_for_model() on the embedding
     * table for the predicate contract.
     */
    public int count_for_model(string model_id, string available_condition) {
        Sqlite.Statement stmt;
        string query = "SELECT COUNT(*) FROM (SELECT DISTINCT s.photo_id "
            + "FROM LabelScanTable s JOIN PhotoTable p ON p.id = s.photo_id "
            + "WHERE s.model_id=? AND " + available_condition + ")";
        int res = db.prepare_v2(query, -1, out stmt);
        if (res != Sqlite.OK) {
            GLib.warning("LabelScanTable.count_for_model: [%d] %s (query: %s)",
                res, db.errmsg(), query);

            return 0;
        }
        assert(stmt.bind_text(1, model_id) == Sqlite.OK);

        return (stmt.step() == Sqlite.ROW) ? stmt.column_int(0) : 0;
    }

    public void remove_other_models(string keep_model_id) throws DatabaseError {
        Sqlite.Statement stmt;
        int res = db.prepare_v2("DELETE FROM LabelScanTable "
            + "WHERE model_id != ?", -1, out stmt);
        assert(res == Sqlite.OK);
        res = stmt.bind_text(1, keep_model_id);
        assert(res == Sqlite.OK);
        res = stmt.step();
        if (res != Sqlite.DONE)
            throw_error("LabelScanTable.remove_other_models", res);
    }
}
