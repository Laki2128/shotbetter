/* SPDX-License-Identifier: GPL-3.0-or-later
 *
 * Pure schema-upgrade gating decisions.
 */

public class SchemaUpgrade : Object {
    public const int LEGACY_OCR_REMOVAL_VERSION = 18;

    // The old built-in OCR tables were removed in version 18.  That
    // destructive step must never run again when upgrading a catalogue that
    // already uses the newer per-engine OCR tables (schema 18+).
    public static bool should_remove_legacy_ocr(int from_version) {
        return from_version < LEGACY_OCR_REMOVAL_VERSION;
    }
}
