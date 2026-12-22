/* SPDX-License-Identifier: GPL-3.0-or-later
 *
 * Geometry for drawing a zoomed photo directly from a larger source image.
 */

public struct ZoomRenderRect {
    public int x;
    public int y;
    public int width;
    public int height;
}

public class ZoomRender : Object {
    // Choose the power-of-two reduction used for a capped zoom source.  JPEG
    // decoders can honour these sizes while decoding instead of allocating the
    // full image and scaling it afterwards.
    public static int reduction_divisor(int long_edge, int max_edge) {
        if (long_edge <= max_edge)
            return 1;

        int divisor = 2;
        while ((long_edge / divisor) > max_edge)
            divisor *= 2;

        return divisor;
    }

    // Project a rectangle in zoomed-content coordinates into source pixels.
    // Round outwards so the sampled region always covers the destination.
    public static ZoomRenderRect project(int view_x, int view_y, int view_width,
        int view_height, int zoomed_width, int zoomed_height, int source_width,
        int source_height) {
        ZoomRenderRect result = { 0, 0, 1, 1 };
        if (view_width <= 0 || view_height <= 0 || zoomed_width <= 0 || zoomed_height <= 0
            || source_width <= 0 || source_height <= 0)
            return result;

        double scale_x = (double) source_width / (double) zoomed_width;
        double scale_y = (double) source_height / (double) zoomed_height;

        int left = (int) Math.floor(view_x * scale_x);
        int top = (int) Math.floor(view_y * scale_y);
        int right = (int) Math.ceil((view_x + view_width) * scale_x);
        int bottom = (int) Math.ceil((view_y + view_height) * scale_y);

        result.x = left.clamp(0, source_width - 1);
        result.y = top.clamp(0, source_height - 1);
        result.width = (right - result.x).clamp(1, source_width - result.x);
        result.height = (bottom - result.y).clamp(1, source_height - result.y);

        return result;
    }

    public static bool source_covers(ZoomRenderRect source, int destination_width,
        int destination_height) {
        return source.width >= destination_width && source.height >= destination_height;
    }
}
