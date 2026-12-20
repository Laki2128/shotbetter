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

public delegate void PersonThumbnailCallback(Gdk.Pixbuf? pixbuf, Error? err);

private class PersonFaceRequest : Object {
    public int64 person_id = -1;
    public FaceDetectionRow? face = null;
    public LibraryPhoto? photo = null;
    public CropPlan plan = CropPlan();
    public Scaling scaling = Scaling.for_original();
    // The cached photo thumbnail is read by the worker instead of the GTK loop.
    public string fallback_source_id = "";
    public PhotoFileFormat fallback_format = PhotoFileFormat.JFIF;
    public string source_id = "";
    // Exact scale the requesting item paints at; rendered on the worker so the
    // GTK loop never rescales a tile pixbuf.
    public int display_scale = 0;
}

private class PersonFaceFetch : Object {
    public PersonSource source;
    public string source_id;
    public PhotoFileFormat format;
    public int scale;
    public PersonFaceRequest? request = null;
    public Gee.ArrayList<PersonFetchWaiter> waiters =
        new Gee.ArrayList<PersonFetchWaiter>();
    public BackgroundJob? job = null;

    public PersonFaceFetch(PersonSource source, string source_id,
        PhotoFileFormat format, int scale) {
        this.source = source;
        this.source_id = source_id;
        this.format = format;
        this.scale = scale;
    }

    public string get_key() {
        return "%s|%d".printf(source_id, scale);
    }
}

private class PersonFetchWaiter : Object {
    public int scale;
    public PersonThumbnailCallback callback;
    public Cancellable? cancellable;

    public PersonFetchWaiter(int scale, owned PersonThumbnailCallback callback,
        Cancellable? cancellable) {
        this.scale = scale;
        this.callback = (owned) callback;
        this.cancellable = cancellable;
    }
}

private class PersonCropJob : BackgroundJob {
    public PersonFaceFetch fetch;
    public Thumbnails? thumbnails = null;
    public Gdk.Pixbuf? display_image = null;
    public Error? err = null;

    public PersonCropJob(Object owner, PersonFaceFetch fetch,
        CompletionCallback callback) {
        base(owner, callback);
        this.fetch = fetch;
    }

    public override JobPriority get_priority() {
        return JobPriority.NORMAL;
    }

    public override void execute() {
        if (is_cancelled() || fetch.request == null)
            return;

        thumbnails = PersonSource.build_thumbnails(fetch.request);
        if (thumbnails == null)
            return;

        Gdk.Pixbuf? big = thumbnails.get(ThumbnailCache.Size.BIG);
        if (big != null && fetch.request.display_scale > 0
            && fetch.request.display_scale != big.width) {
            display_image = PersonSource.scale_square(big,
                fetch.request.display_scale);
        }
    }
}

/**
 * Decodes an already-generated person crop from the thumbnail cache and scales
 * it for the requesting item.  Runs on a worker thread so scrolling never
 * blocks the GTK loop on JPEG decoding or pixbuf resizing.
 */
private class PersonReadJob : BackgroundJob {
    public PersonFaceFetch fetch;
    public Gdk.Pixbuf? result = null;

    public PersonReadJob(Object owner, PersonFaceFetch fetch,
        CompletionCallback callback) {
        base(owner, callback);
        this.fetch = fetch;
    }

    public override JobPriority get_priority() {
        return JobPriority.HIGH;
    }

    public override void execute() {
        if (is_cancelled())
            return;

        Gdk.Pixbuf? cached = ThumbnailCache.read_cached_file(fetch.source_id,
            fetch.format, ThumbnailCache.Size.BIG);
        if (cached == null) {
            cached = ThumbnailCache.read_cached_file(fetch.source_id, fetch.format,
                ThumbnailCache.Size.MEDIUM);
        }
        if (cached == null)
            return;

        result = PersonSource.scale_square(cached, fetch.scale);
    }
}

