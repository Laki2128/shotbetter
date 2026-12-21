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

public class ZoomBuffer : Object {
    private enum ObjectState {
        SOURCE_NOT_LOADED,
        SOURCE_LOAD_IN_PROGRESS,
        SOURCE_NOT_TRANSFORMED,
        TRANSFORMED_READY
    }

    private class IsoSourceFetchJob : BackgroundJob {
        private Photo to_fetch;
        
        public Gdk.Pixbuf? fetched = null;
        public Gdk.Pixbuf? reduced = null;

        public IsoSourceFetchJob(ZoomBuffer owner, Photo to_fetch,
            CompletionCallback completion_callback) {
            base(owner, completion_callback);
            
            this.to_fetch = to_fetch;
        }
        
        public override void execute() {
            try {
                Dimensions dimensions = to_fetch.get_dimensions();
                Scaling scaling = Scaling.for_original();
                int long_edge = int.max(dimensions.width, dimensions.height);
                if (long_edge > MAX_SOURCE_EDGE) {
                    // Prefer a power-of-two reduction: JPEG decoders can honour half,
                    // quarter and eighth sizes while decoding instead of allocating the
                    // full image and scaling it afterwards.
                    int divisor = 2;
                    while ((long_edge / divisor) > MAX_SOURCE_EDGE)
                        divisor *= 2;

                    scaling = Scaling.for_best_fit(long_edge / divisor, false);
                }

                fetched = to_fetch.get_pixbuf_with_options(scaling, Photo.Exception.ADJUST);
                if (fetched != null)
                    debug("ZoomBuffer: loaded %dx%d (%s) from %s", fetched.width,
                        fetched.height, scaling.to_string(), to_fetch.to_string());
                if (fetched != null
                    && ((int64) fetched.width * fetched.height) > USE_REDUCED_THRESHOLD) {
                    // Do this here, not in the completion callback: scaling a full-resolution
                    // image on the GTK loop causes a visible stall on the first zoom.
                    reduced = fetched.scale_simple(fetched.width / 2, fetched.height / 2,
                        Gdk.InterpType.BILINEAR);
                }
            } catch (Error fetch_error) {
                critical("IsoSourceFetchJob: execute( ): can't get pixbuf from backing photo");
            }
        }
    }

    // it's worth noting that there are two different kinds of transformation jobs (though this
    // single class supports them both). There are "isomorphic" (or "iso") transformation jobs that
    // operate over full-size pixbufs and are relatively long-running and then there are
    // "demand" transformation jobs that occur over much smaller pixbufs as needed; these are
    // relatively quick to run.
    private class TransformationJob : BackgroundJob {
        private Gdk.Pixbuf to_transform;
        private PixelTransformer? transformer;
        private Cancellable cancellable;
        
        public Gdk.Pixbuf transformed = null;
        public Gdk.Pixbuf? reduced = null;

        public TransformationJob(ZoomBuffer owner, Gdk.Pixbuf to_transform, PixelTransformer?
            transformer, CompletionCallback completion_callback, Cancellable cancellable) {
            base(owner, completion_callback, cancellable);

            this.cancellable = cancellable;
            this.to_transform = to_transform;
            this.transformer = transformer;
        }
        
        public override void execute() {
            if (is_cancelled())
                return;

            // Copy on the worker.  A full-resolution copy in the constructor runs on the GTK
            // loop and blocks it for the duration of the copy.
            transformed = to_transform.copy();
            if (transformer != null)
                transformer.transform_to_other_pixbuf(to_transform, transformed, cancellable);

            if (is_cancelled() || transformed == null)
                return;

            if (((int64) transformed.width * transformed.height) > USE_REDUCED_THRESHOLD) {
                reduced = transformed.scale_simple(transformed.width / 2,
                    transformed.height / 2, Gdk.InterpType.BILINEAR);
            }
        }
    }
    
    private const int MEGAPIXEL = 1048576;
    private const int USE_REDUCED_THRESHOLD = (int) 2.0 * MEGAPIXEL;
    // The zoom view never shows more than a screenful per frame, so keeping a
    // 50 MP original decoded costs hundreds of megabytes.  Cap the working
    // copy at a generous screen-friendly edge.  Very large originals are
    // slightly softened at 100% zoom; a full-resolution working copy more than
    // triples the memory spike, so this is the deliberate trade-off.  Raise
    // this constant if pixel-level sharpness matters more than memory.
    private const int MAX_SOURCE_EDGE = 4096;

    private Gdk.Pixbuf iso_source_image = null;
    private Gdk.Pixbuf? reduced_source_image = null;
    private Gdk.Pixbuf iso_transformed_image = null;
    private Gdk.Pixbuf? reduced_transformed_image = null;
    private Gdk.Pixbuf preview_image = null;
    private Photo backing_photo = null;
    private ObjectState object_state = ObjectState.SOURCE_NOT_LOADED;
    private Gdk.Pixbuf? demand_transform_cached_pixbuf = null;
    private ZoomState demand_transform_zoom_state;
    private TransformationJob? demand_transform_job = null; // only 1 demand transform job can be
                                                            // active at a time
    private Workers workers = null;
    private SinglePhotoPage parent_page;
    private bool is_interactive_redraw_in_progress = false;

    public ZoomBuffer(SinglePhotoPage parent_page, Photo backing_photo,
        Gdk.Pixbuf preview_image) {
        this.parent_page = parent_page;
        this.preview_image = preview_image;
        this.backing_photo = backing_photo;
        this.workers = new Workers(2, false);
    }

    private void on_iso_source_fetch_complete(BackgroundJob job) {
        IsoSourceFetchJob fetch_job = (IsoSourceFetchJob) job;
        if (fetch_job.fetched == null) {
            critical("ZoomBuffer: iso_source_fetch_complete( ): fetch job has null image member");
            return;
        }

        iso_source_image = fetch_job.fetched;
        reduced_source_image = fetch_job.reduced;
        object_state = ObjectState.SOURCE_NOT_TRANSFORMED;

        // Most photos have no colour adjustments.  In that case the transformed image is the
        // source image and the expensive full-resolution copy/transform job is pure overhead.
        if (!backing_photo.has_color_adjustments()) {
            iso_transformed_image = iso_source_image;
            reduced_transformed_image = reduced_source_image;
            object_state = ObjectState.TRANSFORMED_READY;

            if (!is_interactive_redraw_in_progress)
                parent_page.repaint();

            return;
        }

        if (!is_interactive_redraw_in_progress)
            parent_page.repaint();

        BackgroundJob transformation_job = new TransformationJob(this, iso_source_image,
            backing_photo.get_pixel_transformer(), on_iso_transformation_complete,
            new Cancellable());
        workers.enqueue(transformation_job);
    }
    
    private void on_iso_transformation_complete(BackgroundJob job) {
        TransformationJob transform_job = (TransformationJob) job;
        if (transform_job.transformed == null) {
            critical("ZoomBuffer: on_iso_transformation_complete( ): completed job has null " +
                "image");
            return;
        }

        iso_transformed_image = transform_job.transformed;
        reduced_transformed_image = transform_job.reduced;

        // The transformed image is final; the full-resolution source is no longer needed and
        // can cost tens of megabytes.  A new ZoomBuffer is built when the photo or adjustments
        // change, so this does not need to be kept for re-transformation.
        iso_source_image = null;
        reduced_source_image = null;

        object_state = ObjectState.TRANSFORMED_READY;

        // The user may have been shown the unadjusted source while this job ran.
        if (!is_interactive_redraw_in_progress)
            parent_page.repaint();
    }
    
    private void on_demand_transform_complete(BackgroundJob job) {
        TransformationJob transform_job = (TransformationJob) job;
        if (transform_job.transformed == null) {
            critical("ZoomBuffer: on_demand_transform_complete( ): completed job has null " +
                "image");
            return;
        }

        demand_transform_cached_pixbuf = transform_job.transformed;
        demand_transform_job = null;

        parent_page.repaint();
    }

    // passing a 'reduced_pixbuf' that has one-quarter the number of pixels as the 'iso_pixbuf' is
    // optional, but including one can dramatically increase performance obtaining projection
    // pixbufs at for ZoomStates with zoom factors less than 0.5
    private Gdk.Pixbuf get_view_projection_pixbuf(ZoomState zoom_state, Gdk.Pixbuf iso_pixbuf,
        Gdk.Pixbuf? reduced_pixbuf = null) {
        Gdk.Rectangle view_rect = zoom_state.get_viewing_rectangle_wrt_content();
        Gdk.Rectangle view_rect_proj = zoom_state.get_viewing_rectangle_projection(
            iso_pixbuf);
        Gdk.Pixbuf sample_source_pixbuf = iso_pixbuf;

        if ((reduced_pixbuf != null) && (zoom_state.get_zoom_factor() < 0.5)) {
            sample_source_pixbuf = reduced_pixbuf;
            view_rect_proj.x /= 2;
            view_rect_proj.y /= 2;
            view_rect_proj.width /= 2;
            view_rect_proj.height /= 2;
        }

        // On very small images, it's possible for these to
        // be 0, and GTK doesn't like sampling a region 0 px
        // across.
        view_rect_proj.width = view_rect_proj.width.clamp(1, int.MAX);
        view_rect_proj.height = view_rect_proj.height.clamp(1, int.MAX);

        view_rect.width = view_rect.width.clamp(1, int.MAX);
        view_rect.height = view_rect.height.clamp(1, int.MAX);

        Gdk.Pixbuf proj_subpixbuf = new Gdk.Pixbuf.subpixbuf(sample_source_pixbuf, view_rect_proj.x,
            view_rect_proj.y, view_rect_proj.width, view_rect_proj.height);

        Gdk.Pixbuf zoomed = proj_subpixbuf.scale_simple(view_rect.width, view_rect.height,
            Gdk.InterpType.BILINEAR);

        assert(zoomed != null);

        return zoomed;
    }
    
    private Gdk.Pixbuf get_zoomed_image_source_not_transformed(ZoomState zoom_state) {
        if (demand_transform_cached_pixbuf != null) {
            if (zoom_state.equals(demand_transform_zoom_state)) {
                // if a cached pixbuf from a previous on-demand transform operation exists and
                // its zoom state is the same as the currently requested zoom state, then we
                // don't need to do any work -- just return the cached copy
                return demand_transform_cached_pixbuf;
            } else if (zoom_state.get_zoom_factor() ==
                       demand_transform_zoom_state.get_zoom_factor()) {
                // if a cached pixbuf from a previous on-demand transform operation exists and
                // its zoom state is different from the currently requested zoom state, then we
                // can't just use the cached pixbuf as-is. However, we might be able to use *some*
                // of the information in the previously cached pixbuf. Specifically, if the zoom
                // state of the previously cached pixbuf is merely a translation of the currently
                // requested zoom state (the zoom states are not equal but the zoom factors are the
                // same), then all that has happened is that the user has panned the viewing
                // window. So keep all the pixels from the cached pixbuf that are still on-screen
                // in the current view.
                Gdk.Rectangle curr_rect = zoom_state.get_viewing_rectangle_wrt_content();
                Gdk.Rectangle pre_rect =
                    demand_transform_zoom_state.get_viewing_rectangle_wrt_content();
                int src_x, src_y, dest_x, dest_y, copy_width, copy_height;
                if (PanGeometry.compute_copy_rects(pre_rect.x, pre_rect.y,
                    pre_rect.width, pre_rect.height, curr_rect.x, curr_rect.y,
                    curr_rect.width, curr_rect.height, out src_x, out src_y,
                    out dest_x, out dest_y, out copy_width, out copy_height)) {
                    Gdk.Pixbuf composited_result = get_zoom_preview_image_internal(zoom_state);
                    demand_transform_cached_pixbuf.copy_area(src_x, src_y, copy_width,
                        copy_height, composited_result, dest_x, dest_y);

                    return composited_result;
                }
            }
        }

        // ok -- the cached pixbuf didn't help us -- so check if there is a demand
        // transformation background job currently in progress. if such a job is in progress,
        // then check if it's for the same zoom state as the one requested here. If the
        // zoom states are the same, then just return the preview image for now -- we won't
        // get a crisper one until the background job completes. If the zoom states are not the
        // same however, then cancel the existing background job and initiate a new one for the
        // currently requested zoom state.
        if (demand_transform_job != null) {
            if (zoom_state.equals(demand_transform_zoom_state)) {
                return get_zoom_preview_image_internal(zoom_state);
            } else {
                demand_transform_job.cancel();
                demand_transform_job = null;

                Gdk.Pixbuf zoomed = get_view_projection_pixbuf(zoom_state, iso_source_image,
                    reduced_source_image);
                
                demand_transform_job = new TransformationJob(this, zoomed,
                    backing_photo.get_pixel_transformer(), on_demand_transform_complete,
                    new Cancellable());
                demand_transform_zoom_state = zoom_state;
                workers.enqueue(demand_transform_job);
                
                return get_zoom_preview_image_internal(zoom_state);
            }
        }
        
        // if no on-demand background transform job is in progress at all, then start one
        if (demand_transform_job == null) {
            Gdk.Pixbuf zoomed = get_view_projection_pixbuf(zoom_state, iso_source_image,
                reduced_source_image);
            
            demand_transform_job = new TransformationJob(this, zoomed,
                backing_photo.get_pixel_transformer(), on_demand_transform_complete,
                new Cancellable());

            demand_transform_zoom_state = zoom_state;
            
            workers.enqueue(demand_transform_job);
            
            return get_zoom_preview_image_internal(zoom_state);
        }
        
        // execution should never reach this point -- the various nested conditionals above should
        // account for every possible case that can occur when the ZoomBuffer is in the
        // SOURCE-NOT-TRANSFORMED state. So if execution does reach this point, print a critical
        // warning to the console and just zoom using the preview image (the preview image, since
        // it's managed by the SinglePhotoPage that created us, is assumed to be good).
        critical("ZoomBuffer: get_zoomed_image( ): in SOURCE-NOT-TRANSFORMED but can't transform " +
            "on-screen projection on-demand; using preview image");
        return get_zoom_preview_image_internal(zoom_state);
    }

    public Gdk.Pixbuf get_zoom_preview_image_internal(ZoomState zoom_state) {
        if (object_state == ObjectState.SOURCE_NOT_LOADED) {
            BackgroundJob iso_source_fetch_job = new IsoSourceFetchJob(this, backing_photo,
                on_iso_source_fetch_complete);
            workers.enqueue(iso_source_fetch_job);

            object_state = ObjectState.SOURCE_LOAD_IN_PROGRESS;
        }
        Gdk.Rectangle view_rect = zoom_state.get_viewing_rectangle_wrt_content();
        Gdk.Rectangle view_rect_proj = zoom_state.get_viewing_rectangle_projection(
            preview_image);

        view_rect_proj.width = view_rect_proj.width.clamp(1, int.MAX);   
        view_rect_proj.height = view_rect_proj.height.clamp(1, int.MAX);   

        Gdk.Pixbuf proj_subpixbuf = new Gdk.Pixbuf.subpixbuf(preview_image,
            view_rect_proj.x, view_rect_proj.y, view_rect_proj.width, view_rect_proj.height);

        Gdk.Pixbuf zoomed = proj_subpixbuf.scale_simple(view_rect.width, view_rect.height,
            Gdk.InterpType.BILINEAR);
       
        return zoomed;
    }

    public Photo get_backing_photo() {
        return backing_photo;
    }
    
    public void update_preview_image(Gdk.Pixbuf preview_image) {
        this.preview_image = preview_image;
    }
    
    // invoke with no arguments or with null to merely flush the cache or alternatively pass in a
    // single zoom state argument to re-seed the cache for that zoom state after it's been flushed
    public void flush_demand_cache(ZoomState? initial_zoom_state = null) {
        demand_transform_cached_pixbuf = null;
        if (initial_zoom_state != null)
            get_zoomed_image(initial_zoom_state);
    }

    public Gdk.Pixbuf get_zoomed_image(ZoomState zoom_state) {
        is_interactive_redraw_in_progress = false;
        // if request is for a zoomed image with an interpolation factor of zero (i.e., no zooming
        // needs to be performed since the zoom slider is all the way to the left), then just
        // return the zoom preview image
        if (zoom_state.get_interpolation_factor() == 0.0) {
            return get_zoom_preview_image_internal(zoom_state);
        }
        
        switch (object_state) {
            case ObjectState.SOURCE_NOT_LOADED:
            case ObjectState.SOURCE_LOAD_IN_PROGRESS:
                return get_zoom_preview_image_internal(zoom_state);
            
            case ObjectState.SOURCE_NOT_TRANSFORMED:
                return get_zoomed_image_source_not_transformed(zoom_state);
            
            case ObjectState.TRANSFORMED_READY:
                // if an isomorphic, transformed pixbuf is ready, then just sample the projection of
                // current viewing window from it and return that.
                return get_view_projection_pixbuf(zoom_state, iso_transformed_image,
                    reduced_transformed_image);
            
            default:
                critical("ZoomBuffer: get_zoomed_image( ): object is an inconsistent state");
                return get_zoom_preview_image_internal(zoom_state);
        }
    }

    public Gdk.Pixbuf get_zoom_preview_image(ZoomState zoom_state) {
        is_interactive_redraw_in_progress = true;

        return get_zoom_preview_image_internal(zoom_state);
    }
}

public abstract class EditingHostPage : SinglePhotoPage {
    public const int TRINKET_SCALE = 20;
    public const int TRINKET_PADDING = 1;
    
    public const double ZOOM_INCREMENT_SIZE = 0.1;
    public const int PAN_INCREMENT_SIZE = 64; /* in pixels */
    public const int TOOL_WINDOW_SEPARATOR = 8;
    public const int PIXBUF_CACHE_COUNT = 5;
    public const int ORIGINAL_PIXBUF_CACHE_COUNT = 5;
    public const int KEY_REPEAT_INTERVAL_MSEC = 200;
    
    private bool editing_signals_connected = true;
    
    private class EditingHostCanvas : PhotoCanvas {
        private EditingHostPage host_page;
        
        public EditingHostCanvas(EditingHostPage host_page) {
            base(host_page.get_container(), host_page.canvas.window, host_page.get_photo(),
                host_page.get_cairo_context(), host_page.get_surface_dim(), host_page.get_scaled_pixbuf(),
                host_page.get_scaled_pixbuf_position());
            
            this.host_page = host_page;
        }
        
        public override void repaint() {
            host_page.repaint();
        }
    }
    
    private SourceCollection sources;
    private ViewCollection? parent_view = null;
    private Gdk.Pixbuf swapped = null;
    private bool pixbuf_dirty = true;
    private Gtk.ToolButton rotate_button = null;
    private Gtk.ToggleToolButton crop_button = null;
    private Gtk.ToggleToolButton redeye_button = null;
    private Gtk.ToggleToolButton adjust_button = null;
    private Gtk.ToolButton enhance_button = null;
    private Gtk.HScale zoom_slider = null;
    private Gtk.ToolButton prev_button = new Gtk.ToolButton.from_stock(Gtk.Stock.GO_BACK);
    private Gtk.ToolButton next_button = new Gtk.ToolButton.from_stock(Gtk.Stock.GO_FORWARD);
    private EditingTool current_tool = null;
    private Gtk.ToggleToolButton current_editing_toggle = null;
    private Gdk.Pixbuf cancel_editing_pixbuf = null;
    private uint32 last_nav_key = 0;
    private bool photo_missing = false;
    private PixbufCache cache = null;
    private PixbufCache master_cache = null;
    private DragAndDropHandler dnd_handler = null;
    private bool enable_interactive_zoom_refresh = false;
    private OneShotScheduler? zoom_quality_scheduler = null;
    private Gdk.Point zoom_pan_start_point;
    private bool is_pan_in_progress = false;
    private double saved_slider_val = 0.0;
    private ZoomBuffer? zoom_buffer = null;
    private bool show_face_overlay = Config.get_instance().get_show_face_boxes();
    private int64 cached_face_photo_id = -1;
    private Gee.ArrayList<FaceDetectionRow> cached_faces =
        new Gee.ArrayList<FaceDetectionRow>();
    private Gee.HashMap<string, string?> cached_face_names =
        new Gee.HashMap<string, string?>();
    
    // Per-photo recognized-text panel and the matching OCR box overlay.  The
    // panel reads OcrLineTable only; crop/preview text is never stored here.
    private Gtk.Widget? photo_text_panel = null;
    private Gtk.ScrolledWindow? photo_text_scroller = null;
    private Gtk.VBox photo_text_paragraph_box = null;
    private Gtk.Label photo_text_status = null;
    private Gtk.Label photo_text_meta = null;
    private Gtk.Label photo_text_provider = null;
    private Gtk.Button photo_text_copy_all = null;
    private Gtk.Button photo_text_rerun = null;
    private Gtk.ToggleButton photo_text_boxes = null;
    private Gee.ArrayList<string> photo_text_paragraphs = new Gee.ArrayList<string>();
    private ViewportPreserver photo_text_viewport = new ViewportPreserver();
    private bool show_photo_text = Config.get_instance().get_show_photo_text();
    private bool show_text_overlay = Config.get_instance().get_show_ocr_boxes();
    private int64 cached_text_photo_id = -1;
    private string cached_text_engine_key = "";
    private Gee.List<OcrLineRow> cached_text_lines =
        new Gee.ArrayList<OcrLineRow>();

