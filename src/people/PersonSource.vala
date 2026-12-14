/* Copyright 2026
 *
 * This software is licensed under the GNU Lesser General Public License
 * (version 2.1 or later).  See the COPYING file in this distribution.
 */

namespace People {

/**
 * A ThumbnailSource for one person's key face.
 *
 * The square crop is produced from the cover face box and stored through the
 * normal ThumbnailCache, keyed by the person and face IDs.  PersonItem clips it
 * to a circle at paint time.
 */
public class PersonSource : ThumbnailSource {
    public const string TYPENAME = "person";
    private const int PREVIEW_LONG_EDGE = 720;
    private const double FACE_PADDING = 0.35;
    
    public int64 person_id { get; private set; }
    public FaceDetectionRow? face { get; private set; }
    
    public PersonSource(int64 person_id, FaceDetectionRow? face) {
        base (person_id);
        
        this.person_id = person_id;
        this.face = face;
    }
    
    public override string get_typename() {
        return TYPENAME;
    }
    
    public override string get_name() {
        PersonRow? person = PersonTable.get_instance().get_person(person_id);
        string? name = (person != null) ? person.name : null;
        
        return is_string_empty(name) ? _("Person") : name;
    }
    
    public override string to_string() {
        return get_source_id();
    }
    
    public override int64 get_instance_id() {
        return person_id;
    }
    
    public override string get_source_id() {
        int64 face_id = (face != null) ? face.id : -1;
        
        return "person-%s-face-%s".printf(person_id.to_string(),
            face_id.to_string());
    }
    
    public override Gdk.Pixbuf? get_thumbnail(int scale) throws Error {
        try {
            return ThumbnailCache.fetch(this, scale);
        } catch (Error err) {
            return create_thumbnail(scale);
        }
    }
    
    public override Gdk.Pixbuf? create_thumbnail(int scale) throws Error {
        ThumbnailCache.Size requested = ThumbnailCache.Size.get_best_size(scale);
        Gdk.Pixbuf? big = build_crop(ThumbnailCache.Size.BIG.get_scale());
        if (big == null)
            return create_placeholder(scale);
        
        Gdk.Pixbuf medium = scale_square(big, ThumbnailCache.Size.MEDIUM.get_scale());
        Thumbnails thumbnails = new Thumbnails();
        thumbnails.set(ThumbnailCache.Size.BIG, big);
        thumbnails.set(ThumbnailCache.Size.MEDIUM, medium);
        
        try {
            ThumbnailCache.import_thumbnails(this, thumbnails);
        } catch (Error err) {
            warning("Unable to cache person thumbnail: %s", err.message);
        }
        
        return (requested == ThumbnailCache.Size.BIG) ? big : medium;
    }
    
    public override PhotoFileFormat get_preferred_thumbnail_format() {
        return PhotoFileFormat.JFIF;
    }
    
    private Gdk.Pixbuf? build_crop(int scale) {
        if (face == null)
            return null;
        
        LibraryPhoto? photo = LibraryPhoto.global.fetch(PhotoID(face.photo_id));
        if (photo == null)
            return null;
        
        Gdk.Pixbuf preview;
        try {
            preview = photo.get_preview_pixbuf(Scaling.for_best_fit(PREVIEW_LONG_EDGE, true));
        } catch (Error err) {
            return null;
        }
        
        if (preview.width <= 0 || preview.height <= 0)
            return null;
        
        // Stored face boxes are in EXIF-corrected master space.  Map them
        // through the photo's current rotation and crop before projecting onto
        // the already-transformed preview pixbuf.
        Dimensions master = photo.get_master_dimensions();
        Dimensions displayed = photo.get_dimensions();
        if (master.width <= 0 || master.height <= 0 || displayed.width <= 0
            || displayed.height <= 0)
            return null;
        int left = (int) Math.round(face.x * master.width);
        int top = (int) Math.round(face.y * master.height);
        int right = left + (int) Math.round(face.width * master.width) - 1;
        int bottom = top + (int) Math.round(face.height * master.height) - 1;
        Box display_box;
        if (!photo.master_to_display_box(new Box(left, top, right, bottom),
            out display_box))
            return null;

        double nx = (double) display_box.left / displayed.width;
        double ny = (double) display_box.top / displayed.height;
        double nw = (double) (display_box.right - display_box.left) / displayed.width;
        double nh = (double) (display_box.bottom - display_box.top) / displayed.height;

        double box_x = nx * preview.width;
        double box_y = ny * preview.height;
        double box_w = nw * preview.width;
        double box_h = nh * preview.height;
        double center_x = box_x + (box_w / 2.0);
        double center_y = box_y + (box_h / 2.0);
        double side = ((box_w > box_h) ? box_w : box_h) * (1.0 + (FACE_PADDING * 2.0));
        
        if (side < 1.0)
            side = 1.0;
        int max_side = (preview.width < preview.height) ? preview.width : preview.height;
        if (side > max_side)
            side = max_side;
        
        int crop_x = (int) (center_x - (side / 2.0));
        int crop_y = (int) (center_y - (side / 2.0));
        int crop_size = (int) side;
        crop_x = crop_x.clamp(0, preview.width - crop_size);
        crop_y = crop_y.clamp(0, preview.height - crop_size);
        
        try {
            Gdk.Pixbuf square = new Gdk.Pixbuf.subpixbuf(preview, crop_x, crop_y,
                crop_size, crop_size);
            
            return scale_square(square, scale);
        } catch (Error err) {
            return null;
        }
    }
    
    private Gdk.Pixbuf scale_square(Gdk.Pixbuf pixbuf, int scale) {
        if (pixbuf.width == scale && pixbuf.height == scale)
            return pixbuf;
        
        Gdk.Pixbuf? scaled = pixbuf.scale_simple(scale, scale, Gdk.InterpType.BILINEAR);
        
        return (scaled != null) ? scaled : pixbuf;
    }
    
    private Gdk.Pixbuf create_placeholder(int scale) {
        Gdk.Pixbuf pixbuf = new Gdk.Pixbuf(Gdk.Colorspace.RGB, true, 8, scale, scale);
        pixbuf.fill(0x404040ff);
        
        try {
            Gdk.Pixbuf icon = Gtk.IconTheme.get_default().load_icon("avatar-default",
                (int) (scale * 0.6), 0);
            icon.composite(pixbuf, (scale - icon.width) / 2, (scale - icon.height) / 2,
                icon.width, icon.height, (scale - icon.width) / 2,
                (scale - icon.height) / 2, 1.0, 1.0, Gdk.InterpType.BILINEAR, 255);
        } catch (Error err) {
            // A plain circle is fine when the theme has no avatar icon.
        }
        
        return pixbuf;
    }
}

}
