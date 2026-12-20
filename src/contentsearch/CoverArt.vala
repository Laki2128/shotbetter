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

namespace ContentSearch {

public static Gdk.Pixbuf? load_square_cover(int64 photo_id, int size) {
    LibraryPhoto? photo = LibraryPhoto.global.fetch(PhotoID(photo_id));
    if (photo == null || size <= 0)
        return null;
    
    try {
        Scaling scaling = Scaling.to_fill_viewport(Dimensions(size, size));
        Gdk.Pixbuf preview = photo.get_preview_pixbuf(scaling);
        if (preview.width <= 0 || preview.height <= 0)
            return null;
        
        int crop_width = preview.width;
        int crop_height = preview.height;
        if (crop_width > crop_height)
            crop_width = crop_height;
        else
            crop_height = crop_width;
        
        int crop_x = (preview.width - crop_width) / 2;
        int crop_y = (preview.height - crop_height) / 2;
        Gdk.Pixbuf cropped = new Gdk.Pixbuf.subpixbuf(preview, crop_x, crop_y,
            crop_width, crop_height);
        
        return cropped.scale_simple(size, size, Gdk.InterpType.BILINEAR);
    } catch (Error err) {
        return null;
    }
}

/**
 * A small rounded-square cover.  It uses the same clipped rounded rectangle
 * helper as Albums and Events so category tiles feel native.
 */
public class RoundedCover : Gtk.DrawingArea {
    private Gdk.Pixbuf? pixbuf = null;
    private int cover_size;
    private double radius;
    
    public RoundedCover(int cover_size, double radius = 6.0) {
        this.cover_size = cover_size;
        this.radius = radius;
        set_size_request(cover_size, cover_size);
        set_app_paintable(true);
        expose_event.connect(on_expose);
    }
    
    public void set_photo(int64 photo_id) {
        pixbuf = load_square_cover(photo_id, cover_size);
        queue_draw();
    }
    
    public void clear_photo() {
        pixbuf = null;
        queue_draw();
    }
    
    private bool on_expose(Gdk.EventExpose event) {
        Gdk.Window? window = get_window();
        if (window == null)
            return false;
        
        Cairo.Context ctx = Gdk.cairo_create(window);
        
        Gdk.Rectangle allocation;
        get_allocation(out allocation);
        
        // Keep the cover square even if the containing tile is allocated wider
        // than requested, so the rounded corners always match the image.
        int side = int.min(allocation.width, allocation.height);
        if (side > cover_size)
            side = cover_size;
        if (side <= 0)
            return false;
        
        Gdk.Point origin = Gdk.Point();
        origin.x = (allocation.width - side) / 2;
        origin.y = (allocation.height - side) / 2;
        
        // Paint the widget background first.  The DrawingArea is
        // app-paintable, so an unpainted area shows as black.
        Gdk.cairo_set_source_color(ctx, get_style().bg[Gtk.StateType.NORMAL]);
        ctx.paint();
        
        if (pixbuf == null)
            return false;
        
        Dimensions dimensions = Dimensions(side, side);
        context_rounded_corners(ctx, dimensions, origin, radius);
        Gdk.cairo_set_source_pixbuf(ctx, pixbuf, origin.x, origin.y);
        ctx.paint();
        
        return false;
    }
}

}