    // Select Text mode.  The rectangle is in canvas coordinates; intersection
    // tests map it through get_text_display_box() so rotated/cropped photos
    // line up with the remembered boxes.  Unknown regions fall back to an
    // on-demand crop OCR that is never written back to OcrLineTable.
    protected bool select_text_mode = false;
    private bool selecting_text = false;
    private Gdk.Point text_selection_start;
    private Gdk.Rectangle text_selection_rect;
    private Gdk.Point text_selection_anchor;
    private Gee.ArrayList<OcrLineRow> selected_text_lines =
        new Gee.ArrayList<OcrLineRow>();
    private string text_selection_text = "";
    private int text_selection_generation = 0;
    private OcrCropJob? crop_ocr_job = null;
    private static Workers? crop_workers = null;

    private Gtk.Window? text_selection_popup = null;
    private Gtk.Label? text_selection_status = null;
    private Gtk.TextView? text_selection_view = null;
    private Gtk.Button? text_selection_copy = null;
    private Gtk.Button? text_selection_cancel = null;
    
    protected EditingHostPage(SourceCollection sources, string name) {
        base(name, false);
        
        this.sources = sources;
        
        // Coalesce the expensive high-quality zoom/pan repaint until the user pauses.
        zoom_quality_scheduler = new OneShotScheduler("EditingHostPage zoom repaint",
            on_zoom_quality_repaint);

        // when photo is altered need to update it here
        sources.items_altered.connect(on_photos_altered);
        Analysis.FaceIndexer.get_instance().changed.connect(on_faces_indexed);
        People.Notifier.get_instance().changed.connect(on_faces_indexed);
        Analysis.OcrIndexer.get_instance().photo_changed.connect(on_ocr_photo_changed);
        Analysis.OcrIndexer.get_instance().index_reset.connect(on_ocr_index_reset);
        Analysis.OcrIndexer.get_instance().status_changed.connect(on_ocr_status_changed);
        Plugins.Notifier.get_instance().pluggable_activation.connect(
            on_ocr_pluggable_activation);
        Config.get_instance().double_changed.connect(on_config_double_changed);
        
        // monitor when the ViewCollection's contents change
        get_view().contents_altered.connect(on_view_contents_ordering_altered);
        get_view().ordering_changed.connect(on_view_contents_ordering_altered);
        
        // the viewport can change size independent of the window being resized (when the searchbar
        // disappears, for example)
        viewport.size_allocate.connect(on_viewport_resized);
        
        // set up page's toolbar (used by AppWindow for layout and FullscreenWindow as a popup)
        Gtk.Toolbar toolbar = get_toolbar();
        
        // rotate tool
        rotate_button = new Gtk.ToolButton.from_stock("");
        rotate_button.set_icon_name(Resources.CLOCKWISE);
        rotate_button.set_label(Resources.ROTATE_CW_LABEL);
        rotate_button.set_tooltip_text(Resources.ROTATE_CW_TOOLTIP);
        rotate_button.clicked.connect(on_rotate_clockwise);
        rotate_button.is_important = true;
        toolbar.insert(rotate_button, -1);
        
        // crop tool
        crop_button = new Gtk.ToggleToolButton.from_stock(Resources.CROP);
        crop_button.set_label(Resources.CROP_LABEL);
        crop_button.set_tooltip_text(Resources.CROP_TOOLTIP);
        crop_button.toggled.connect(on_crop_toggled);
        crop_button.is_important = true;
        toolbar.insert(crop_button, -1);

        // redeye reduction tool
        redeye_button = new Gtk.ToggleToolButton.from_stock(Resources.REDEYE);
        redeye_button.set_label(Resources.RED_EYE_LABEL);
        redeye_button.set_tooltip_text(Resources.RED_EYE_TOOLTIP);
        redeye_button.toggled.connect(on_redeye_toggled);
        redeye_button.is_important = true;
        toolbar.insert(redeye_button, -1);
        
        // adjust tool
        adjust_button = new Gtk.ToggleToolButton.from_stock(Resources.ADJUST);
        adjust_button.set_label(Resources.ADJUST_LABEL);
        adjust_button.set_tooltip_text(Resources.ADJUST_TOOLTIP);
        adjust_button.toggled.connect(on_adjust_toggled);
        adjust_button.is_important = true;
        toolbar.insert(adjust_button, -1);

        // enhance tool
        enhance_button = new Gtk.ToolButton.from_stock(Resources.ENHANCE);
        enhance_button.set_label(Resources.ENHANCE_LABEL);
        enhance_button.set_tooltip_text(Resources.ENHANCE_TOOLTIP);
        enhance_button.clicked.connect(on_enhance);
        enhance_button.is_important = true;
        toolbar.insert(enhance_button, -1);

        // separator to force next/prev buttons to right side of toolbar
        Gtk.SeparatorToolItem separator = new Gtk.SeparatorToolItem();
        separator.set_expand(true);
        separator.set_draw(false);
        toolbar.insert(separator, -1);
        
        Gtk.HBox zoom_group = new Gtk.HBox(false, 0);
        
        Gtk.Image zoom_out = new Gtk.Image.from_pixbuf(Resources.load_icon(Resources.ICON_ZOOM_OUT,
            Resources.ICON_ZOOM_SCALE));
        Gtk.EventBox zoom_out_box = new Gtk.EventBox();
        zoom_out_box.set_above_child(true);
        zoom_out_box.set_visible_window(false);
        zoom_out_box.add(zoom_out);

        zoom_out_box.button_press_event.connect(on_zoom_out_pressed);

        zoom_group.pack_start(zoom_out_box, false, false, 0);

        // zoom slider
        zoom_slider = new Gtk.HScale(new Gtk.Adjustment(0.0, 0.0, 1.1, 0.1, 0.1, 0.1));
        zoom_slider.set_draw_value(false);
        zoom_slider.set_size_request(120, -1);
        zoom_slider.value_changed.connect(on_zoom_slider_value_changed);
        zoom_slider.button_press_event.connect(on_zoom_slider_drag_begin);
        zoom_slider.button_release_event.connect(on_zoom_slider_drag_end);
        zoom_slider.key_press_event.connect(on_zoom_slider_key_press);

        zoom_group.pack_start(zoom_slider, false, false, 0);
        
        Gtk.Image zoom_in = new Gtk.Image.from_pixbuf(Resources.load_icon(Resources.ICON_ZOOM_IN,
            Resources.ICON_ZOOM_SCALE));
        Gtk.EventBox zoom_in_box = new Gtk.EventBox();
        zoom_in_box.set_above_child(true);
        zoom_in_box.set_visible_window(false);
        zoom_in_box.add(zoom_in);
        
        zoom_in_box.button_press_event.connect(on_zoom_in_pressed);

        zoom_group.pack_start(zoom_in_box, false, false, 0);

        Gtk.ToolItem group_wrapper = new Gtk.ToolItem();
        group_wrapper.add(zoom_group);

        toolbar.insert(group_wrapper, -1);

        // previous button
        prev_button.set_tooltip_text(_("Previous photo"));
        prev_button.clicked.connect(on_previous_photo);
        toolbar.insert(prev_button, -1);
        
        // next button
        next_button.set_tooltip_text(_("Next photo"));
        next_button.clicked.connect(on_next_photo);
        toolbar.insert(next_button, -1);
        
        if (show_photo_text) {
            ensure_photo_text_panel();
            set_side_panel(photo_text_panel);
            update_photo_text_panel();
        }
    }
    
    ~EditingHostPage() {
        disconnect_editing_signals();
    }
    
    public override void destroy() {
        disconnect_editing_signals();

        cancel_crop_ocr();
        if (text_selection_popup != null) {
            text_selection_popup.destroy();
            text_selection_popup = null;
        }

        base.destroy();
    }
    
    private void disconnect_editing_signals() {
        if (!editing_signals_connected)
            return;
        
        sources.items_altered.disconnect(on_photos_altered);
        Analysis.FaceIndexer.get_instance().changed.disconnect(on_faces_indexed);
        People.Notifier.get_instance().changed.disconnect(on_faces_indexed);
        Analysis.OcrIndexer.get_instance().photo_changed.disconnect(on_ocr_photo_changed);
        Analysis.OcrIndexer.get_instance().index_reset.disconnect(on_ocr_index_reset);
        Analysis.OcrIndexer.get_instance().status_changed.disconnect(on_ocr_status_changed);
        Plugins.Notifier.get_instance().pluggable_activation.disconnect(
            on_ocr_pluggable_activation);
        Config.get_instance().double_changed.disconnect(on_config_double_changed);
        
        get_view().contents_altered.disconnect(on_view_contents_ordering_altered);
        get_view().ordering_changed.disconnect(on_view_contents_ordering_altered);
        editing_signals_connected = false;
    }
    
    private void schedule_zoom_quality_repaint() {
        // Wait for the interaction to settle; rescheduling keeps a burst of wheel or key
        // events from running several full-resolution projections.
        zoom_quality_scheduler.after_timeout(120, true);
    }

    private void on_zoom_quality_repaint() {
        if (get_zoom_state().is_default())
            return;

        repaint();
    }

    private void on_zoom_slider_value_changed() {
        ZoomState new_zoom_state = ZoomState.rescale(get_zoom_state(), zoom_slider.get_value());

        if (enable_interactive_zoom_refresh) {
            on_interactive_zoom(new_zoom_state);
            
            if (new_zoom_state.is_default())
                set_zoom_state(new_zoom_state);
        } else {
            if (new_zoom_state.is_default()) {
                cancel_zoom();
            } else {
                set_zoom_state(new_zoom_state);
                // Draw the cheap preview now and defer the full-resolution projection.
                on_interactive_zoom(new_zoom_state);
                schedule_zoom_quality_repaint();
            }
        }
        
        update_cursor_for_zoom_context();
    }

    private bool on_zoom_slider_drag_begin(Gdk.EventButton event) {
        enable_interactive_zoom_refresh = true;

        return false;
    }

    private bool on_zoom_slider_drag_end(Gdk.EventButton event) {
        enable_interactive_zoom_refresh = false;

        ZoomState zoom_state = ZoomState.rescale(get_zoom_state(), zoom_slider.get_value());
        set_zoom_state(zoom_state);
        
        repaint();

        return false;
    }

    private bool on_zoom_out_pressed(Gdk.EventButton event) {
        snap_zoom_to_min();
        return true;
    }
    
    private bool on_zoom_in_pressed(Gdk.EventButton event) {
        snap_zoom_to_max();
        return true;
    }

    private Gdk.Point get_cursor_wrt_viewport(Gdk.EventScroll event) {
        Gdk.Point cursor_wrt_canvas = {0};
        cursor_wrt_canvas.x = (int) event.x;
        cursor_wrt_canvas.y = (int) event.y;

        Gdk.Rectangle viewport_wrt_canvas = get_zoom_state().get_viewing_rectangle_wrt_screen();
        Gdk.Point result = {0};
        result.x = cursor_wrt_canvas.x - viewport_wrt_canvas.x;
        result.x = result.x.clamp(0, viewport_wrt_canvas.width);
        result.y = cursor_wrt_canvas.y - viewport_wrt_canvas.y;
        result.y = result.y.clamp(0, viewport_wrt_canvas.height);

        return result;
    }

    private Gdk.Point get_cursor_wrt_viewport_center(Gdk.EventScroll event) {
        Gdk.Point cursor_wrt_viewport = get_cursor_wrt_viewport(event);
        Gdk.Rectangle viewport_wrt_canvas = get_zoom_state().get_viewing_rectangle_wrt_screen();
        
        Gdk.Point viewport_center = {0};
        viewport_center.x = viewport_wrt_canvas.width / 2;
        viewport_center.y = viewport_wrt_canvas.height / 2;

        return subtract_points(cursor_wrt_viewport, viewport_center);
    }

    private Gdk.Point get_iso_pixel_under_cursor(Gdk.EventScroll event) {
        Gdk.Point viewport_center_iso = scale_point(get_zoom_state().get_viewport_center(),
            1.0 / get_zoom_state().get_zoom_factor());

        Gdk.Point cursor_wrt_center_iso = scale_point(get_cursor_wrt_viewport_center(event),
            1.0 / get_zoom_state().get_zoom_factor());

        return add_points(viewport_center_iso, cursor_wrt_center_iso);
    }

    private double snap_interpolation_factor(double interp) {
        if (interp < 0.03)
            interp = 0.0;
        else if (interp > 0.97)
            interp = 1.0;

        return interp;
    }

    private double adjust_interpolation_factor(double adjustment) {
        return snap_interpolation_factor(get_zoom_state().get_interpolation_factor() + adjustment);
    }

    private void zoom_about_event_cursor_point(Gdk.EventScroll event, double zoom_increment) {
        if (photo_missing)
            return;

        Gdk.Point cursor_wrt_viewport_center = get_cursor_wrt_viewport_center(event);
        Gdk.Point iso_pixel_under_cursor = get_iso_pixel_under_cursor(event);
    
        double interp = adjust_interpolation_factor(zoom_increment);
        zoom_slider.value_changed.disconnect(on_zoom_slider_value_changed);
        zoom_slider.set_value(interp);
        zoom_slider.value_changed.connect(on_zoom_slider_value_changed);

        ZoomState new_zoom_state = ZoomState.rescale(get_zoom_state(), interp);

        if (new_zoom_state.is_min()) {
            cancel_zoom();
            update_cursor_for_zoom_context();
            repaint();
            return;
        }

        Gdk.Point new_zoomed_old_cursor = scale_point(iso_pixel_under_cursor,
            new_zoom_state.get_zoom_factor());
        Gdk.Point desired_new_viewport_center = subtract_points(new_zoomed_old_cursor,
            cursor_wrt_viewport_center);

        new_zoom_state = ZoomState.pan(new_zoom_state, desired_new_viewport_center);

        set_zoom_state(new_zoom_state);
        on_interactive_zoom(new_zoom_state);
        schedule_zoom_quality_repaint();

        update_cursor_for_zoom_context();
    }

    protected void snap_zoom_to_min() {
        zoom_slider.set_value(0.0);
    }

    protected void snap_zoom_to_max() {
        zoom_slider.set_value(1.0);
    }

    protected void snap_zoom_to_isomorphic() {
        ZoomState iso_state = ZoomState.rescale_to_isomorphic(get_zoom_state());
        zoom_slider.set_value(iso_state.get_interpolation_factor());
    }

    protected virtual bool on_zoom_slider_key_press(Gdk.EventKey event) {
        switch (Gdk.keyval_name(event.keyval)) {
            case "equal":
            case "plus":
            case "KP_Add":
                activate_action("IncreaseSize");
                return true;
            
            case "minus":
            case "underscore":
            case "KP_Subtract":
                activate_action("DecreaseSize");
                return true;
            
            case "KP_Divide":
                activate_action("Zoom100");
                return true;

            case "KP_Multiply":
                activate_action("ZoomFit");
                return true;
        }

        return false;
    }

    protected virtual void on_increase_size() {
        zoom_slider.set_value(adjust_interpolation_factor(ZOOM_INCREMENT_SIZE));
    }
    
    protected virtual void on_decrease_size() {
        zoom_slider.set_value(adjust_interpolation_factor(-ZOOM_INCREMENT_SIZE));
    }

    protected override void save_zoom_state() {
        base.save_zoom_state();
        saved_slider_val = zoom_slider.get_value();
    }

    protected override ZoomBuffer? get_zoom_buffer() {
        return zoom_buffer;
    }
    
    protected override bool on_mousewheel_up(Gdk.EventScroll event) {
        if (get_zoom_state().is_max() || !zoom_slider.get_sensitive())
            return false;

        zoom_about_event_cursor_point(event, ZOOM_INCREMENT_SIZE);
        return false;
    }
    
    protected override bool on_mousewheel_down(Gdk.EventScroll event) {
        if (get_zoom_state().is_min() || !zoom_slider.get_sensitive())
            return false;
        
        zoom_about_event_cursor_point(event, -ZOOM_INCREMENT_SIZE);
        return false;
    }

    protected override void restore_zoom_state() {
        if (!is_zoom_state_saved())
            return;

        base.restore_zoom_state();

        zoom_slider.value_changed.disconnect(on_zoom_slider_value_changed);
        zoom_slider.set_value(saved_slider_val);
        zoom_slider.value_changed.connect(on_zoom_slider_value_changed);
    }

    public override bool is_zoom_supported() {
        return true;
    }

    public override void set_container(Gtk.Window container) {
        base.set_container(container);
        
        // DnD not available in fullscreen mode
        if (!(container is FullscreenWindow))
            dnd_handler = new DragAndDropHandler(this);
    }
    
    public ViewCollection? get_parent_view() {
        return parent_view;
    }
    
    public bool has_photo() {
        return get_photo() != null;
    }
    
    public Photo? get_photo() {
        // If there is currently no selected photo, return null.
        if (get_view().get_selected_count() == 0)
            return null;
        
        // Use the selected photo.  There should only ever be one selected photo,
        // which is the currently displayed photo.
        assert(get_view().get_selected_count() == 1);
        return (Photo) get_view().get_selected_at(0).get_source();
    }
    
    // Called before the photo changes.
    protected virtual void photo_changing(Photo new_photo) {}
    
    private void set_photo(Photo photo) {
        zoom_slider.value_changed.disconnect(on_zoom_slider_value_changed);
        zoom_slider.set_value(0.0);
        zoom_slider.value_changed.connect(on_zoom_slider_value_changed);
        
        photo_changing(photo);
        DataView view = get_view().get_view_for_source(photo);
        assert(view != null);
        
        // Select photo.
        get_view().unselect_all();
        Marker marker = get_view().mark(view);
        get_view().select_marked(marker);
        
        // also select it in the parent view's collection, so when the user returns to that view
        // it's apparent which one was being viewed here
        if (parent_view != null) {
            parent_view.unselect_all();
            DataView? view_in_parent = parent_view.get_view_for_source_filtered(photo);
            if (null != view_in_parent)
                parent_view.select_marked(parent_view.mark(view_in_parent));
        }
    }
    
    public override void realize() {
        base.realize();
        
        rebuild_caches("realize");
    }
    
    public override void switched_to() {
        base.switched_to();
        
        rebuild_caches("switched_to");
        
        // check if the photo altered while away
        if (has_photo() && pixbuf_dirty)
            replace_photo(get_photo());
    }
    
    public override void switching_from() {
        base.switching_from();
        
        cancel_zoom();
        is_pan_in_progress = false;
        clear_text_selection(true);
        
        deactivate_tool();

        // Ticket #3255 - Checkerboard page didn't `remember` what was selected
        // when the user went into and out of the photo page without navigating 
        // to next or previous.
        // Since the base class intentionally unselects everything in the parent
        // view, reselect the currently marked photo here...
        if ((has_photo()) && (parent_view != null)) {
            parent_view.select_marked(parent_view.mark(parent_view.get_view_for_source(get_photo())));
        }

        parent_view = null;
        get_view().clear();
    }
    
    public override void switching_to_fullscreen(FullscreenWindow fsw) {
        base.switching_to_fullscreen(fsw);
        
        deactivate_tool();
        
        cancel_zoom();
        is_pan_in_progress = false;
        
        Page page = fsw.get_current_page();
        if (page != null)
            page.get_view().items_selected.connect(on_selection_changed);
    }
    
    public override void returning_from_fullscreen(FullscreenWindow fsw) {
        base.returning_from_fullscreen(fsw);
        
        repaint();
        
        Page page = fsw.get_current_page();
        if (page != null)
            page.get_view().items_selected.disconnect(on_selection_changed);
    }
    
    private void on_selection_changed(Gee.Iterable<DataView> selected) {
        foreach (DataView view in selected) {
            replace_photo((Photo) view.get_source());
            break;
        }
    }
    
    // This function should be called if the viewport has changed and the pixbuf cache needs to be
    // regenerated.  Use refresh_caches() if the contents of the ViewCollection have changed
    // but not the viewport.
    private void rebuild_caches(string caller) {
        Scaling scaling = get_canvas_scaling();
        
        // only rebuild if not the same scaling
        if (cache != null && cache.get_scaling().equals(scaling))
            return;
        
        debug("Rebuild pixbuf caches: %s (%s)", caller, scaling.to_string());
        
        // if dropping an old cache, clear the signal handler so currently executing requests
        // don't complete and cancel anything queued up
        if (cache != null) {
            cache.fetched.disconnect(on_pixbuf_fetched);
            cache.cancel_all();
        }
        
        cache = new PixbufCache(sources, PixbufCache.PhotoType.BASELINE, scaling, PIXBUF_CACHE_COUNT);
        cache.fetched.connect(on_pixbuf_fetched);
        
        master_cache = new PixbufCache(sources, PixbufCache.PhotoType.MASTER, scaling, 
            ORIGINAL_PIXBUF_CACHE_COUNT, master_cache_filter);
        
        refresh_caches(caller);
    }
    
    // See note at rebuild_caches() for usage.
    private void refresh_caches(string caller) {
        if (has_photo()) {
            debug("Refresh pixbuf caches (%s): prefetching neighbors of %s", caller,
                get_photo().to_string());
            prefetch_neighbors(get_view(), get_photo());
        } else {
            debug("Refresh pixbuf caches (%s): (no photo)", caller);
        }
    }
    
    private bool master_cache_filter(Photo photo) {
        return photo.has_transformations() || photo.has_editable();
    }
    
