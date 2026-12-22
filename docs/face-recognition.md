# Face recognition and People

- `shotbetter-plugins/plugins/shotbetter-face-analysis/` is distributed
  through the store and disabled until installed and enabled.  It requires the
  `shotbetter-faced` helper bundled with the plugin.  If the helper or models
  are absent, face analysis reports itself unavailable and the rest of the
  application works normally.
- The helper is deliberately out of process. `FaceIndexer` renders a
  display-oriented, cropped copy through Shotbetter's GdkPixbuf/transformation
  pipeline (up to 4096 px long edge), so non-OpenCV formats and non-destructive
  rotations/crops are honoured; returned boxes and landmarks are mapped back to
  EXIF-corrected master coordinates before storage. The helper runs a full-frame
  pass plus overlapping tiles, optionally retries 90/180/270° rotations for
  thorough scans, rejects implausible landmark geometry, aligns and embeds from
  the full prepared image (not the downscaled detection buffer), filters faces
  below 0.7 confidence or 40 px on the original, computes a 0..1 quality score,
  extracts an L2-normalized 128-value SFace embedding, and prints one JSON
  object on stdout. A crash, timeout or missing model is reported as an error,
  not as an empty successful scan. A crash cannot take down the GTK host.
- Model files are **not** committed. The helper searches `--models`,
  `$SHOTBETTER_FACE_MODELS`, `~/.local/share/shotbetter/models/faces/`, and
  `/usr/share/shotbetter/models/faces/` for YuNet (MIT) and SFace
  (Apache-2.0). Keep their license files with the models.
- The face plugin reports `FACES` only when its helper executable and both
  model files exist; otherwise it reports no capabilities so menus and scan
  controls stay hidden instead of advertising a missing helper.
- `src/analysis/FaceIndexer.vala` is the host-side queue and persistence
  pipeline. It runs several photo jobs in parallel (default
  `min(max(cpus - 4, 2), 16)`, overridable with `SHOTBETTER_FACE_WORKERS`)
  because the helper is single-threaded per process; SQLite writes still happen
  only in the GTK-loop completion callback. It emits `started`, `progress`,
  `finished`, `paused_changed`, `status_changed` and `changed`. It supports
  pause/resume and can scan the existing library. For unedited JPEG/PNG photos
  within `PREPARE_MAX_EDGE` whose current orientation matches the file's EXIF
  (`!photo.has_transformations()`), the original file goes straight to the
  helper instead of being decoded and re-encoded as a temporary PNG; rotated,
  cropped, colour-adjusted, oversized or other-format photos still use the
  full `Photo.get_pixbuf` pipeline (PNG written with compression level 1).
  The scan ledger uses `Analysis.get_scan_key()` (the plugin implements
  `ScanKey`, including the helper model/preprocessing revision), resolves one
  FACES descriptor per batch, and never marks a failed or unavailable helper
  run as scanned.
- `FaceDetectionTable` (schema version 19) stores normalized boxes, confidence,
  quality, five landmarks, a float32 embedding BLOB, nullable `person_id`, a
  `state` (`AUTO`/`CONFIRMED`/`REJECTED`), the model ID and suggestion columns.
  `FaceScanTable` records `(photo_id, model_id, scanned_at)` so zero-face photos
  are not rescanned. Confirmed and rejected rows survive a forced rescan; only
  auto rows are replaced. Rejected detections are hidden from the overlay and
  excluded from clustering. Cover selection prefers the explicit key face, then
  quality and confidence, but only among available photos/faces (online, not
  trashed, not RAW, not rejected).
- Automatic indexing is queued after all active/queued imports finish whenever
  a `FACES` provider is enabled; it never starts during import.
  **Photos → Detect Faces** forces the selected photos; the **Settings** page of
  the enabled Face Analysis plugin (Preferences → Plugins) can scan unscanned
  photos, pause/resume the queue, and delete all face/person data after
  confirmation. Both actions are hidden or disabled when no `FACES` provider is
  enabled.
- Photo removal and reimport delete the photo's `FaceDetectionTable` and
  `FaceScanTable` rows. The photo view's **View → Show Face Boxes** toggle draws
  stored boxes.
