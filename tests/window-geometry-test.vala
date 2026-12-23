/* SPDX-License-Identifier: GPL-3.0-or-later
 *
 * Pure-logic tests for keeping windows inside a monitor work area.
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
    int width, height;

    WindowGeometry.constrain_size(1024, 768, 1366, 744, 32, 48, out width, out height);
    check(width == 1024 && height == 696,
        "default height is reduced to fit a 768-pixel desktop");

    WindowGeometry.constrain_size(1024, 768, 800, 600, 32, 48, out width, out height);
    check(width == 768 && height == 552, "oversized width and height are both reduced");

    WindowGeometry.constrain_size(640, 480, 1366, 744, 32, 48, out width, out height);
    check(width == 640 && height == 480, "a window that already fits keeps its size");

    WindowGeometry.constrain_size(1024, 768, 320, 240, 32, 48, out width, out height);
    check(width == 288 && height == 192, "a small work area still leaves a usable window");

    WindowGeometry.constrain_size(1024, 768, 10, 10, 32, 48, out width, out height);
    check(width == 1 && height == 1, "a work area smaller than the frame still yields a valid size");

    int x, y;
    WindowGeometry.constrain_frame_position(100, 100, 800, 600, 0, 24, 1366, 744,
        out x, out y);
    check(x == 100 && y == 100, "a frame inside the work area is not moved");

    WindowGeometry.constrain_frame_position(100, -20, 800, 600, 0, 24, 1366, 744,
        out x, out y);
    check(x == 100 && y == 24, "a title bar above the work area is moved down");

    WindowGeometry.constrain_frame_position(700, 400, 800, 600, 0, 24, 1366, 744,
        out x, out y);
    check(x == 566 && y == 168, "a frame past the right and bottom edges is moved inside");

    WindowGeometry.constrain_frame_position(100, 100, 1024, 800, 0, 24, 800, 600,
        out x, out y);
    check(x == 0 && y == 24,
        "a frame larger than the work area aligns its title bar with the top-left");

    if (failures != 0) {
        stderr.printf("%d of %d checks failed\n", failures, checks);
        return 1;
    }

    stdout.printf("All %d checks passed\n", checks);

    return 0;
}