    private void on_pixbuf_fetched(Photo photo, Gdk.Pixbuf? pixbuf, Error? err) {
        // if not of the current photo, nothing more to do
        if (!photo.equals(get_photo()))
            return;

        if (pixbuf != null) {
            // update the preview image in the zoom buffer
            if ((zoom_buffer != null) && (zoom_buffer.get_backing_photo() == photo))
                zoom_buffer = new ZoomBuffer(this, photo, pixbuf);

            // if no tool, use the pixbuf directly, otherwise, let the tool decide what should be
            // displayed
            Dimensions max_dim = photo.get_dimensions();
            if (current_tool != null) {
                try {
                    Gdk.Pixbuf? tool_pixbuf = current_tool.get_display_pixbuf(get_canvas_scaling(),
                        photo, out max_dim);
                    if (tool_pixbuf != null)
                        pixbuf = tool_pixbuf;
                } catch(Error err) {
                    warning("Unable to fetch tool pixbuf for %s: %s", photo.to_string(), err.message);
                    set_photo_missing(true);
                    
                    return;
                }
            }
            
            set_pixbuf(pixbuf, max_dim);
            pixbuf_dirty = false;
            
            notify_photo_backing_missing((Photo) photo, false);
        } else if (err != null) {
            // this call merely updates the UI, and can be called indiscriminantly, whether or not
            // the photo is actually missing
            set_photo_missing(true);
            
            // this call should only be used when we're sure the photo is missing
            notify_photo_backing_missing((Photo) photo, true);
        }
    }
    
    private void prefetch_neighbors(ViewCollection controller, Photo photo) {
        PixbufCache.PixbufCacheBatch normal_batch = new PixbufCache.PixbufCacheBatch();
        PixbufCache.PixbufCacheBatch master_batch = new PixbufCache.PixbufCacheBatch();
        
        normal_batch.set(BackgroundJob.JobPriority.HIGHEST, photo);
        master_batch.set(BackgroundJob.JobPriority.LOW, photo);
        
        DataSource next_source, prev_source;
        if (!controller.get_immediate_neighbors(photo, out next_source, out prev_source, Photo.TYPENAME))
            return;
        
        Photo next = (Photo) next_source;
        Photo prev = (Photo) prev_source;
        
        // prefetch the immediate neighbors and their outer neighbors, for plenty of readahead
        foreach (DataSource neighbor_source in controller.get_extended_neighbors(photo, Photo.TYPENAME)) {
            Photo neighbor = (Photo) neighbor_source;
            
            BackgroundJob.JobPriority priority = BackgroundJob.JobPriority.NORMAL;
            if (neighbor.equals(next) || neighbor.equals(prev))
                priority = BackgroundJob.JobPriority.HIGH;
            
            normal_batch.set(priority, neighbor);
            master_batch.set(BackgroundJob.JobPriority.LOWEST, neighbor);
        }
        
        cache.prefetch_batch(normal_batch);
        master_cache.prefetch_batch(master_batch);
    }
    
    // Cancels prefetches of old neighbors, but does not cancel them if they are the new
    // neighbors
    private void cancel_prefetch_neighbors(ViewCollection old_controller, Photo old_photo,
        ViewCollection new_controller, Photo new_photo) {
        Gee.Set<Photo> old_neighbors = (Gee.Set<Photo>)
            old_controller.get_extended_neighbors(old_photo, Photo.TYPENAME);
        Gee.Set<Photo> new_neighbors = (Gee.Set<Photo>)
            new_controller.get_extended_neighbors(new_photo, Photo.TYPENAME);
        
        foreach (Photo old_neighbor in old_neighbors) {
            // cancel prefetch and drop from cache if old neighbor is not part of the new
            // neighborhood
            if (!new_neighbors.contains(old_neighbor) && !new_photo.equals(old_neighbor)) {
                cache.drop(old_neighbor);
                master_cache.drop(old_neighbor);
            }
        }
        
        // do same for old photo
        if (!new_neighbors.contains(old_photo) && !new_photo.equals(old_photo)) {
            cache.drop(old_photo);
            master_cache.drop(old_photo);
        }
    }
    
    private DataView create_photo_view(DataSource source) {
        return new PhotoView((PhotoSource) source);
    }
    
    private bool is_photo(DataSource source) {
        return source is PhotoSource;
    }
    
    protected void display_copy_of(ViewCollection controller, Photo starting_photo) {
        assert(controller.get_view_for_source(starting_photo) != null);
        
        if (controller != get_view() && controller != parent_view) {
            get_view().clear();
            get_view().copy_into(controller, create_photo_view, is_photo);
            parent_view = controller;
        }
        
        replace_photo(starting_photo);
    }
    
    protected void display_mirror_of(ViewCollection controller, Photo starting_photo) {
        assert(controller.get_view_for_source(starting_photo) != null);
        
        if (controller != get_view() && controller != parent_view) {
            get_view().clear();
            get_view().mirror(controller, create_photo_view, is_photo);
            parent_view = controller;
        }
        
        replace_photo(starting_photo);
    }
    
    protected virtual void update_ui(bool missing) {
        bool sensitivity = !missing;
        
        rotate_button.sensitive = sensitivity;
        crop_button.sensitive = sensitivity;
        redeye_button.sensitive = sensitivity;
        adjust_button.sensitive = sensitivity;
        enhance_button.sensitive = sensitivity;
        zoom_slider.sensitive = sensitivity;
        
        deactivate_tool();
    }
    
    // This should only be called when it's known that the photo is actually missing.
    protected virtual void notify_photo_backing_missing(Photo photo, bool missing) {
    }
    
    private void draw_message(string message) {
        // draw the message in the center of the window
        Pango.Layout pango_layout = create_pango_layout(message);
        int text_width, text_height;
        pango_layout.get_pixel_size(out text_width, out text_height);

        int x = allocation.width - text_width;
        x = (x > 0) ? x / 2 : 0;
        
        int y = allocation.height - text_height;
        y = (y > 0) ? y / 2 : 0;
        
        paint_text(pango_layout, x, y);
    }

    // This method can be called indiscriminantly, whether or not the backing is actually present.
    protected void set_photo_missing(bool missing) {
        if (photo_missing == missing)
            return;
        
        photo_missing = missing;
        
        Photo? photo = get_photo();
        if (photo == null)
            return;
        
        update_ui(missing);
        
        if (photo_missing) {
            try {
                Gdk.Pixbuf pixbuf = photo.get_preview_pixbuf(get_canvas_scaling());
                
                pixbuf = pixbuf.composite_color_simple(pixbuf.get_width(), pixbuf.get_height(),
                    Gdk.InterpType.NEAREST, 100, 2, 0, 0);
                
                set_pixbuf(pixbuf, photo.get_dimensions());
            } catch (GLib.Error err) {
                warning("%s", err.message);
            }
        }
    }

    public bool get_photo_missing() {
        return photo_missing;
    }

    protected virtual bool confirm_replace_photo(Photo? old_photo, Photo new_photo) {
        return true;
    }
    
    private Gdk.Pixbuf get_zoom_pixbuf(Photo new_photo) {
        Gdk.Pixbuf? pixbuf = cache.get_ready_pixbuf(new_photo);
        if (pixbuf == null) {
            try {
                pixbuf = new_photo.get_preview_pixbuf(get_canvas_scaling());
            } catch (Error err) {
                warning("%s", err.message);
            }
        }
        if (pixbuf == null) {
            // Create empty pixbuf.
            pixbuf = AppWindow.get_instance().render_icon(Gtk.Stock.MISSING_IMAGE, 
                Gtk.IconSize.DIALOG, null);
            get_canvas_scaling().perform_on_pixbuf(pixbuf, Gdk.InterpType.NEAREST, true);
            
        }
        return pixbuf;
    }

    private void replace_photo(Photo new_photo) {
        // if it's the same Photo object, the scaling hasn't changed, and the photo's file
        // has not gone missing or re-appeared, there's nothing to do otherwise,
        // just need to reload the image for the proper scaling. Of course, the photo's pixels
        // might've changed, so rebuild the zoom buffer.
        if (new_photo.equals(get_photo()) && !pixbuf_dirty && !photo_missing) {
            zoom_buffer = new ZoomBuffer(this, new_photo, get_zoom_pixbuf(new_photo));
            return;
        }

        // only check if okay to replace if there's something to replace and someone's concerned
        if (has_photo() && !new_photo.equals(get_photo()) && confirm_replace_photo != null) {
            if (!confirm_replace_photo(get_photo(), new_photo))
                return;
        }

        deactivate_tool();
        discard_saved_zoom_state();
        saved_slider_val = 0.0;
        
        // swap out new photo and old photo and process change
        Photo old_photo = get_photo();
        set_photo(new_photo);
        set_page_name(new_photo.get_name());

        // clear out the swap buffer
        swapped = null;

        // reset flags
        set_photo_missing(!new_photo.get_file().query_exists());
        pixbuf_dirty = true;
        
        // it's possible for this to be called prior to the page being realized, however, the
        // underlying canvas has a scaling, so use that (hence rebuild rather than refresh)
        rebuild_caches("replace_photo");
        
        if (old_photo != null)
            cancel_prefetch_neighbors(get_view(), old_photo, get_view(), new_photo);
        
        cancel_zoom();
        
        zoom_buffer = new ZoomBuffer(this, new_photo, get_zoom_pixbuf(new_photo));
        
        quick_update_pixbuf();
        
        // now refresh the caches, which ensures that the neighbors get pulled into memory
        refresh_caches("replace_photo");
        
        invalidate_text_caches();
        clear_text_selection(true);
        update_photo_text_panel();
    }
    
    protected override void cancel_zoom() {
        base.cancel_zoom();

        zoom_slider.value_changed.disconnect(on_zoom_slider_value_changed);
        zoom_slider.set_value(0.0);
        zoom_slider.value_changed.connect(on_zoom_slider_value_changed);

        if (get_photo() != null)
            set_zoom_state(ZoomState(get_photo().get_dimensions(), get_surface_dim(), 0.0));

        // when cancelling zoom, panning becomes impossible, so set the cursor back to
        // a left pointer in case it had been a hand-grip cursor indicating that panning
        // was possible; the null guards are required because zoom can be cancelled at
        // any time
        if (canvas != null && canvas.window != null)
            set_page_cursor(Gdk.CursorType.LEFT_PTR);
        
        repaint();
    }
    
    private void quick_update_pixbuf() {
        Gdk.Pixbuf? pixbuf = cache.get_ready_pixbuf(get_photo());
        if (pixbuf != null) {
            set_pixbuf(pixbuf, get_photo().get_dimensions());
            pixbuf_dirty = false;
            
            return;
        }
        
        Scaling scaling = get_canvas_scaling();
        
        debug("Using progressive load for %s (%s)", get_photo().to_string(), scaling.to_string());
        
        // throw a resized large thumbnail up to get an image on the screen quickly,
        // and when ready decode and display the full image
        try {
            set_pixbuf(get_photo().get_preview_pixbuf(scaling), get_photo().get_dimensions());
        } catch (Error err) {
            warning("%s", err.message);
        }
        
        cache.prefetch(get_photo(), BackgroundJob.JobPriority.HIGHEST);
        
        // although final pixbuf not in place, it's on its way, so set this to clean so later calls
        // don't reload again
        pixbuf_dirty = false;
    }
    
    private bool update_pixbuf() {
#if MEASURE_PIPELINE
        Timer timer = new Timer();
#endif
        
        Photo? photo = get_photo();
        if (photo == null)
            return false;
        
        Gdk.Pixbuf pixbuf = null;
        Dimensions max_dim = photo.get_dimensions();
        
        try {
            if (current_tool != null)
                pixbuf = current_tool.get_display_pixbuf(get_canvas_scaling(), photo, out max_dim);
        } catch (Error err) {
            warning("%s", err.message);
            set_photo_missing(true);
        }
        
        if (!photo_missing) {
            // if no pixbuf, see if it's waiting in the cache
            if (pixbuf == null)
                pixbuf = cache.get_ready_pixbuf(photo);
            
            // if still no pixbuf, background fetch and let the signal handler update the display
            if (pixbuf == null)
                cache.prefetch(photo);
        }
    
        if (!photo_missing && pixbuf != null) {
            set_pixbuf(pixbuf, max_dim);
            pixbuf_dirty = false;
        }
        
#if MEASURE_PIPELINE
        debug("UPDATE_PIXBUF: total=%lf", timer.elapsed());
#endif
        
        return false;
    }
    
    protected override void on_resize(Gdk.Rectangle rect) {
        base.on_resize(rect);

        track_tool_window();
    }
    
    protected override void on_resize_finished(Gdk.Rectangle rect) {
        // because we've loaded SinglePhotoPage with an image scaled to window size, as the window
        // is resized it scales that, which pixellates, especially scaling upward.  Once the window
        // resize is complete, we get a fresh image for the new window's size
        rebuild_caches("on_resize_finished");
        pixbuf_dirty = true;
        
        update_pixbuf();
    }
    
    private void on_viewport_resized() {
        // this means the viewport (the display area) has changed, but not necessarily the
        // toplevel window's dimensions
        rebuild_caches("on_viewport_resized");
        pixbuf_dirty = true;
        
        update_pixbuf();
    }
    
    protected override void update_actions(int selected_count, int count) {
        bool multiple_photos = get_view().get_sources_of_type_count(typeof(Photo)) > 1;
        
        prev_button.sensitive = multiple_photos;
        next_button.sensitive = multiple_photos;
        
        Photo? photo = get_photo();
        Scaling scaling = get_canvas_scaling();
        
        rotate_button.sensitive = photo != null ? is_rotate_available(photo) : false;
        crop_button.sensitive = photo != null ? CropTool.is_available(photo, scaling) : false;
        redeye_button.sensitive = photo != null ? RedeyeTool.is_available(photo, scaling) : false;
        adjust_button.sensitive = photo != null ? AdjustTool.is_available(photo, scaling) : false;
        enhance_button.sensitive = photo != null ? is_enhance_available(photo) : false;
        
        base.update_actions(selected_count, count);
    }
    
    protected override bool on_shift_pressed(Gdk.EventKey? event) {
        // show quick compare of original only if no tool is in use, the original pixbuf is handy
        if (current_tool == null && !get_ctrl_pressed() && !get_alt_pressed())
            swap_in_original();
        
        return base.on_shift_pressed(event);
    }
    
    protected override bool on_shift_released(Gdk.EventKey? event) {
        if (current_tool == null)
            swap_out_original();
        
        return base.on_shift_released(event);
    }

    protected override bool on_alt_pressed(Gdk.EventKey? event) {
        if (current_tool == null)
            swap_out_original();
        
        return base.on_alt_pressed(event);
    }
    
    protected override bool on_alt_released(Gdk.EventKey? event) {
        if (current_tool == null && get_shift_pressed() && !get_ctrl_pressed())
            swap_in_original();
        
        return base.on_alt_released(event);
    }

    private void swap_in_original() {
        Gdk.Pixbuf? original;

        try {
            original = get_photo().get_master_pixbuf(cache.get_scaling());

            if (original == null)
                return;
        }
        catch (Error e) {
            return;
        }
        
        // store what's currently displayed only for the duration of the shift pressing
        swapped = get_unscaled_pixbuf();

        // save the zoom state and cancel zoom so that the user can see all of the original
        // photo
        if (zoom_slider.get_value() != 0.0) {
            save_zoom_state();
            cancel_zoom();
        }
        
        set_pixbuf(original, get_photo().get_master_dimensions());
    }

    private void swap_out_original() {
        if (swapped != null) {
            set_pixbuf(swapped, get_photo().get_dimensions());
            
            restore_zoom_state();
            update_cursor_for_zoom_context();
            
            // only store swapped once; it'll be set the next on_shift_pressed
            swapped = null;
        }
    }

    private void activate_tool(EditingTool tool) {
        // cancel any zoom -- we don't currently allow tools to be used when an image is zoomed,
        // though we may at some point in the future.
        save_zoom_state();
        cancel_zoom();

        // deactivate current tool ... current implementation is one tool at a time.  In the future,
        // tools may be allowed to be executing at the same time.
        deactivate_tool();
        
        // save current pixbuf to use if user cancels operation
        cancel_editing_pixbuf = get_unscaled_pixbuf();
        
        // see if the tool wants a different pixbuf displayed and what its max dimensions should be
        Gdk.Pixbuf unscaled;
        Dimensions max_dim = get_photo().get_dimensions();
        try {
            unscaled = tool.get_display_pixbuf(get_canvas_scaling(), get_photo(), out max_dim);
        } catch (Error err) {
            warning("%s", err.message);
            set_photo_missing(true);

            // untoggle tool button (usually done after deactivate, but tool never deactivated)
            assert(current_editing_toggle != null);
            current_editing_toggle.active = false;
           
            return;
        }

        if (unscaled != null)
            set_pixbuf(unscaled, max_dim);
        
        // create the PhotoCanvas object for a two-way interface to the tool
        PhotoCanvas photo_canvas = new EditingHostCanvas(this);

        // hook tool into event system and activate it
        current_tool = tool;
        current_tool.activate(photo_canvas);
        
        // if the tool has an auxilliary window, move it properly on the screen
        place_tool_window();

        // repaint entire view, with the tool now hooked in
        repaint();
    }
    
    private void deactivate_tool(Command? command = null, Gdk.Pixbuf? new_pixbuf = null, 
        Dimensions new_max_dim = Dimensions(), bool needs_improvement = false) {
        if (current_tool == null)
            return;

        EditingTool tool = current_tool;
        current_tool = null;
        
        // deactivate with the tool taken out of the hooks
        tool.deactivate();
        tool = null;
        
        // only null the toggle when the tool is completely deactivated; that is, deactive the tool
        // before updating the UI
        current_editing_toggle = null;

        // display the (possibly) new photo
        Gdk.Pixbuf replacement = null;
        if (new_pixbuf != null) {
            replacement = new_pixbuf;
        } else if (cancel_editing_pixbuf != null) {
            replacement = cancel_editing_pixbuf;
            new_max_dim = Dimensions.for_pixbuf(replacement);
            needs_improvement = false;
        } else {
            needs_improvement = true;
        }
        
        if (replacement != null)
            set_pixbuf(replacement, new_max_dim);
        cancel_editing_pixbuf = null;
        
        // if this is a rough pixbuf, schedule an improvement
        if (needs_improvement) {
            pixbuf_dirty = true;
            Idle.add(update_pixbuf);
        }
        
        // execute the tool's command
        if (command != null)
            get_command_manager().execute(command);
    }
    
    // This virtual method is called only when the user double-clicks on the page and no tool
    // is active
    protected virtual bool on_double_click(Gdk.EventButton event) {
        return false;
    }
    
    // Return true to block the DnD handler from activating a drag
    protected override bool on_left_click(Gdk.EventButton event) {
        // report double-click if no tool is active, otherwise all double-clicks are eaten
        if (event.type == Gdk.EventType.2BUTTON_PRESS) {
            if (select_text_mode && current_tool == null && get_zoom_state().is_default()) {
                select_text_paragraph_at((int) event.x, (int) event.y);

                // Swallow the double-click even when it misses text so Select
                // Text mode does not navigate back to the collection.
                return true;
            }

            return (current_tool == null) ? on_double_click(event) : false;
        }

        if (select_text_mode && current_tool == null && get_zoom_state().is_default()) {
            if (!is_inside_pixbuf((int) event.x, (int) event.y))
                return true;

            begin_text_selection((int) event.x, (int) event.y);

            return true;
        }

        if (show_face_overlay && current_tool == null && get_zoom_state().is_default()) {
            FaceDetectionRow? face = face_at_event((int) event.x, (int) event.y);
            if (face != null) {
                execute_face_action(face);
                
                return true;
            }
        }
        
        int x = (int) event.x;
        int y = (int) event.y;

        // if no editing tool, then determine whether we should start a pan operation over the
        // zoomed photo or fall through to the default DnD behavior if we're not zoomed
        if ((current_tool == null) && (zoom_slider.get_value() != 0.0)) {
            zoom_pan_start_point.x = (int) event.x;
            zoom_pan_start_point.y = (int) event.y;
            is_pan_in_progress = true;
            suspend_cursor_hiding();

            return true;
        }

        // default behavior when photo isn't zoomed -- return false to start DnD operation
        if (current_tool == null) {
            return false;
        }

        // only concerned about mouse-downs on the pixbuf ... return true prevents DnD when the
        // user drags outside the displayed photo
        if (!is_inside_pixbuf(x, y))
            return true;

        current_tool.on_left_click(x, y);
        
        // block DnD handlers if tool is enabled
        return true;
    }
    
    protected override bool on_left_released(Gdk.EventButton event) {
        if (selecting_text) {
            finish_text_selection((int) event.x, (int) event.y);

            return true;
        }

        if (is_pan_in_progress) {
            Gdk.Point viewport_center = get_zoom_state().get_viewport_center();
            int delta_x = ((int) event.x) - zoom_pan_start_point.x;
            int delta_y = ((int) event.y) - zoom_pan_start_point.y;
            viewport_center.x -= delta_x;
            viewport_center.y -= delta_y;

            ZoomState zoom_state = ZoomState.pan(get_zoom_state(), viewport_center);
            set_zoom_state(zoom_state);
            zoom_quality_scheduler.cancel();
            get_zoom_buffer().flush_demand_cache(zoom_state);
            repaint();

            is_pan_in_progress = false;
            restore_cursor_hiding();
        }

        // report all releases, as it's possible the user click and dragged from inside the
        // pixbuf to the gutters
        if (current_tool != null)
            current_tool.on_left_released((int) event.x, (int) event.y);
        
        return false;
    }
    
    protected override bool on_right_click(Gdk.EventButton event) {
        return on_context_buttonpress(event);
    }
    
