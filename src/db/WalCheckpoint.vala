/* SPDX-License-Identifier: GPL-3.0-or-later
 *
 * SQLite WAL checkpoint helper.  PRAGMA wal_checkpoint returns a result row
 * whose first column is the busy flag; a successful exec is not enough to
 * prove the WAL was folded into the main database file.
 */

public class WalCheckpoint : Object {
    public static bool checkpoint(Sqlite.Database? db, out int busy, out int log_frames,
        out int checkpointed_frames) {
        busy = -1;
        log_frames = -1;
        checkpointed_frames = -1;

        if (db == null)
            return false;

        Sqlite.Statement stmt;
        int res = db.prepare_v2("PRAGMA wal_checkpoint(TRUNCATE)", -1, out stmt);
        if (res != Sqlite.OK)
            return false;

        res = stmt.step();
        if (res != Sqlite.ROW)
            return false;

        busy = stmt.column_int(0);
        log_frames = stmt.column_int(1);
        checkpointed_frames = stmt.column_int(2);

        return busy == 0;
    }
}