- `src/people/` owns automatic grouping and user corrections. `Clustering`
  uses only unassigned `AUTO` faces (not `REJECTED`), computes quality-weighted
  person prototypes from confirmed faces when available, assigns against an
  immutable per-pass snapshot above the configurable assignment threshold
  (default 0.45), stores suggestions in `0.36..0.45`, and batch-clusters
  leftovers with greedy average-linkage: a face joins a cluster only when its
  weighted average similarity to the existing members clears the merge
  threshold (`LinkageCluster` in `ClusterLinkage.vala`). This deliberately
  replaces the old thresholded k-NN connected-components pass, which chained
  through borderline links into huge mixed people; assignment also requires a
  minimum average-member cohesion (`COHESION_FLOOR`, 0.30) so diffuse centroids
  cannot absorb unrelated faces. Same-photo distinct faces are cannot-link, and
  not-same faces act as negative prototypes that lower future lookalike scores.
  Grouping preferences are snapshotted into `ClusteringSettings` on the GTK
  loop and passed to the worker: `/apps/shotbetter/people/min_new_person_photos`
  (default 4 distinct photos for a new automatic person),
  `.../assign_threshold` and `.../unnamed_merge_threshold` (default 0.55).
  Faces whose photos are in configured blocked folders are skipped by
  `FaceIndexer`/`LabelIndexer`/`OcrIndexer` scans and by `Clustering`, so
  hidden photos cannot create phantom people. Blocked-folder SQL escaping lives
  in `BlockedFolderPaths.sql_condition()` (`src/util/Util.vala`) and is unit
  tested.
  Consolidation compares average cross-similarity between clusters, not the
  normalised centroid dot; it never touches named people, people with confirmed
  faces, different `model_id`s, same-photo conflicts or pairs blocked by a
  not-same constraint. **People → Regroup People...** recomputes all automatic
  memberships with this stricter path while keeping confirmed faces pinned,
  rejected faces untouched, constraints in force, and names on the largest
  matching subgroup; it is the repair path for libraries grouped by older
  builds. `SHOTBETTER_DEBUG_PEOPLE=1` logs people/unnamed/singleton counts and
  planned merges.
- `PersonTable` stores name, hidden, nullable cover face and creation time.
  `PersonRow.photo_count` is the number of distinct available photos and is
  what the People tiles, person header, sort order and merge dialog display;
  `face_count` stays the number of face detections for centroid logic.
  "Available" is the single canonical predicate in
  `PersonTable.photo_available_condition()`: the `PhotoTable` row exists, is not
  trashed (`flags & 4 = 0`), is not offline (`flags & 8 = 0`), is not a skipped
  RAW row (`file_format != 1`), is not under a configured blocked folder, and
  the face is not rejected. Person counts,
  `FaceDetectionTable.get_cover_faces()` / `get_available_for_person()`, the
  key-photo chooser and suggestion review all use this same set, matching
  `BlockedFoldersFilter` in the person gallery. Offline photos stay in
  the Missing Files view and are intentionally excluded here. Raw
  `get_for_person()` remains for undo/merge/cleanup logic. A named person whose
  photos are all unavailable stays visible with a "No available photos" tile
  and empty-state page message; unnamed people with zero available photos stay
  suppressed. No schema migration is needed for these rules.
  `FaceConstraintTable` stores same-person and not-same-person pairs; pair
  constraints are used instead of person-ID exclusions so facts survive person
  deletion. Confirmed faces are never moved, not-same pairs are never merged,
  and clustering never deletes a person.
- Person actions are transactional undoable commands in
  `src/people/PeopleCommands.vala`: rename, merge, assign face, remove face,
  reject as not-a-face, hide/unhide, delete person and set cover. Renaming does
  not bulk-confirm automatic faces. Each command restores the previous state on
  undo.
- Clustering runs as a background job after `FaceIndexer.finished` and is
  applied on the GTK loop. Set `SHOTBETTER_DEBUG_PEOPLE=1` to log people count,
  assigned/unassigned faces and the three lowest-similarity members per person.
  The legacy `FaceClusterer` and its dead `FaceTable`/`PersonTable` methods
  have been removed.  Legacy rows and the `FaceTable.remove`/`copy_for_photo`
  cleanup paths remain so old libraries are never discarded or broken.
- `src/people/Branch.vala` supplies the **People** sidebar entry. LibraryWindow
  grafts it only while an enabled analyzer supplies `FACES`, and prunes it when
  the provider is disabled. The root entry opens `DirectoryPage`.