    private void on_photos_altered(Gee.Map<DataObject, Alteration> map) {
        if (!map.has_key(get_photo()))
            return;
        
        pixbuf_dirty = true;
        
        // if transformed, want to prefetch the original pixbuf for this photo, but after the
        // signal is completed as PixbufCache may remove it in this round of fired signals
        if (get_photo().has_transformations())
            Idle.add(on_fetch_original);
        
        update_actions(get_view().get_selected_count(), get_view().get_count());
    }
    
    private void on_view_contents_ordering_altered() {
        refresh_caches("on_view_contents_ordering_altered");
    }
    
    private bool on_fetch_original() {
        if (has_photo())
            master_cache.prefetch(get_photo(), BackgroundJob.JobPriority.LOW);
        
        return false;
    }
    
    private bool is_panning_possible() {
        // panning is impossible if all the content to be drawn completely fits on the drawing
        // canvas
        Dimensions content_dim = {0};
        content_dim.width = get_zoom_state().get_zoomed_width();
        content_dim.height = get_zoom_state().get_zoomed_height();
        Dimensions canvas_dim = get_surface_dim();

        return (!(canvas_dim.width >= content_dim.width && canvas_dim.height >= content_dim.height));
    }
    
    private void update_cursor_for_zoom_context() {
        if (select_text_mode && get_zoom_state().is_default()) {
            set_page_cursor(Gdk.CursorType.CROSSHAIR);

            return;
        }

        if (is_panning_possible())
            set_page_cursor(Gdk.CursorType.FLEUR);
        else
            set_page_cursor(Gdk.CursorType.LEFT_PTR);
    }
    
    // Return true to block the DnD handler from activating a drag
    protected override bool on_motion(Gdk.EventMotion event, int x, int y, Gdk.ModifierType mask) {
        if (current_tool != null) {
            current_tool.on_motion(x, y, mask);
            return true;
        }

        if (selecting_text) {
            update_text_selection_rect(x, y);
            update_selected_text_lines();
            repaint();

            return true;
        }

        update_cursor_for_zoom_context();
        
        if (is_pan_in_progress) {
            int delta_x = ((int) event.x) - zoom_pan_start_point.x;
            int delta_y = ((int) event.y) - zoom_pan_start_point.y;

            Gdk.Point viewport_center = get_zoom_state().get_viewport_center();
            viewport_center.x -= delta_x;
            viewport_center.y -= delta_y;

            ZoomState zoom_state = ZoomState.pan(get_zoom_state(), viewport_center);

            on_interactive_zoom(zoom_state);
            schedule_zoom_quality_repaint();
            return true;
        }
        
        return base.on_motion(event, x, y, mask);
    }
    
    private void track_tool_window() {
        // if editing tool window is present and the user hasn't touched it, it moves with the window
        if (current_tool != null) {
            EditingToolWindow tool_window = current_tool.get_tool_window();
            if (tool_window != null && !tool_window.has_user_moved())
                place_tool_window();
        }
    }
    
    protected override void on_move(Gdk.Rectangle rect) {
        track_tool_window();
        
        base.on_move(rect);
    }
    
    private bool on_keyboard_pan_event(Gdk.EventKey event) {
        ZoomState current_zoom_state = get_zoom_state();
        Gdk.Point viewport_center = current_zoom_state.get_viewport_center();

        switch (Gdk.keyval_name(event.keyval)) {
            case "Left":
            case "KP_Left":
            case "KP_4":
                viewport_center.x -= PAN_INCREMENT_SIZE;
            break;
            
            case "Right":
            case "KP_Right":
            case "KP_6":
                viewport_center.x += PAN_INCREMENT_SIZE;
            break;

            case "Down":
            case "KP_Down":
            case "KP_2":
                viewport_center.y += PAN_INCREMENT_SIZE;
            break;
            
            case "Up":
            case "KP_Up":
            case "KP_8":
                viewport_center.y -= PAN_INCREMENT_SIZE;
            break;
            
            default:
                return false;
        }

        ZoomState new_zoom_state = ZoomState.pan(current_zoom_state, viewport_center);
        set_zoom_state(new_zoom_state);
        on_interactive_zoom(new_zoom_state);
        schedule_zoom_quality_repaint();

        return true;
    }
    
    public override bool key_press_event(Gdk.EventKey event) {
        if (select_text_mode) {
            string? key_name = Gdk.keyval_name(event.keyval);
            if (key_name == "Escape") {
                Gtk.ToggleAction? action = get_action("SelectText") as Gtk.ToggleAction;
                if (action != null)
                    action.set_active(false);
                else
                    set_select_text_mode(false);

                return true;
            }

            if ((key_name == "c" || key_name == "C")
                && (event.state & Gdk.ModifierType.CONTROL_MASK) != 0
                && text_selection_text != "") {
                copy_text_to_clipboard(text_selection_text);

                return true;
            }
        }

        // editing tool gets first crack at the keypress
        if (current_tool != null) {
            if (current_tool.on_keypress(event))
                return true;
        }
        
        // if panning is possible, the pan handler (on MUNI?) gets second crack at the keypress
        if (is_panning_possible()) {
            if (on_keyboard_pan_event(event))
                return true;
        }

        // if the user pressed the "0", "1" or "2" keys then handle the event as if were
        // directed at the zoom slider ("0", "1" and "2" are hotkeys that jump to preset
        // zoom levels
        if (on_zoom_slider_key_press(event))
            return true;
        
        // if the user holds the arrow keys down, we will receive a steady stream of key press
        // events for an operation that isn't designed for a rapid succession of output ... 
        // we staunch the supply of new photos to under a quarter second (#533)
        bool nav_ok = (event.time - last_nav_key) > KEY_REPEAT_INTERVAL_MSEC;
        
        bool handled = true;
        
        switch (Gdk.keyval_name(event.keyval)) {
            case "Left":
            case "KP_Left":
            case "BackSpace":
                if (nav_ok) {
                    on_previous_photo();
                    last_nav_key = event.time;
                }
            break;
            
            case "Right":
            case "KP_Right":
            case "space":
                if (nav_ok) {
                    on_next_photo();
                    last_nav_key = event.time;
                }
            break;

            // this block is only here to prevent base from moving focus to toolbar
            case "Down":
            case "KP_Down":
                ;
            break;
            
            case "equal":
            case "plus":
            case "KP_Add":
                activate_action("IncreaseSize");
            break;
            
            // underscore is the keysym generated by SHIFT-[minus sign] -- this means zoom out
            case "minus":
            case "underscore":
            case "KP_Subtract":
                activate_action("DecreaseSize");
            break;
            
            default:
                handled = false;
            break;
        }
        
        if (handled)
            return true;

        return (base.key_press_event != null) ? base.key_press_event(event) : true;
    }
    
    protected override void new_surface(Cairo.Context default_ctx, Dimensions dim) {
        // if tool is open, update its canvas object
        if (current_tool != null)
            current_tool.canvas.set_surface(default_ctx, dim);
    }
    
    protected override void updated_pixbuf(Gdk.Pixbuf pixbuf, SinglePhotoPage.UpdateReason reason, 
        Dimensions old_dim) {
        // only purpose here is to inform editing tool of change and drop the cancelled
        // pixbuf, which is now sized incorrectly
        if (current_tool != null && reason != SinglePhotoPage.UpdateReason.QUALITY_IMPROVEMENT) {
            current_tool.canvas.resized_pixbuf(old_dim, pixbuf, get_scaled_pixbuf_position());
            cancel_editing_pixbuf = null;
        }
    }
    
    protected virtual Gdk.Pixbuf? get_bottom_left_trinket(int scale) {
        return null;
    }
    
    protected virtual Gdk.Pixbuf? get_top_left_trinket(int scale) {
        return null;
    }
    
    protected virtual Gdk.Pixbuf? get_top_right_trinket(int scale) {
        return null;
    }
    
    protected virtual Gdk.Pixbuf? get_bottom_right_trinket(int scale) {
        return null;
    }
    
    protected override void paint(Cairo.Context ctx, Dimensions ctx_dim) {
        if (current_tool != null) {
            current_tool.paint(ctx);
            
            return;
        }
        
        if (photo_missing && has_photo()) {
            Gdk.cairo_set_source_color(ctx, canvas.style.black);
            ctx.rectangle(0, 0, get_surface_dim().width, get_surface_dim().height);
            ctx.fill();
            ctx.paint();
            draw_message(_("Photo source file missing: %s").printf(get_photo().get_file().get_path()));
            return;
        }
        
        base.paint(ctx, ctx_dim);
        
        if (!get_zoom_state().is_default())
            return;
        
        Gdk.Rectangle scaled_rect = get_scaled_pixbuf_position();
        
        if (show_face_overlay)
            paint_face_overlay(ctx, scaled_rect);
        
        if (show_text_overlay)
            paint_text_overlay(ctx, scaled_rect);

        if (select_text_mode)
            paint_text_selection(ctx, scaled_rect);
        
        // paint trinkets last
        
        Gdk.Pixbuf? trinket = get_bottom_left_trinket(TRINKET_SCALE);
        if (trinket != null) {
            int x = scaled_rect.x + TRINKET_PADDING;
            int y = scaled_rect.y + scaled_rect.height - trinket.height - TRINKET_PADDING;
            Gdk.cairo_set_source_pixbuf(ctx, trinket, x, y);
            ctx.rectangle(x, y, trinket.width, trinket.height);
            ctx.fill();
        }
        
        trinket = get_top_left_trinket(TRINKET_SCALE);
        if (trinket != null) {
            int x = scaled_rect.x + TRINKET_PADDING;
            int y = scaled_rect.y + TRINKET_PADDING;
            Gdk.cairo_set_source_pixbuf(ctx, trinket, x, y);
            ctx.rectangle(x, y, trinket.width, trinket.height);
            ctx.fill();
        }
        
        trinket = get_top_right_trinket(TRINKET_SCALE);
        if (trinket != null) {
            int x = scaled_rect.x + scaled_rect.width - trinket.width - TRINKET_PADDING;
            int y = scaled_rect.y + TRINKET_PADDING;
            Gdk.cairo_set_source_pixbuf(ctx, trinket, x, y);
            ctx.rectangle(x, y, trinket.width, trinket.height);
            ctx.fill();
        }
        
        trinket = get_bottom_right_trinket(TRINKET_SCALE);
        if (trinket != null) {
            int x = scaled_rect.x + scaled_rect.width - trinket.width - TRINKET_PADDING;
            int y = scaled_rect.y + scaled_rect.height - trinket.height - TRINKET_PADDING;
            Gdk.cairo_set_source_pixbuf(ctx, trinket, x, y);
            ctx.rectangle(x, y, trinket.width, trinket.height);
            ctx.fill();
        }
    }
    
    private void paint_face_overlay(Cairo.Context ctx, Gdk.Rectangle scaled_rect) {
        if (!has_photo())
            return;
        
        load_faces(get_photo());
        if (cached_faces.size == 0)
            return;
        
        ctx.save();
        ctx.set_source_rgba(1.0, 0.65, 0.1, 0.95);
        ctx.set_line_width(1.5);
        
        foreach (FaceDetectionRow face in cached_faces) {
            double nx, ny, nw, nh;
            if (!get_face_display_box(get_photo(), face, out nx, out ny, out nw, out nh))
                continue;
            
            double x = scaled_rect.x + nx * scaled_rect.width;
            double y = scaled_rect.y + ny * scaled_rect.height;
            double width = nw * scaled_rect.width;
            double height = nh * scaled_rect.height;
            if (width <= 1.0 || height <= 1.0)
                continue;
            
            double radius = ((width < height) ? width : height).clamp(2.0, 6.0) / 2.0;
            ctx.new_path();
            ctx.move_to(x + radius, y);
            ctx.line_to(x + width - radius, y);
            ctx.arc(x + width - radius, y + radius, radius,
                -Math.PI / 2.0, 0.0);
            ctx.line_to(x + width, y + height - radius);
            ctx.arc(x + width - radius, y + height - radius, radius,
                0.0, Math.PI / 2.0);
            ctx.line_to(x + radius, y + height);
            ctx.arc(x + radius, y + height - radius, radius,
                Math.PI / 2.0, Math.PI);
            ctx.line_to(x, y + radius);
            ctx.arc(x + radius, y + radius, radius, Math.PI, Math.PI * 1.5);
            ctx.close_path();
            ctx.stroke();
            
            string? name = cached_face_names.get(face.id.to_string());
            if (!is_string_empty(name)) {
                Pango.Layout layout = AppWindow.get_instance().create_pango_layout(null);
                layout.set_markup("<span size=\"small\">%s</span>".printf(
                    guarded_markup_escape_text(name)), -1);
                int text_width, text_height;
                layout.get_pixel_size(out text_width, out text_height);
                double text_y = y + height + 3.0;
                if (text_y + text_height > scaled_rect.y + scaled_rect.height)
                    text_y = y + height - text_height - 3.0;
                ctx.move_to(x, text_y);
                Pango.cairo_show_layout(ctx, layout);
            }
        }
        
        ctx.restore();
    }
    
    private FaceDetectionRow? face_at_event(int x, int y) {
        if (!has_photo())
            return null;
        
        load_faces(get_photo());
        Gdk.Rectangle rect = get_scaled_pixbuf_position();
        if (rect.width <= 0 || rect.height <= 0)
            return null;
        
        double nx = (double) (x - rect.x) / rect.width;
        double ny = (double) (y - rect.y) / rect.height;
        if (nx < 0.0 || nx > 1.0 || ny < 0.0 || ny > 1.0)
            return null;
        
        foreach (FaceDetectionRow face in cached_faces) {
            double bx, by, bw, bh;
            if (!get_face_display_box(get_photo(), face, out bx, out by, out bw, out bh))
                continue;
            
            if (nx >= bx && nx <= bx + bw && ny >= by && ny <= by + bh)
                return face;
        }
        
        return null;
    }
    
    private void execute_face_action(FaceDetectionRow face) {
        People.FaceActionDialog dialog = new People.FaceActionDialog(face);
        dialog.run();

        switch (dialog.action) {
            case People.FaceActionKind.ASSIGN_EXISTING:
                AppWindow.get_command_manager().execute(
                    new People.AssignFaceToPersonCommand(face.id,
                        dialog.selected_person_id));
            break;

            case People.FaceActionKind.CREATE_NEW:
                AppWindow.get_command_manager().execute(
                    new People.FaceNamingCommand(face.id, dialog.entered_name));
            break;

            case People.FaceActionKind.REMOVE_FROM_PERSON:
                AppWindow.get_command_manager().execute(
                    new People.RemoveFaceFromPersonCommand(face.id,
                        face.person_id));
            break;

            case People.FaceActionKind.RENAME_PERSON:
                PersonRow? person = PersonTable.get_instance().get_person(
                    face.person_id);
                People.PersonNameDialog rename_dialog =
                    new People.PersonNameDialog((person != null) ? person.name : null);
                string? name = rename_dialog.execute();
                if (name != null) {
                    AppWindow.get_command_manager().execute(
                        new People.RenamePersonCommand(face.person_id, name));
                }
            break;

            case People.FaceActionKind.REJECT_FACE:
                AppWindow.get_command_manager().execute(
                    new People.RejectFaceCommand(face.id));
            break;

            default:
            break;
        }
    }

    private bool get_face_display_box(Photo photo, FaceDetectionRow face,
        out double x, out double y, out double width, out double height) {
        x = y = width = height = 0.0;
        
        Dimensions master = photo.get_master_dimensions();
        if (master.width <= 0 || master.height <= 0)
            return false;
        
        int left = (int) Math.round(face.x * master.width);
        int top = (int) Math.round(face.y * master.height);
        int right = left + (int) Math.round(face.width * master.width) - 1;
        int bottom = top + (int) Math.round(face.height * master.height) - 1;
        Box master_box = new Box(left, top, right, bottom);
        Box display_box;
        if (!photo.master_to_display_box(master_box, out display_box))
            return false;
        
        Dimensions displayed = photo.get_dimensions();
        if (displayed.width <= 0 || displayed.height <= 0)
            return false;
        
        x = (double) display_box.left / displayed.width;
        y = (double) display_box.top / displayed.height;
        width = (double) (display_box.right - display_box.left) / displayed.width;
        height = (double) (display_box.bottom - display_box.top) / displayed.height;
        
        return width > 0.0 && height > 0.0;
    }
    
    private void on_faces_indexed() {
        cached_face_photo_id = -1;
        cached_face_names.clear();
        
        Gtk.Action? action = get_action("ShowFaceOverlay");
        if (action != null && has_photo()) {
            bool has_faces = FaceDetectionTable.get_instance().count_for_photo(
                get_photo().get_photo_id()) > 0;
            action.set_visible(has_faces);
            action.set_sensitive(has_faces);
        }
        
        if (show_face_overlay)
            repaint();
    }
    
    private void load_faces(Photo photo) {
        int64 photo_id = photo.get_photo_id().id;
        if (photo_id == cached_face_photo_id)
            return;
        
        cached_face_photo_id = photo_id;
        cached_faces = FaceDetectionTable.get_instance().get_for_photo(photo.get_photo_id());
        // Rejected detections stay in the database for undo/rescan protection
        // but are not drawn or clickable.
        for (int ctr = cached_faces.size - 1; ctr >= 0; ctr--) {
            if (cached_faces[ctr].state == FaceState.REJECTED)
                cached_faces.remove_at(ctr);
        }
        cached_face_names.clear();
        foreach (FaceDetectionRow face in cached_faces) {
            if (face.person_id < 0)
                continue;
            
            PersonRow? person = PersonTable.get_instance().get_person(face.person_id);
            if (person != null && !is_string_empty(person.name))
                cached_face_names.set(face.id.to_string(), person.name);
        }

    }
    
    protected void on_show_face_overlay(Gtk.Action action) {
        set_face_overlay(((Gtk.ToggleAction) action).active);
    }
    
    public void set_face_overlay(bool active) {
        if (show_face_overlay == active)
            return;
        
        show_face_overlay = active;
        Config.get_instance().set_show_face_boxes(active);
        repaint();
    }
    
    // ---------------------------------------------------------------------
    // Recognized-text panel
    // ---------------------------------------------------------------------
    
    protected void on_show_photo_text(Gtk.Action action) {
        set_photo_text_visible(((Gtk.ToggleAction) action).active);
    }
    
    public void set_photo_text_visible(bool visible) {
        if (show_photo_text == visible && photo_text_panel != null)
            return;
        
        show_photo_text = visible;
        Config.get_instance().set_show_photo_text(visible);
        
        Gtk.ToggleAction? action = get_action("ShowPhotoText") as Gtk.ToggleAction;
        if (action != null && action.active != visible)
            action.set_active(visible);
        
        if (visible) {
            ensure_photo_text_panel();
            set_side_panel(photo_text_panel);
            update_photo_text_panel();
        } else {
            set_side_panel(null);
        }
    }
    
    private void ensure_photo_text_panel() {
        if (photo_text_panel != null)
            return;
        
        Gtk.VBox panel = new Gtk.VBox(false, 6);
        panel.set_border_width(8);
        panel.set_size_request(340, -1);
        
        Gtk.Label heading = new Gtk.Label(null);
        heading.set_markup("<b>%s</b>".printf(guarded_markup_escape_text(
            _("Recognized Text"))));
        heading.set_alignment(0, 0.5f);
        panel.pack_start(heading, false, false, 0);
        
        photo_text_provider = new Gtk.Label("");
        photo_text_provider.set_alignment(0, 0.5f);
        photo_text_provider.set_line_wrap(true);
        panel.pack_start(photo_text_provider, false, false, 0);
        
        photo_text_meta = new Gtk.Label("");
        photo_text_meta.set_alignment(0, 0.5f);
        photo_text_meta.set_line_wrap(true);
        panel.pack_start(photo_text_meta, false, false, 0);
        
        photo_text_status = new Gtk.Label("");
        photo_text_status.set_alignment(0, 0.5f);
        photo_text_status.set_line_wrap(true);
        panel.pack_start(photo_text_status, false, false, 0);
        
        photo_text_paragraph_box = new Gtk.VBox(false, 6);
        
        photo_text_scroller = new Gtk.ScrolledWindow(null, null);
        photo_text_scroller.set_policy(Gtk.PolicyType.AUTOMATIC, Gtk.PolicyType.AUTOMATIC);
        photo_text_scroller.set_shadow_type(Gtk.ShadowType.IN);
        photo_text_scroller.add_with_viewport(photo_text_paragraph_box);
        panel.pack_start(photo_text_scroller, true, true, 0);
        
        Gtk.HBox buttons = new Gtk.HBox(false, 6);
        
        photo_text_copy_all = new Gtk.Button.with_mnemonic(_("Copy _All"));
        photo_text_copy_all.clicked.connect(on_copy_all_text);
        buttons.pack_start(photo_text_copy_all, false, false, 0);
        
        Gtk.Button export_text = new Gtk.Button.with_mnemonic(_("_Export..."));
        export_text.clicked.connect(on_export_text);
        buttons.pack_start(export_text, false, false, 0);
        
        photo_text_rerun = new Gtk.Button.with_mnemonic(_("_Re-run"));
        photo_text_rerun.clicked.connect(on_rerun_ocr);
        buttons.pack_start(photo_text_rerun, false, false, 0);
        
        photo_text_boxes = new Gtk.ToggleButton.with_mnemonic(_("Show _Boxes"));
        photo_text_boxes.active = show_text_overlay;
        photo_text_boxes.toggled.connect(on_toggle_text_boxes);
        buttons.pack_start(photo_text_boxes, false, false, 0);
        
        panel.pack_start(buttons, false, false, 0);
        
        photo_text_panel = panel;
        photo_text_panel.show_all();
    }
    
