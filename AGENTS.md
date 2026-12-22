# Shotbetter: notes for AI coding agents

This file is the quick orientation guide for automated agents working in this
repository. Read it before changing code, then read the closer guide for the
area you are touching: feature-area details live in `docs/` (linked from the
matching sections), and `../shotbetter-plugins/GUIDE.md` covers the plugin
repository. Keep it current when you change build steps, architecture, or
invariants.

## What this project is

Shotbetter is a photo manager for GNOME. It is a fork of Shotwell 0.10.1 and
therefore uses **Vala 0.56, GTK2, libgee 0.6, GLib keyfile configuration, and
the legacy Shotwell architecture**. Do not modernise the stack as part of a
feature change; modern GTK, libgee 0.8, and newer Vala syntax will not build
here.

The application keeps its library in `~/.shotbetter` (or the directory passed
with `--datadir`) and settings in `~/.config/shotbetter/settings.ini`.

Key feature areas already present:

- import from folders and cameras, with optional library copying
- date-based events, hierarchical tags, albums, favorites, ratings, and an
  optional file-date fallback for undated photos and videos
- non-destructive editing (rotate, crop, straighten, red-eye, colour,
  enhance)
- saved searches and free-text search over titles, filenames, tags, events,
  and people names
- SPIT plugins with slideshow-transition and media-analysis extension points
- basic video, export, printing, sharing, and desktop-background integration

Deliberately absent or limited: RAW import is disabled, the GTK2 UI is
intentional, and there is no cloud or online service. BMP, GIF, WebP, AVIF,
HEIF and JPEG XL are read through the GdkPixbuf loaders installed on the
system; formats whose loader is missing are not advertised as supported.

## Build, run, and verify

The build uses the self-contained legacy toolchain in the sibling directory
`../shotbetter-buildenv` (Vala 0.56, libgee 0.6.8, old headers):

```sh
./build.sh              # build the application
./build.sh all          # build the application and plugin SDK
./build.sh test         # pure-logic unit tests (alias for `make check`)
./build.sh clean        # clean
```

`tests/run-tests.sh` compiles the pure-logic suite without GTK or a library.
It uses `../shotbetter-buildenv` when available and otherwise falls back to
the system `valac` with `gee-0.8`; `#if GEE_0_8` guards the few delegate
signatures that differ. `.gitea/workflows/ci.yml` runs this suite plus
repository checks on the self-hosted runner. Add a test when you add pure
logic such as scoring, query parsing, codecs or index maintenance.

Plugins and their ML helpers are **not** part of this repository.  They live
in the sibling `../shotbetter-plugins` repository and are installed by the
in-application plugin store.  This build only generates the plugin SDK
(`sdk/shotbetter-plugin-dev-1.0.{vapi,h,deps}` and the pkg-config file) and
installs it with `make install`.

See `../shotbetter-plugins/README.md` for plugin and helper builds.  The
`shotbetter-faced`, `shotbetter-labeld` and `shotbetter-ocrd` helpers, the
model packs and the ONNX Runtime/OpenCV dependencies are distributed as plugin
store bundles.

## Plugin store and separated plugins

The app ships **no** plugin `.so` files; `src/plugins/` keeps only the SPIT
interfaces, the plugin host, and the store client/UI. Plugins, helpers and
models live in the sibling `../shotbetter-plugins` repository.

- Downloads are HTTPS-only (plain HTTP only for exact loopback hosts
  `localhost`, `127.0.0.1` and `::1`; every redirect is revalidated), SHA-256
  verified, and installed through a staging directory. Online and local
  bundles share `PluginArchive` validation: safe unique paths, no links or
  special files, bounded file count and expanded size. There is no signing
  layer; trust comes from TLS plus the per-file hash in `store.json`.
- Local archives are unverified native code and must show a trust warning.
  Loaded GModules are never replaced in place; installing or removing asks the
  user to restart.
- Do not bundle model weights, helper binaries or plugins into this repository
  or its release package.

See `docs/plugins.md` for store variants and layout, UI behaviour, feature-plugin
descriptions and archived-plugin restore steps.

To run a development build without touching a real library:

```sh
HOME=/home/laki DISPLAY=:0 \
LD_LIBRARY_PATH=../shotbetter-buildenv/sysroot/lib \
./shotbetter --datadir="$HOME/.shotbetter-dev"
```

