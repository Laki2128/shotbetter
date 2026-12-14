# Plan: fix low-resolution face key photos and people with missing pictures

## Symptoms

1. Face key photos (People overview tiles, person header, suggestion/merge/key-photo
   dialogs) are blurry or pixelated, especially for faces that occupy a small part
   of the original photo.
2. Some person tiles show a placeholder avatar (or their person page is empty)
   even though the tile/header says the person has photos.

## Root causes

### Low-resolution key faces

`People.PersonSource.build_crop()` in `src/people/PersonSource.vala` builds the
face crop from:

```vala
photo.get_preview_pixbuf(Scaling.for_best_fit(720, true))
```

But `LibraryPhoto.get_preview_pixbuf()` (`src/Photo.vala`) is only a wrapper
around the cached `ThumbnailCache.Size.BIG` thumbnail (360 px long edge), and
then scales that thumbnail *up* to 720 px because `scale_up` is true:

```vala
Gdk.Pixbuf pixbuf = get_thumbnail(ThumbnailCache.Size.BIG);
return scaling.perform_on_pixbuf(pixbuf, Gdk.InterpType.BILINEAR, true);
```

So the crop is generated from an already downsampled thumbnail that was then
upscaled again, and the face patch is finally scaled to the 360/128 px cache
sizes. A small face gets only a few dozen source pixels, then is stretched.

Secondary problems in the same path:

- `PersonSource.create_thumbnail()` uses fixed cached sizes and always builds
  `BIG` (360) then scales to `MEDIUM` (128). The source id is only
  `person-<id>-face-<face_id>`; cached blurry crops from older builds are never
  invalidated, and cache entries also go stale after rotations, crops or other
  non-destructive photo edits.
- `build_crop()` resolves the photo with `LibraryPhoto.global.fetch()` and calls
  `get_preview_pixbuf()` synchronously on the GTK loop. `get_preview_pixbuf()`
  fails if the photo's cached thumbnail is missing/unreadable, so the face falls
  back to a placeholder even though the original file is available. Decoding a
  full-resolution source synchronously in `PersonItem.exposed()` would stall
  scrolling.

### People with no pictures despite a non-zero photo count

`PersonTable.PEOPLE_COLUMNS` (`src/db/PersonTable.vala`) computes `photo_count`
as distinct `FaceDetectionTable.photo_id` rows joined to `PhotoTable`, excluding
only trash (`flags & 4 = 0`). That does not match what `PersonPage` can actually
show:

- **Offline/missing photos**: `LibraryPhoto.init()` (`src/Photo.vala`) puts rows
  with `FLAG_OFFLINE` (`flags & 8`) in the offline holding tank instead of the
  main `LibraryPhoto.global` collection. `PersonTable` still counts them, but
  `PersonPage.load_photos()` uses `LibraryPhoto.global.fetch()`, which returns
  `null` for them. A person whose photos are all offline therefore says
  "N Photos" while showing zero pictures and a placeholder key face.
- **RAW / skipped rows**: `LibraryPhoto.init()` skips RAW rows left from older
  libraries. They remain in `PhotoTable` and are counted by the SQL query, but
  `LibraryPhoto.global.fetch()` never returns them.
- **Trashed/offline cover faces**: `FaceDetectionTable.get_cover_faces()` and
  `PersonPage.choose_cover()` (`PeopleDialogs.choose_cover()` repeats the same
  logic) do not filter faces by photo availability. An explicit `cover_face_id`
  or the highest-quality fallback face can belong to a trashed/offline/skipped
  photo, so the tile/header gets a placeholder even when the person has other
  usable photos. The cover query also does not defensively exclude
  `FaceState.REJECTED` rows.
- **KeyPhotoDialog** lists every face returned by `get_for_person()`, including
  faces whose photos cannot be fetched.

There is no single definition of "a photo this person can show" shared by the
count query, cover selection, person page and key-photo chooser.

## Design decisions

1. **Decode key faces from the real source at the needed resolution**, not from
   the 360 px thumbnail preview. Keep the existing non-destructive transformation
   pipeline (`photo.get_pixbuf(Scaling...)`) so orientation, crop, baseline edits
   and colour adjustments are honoured exactly as in the photo view and face
   indexer.
2. **Compute the decode scale from the face crop size.** A face covering a small
   fraction of the frame needs a larger decoded image for its crop to be at
   least `ThumbnailCache.Size.BIG` (360) pixels. Cap the decode long edge (e.g.
   4096 px, matching `FaceIndexer.PREPARE_MAX_EDGE`) and never scale above the
   source image's actual resolution.
3. **Make key-face generation asynchronous and cache-safe.** Keep cached faces
   fast, coalesce in-flight requests, generate missing/stale crops on a worker,
   and update the UI on the GTK loop. Never cache placeholders.
4. **Use one canonical "available person photo" predicate everywhere.** Match
   the main `LibraryPhoto.global` collection: the `PhotoTable` row exists, is
   not trashed (`flags & 4 = 0`), is not offline (`flags & 8 = 0`), and is not a
   skipped RAW row (`file_format != RAW`). This is the same set that
   `LibraryPhoto.init()` indexes. Offline photos remain in the existing Missing
   Files view, not in People counts/gallery.