    private void invalidate_text_caches() {
        cached_text_photo_id = -1;
        cached_text_engine_key = "";
        cached_text_lines.clear();
    }
    
    private void on_ocr_photo_changed(int64 photo_id) {
        if (!has_photo() || get_photo().get_photo_id().id != photo_id)
            return;

        invalidate_text_caches();
        if (photo_text_panel != null)
            update_photo_text_panel(true);
        if (show_text_overlay)
            repaint();
    }

    private void on_ocr_index_reset() {
        invalidate_text_caches();

        if (photo_text_panel != null)
            update_photo_text_panel(true);

        if (show_text_overlay)
            repaint();
    }
    
    private void on_config_double_changed(string path, double value) {
        if (path != "/apps/shotbetter/analysis/ocr/min_confidence")
            return;
        
        invalidate_text_caches();
        if (photo_text_panel != null)
            update_photo_text_panel(true);
        if (show_text_overlay || select_text_mode)
            repaint();
    }
    
    private void on_ocr_status_changed(int64 photo_id, Analysis.OcrStatus status) {
        if (photo_text_panel == null || !has_photo())
            return;
        
        if (photo_id != get_photo().get_photo_id().id)
            return;
        
        if (status == Analysis.OcrStatus.RUNNING) {
            photo_text_status.set_text(_("Recognizing text..."));
            photo_text_rerun.set_sensitive(false);
        } else if (status == Analysis.OcrStatus.QUEUED) {
            photo_text_status.set_text(_("Waiting to recognize text..."));
            photo_text_rerun.set_sensitive(false);
        } else {
            photo_text_rerun.set_sensitive(true);
        }
    }
    
    private void on_ocr_pluggable_activation(Spit.Pluggable pluggable, bool enabled) {
        invalidate_text_caches();
        
        if (photo_text_panel != null)
            update_photo_text_panel(true);
        
        if (show_text_overlay)
            repaint();
    }

    private static void append_text_paragraph(Gee.ArrayList<string> target,
        StringBuilder paragraph) {
        if (paragraph.len == 0)
            return;

        string text = paragraph.str.strip();
        if (text == "")
            return;

        target.add(text);
    }

    private void add_text_paragraph_row(string text) {
        Gtk.HBox row = new Gtk.HBox(false, 4);
        Gtk.Label label = new Gtk.Label(text);
        label.set_selectable(true);
        label.set_line_wrap(true);
        label.set_alignment(0, 0);
        label.set_justify(Gtk.Justification.LEFT);
        row.pack_start(label, true, true, 0);

        Gtk.Button copy = new Gtk.Button.with_mnemonic(_("Cop_y"));
        copy.clicked.connect(() => copy_text_to_clipboard(text));
        row.pack_start(copy, false, false, 0);

        photo_text_paragraph_box.pack_start(row, false, false, 0);
        row.show_all();
    }

    private void replace_text_paragraphs(Gee.ArrayList<string> new_paragraphs,
        bool preserve_scroll) {
        bool same = new_paragraphs.size == photo_text_paragraphs.size;
        if (same) {
            for (int i = 0; i < new_paragraphs.size; i++) {
                if (new_paragraphs.get(i) != photo_text_paragraphs.get(i)) {
                    same = false;

                    break;
                }
            }
        }

        if (!same) {
            GLib.List<weak Gtk.Widget> children =
                photo_text_paragraph_box.get_children();
            foreach (Gtk.Widget child in children)
                photo_text_paragraph_box.remove(child);

            photo_text_paragraphs.clear();
            foreach (string text in new_paragraphs) {
                photo_text_paragraphs.add(text);
                add_text_paragraph_row(text);
            }
        }

        if (photo_text_scroller == null)
            return;

        if (preserve_scroll) {
            photo_text_viewport.restore();
            photo_text_viewport.restore_deferred();
        } else {
            ViewState.set_adjustment_value(photo_text_scroller.get_vadjustment(), 0.0);
        }
    }
    
    private void update_photo_text_panel(bool preserve_scroll = false) {
        if (photo_text_panel == null)
            return;

        if (preserve_scroll && photo_text_scroller != null) {
            photo_text_viewport.capture(null, photo_text_scroller.get_vadjustment());
        } else {
            photo_text_viewport.capture(null, null);
        }

        Gee.ArrayList<string> new_paragraphs = new Gee.ArrayList<string>();
        
        if (!has_photo()) {
            photo_text_provider.set_text("");
            photo_text_meta.set_text("");
            photo_text_status.set_text(_("No photo selected."));
            photo_text_copy_all.set_sensitive(false);
            photo_text_rerun.set_sensitive(false);
            replace_text_paragraphs(new_paragraphs, preserve_scroll);
            
            return;
        }
        
        Photo photo = get_photo();
        
        Spit.MediaAnalysis.Descriptor? descriptor =
            Analysis.OcrIndexer.get_instance().get_active_descriptor();
        string? engine_key = Analysis.OcrIndexer.get_instance().get_active_engine_key();
        
        if (descriptor == null || engine_key == null) {
            photo_text_provider.set_text(_("No OCR engine is enabled."));
            photo_text_meta.set_text("");
            photo_text_status.set_text(
                _("Enable an OCR plugin in Preferences > Plugins to recognize text."));
            photo_text_copy_all.set_sensitive(false);
            photo_text_rerun.set_sensitive(false);
            replace_text_paragraphs(new_paragraphs, preserve_scroll);
            
            return;
        }
        
        photo_text_provider.set_text(_("Engine: %s").printf(
            descriptor.get_pluggable_name()));
        
        Gee.List<OcrLineRow> lines = OcrLineTable.get_instance().get_for_photo(
            photo.get_photo_id(), engine_key,
            Config.get_instance().get_ocr_min_confidence());
        
        bool scanned = OcrScanTable.get_instance().is_scanned(photo.get_photo_id(),
            engine_key);
        
        if (lines.size == 0) {
            photo_text_meta.set_text("");
            photo_text_status.set_text(scanned
                ? _("No text was found in this photo.")
                : _("This photo has not been recognized yet."));
            photo_text_copy_all.set_sensitive(false);
            photo_text_rerun.set_sensitive(
                Analysis.OcrIndexer.get_instance().get_status(photo.get_photo_id().id)
                != Analysis.OcrStatus.RUNNING);
            replace_text_paragraphs(new_paragraphs, preserve_scroll);
            
            return;
        }
        
        double confidence_sum = 0.0;
        int confidence_count = 0;
        string? language = null;
        StringBuilder paragraph = new StringBuilder();
        int current_block = int.MIN;
        int current_paragraph = int.MIN;
        
        foreach (OcrLineRow line in lines) {
            if (line.block_index != current_block
                || line.paragraph_index != current_paragraph) {
                append_text_paragraph(new_paragraphs, paragraph);
                paragraph = new StringBuilder();
                current_block = line.block_index;
                current_paragraph = line.paragraph_index;
            }
            
            if (is_string_empty(line.text))
                continue;
            
            if (paragraph.len > 0)
                paragraph.append_c('\n');
            paragraph.append(line.text);
            
            confidence_sum += line.confidence;
            confidence_count++;
            if (language == null && line.language != null && line.language != "")
                language = line.language;
        }
        append_text_paragraph(new_paragraphs, paragraph);
        
        double confidence = (confidence_count > 0)
            ? confidence_sum / (double) confidence_count : 0.0;
        
        photo_text_meta.set_text(
            _("%d paragraph(s), %d%% confidence, language %s").printf(
            new_paragraphs.size, (int) Math.round(confidence * 100.0),
            (language != null) ? language : _("unknown")));
        
        photo_text_status.set_text("");
        photo_text_copy_all.set_sensitive(new_paragraphs.size > 0);
        photo_text_rerun.set_sensitive(true);
        replace_text_paragraphs(new_paragraphs, preserve_scroll);
    }
    
    private void copy_text_to_clipboard(string text) {
        Gtk.Clipboard clipboard = Gtk.Clipboard.get(Gdk.SELECTION_CLIPBOARD);
        clipboard.set_text(text, -1);
        clipboard.store();
    }
    
    private void on_copy_all_text() {
        if (photo_text_paragraphs.size == 0) {
            if (photo_text_status != null)
                photo_text_status.set_text(_("No text has been recognized for this photo."));
            return;
        }
        
        copy_text_to_clipboard(Analysis.OcrText.format_paragraphs(photo_text_paragraphs));
    }
    
    private void on_export_text() {
        if (!has_photo() || photo_text_paragraphs.size == 0)
            return;
        
        string builder = Analysis.OcrText.format_paragraphs(photo_text_paragraphs);
        
        Gtk.FileChooserDialog chooser = new Gtk.FileChooserDialog(
            _("Export Recognized Text"), get_container(), Gtk.FileChooserAction.SAVE,
            Gtk.Stock.CANCEL, Gtk.ResponseType.CANCEL,
            Gtk.Stock.SAVE, Gtk.ResponseType.ACCEPT);
        chooser.set_do_overwrite_confirmation(true);
        chooser.set_current_name("%s-text.txt".printf(get_photo().get_name()));
        
        if (chooser.run() == Gtk.ResponseType.ACCEPT) {
            try {
                FileUtils.set_contents_full(chooser.get_filename(), builder, -1,
                    FileSetContentsFlags.CONSISTENT, 0644);
                if (photo_text_status != null)
                    photo_text_status.set_text(_("Recognized text exported."));
            } catch (Error err) {
                if (photo_text_status != null)
                    photo_text_status.set_text(_("Unable to export text: %s").printf(
                        err.message));
            }
        }
        
        chooser.destroy();
    }
    
    private void on_rerun_ocr() {
        recognize_current_photo();
    }
    
    private void on_toggle_text_boxes(Gtk.ToggleButton button) {
        show_text_overlay = button.active;
        Config.get_instance().set_show_ocr_boxes(show_text_overlay);
        invalidate_text_caches();
        repaint();
    }
    
    // ---------------------------------------------------------------------
    // OCR box overlay
    // ---------------------------------------------------------------------
    
    private void load_text_lines(Photo photo) {
        string? engine_key = Analysis.OcrIndexer.get_instance().get_active_engine_key();
        int64 photo_id = photo.get_photo_id().id;
        
        if (photo_id == cached_text_photo_id
            && (engine_key ?? "") == cached_text_engine_key)
            return;
        
        cached_text_photo_id = photo_id;
        cached_text_engine_key = (engine_key != null) ? engine_key : "";
        cached_text_lines.clear();
        
        if (engine_key != null)
            cached_text_lines = OcrLineTable.get_instance().get_for_photo(
                photo.get_photo_id(), engine_key,
                Config.get_instance().get_ocr_min_confidence());
    }
    
    private void paint_text_overlay(Cairo.Context ctx, Gdk.Rectangle scaled_rect) {
        if (!has_photo())
            return;
        
        load_text_lines(get_photo());
        if (cached_text_lines.size == 0)
            return;
        
        ctx.save();
        ctx.set_source_rgba(0.15, 0.75, 0.95, 0.9);
        ctx.set_line_width(1.5);
        
        string? raw_query = LibraryWindow.get_app().get_search_text();
        ContentSearch.SearchQuery? search_query = !is_string_empty(raw_query)
            ? ContentSearch.SearchQuery.parse(raw_query) : null;
        
        foreach (OcrLineRow line in cached_text_lines) {
            double nx, ny, nw, nh;
            if (!get_text_display_box(get_photo(), line, out nx, out ny, out nw, out nh))
                continue;
            
            double x = scaled_rect.x + nx * scaled_rect.width;
            double y = scaled_rect.y + ny * scaled_rect.height;
            double width = nw * scaled_rect.width;
            double height = nh * scaled_rect.height;
            if (width <= 1.0 || height <= 1.0)
                continue;
            
            bool matched = (search_query != null)
                && line_matches_search(line, search_query);
            if (matched) {
                ctx.set_source_rgba(1.0, 0.78, 0.15, 0.25);
                ctx.rectangle(x, y, width, height);
                ctx.fill_preserve();
                ctx.set_source_rgba(1.0, 0.7, 0.1, 0.95);
                ctx.set_line_width(2.0);
            } else {
                ctx.set_source_rgba(0.15, 0.75, 0.95, 0.9);
                ctx.set_line_width(1.5);
            }
            
            ctx.rectangle(x, y, width, height);
            ctx.stroke();
        }
        
        ctx.restore();
    }
    
    private static bool line_matches_search(OcrLineRow line,
        ContentSearch.SearchQuery query) {
        string text = line.text.down();
        if (text == "")
            return false;
        
        foreach (ContentSearch.SearchTerm term in query.terms) {
            if (term.source == ContentSearch.SearchTermSource.LABEL)
                continue;
            
            if (term.text != "" && text.contains(term.text))
                return true;
        }
        
        return false;
    }
    
    /**
     * Maps an OCR line box to the currently displayed pixbuf.  Stored boxes are
     * normalized in the orientation used at scan time; the current crop is
     * applied here so cropped photos still line up.  Re-run recognition after
     * rotating a photo if the boxes no longer match.
     */
    private bool get_text_display_box(Photo photo, OcrLineRow line,
        out double x, out double y, out double width, out double height) {
        x = y = width = height = 0.0;
        
        Dimensions raw = photo.get_raw_dimensions();
        if (raw.width <= 0 || raw.height <= 0)
            return false;
        
        Dimensions oriented = photo.get_orientation().rotate_dimensions(raw);
        if (oriented.width <= 0 || oriented.height <= 0)
            return false;
        
        Dimensions displayed = photo.get_dimensions();
        if (displayed.width <= 0 || displayed.height <= 0)
            return false;
        
        double left = line.x * oriented.width;
        double top = line.y * oriented.height;
        double box_width = line.width * oriented.width;
        double box_height = line.height * oriented.height;
        
        Box crop;
        if (photo.get_crop(out crop)) {
            left -= crop.left;
            top -= crop.top;
        }
        
        x = left / displayed.width;
        y = top / displayed.height;
        width = box_width / displayed.width;
        height = box_height / displayed.height;
        
        return width > 0.0 && height > 0.0;
    }
    
    // ---------------------------------------------------------------------
    // Select Text mode
    // ---------------------------------------------------------------------

    protected void on_select_text_mode(Gtk.Action action) {
        set_select_text_mode(((Gtk.ToggleAction) action).active);
    }

    public void set_select_text_mode(bool active) {
        if (select_text_mode == active)
            return;

        select_text_mode = active;

        Gtk.ToggleAction? action = get_action("SelectText") as Gtk.ToggleAction;
        if (action != null && action.active != active)
            action.set_active(active);

        if (!active) {
            clear_text_selection(true);
            update_cursor_for_zoom_context();
        } else {
            set_page_cursor(Gdk.CursorType.CROSSHAIR);
        }

        repaint();
    }

    private void begin_text_selection(int x, int y) {
        cancel_crop_ocr();
        selected_text_lines.clear();
        text_selection_text = "";

        text_selection_start.x = x;
        text_selection_start.y = y;
        text_selection_anchor.x = x;
        text_selection_anchor.y = y;
        update_text_selection_rect(x, y);

        selecting_text = true;
        hide_text_selection_popup();
        suspend_cursor_hiding();
        repaint();
    }

    private void update_text_selection_rect(int x, int y) {
        text_selection_rect.x = text_selection_start.x;
        text_selection_rect.y = text_selection_start.y;
        text_selection_rect.width = x - text_selection_start.x;
        text_selection_rect.height = y - text_selection_start.y;
    }

    private void finish_text_selection(int x, int y) {
        update_text_selection_rect(x, y);
        selecting_text = false;
        restore_cursor_hiding();

        Gdk.Rectangle bounds = get_text_selection_bounds();
        if (bounds.width < 6 || bounds.height < 6) {
            clear_text_selection(false);
            repaint();

            return;
        }

        update_selected_text_lines();
        if (selected_text_lines.size > 0) {
            build_selected_text();
            show_text_selection_popup();
        } else {
            start_crop_ocr(bounds);
        }

        repaint();
    }

    private void clear_text_selection(bool hide_popup) {
        cancel_crop_ocr();
        selecting_text = false;
        selected_text_lines.clear();
        text_selection_text = "";
        text_selection_rect.x = 0;
        text_selection_rect.y = 0;
        text_selection_rect.width = 0;
        text_selection_rect.height = 0;

        if (hide_popup)
            hide_text_selection_popup();
    }

    private void cancel_crop_ocr() {
        text_selection_generation++;

        if (crop_ocr_job != null) {
            crop_ocr_job.cancel();
            crop_ocr_job = null;
        }
    }

    private static Gdk.Rectangle normalize_selection_rect(Gdk.Rectangle rect) {
        Gdk.Rectangle result = { 0 };
        result.x = (rect.width >= 0) ? rect.x : rect.x + rect.width;
        result.y = (rect.height >= 0) ? rect.y : rect.y + rect.height;
        result.width = (rect.width >= 0) ? rect.width : -rect.width;
        result.height = (rect.height >= 0) ? rect.height : -rect.height;

        return result;
    }

    /**
     * Returns the selection rectangle clamped to the displayed image, in
     * canvas coordinates.  Empty when the drag did not start on the image.
     */
    private Gdk.Rectangle get_text_selection_bounds() {
        Gdk.Rectangle rect = normalize_selection_rect(text_selection_rect);
        Gdk.Rectangle display = get_scaled_pixbuf_position();

        Gdk.Rectangle result = { 0 };
        if (display.width <= 0 || display.height <= 0)
            return result;

        int left = int.max(rect.x, display.x);
        int top = int.max(rect.y, display.y);
        int right = int.min(rect.x + rect.width, display.x + display.width);
        int bottom = int.min(rect.y + rect.height, display.y + display.height);

        result.x = left;
        result.y = top;
        result.width = int.max(0, right - left);
        result.height = int.max(0, bottom - top);

        return result;
    }

    private static bool rectangles_intersect(double ax, double ay, double aw, double ah,
        double bx, double by, double bw, double bh) {
        return ax < bx + bw && bx < ax + aw && ay < by + bh && by < ay + ah;
    }

    private void update_selected_text_lines() {
        selected_text_lines.clear();

        if (!has_photo())
            return;

        Gdk.Rectangle bounds = get_text_selection_bounds();
        Gdk.Rectangle display = get_scaled_pixbuf_position();
        if (bounds.width <= 0 || bounds.height <= 0
            || display.width <= 0 || display.height <= 0) {
            return;
        }

        load_text_lines(get_photo());

        double rx = (double) (bounds.x - display.x) / display.width;
        double ry = (double) (bounds.y - display.y) / display.height;
        double rw = (double) bounds.width / display.width;
        double rh = (double) bounds.height / display.height;

        foreach (OcrLineRow line in cached_text_lines) {
            double lx, ly, lw, lh;
            if (!get_text_display_box(get_photo(), line, out lx, out ly, out lw, out lh))
                continue;

            if (rectangles_intersect(rx, ry, rw, rh, lx, ly, lw, lh))
                selected_text_lines.add(line);
        }
    }

    private OcrLineRow? text_line_at_point(int x, int y) {
        if (!has_photo())
            return null;

        Gdk.Rectangle display = get_scaled_pixbuf_position();
        if (display.width <= 0 || display.height <= 0)
            return null;

        if (x < display.x || y < display.y
            || x > display.x + display.width || y > display.y + display.height) {
            return null;
        }

        double nx = (double) (x - display.x) / display.width;
        double ny = (double) (y - display.y) / display.height;

        load_text_lines(get_photo());

        foreach (OcrLineRow line in cached_text_lines) {
            double lx, ly, lw, lh;
            if (!get_text_display_box(get_photo(), line, out lx, out ly, out lw, out lh))
                continue;

            if (nx >= lx && nx <= lx + lw && ny >= ly && ny <= ly + lh)
                return line;
        }

        return null;
    }

    private bool select_text_paragraph_at(int x, int y) {
        OcrLineRow? hit = text_line_at_point(x, y);
        if (hit == null)
            return false;

        cancel_crop_ocr();
        selected_text_lines.clear();
        load_text_lines(get_photo());

        foreach (OcrLineRow line in cached_text_lines) {
            if (line.block_index == hit.block_index
                && line.paragraph_index == hit.paragraph_index) {
                selected_text_lines.add(line);
            }
        }

        build_selected_text();
        text_selection_anchor.x = x;
        text_selection_anchor.y = y;
        show_text_selection_popup();
        repaint();

        return true;
    }

    private void build_selected_text() {
        StringBuilder builder = new StringBuilder();
        int last_block = int.MIN;
        int last_paragraph = int.MIN;

        foreach (OcrLineRow line in selected_text_lines) {
            if (is_string_empty(line.text))
                continue;

            bool new_paragraph = line.block_index != last_block
                || line.paragraph_index != last_paragraph;

            if (builder.len > 0) {
                builder.append_c('\n');
                if (new_paragraph)
                    builder.append_c('\n');
            }

            builder.append(line.text);
            last_block = line.block_index;
            last_paragraph = line.paragraph_index;
        }

        text_selection_text = builder.str;
    }