Verbose plugin/runtime logging:

```sh
SHOTBETTER_DEBUG=1 SHOTBETTER_LOG_FILE=:console: ./shotbetter --datadir=/tmp/shotbetter-test
```

Install the current build for normal use (asks for sudo):

```sh
./update-installed.sh          # add --build to rebuild first
```

Packaging instructions are in `BUILDING.md`; packages are written to `dist/`.

The practical verification loop is:

1. `./build.sh all` exits 0 and `./build.sh test` passes.
2. Run the binary from the source tree and check the debug log for module
   loading and warnings.
3. For UI, schema or import changes, run `./build.sh check-integration`
   (needs a display or `xvfb-run`); it upgrades a version-12 fixture and
   performs a real `--import`.  After changing `ui/*.ui`, run
   `tools/check-menus.py` to report duplicate action keys per menubar or popup;
   `--inventory` prints every menu.
4. For UI or import changes, exercise the feature with `--datadir` pointed at
   a throwaway directory. Use the Xephyr workflow in `docs/gui-testing.md` when
   the UI needs clicking or typing.
5. `tools/perf-bench.sh` prints a startup/RSS table for 5k and 50k synthetic
   catalogues plus the pure-logic probes in `tests/perf-test.vala`.  Use
   `--datadir <copy>` to time an existing library; never point it at the real
   library.
6. Do not commit generated `.c`, `.o`, `.so`, `.vapi`, `.h`, packaging output,
   or the local build environment; `.gitignore` already covers them.

Import performance invariants live in `docs/import.md`; read it before touching
import, analysis gating or auto-import. Do not regress the bounded worker pools
and idle priorities, single metadata parse/decode, nested transactions and
batched integration, `Analysis.ImportGate` (analyzers pause during imports and
a 1.5 s settle period), blocked-folder and auto-import quiet-period rules, or
the rule that photo membership changes never trigger whole-library People
keyword refreshes (use `People.Notifier.changed` / `photos_changed` coalescing).

For clicking or typing UI, use the Xephyr workflow in `docs/gui-testing.md`.
Never run XTEST against the user's real display, and use a throwaway `--datadir`.

CI and releases are documented in `docs/ci.md`. Critical: the Gitea host-mode
runner must never get a `pull_request` trigger (untrusted code runs as the
maintainer); GitHub is the public release home; keep the two CI workflows in
step when adding a check. See also `BUILDING.md` and `CI.md`.

## Repository layout

```
src/                      Valve/Vala sources, one directory per unit
  core/                   DataSource/DataView/collection primitives
  db/                     SQLite tables and schema migrations
  photos/                 file-format readers, metadata, sniffing
  analysis/               host side of the media-analysis extension point
  contentsearch/          embedding index, query scoring, search UI, categories
  people/                 people clustering and undoable person commands
  plugins/                SPIT interfaces, plugin host, store client and UI
  library/                main window and library pages
  events/ tags/ albums/   sidebar branches and pages
  searches/               saved-search and search filter UI
  (root Vala files)       application window, pages and the non-destructive
                          editing pipeline (PhotoPage, LibraryPhotoPage,
                          EditingTools, CropTool, RedeyeTool, AdjustTool, ...)
sdk/                      generated plugin development API (ignored build product)
../shotbetter-plugins/    separate repository: plugins, helpers and models
tools/                    development-only helpers (menu checker, perf, Xephyr drive)
data/labels/              stable category vocabulary
ui/                       GTK UI definitions
thumbnailer/              video thumbnailer
packaging/                .deb/.rpm/tarball scripts
help/ po/ locale-langpack  documentation and translations
```

The `units.mk` file lists compilation units. A new unit source file must be
added to the unit's `src/<unit>/mk/<unit>.mk` `UNIT_FILES` list. Units are
initialised in dependency order; `Library` and `Direct` are the application
entry units.

## Database rules

- SQLite code lives in `src/db/`. `DatabaseTable.SCHEMA_VERSION` must be
  incremented whenever a column is added or changed, and `Db.upgrade_database`
  must gain a matching version block using `DatabaseTable.has_column` /
  `add_column`.
- New tables can be created on demand in their table constructor; still note
  the change in `upgrade_database`.
