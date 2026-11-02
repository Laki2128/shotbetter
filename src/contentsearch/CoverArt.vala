/* Copyright 2026
 *
 * This software is licensed under the GNU Lesser General Public License
 * (version 2.1 or later).  See the COPYING file in this distribution.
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
        ctx.set_source_rgba(0.0, 0.0, 0.0, 0.0);
        ctx.set_operator(Cairo.Operator.SOURCE);
        ctx.paint();
        ctx.set_operator(Cairo.Operator.OVER);
        
        if (pixbuf == null)
            return false;
        
        Gdk.Rectangle allocation;
        get_allocation(out allocation);
        Dimensions dimensions = Dimensions(allocation.width, allocation.height);
        Gdk.Point origin = Gdk.Point();
        context_rounded_corners(ctx, dimensions, origin, radius);
        ctx.clip();
        Gdk.cairo_set_source_pixbuf(ctx, pixbuf, 0, 0);
        ctx.paint();
        
        return false;
    }
}

}
