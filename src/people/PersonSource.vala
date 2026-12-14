/* Copyright 2026
 *
 * This software is licensed under the GNU Lesser General Public License
 * (version 2.1 or later).  See the COPYING file in this distribution.
 */

namespace People {

public delegate void PersonThumbnailCallback(Gdk.Pixbuf? pixbuf, Error? err);

private class PersonFaceRequest : Object {
    public int64 person_id = -1;
    public FaceDetectionRow? face = null;
    public LibraryPhoto? photo = null;
    public CropPlan plan = CropPlan();
    public Scaling scaling = Scaling.for_original();
    public Gdk.Pixbuf? fallback_preview = null;
    public string source_id = "";
}

private class PersonFaceFetch : Object {
    public PersonFaceRequest request;
    public Gee.ArrayList<PersonFetchWaiter> waiters =
        new Gee.ArrayList<PersonFetchWaiter>();
    public PersonCropJob? job = null;

    public PersonFaceFetch(PersonFaceRequest request) {
        this.request = request;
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
    public PersonFaceRequest request;
    public Thumbnails? thumbnails = null;
    public Error? err = null;

    public PersonCropJob(Object owner, PersonFaceRequest request,
        CompletionCallback callback) {
        base(owner, callback);
        this.request = request;
    }

    public override JobPriority get_priority() {
        return JobPriority.NORMAL;
    }

    public override void execute() {
        if (is_cancelled())
            return;

        thumbnails = PersonSource.build_thumbnails(request);
    }
}

private class PersonThumbnailService : Object {
    private static PersonThumbnailService? instance = null;
    private Workers workers = new Workers(1, false);
    private Gee.HashMap<string, PersonFaceFetch> pending =
        new Gee.HashMap<string, PersonFaceFetch>(str_hash, str_equal, direct_equal);

    public static PersonThumbnailService get_instance() {
        if (instance == null)
            instance = new PersonThumbnailService();

        return instance;
    }

    public void fetch_async(PersonSource source, int scale,
        owned PersonThumbnailCallback callback, Cancellable? cancellable = null) {
        if (cancellable != null && cancellable.is_cancelled())
            return;

        Gdk.Pixbuf? cached = source.fetch_cached(scale);
        if (cached != null) {
            callback(cached, null);
            return;
        }

        string key = source.get_source_id();
        PersonFaceFetch? fetch = pending.get(key);
        if (fetch != null) {
            fetch.waiters.add(new PersonFetchWaiter(scale, (owned) callback,
                cancellable));
            return;
        }

        PersonFaceRequest? request = source.create_request();
        if (request == null) {
            callback(null, null);
            return;
        }

        PersonFaceFetch new_fetch = new PersonFaceFetch(request);
        new_fetch.waiters.add(new PersonFetchWaiter(scale, (owned) callback,
            cancellable));
        pending.set(key, new_fetch);

        PersonCropJob job = new PersonCropJob(this, request, on_job_completed);
        new_fetch.job = job;
        workers.enqueue(job);
    }

    private void on_job_completed(BackgroundJob background_job) {
        PersonCropJob job = (PersonCropJob) background_job;
        string key = job.request.source_id;
        PersonFaceFetch? fetch = pending.get(key);
        if (fetch != null && fetch.job == job)
            pending.unset(key);

        if (fetch == null || fetch.job != job)
            return;

        if (job.thumbnails == null || job.request.face == null) {
            foreach (PersonFetchWaiter waiter in fetch.waiters) {
                if (waiter.cancellable != null && waiter.cancellable.is_cancelled())
                    continue;
                waiter.callback(null, job.err);
            }

            return;
        }

        // If the photo was edited while the job was in flight, its revision
        // (and therefore source id) changed.  Drop the stale result rather than
        // caching it under the old key.
        PersonSource cache_source = new PersonSource(job.request.person_id,
            job.request.face);
        if (cache_source.get_source_id() != key) {
            foreach (PersonFetchWaiter waiter in fetch.waiters) {
                if (waiter.cancellable != null && waiter.cancellable.is_cancelled())
                    continue;
                waiter.callback(null, null);
            }

            return;
        }

        try {
            ThumbnailCache.import_thumbnails(cache_source, job.thumbnails);
        } catch (Error store_error) {
            warning("Unable to cache person thumbnail: %s", store_error.message);
        }

        Gdk.Pixbuf? big = job.thumbnails.get(ThumbnailCache.Size.BIG);
        Gdk.Pixbuf? medium = job.thumbnails.get(ThumbnailCache.Size.MEDIUM);
        foreach (PersonFetchWaiter waiter in fetch.waiters) {
            if (waiter.cancellable != null && waiter.cancellable.is_cancelled())
                continue;

            Gdk.Pixbuf? result = (ThumbnailCache.Size.get_best_size(waiter.scale)
                == ThumbnailCache.Size.BIG) ? big : medium;
            waiter.callback(result, null);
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
     * crop plan, decode scaling and optional cached preview fallback.  The
     * worker only decodes/crops and never touches SQLite or GTK.
     */
    internal PersonFaceRequest? create_request() {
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

        // Best-effort fallback if the source decode fails or the file is gone.
        // This is read on the GTK loop; the worker only uses the captured copy.
        try {
            request.fallback_preview = photo.get_thumbnail(ThumbnailCache.Size.BIG);
        } catch (Error err) {
            request.fallback_preview = null;
        }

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
        if (crop == null && request.fallback_preview != null)
            crop = crop_pixbuf(request.fallback_preview, request.plan);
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

    public static Gdk.Pixbuf create_placeholder_pixbuf(int scale) {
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

        return pixbuf;
    }
}

}