- Import duplicate detection is hash-only (`md5` / `thumbnail_md5`). Never use
  a filename or basename as an identity: different photos can legitimately have
  the same name in different folders.
- `PhotoTable` rows are loaded into the immutable-ish `PhotoRow` struct. If
  you add a column, update all of `get_row`, `get_all`, `add`, `duplicate`,
  and `reimport` as appropriate, plus the `Photo` accessors that lock `row`.
- Database writes normally happen on the GTK main thread. Background jobs
  should return data and persist it from their completion callback, not from
  the worker thread.
- Never pass a runtime SQL fragment to Vala's `.printf()` as the format
  string: blocked-folder predicates contain LIKE `%` wildcards, which printf
  consumes as format directives (this once broke People covers and crashed
  person pages).  Concatenate fragments or printf only static templates.
- Never destroy a user's library to work around a schema mistake. Add a
  migration or an `ensure_column` call.
- The catalogue runs in SQLite WAL mode with `synchronous=NORMAL`
  (`DatabaseTable.prepare_db`). Do not lower it to `synchronous=OFF`. Call
  `DatabaseTable.checkpoint()` before copying `photo.db`; otherwise unflushed
  WAL pages are left out of the copy.
- `src/BackupManager.vala` implements **File > Back Up Library...** and
  **File > Restore Library Backup...**. A backup is a versioned `.sbb`
  container holding `photo.db` and `settings.ini`, with SHA-256 per entry; it
  never contains original photo files. Restores are staged in
  `<data>/restore` and applied by `Backup.apply_pending_restore()` before the
  database is opened, so the running process never swaps files underneath
  itself. A failed import must leave the current catalogue untouched and clean
  the staging directory. Keep the format versioned and reject newer schemas.
- Settings are written atomically through `FileUtils.set_contents_full` with
  `FileSetContentsFlags.CONSISTENT`; do not write `settings.ini` directly.
- Private library data directories (`AppDirs.verify_data_dir()` and
  `get_data_subdir()`) are created and tightened to mode `0700`; the
  per-process temporary directory and its parent are real user-owned `0700`
  directories (symlinks are rejected).  Never change the user's photo import
  directory permissions.
- Use `Backup.copy_file` (temporary file plus rename) for database copies;
  never build shell commands with `Posix.system` for file operations.

## Date display rules

- The stored exposure time is authoritative. When
  `Config.BOOL_USE_FILE_DATE_FOR_UNDATED` is enabled,
  `get_effective_exposure_time()` falls back to `MediaSource.get_timestamp()`
  for display, sorting, event date ranges and date search filters only. It
  never changes the stored date, event membership or file metadata.
- Route new display/sorting/filter call sites through
  `get_effective_exposure_time()` (date filters use
  `SearchDate.resolve_timestamp()` so the rule stays unit tested). Keep
  editing, date commands, metadata export and metadata writing on
  `get_exposure_time()`.
- The preference is **Edit > Preferences > Library > Dates > Use file
  modification date for undated photos and videos**. Toggling it refreshes
  timeline labels, date-sorted views and active date filters; event entries are
  re-parented from their effective date.

## Image format rules

- `PhotoFileFormat.get_supported()` lists JPEG, PNG and TIFF unconditionally.
  BMP, GIF, WebP, AVIF, HEIF and JPEG XL are appended only when the matching
  GdkPixbuf loader is installed. Keep this runtime check when adding formats so
  import does not claim support for files it cannot decode.
- New formats use the shared `GdkReader` and `GdkSniffer` classes in
  `src/photos/`. Simple GdkPixbuf formats (BMP, GIF, WebP, AVIF, JPEG XL) use
  `GdkFileFormatDriver` and `GdkFileSniffer` with their format table and magic
  signature; keep PNG, TIFF, JPEG, HEIF and RAW on their special-case drivers.
  A sniffer must reject files quickly using its magic bytes, then let
  `GdkSniffer` fill in dimensions, metadata and the pixbuf format.
- All format enum values are persisted in the database. Append new values and
  serialization integers; never renumber existing ones. RAW remains value 1
  and is not included in `get_supported()`.
- Read-only formats return `null` from `create_writer()` and should set
  `can_write_image()` to false. BMP, WebP and AVIF writing depends on whether
  the installed GdkPixbuf loader advertises write support.