    private void start_crop_ocr(Gdk.Rectangle bounds) {
        ensure_text_selection_popup();

        Gtk.Window? popup = text_selection_popup;
        Gtk.Label? status = text_selection_status;
        Gtk.TextView? view = text_selection_view;
        Gtk.Button? copy = text_selection_copy;
        Gtk.Button? cancel = text_selection_cancel;
        if (popup == null || status == null || view == null || copy == null || cancel == null)
            return;

        Spit.MediaAnalysis.Descriptor? descriptor =
            Analysis.OcrIndexer.get_instance().get_active_descriptor();
        Gdk.Pixbuf? scaled = get_scaled_pixbuf();

        if (scaled == null || descriptor == null) {
            text_selection_text = "";
            status.set_text(descriptor == null
                ? _("No OCR engine is enabled.")
                : _("The photo is not available."));
            view.get_buffer().set_text("", -1);
            copy.set_sensitive(false);
            position_text_selection_popup();
            popup.show_all();
            cancel.set_visible(false);

            return;
        }

        Gdk.Rectangle display = get_scaled_pixbuf_position();
        Gdk.Pixbuf sub = new Gdk.Pixbuf.subpixbuf(scaled, bounds.x - display.x,
            bounds.y - display.y, bounds.width, bounds.height);
        Gdk.Pixbuf crop = sub.copy();

        int generation = text_selection_generation;
        show_crop_recognizing_popup();

        OcrCropJob job = new OcrCropJob(this, crop, descriptor, generation,
            on_crop_ocr_completed, on_crop_ocr_cancelled);
        crop_ocr_job = job;
        get_crop_workers().enqueue(job);
    }

    private static Workers get_crop_workers() {
        if (crop_workers == null)
            crop_workers = new Workers(1, false);

        return crop_workers;
    }

    private void on_crop_ocr_completed(BackgroundJob background_job) {
        OcrCropJob job = (OcrCropJob) background_job;
        if (crop_ocr_job == job)
            crop_ocr_job = null;

        if (job.generation != text_selection_generation)
            return;

        Gtk.Label? status = text_selection_status;
        Gtk.TextView? view = text_selection_view;
        Gtk.Button? copy = text_selection_copy;
        Gtk.Button? cancel = text_selection_cancel;
        if (status == null || view == null || copy == null || cancel == null)
            return;

        text_selection_text = job.text;
        if (job.failed)
            status.set_text(_("Recognition failed."));
        else if (text_selection_text.strip() == "")
            status.set_text(_("No text was recognized."));
        else
            status.set_text(_("Recognized text"));

        view.get_buffer().set_text(text_selection_text, -1);
        copy.set_sensitive(text_selection_text.strip() != "");
        cancel.set_visible(false);
    }

    private void on_crop_ocr_cancelled(BackgroundJob background_job) {
        OcrCropJob job = (OcrCropJob) background_job;
        if (crop_ocr_job == job)
            crop_ocr_job = null;

        if (job.generation != text_selection_generation)
            return;

        Gtk.Label? status = text_selection_status;
        Gtk.Button? copy = text_selection_copy;
        Gtk.Button? cancel = text_selection_cancel;
        if (status == null || copy == null || cancel == null)
            return;

        status.set_text(_("Recognition cancelled."));
        copy.set_sensitive(false);
        cancel.set_visible(false);
    }

    private void paint_text_selection(Cairo.Context ctx, Gdk.Rectangle scaled_rect) {
        if (!has_photo())
            return;

        ctx.save();

        if (selecting_text) {
            Gdk.Rectangle rect = normalize_selection_rect(text_selection_rect);
            if (rect.width > 0 && rect.height > 0) {
                ctx.set_source_rgba(0.2, 0.55, 0.95, 0.16);
                ctx.rectangle(rect.x, rect.y, rect.width, rect.height);
                ctx.fill_preserve();
                ctx.set_source_rgba(0.2, 0.55, 0.95, 0.9);
                ctx.set_line_width(1.0);
                ctx.stroke();
            }
        }

        foreach (OcrLineRow line in selected_text_lines) {
            double nx, ny, nw, nh;
            if (!get_text_display_box(get_photo(), line, out nx, out ny, out nw, out nh))
                continue;

            double x = scaled_rect.x + nx * scaled_rect.width;
            double y = scaled_rect.y + ny * scaled_rect.height;
            double width = nw * scaled_rect.width;
            double height = nh * scaled_rect.height;
            if (width <= 1.0 || height <= 1.0)
                continue;

            ctx.set_source_rgba(1.0, 0.82, 0.15, 0.28);
            ctx.rectangle(x, y, width, height);
            ctx.fill_preserve();
            ctx.set_source_rgba(1.0, 0.75, 0.1, 0.9);
            ctx.set_line_width(1.0);
            ctx.stroke();
        }

        ctx.restore();
    }

    private void ensure_text_selection_popup() {
        if (text_selection_popup != null)
            return;

        Gtk.Window window = new Gtk.Window(Gtk.WindowType.TOPLEVEL);
        window.set_decorated(false);
        window.set_resizable(false);
        window.set_skip_taskbar_hint(true);
        window.set_skip_pager_hint(true);
        window.set_keep_above(true);
        window.set_type_hint(Gdk.WindowTypeHint.UTILITY);

        Gtk.Window? container = get_container();
        if (container != null) {
            window.set_transient_for(container);
            window.set_destroy_with_parent(true);
        }

        Gtk.Frame frame = new Gtk.Frame(null);
        frame.set_shadow_type(Gtk.ShadowType.ETCHED_IN);

        Gtk.VBox box = new Gtk.VBox(false, 6);
        box.set_border_width(8);

        Gtk.Label status = new Gtk.Label("");
        status.set_alignment(0.0f, 0.5f);
        status.set_line_wrap(true);
        box.pack_start(status, false, false, 0);

        Gtk.ScrolledWindow scroller = new Gtk.ScrolledWindow(null, null);
        scroller.set_policy(Gtk.PolicyType.AUTOMATIC, Gtk.PolicyType.AUTOMATIC);
        scroller.set_shadow_type(Gtk.ShadowType.IN);
        scroller.set_size_request(360, 150);

        Gtk.TextView view = new Gtk.TextView();
        view.set_editable(false);
        view.set_cursor_visible(false);
        view.set_wrap_mode(Gtk.WrapMode.WORD);
        scroller.add(view);
        box.pack_start(scroller, true, true, 0);

        Gtk.HBox buttons = new Gtk.HBox(false, 6);

        Gtk.Button copy = new Gtk.Button.with_mnemonic(_("Cop_y"));
        copy.clicked.connect(on_copy_text_selection);
        buttons.pack_start(copy, false, false, 0);

        Gtk.Button cancel = new Gtk.Button.with_mnemonic(_("_Cancel"));
        cancel.clicked.connect(on_cancel_selection_recognition);
        buttons.pack_start(cancel, false, false, 0);

        Gtk.Button close = new Gtk.Button.with_mnemonic(_("_Close"));
        close.clicked.connect(() => hide_text_selection_popup());
        buttons.pack_end(close, false, false, 0);

        box.pack_start(buttons, false, false, 0);
        frame.add(box);
        window.add(frame);
        frame.show_all();

        window.delete_event.connect(() => {
            hide_text_selection_popup();

            return true;
        });
        window.key_press_event.connect(on_text_selection_popup_key);

        text_selection_popup = window;
        text_selection_status = status;
        text_selection_view = view;
        text_selection_copy = copy;
        text_selection_cancel = cancel;
    }

    private bool on_text_selection_popup_key(Gdk.EventKey event) {
        string? key_name = Gdk.keyval_name(event.keyval);
        if (key_name == "Escape") {
            hide_text_selection_popup();

            return true;
        }

        if ((key_name == "c" || key_name == "C")
            && (event.state & Gdk.ModifierType.CONTROL_MASK) != 0) {
            on_copy_text_selection();

            return true;
        }

        return false;
    }

    private void show_text_selection_popup() {
        ensure_text_selection_popup();

        Gtk.Window? popup = text_selection_popup;
        Gtk.Label? status = text_selection_status;
        Gtk.TextView? view = text_selection_view;
        Gtk.Button? copy = text_selection_copy;
        Gtk.Button? cancel = text_selection_cancel;
        if (popup == null || status == null || view == null || copy == null || cancel == null)
            return;

        status.set_text(_("%d line(s) selected").printf(selected_text_lines.size));
        view.get_buffer().set_text(text_selection_text, -1);
        copy.set_sensitive(text_selection_text.strip() != "");
        cancel.set_visible(false);

        position_text_selection_popup();
        popup.show_all();
        cancel.set_visible(false);
    }

    private void show_crop_recognizing_popup() {
        ensure_text_selection_popup();

        Gtk.Window? popup = text_selection_popup;
        Gtk.Label? status = text_selection_status;
        Gtk.TextView? view = text_selection_view;
        Gtk.Button? copy = text_selection_copy;
        Gtk.Button? cancel = text_selection_cancel;
        if (popup == null || status == null || view == null || copy == null || cancel == null)
            return;

        status.set_text(_("Recognizing text..."));
        view.get_buffer().set_text("", -1);
        copy.set_sensitive(false);

        position_text_selection_popup();
        popup.show_all();
        cancel.set_visible(true);
    }

    private void position_text_selection_popup() {
        Gtk.Window? popup = text_selection_popup;
        if (popup == null || canvas.window == null)
            return;

        int origin_x = 0;
        int origin_y = 0;
        canvas.window.get_origin(out origin_x, out origin_y);

        int x = origin_x + text_selection_anchor.x + 12;
        int y = origin_y + text_selection_anchor.y + 12;

        Gdk.Screen? screen = Gdk.Screen.get_default();
        if (screen != null) {
            x = x.clamp(0, int.max(0, screen.get_width() - 420));
            y = y.clamp(0, int.max(0, screen.get_height() - 320));
        }

        popup.move(x, y);
    }

    private void hide_text_selection_popup() {
        if (text_selection_popup != null)
            text_selection_popup.hide();
    }

    private void on_copy_text_selection() {
        if (text_selection_text != "")
            copy_text_to_clipboard(text_selection_text);
    }

    private void on_cancel_selection_recognition() {
        clear_text_selection(true);
        repaint();
    }

    // ---------------------------------------------------------------------
    // OCR actions
    // ---------------------------------------------------------------------
    
    private void recognize_current_photo() {
        if (!has_photo())
            return;
        
        LibraryPhoto? photo = get_photo() as LibraryPhoto;
        if (photo == null)
            return;
        
        Gee.ArrayList<LibraryPhoto> photos = new Gee.ArrayList<LibraryPhoto>();
        photos.add(photo);
        Analysis.OcrIndexer.get_instance().index_photos(photos, true, true, false);
        
        if (photo_text_panel != null)
            photo_text_status.set_text(_("Recognizing text..."));
        
        invalidate_text_caches();
    }
    
    protected void on_recognize_text(Gtk.Action action) {
        set_photo_text_visible(true);
        recognize_current_photo();
    }
    
    protected void on_show_recognized_text(Gtk.Action action) {
        set_photo_text_visible(true);
    }
    
    protected void on_copy_all_recognized_text(Gtk.Action action) {
        on_copy_all_text();
    }
    
    public bool is_rotate_available(Photo photo) {
        return !photo_missing;
    }

    private void rotate(Rotation rotation, string name, string description) {
        cancel_zoom();
        discard_saved_zoom_state();
        saved_slider_val = 0.0;

        deactivate_tool();
        
        if (!has_photo())
            return;
        
        RotateSingleCommand command = new RotateSingleCommand(get_photo(), rotation, name,
            description);
        get_command_manager().execute(command);
    }
    
    public void on_rotate_clockwise() {
        rotate(Rotation.CLOCKWISE, Resources.ROTATE_CW_FULL_LABEL, Resources.ROTATE_CW_TOOLTIP);
    }
    
    public void on_rotate_counterclockwise() {
        rotate(Rotation.COUNTERCLOCKWISE, Resources.ROTATE_CCW_FULL_LABEL, Resources.ROTATE_CCW_TOOLTIP);
    }
    
    public void on_flip_horizontally() {
        rotate(Rotation.MIRROR, Resources.HFLIP_LABEL, "");
    }
    
    public void on_flip_vertically() {
        rotate(Rotation.UPSIDE_DOWN, Resources.VFLIP_LABEL, "");
    }
    
    public void on_revert() {
        if (photo_missing)
            return;

        deactivate_tool();
        
        if (!has_photo())
            return;

        if (get_photo().has_editable()) {
            if (!revert_editable_dialog(AppWindow.get_instance(), 
                (Gee.Collection<Photo>) get_view().get_sources())) {
                return;
            }
            
            get_photo().revert_to_master();
        }
        
        cancel_zoom();
        discard_saved_zoom_state();
        saved_slider_val = 0.0;

        set_photo_missing(false);
        
        RevertSingleCommand command = new RevertSingleCommand(get_photo());
        get_command_manager().execute(command);
    }
    
    public void on_edit_title() {
        LibraryPhoto item;
        if (get_photo() is LibraryPhoto)
            item = get_photo() as LibraryPhoto;
        else
            return;
        
        EditTitleDialog edit_title_dialog = new EditTitleDialog(item.get_title());
        string? new_title = edit_title_dialog.execute();
        if (new_title == null || new_title == item.get_title())
            return;
        
        EditTitleCommand command = new EditTitleCommand(item, new_title);
        get_command_manager().execute(command);
    }

    public void on_adjust_date_time() {
        if (!has_photo())
            return;

        AdjustDateTimeDialog dialog = new AdjustDateTimeDialog(get_photo(), 1, !(this is DirectPhotoPage));

        int64 time_shift;
        bool keep_relativity, modify_originals, set_absolute;
        time_t absolute_time;
        if (dialog.execute(out time_shift, out keep_relativity, out modify_originals,
            out set_absolute, out absolute_time)) {
            get_view().get_selected();
            
            AdjustDateTimePhotoCommand command = new AdjustDateTimePhotoCommand(get_photo(),
                time_shift, modify_originals, set_absolute, absolute_time);
            get_command_manager().execute(command);
        }
    }
    
    public void on_set_background() {
        if (has_photo())
            DesktopIntegration.set_background(get_photo());
    }

    protected override bool on_ctrl_pressed(Gdk.EventKey? event) {
        rotate_button.set_icon_name(Resources.COUNTERCLOCKWISE);
        rotate_button.set_label(Resources.ROTATE_CCW_LABEL);
        rotate_button.set_tooltip_text(Resources.ROTATE_CCW_TOOLTIP);
        rotate_button.clicked.disconnect(on_rotate_clockwise);
        rotate_button.clicked.connect(on_rotate_counterclockwise);
        
        if (current_tool == null)
            swap_out_original();

        return base.on_ctrl_pressed(event);
    }
    
    protected override bool on_ctrl_released(Gdk.EventKey? event) {
        rotate_button.set_icon_name(Resources.CLOCKWISE);
        rotate_button.set_label(Resources.ROTATE_CW_LABEL);
        rotate_button.set_tooltip_text(Resources.ROTATE_CW_TOOLTIP);
        rotate_button.clicked.disconnect(on_rotate_counterclockwise);
        rotate_button.clicked.connect(on_rotate_clockwise);

        if (current_tool == null && get_shift_pressed() && !get_alt_pressed())
            swap_in_original();
        
        return base.on_ctrl_released(event);
    }
    
    private void on_tool_button_toggled(Gtk.ToggleToolButton toggle, EditingTool.Factory factory) {
        // if the button is an activate, deactivate any current tool running; if the button is
        // a deactivate, deactivate the current tool and exit
        bool deactivating_only = (!toggle.active && current_editing_toggle == toggle);
        deactivate_tool();
        
        if (deactivating_only) {
            restore_cursor_hiding();
            return;
        }
        
        suspend_cursor_hiding();

        current_editing_toggle = toggle;
        
        // create the tool, hook its signals, and activate
        EditingTool tool = factory();
        tool.activated.connect(on_tool_activated);
        tool.deactivated.connect(on_tool_deactivated);
        tool.applied.connect(on_tool_applied);
        tool.cancelled.connect(on_tool_cancelled);
        tool.aborted.connect(on_tool_aborted);
        
        activate_tool(tool);
    }
    
    private void on_tool_activated() {
        assert(current_editing_toggle != null);
        zoom_slider.set_sensitive(false);
        current_editing_toggle.active = true;
    }
    
    private void on_tool_deactivated() {
        assert(current_editing_toggle != null);
        zoom_slider.set_sensitive(true);
        current_editing_toggle.active = false;
    }
    
    private void on_tool_applied(Command? command, Gdk.Pixbuf? new_pixbuf, Dimensions new_max_dim,
        bool needs_improvement) {
        deactivate_tool(command, new_pixbuf, new_max_dim, needs_improvement);
        discard_saved_zoom_state();
        saved_slider_val = 0.0;
    }
    
    private void on_tool_cancelled() {
        deactivate_tool();

        restore_zoom_state();
        repaint();
    }

    private void on_tool_aborted() {
        deactivate_tool();
        discard_saved_zoom_state();
        saved_slider_val = 0.0;
        set_photo_missing(true);
    }

    protected void toggle_crop() {
        crop_button.set_active(!crop_button.get_active());
    }

    protected void toggle_redeye() {
        redeye_button.set_active(!redeye_button.get_active());
    }
    
    protected void toggle_adjust() {
        adjust_button.set_active(!adjust_button.get_active());
    }
    
    private void on_crop_toggled() {
        on_tool_button_toggled(crop_button, CropTool.factory);
    }

    private void on_redeye_toggled() {
        on_tool_button_toggled(redeye_button, RedeyeTool.factory);
    }
    
    private void on_adjust_toggled() {
        on_tool_button_toggled(adjust_button, AdjustTool.factory);
    }
    
    public bool is_enhance_available(Photo photo) {
        return !photo_missing;
    }
    
    public void on_enhance() {
        // because running multiple tools at once is not currently supported, deactivate any current
        // tool; however, there is a special case of running enhancement while the AdjustTool is
        // open, so allow for that
        if (!(current_tool is AdjustTool)) {
            deactivate_tool();
            
            cancel_zoom();
        }
        
        if (!has_photo())
            return;
        
        AdjustTool adjust_tool = current_tool as AdjustTool;
        if (adjust_tool != null) {
            adjust_tool.enhance();
            
            return;
        }
        
        EnhanceSingleCommand command = new EnhanceSingleCommand(get_photo());
        get_command_manager().execute(command);
    }

    private void place_tool_window() {
        if (current_tool == null)
            return;
        
        EditingToolWindow tool_window = current_tool.get_tool_window();
        if (tool_window == null)
            return;
        
        // do this so window size is properly allocated, but window not shown
        tool_window.show_all();
        tool_window.hide();
        
        Gtk.Allocation tool_alloc = tool_window.allocation;
        
        if (get_container() == AppWindow.get_instance()) {
            // Normal: position crop tool window centered on viewport/canvas at the bottom,
            // straddling the canvas and the toolbar
            int rx, ry;
            get_container().window.get_root_origin(out rx, out ry);
            
            int cx, cy, cwidth, cheight;
            cx = viewport.allocation.x;
            cy = viewport.allocation.y;
            cwidth = viewport.allocation.width;
            cheight = viewport.allocation.height;
            
            int new_x = rx + cx + (cwidth / 2) - (tool_alloc.width / 2);
            int new_y = ry + cy + cheight - ((tool_alloc.height / 4) * 3);
            
            // however, clamp the window so it's never off-screen initially
            Gdk.Screen screen = get_container().get_screen();
            new_x = new_x.clamp(0, screen.get_width() - tool_alloc.width);
            new_y = new_y.clamp(0, screen.get_height() - tool_alloc.height);
            
            tool_window.move(new_x, new_y);
        } else {
            assert(get_container() is FullscreenWindow);
            
            // Fullscreen: position crop tool window centered on screen at the bottom, just above the
            // toolbar
            Gtk.Allocation toolbar_alloc = get_toolbar().allocation;
            
            Gdk.Screen screen = get_container().get_screen();
            int x = screen.get_width();
            int y = screen.get_height() - toolbar_alloc.height -
                    tool_alloc.height - TOOL_WINDOW_SEPARATOR;
            
            // put larger adjust tool off to the side
            if (current_tool is AdjustTool) {
                x = x * 3 / 4;
            } else {
                x = (x - tool_alloc.width) / 2;
            }
            
            tool_window.move(x, y);
        }
        
        // we need both show & present so we get keyboard focus in metacity, but due to a bug in
        // compiz, we only want to show the window. 
        // ticket #2141 prompted this: http://trac.yorba.org/ticket/2141
        tool_window.show();
        if (!get_window_manager().down().contains("compiz"))
            tool_window.present();
    }
    
    public void on_next_photo() {
        deactivate_tool();
        
        if (!has_photo())
            return;
        
        Photo? current_photo = get_photo();
        assert(current_photo != null);
        
        DataView current = get_view().get_view_for_source(get_photo());
        if (current == null)
            return;
        
        // search through the collection until the next photo is found or back at the starting point
        DataView? next = current;
        for (;;) {
            next = get_view().get_next(next);
            if (next == null)
                break;
            
            Photo? next_photo = next.get_source() as Photo;
            if (next_photo == null)
                continue;
            
            if (next_photo == current_photo)
                break;
            
            replace_photo(next_photo);
            
            break;
        }
    }
    
    public void on_previous_photo() {
        deactivate_tool();
        
        if (!has_photo())
            return;
        
        Photo? current_photo = get_photo();
        assert(current_photo != null);
        
        DataView current = get_view().get_view_for_source(get_photo());
        if (current == null)
            return;
        
        // loop until a previous photo is found or back at the starting point
        DataView? previous = current;
        for (;;) {
            previous = get_view().get_previous(previous);
            if (previous == null)
                break;
            
            Photo? previous_photo = previous.get_source() as Photo;
            if (previous_photo == null)
                continue;
            
            if (previous_photo == current_photo)
                break;
            
            replace_photo(previous_photo);
            
            break;
        }
    }

