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

/*
 * Pure-logic tests for people key-face crop geometry.  No GTK or database.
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

private void check_close(double actual, double expected, double epsilon,
    string what) {
    check(Math.fabs(actual - expected) <= epsilon,
        "%s (expected %f, got %f)".printf(what, expected, actual));
}

private void check_int(int actual, int expected, string what) {
    check(actual == expected, "%s (expected %d, got %d)".printf(what, expected,
        actual));
}

private void test_plan_crop() {
    People.CropPlan plan = People.PersonCropGeometry.plan_crop(0.4, 0.4, 0.1, 0.1,
        4000, 3000);
    check(plan.valid, "crop plan: centered face is valid");
    check_close(plan.crop_x, 0.365, 0.0001, "crop plan: centered crop x");
    check_close(plan.crop_y, 1010.0 / 3000.0, 0.0001, "crop plan: centered crop y");
    check_close(plan.crop_w, 0.17, 0.0001, "crop plan: centered crop width");
    check_close(plan.crop_h, 680.0 / 3000.0, 0.0001, "crop plan: centered crop height");
    check_int(plan.decode_long_edge, 2118,
        "crop plan: centered face requests enough decode pixels");

    People.CropPlan top_left = People.PersonCropGeometry.plan_crop(0.0, 0.0, 0.1, 0.1,
        1000, 1000);
    check_close(top_left.crop_x, 0.0, 0.0001, "crop plan: padding clamps at left edge");
    check_close(top_left.crop_y, 0.0, 0.0001, "crop plan: padding clamps at top edge");
    check_close(top_left.crop_w, 0.17, 0.0001, "crop plan: clamped crop keeps square size");
    check_int(top_left.decode_long_edge, 1000,
        "crop plan: clamped face never upscales past its source resolution");

    People.CropPlan bottom_right = People.PersonCropGeometry.plan_crop(0.9, 0.9, 0.1,
        0.1, 1000, 1000);
    check_close(bottom_right.crop_x, 0.83, 0.0001,
        "crop plan: padding clamps at right edge");
    check_close(bottom_right.crop_y, 0.83, 0.0001,
        "crop plan: padding clamps at bottom edge");

    People.CropPlan rotated_crop = People.PersonCropGeometry.plan_crop(0.7, 0.7, 0.2,
        0.2, 800, 600);
    check_close(rotated_crop.crop_x, 504.0 / 800.0, 0.0001,
        "crop plan: rotated/cropped face keeps centred x");
    check_close(rotated_crop.crop_y, 328.0 / 600.0, 0.0001,
        "crop plan: rotated/cropped face clamps y at bottom");

    People.CropPlan portrait = People.PersonCropGeometry.plan_crop(0.6, 0.1, 0.1, 0.05,
        2000, 4000);
    check_close(portrait.crop_x, 0.565, 0.0001,
        "crop plan: portrait orientation x");
    check_close(portrait.crop_y, 0.0825, 0.0001,
        "crop plan: portrait orientation y");
    check_close(portrait.crop_w, 0.17, 0.0001,
        "crop plan: portrait orientation width");
    check_int(portrait.decode_long_edge, 4000,
        "crop plan: portrait face never upscales past its source resolution");
}

private void test_decode_scale_limits() {
    People.CropPlan tiny = People.PersonCropGeometry.plan_crop(0.5, 0.5, 0.01, 0.01,
        8000, 6000);
    check_int(tiny.decode_long_edge, 4096,
        "decode scale: tiny face is capped at MAX_DECODE_EDGE");

    People.CropPlan medium = People.PersonCropGeometry.plan_crop(0.5, 0.5, 0.01, 0.01,
        4000, 3000);
    check_int(medium.decode_long_edge, 4000,
        "decode scale: source resolution limits decode before the 4096 cap");

    People.CropPlan small_source = People.PersonCropGeometry.plan_crop(0.1, 0.1, 0.2,
        0.2, 300, 200);
    check_int(small_source.decode_long_edge, 300,
        "decode scale: small source is never upscaled past its own resolution");

    People.CropPlan invalid = People.PersonCropGeometry.plan_crop(0.0, 0.0, 0.0, 0.0,
        1000, 1000);
    check(!invalid.valid, "decode scale: zero-size face is rejected");

    People.CropPlan invalid_dims = People.PersonCropGeometry.plan_crop(0.1, 0.1, 0.2,
        0.2, 0, 1000);
    check(!invalid_dims.valid, "decode scale: zero dimensions are rejected");
}

private void test_crop_rect_mapping() {
    People.CropPlan plan = People.PersonCropGeometry.plan_crop(0.4, 0.4, 0.1, 0.1,
        4000, 3000);
    int x;
    int y;
    int size;
    People.PersonCropGeometry.crop_rect_for_dimensions(plan, 2000, 1500,
        out x, out y, out size);
    check_int(x, 730, "crop rect: normalized x maps to scaled pixbuf");
    check_int(y, 505, "crop rect: normalized y maps to scaled pixbuf");
    check_int(size, 340, "crop rect: square side maps to scaled pixbuf");

    People.PersonCropGeometry.crop_rect_for_dimensions(plan, 400, 300,
        out x, out y, out size);
    check(size >= 1 && size <= 300, "crop rect: approximate decode size stays in bounds");
    check(x >= 0 && x + size <= 400, "crop rect: x stays inside pixbuf");
    check(y >= 0 && y + size <= 300, "crop rect: y stays inside pixbuf");

    People.CropPlan invalid = People.CropPlan();
    People.PersonCropGeometry.crop_rect_for_dimensions(invalid, 400, 300,
        out x, out y, out size);
    check_int(size, 0, "crop rect: invalid plan yields no crop");
}

private int main(string[] args) {
    test_plan_crop();
    test_decode_scale_limits();
    test_crop_rect_mapping();

    stdout.printf("\n%d checks, %d failures\n", checks, failures);
    return failures == 0 ? 0 : 1;
}
