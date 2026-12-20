/* SPDX-License-Identifier: GPL-3.0-or-later
 * Copyright 2026
 *
 * Pure-logic tests for screenshot recognition.  No GTK or database.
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

private int failures = 0;
private int checks = 0;

private void check(bool condition, string what) {
    checks++;
    if (condition)
        stdout.printf("ok   - %s\n", what);
    else {
        failures++;
        stderr.printf("FAIL - %s\n", what);
    }
}

private int main(string[] args) {
    check(Analysis.OcrNaming.is_screenshot("Screenshot 2026-12-01", "shot.png"),
        "screenshot: title is detected");
    check(Analysis.OcrNaming.is_screenshot("", "Screenshot_20261201.png"),
        "screenshot: file name is detected");
    check(Analysis.OcrNaming.is_screenshot("Screen Shot 2026-12-01", null),
        "screenshot: spaced form is detected");
    check(!Analysis.OcrNaming.is_screenshot("Holiday", "DSC_0001.jpg"),
        "screenshot: ordinary photo is not a screenshot");
    check(!Analysis.OcrNaming.is_screenshot(null, null),
        "screenshot: null values are safe");

    stdout.printf("\n%d checks, %d failures\n", checks, failures);
    return failures == 0 ? 0 : 1;
}
