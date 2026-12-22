/* SPDX-License-Identifier: GPL-3.0-or-later */

public class ZoomRenderTest : Object {
    private static int failures = 0;

    private static void check(bool condition, string message) {
        if (!condition) {
            stderr.printf("FAIL: %s\n", message);
            failures++;
        }
    }

    public static int main(string[] args) {
        check(ZoomRender.reduction_divisor(4000, 4096) == 1, "small images are not reduced");
        check(ZoomRender.reduction_divisor(4097, 4096) == 2, "just over the cap halves once");
        check(ZoomRender.reduction_divisor(8000, 4096) == 2, "8000 fits at half size");
        check(ZoomRender.reduction_divisor(9000, 4096) == 4, "9000 needs a quarter");

        // A full-height view of the middle half of a 4000x2000 source.
        ZoomRenderRect middle = ZoomRender.project(1000, 1000, 2000, 2000, 8000, 4000, 4000, 2000);
        check(middle.x == 500 && middle.y == 500, "middle view projects to the middle source pixels");
        check(middle.width == 1000 && middle.height == 1000, "middle view keeps its projected size");

        // Outward rounding guarantees coverage of a fractional view.
        ZoomRenderRect fractional = ZoomRender.project(1, 1, 3, 3, 10, 10, 4, 4);
        check(fractional.x == 0 && fractional.y == 0, "fractional left/top edges round outwards");
        check(fractional.width == 2 && fractional.height == 2, "fractional right/bottom edges round outwards");

        // Clamp at the far edge without producing an empty region.
        ZoomRenderRect edge = ZoomRender.project(9, 9, 1, 1, 10, 10, 4, 4);
        check(edge.x == 3 && edge.y == 3 && edge.width == 1 && edge.height == 1,
            "far-edge projection stays inside the source");
        ZoomRenderRect empty = ZoomRender.project(0, 0, 0, 0, 10, 10, 4, 4);
        check(empty.width == 1 && empty.height == 1, "empty views still yield a valid one-pixel rect");

        ZoomRenderRect whole = { 0, 0, 100, 80 };
        check(ZoomRender.source_covers(whole, 100, 80), "exact source coverage is accepted");
        check(!ZoomRender.source_covers(whole, 101, 80), "upscaling is not covered");
        check(!ZoomRender.source_covers(whole, 100, 81), "upscaling in height is not covered");

        return failures == 0 ? 0 : 1;
    }
}