- A format's default thumbnail writer is selected from `can_write_image()`.
  Keep `create_writer()` safe for the formats that report write support, or
  thumbnails for those formats will fail.

## Search rules

Free-text search is an in-memory `DataView` predicate in
`src/searches/SearchFilter.vala`. A `MediaSource` builds cached lowercase keywords in
`MediaDataRepresentation.update_indexable_keywords()` from its title,
basename, and any extra text supplied by subclasses. After changing such text,
refresh the cache and emit an `indexable:keywords` alteration.

## Camera, date, and recent searches

- Camera and date filters are structured `SearchCamera`/`SearchDate` objects in
  `src/searches/SearchQuery.vala` (pure logic, unit tested), not text syntax. They apply
  only where `SearchFilterCriteria` includes `TOKENS` and intersect with the
  current page collection. Camera tokens are ORed within the camera set, date
  tokens are ANDed, and both AND with the text search.
- Date filters use the effective display date (see Date display rules); bounds
  use local calendar days with half-open intervals. Typed dates use
  `DateText`/`DateEntryField` as `DD/MM/YYYY` (fixed, not locale-dependent).
- Recent searches live per library in `recent_searches.json` beside the
  catalogue (not in `photo.db`, not backed up), are bounded to 10, store
  criteria only, and record only committed searches.
- Keep the search field a themed `Gtk.Entry` and the filter control a plain
  `Gtk.ToggleButton` in a `Gtk.ToolItem`; use stock `Gtk.Menu` widgets, never
  custom-drawn capsules or hardcoded colours.

See `docs/search.md` for widget/separation details, date input rules,
`PhotoTable` camera columns and `CameraIndexer`.

## Plugin rules

Read `../shotbetter-plugins/GUIDE.md` before touching plugin code.  This
repository only contains the host side and the SDK.  In short:

- Every module exports exactly one `spit_entry_point`.
- Plugin code may use only `Spit` interfaces plus GLib/GIO/GDK/GTK packages
  listed in the plugin `Makefile` `PKGS`.
- Never import application-only namespaces (`Plugins`, `Analysis`, `Photo`,
  `Library`) from plugin source.
- Add bundled plugins to `../shotbetter-plugins/plugins/plugins.mk`.  Plugin
  build products are generated and ignored.
- Core pluggables are enabled by default by registering their IDs as the
  extension point's `core_ids`.  Store-installed third-party plugins start
  disabled until the store enables them, or unless their ID is a core ID.
- Changing `src/plugins/*Interfaces.vala` changes the SDK.  Update
  `../shotbetter-plugins` and the `GUIDE.md` in the same release.
- `Spit.MediaAnalysis.analyze()` runs on a worker thread and must respect
  cancellation. Persistence belongs to the host.
- A pluggable can optionally implement `Spit.Configurable` to provide a
  settings widget. The host opens it from **Preferences → Plugins → Settings**
  and supplies a host config interface for the extension point's
  `config_domain`, which must match the domain used at runtime. The Preferences
  dialog may also supply a host-side settings page for a plugin through the
  mediator's `host_settings_available`/`host_settings_widget` callbacks; this is
  how the Face Analysis and Label Analysis scan controls appear in their
  plugin's Settings dialog.

## Zoom and preview rules

- Opening a photo must not read or decode thumbnails on the GTK loop. Use
  `ThumbnailCache.get_cached()` for an in-memory placeholder only, and start the
  viewport-sized decode immediately. `PhotoPage` owns one `ZoomBuffer` per page
  and retargets it in place instead of rebuilding it when the view image
  arrives.
- Zoom uses two sources: the viewport image from `PixbufCache` and one capped
  detail image (`MAX_SOURCE_EDGE`, reduced by a power of two so JPEG decoders
  can honour the size while decoding). The detail is decoded fully transformed
  in one pass on a shared single worker, after the view image appears or
  immediately on a zoom request. Keep only the current photo's detail and
  discard stale results by generation. Raise the constant if 100% sharpness on
  very large originals matters more than memory.
- Draw zoom and pan directly from the chosen source with
  `paint_pixbuf_region()` and `ZoomRender` geometry. Do not create a
  screen-sized scaled pixbuf per frame. Use the view image while it has enough
  pixels, otherwise detail, and let the shared source cover the fallback.