private class PersonThumbnailService : Object {
    private const int MAX_RENDERED_ENTRIES = 96;
    private const ulong MAX_RENDERED_BYTES = 24 * 1024 * 1024;
    private static PersonThumbnailService? instance = null;
    // Several workers so a page of key faces fills in parallel instead of one
    // full-size photo decode at a time.
    private Workers workers = new Workers(Workers.threads_per_cpu(1), false);
    private Gee.HashMap<string, PersonFaceFetch> pending =
        new Gee.HashMap<string, PersonFaceFetch>(str_hash, str_equal, direct_equal);
    // Recently rendered tiles at their exact display size, so re-exposing an
    // item paints immediately instead of re-reading and rescaling the file.
    // Keys carry the source id (and therefore the photo's rendering revision),
    // so a stale crop is never served.
    private Gee.HashMap<string, Gdk.Pixbuf> rendered =
        new Gee.HashMap<string, Gdk.Pixbuf>(str_hash, str_equal, direct_equal);
    private Gee.ArrayList<string> rendered_order = new Gee.ArrayList<string>();
    private ulong rendered_bytes = 0;

    public static PersonThumbnailService get_instance() {
        if (instance == null)
            instance = new PersonThumbnailService();

        return instance;
    }

    /**
     * Returns an already-rendered tile at this exact scale without touching the
     * disk.  Only meaningful on the GTK loop.
     */
    public Gdk.Pixbuf? peek(PersonSource source, int scale) {
        return rendered.get("%s|%d".printf(source.get_source_id(), scale));
    }

    public void fetch_async(PersonSource source, int scale,
        owned PersonThumbnailCallback callback, Cancellable? cancellable = null) {
        if (cancellable != null && cancellable.is_cancelled())
            return;

        Gdk.Pixbuf? ready = peek(source, scale);
        if (ready != null) {
            callback(ready, null);

            return;
        }

        string source_id = source.get_source_id();
        string key = "%s|%d".printf(source_id, scale);
        PersonFaceFetch? fetch = pending.get(key);
        if (fetch != null) {
            fetch.waiters.add(new PersonFetchWaiter(scale, (owned) callback,
                cancellable));

            return;
        }

        PersonFaceFetch new_fetch = new PersonFaceFetch(source, source_id,
            source.get_preferred_thumbnail_format(), scale);
        new_fetch.waiters.add(new PersonFetchWaiter(scale, (owned) callback,
            cancellable));
        pending.set(key, new_fetch);

        // A cheap existence probe on the GTK loop; every read, decode and
        // rescale happens on a worker thread.
        if (ThumbnailCache.exists(source))
            start_read(new_fetch);
        else
            start_crop(new_fetch);
    }

    private void start_read(PersonFaceFetch fetch) {
        PersonReadJob job = new PersonReadJob(this, fetch, on_read_completed);
        fetch.job = job;
        workers.enqueue(job);
    }

    private void start_crop(PersonFaceFetch fetch) {
        fetch.request = fetch.source.create_request(fetch.scale);
        if (fetch.request == null) {
            finish(fetch, null, null);

            return;
        }

        PersonCropJob job = new PersonCropJob(this, fetch, on_crop_completed);
        fetch.job = job;
        workers.enqueue(job);
    }

    private void on_read_completed(BackgroundJob background_job) {
        PersonReadJob job = (PersonReadJob) background_job;
        PersonFaceFetch fetch = job.fetch;

        if (job.result == null && !job.is_cancelled()) {
            // The cached file disappeared or is unreadable; rebuild the crop
            // from the original photo.
            start_crop(fetch);

            return;
        }

        finish(fetch, job.result, null);
    }

