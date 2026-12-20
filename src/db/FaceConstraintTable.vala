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
 * How two faces are related.  These are user corrections or facts learned
 * from user actions; automatic clustering must respect them.
 */
public enum FaceConstraintKind {
    SAME_PERSON = 0,
    NOT_SAME_PERSON = 1
}

public class FaceConstraintRow : Object {
    public int64 id = 0;
    public int64 face_a = 0;
    public int64 face_b = 0;
    public FaceConstraintKind kind = FaceConstraintKind.SAME_PERSON;
}

/**
 * Pairwise face constraints.
 *
 * "Not this person" is stored as NOT_SAME_PERSON pairs between the removed
 * face and the person's faces.  Pair constraints are used instead of a
 * (face_id, person_id) exclusion table because PersonTable rows can be deleted
 * while the fact "these faces are not the same person" must be kept.
 */
public class FaceConstraintTable : DatabaseTable {
    private static FaceConstraintTable? instance = null;
    
    private FaceConstraintTable() {
        set_table_name("FaceConstraintTable");
        
        Sqlite.Statement stmt;
        int res = db.prepare_v2("CREATE TABLE IF NOT EXISTS FaceConstraintTable ("
            + "id INTEGER PRIMARY KEY, "
            + "face_a INTEGER NOT NULL, "
            + "face_b INTEGER NOT NULL, "
            + "kind INTEGER NOT NULL, "
            + "UNIQUE (face_a, face_b, kind)"
            + ")", -1, out stmt);
        assert(res == Sqlite.OK);
        if (stmt.step() != Sqlite.DONE)
            fatal("create FaceConstraintTable", res);
        
        res = db.prepare_v2("CREATE INDEX IF NOT EXISTS FaceConstraintAIndex "
            + "ON FaceConstraintTable (face_a)", -1, out stmt);
        assert(res == Sqlite.OK);
        if (stmt.step() != Sqlite.DONE)
            fatal("create FaceConstraintAIndex", res);
        
        res = db.prepare_v2("CREATE INDEX IF NOT EXISTS FaceConstraintBIndex "
            + "ON FaceConstraintTable (face_b)", -1, out stmt);
        assert(res == Sqlite.OK);
        if (stmt.step() != Sqlite.DONE)
            fatal("create FaceConstraintBIndex", res);
    }
    
    public static FaceConstraintTable get_instance() {
        if (instance == null)
            instance = new FaceConstraintTable();
        
        return instance;
    }
    
    private static int64 low(int64 a, int64 b) {
        return (a < b) ? a : b;
    }
    
    private static int64 high(int64 a, int64 b) {
        return (a > b) ? a : b;
    }
    
    /**
     * Adds a constraint.  Pairs are stored in a canonical order so the same
     * fact cannot be recorded twice.
     */
    public bool add(int64 a, int64 b, FaceConstraintKind kind) throws DatabaseError {
        if (a == b)
            return false;
        
        Sqlite.Statement stmt;
        int res = db.prepare_v2("INSERT OR IGNORE INTO FaceConstraintTable "
            + "(face_a, face_b, kind) VALUES (?, ?, ?)", -1, out stmt);
        assert(res == Sqlite.OK);
        res = stmt.bind_int64(1, low(a, b));
        assert(res == Sqlite.OK);
        res = stmt.bind_int64(2, high(a, b));
        assert(res == Sqlite.OK);
        res = stmt.bind_int(3, kind);
        assert(res == Sqlite.OK);
        res = stmt.step();
        if (res != Sqlite.DONE)
            throw_error("FaceConstraintTable.add", res);
        
        return db.changes() > 0;
    }
    
    public void remove(int64 a, int64 b, FaceConstraintKind kind) throws DatabaseError {
        Sqlite.Statement stmt;
        int res = db.prepare_v2("DELETE FROM FaceConstraintTable "
            + "WHERE face_a=? AND face_b=? AND kind=?", -1, out stmt);
        assert(res == Sqlite.OK);
        res = stmt.bind_int64(1, low(a, b));
        assert(res == Sqlite.OK);
        res = stmt.bind_int64(2, high(a, b));
        assert(res == Sqlite.OK);
        res = stmt.bind_int(3, kind);
        assert(res == Sqlite.OK);
        res = stmt.step();
        if (res != Sqlite.DONE)
            throw_error("FaceConstraintTable.remove", res);
    }
    
    public bool has(int64 a, int64 b, FaceConstraintKind kind) {
        if (a == b)
            return false;
        
        Sqlite.Statement stmt;
        int res = db.prepare_v2("SELECT 1 FROM FaceConstraintTable "
            + "WHERE face_a=? AND face_b=? AND kind=?", -1, out stmt);
        assert(res == Sqlite.OK);
        res = stmt.bind_int64(1, low(a, b));
        assert(res == Sqlite.OK);
        res = stmt.bind_int64(2, high(a, b));
        assert(res == Sqlite.OK);
        res = stmt.bind_int(3, kind);
        assert(res == Sqlite.OK);
        
        return stmt.step() == Sqlite.ROW;
    }
    
    public void remove_for_face(int64 face_id) throws DatabaseError {
        Sqlite.Statement stmt;
        int res = db.prepare_v2("DELETE FROM FaceConstraintTable "
            + "WHERE face_a=? OR face_b=?", -1, out stmt);
        assert(res == Sqlite.OK);
        res = stmt.bind_int64(1, face_id);
        assert(res == Sqlite.OK);
        res = stmt.bind_int64(2, face_id);
        assert(res == Sqlite.OK);
        res = stmt.step();
        if (res != Sqlite.DONE)
            throw_error("FaceConstraintTable.remove_for_face", res);
    }
    
    public Gee.ArrayList<FaceConstraintRow> get_all() {
        Gee.ArrayList<FaceConstraintRow> rows = new Gee.ArrayList<FaceConstraintRow>();
        
        Sqlite.Statement stmt;
        int res = db.prepare_v2("SELECT id, face_a, face_b, kind "
            + "FROM FaceConstraintTable", -1, out stmt);
        assert(res == Sqlite.OK);
        
        while ((res = stmt.step()) == Sqlite.ROW) {
            FaceConstraintRow row = new FaceConstraintRow();
            row.id = stmt.column_int64(0);
            row.face_a = stmt.column_int64(1);
            row.face_b = stmt.column_int64(2);
            row.kind = (FaceConstraintKind) stmt.column_int(3);
            rows.add(row);
        }
        
        return rows;
    }
    
    public void remove_all() throws DatabaseError {
        int res = db.exec("DELETE FROM FaceConstraintTable");
        if (res != Sqlite.OK)
            throw_error("FaceConstraintTable.remove_all", res);
    }
}
