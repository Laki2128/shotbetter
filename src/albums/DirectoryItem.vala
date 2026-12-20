/* SPDX-License-Identifier: GPL-3.0-or-later
 * Copyright 2011 Yorba Foundation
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

public class Albums.DirectoryItem : CheckerboardItem {
    private static int CROPPED_SCALE {
        get {
            return ThumbnailCache.Size.MEDIUM.get_scale()
                + ((ThumbnailCache.Size.BIG.get_scale() - ThumbnailCache.Size.MEDIUM.get_scale()) / 2);
        }
    }

    public static Scaling squared_scaling = Scaling.to_fill_viewport(Dimensions(CROPPED_SCALE,
        CROPPED_SCALE));

    public Album album;

    public DirectoryItem(Album album) {
        base (album, Dimensions(CROPPED_SCALE, CROPPED_SCALE), get_formatted_title(album), true,
            Pango.Alignment.CENTER);

        this.album = album;

        clear_image(Dimensions(CROPPED_SCALE, CROPPED_SCALE));

        album.renamed.connect(on_album_renamed);
        album.contents_changed.connect(on_album_contents_changed);
    }

    ~DirectoryItem() {
        album.renamed.disconnect(on_album_renamed);
        album.contents_changed.disconnect(on_album_contents_changed);
    }

    private static string get_formatted_title(Album album) {
        int count = album.get_sources_count();
        string count_text = ngettext("%d Photo", "%d Photos", count).printf(count);

        return "<b>%s</b>\n%s".printf(guarded_markup_escape_text(album.get_name()),
            guarded_markup_escape_text(count_text));
    }

    private void update_title() {
        set_title(get_formatted_title(album), true, Pango.Alignment.CENTER);
    }

    private void on_album_renamed() {
        update_title();
    }

    private void on_album_contents_changed() {
        update_title();
        refresh_cover();
    }

    public void refresh_cover() {
        if (is_exposed())
            set_image(create_cover_pixbuf());
        else
            clear_image(Dimensions(CROPPED_SCALE, CROPPED_SCALE));
    }

    public override void exposed() {
        if (is_exposed())
            return;

        set_image(create_cover_pixbuf());

        base.exposed();
    }

    public override void unexposed() {
        if (!is_exposed())
            return;

        clear_image(Dimensions(CROPPED_SCALE, CROPPED_SCALE));

        base.unexposed();
    }

    protected override void thumbnail_altered() {
        refresh_cover();

        base.thumbnail_altered();
    }

    private Gdk.Pixbuf create_cover_pixbuf() {
        Gdk.Pixbuf composite = new Gdk.Pixbuf(Gdk.Colorspace.RGB, true, 8, CROPPED_SCALE,
            CROPPED_SCALE);
        composite.fill(0x202020ff);

        bool multiple = Config.get_instance().get_albums_show_multiple_images();
        Gee.ArrayList<MediaSource> covers = album.get_cover_sources(multiple ? 4 : 1);
        int half = CROPPED_SCALE / 2;

        if (covers.size == 1) {
            draw_media(composite, covers[0], 0, 0, CROPPED_SCALE, CROPPED_SCALE);
        } else if (covers.size == 2) {
            draw_media(composite, covers[0], 0, 0, half, CROPPED_SCALE);
            draw_media(composite, covers[1], half, 0, CROPPED_SCALE - half, CROPPED_SCALE);
        } else if (covers.size == 3) {
            draw_media(composite, covers[0], 0, 0, half, CROPPED_SCALE);
            draw_media(composite, covers[1], half, 0, CROPPED_SCALE - half, half);
            draw_media(composite, covers[2], half, half, CROPPED_SCALE - half,
                CROPPED_SCALE - half);
        } else if (covers.size >= 4) {
            draw_media(composite, covers[0], 0, 0, half, half);
            draw_media(composite, covers[1], half, 0, CROPPED_SCALE - half, half);
            draw_media(composite, covers[2], 0, half, half, CROPPED_SCALE - half);
            draw_media(composite, covers[3], half, half, CROPPED_SCALE - half,
                CROPPED_SCALE - half);
        }

        return composite;
    }

    private void draw_media(Gdk.Pixbuf composite, MediaSource source, int x, int y, int width,
        int height) {
        try {
            Gdk.Pixbuf preview = source.get_preview_pixbuf(squared_scaling);
            if (preview.width <= 0 || preview.height <= 0)
                return;

            double target_aspect = (double) width / (double) height;
            double source_aspect = (double) preview.width / (double) preview.height;

            int crop_width = preview.width;
            int crop_height = preview.height;
            if (source_aspect > target_aspect)
                crop_width = (int) (preview.height * target_aspect);
            else
                crop_height = (int) (preview.width / target_aspect);

            crop_width = crop_width.clamp(1, preview.width);
            crop_height = crop_height.clamp(1, preview.height);

            int crop_x = (preview.width - crop_width) / 2;
            int crop_y = (preview.height - crop_height) / 2;

            Gdk.Pixbuf cropped = new Gdk.Pixbuf.subpixbuf(preview, crop_x, crop_y, crop_width,
                crop_height);
            Gdk.Pixbuf scaled = cropped.scale_simple(width, height, Gdk.InterpType.BILINEAR);
            scaled.composite(composite, x, y, width, height, x, y, 1.0, 1.0,
                Gdk.InterpType.BILINEAR, 255);
        } catch (Error err) {
            // A missing or unreadable preview should not break the whole album grid.
        }
    }

    protected override void paint_border(Cairo.Context ctx, Dimensions object_dimensions,
        Gdk.Point object_origin, int border_width) {
        Dimensions dimensions = get_border_dimensions(object_dimensions, border_width);
        Gdk.Point origin = get_border_origin(object_origin, border_width);

        draw_rounded_corners_filled(ctx, dimensions, origin, 6.0);
    }

    protected override void paint_image(Cairo.Context ctx, Gdk.Pixbuf pixbuf,
        Gdk.Point origin) {
        Dimensions dimensions = Dimensions.for_pixbuf(pixbuf);

        if (pixbuf.get_has_alpha())
            draw_rounded_corners_filled(ctx, dimensions, origin, 6.0);

        context_rounded_corners(ctx, dimensions, origin, 6.0);
        Gdk.cairo_set_source_pixbuf(ctx, pixbuf, origin.x, origin.y);
        ctx.paint();
    }
}
