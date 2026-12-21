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

// Transaction nesting for a single SQLite connection.  The outermost level
// uses BEGIN/COMMIT/ROLLBACK; inner levels use SAVEPOINTs so an inner rollback
// only discards the inner work.
public class TransactionManager : Object {
    private unowned Sqlite.Database db;
    public int depth { get; private set; default = 0; }

    public TransactionManager(Sqlite.Database db) {
        this.db = db;
    }

    public static string savepoint_name(int level) {
        return "shotbetter_sp_%d".printf(level);
    }

    public int begin() {
        int level = depth;
        string sql = (level == 0)
            ? "BEGIN TRANSACTION"
            : "SAVEPOINT %s".printf(savepoint_name(level));
        int res = db.exec(sql);
        if (res == Sqlite.OK)
            depth = level + 1;
        else
            depth = 0;

        return res;
    }

    public int commit() {
        if (depth <= 0)
            return Sqlite.MISUSE;

        if (depth > 1) {
            int level = depth - 1;
            int res = db.exec("RELEASE SAVEPOINT %s".printf(savepoint_name(level)));
            if (res == Sqlite.OK)
                depth = level;
            else
                depth = 0;

            return res;
        }

        int res = db.exec("COMMIT TRANSACTION");
        depth = 0;

        return res;
    }

    public int rollback() {
        if (depth <= 0)
            return Sqlite.MISUSE;

        if (depth > 1) {
            int level = depth - 1;
            string name = savepoint_name(level);
            int res = db.exec("ROLLBACK TO SAVEPOINT %s".printf(name));
            if (res == Sqlite.OK)
                res = db.exec("RELEASE SAVEPOINT %s".printf(name));
            if (res == Sqlite.OK)
                depth = level;
            else
                depth = 0;

            return res;
        }

        int res = db.exec("ROLLBACK TRANSACTION");
        depth = 0;

        return res;
    }
}
