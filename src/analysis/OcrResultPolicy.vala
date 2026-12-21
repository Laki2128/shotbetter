/* SPDX-License-Identifier: GPL-3.0-or-later
 *
 * Pure OCR result/ledger policy.  A failed or unsupported analysis must not
 * replace existing OCR rows or be recorded as a successful empty scan.
 */

public class OcrResultPolicy : Object {
    public static bool should_store_result(bool cancelled, bool failed, bool supported) {
        return !cancelled && !failed && supported;
    }
}
