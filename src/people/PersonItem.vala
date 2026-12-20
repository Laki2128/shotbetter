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
    private Cancellable? fetch_cancellable = null;
    private int fetch_generation = 0;
    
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
        string count_text = (person.photo_count == 0)
            ? _("No available photos")
            : ngettext("%d Photo", "%d Photos", person.photo_count).printf(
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

        if (current_cover != refreshed_cover)
            return false;

        return PersonSource.build_source_id(person.id, cover)
            == person_source.get_source_id();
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

        base.exposed();
        int generation = ++fetch_generation;
        if (fetch_cancellable != null) {
            fetch_cancellable.cancel();
            fetch_cancellable = null;
        }

        // Already-rendered tiles paint immediately.  Everything else is read,
        // decoded and scaled on a worker so scrolling never blocks the GTK loop.
        Gdk.Pixbuf? rendered = person_source.fetch_rendered(CROPPED_SCALE);
        if (rendered != null) {
            set_image(rendered);
            return;
        }

        set_image(PersonSource.create_placeholder_pixbuf(CROPPED_SCALE));
        if (person_source.face == null)
            return;

        Cancellable cancellable = new Cancellable();
        fetch_cancellable = cancellable;
        person_source.fetch_async(CROPPED_SCALE, (pixbuf, err) => {
            if (generation != fetch_generation || !is_exposed()
                || cancellable.is_cancelled())
                return;

            if (pixbuf != null && pixbuf.width == CROPPED_SCALE
                && pixbuf.height == CROPPED_SCALE)
                set_image(pixbuf);
            else if (pixbuf != null)
                set_scaled_image(pixbuf);
            else
                set_image(PersonSource.create_placeholder_pixbuf(CROPPED_SCALE));
        }, cancellable);
    }

    private void set_scaled_image(Gdk.Pixbuf thumbnail) {
        if (thumbnail.width == CROPPED_SCALE && thumbnail.height == CROPPED_SCALE) {
            set_image(thumbnail);
            return;
        }

        Gdk.Pixbuf? scaled = thumbnail.scale_simple(CROPPED_SCALE, CROPPED_SCALE,
            Gdk.InterpType.HYPER);
        if (scaled != null)
            set_image(scaled);
        else
            set_image(PersonSource.create_placeholder_pixbuf(CROPPED_SCALE));
    }
    
    public override void unexposed() {
        if (!is_exposed())
            return;

        fetch_generation++;
        if (fetch_cancellable != null) {
            fetch_cancellable.cancel();
            fetch_cancellable = null;
        }
        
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