    public bool has_current_tool() {
        return (current_tool != null);
    }
    
    protected void unset_view_collection() {
        parent_view = null;
    }
}

//
// LibraryPhotoPage
//

public class LibraryPhotoPage : EditingHostPage {
    private class LibraryPhotoPageViewFilter : ViewFilter {
        public override bool predicate (DataView view) {
            return !((MediaSource) view.get_source()).is_trashed();
        }
    }

    private Gtk.Menu context_menu;
    private CollectionPage? return_page = null;
    private ulong return_page_destroy_handler = 0;
    private Page? return_override_page = null;
    private ulong return_override_destroy_handler = 0;
    private bool return_to_collection_on_release = false;
    private LibraryPhotoPageViewFilter filter = new LibraryPhotoPageViewFilter();
    
    public LibraryPhotoPage() {
        base(LibraryPhoto.global, "Photo");
        
        context_menu = (Gtk.Menu) ui.get_widget("/PhotoContextMenu");
        
        // monitor view to update UI elements
        get_view().items_altered.connect(on_photos_altered);
        
        // watch for photos being destroyed or altered, either here or in other pages
        LibraryPhoto.global.item_destroyed.connect(on_photo_destroyed);
        LibraryPhoto.global.items_altered.connect(on_metadata_altered);
        
        // watch for updates to the external app settings
        Config.get_instance().external_app_changed.connect(on_external_app_changed);
        
        // Filter out trashed files.
        get_view().install_view_filter(filter);
        LibraryPhoto.global.items_unlinking.connect(on_photo_unlinking);
        LibraryPhoto.global.items_relinked.connect(on_photo_relinked);
    }
    
    ~LibraryPhotoPage() {
        LibraryPhoto.global.item_destroyed.disconnect(on_photo_destroyed);
        LibraryPhoto.global.items_altered.disconnect(on_metadata_altered);
        Config.get_instance().external_app_changed.disconnect(on_external_app_changed);
    }
    
    public bool not_trashed_view_filter(DataView view) {
        return !((MediaSource) view.get_source()).is_trashed();
    }
    
    private void on_photo_unlinking(Gee.Collection<DataSource> unlinking) {
        filter.refresh();
    }
    
    private void on_photo_relinked(Gee.Collection<DataSource> relinked) {
        filter.refresh();
    }
    
    protected override void init_collect_ui_filenames(Gee.List<string> ui_filenames) {
        base.init_collect_ui_filenames(ui_filenames);
        
        ui_filenames.add("photo.ui");
    }
    
    protected override Gtk.ActionEntry[] init_collect_action_entries() {
        Gtk.ActionEntry[] actions = base.init_collect_action_entries();
        
        Gtk.ActionEntry file = { "FileMenu", null, TRANSLATABLE, null, null, null };
        file.label = _("_File");
        actions += file;
        
        Gtk.ActionEntry export = { "Export", Gtk.Stock.SAVE_AS, TRANSLATABLE, "<Ctrl><Shift>E",
            TRANSLATABLE, on_export };
        export.label = Resources.EXPORT_MENU;
        actions += export;

        Gtk.ActionEntry print = { "Print", Gtk.Stock.PRINT, TRANSLATABLE, "<Ctrl>P",
            TRANSLATABLE, on_print };
        print.label = Resources.PRINT_MENU;
        actions += print;
        
        Gtk.ActionEntry share = { "Share", Resources.SHARE, TRANSLATABLE, "<Ctrl><Shift>P",
            TRANSLATABLE, on_share };
        share.label = Resources.SHARE_MENU;
        share.tooltip = Resources.SHARE_TOOLTIP;
        actions += share;
        
        Gtk.ActionEntry edit = { "EditMenu", null, TRANSLATABLE, null, null, null };
        edit.label = _("_Edit");
        actions += edit;
        
        Gtk.ActionEntry remove_from_library = { "RemoveFromLibrary", Gtk.Stock.REMOVE, TRANSLATABLE,
            "<Shift>Delete", TRANSLATABLE, on_remove_from_library };
        remove_from_library.label = Resources.REMOVE_FROM_LIBRARY_MENU;
        actions += remove_from_library;

        Gtk.ActionEntry move_to_trash = { "MoveToTrash", "user-trash-full", TRANSLATABLE, "Delete",
            TRANSLATABLE, on_move_to_trash };
        move_to_trash.label = Resources.MOVE_TO_TRASH_MENU;
        actions += move_to_trash;

        Gtk.ActionEntry view = { "ViewMenu", null, TRANSLATABLE, null, null, on_view_menu };
        view.label = _("_View");
        actions += view;
        
        Gtk.ActionEntry photo = { "PhotoMenu", null, TRANSLATABLE, null, null, null };
        photo.label = _("_Photo");
        actions += photo;
        
        Gtk.ActionEntry photo_edit_menu = { "PhotoEditMenu", null, TRANSLATABLE, null, null, null };
        photo_edit_menu.label = _("Edit _Photo");
        actions += photo_edit_menu;
        
        Gtk.ActionEntry photo_metadata_menu = { "PhotoMetadataMenu", null, TRANSLATABLE, null,
            null, null };
        photo_metadata_menu.label = _("_Metadata");
        actions += photo_metadata_menu;
        
        Gtk.ActionEntry photo_external_menu = { "PhotoExternalMenu", null, TRANSLATABLE, null,
            null, null };
        photo_external_menu.label = _("_External");
        actions += photo_external_menu;
        
        Gtk.ActionEntry prev = { "PrevPhoto", Gtk.Stock.GO_BACK, TRANSLATABLE, null,
            TRANSLATABLE, on_previous_photo };
        prev.label = _("_Previous Photo");
        prev.tooltip = _("Previous Photo");
        actions += prev;

        Gtk.ActionEntry next = { "NextPhoto", Gtk.Stock.GO_FORWARD, TRANSLATABLE, null,
            TRANSLATABLE, on_next_photo };
        next.label = _("_Next Photo");
        next.tooltip = _("Next Photo");
        actions += next;

        Gtk.ActionEntry rotate_right = { "RotateClockwise", Resources.CLOCKWISE, TRANSLATABLE,
            "<Ctrl>R", TRANSLATABLE, on_rotate_clockwise };
        rotate_right.label = Resources.ROTATE_CW_MENU;
        rotate_right.tooltip = Resources.ROTATE_CW_TOOLTIP;
        actions += rotate_right;

        Gtk.ActionEntry rotate_left = { "RotateCounterclockwise", Resources.COUNTERCLOCKWISE,
            TRANSLATABLE, "<Ctrl><Shift>R", TRANSLATABLE, on_rotate_counterclockwise };
        rotate_left.label = Resources.ROTATE_CCW_MENU;
        rotate_left.tooltip = Resources.ROTATE_CCW_TOOLTIP;
        actions += rotate_left;

        Gtk.ActionEntry hflip = { "FlipHorizontally", Resources.HFLIP, TRANSLATABLE, null,
            TRANSLATABLE, on_flip_horizontally };
        hflip.label = Resources.HFLIP_MENU;
        actions += hflip;
        
        Gtk.ActionEntry vflip = { "FlipVertically", Resources.VFLIP, TRANSLATABLE, null,
            TRANSLATABLE, on_flip_vertically };
        vflip.label = Resources.VFLIP_MENU;
        actions += vflip;
        
        Gtk.ActionEntry enhance = { "Enhance", Resources.ENHANCE, TRANSLATABLE, "<Ctrl>E",
            TRANSLATABLE, on_enhance };
        enhance.label = Resources.ENHANCE_MENU;
        enhance.tooltip = Resources.ENHANCE_TOOLTIP;
        actions += enhance;
        
        Gtk.ActionEntry crop = { "Crop", Resources.CROP, TRANSLATABLE, "<Ctrl>O",
            TRANSLATABLE, toggle_crop };
        crop.label = Resources.CROP_MENU;
        crop.tooltip = Resources.CROP_TOOLTIP;
        actions += crop;
        
        Gtk.ActionEntry red_eye = { "RedEye", Resources.REDEYE, TRANSLATABLE, "<Ctrl>Y",
            TRANSLATABLE, toggle_redeye };
        red_eye.label = Resources.RED_EYE_MENU;
        red_eye.tooltip = Resources.RED_EYE_TOOLTIP;
        actions += red_eye;
        
        Gtk.ActionEntry adjust = { "Adjust", Resources.ADJUST, TRANSLATABLE, "<Ctrl>D",
            TRANSLATABLE, toggle_adjust };
        adjust.label = Resources.ADJUST_MENU;
        adjust.tooltip = Resources.ADJUST_TOOLTIP;
        actions += adjust;
        
        Gtk.ActionEntry revert = { "Revert", Gtk.Stock.REVERT_TO_SAVED, TRANSLATABLE,
            null, TRANSLATABLE, on_revert };
        revert.label = Resources.REVERT_MENU;
        actions += revert;
        
        Gtk.ActionEntry edit_title = { "EditTitle", null, TRANSLATABLE, "F2", TRANSLATABLE,
            on_edit_title };
        edit_title.label = Resources.EDIT_TITLE_MENU;
        actions += edit_title;

        Gtk.ActionEntry adjust_date_time = { "AdjustDateTime", null, TRANSLATABLE, null,
            TRANSLATABLE, on_adjust_date_time };
        adjust_date_time.label = Resources.ADJUST_DATE_TIME_MENU;
        actions += adjust_date_time;
        
        Gtk.ActionEntry external_edit = { "ExternalEdit", Gtk.Stock.EDIT, TRANSLATABLE,
            "<Ctrl>Return", TRANSLATABLE, on_external_edit };
        external_edit.label = Resources.EXTERNAL_EDIT_MENU;
        actions += external_edit;

        Gtk.ActionEntry edit_raw = { "ExternalEditRAW", null, TRANSLATABLE, "<Ctrl><Shift>Return", 
            TRANSLATABLE, on_external_edit_raw };
        edit_raw.label = Resources.EXTERNAL_EDIT_RAW_MENU;
        actions += edit_raw;
        
        Gtk.ActionEntry ocr_menu = { "OcrMenu", null, TRANSLATABLE, null, null, null };
        ocr_menu.label = _("_OCR");
        actions += ocr_menu;

        Gtk.ActionEntry recognize_text = { "RecognizeText", null, TRANSLATABLE, null,
            TRANSLATABLE, on_recognize_text };
        recognize_text.label = _("Recognize _Text");
        recognize_text.tooltip = _("Recognize text in the selected photo");
        actions += recognize_text;
        
        Gtk.ActionEntry show_recognized_text = { "ShowRecognizedText", null, TRANSLATABLE, null,
            TRANSLATABLE, on_show_recognized_text };
        show_recognized_text.label = _("Show Recognized _Text");
        show_recognized_text.tooltip = _("Open the recognized-text panel for this photo");
        actions += show_recognized_text;
        
        Gtk.ActionEntry copy_all_recognized_text = { "CopyAllRecognizedText", null,
            TRANSLATABLE, null, TRANSLATABLE, on_copy_all_recognized_text };
        copy_all_recognized_text.label = _("_Copy All Recognized Text");
        copy_all_recognized_text.tooltip =
            _("Copy every recognized paragraph for this photo");
        actions += copy_all_recognized_text;
        
        Gtk.ActionEntry send_to = { "SendTo", "document-send", TRANSLATABLE, null,
            TRANSLATABLE, on_send_to };
        send_to.label = Resources.SEND_TO_MENU;
        actions += send_to;
        
        Gtk.ActionEntry set_background = { "SetBackground", null, TRANSLATABLE, "<Ctrl>B",
            TRANSLATABLE, on_set_background };
        set_background.label = Resources.SET_BACKGROUND_MENU;
        set_background.tooltip = Resources.SET_BACKGROUND_TOOLTIP;
        actions += set_background;
        
        Gtk.ActionEntry flag = { "Flag", Resources.ICON_FAVORITE, TRANSLATABLE, "<Ctrl>G",
            TRANSLATABLE, on_flag_unflag };
        flag.label = Resources.FAVORITE_MENU;
        flag.tooltip = Resources.FAVORITE_MENU;
        actions += flag;
        
        Gtk.ActionEntry set_rating = { "Rate", null, TRANSLATABLE, null, null, null };
        set_rating.label = Resources.RATING_MENU;
        actions += set_rating;

        Gtk.ActionEntry increase_rating = { "IncreaseRating", null, TRANSLATABLE, 
            "greater", TRANSLATABLE, on_increase_rating };
        increase_rating.label = Resources.INCREASE_RATING_MENU;
        actions += increase_rating;

        Gtk.ActionEntry decrease_rating = { "DecreaseRating", null, TRANSLATABLE, 
            "less", TRANSLATABLE, on_decrease_rating };
        decrease_rating.label = Resources.DECREASE_RATING_MENU;
        actions += decrease_rating;

        Gtk.ActionEntry rate_rejected = { "RateRejected", null, TRANSLATABLE, 
            "9", TRANSLATABLE, on_rate_rejected };
        rate_rejected.label = Resources.rating_menu(Rating.REJECTED);
        actions += rate_rejected;

        Gtk.ActionEntry rate_unrated = { "RateUnrated", null, TRANSLATABLE, 
            "0", TRANSLATABLE, on_rate_unrated };
        rate_unrated.label = Resources.rating_menu(Rating.UNRATED);
        actions += rate_unrated;

        Gtk.ActionEntry rate_one = { "RateOne", null, TRANSLATABLE, 
            "1", TRANSLATABLE, on_rate_one };
        rate_one.label = Resources.rating_menu(Rating.ONE);
        actions += rate_one;

        Gtk.ActionEntry rate_two = { "RateTwo", null, TRANSLATABLE, 
            "2", TRANSLATABLE, on_rate_two };
        rate_two.label = Resources.rating_menu(Rating.TWO);
        actions += rate_two;

        Gtk.ActionEntry rate_three = { "RateThree", null, TRANSLATABLE, 
            "3", TRANSLATABLE, on_rate_three };
        rate_three.label = Resources.rating_menu(Rating.THREE);
        actions += rate_three;

        Gtk.ActionEntry rate_four = { "RateFour", null, TRANSLATABLE, 
            "4", TRANSLATABLE, on_rate_four };
        rate_four.label = Resources.rating_menu(Rating.FOUR);
        actions += rate_four;

        Gtk.ActionEntry rate_five = { "RateFive", null, TRANSLATABLE, 
            "5", TRANSLATABLE, on_rate_five };
        rate_five.label = Resources.rating_menu(Rating.FIVE);
        actions += rate_five;

        Gtk.ActionEntry help = { "HelpMenu", null, TRANSLATABLE, null, null, null };
        help.label = _("_Help");
        actions += help;

        Gtk.ActionEntry increase_size = { "IncreaseSize", Gtk.Stock.ZOOM_IN, TRANSLATABLE,
            "<Ctrl>plus", TRANSLATABLE, on_increase_size };
        increase_size.label = _("Zoom _In");
        increase_size.tooltip = _("Increase the magnification of the photo");
        actions += increase_size;

        Gtk.ActionEntry decrease_size = { "DecreaseSize", Gtk.Stock.ZOOM_OUT, TRANSLATABLE,
            "<Ctrl>minus", TRANSLATABLE, on_decrease_size };
        decrease_size.label = _("Zoom _Out");
        decrease_size.tooltip = _("Decrease the magnification of the photo");
        actions += decrease_size;

        Gtk.ActionEntry best_fit = { "ZoomFit", Gtk.Stock.ZOOM_FIT, TRANSLATABLE,
            "<Ctrl>0", TRANSLATABLE, snap_zoom_to_min };
        best_fit.label = _("Fit to _Page");
        best_fit.tooltip = _("Zoom the photo to fit on the screen");
        actions += best_fit;

        Gtk.ActionEntry actual_size = { "Zoom100", Gtk.Stock.ZOOM_100, TRANSLATABLE,
            "<Ctrl>1", TRANSLATABLE, snap_zoom_to_isomorphic };
        actual_size.label = _("Zoom _100%");
        actual_size.tooltip = _("Zoom the photo to 100% magnification");
        actions += actual_size;
        
        Gtk.ActionEntry max_size = { "Zoom200", null, TRANSLATABLE,
            "<Ctrl>2", TRANSLATABLE, snap_zoom_to_max };
        max_size.label = _("Zoom _200%");
        max_size.tooltip = _("Zoom the photo to 200% magnification");
        actions += max_size;

        Gtk.ActionEntry tags = { "TagsMenu", null, TRANSLATABLE, null, null, null };
        tags.label = _("Ta_gs");
        actions += tags;
        
        Gtk.ActionEntry add_tags = { "AddTags", null, TRANSLATABLE, "<Ctrl>T", TRANSLATABLE, 
            on_add_tags };
        add_tags.label = Resources.ADD_TAGS_MENU;
        actions += add_tags;
        
        Gtk.ActionEntry modify_tags = { "ModifyTags", null, TRANSLATABLE, "<Ctrl>M", TRANSLATABLE, 
            on_modify_tags };
        modify_tags.label = Resources.MODIFY_TAGS_MENU;
        actions += modify_tags;
        
        Gtk.ActionEntry slideshow = { "Slideshow", null, TRANSLATABLE, "F5", TRANSLATABLE,
            on_slideshow };
        slideshow.label = _("S_lideshow");
        slideshow.tooltip = _("Play a slideshow");
        actions += slideshow;
        
        return actions;
    }
    
    protected override Gtk.ToggleActionEntry[] init_collect_toggle_action_entries() {
        Gtk.ToggleActionEntry[] toggle_actions = base.init_collect_toggle_action_entries();
        
        Gtk.ToggleActionEntry ratings = { "ViewRatings", null, TRANSLATABLE, "<Ctrl><Shift>N",
            TRANSLATABLE, on_display_ratings, Config.get_instance().get_display_photo_ratings() };
        ratings.label = Resources.VIEW_RATINGS_MENU;
        ratings.tooltip = Resources.VIEW_RATINGS_TOOLTIP;
        toggle_actions += ratings;
        
        Gtk.ToggleActionEntry face_overlay = { "ShowFaceOverlay", null, TRANSLATABLE, null,
            TRANSLATABLE, on_show_face_overlay,
            Config.get_instance().get_show_face_boxes() };
        face_overlay.label = _("Show _Faces");
        face_overlay.tooltip = _("Overlay detected faces and their names");
        toggle_actions += face_overlay;
        
        Gtk.ToggleActionEntry photo_text = { "ShowPhotoText", null, TRANSLATABLE, null,
            TRANSLATABLE, on_show_photo_text,
            Config.get_instance().get_show_photo_text() };
        photo_text.label = _("Show Photo _Text");
        photo_text.tooltip = _("Show the recognized text for this photo");
        toggle_actions += photo_text;

        Gtk.ToggleActionEntry select_text = { "SelectText", null, TRANSLATABLE, null,
            TRANSLATABLE, on_select_text_mode, false };
        select_text.label = _("Select _Text");
        select_text.tooltip = _("Drag over the photo to select recognized text");
        toggle_actions += select_text;
        
        return toggle_actions;
    }
    
    protected override InjectionGroup[] init_collect_injection_groups() {
        InjectionGroup[] groups = base.init_collect_injection_groups();
        
        InjectionGroup print_group = new InjectionGroup("/MenuBar/FileMenu/PrintPlaceholder");
        print_group.add_menu_item("Print");
        
        groups += print_group;
        
        InjectionGroup share_group = new InjectionGroup("/MenuBar/FileMenu/SharePlaceholder");
        share_group.add_menu_item("Share");
        
        groups += share_group;
        
        InjectionGroup bg_group = new InjectionGroup("/MenuBar/FileMenu/SetBackgroundPlaceholder");
        bg_group.add_menu_item("SetBackground");
        
        groups += bg_group;
        
        return groups;
    }
    
    private void on_display_ratings(Gtk.Action action) {
        bool display = ((Gtk.ToggleAction) action).get_active();
        
        set_display_ratings(display);
        
        Config.get_instance().set_display_photo_ratings(display);
        repaint();
    }

    private void set_display_ratings(bool display) {
        Gtk.ToggleAction? action = get_action("ViewRatings") as Gtk.ToggleAction;
        if (action != null)
            action.set_active(display);
    }
    
