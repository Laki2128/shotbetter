/* Copyright 2026
 *
 * This software is licensed under the GNU Lesser General Public License
 * (version 2.1 or later).  See the COPYING file in this distribution.
 */

namespace People {

/**
 * One circular person tile in the People overview.
 */
public class PersonItem : CheckerboardItem {
    private static int CROPPED_SCALE {
        get {
            return ThumbnailCache.Size.MEDIUM.get_scale()
                + ((ThumbnailCache.Size.BIG.get_scale()
                    - ThumbnailCache.Size.MEDIUM.get_scale()) / 2);
        }
    }
    
    public PersonRow person;
    private PersonSource person_source;
    private bool hidden = false;
    
    public PersonItem(PersonRow person, FaceDetectionRow? cover_face) {
        base (new PersonSource(person.id, cover_face),
            Dimensions(CROPPED_SCALE, CROPPED_SCALE), format_title(person,
            person.hidden), true, Pango.Alignment.CENTER);
        
        this.person = person;
        person_source = (PersonSource) get_source();
        hidden = person.hidden;
        
        clear_image(Dimensions(CROPPED_SCALE, CROPPED_SCALE));
    }
    
    private static string format_title(PersonRow person, bool hidden) {
        string name = is_string_empty(person.name) ? _("Add Name") : person.name;
        string count_text = ngettext("%d Photo", "%d Photos", person.photo_count).printf(
            person.photo_count);
        string color = dimmed_color();
        
        StringBuilder builder = new StringBuilder();
        if (hidden) {
            builder.append_printf("<span foreground=\"%s\"><b>%s</b></span>", color,
                guarded_markup_escape_text(name));
        } else {
            builder.append_printf("<b>%s</b>", guarded_markup_escape_text(name));
        }
        builder.append_printf("\n<span foreground=\"%s\" size=\"small\">%s</span>",
            color, guarded_markup_escape_text(count_text));
        
        return builder.str;
    }
    
    private static string dimmed_color() {
        Gdk.Color color = AppWindow.get_instance().get_style().text[
            Gtk.StateType.INSENSITIVE];
        
        return "#%02x%02x%02x".printf(color.red >> 8, color.green >> 8,
            color.blue >> 8);
    }
    
    /**
     * True when the refreshed row and cover would paint exactly the same tile.
     * The overview uses this to leave untouched items in place instead of
     * clearing and rebuilding the whole view.
     */
    public bool matches(PersonRow refreshed, FaceDetectionRow? cover) {
        if (refreshed.name != person.name || refreshed.hidden != person.hidden
            || refreshed.photo_count != person.photo_count) {
            return false;
        }

        int64 current_cover = (person_source.face != null) ? person_source.face.id : -1;
        int64 refreshed_cover = (cover != null) ? cover.id : -1;

        return current_cover == refreshed_cover;
    }

    public void set_hidden(bool hidden) {
        if (this.hidden == hidden)
            return;
        
        this.hidden = hidden;
        set_title(format_title(person, hidden), true, Pango.Alignment.CENTER);
        notify_view_altered();
    }
    
    public override void exposed() {
        if (is_exposed())
            return;
        
        try {
            Gdk.Pixbuf? thumbnail = person_source.get_thumbnail(CROPPED_SCALE);
            if (thumbnail != null) {
                Gdk.Pixbuf? scaled = (thumbnail.width == CROPPED_SCALE
                    && thumbnail.height == CROPPED_SCALE) ? thumbnail
                    : thumbnail.scale_simple(CROPPED_SCALE, CROPPED_SCALE,
                        Gdk.InterpType.BILINEAR);
                if (scaled != null)
                    set_image(scaled);
            }
        } catch (Error err) {
            warning("Unable to load person thumbnail: %s", err.message);
            clear_image(Dimensions(CROPPED_SCALE, CROPPED_SCALE));
        }
        
        base.exposed();
    }
    
    public override void unexposed() {
        if (!is_exposed())
            return;
        
        clear_image(Dimensions(CROPPED_SCALE, CROPPED_SCALE));
        
        base.unexposed();
    }
    
    protected override void paint_image(Cairo.Context ctx, Gdk.Pixbuf pixbuf,
        Gdk.Point origin) {
        double width = pixbuf.get_width();
        double height = pixbuf.get_height();
        double radius = ((width < height) ? width : height) / 2.0;
        double center_x = origin.x + (width / 2.0);
        double center_y = origin.y + (height / 2.0);
        
        ctx.save();
        ctx.new_path();
        ctx.arc(center_x, center_y, radius, 0.0, 2.0 * Math.PI);
        ctx.close_path();
        ctx.clip();
        
        Gdk.cairo_set_source_pixbuf(ctx, pixbuf, origin.x, origin.y);
        ctx.paint_with_alpha(hidden ? 0.45 : 1.0);
        ctx.restore();
    }
    
    protected override void paint_border(Cairo.Context ctx, Dimensions object_dimensions,
        Gdk.Point object_origin, int border_width) {
        double radius = ((object_dimensions.width > object_dimensions.height)
            ? object_dimensions.width : object_dimensions.height) / 2.0;
        double center_x = object_origin.x + (object_dimensions.width / 2.0);
        double center_y = object_origin.y + (object_dimensions.height / 2.0);
        
        ctx.new_path();
        ctx.arc(center_x, center_y, radius + (border_width / 2.0), 0.0,
            2.0 * Math.PI);
        ctx.set_line_width(border_width);
        ctx.stroke();
    }
}

}
