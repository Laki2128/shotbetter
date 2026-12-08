/* Copyright 2026
 *
 * Pure-logic tests for screenshot recognition.  No GTK or database.
 *
 * This software is licensed under the GNU Lesser General Public License
 * (version 2.1 or later).  See the COPYING file in this distribution.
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
