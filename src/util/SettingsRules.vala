/* SPDX-License-Identifier: GPL-3.0-or-later
 *
 * Pure helpers for reading stored settings values.
 */

public class SettingsRules : Object {
    // A stored value is authoritative even when it is zero; fall back to the
    // default only when no value was stored at all.
    public static int resolve_int(bool present, int stored, int fallback) {
        return present ? stored : fallback;
    }

    public static double resolve_double(bool present, double stored, double fallback) {
        return present ? stored : fallback;
    }
}