5. **Never let an unavailable face become the cover.** Filter cover candidates
   with the same predicate, keep explicit-cover preference among available
   faces, and fall back to the best available face when the cover is stale or
   unusable.
6. **Be honest about people with zero available photos.** A named person whose
   photos are only offline/trashed should not disappear silently or claim
   photos it cannot show. Keep the named tile visible with a clear
   "No available photos" state (or an equivalent explicit empty state on the
   person page), while unnamed people with no available photos stay suppressed
   as before.

## Implementation steps

### 1. Shared availability predicate (`src/db/PersonTable.vala`, `src/db/FaceDetectionTable.vala`)

- Add a shared SQL predicate/constant, e.g. `PERSON_PHOTO_AVAILABLE`:
  - `JOIN PhotoTable ph ON ph.id = f.photo_id`
  - `(COALESCE(ph.flags, 0) & 4) = 0` (not trashed)
  - `(COALESCE(ph.flags, 0) & 8) = 0` (not offline)
  - `ph.file_format != 1` (RAW is serialized as 1 and skipped by
    `LibraryPhoto.init()`)
  - defensively `f.state != FaceState.REJECTED`
- Use it in `PersonTable.PEOPLE_COLUMNS` for `photo_count`.
- Add a filtered face query for the people UI (e.g.
  `FaceDetectionTable.get_visible_for_person(person_id)` /
  `get_available_face_ids_for_person(person_id)`), and reuse the predicate in
  `get_cover_faces()` and suggestion dialog/cover selections where appropriate.
- Keep the raw `get_for_person()` for undo/merge/cleanup logic that needs every
  stored face regardless of current photo state.
- Document that `offline` photos are intentionally excluded to match the main
  library collection; update the comment in `PersonTable.PEOPLE_COLUMNS`.

### 2. Cover selection and key-photo UI

- `FaceDetectionTable.get_cover_faces()`:
  - filter with the availability predicate;
  - prefer explicit `person.cover_face_id` only if that face is available;
  - otherwise choose highest quality/confidence among available faces;
  - return only one available cover per person as today.
- `PersonPage.load_key_face()` / `choose_cover()`:
  - stop duplicating cover selection; use the filtered available faces (or a
    shared helper) so the header matches the overview tile.
  - add fallback candidate iteration: if rendering the chosen cover fails
    (unreadable/offline/corrupt source), try the next-best available face before
    showing a placeholder.
- `PeopleDialogs.KeyPhotoDialog`:
  - list only available faces; optionally show unavailable faces disabled with a
    reason instead of letting the user pick an unrenderable cover.
- `SuggestionReviewDialog`:
  - gracefully handle a suggestion face whose photo is currently unavailable
    (skip/clear/disable rather than an empty image paired with an active
    decision).
- `PersonPage.load_photos()`:
  - fetch with `LibraryPhoto.global.fetch()`; if the SQL filter and the global
    collection disagree for a row, log a warning and exclude it from both the
    count and the displayed list. Verify after loading that displayed count
    matches the person row; update the count label from the actual available
    set if needed.
- `DirectoryPage.reload()`:
  - keep unnamed people with `photo_count == 0` suppressed;
  - for named people with zero available photos, show the tile with a clear
    subtitle/tooltip ("No available photos") and render a placeholder; opening
    the person page shows a dedicated empty-state explanation instead of a blank
    gallery. Ensure sorting and filters still behave correctly.

### 3. High-resolution key-face pipeline (`src/people/PersonSource.vala`, new helper if useful)

- Replace the `get_preview_pixbuf(720)` call with source decoding through
  `LibraryPhoto.get_pixbuf(Scaling.for_best_fit(needed_long_edge, false))`.
- Refactor crop geometry into a pure helper (easy to unit test):
  1. map the stored master-space face box through
     `photo.master_to_display_box()` using the displayed dimensions;
  2. compute the padded square crop in displayed normalised coordinates,
     clamped to the displayed image bounds;
  3. compute the source scale needed so the crop square is at least the target
     cached size (360 px), based on `crop_side / displayed_long_edge`;
     cap the decoded long edge (e.g. 4096), never upscale past the source
     display resolution;
  4. decode once with `photo.get_pixbuf(...)`, map the crop to the actual
     returned pixbuf dimensions (decoders may return approximate dimensions),
     crop the square, then downsample with a high-quality interpolation (`HYPER`)
     to `ThumbnailCache.Size.BIG` (360) and `MEDIUM` (128).
- Handle small source images by allowing final scaling up to cache size (only
  after using all available source pixels). If source decode fails, optionally
  fall back to the cached photo thumbnail for a best-effort image; if that also
  fails return a placeholder without caching it.
- Preserve the existing circular crop at paint time; do not bake the circle into
  the cached image.