    protected override void update_actions(int selected_count, int count) {
        bool multiple = get_view().get_count() > 1;
        bool rotate_possible = has_photo() ? is_rotate_available(get_photo()) : false;
        bool is_raw = has_photo() && get_photo().get_master_file_format() == PhotoFileFormat.RAW;
        
        set_action_sensitive("ExternalEdit",
            has_photo() && Config.get_instance().get_external_photo_app() != "");
        
        set_action_sensitive("Revert", has_photo() ?
            (get_photo().has_transformations() || get_photo().has_editable()) : false);
        
        if (has_photo() && !get_photo_missing())
            update_rating_menu_item_sensitivity();
        
        set_action_sensitive("SetBackground", has_photo());
        
        bool has_faces = has_photo()
            && FaceDetectionTable.get_instance().count_for_photo(get_photo().get_photo_id()) > 0;
        set_action_visible("ShowFaceOverlay", has_faces);
        set_action_sensitive("ShowFaceOverlay", has_faces);
        
        bool ocr_available = (Analysis.get_capabilities()
            & Spit.MediaAnalysis.Capabilities.OCR) != 0;
        bool ocr_photo = ocr_available && has_photo() && get_photo() is LibraryPhoto;
        set_action_visible("OcrMenu", ocr_available);
        set_action_sensitive("OcrMenu", ocr_available);
        set_action_visible("RecognizeText", ocr_available);
        set_action_sensitive("RecognizeText", ocr_photo);
        set_action_visible("ShowRecognizedText", ocr_available);
        set_action_sensitive("ShowRecognizedText", ocr_photo);
        set_action_visible("CopyAllRecognizedText", ocr_available);
        set_action_sensitive("CopyAllRecognizedText", ocr_photo);

        set_action_visible("SelectText", ocr_available);
        set_action_sensitive("SelectText", ocr_photo);
        if (!ocr_available && select_text_mode) {
            Gtk.ToggleAction? select_action = get_action("SelectText") as Gtk.ToggleAction;
            if (select_action != null)
                select_action.set_active(false);
            else
                set_select_text_mode(false);
        }
        
        set_action_sensitive("PrevPhoto", multiple);
        set_action_sensitive("NextPhoto", multiple);
        set_action_sensitive("RotateClockwise", rotate_possible);
        set_action_sensitive("RotateCounterclockwise", rotate_possible);
        set_action_sensitive("FlipHorizontally", rotate_possible);
        set_action_sensitive("FlipVertically", rotate_possible);
        
        if (has_photo()) {
            set_action_sensitive("Crop", CropTool.is_available(get_photo(), Scaling.for_original()));
            set_action_sensitive("RedEye", RedeyeTool.is_available(get_photo(),
                Scaling.for_original()));
        }
        
        update_flag_action();
        
        set_action_visible("ExternalEditRAW", 
            is_raw && Config.get_instance().get_external_raw_app() != "");
        
        base.update_actions(selected_count, count);
    }
    
    private void on_photos_altered() {
        set_action_sensitive("Revert", has_photo() ?
            (get_photo().has_transformations() || get_photo().has_editable()) : false);
        update_flag_action();
    }
    
    private void update_flag_action() {
        if (has_photo()) {
            Gtk.Action? action = get_action("Flag");
            assert(action != null);
            
            bool is_flagged = ((LibraryPhoto) get_photo()).is_flagged();
            
            action.label = is_flagged ? Resources.UNFAVORITE_MENU : Resources.FAVORITE_MENU;
            action.tooltip = action.label;
            action.sensitive = true;
        } else {
            set_action_sensitive("Flag", false);
        }
    }
    
    // Displays a photo from a specific CollectionPage.  When the user exits this view,
    // they will be sent back to the return_page. The optional view paramters is for using
    // a ViewCollection other than the one inside return_page; this is necessary if the 
    // view and return_page have different filters.
    public void display_for_collection(CollectionPage return_page, Photo photo, 
        ViewCollection? view = null, Page? return_override = null) {
        if (this.return_page != null && return_page_destroy_handler != 0)
            this.return_page.disconnect(return_page_destroy_handler);
        this.return_page = return_page;
        return_page_destroy_handler = return_page.destroy.connect(on_page_destroyed);
        
        if (return_override_page != null && return_override_destroy_handler != 0)
            return_override_page.disconnect(return_override_destroy_handler);
        
        return_override_page = return_override;
        return_override_destroy_handler = 0;
        if (return_override_page != null) {
            return_override_destroy_handler =
                return_override_page.destroy.connect(on_return_override_destroyed);
        }
        
        display_copy_of(view != null ? view : return_page.get_view(), photo);
    }
    
    public void on_page_destroyed() {
        // The parent page was removed, so drop the reference to the page and
        // its view collection.
        return_page = null;
        return_page_destroy_handler = 0;
        unset_view_collection();
    }
    
    private void on_return_override_destroyed() {
        return_override_page = null;
        return_override_destroy_handler = 0;
    }
    
    public CollectionPage? get_controller_page() {
        return return_page;
    }

    public override void switched_to() {
        // since LibraryPhotoPages often rest in the background, their stored photo can be deleted by 
        // another page. this checks to make sure a display photo has been established before the
        // switched_to call.
        assert(get_photo() != null);
        
        base.switched_to();
        
        update_zoom_menu_item_sensitivity();
        update_rating_menu_item_sensitivity();
        
        set_display_ratings(Config.get_instance().get_display_photo_ratings());
    }
    
    protected override Gdk.Pixbuf? get_bottom_left_trinket(int scale) {
        if (!has_photo() || !Config.get_instance().get_display_photo_ratings())
            return null;
        
        return Resources.get_rating_trinket(((LibraryPhoto) get_photo()).get_rating(), scale);
    }
    
    protected override Gdk.Pixbuf? get_top_right_trinket(int scale) {
        if (!has_photo() || !((LibraryPhoto) get_photo()).is_flagged())
            return null;
        
        return Resources.get_icon(Resources.ICON_FAVORITE_TRINKET);
    }
    
    private void on_slideshow() {
        LibraryPhoto? photo = (LibraryPhoto?) get_photo();
        if (photo == null)
            return;
        
        AppWindow.get_instance().go_fullscreen(new SlideshowPage(LibraryPhoto.global, get_view(),
            photo));
    }
    
    private void update_zoom_menu_item_sensitivity() {
        set_action_sensitive("IncreaseSize", !get_zoom_state().is_max() && !get_photo_missing());
        set_action_sensitive("DecreaseSize", !get_zoom_state().is_default() && !get_photo_missing());
    }

    protected override void on_increase_size() {
        base.on_increase_size();
        
        update_zoom_menu_item_sensitivity();
    }
    
    protected override void on_decrease_size() {
        base.on_decrease_size();

        update_zoom_menu_item_sensitivity();
    }

    protected override bool on_zoom_slider_key_press(Gdk.EventKey event) {
        if (base.on_zoom_slider_key_press(event))
            return true;

        if (Gdk.keyval_name(event.keyval) == "Escape") {
            return_to_collection();
            return true;
        } else {
            return false;
        }
    }

    protected override void update_ui(bool missing) {
        bool sensitivity = !missing;
        
        set_action_sensitive("SendTo", sensitivity);
        set_action_sensitive("Share", sensitivity);
        set_action_sensitive("Print", sensitivity);
        set_action_sensitive("CommonJumpToFile", sensitivity);
        
        set_action_sensitive("CommonUndo", sensitivity);
        set_action_sensitive("CommonRedo", sensitivity);
        
        set_action_sensitive("IncreaseSize", sensitivity);
        set_action_sensitive("DecreaseSize", sensitivity);
        set_action_sensitive("ZoomFit", sensitivity);
        set_action_sensitive("Zoom100", sensitivity);
        set_action_sensitive("Zoom200", sensitivity);
        set_action_sensitive("Slideshow", sensitivity);
        
        set_action_sensitive("RotateClockwise", sensitivity);
        set_action_sensitive("RotateCounterclockwise", sensitivity);
        set_action_sensitive("FlipHorizontally", sensitivity);
        set_action_sensitive("FlipVertically", sensitivity);
        set_action_sensitive("Enhance", sensitivity);
        set_action_sensitive("Crop", sensitivity);
        set_action_sensitive("RedEye", sensitivity);
        set_action_sensitive("Adjust", sensitivity);
        set_action_sensitive("EditTitle", sensitivity);
        set_action_sensitive("AdjustDateTime", sensitivity);
        set_action_sensitive("ExternalEdit", sensitivity);
        set_action_sensitive("ExternalEditRAW", sensitivity);
        set_action_sensitive("Revert", sensitivity);
        
        set_action_sensitive("Rate", sensitivity);
        set_action_sensitive("Flag", sensitivity);
        set_action_sensitive("AddTags", sensitivity);
        set_action_sensitive("ModifyTags", sensitivity);
        
        set_action_sensitive("SetBackground", sensitivity);
        
        base.update_ui(missing);
    }
    
    protected override void notify_photo_backing_missing(Photo photo, bool missing) {
        if (missing)
            ((LibraryPhoto) photo).mark_offline();
        else
            ((LibraryPhoto) photo).mark_online();
        
        base.notify_photo_backing_missing(photo, missing);
    }
    
    public override bool key_press_event(Gdk.EventKey event) {
        if (base.key_press_event != null && base.key_press_event(event) == true)
            return true;
        
        bool handled = true;
        switch (Gdk.keyval_name(event.keyval)) {
            case "Escape":
            case "Return":
            case "KP_Enter":
                return_to_collection();
            break;
            
            case "Delete":
                // although bound as an accelerator in the menu, accelerators are currently
                // unavailable in fullscreen mode (a variant of #324), so we do this manually
                // here
                activate_action("MoveToTrash");
            break;

            case "period":
            case "greater":
                activate_action("IncreaseRating");
            break;
            
            case "comma":
            case "less":
                activate_action("DecreaseRating");
            break;

            case "KP_1":
                activate_action("RateOne");
            break;
            
            case "KP_2":
                activate_action("RateTwo");
            break;

            case "KP_3":
                activate_action("RateThree");
            break;
        
            case "KP_4":
                activate_action("RateFour");
            break;

            case "KP_5":
                activate_action("RateFive");
            break;

            case "KP_0":
                activate_action("RateUnrated");
            break;

            case "KP_9":
                activate_action("RateRejected");
            break;
            
            case "bracketright":
                activate_action("RotateClockwise");
            break;
            
            case "bracketleft":
                activate_action("RotateCounterclockwise");
            break;
            
            case "slash":
                activate_action("Flag");
            break;
            
            default:
                handled = false;
            break;
        }
        
        return handled;
    }
    
    protected override bool on_double_click(Gdk.EventButton event) {
        if (!(get_container() is FullscreenWindow)) {
            return_to_collection_on_release = true;
            
            return true;
        }
        
        AppWindow.get_instance().end_fullscreen();
        
        return base.on_double_click(event);
    }
    
    protected override bool on_left_released(Gdk.EventButton event) {
        if (return_to_collection_on_release) {
            return_to_collection_on_release = false;
            return_to_collection();
            
            return true;
        }
        
        return base.on_left_released(event);
    }
    
    protected override bool on_context_buttonpress(Gdk.EventButton event) {
        popup_context_menu(context_menu, event);

        return true;
    }

    protected override bool on_context_keypress() {
        popup_context_menu(context_menu);
        
        return true;
    }

    private void return_to_collection() {
        // Return to the exact page that opened the photo when it was launched
        // from a non-collection view such as People.
        if (return_override_page != null) {
            LibraryWindow.get_app().switch_to_page(return_override_page);
            
            return;
        }
        
        // Return to the previous page if it exists.
        if (null != return_page)
            LibraryWindow.get_app().switch_to_page(return_page);
        else
            LibraryWindow.get_app().switch_to_library_page();
    }
    
    private void on_remove_from_library() {
        LibraryPhoto photo = (LibraryPhoto) get_photo();
        
        Gee.Collection<LibraryPhoto> photos = new Gee.ArrayList<LibraryPhoto>();
        photos.add(photo);
        
        remove_from_app(photos, _("Remove From Library"), _("Removing Photo From Library"));
    }
    
    private void on_move_to_trash() {
        if (!has_photo())
            return;
        
        LibraryPhoto photo = (LibraryPhoto) get_photo();
        
        Gee.Collection<LibraryPhoto> photos = new Gee.ArrayList<LibraryPhoto>();
        photos.add(photo);
        
        // move on to next photo before executing
        on_next_photo();
        
        // this indicates there is only one photo in the controller, or about to be zero, so switch 
        // to the library page, which is guaranteed to be there when this disappears
        if (photo.equals(get_photo())) {
            if (get_container() is FullscreenWindow)
                ((FullscreenWindow) get_container()).close();
            
            LibraryWindow.get_app().switch_to_library_page();
        }
        
        get_command_manager().execute(new TrashUntrashPhotosCommand(photos, true));
    }
    
    private void on_flag_unflag() {
        if (has_photo()) {
            Gee.ArrayList<DataSource> photo_list = new Gee.ArrayList<DataSource>();
            photo_list.add(get_photo());
            get_command_manager().execute(new FlagUnflagCommand((Gee.Collection<MediaSource>) photo_list,
                !((LibraryPhoto) get_photo()).is_flagged()));
        }
    }
    
    private void on_photo_destroyed(DataSource source) {
        on_photo_removed((LibraryPhoto) source);
    }
    
    private void on_photo_removed(LibraryPhoto photo) {
        // only interested in current photo
        if (photo == null || !photo.equals(get_photo()))
            return;
        
        // move on to the next one in the collection
        on_next_photo();
        if (photo.equals(get_photo())) {
            // this indicates there is only one photo in the controller, or now zero, so switch 
            // to the Photos page, which is guaranteed to be there
            LibraryWindow.get_app().switch_to_library_page();
        }
    }

    private void on_print() {
        if (get_view().get_selected_count() > 0) {
            PrintManager.get_instance().spool_photo(
                (Gee.Collection<Photo>) get_view().get_selected_sources_of_type(typeof(Photo)));
        }
    }

    private void on_external_app_changed() {
        set_action_sensitive("ExternalEdit", has_photo() && 
            Config.get_instance().get_external_photo_app() != "");
    }
    
    private void on_external_edit() {
        if (!has_photo())
            return;
        
        try {
            AppWindow.get_instance().set_busy_cursor();
            get_photo().open_with_external_editor();
            AppWindow.get_instance().set_normal_cursor();
        } catch (Error err) {
            AppWindow.get_instance().set_normal_cursor();
            open_external_editor_error_dialog(err, get_photo());
        }

    }

    private void on_external_edit_raw() {
        if (!has_photo())
            return;
        
        if (get_photo().get_master_file_format() != PhotoFileFormat.RAW)
            return;
        
        try {
            AppWindow.get_instance().set_busy_cursor();
            get_photo().open_master_with_external_editor();
            AppWindow.get_instance().set_normal_cursor();
        } catch (Error err) {
            AppWindow.get_instance().set_normal_cursor();
            AppWindow.error_message(Resources.launch_editor_failed(err));
        }
    }
    
    private void on_send_to() {
        if (has_photo())
            DesktopIntegration.send_to((Gee.Collection<Photo>) get_view().get_selected_sources());
    }
    
    private void on_export() {
        if (!has_photo())
            return;
        
        ExportDialog export_dialog = new ExportDialog(_("Export Photo"));
        
        int scale;
        ScaleConstraint constraint;
        ExportFormatParameters export_params = ExportFormatParameters.last();
        if (!export_dialog.execute(out scale, out constraint, ref export_params))
            return;
        
        File save_as =
            ExportUI.choose_file(get_photo().get_export_basename_for_parameters(export_params));
        if (save_as == null)
            return;
        
        Scaling scaling = Scaling.for_constraint(constraint, scale, false);
        
        try {
            get_photo().export(save_as, scaling, export_params.quality,
                get_photo().get_export_format_for_parameters(export_params),
                export_params.mode == ExportFormatMode.UNMODIFIED);
        } catch (Error err) {
            AppWindow.error_message(_("Unable to export %s: %s").printf(save_as.get_path(), err.message));
        }
    }
    
    private void on_share() {
        if (get_view().get_count() > 0)
            ShareUI.share((Gee.Collection<MediaSource>) get_view().get_selected_sources());
    }
    
    private void on_view_menu() {
        update_zoom_menu_item_sensitivity();
    }

    private void on_increase_rating() {
        if (!has_photo() || get_photo_missing())
            return;
        
        SetRatingSingleCommand command = new SetRatingSingleCommand.inc_dec(get_photo(), true);
        get_command_manager().execute(command);
    
        update_rating_menu_item_sensitivity();
    }

    private void on_decrease_rating() {
        if (!has_photo() || get_photo_missing())
            return;
        
        SetRatingSingleCommand command = new SetRatingSingleCommand.inc_dec(get_photo(), false);
        get_command_manager().execute(command);

        update_rating_menu_item_sensitivity();
    }

    private void on_set_rating(Rating rating) {
        if (!has_photo() || get_photo_missing())
            return;
        
        SetRatingSingleCommand command = new SetRatingSingleCommand(get_photo(), rating);
        get_command_manager().execute(command);
        
        update_rating_menu_item_sensitivity();
    }

    private void on_rate_rejected() {
        on_set_rating(Rating.REJECTED);
    }
    
    private void on_rate_unrated() {
        on_set_rating(Rating.UNRATED);
    }

    private void on_rate_one() {
        on_set_rating(Rating.ONE);
    }

    private void on_rate_two() {
        on_set_rating(Rating.TWO);
    }

    private void on_rate_three() {
        on_set_rating(Rating.THREE);
    }

    private void on_rate_four() {
        on_set_rating(Rating.FOUR);
    }

    private void on_rate_five() {
        on_set_rating(Rating.FIVE);
    }

    private void update_rating_menu_item_sensitivity() {
        set_action_sensitive("RateRejected", get_photo().get_rating() != Rating.REJECTED);
        set_action_sensitive("RateUnrated", get_photo().get_rating() != Rating.UNRATED);
        set_action_sensitive("RateOne", get_photo().get_rating() != Rating.ONE);
        set_action_sensitive("RateTwo", get_photo().get_rating() != Rating.TWO);
        set_action_sensitive("RateThree", get_photo().get_rating() != Rating.THREE);
        set_action_sensitive("RateFour", get_photo().get_rating() != Rating.FOUR);
        set_action_sensitive("RateFive", get_photo().get_rating() != Rating.FIVE);
        set_action_sensitive("IncreaseRating", get_photo().get_rating().can_increase());
        set_action_sensitive("DecreaseRating", get_photo().get_rating().can_decrease());
    }

    private void on_metadata_altered(Gee.Map<DataObject, Alteration> map) {
        if (map.has_key(get_photo()) && map.get(get_photo()).has_subject("metadata"))
            repaint();
    }

    private void on_add_tags() {
        AddTagsDialog dialog = new AddTagsDialog();
        string[]? names = dialog.execute();
        if (names != null) {
            get_command_manager().execute(new AddTagsCommand(names, 
                (Gee.Collection<LibraryPhoto>) get_view().get_selected_sources()));
        }
    }

    private void on_modify_tags() {
        LibraryPhoto photo = (LibraryPhoto) get_view().get_selected_at(0).get_source();
        
        ModifyTagsDialog dialog = new ModifyTagsDialog(photo);
        Gee.ArrayList<Tag>? new_tags = dialog.execute();
        
        if (new_tags == null)
            return;
        
        get_command_manager().execute(new ModifyTagsCommand(photo, new_tags));
    }
}

/**
 * Recognizes text in an arbitrary on-screen crop without writing anything to
 * OcrLineTable.  The cropped pixbuf is saved to a temporary PNG, handed to the
 * active OCR provider, and always removed in a finally block.
 */
private class OcrCropJob : BackgroundJob {
    public Gdk.Pixbuf crop;
    public Spit.MediaAnalysis.Descriptor descriptor;
    public int generation;
    public string text = "";
    public string error_text = "";
    public bool failed = false;

    public OcrCropJob(Object owner, Gdk.Pixbuf crop,
        Spit.MediaAnalysis.Descriptor descriptor, int generation,
        CompletionCallback completed, CancellationCallback cancelled) {
        base (owner, completed, new Cancellable(), cancelled);

        this.crop = crop;
        this.descriptor = descriptor;
        this.generation = generation;
    }

    public override void execute() {
        if (is_cancelled())
            return;

        string? directory = null;
        string? path = null;

        try {
            directory = DirUtils.make_tmp("shotbetter-ocr-crop-XXXXXX");
            path = Path.build_filename(directory, "crop.png");
            crop.save(path, "png", "compression", "1", null);

            if (is_cancelled())
                return;

            Spit.MediaAnalysis.MediaItem item = new Spit.MediaAnalysis.MediaItem(
                File.new_for_path(path), 0, false, crop.get_width(), crop.get_height(),
                null, 1, true);

            Gee.Collection<Spit.MediaAnalysis.Result> results =
                Analysis.analyze_with(descriptor, item, get_cancellable());

            if (is_cancelled())
                return;

            text = build_text(results);
        } catch (Error err) {
            if (!is_cancelled()) {
                failed = true;
                error_text = err.message;
            }
        } finally {
            if (path != null)
                FileUtils.unlink(path);
            if (directory != null)
                DirUtils.remove(directory);
        }
    }

    private static string build_text(Gee.Collection<Spit.MediaAnalysis.Result> results) {
        StringBuilder builder = new StringBuilder();
        int last_block = int.MIN;
        int last_paragraph = int.MIN;
        double last_bottom = -1.0;

        foreach (Spit.MediaAnalysis.Result result in results) {
            if (result.kind != Spit.MediaAnalysis.ResultKind.TEXT)
                continue;

            string? value = result.value;
            if (value == null || value.strip() == "")
                continue;

            bool grouped = result.block_index >= 0 && result.paragraph_index >= 0;
            bool new_paragraph;

            if (grouped) {
                new_paragraph = result.block_index != last_block
                    || result.paragraph_index != last_paragraph;
                last_block = result.block_index;
                last_paragraph = result.paragraph_index;
            } else {
                new_paragraph = builder.len > 0
                    && (!result.has_box() || result.box_y > last_bottom
                        + result.box_height * 0.6);
            }

            if (builder.len > 0) {
                builder.append_c('\n');
                if (new_paragraph)
                    builder.append_c('\n');
            }

            builder.append(value);

            if (result.has_box())
                last_bottom = result.box_y + result.box_height;
        }

        return builder.str;
    }
}

