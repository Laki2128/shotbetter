/* SPDX-License-Identifier: GPL-3.0-or-later
 * Copyright 2009-2011 Yorba Foundation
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

// Supplies the higher-resolution source used while zoomed.  The page already
// has a viewport-sized image for display; this object decodes one capped detail
// image in the background and draws directly from whichever source is sharp
// enough for the current zoom.  It never builds scaled pixbufs for individual
// zoom or pan frames.
public class ZoomBuffer : Object {
    // The zoom view never shows more than a screenful per frame, so keeping a
    // 50 MP original decoded costs hundreds of megabytes.  Cap the working
    // copy at a generous screen-friendly edge.  Very large originals are
    // slightly softened at 100% zoom; a full-resolution working copy more than
    // triples the memory spike, so this is the deliberate trade-off.  Raise
    // this constant if pixel-level sharpness matters more than memory.
    private const int MAX_SOURCE_EDGE = 4096;

    private class DetailJob : BackgroundJob {
        private Photo to_fetch;

        public int generation;
        public Gdk.Pixbuf? image = null;

        public DetailJob(ZoomBuffer owner, Photo to_fetch, int generation,
            CompletionCallback completion_callback) {
            base(owner, completion_callback, new Cancellable());

            this.to_fetch = to_fetch;
            this.generation = generation;
        }

        public override void execute() {
            if (is_cancelled())
                return;

            Dimensions dimensions = to_fetch.get_dimensions();
            int long_edge = int.max(dimensions.width, dimensions.height);
            int divisor = ZoomRender.reduction_divisor(long_edge, MAX_SOURCE_EDGE);
            Scaling scaling = Scaling.for_original();
            if (divisor > 1)
                scaling = Scaling.for_best_fit(long_edge / divisor, false);

            // Decode every stored transformation in the same pass.  Fetching an
            // unadjusted source and copying it into a second job doubled the
            // work for colour-adjusted photos.
            try {
                image = to_fetch.get_pixbuf(scaling);
            } catch (Error err) {
                warning("ZoomBuffer: detail decode failed for photo %lld: %s",
                    (long) to_fetch.get_photo_id().id, err.message);
            }
        }
    }

    // Detail decoding is serial and isolated from the display pipeline.  A
    // cancelled job that is already decoding may finish, but it cannot delay a
    // viewport fetch or navigation, and its result is discarded by generation.
    private static Workers? detail_workers = null;

    private static Workers get_detail_workers() {
        if (detail_workers == null)
            detail_workers = new Workers(1, false);

        return detail_workers;
    }

    private SinglePhotoPage parent_page;
    private Photo backing_photo;
    private Gdk.Pixbuf? preview_image = null;
    private Gdk.Pixbuf? detail_image = null;
    private DetailJob? detail_job = null;
    private int generation = 0;
    private bool detail_requested = false;

    public ZoomBuffer(SinglePhotoPage parent_page, Photo backing_photo,
        Gdk.Pixbuf? preview_image) {
        this.parent_page = parent_page;
        this.backing_photo = backing_photo;
        this.preview_image = preview_image;
    }

    public Photo get_backing_photo() {
        return backing_photo;
    }

    // Retarget the single buffer owned by a page.  Keeping one instance avoids
    // worker churn and lets preview upgrades preserve an in-flight detail job.
    public void set_photo(Photo photo, Gdk.Pixbuf? preview_image) {
        cancel_pending();
        generation++;
        backing_photo = photo;
        this.preview_image = preview_image;
        detail_image = null;
        detail_requested = false;
    }

    public void update_preview_image(Gdk.Pixbuf preview_image) {
        this.preview_image = preview_image;
    }

    public void invalidate_detail() {
        cancel_pending();
        generation++;
        detail_image = null;
        detail_requested = false;
    }

    public void cancel_pending() {
        if (detail_job != null) {
            detail_job.cancel();
            detail_job = null;
        }
    }

    public bool request_detail() {
        if (detail_requested || detail_image != null)
            return false;

        detail_requested = true;
        DetailJob job = new DetailJob(this, backing_photo, generation, on_detail_complete);
        detail_job = job;
        get_detail_workers().enqueue(job);

        return true;
    }

    private void on_detail_complete(BackgroundJob job) {
        DetailJob detail = (DetailJob) job;
        if (detail != detail_job || detail.generation != generation)
            return;

        detail_job = null;
        if (detail.image == null)
            return;

        detail_image = detail.image;

        // The viewport image remains usable meanwhile; ask for one crisp repaint
        // only if the photo is still zoomed and visible.
        if (parent_page.is_zoom_active())
            parent_page.repaint();
    }

    public void paint(Cairo.Context ctx, ZoomState zoom_state, Gdk.Rectangle destination,
        bool high_quality) {
        if (preview_image == null && detail_image == null)
            return;

        Gdk.Rectangle view_rect = zoom_state.get_viewing_rectangle_wrt_content();
        int zoomed_width = zoom_state.get_zoomed_width();
        int zoomed_height = zoom_state.get_zoomed_height();

        ZoomRenderRect preview_rect = { 0, 0, 1, 1 };
        bool have_preview = preview_image != null;
        if (have_preview) {
            Dimensions preview_dim = Dimensions.for_pixbuf(preview_image);
            preview_rect = ZoomRender.project(view_rect.x, view_rect.y, view_rect.width,
                view_rect.height, zoomed_width, zoomed_height, preview_dim.width,
                preview_dim.height);
        }

        // Use the lower-resolution image when it already has at least one pixel
        // per destination pixel.  This is both cheaper and avoids sampling a
        // large detail image down to a shallow zoom.
        bool use_detail = detail_image != null && (!have_preview
            || !ZoomRender.source_covers(preview_rect, destination.width, destination.height));

        if (use_detail) {
            Dimensions detail_dim = Dimensions.for_pixbuf(detail_image);
            ZoomRenderRect detail_rect = ZoomRender.project(view_rect.x, view_rect.y,
                view_rect.width, view_rect.height, zoomed_width, zoomed_height,
                detail_dim.width, detail_dim.height);
            paint_pixbuf_region(ctx, detail_image, detail_rect, destination, high_quality);
        } else if (have_preview) {
            paint_pixbuf_region(ctx, preview_image, preview_rect, destination, high_quality);
        }
    }
}