- `DirectoryPage` mirrors the Albums overview with circular face-crop tiles,
  hidden dimming, and an empty-state Scan Library button.  It has no persistent
  page header: the header is the empty state only and is hidden once tiles
  exist.  Scan progress is reported by the shared sidebar progress bar and the
  Scan/Pause toolbar button, not by an in-page progress row.  The overview uses
  the existing `ThumbnailCache` through `PersonSource`, keyed by person, face
  and the photo's rendering revision, with a versioned source id so older
  blurry crops are regenerated once.  Key faces are decoded from the real
  source at a crop-aware resolution (up to 4096 px, never upscaled past the
  source) through the normal orientation/crop/colour pipeline, not from the
  360 px photo thumbnail preview; crops are generated asynchronously on a
  worker pool (coalesced per source, cached on the GTK loop) and placeholders
  are never cached.  Cached crops are read, decoded and scaled to the exact
  tile size on worker threads (`PersonReadJob`), never on the GTK loop; a
  small bounded per-service cache of already-rendered tiles (keyed by source
  id, so revisions invalidate it) lets a re-exposed tile paint without another
  disk read, and avatar placeholders are created once per scale.  Image edits,
  reimports and flag changes notify People and
  change the revision, invalidating stale crops. `PersonCropGeometry` holds
  the pure crop/scale math and is unit tested. Right-click actions are Name,
  Merge, Hide/Unhide, Set Key Photo and Delete;
  drag one tile onto another to merge.  Opening the overview runs one people
  query plus one batched cover query through `FaceDetectionTable.get_cover_faces()`;
  subsequent notifier updates replace only changed tiles.  Unnamed clusters
  Reloads restore multi-selection and the checkerboard cursor/anchor by person
  id and keep the viewport stable, so removed or replaced tiles never leave
  stale keyboard positions.  Unnamed clusters
  below the configured `min_new_person_photos` threshold are held back with a
  count in the toolbar's **Show All (N)** button rather than silently
  disappearing.  The People search bar is name-only: it hides content scope,
  sensitivity, media, flag and rating controls while the text box searches
  person names.  Banks of People-specific controls are supplied through
  `Page.get_search_bar_items()` and appended to the shared toolbar:
  All/Named/Unnamed filtering, Show Hidden, Name/Photo count sorting,
  Show All/Fewer, Review with a suggestion count, and Scan/Pause/Resume.  A
  right-aligned status item from `Page.get_search_bar_status()` shows "N people"
  or "V of N people" as search, filtering and held-back clusters change the
  visible set.  The toolbar inserts and removes these items as pages switch, so
  other pages never see them.
- `PersonPage` is a `CollectionPage` of the person's photos with a circular key
  face and editable name header. Its photo context menu includes **This Is Not
  <name>** and **Set Key Photo**. All person actions go through the commands in
  `PeopleCommands.vala`, so Undo/Redo works. Opening a person page resets the
  shared photo filter toolbar to show all photos and ratings (including
  rejected-rated photos) and clears the People directory's name search, so the
  gallery matches the tile's canonical available-photo count; a filter the user
  applies afterwards is still honoured and has its own no-match message.
  `Page.get_page_header()` lets the page put a fixed header above its scrollable
  checkerboard; use it for new header UI rather than wrapping the ScrolledWindow
  child.
  Changing the available photo set diffs thumbnails in place, keeping existing
  `Thumbnail` objects, multi-selection, cursor/anchor and the scroll viewport;
  if the selected photo disappears, the nearest surviving neighbour is
  selected.
- Hidden people are remembered in `/apps/shotbetter/people/show_hidden` through
  `Config.get_people_show_hidden()`. Empty unnamed people left behind by a
  forced rescan are cleaned up when clustering applies.
- Borderline faces use `FaceDetectionTable.suggested_person_id`/`suggestion_score`.
  The overview shows a suggestion card and `SuggestionReviewDialog` offers
  Yes/No/Skip. Yes and No use `ConfirmSuggestionCommand` and
  `RejectSuggestionCommand`; both are undoable.
- People changes invalidate both the photo-name cache and the search
  filter's cached person-name matches (the cache carries a generation).
  Deleting all face data clears cached keywords on photos that previously had
  faces and notifies People views.  Blocked-folder and People setting changes
  refresh the overview; stale cached `PersonPage`s for deleted people are
  removed, and a PersonPage whose scheduled refresh runs after destruction
  does nothing.  The overview says people are hidden when hidden people exist
  instead of claiming detected faces are still waiting to be grouped.
- Person dialogs validate input and current state: Create requires a non-empty
  name, merge confirmation uses the names after any target/source swap,
  the key-photo chooser lists the current cover first (then cover-quality
  order) and reports when a person has no available photos.
  **This Is Not <name>**
  removes every face of that person in the selected photo in one undo step.
  Suggestion review keeps its buttons insensitive until both face images load.
  Show Faces ignores rejected detections when deciding whether to appear.
- Named, non-hidden people contribute their names through
  `Photo.get_additional_indexable_text()`/`PersonTable.get_names_for_photo()`.
  `People.Notifier.changed` refreshes every photo's keyword cache and emits
  `indexable:keywords` after rename, merge, hide, delete or face changes.
  `PersonTable.search_photos()` also queries `FaceDetectionTable`.
- The photo view's **View → Show Faces** toggle is stored in
  `/apps/shotbetter/preferences/ui/show_face_boxes`. `PhotoPage` maps normalized
  boxes from the EXIF-corrected/master space through the current orientation and
  crop (`Photo.master_to_display_box`), draws thin rounded boxes with known
  names, and opens `FaceActionDialog` when any visible face is clicked. The
  dialog can assign to an existing person, create/name a person, rename the
  current person, remove the face from its person, or reject it as not a face;
  all actions use undoable commands. `PersonSource` uses the same coordinate
  mapping so key-face crops follow rotations and crops.
- `sqlite` face data is biometric data: keep processing local, keep automatic
  indexing opt-in, and provide the delete-all action. Do not upload images or
  embeddings.