- Update the single zoom state on every interaction. Wheel, drag, keyboard and
  slider events draw with the fast filter through `on_interactive_zoom()`;
  `zoom_quality_scheduler` runs one good-filter repaint after 120 ms. A pan
  release repaints the final state directly. Do not reintroduce separate
  preview gears, demanded-transform caches or stale static-state repaints.

## Editing conventions

- Match surrounding code style: Vala 0.56 syntax, 4-space indentation,
  existing naming and comment style, GPLv3-or-later headers retained on modified files.
- The compiler runs with `--fatal-warnings`; unused variables or nullable
  misuse fail the build.
- Avoid modern Vala features such as `owned`, newer `async` patterns, or
  libgee 0.8 APIs that are not in the bundled vapi files.
- Prefer focused changes over refactors. Do not delete or rewrite unrelated
  uncommitted user work.
- Keep the codebase lean. Prefer changing or deleting existing code over
  adding new code: reuse existing helpers, fix the root cause instead of
  layering a workaround, and avoid speculative abstractions or duplicate
  code paths. When a bug fix or behaviour change without a new feature is
  net-positive in lines, look first for code that can be simplified,
  replaced or made obsolete. Do not remove working code purely to reduce
  line count or sacrifice readability; tests and genuinely required new
  code are fine.
- For non-destructive edits, add `Alteration` entries and commands rather than
  modifying original files.
- Vala plain classes (anything not derived from `GLib.Object`) are registered
  lazily as fundamental GTypes.  `g_type_fundamental_next()` does not reserve
  an id across threads, so two workers touching different plain classes for
  the first time can hit `cannot register existing fundamental type`.  Call
  `Application.ensure_type(typeof(Class))` from `Application.warm_up_types()`
  (or a unit `warm_up_types()` invoked there) for any plain class reachable
  from workers, before starting worker pools.  A bare `typeof(X);` statement
  is optimized away by Vala.
- The `Plugins` registry is read under `registry_mutex` using snapshot
  helpers; libgee 0.6's `HashMap.values` lazily caches a collection that is
  not thread-safe.  Keep registry iteration and state reads inside those
  helpers rather than iterating the global maps directly, especially from
  analysis or import workers.

## Face recognition and People

- Face analysis is a store plugin running the `shotbetter-faced` helper out of
  process; a missing helper or model reports unavailable, and a crash or
  timeout is an error, never an empty successful scan. Model files are not
  committed; keep licences with the models.
- `FaceIndexer` runs jobs on workers, resolves one FACES descriptor per batch,
  uses `Analysis.get_scan_key()`, and persists SQLite only on the GTK loop.
  Failed or unavailable runs are never marked scanned. Automatic indexing runs
  only after imports finish and requires an enabled FACES provider.
- `FaceDetectionTable` stores boxes, landmarks, float32 embeddings, state
  (`AUTO`/`CONFIRMED`/`REJECTED`), model id and suggestions. Confirmed and
  rejected rows survive a forced rescan; only auto rows are replaced. Zero-face
  photos are recorded in `FaceScanTable`.
- Clustering uses only unassigned AUTO faces, greedy average-linkage with a
  cohesion floor, cannot-link for same-photo faces, and not-same constraints as
  negative prototypes; it never moves confirmed faces or deletes people.
  Blocked folders are excluded from scans and clustering.
- "Available" has one canonical predicate,
  `PersonTable.photo_available_condition()` (row exists, not trashed/offline/
  RAW, not in a blocked folder, face not rejected). Person counts, covers, the
  key-photo chooser and suggestions all use it. Named people stay visible when
  empty; unnamed people with no available photos stay hidden.
- All person actions are undoable commands in `src/people/PeopleCommands.vala`.
- Face data is biometric: keep processing local, keep automatic indexing
  opt-in, provide delete-all, and never upload images or embeddings.
- `PhotoPage` maps boxes with `Photo.master_to_display_box`; `PersonSource`
  uses the same mapping for key-face crops.

See `docs/face-recognition.md` for helper details, table schemas, clustering
thresholds, People UI and search-bar specifics.

## Places and map integration

- GPS columns on `PhotoTable` (schema version 20) are nullable, validated WGS84
  (`(0,0)`, NaN and out-of-range rejected) plus `gps_scanned`; import, reimport
  and duplicate copies preserve them. `LocationIndexer` backfills on a worker
  and writes batched on low-priority GTK idles, stopping with the view or
  shutdown.