    private void on_crop_completed(BackgroundJob background_job) {
        PersonCropJob job = (PersonCropJob) background_job;
        PersonFaceFetch fetch = job.fetch;
        PersonFaceRequest? request = fetch.request;

        if (job.thumbnails == null || request == null || request.face == null) {
            finish(fetch, null, job.err);

            return;
        }

        // If the photo was edited while the job was in flight, its revision
        // (and therefore source id) changed.  Drop the stale result rather than
        // caching it under the old key.
        PersonSource cache_source = new PersonSource(request.person_id, request.face);
        if (cache_source.get_source_id() != fetch.source_id) {
            finish(fetch, null, null);

            return;
        }

        try {
            ThumbnailCache.import_thumbnails(cache_source, job.thumbnails);
        } catch (Error store_error) {
            warning("Unable to cache person thumbnail: %s", store_error.message);
        }

        Gdk.Pixbuf? result = job.display_image;
        if (result == null) {
            result = (ThumbnailCache.Size.get_best_size(fetch.scale)
                == ThumbnailCache.Size.BIG)
                ? job.thumbnails.get(ThumbnailCache.Size.BIG)
                : job.thumbnails.get(ThumbnailCache.Size.MEDIUM);
        }

        finish(fetch, result, null);
    }

    private void finish(PersonFaceFetch fetch, Gdk.Pixbuf? pixbuf, Error? err) {
        string key = fetch.get_key();
        PersonFaceFetch? stored = pending.get(key);
        if (stored == fetch)
            pending.unset(key);

        if (pixbuf != null)
            remember(key, pixbuf);

        foreach (PersonFetchWaiter waiter in fetch.waiters) {
            if (waiter.cancellable != null && waiter.cancellable.is_cancelled())
                continue;

            waiter.callback(pixbuf, err);
        }
    }

    private void remember(string key, Gdk.Pixbuf pixbuf) {
        Gdk.Pixbuf? existing = rendered.get(key);
        if (existing != null) {
            rendered_bytes -= (ulong) existing.get_rowstride() * (ulong) existing.get_height();
            rendered_order.remove(key);
        }

        rendered.set(key, pixbuf);
        rendered_order.add(key);
        rendered_bytes += (ulong) pixbuf.get_rowstride() * (ulong) pixbuf.get_height();

        while (rendered_order.size > MAX_RENDERED_ENTRIES
            || (rendered_bytes > MAX_RENDERED_BYTES && rendered_order.size > 1)) {
            string oldest = rendered_order[0];
            rendered_order.remove_at(0);
            Gdk.Pixbuf? evicted = rendered.get(oldest);
            rendered_bytes -= (evicted != null)
                ? (ulong) evicted.get_rowstride() * (ulong) evicted.get_height() : 0;
            rendered.unset(oldest);
        }
    }
}

/**
 * A ThumbnailSource for one person's key face.
 *
 * The crop is decoded from the real photo source at a crop-aware resolution
 * (never from the 360 px photo thumbnail), honouring the non-destructive
 * orientation/crop/colour pipeline.  The square crop is stored through the
 * normal ThumbnailCache keyed by person, face and the photo's rendering
 * revision; PersonItem clips it to a circle at paint time.  The source id is
 * versioned so older blurry crops are ignored and regenerated once.
 */
public class PersonSource : ThumbnailSource {
    public const string TYPENAME = "person";
    private const int SOURCE_VERSION = 2;

    public int64 person_id { get; private set; }
    public FaceDetectionRow? face { get; private set; }
    private string source_id;

    public PersonSource(int64 person_id, FaceDetectionRow? face) {
        base (person_id);

        this.person_id = person_id;
        this.face = face;
        this.source_id = build_source_id(person_id, face);
        People.ensure_photo_signals_connected();
    }

    public static string build_source_id(int64 person_id, FaceDetectionRow? face) {
        int64 face_id = (face != null) ? face.id : -1;
        string photo_part = "none";
        string revision = "none";
        if (face != null && face.photo_id >= 0) {
            photo_part = face.photo_id.to_string();
            if (LibraryPhoto.global != null) {
                LibraryPhoto? photo = LibraryPhoto.global.fetch(PhotoID(face.photo_id));
                if (photo != null)
                    revision = photo.get_people_face_revision();
            }
        }

        return "person-v%d-%s-face-%s-photo-%s-%s".printf(SOURCE_VERSION,
            person_id.to_string(), face_id.to_string(), photo_part, revision);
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
        return source_id;
    }

