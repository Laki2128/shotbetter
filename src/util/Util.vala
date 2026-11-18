/* Copyright 2011 Yorba Foundation
 *
 * This software is licensed under the GNU Lesser General Public License
 * (version 2.1 or later).  See the COPYING file in this distribution. 
 */

namespace Util {
    // Use these file attributes when loading file information for a complete FileInfo objects
    public const string FILE_ATTRIBUTES = "standard::*,time::*,id::file,id::filesystem,etag::value";

    public void init() throws Error {
    }
    
    public void terminate() {
    }
}

// libgee 0.6 stores boxed value types by pointer and compares keys with
// pointer equality unless explicit hash and equality functions are supplied.
// Gee.HashMap<int64?, ...> and Gee.HashSet<int64?> therefore fail every
// lookup when constructed with the defaults.  Pass both functions wherever an
// int64 value is used as a key or set member.
public class Int64Keys {
#if GEE_0_8
    // libgee 0.8 supplies typed hash/equality delegates; the value is already
    // unboxed by the time these are called.
    public static uint hash(int64? key) {
        return (uint) (key ?? 0);
    }

    public static bool equal(int64? a, int64? b) {
        return (a ?? 0) == (b ?? 0);
    }
#else
    public static uint hash(void *key) {
        return (uint) (*(int64*) key);
    }

    public static bool equal(void *a, void *b) {
        return *(int64*) a == *(int64*) b;
    }
#endif
}