- The Map view is the optional `shotbetter-places` plugin, a core view ID. It
  uses `Spit.Views.HostInterface` version 4 (`get_geotagged_photos()` returns
  available photos only) and the optional `Spit.Views.FillView`.
- Request only visible tiles, at most two concurrent requests; failed tiles are
  not retried until settings/tiles reload. Offline MBTiles are read before the
  HTTP cache or live tiles; map downloads are HTTPS/localhost, SHA-256 verified
  and atomic. Never bulk-download OSM tiles into the built-in map.
- Plugin views open photos through `HostInterface.open_photo()` /
  `LibraryWindow.open_photo_by_id()`, which uses a one-photo `ViewCollection`
  when the current search or filter hides that photo.

See `docs/places.md` for map features, tile cache rules and deliberate
non-goals.

## Video playback integration

- **Play Video** opens an in-window page (`LibraryWindow.play_video()`,
  `Library.VideoPlayerPage`) backed by the `Spit.VideoPlayback` extension point;
  playback is in-process and X11-only. Fall back to
  `AppInfo.launch_default_for_uri()` when no provider is available.
- The `shotbetter-mpv-player` plugin loads system libmpv at runtime through
  `GModule`, uses `vo=x11` with the X11 id of a `GtkDrawingArea`, and calls
  `setlocale(LC_NUMERIC, "C")` for libmpv without touching other locale
  categories.
- Switching away pauses playback; closing calls `Player.close()`. Players add
  no database writes or schema changes.

See `docs/video.md` for the interface, toolbar and control details.

## OCR integration

- Two store plugins implement OCR (Tesseract and ONNX `shotbetter-ocrd`) and
  share the `"ocr"` `Spit.ExclusiveGroup`; only one may be enabled.
- OCR uses `Analysis.analyze_with()` with one resolved descriptor per batch;
  never call `Analysis.analyze()` (two engines would write duplicate rows).
  `OcrLineTable` reads and writes use the active engine key; `OcrScanTable`
  records empty results too, so zero-text photos are not rescanned. Tables are
  created on demand and cleaned up on removal, reimport and duplicate copy.
- Recognition runs on one worker; SQLite access happens only in the GTK-loop
  completion callback; cancelled or failed jobs are not marked scanned. Missing
  engines, helpers, packs, OpenCV or ONNX Runtime degrade to unavailable, never
  a crash or build failure.
- Helpers run out of process with a watchdog (killed on cancellation or after
  60 s); temp files are removed in `finally`. Never use blocking `spawn_sync`
  without a timeout and never download models automatically.
- Keep the search scope selector and pending/union behaviour:
  `SearchViewFilter.is_search_pending()` is the source of truth, and Text in
  photos must not start a label query. Support `ocr:`/`label:` operators and
  the "Has text" toggle.
- `min_confidence` hides lines below the threshold across Text panels, overlay,
  Text in Photos page and OCR search; `prefer_screenshots` only reorders work.

See `docs/ocr.md` for engines, model search order, tiers, engine keys and tools.

## Label embedding and content search

- `shotbetter-labeld` is an optional out-of-process helper. The store plugin
  advertises `OBJECT_LABELS | SCENE_LABELS`, runs one long-lived process and
  implements `Spit.MediaAnalysis.TextQuery`; persistence belongs to the host.
- Never compare embeddings from different `model_id`s. Embeddings are derived
  data, never tags or file metadata, and no model weights are committed.
- `LabelIndexer` runs a bounded worker pool, resolves the model through
  `Analysis.embed_text()`, persists only on the GTK loop, and runs at low
  priority after imports. An attempt where a provider supported the photo but
  returned no embedding still writes a `LabelScanTable` row; unsupported photos
  get no row so installing the helper later works. A new model prunes
  superseded rows.
- The helper reports raw embeddings and similarity only; the host owns
  thresholds, sensitivity, ranking and corrections (`SearchTypes.vala`,
  `SearchRejectionTable`). Floors are calibrated for INT8 CLIP; do not raise
  `BALANCED_ABS_MIN` without re-measuring.
- The index loads asynchronously (`SearchService.ensure_index()`/`prepare()`).
  Only `read_embedding_vectors()` (own connection, WAL) touches SQLite from a
  worker, never `DatabaseTable.db`. Park queries and Find Similar until
  `index_loaded`, and clear parked state on cancel or query change.
