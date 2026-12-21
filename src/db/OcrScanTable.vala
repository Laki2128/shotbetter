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

public class OcrScanRow : Object {
    public int64 photo_id = 0;
    public string engine_key = "";
    public time_t scanned_at = 0;
}

/**
 * Records which photos have been scanned by which OCR engine configuration.
 *
 * A row is written even when no text was found, so an empty photo is not
 * retried forever.  The engine key includes the engine version, language and
 * preprocessing revision (see Spit.MediaAnalysis.ScanKey), so changing any of
 * them makes the photo unscanned again.
 */
public class OcrScanTable : KeyedPhotoLedgerTable {
    private static OcrScanTable? instance = null;

    private OcrScanTable() {
        base("OcrScanTable", "engine_key", "scanned_at",
            "OcrScanScannedAtIndex", "scanned_at");
    }

    public static OcrScanTable get_instance() {
        if (instance == null)
            instance = new OcrScanTable();

        return instance;
    }

    public bool is_scanned(PhotoID photo_id, string engine_key) {
        return is_keyed(photo_id.id, engine_key);
    }

    public void mark_scanned(PhotoID photo_id, string engine_key) throws DatabaseError {
        mark_keyed(photo_id.id, engine_key, "OcrScanTable.mark_scanned");
    }

    public void copy_for_photo(PhotoID source_id, PhotoID destination_id)
        throws DatabaseError {
        Sqlite.Statement select;
        int res = db.prepare_v2("SELECT engine_key, scanned_at FROM OcrScanTable "
            + "WHERE photo_id=?", -1, out select);
        assert(res == Sqlite.OK);
        res = select.bind_int64(1, source_id.id);
        assert(res == Sqlite.OK);

        Gee.ArrayList<OcrScanRow> rows = new Gee.ArrayList<OcrScanRow>();
        while ((res = select.step()) == Sqlite.ROW) {
            OcrScanRow row = new OcrScanRow();
            row.engine_key = select.column_text(0) ?? "";
            row.scanned_at = (time_t) select.column_int64(1);
            rows.add(row);
        }

        foreach (OcrScanRow row in rows) {
            Sqlite.Statement stmt;
            res = db.prepare_v2("INSERT OR REPLACE INTO OcrScanTable "
                + "(photo_id, engine_key, scanned_at) VALUES (?, ?, ?)", -1, out stmt);
            assert(res == Sqlite.OK);
            res = stmt.bind_int64(1, destination_id.id);
            assert(res == Sqlite.OK);
            res = stmt.bind_text(2, row.engine_key);
            assert(res == Sqlite.OK);
            res = stmt.bind_int64(3, (int64) row.scanned_at);
            assert(res == Sqlite.OK);
            res = stmt.step();
            if (res != Sqlite.DONE)
                throw_error("OcrScanTable.copy_for_photo", res);
        }
    }

    /**
     * Returns the engine key with the most recent successful scan, or null when
     * no photo has been scanned yet.
     */
    public string? get_latest_engine_key() {
        return get_latest_key();
    }

    public void remove_for_photo(PhotoID photo_id) throws DatabaseError {
        base.remove_for_photo(photo_id.id);
    }

    public new void remove_all() throws DatabaseError {
        base.remove_all();
    }
    
    /**
     * Removes the scan ledger for one exact engine key without touching other
     * engines' rows.
     */
    public void remove_for_engine(string engine_key) throws DatabaseError {
        remove_for_key(engine_key, "OcrScanTable.remove_for_engine");
    }

    public int count(string? engine_key = null) {
        if (engine_key == null)
            return count_rows();

        Sqlite.Statement stmt;
        int res = db.prepare_v2("SELECT COUNT(*) FROM OcrScanTable WHERE engine_key=?",
            -1, out stmt);
        assert(res == Sqlite.OK);
        res = stmt.bind_text(1, engine_key);
        assert(res == Sqlite.OK);

        return (stmt.step() == Sqlite.ROW) ? stmt.column_int(0) : 0;
    }
}