### 4. Async generation, caching and invalidation (`src/people/PersonSource.vala`, `PersonItem.vala`, `PersonPage.vala`, `PeopleDialogs.vala`)

- Add an asynchronous fetch API for `PersonSource` (e.g.
  `fetch_async(scale, callback, cancellable)`) that:
  - returns a cached thumbnail immediately when present;
  - coalesces duplicate requests for the same source/scale;
  - runs source decode/crop on a worker (follow `FaceIndexer`'s worker pattern:
    no SQLite access and no GTK calls from the worker; capture immutable face
    box/photo metadata on the GTK loop first);
  - delivers the pixbuf on the GTK loop and writes the cache through the normal
    `ThumbnailCache.import_thumbnails()` path on the main thread.
- Update `PersonItem.exposed()` to request asynchronously, show a cached image
  or placeholder immediately, cancel/unexpose cleanly, and set the image only if
  the item is still exposed and the source still matches.
- Update `PersonPage.load_key_face()` and `Ui.face_pixbuf()`/dialogs to use the
  cached path synchronously for already-generated thumbnails and the async path
  otherwise (dialogs can show a placeholder while loading).
- Cache versioning/invalidation:
  - bump the person source id (e.g. `person-v2-...`) so every existing blurry
    cached crop is ignored and regenerated once;
  - invalidate cached person thumbnails for a photo when that photo's image is
    altered (rotate/crop/straighten/colour/enhance/reimport) or when its faces
    are removed/reassigned; include the photo id/face id and a source version in
    the cache key or remove entries explicitly;
  - leave the source id keyed by person + face so changing the key photo
    naturally selects a new cache entry; optionally clean orphaned old person
    cache files lazily.
- Avoid doing full-resolution decode on every tile exposure; the async cache
  should mean only first view after a change decodes, and the UI stays
  responsive while scrolling.

### 5. Documentation and invariants

- Update `AGENTS.md` people section:
  - key faces are rendered from the real source at crop-aware resolution, not
    from the 360 px thumbnail preview;
  - person photo counts, cover faces, person gallery and key-photo chooser all
    use the canonical available-photo predicate (excludes trash, offline and
    RAW);
  - key-face thumbnails are generated asynchronously and versioned/invalidated
    on photo edits.
- Note the unchanged rule that offline photos stay in Missing Files and are not
  re-enabled; no schema migration/version bump is needed for these fixes.

## Tests and verification

### Add automated tests

1. Extract and test pure crop geometry (new test or inside existing pure-logic
   suite via `tests/run-tests.sh`):
   - face box mapping to display space with rotation/crop cases;
   - padding/clamping near image edges;
   - needed decode scale calculation for tiny faces, capped max edge, and no
     upscaling when the source is smaller than the target.
2. Extend `tests/fixtures/make-people-library.py` (or add a focused Python
   fixture) with:
   - a person with only offline photos (`flags = 8`);
   - a person with only trashed photos (`flags = 4`);
   - a person with a RAW-serialized photo row (`file_format = 1`);
   - a person whose explicit `cover_face_id` points to a trashed/offline photo
     plus another valid face on an online photo;
   - verify expected `photo_count`, cover selection, and `PersonPage`-visible
     photo IDs match the canonical predicate.
3. Add a small verification script/check in `tests/integration-test.sh` or the
   People fixture harness to assert counts and covers for these cases, including
   that a person with only unavailable photos has `photo_count == 0` and no
   unusable cover.

### Manual/GUI verification (throwaway `--datadir`, Xephyr workflow)

1. Import high-resolution photos with faces that are small in the frame, scan
   faces, open **People**:
   - tiles and person header faces should be sharp at their displayed sizes;
   - check first paint is still responsive while crops generate (no GTK-loop
     stall; placeholder/cached image appears immediately, sharp image replaces
     it).
2. Rotate/crop a photo with a face, reopen People:
   - key face updates to match the edit (no stale composition).
3. Trash/offline a photo used as a person's key face while another face remains:
   - tile/page fall back to the next usable face, count drops accordingly;
   - all-offline named person shows a clear no-available-photos state rather
     than "N Photos" with an empty gallery.
4. Delete/clear a photo's thumbnail cache and reopen People for a person:
   - key face still generates from the source file rather than showing a blank
     placeholder.
5. Run `./build.sh all`, `./build.sh test`, and
   `./build.sh check-integration`; run with `SHOTBETTER_DEBUG_PEOPLE=1` to inspect
   person/face counts.

## Acceptance criteria

- Key faces are rendered from a source decode whose face crop has at least the
  360 px cache resolution (subject to source resolution/cap), with no upscaled
  thumbnail as input; small faces are visibly sharper.
- Key-face generation does not block the GTK loop, cached entries are reused,
  placeholders are not cached, and edits/photo changes invalidate stale crops.
- Person photo counts, overview tiles/covers, person gallery, and key-photo
  chooser all agree on the same available-photo set (online, non-trashed,
  non-RAW); an unavailable cover face is never selected while a usable face
  exists.
- Existing blurry key-face caches are regenerated through the source version
  bump; no library schema migration is required.