- `PhotoEmbeddingRow.embedding` and `SearchIndex.update()` use `float[]`; only
  plugin-facing results use `double[]`.
- Every `Gee.HashMap<int64?, ...>` and `Gee.HashSet<int64?>` must use
  `Int64Keys.hash`/`Int64Keys.equal` (libgee 0.6 compares boxed keys by pointer).
- The search box unions keyword and content matches after a 350 ms debounce;
  content results are intersected with the current page. While pending, keep
  the previous results and show **Searching photos...**;
  `cancel_query()` invalidates in-flight queries without dropping scores.
  **Photos -> Find Similar Photos** resets the shared search filters first.
- The Categories view is archived in `archive/categories/`; keep
  its vocabulary, cache, config keys and hash wiring plus the archive README.
  Vocabulary strings use `GLib.dgettext()` for display only; prompts and queries
  use stable English ids.

See `docs/labels.md` for helper protocol, index memory limits, model packs and
UI specifics.

## Logging and privacy

- `shotbetter.log` is a support log that users attach to bug reports. Treat
  it as public: never log photo paths, basenames, titles, search text, person
  names, OCR text or map coordinates. Log opaque photo IDs, counts, formats
  and error categories instead.
- `LogPrivacy.sanitize()` in `src/util/LogPrivacy.vala` is the last line of
  defence in `Debug.vala` for GLib and plugin messages. It replaces paths,
  media filenames and coordinate values before every file/console write.
  Add a test in `tests/log-privacy-test.vala` when extending its patterns.
- Normal runs are filtered. `SHOTBETTER_LOG_UNSAFE=1` is a local development
  escape hatch and marks the log so the next normal run starts it fresh.
  `Help > Save Support Log...` filters the saved copy again.
- The C crash handler strips executable/library paths from backtraces for the
  same reason. Keep it free of user paths.

## Crash reporter

- The crash reporter is an opt-in testing feature; never ask consent during
  `--import`, `--version`, direct editing or headless runs. Consent and reports
  live under `<data-dir>/crash/`, outside `settings.ini` and backups. Disabled
  means no watcher and no reports; the manual support log is unchanged.
- The hidden `--crash-watch` watcher takes no library lock, opens no database
  and does not initialise GTK until a crash needs its dialog. Control-pipe
  records are `CLEAN`, `FATAL`, `CRASH <signal>` and `DISABLE`; EOF without a
  record produces no report. Use `CrashReportDialog.run_dialog()`, not
  `Gtk.Dialog.run()`, so copy/GitHub responses leave the dialog open.
- Sanitise fatal messages, traces and logs with `LogPrivacy` at this boundary;
  include the session log tail only when file logging and privacy filtering are
  active. Reports are plain text, mode 0600 in a 0700 directory: at most three,
  older than seven days pruned, deleted on close. Nothing is ever uploaded: Copy
  uses the clipboard and tracker buttons open a new issue URL (full report up
  to 6000 characters, otherwise an excerpt plus paste instructions). Never add
  a silent upload path.

See `docs/crash-reporter.md` for lifecycle, retention and removal steps.

## Commit policy

Always create a Git commit after completing a new feature or change. Do not
leave finished work uncommitted.

- Keep the commit focused on the feature/change just completed.
- Stage only the files belonging to that work. Never sweep unrelated or
  pre-existing user modifications into the commit.
- Write a short, descriptive commit message in the imperative mood, for
  example `Add saved-search export` or `Hide face menu when plugin is disabled`.
- Verify the build before committing.
- Do not commit generated build products (`*.c`, `*.o`, `*.so`, generated
  `.vapi`/`.h`, packaging output, or the local build environment).

## Agent checklist

Before finishing a change:

1. State the user-visible behaviour and the files touched.
2. Build with `./build.sh all`; plugin changes build in
   `../shotbetter-plugins` with `./build.sh all` there.
3. Check migrations and generated files are correct and not committed.
4. Run the debug binary for the affected feature where practical.
5. Update this file, the matching `docs/` page, `README.md`, `ROADMAP.md`, or
   `../shotbetter-plugins/GUIDE.md` when behaviour or architecture changes.
6. Create a Git commit containing the completed work.
