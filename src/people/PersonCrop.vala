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

namespace People {

/**
 * Crop geometry for a person's key face.
 *
 * All inputs and outputs are pure numbers so this can be unit tested without
 * GTK or a library.  Face coordinates are normalized to the displayed image;
 * crop_x/crop_y/crop_w/crop_h are normalized to the same displayed dimensions.
 */
public struct CropPlan {
    public bool valid;
    public double crop_x;
    public double crop_y;
    public double crop_w;
    public double crop_h;
    public int decode_long_edge;
}

public class PersonCropGeometry : Object {
    public const double FACE_PADDING = 0.35;
    public const int TARGET_EDGE = 360;
    public const int MAX_DECODE_EDGE = 4096;

    /**
     * Computes a padded square crop around a normalized face box and the
     * longest decoded edge needed so that the crop has at least target_edge
     * pixels (never upscaling past the source's displayed resolution and never
     * exceeding max_decode_edge).
     */
    public static CropPlan plan_crop(double face_x, double face_y, double face_w,
        double face_h, int displayed_width, int displayed_height,
        int target_edge = TARGET_EDGE, int max_decode_edge = MAX_DECODE_EDGE) {
        CropPlan plan = CropPlan();
        plan.valid = false;

        if (displayed_width <= 0 || displayed_height <= 0
            || face_w <= 0.0 || face_h <= 0.0 || target_edge <= 0)
            return plan;

        double width = (double) displayed_width;
        double height = (double) displayed_height;
        double face_pixels = Math.fmax(face_w * width, face_h * height);
        double side = face_pixels * (1.0 + (FACE_PADDING * 2.0));
        if (side < 1.0)
            side = 1.0;

        double max_side = (double) int.min(displayed_width, displayed_height);
        if (side > max_side)
            side = max_side;

        double center_x = (face_x + (face_w / 2.0)) * width;
        double center_y = (face_y + (face_h / 2.0)) * height;
        double left = center_x - (side / 2.0);
        double top = center_y - (side / 2.0);
        double max_left = Math.fmax(0.0, width - side);
        double max_top = Math.fmax(0.0, height - side);
        if (left < 0.0)
            left = 0.0;
        else if (left > max_left)
            left = max_left;
        if (top < 0.0)
            top = 0.0;
        else if (top > max_top)
            top = max_top;

        plan.crop_x = left / width;
        plan.crop_y = top / height;
        plan.crop_w = side / width;
        plan.crop_h = side / height;

        int long_edge = int.max(displayed_width, displayed_height);
        double needed_value = ((double) target_edge * (double) long_edge) / side;
        int needed = (int) Math.ceil(needed_value);
        if (needed < 1)
            needed = 1;
        // Never upscale past the source's displayed resolution.
        if (needed > long_edge)
            needed = long_edge;
        if (max_decode_edge > 0 && needed > max_decode_edge)
            needed = max_decode_edge;
        plan.decode_long_edge = needed;
        plan.valid = true;

        return plan;
    }

    /**
     * Maps a plan's normalized crop onto the actual dimensions of a decoded
     * pixbuf.  Decoders may return an approximate scaled size, so clamp the
     * result to the pixbuf bounds.
     */
    public static void crop_rect_for_dimensions(CropPlan plan, int pixbuf_width,
        int pixbuf_height, out int crop_x, out int crop_y, out int crop_size) {
        crop_x = 0;
        crop_y = 0;
        crop_size = 0;

        if (!plan.valid || pixbuf_width <= 0 || pixbuf_height <= 0)
            return;

        double width = (double) pixbuf_width;
        double height = (double) pixbuf_height;
        double size_value = Math.fmax(plan.crop_w * width, plan.crop_h * height);
        int size = (int) Math.round(size_value);
        int max_size = int.min(pixbuf_width, pixbuf_height);
        if (size < 1)
            size = 1;
        if (size > max_size)
            size = max_size;

        int x = (int) Math.round(plan.crop_x * width);
        int y = (int) Math.round(plan.crop_y * height);
        if (x < 0)
            x = 0;
        if (y < 0)
            y = 0;
        if (x > pixbuf_width - size)
            x = pixbuf_width - size;
        if (y > pixbuf_height - size)
            y = pixbuf_height - size;

        crop_x = x;
        crop_y = y;
        crop_size = size;
    }
}

}