    /**
     * Returns an already-generated thumbnail without decoding.  Returns null
     * when the cache entry does not exist yet.
     */
    public Gdk.Pixbuf? fetch_cached(int scale) {
        try {
            return ThumbnailCache.fetch(this, scale);
        } catch (Error err) {
            return null;
        }
    }

    /**
     * Returns a tile that was already rendered at exactly this scale, without
     * touching the disk.  Used by items that are exposed again after scrolling
     * so they paint without a placeholder flash.  GTK-loop only.
     */
    public Gdk.Pixbuf? fetch_rendered(int scale) {
        return PersonThumbnailService.get_instance().peek(this, scale);
    }

    public void fetch_async(int scale, owned PersonThumbnailCallback callback,
        Cancellable? cancellable = null) {
        PersonThumbnailService.get_instance().fetch_async(this, scale,
            (owned) callback, cancellable);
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
        PersonFaceRequest? request = create_request();
        if (request == null)
            return create_placeholder_pixbuf(scale);

        Thumbnails? thumbnails = build_thumbnails(request);
        if (thumbnails == null)
            return create_placeholder_pixbuf(scale);

        try {
            ThumbnailCache.import_thumbnails(this, thumbnails);
        } catch (Error err) {
            warning("Unable to cache person thumbnail: %s", err.message);
        }

        Gdk.Pixbuf? big = thumbnails.get(ThumbnailCache.Size.BIG);
        Gdk.Pixbuf? medium = thumbnails.get(ThumbnailCache.Size.MEDIUM);

        return (requested == ThumbnailCache.Size.BIG) ? big : medium;
    }

    public override PhotoFileFormat get_preferred_thumbnail_format() {
        return PhotoFileFormat.JFIF;
    }

    /**
     * Captures everything the worker needs on the GTK loop: mapped face box,
     * crop plan and decode scaling.  The worker only decodes/crops and never
     * touches SQLite or GTK.  The cached photo thumbnail used as a fallback is
     * located on the worker so no JPEG is decoded on the GTK loop here.
     */
    internal PersonFaceRequest? create_request(int display_scale = 0) {
        if (face == null || face.id < 0 || face.photo_id < 0)
            return null;

        if (LibraryPhoto.global == null)
            return null;

        LibraryPhoto? photo = LibraryPhoto.global.fetch(PhotoID(face.photo_id));
        if (photo == null || photo.is_trashed() || photo.is_offline())
            return null;
        if (photo.get_file_format() == PhotoFileFormat.RAW)
            return null;

        // Load deferred transformation payload on the GTK loop so the worker's
        // get_pixbuf() never touches SQLite.
        photo.has_transformations();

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

        double nx = (double) display_box.left / (double) displayed.width;
        double ny = (double) display_box.top / (double) displayed.height;
        double nw = (double) display_box.get_width() / (double) displayed.width;
        double nh = (double) display_box.get_height() / (double) displayed.height;
        CropPlan plan = PersonCropGeometry.plan_crop(nx, ny, nw, nh,
            displayed.width, displayed.height, ThumbnailCache.Size.BIG.get_scale(),
            PersonCropGeometry.MAX_DECODE_EDGE);
        if (!plan.valid)
            return null;

        PersonFaceRequest request = new PersonFaceRequest();
        request.person_id = person_id;
        request.face = face;
        request.photo = photo;
        request.plan = plan;
        request.scaling = Scaling.for_best_fit(plan.decode_long_edge, false);
        request.source_id = source_id;
        request.display_scale = display_scale;

        // Best-effort fallback if the source decode fails or the file is gone.
        // Only the identifiers are captured here; the worker reads the cached
        // photo thumbnail from disk if it actually needs it.
        request.fallback_source_id = photo.get_source_id();
        request.fallback_format = photo.get_preferred_thumbnail_format();

        return request;
    }

