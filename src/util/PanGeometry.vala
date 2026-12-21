/* SPDX-License-Identifier: GPL-3.0-or-later
 *
 * Pure rectangle-intersection helper for reusing a cached zoom pixbuf while
 * panning.
 */

public class PanGeometry : Object {
    public static bool compute_copy_rects(int pre_x, int pre_y, int pre_width, int pre_height,
        int curr_x, int curr_y, int curr_width, int curr_height,
        out int src_x, out int src_y, out int dest_x, out int dest_y,
        out int width, out int height) {
        src_x = 0;
        src_y = 0;
        dest_x = 0;
        dest_y = 0;
        width = 0;
        height = 0;

        if (pre_width <= 0 || pre_height <= 0 || curr_width <= 0 || curr_height <= 0)
            return false;

        int left = int.max(pre_x, curr_x);
        int top = int.max(pre_y, curr_y);
        int right = int.min(pre_x + pre_width, curr_x + curr_width);
        int bottom = int.min(pre_y + pre_height, curr_y + curr_height);
        if (right <= left || bottom <= top)
            return false;

        src_x = left - pre_x;
        src_y = top - pre_y;
        dest_x = left - curr_x;
        dest_y = top - curr_y;
        width = right - left;
        height = bottom - top;

        return true;
    }
}
