/* SPDX-License-Identifier: GPL-3.0-or-later
 *
 * Pure helpers for restoring a selection or cursor after a list update.
 */

public class SelectionRestore : Object {
    public static int index_of(string[] keys, string key) {
        for (int i = 0; i < keys.length; i++) {
            if (keys[i] == key)
                return i;
        }

        return -1;
    }

    public static bool contains(string[] keys, string key) {
        return index_of(keys, key) >= 0;
    }

    /**
     * Returns the selected keys that still exist, preserving selection order.
     */
    public static string[] retained(string[] selected, string[] available) {
        string[] result = new string[0];
        foreach (string key in selected) {
            if (contains(available, key))
                result += key;
        }

        return result;
    }

    /**
     * Nearest surviving index to a removed index.  Prefers the following
     * entry on ties, clamped to the available range.
     */
    public static int nearest_surviving_index(int old_index, bool[] survives) {
        if (old_index < 0 || old_index >= survives.length)
            return -1;

        if (survives[old_index])
            return old_index;

        for (int distance = 1; distance < survives.length; distance++) {
            int right = old_index + distance;
            if (right < survives.length && survives[right])
                return right;

            int left = old_index - distance;
            if (left >= 0 && survives[left])
                return left;
        }

        return -1;
    }

    /**
     * Closest row index after a rebuild when the old selected row vanished.
     */
    public static int nearest_index(int previous_index, int count) {
        if (count <= 0)
            return -1;

        if (previous_index < 0)
            return 0;

        return int.min(previous_index, count - 1);
    }
}