    internal static Thumbnails? build_thumbnails(PersonFaceRequest request) {
        if (request.photo == null || !request.plan.valid)
            return null;

        Gdk.Pixbuf? decoded = null;
        try {
            decoded = request.photo.get_pixbuf(request.scaling);
        } catch (Error err) {
            decoded = null;
        }

        Gdk.Pixbuf? crop = null;
        if (decoded != null && decoded.width > 0 && decoded.height > 0)
            crop = crop_pixbuf(decoded, request.plan);
        if (crop == null && request.fallback_source_id != "") {
            Gdk.Pixbuf? preview = ThumbnailCache.read_cached_file(
                request.fallback_source_id, request.fallback_format,
                ThumbnailCache.Size.BIG);
            if (preview != null)
                crop = crop_pixbuf(preview, request.plan);
        }
        if (crop == null)
            return null;

        Gdk.Pixbuf big = scale_square(crop, ThumbnailCache.Size.BIG.get_scale(),
            Gdk.InterpType.HYPER);
        Gdk.Pixbuf medium = scale_square(big, ThumbnailCache.Size.MEDIUM.get_scale(),
            Gdk.InterpType.HYPER);
        Thumbnails thumbnails = new Thumbnails();
        thumbnails.set(ThumbnailCache.Size.BIG, big);
        thumbnails.set(ThumbnailCache.Size.MEDIUM, medium);

        return thumbnails;
    }

    internal static Gdk.Pixbuf? crop_pixbuf(Gdk.Pixbuf source, CropPlan plan) {
        int crop_x;
        int crop_y;
        int crop_size;
        PersonCropGeometry.crop_rect_for_dimensions(plan, source.width, source.height,
            out crop_x, out crop_y, out crop_size);
        if (crop_size <= 0)
            return null;

        return new Gdk.Pixbuf.subpixbuf(source, crop_x, crop_y, crop_size,
            crop_size);
    }

    internal static Gdk.Pixbuf scale_square(Gdk.Pixbuf pixbuf, int scale,
        Gdk.InterpType interp = Gdk.InterpType.HYPER) {
        if (pixbuf.width == scale && pixbuf.height == scale)
            return pixbuf.copy();

        Gdk.Pixbuf? scaled = pixbuf.scale_simple(scale, scale, interp);

        return (scaled != null) ? scaled : pixbuf.copy();
    }

    // Avatar placeholders are identical per scale; loading the themed icon for
    // every exposed tile showed up while scrolling large People pages.
    private static Gee.HashMap<int, Gdk.Pixbuf> placeholder_map =
        new Gee.HashMap<int, Gdk.Pixbuf>();

    public static Gdk.Pixbuf create_placeholder_pixbuf(int scale) {
        Gdk.Pixbuf? cached = placeholder_map.get(scale);
        if (cached != null)
            return cached;

        Gdk.Pixbuf pixbuf = new Gdk.Pixbuf(Gdk.Colorspace.RGB, true, 8, scale, scale);
        pixbuf.fill(0x404040ff);

        try {
            Gdk.Pixbuf icon = Gtk.IconTheme.get_default().load_icon("avatar-default",
                (int) (scale * 0.6), 0);
            icon.composite(pixbuf, (scale - icon.width) / 2,
                (scale - icon.height) / 2, icon.width, icon.height,
                (scale - icon.width) / 2, (scale - icon.height) / 2, 1.0, 1.0,
                Gdk.InterpType.BILINEAR, 255);
        } catch (Error err) {
            // A plain circle is fine when the theme has no avatar icon.
        }

        placeholder_map.set(scale, pixbuf);

        return pixbuf;
    }
}

}
