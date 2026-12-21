/* SPDX-License-Identifier: GPL-3.0-or-later
 * Copyright 2011 Yorba Foundation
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

/**
 * Shared coordinate validation for GPS metadata and map views.
 */
// Validates and computes the element count of a serialized buffer before it
// is copied into a typed array.
public class SerializedArraySize : Object {
    public static bool get_count(int byte_size, size_t element_size, out int count) {
        count = 0;
        if (byte_size <= 0 || element_size == 0)
            return false;
        if (((size_t) byte_size % element_size) != 0)
            return false;

        size_t elements = (size_t) byte_size / element_size;
        if (elements == 0 || elements > (size_t) int.MAX)
            return false;

        count = (int) elements;
        return true;
    }
}

public class GeoCoords : Object {
    public const double MAX_MERCATOR_LATITUDE = 85.05112878;

    public static bool normalize(double latitude, double longitude, out double normalized_lat,
        out double normalized_lon) {
        normalized_lat = latitude;
        normalized_lon = longitude;

        if (latitude.is_nan() || longitude.is_nan()
            || latitude.is_infinity() != 0 || longitude.is_infinity() != 0)
            return false;

        if (latitude < -90.0 || latitude > 90.0 || longitude < -180.0 || longitude > 180.0)
            return false;

        if (latitude == 0.0 && longitude == 0.0)
            return false;

        return true;
    }

    public static double clamp_mercator_latitude(double latitude) {
        return double.max(-MAX_MERCATOR_LATITUDE, double.min(MAX_MERCATOR_LATITUDE, latitude));
    }
}

/**
 * Pure SQL fragment builders for blocked folders.  Kept in Util so the
 * escaping and path-boundary rules can be unit tested without GTK or the
 * configuration store.
 */
public class BlockedFolderPaths : Object {
    private static string sql_quote_literal(string value) {
        return "'" + value.replace("'", "''") + "'";
    }

    private static string sql_escape_like(string value) {
        return value.replace("\\", "\\\\").replace("%", "\\%").replace("_", "\\_");
    }

    private static string normalize_folder(string folder) {
        string path = folder.strip();
        while (path.length > 1 && path.has_suffix("/"))
            path = path.substring(0, path.length - 1);
        return path;
    }

    /**
     * Fragment appended with AND to exclude blocked-folder photos from a query.
     */
    public static string sql_condition(string filename_expression,
        Gee.List<string> folders) {
        StringBuilder condition = new StringBuilder();
        foreach (string folder in folders) {
            string path = normalize_folder(folder);
            if (path == "")
                continue;

            string quoted_path = sql_quote_literal(path);
            string pattern = sql_quote_literal(sql_escape_like(path) + "/%");
            condition.append_printf(" AND COALESCE(%s, '') != %s",
                filename_expression, quoted_path);
            condition.append_printf(" AND COALESCE(%s, '') NOT LIKE %s ESCAPE '\\'",
                filename_expression, pattern);
        }

        return condition.str;
    }

    /**
     * Parenthesised predicate matching photos inside any blocked folder, for
     * queries that need the blocked rows themselves.
     */
    public static string sql_blocked_condition(string filename_expression,
        Gee.List<string> folders) {
        StringBuilder condition = new StringBuilder();
        foreach (string folder in folders) {
            string path = normalize_folder(folder);
            if (path == "")
                continue;

            string quoted_path = sql_quote_literal(path);
            string pattern = sql_quote_literal(sql_escape_like(path) + "/%");
            if (condition.len > 0)
                condition.append(" OR ");
            condition.append_printf(
                "(COALESCE(%s, '') = %s OR COALESCE(%s, '') LIKE %s ESCAPE '\\')",
                filename_expression, quoted_path, filename_expression, pattern);
        }

        if (condition.len == 0)
            return "";

        return "(" + condition.str + ")";
    }
}
