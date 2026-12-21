# Shotbetter: notes for AI coding agents

This file is the quick orientation guide for automated agents working in this
repository. Read it before changing code, then read the closer guide for the
area you are touching (`../shotbetter-plugins/GUIDE.md` for plugins). Keep it current when
you change build steps, architecture, or invariants.

## What this project is

Shotbetter is a photo manager for GNOME. It is a fork of Shotwell 0.10.1 and
therefore uses **Vala 0.56, GTK2, libgee 0.6, GConf-era APIs, and the legacy
Shotwell architecture**. Do not modernise the stack as part of a feature
change; modern GTK, libgee 0.8, and newer Vala syntax will not build here.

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

- Repository: `../shotbetter-plugins` (remote
  `git@git.lakiweb.net:laki/shotbetter-plugins.git`).
- The app ships **no** plugin `.so` files.  `src/plugins/` keeps only the SPIT
  interfaces, the plugin host, and the store client/UI.
- The store fetches the latest `store.json` asset from a Gitea release of the
  plugin repository.  Each plugin has one or more variants: a lean variant that
  uses system OpenCV/ONNX Runtime, and/or a self-contained variant that uses a
  shared hidden `ml-runtime-1` directory.
- Installed plugins live in `~/.gnome2/shotbetter/plugins/<module-id>/`, with
  the module, helper binary, `manifest.json` and `models/` beside each other.
  The hidden `.runtime/` directory holds shared native libraries.
- Downloads are HTTPS-only (plain HTTP is accepted only for exact loopback
  hosts `localhost`, `127.0.0.1` and `::1`; every redirect is revalidated),
  SHA-256 verified, and installs go through a staging directory.  Online and
  local bundles share `PluginArchive` validation: safe unique paths, no links
  or special files, and file-count/expanded-size limits.  There is no signing
  layer; the release is trusted through TLS plus the per-file hash in
  `store.json`.
- Installing or removing enables/disables the pluggable IDs and asks the user
  to restart.  Loaded GModules are never replaced in place.
- Opening the Plugin Store is offline until **Load from Internet** is clicked.
  It lists installed plugins from disk and offers **Install from File...** for
  local `.zip` and gzip-compressed tar bundles.  Local bundles are inspected by
  `PluginBundle.vala`/`PluginArchive` before confirmation: manifest paths must
  be safe, links and special files are rejected, extraction is size/file-count
  bounded, and installs replace atomically through staging.  Local archives
  are unverified native code and must show a trust warning.  The dialog also
  links to `https://git.lakiweb.net/laki/shotbetter-plugins/releases`; manual
  downloads must be complete bundles (a bundle needing a shared runtime is
  rejected locally and should be installed through **Load from Internet**).
- Do not bundle model weights, helper binaries or plugins into this repository
  or its release package.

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
   a throwaway directory. Use the Xephyr workflow below when the UI needs
   clicking or typing.
5. `tools/perf-bench.sh` prints a startup/RSS table for 5k and 50k synthetic
   catalogues plus the pure-logic probes in `tests/perf-test.vala`.  Use
   `--datadir <copy>` to time an existing library; never point it at the real
   library.
6. Do not commit generated `.c`, `.o`, `.so`, `.vapi`, `.h`, packaging output,
   or the local build environment; `.gitignore` already covers them.

Import performance invariants: the preparation stage only hashes and stats files
on a persistent bounded worker pool (`PrepareFilesJob`; workers pull without a
per-batch barrier and the coordinator emits results in original order). The
coordinator delivers prepared-file clusters without holding its worker mutex
across the interlocked GTK callback. Import and prepare concurrency is capped
(default at most 4 workers; `SHOTBETTER_IMPORT_WORKERS` overrides it) so a
large import leaves CPU and disk bandwidth for the UI. Import callbacks use
`Priority.DEFAULT_IDLE`; startup verification/tombstone scan work stays at
`Priority.LOW` and batches its progress updates. EXIF hashes and thumbnails come
from the single metadata parse and single image decode in the import worker
(`generate_for_photo` decodes the largest size and scales the smaller size from
it); metadata parsed while choosing a copy destination is passed through
`PhotoImportParams.preloaded_metadata` rather than parsed again, and libexif is
loaded lazily only when `flatten_exif()` is needed. Prepared-file clusters are
processed with periodic yields, ready database inserts run in nested
transactions, and ready sources are integrated in batches of 64 on the GTK main
loop. Photo membership changes must not trigger whole-library People keyword
refreshes; face/person changes use `People.Notifier.changed`, while add/remove
uses `photos_changed` and participants coalesce keyword alterations.
Automatic label, face and OCR analysis is gated by `Analysis.ImportGate`:
`BatchImport` active imports, LibraryMonitor auto-import queues and a 1.5 s
settle period pause all analyzers (independent of user pause/resume), and
auto-import waits for a short filesystem quiet period (bounded wait), skips
configured blocked folders, and suppresses duplicate imports. Default automatic
face/label concurrency is capped at 4/2 workers. Import completion is tracked
independently of the 125 ms preview animation.

### Nested X server (Xephyr) GUI testing

For UI changes, drive a real GTK window in the background without taking over
the user's pointer. Start a nested X server on a spare display and point both
Shotbetter and the input helper at it:

```sh
Xephyr :2 -screen 1280x800 -ac -br -noreset \
    >/tmp/opencode/xephyr.log 2>&1 &
mkdir -p /tmp/opencode/gui/home /tmp/opencode/gui/data
HOME=/tmp/opencode/gui/home \
XDG_CONFIG_HOME=/tmp/opencode/gui/home/.config \
XDG_CACHE_HOME=/tmp/opencode/gui/home/.cache \
DISPLAY=:2 \
LD_LIBRARY_PATH=../shotbetter-buildenv/sysroot/lib \
SHOTBETTER_LOG_FILE=/tmp/opencode/gui/app.log \
./shotbetter --datadir=/tmp/opencode/gui/data &
sleep 2

DISPLAY=:2 import -window root /tmp/opencode/gui/shot.png
DISPLAY=:2 tools/xephyr-drive.py windows
DISPLAY=:2 tools/xephyr-drive.py click 120 180
DISPLAY=:2 tools/xephyr-drive.py key Return
DISPLAY=:2 tools/xephyr-drive.py type "sunset"
DISPLAY=:2 tools/xephyr-drive.py focus Shotbetter
```

`tools/xephyr-drive.py` uses python3-xlib and XTEST. It can move, click, drag,
press keys, type ASCII text, focus a window by title, and list windows.
Screenshots use ImageMagick's `import` (or `scrot`) with `DISPLAY=:2`.

- Xephyr needs an existing session display (normally `:0`) to embed its window;
  use `Xvfb`/`xvfb-run` only when no real display is available.
- Keep every command on the nested display. Never run XTEST against the user's
  real `DISPLAY`; that moves their pointer and can click their windows.
- Shotbetter takes a per-data-directory instance lock (`<datadir>/shotbetter.lock`
  with `flock`), so a nested instance using its own `--datadir` can run beside
  a normal app. There is currently no cross-process activation or camera-mount
  forwarding; a second instance against the same data directory exits.
- Tear down the app and Xephyr when done. Remove a stale `/tmp/.X2-lock` only
  after confirming that no Xephyr process is using it.

Gitea Actions runs on a self-hosted host-mode runner on this machine
(`tools/setup-gitea-runner.sh`, label `debian-trixie`). The repository
variable `SHOTBETTER_BUILDENV` points at the legacy toolchain and
`RELEASE_TOKEN` is used by the release-mirror job. The Gitea CI workflow runs
the pure-logic tests and hygiene checks on branch pushes only; never add a
`pull_request` trigger, because host-mode jobs execute untrusted code as the
maintainer.

GitHub (`github` remote, `github.com/Laki2128/shotbetter`) is the public
release home. `.github/workflows/release.yml` builds all packages on a
GitHub-hosted `ubuntu-24.04` runner inside a Debian 13 container, using the
pinned `buildenv-v1` release asset verified by `packaging/buildenv.sha256`,
and publishes the GitHub release with `SHA256SUMS`.
`.gitea/workflows/release.yml` waits for that release and mirrors the verified
assets to Gitea. `packaging/make-appimage.sh` builds the AppImage from the
portable runtime bundle and needs `appimagetool`. See `BUILDING.md` for setup
and `CI.md` for the day-to-day guide. Keep the two CI workflows in step when
adding a check.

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
  edit/ (PhotoPage etc.)  non-destructive editing pipeline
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
  `src/photos/`. A sniffer must reject files quickly using its magic bytes,
  then let `GdkSniffer` fill in dimensions, metadata and the pixbuf format.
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
`src/SearchFilter.vala`. A `MediaSource` builds cached lowercase keywords in
`MediaDataRepresentation.update_indexable_keywords()` from its title,
basename, and any extra text supplied by subclasses. After changing such text,
refresh the cache and emit an `indexable:keywords` alteration.

## Camera, date, and recent searches

- The search field is the original themed `Gtk.Entry` (`SearchBox` in
  `src/SearchFilter.vala`). Camera and date selection lives in a separate
  native `Gtk.ToggleButton` inside a vertically centred `Gtk.ToolItem`
  immediately to its right, with a themed `view-filter` icon and
  `icons/filter-search.png` as the fallback. A plain toggle button is used
  because `Gtk.ToggleToolButton` keeps its icon in the toolbar's top icon row.
  The button is pressed while any camera/date filter is active and its tooltip
  lists them. `update_search_control_separators()` owns the separators around
  the optional scope/text/sensitivity controls so there is a separator between
  the filter button and visible search sensitivity, and never adjacent double
  separators. The menu uses only stock
  `Gtk.Menu`/`Gtk.MenuItem`/`Gtk.CheckMenuItem`
  widgets: Camera and Date submenus show checked active filters (including
  active cameras absent from the current view and custom date ranges),
  recent searches are ordinary top-level items, and Clear Filters clears
  camera/date conditions. Do not reintroduce custom-drawn capsules or
  hardcoded colors; the menu and field must follow the GTK theme. The search
  box's clear icon/Escape and Backspace affect typed text only, not the
  separate filter conditions.
- Camera and date filters are structured `SearchCamera`/`SearchDate` objects,
  not text syntax. They live in `src/SearchQuery.vala` (pure logic, unit
  tested) and are copied from the shared toolbar into each page filter. They
  only apply when the page's `SearchFilterCriteria` includes `TOKENS`
  (Library/collection, Favorites, Trash, Offline pages). Name-only directory
  pages and plugin views hide the filter button. Camera and date filters apply
  within the current page collection.
- Camera tokens match the exact canonical EXIF make/model key; several camera
  tokens are ORed, while date tokens all have to match and structured filters
  AND with the text search. Camera search is model-level and currently matches
  photos with indexed make/model. Dates use the effective display date: the
  stored exposure time, or the file timestamp fallback for undated media when
  `Config.BOOL_USE_FILE_DATE_FOR_UNDATED` is enabled. Bounds use local calendar
  days with half-open intervals. Relative tokens ("Today", "Last 30 days",
  "This month", "This year") resolve at evaluation time, and toggling the
  fallback preference refreshes an active date filter.
- **Adjust Date and Time** and the custom date filter accept typed dates as
  `DD/MM/YYYY` in addition to the calendars. `DateText` in
  `src/SearchQuery.vala` (pure logic, unit tested) accepts padded or unpadded
  day/month and a four-digit year, validates real calendar dates and
  canonicalizes to `DD/MM/YYYY`. `DateEntryField` in `src/SearchWidgets.vala`
  keeps the entry and calendar synchronised, delays invalid-date messages
  until focus leaves or submission, and prevents accepting invalid text. The
  format is fixed rather than locale-dependent, and only the input method
  changes; stored dates and filter semantics are unchanged.
- `PhotoTable` schema version 21 stores `camera_make`, `camera_model`,
  `camera_key`, and `camera_scanned`. Import and reimport fill them from
  metadata already parsed for the photo. `CameraIndexer` lazily backfills old
  rows when the camera menu is first opened: metadata parsing runs on a worker,
  writes are batched on the GTK loop, and `changed` refreshes an active camera
  filter. RAW, offline, and blocked-folder rows are skipped and marked scanned.
- Recent searches are stored per library in `recent_searches.json` beside the
  catalogue (not inside `photo.db` and not part of backups), written
  atomically with mode 0600 by `RecentSearchStore`. Each entry stores criteria
  (text, scope, Has text, cameras, dates), never photo IDs or results. The list
  is bounded to 10, deduplicated by criteria, records only committed searches
  (Enter or a filter-menu selection/toggle), and can be cleared from the menu.
  Recalling one applies it to the current page. Saved searches/Smart Albums are
  intentionally not part of this feature.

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

- `ZoomBuffer` works from a capped source (`MAX_SOURCE_EDGE`, reduced by a
  power of two so JPEG decoders can honour the size while decoding). The cap
  keeps the zoom memory spike near one screen-friendly pixbuf instead of
  several full-resolution copies. Raise the constant if 100% sharpness on very
  large originals matters more than memory.
- Do not scale, copy or transform full-size pixbufs on the GTK loop. The
  source fetch builds its reduced copy on the worker, and `TransformationJob`
  copies and transforms in `execute()`. Photos without colour adjustments skip
  the transformation copy entirely and release the source after use.
- During wheel zoom, drag panning and keyboard panning, draw the preview
  (`on_interactive_zoom`) and let `zoom_quality_scheduler` run one high-quality
  repaint after 120 ms. Do not call `repaint()` synchronously per event.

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

## Current feature templates

- `shotbetter-plugins/plugins/shotbetter-face-analysis/` is the FACES
  provider.  It is distributed through the store and disabled until installed
  and enabled.  It runs the `shotbetter-faced` helper out of process; see the
  face recognition section below.
- `shotbetter-plugins/plugins/shotbetter-label-analysis/` is the optional
  CLIP-style embedding provider.  It is distributed through the store and runs
  the local `shotbetter-labeld` helper out of process.
- The old `shotbetter-face-detection` and `shotbetter-people` template plugins
  have been removed. The People view is being rebuilt in core in later stages.
- `shotbetter-plugins/plugins/shotbetter-find-duplicates/` is an optional
  sidebar view. The host
  groups photos by embedded-preview hash first, then by full-file MD5 for
  photos without previews, through `Spit.Views.HostInterface`. The plugin only
  presents groups, lets the user mark one copy to keep, and calls the host's
  trash command for the rest. Never do direct database deletion from the
  plugin.
- The **Undated Photos** view plugin is archived in
  `shotbetter-plugins/plugins/old/shotbetter-undated/` and is no longer built or
  enabled. The host
  still provides `Spit.Views.HostInterface.get_undated_photos()` /
  `set_photo_dates()` and `PhotoTable.get_undated()`; `SetPhotoDatesCommand` is
  undoable and attaches photos that had no event to the matching event day.
  Date changes are stored in the catalogue only.  Restore the directory under
  `shotbetter-plugins/plugins/shotbetter-undated/`, add it to
  `shotbetter-plugins/plugins/plugins.mk`, and register its ID as a core view
  ID in `src/library/Library.vala` to bring it back.

## Current face recognition integration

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
  `FaceTable`/`PersonTable` legacy methods and `FaceClusterer` remain for old
  code paths but the new pipeline does not call the legacy clusterer.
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
- Hidden people are remembered in `/apps/shotbetter/people/show_hidden` through
  `Config.get_people_show_hidden()`. Empty unnamed people left behind by a
  forced rescan are cleaned up when clustering applies.
- Borderline faces use `FaceDetectionTable.suggested_person_id`/`suggestion_score`.
  The overview shows a suggestion card and `SuggestionReviewDialog` offers
  Yes/No/Skip. Yes and No use `ConfirmSuggestionCommand` and
  `RejectSuggestionCommand`; both are undoable.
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

## Current Places and map integration

- GPS coordinates are stored on `PhotoTable` in schema version 20:
  `gps_latitude`, `gps_longitude` (nullable, validated WGS84 values; `(0,0)`,
  NaN and out-of-range values are rejected) and `gps_scanned`. `PhotoRow` loads
  and copies them, import/reimport fills them, and duplicate copies preserve
  them. `LocationIndexer` (`src/library/LocationIndexer.vala`) backfills old
  photos on a worker; results are written on low-priority GTK idles in small
  batched transactions with bounded queue backpressure, and the scan stops
  when the plugin view is destroyed or the app shuts down.
- `Spit.Views.HostInterface` (interface version 4) exposes
  `get_geotagged_photos()` (available photos only: not trashed/offline/RAW or
  in a blocked folder), `start_location_scan()`,
  `get_location_scan_remaining()` and `get_available_photo_count()`. A view
  descriptor implementing the optional `Spit.Views.FillView` interface receives
  the full page without scrollbars; the map plugin uses it so drags and wheel
  events belong to the canvas.
- The **Map** sidebar view comes from the optional `shotbetter-places` plugin
  in `../shotbetter-plugins/plugins/shotbetter-places` (ID
  `org.laki.shotbetter.places`, a core view ID so it is enabled when installed).
  It draws a GTK2/Cairo Web Mercator map with a public-domain Natural Earth
  world outline, pins whose thumbnail frame, outline, dot and count badge use
  the GTK2 selected-state theme colour, a photo side panel, and opt-in
  OpenStreetMap raster tiles. Tiles load progressively: coarse overview tiles
  are preferred on a cold view and cached lower-zoom ancestors are scaled under
  missing high-resolution tiles until the sharp tiles arrive. Only visible
  tiles are requested, at most two concurrent requests, failures are not
  retried until settings/tiles reload, and the HTTP cache honours cache headers
  with a seven-day fallback.
- Offline maps are standard raster MBTiles archives in
  `~/.local/share/shotbetter/places/maps/`, read before the HTTP cache or live
  tiles. The plugin's **Download Maps…** dialog loads a JSON catalogue URL
  (saved in plugin config), suggests regional packs containing photo
  locations, and downloads over HTTPS/localhost with progress, SHA-256
  verification and atomic replacement. No catalogue endpoint is bundled and
  the built-in map is not populated by bulk-downloading OSM tiles.
- Plugin views open photos through `HostInterface.open_photo()` /
  `LibraryWindow.open_photo_by_id()`. If the library's current search/filter
  hides that photo, `open_photo_by_id` displays it using a one-photo
  `ViewCollection`, because the library page's filtered view would otherwise
  not contain a matching view and `PhotoPage.set_photo` would assert.
- Place names, reverse geocoding, Grid view, Trips, vector packs and scoped
  maps for individual albums/searches are deliberately not part of this first
  version.

## Current video playback integration

- **Play Video** (double-click, Enter or Ctrl+Y on a video) opens an in-window
  player page instead of handing the file to the desktop.  The page is managed
  by `LibraryWindow.play_video()` and `Library.VideoPlayerPage`; playback itself
  comes from the `Spit.VideoPlayback` extension point.
- `src/plugins/VideoInterfaces.vala` defines the extension point.  A
  `Spit.VideoPlayback.Descriptor` reports `is_available()`, creates a `Player`,
  and the player owns its video widget and bottom `Gtk.Toolbar`.  The host
  overrides `VideoPlayerPage.get_toolbar()` so the player uses the same toolbar
  slot, size and theme style as the regular library pages.  `Library.init()`
  registers the extension point with `org.laki.shotbetter.video.mpv` as a core
  ID.
- `shotbetter-plugins/plugins/shotbetter-mpv-player/` implements the provider.  It
  loads the system libmpv at runtime with `GModule` (no mpv build dependency or
  headers), sets `wid` to the X11 id of a `GtkDrawingArea`, and uses `vo=x11` so
  embedded output scales reliably under Xephyr and XWayland.  It polls mpv
  properties from a GTK timeout and provides play/pause, stop, seek, time,
  volume/mute and speed controls plus the Video menu.
- The provider calls `setlocale(LC_NUMERIC, "C")` because libmpv requires the C
  numeric locale, matching Kino's behaviour.  It does not touch the other
  locale categories.
- Playback is in-process and X11-only (GTK2 has no Wayland backend).  When the
  plugin is disabled, libmpv is missing, or the display cannot be initialized,
  `play_video()` falls back to the old `AppInfo.launch_default_for_uri()`
  behaviour.
- Switching away from the player page pauses playback.  Closing the page calls
  `Player.close()` and releases the mpv context.  Do not add database writes or
  schema changes to the player; videos remain ordinary library entries.

## Current OCR integration

- Two store-distributed plugins implement the OCR descriptor:
  `shotbetter-plugins/plugins/shotbetter-ocr-tesseract/` (system `tesseract`)
  and `shotbetter-plugins/plugins/shotbetter-ocr-onnx/` (the optional
  `shotbetter-ocrd` helper).
  Both implement `Spit.ExclusiveGroup` with the group `"ocr"`, and the host
  enforces that only one can be enabled at a time and at startup.  The
  Tesseract pluggable ID `org.laki.shotbetter.ocr.tesseract` is deliberately
  the old provider's ID so existing settings survive.
- `Analysis.analyze_with(descriptor, item, cancellable)` is the single-provider
  path used by OCR.  `OcrIndexer` resolves exactly one active descriptor per
  batch; never call `Analysis.analyze()` (the run-every-provider path) from OCR
  or two engines will write duplicate rows.
- `OcrLineTable` stores `provider_id`/`engine_key`, block/paragraph/line
  indices, normalized boxes, confidence and language; `OcrScanTable` records
  empty results as well, so zero-text photos are not rescanned forever.
  Tables are created on demand (no schema bump) and are cleaned up by
  `PhotoTable.remove()`, `remove_by_file()`, reimport and duplicate copy.
  Search and the Text panel read only the active engine key.
- Recognition runs on one worker.  Every SQLite read/write happens in the
  GTK-loop completion callback; a cancelled or failed job is not marked as
  scanned.  Missing Tesseract, helper, model pack, OpenCV or ONNX Runtime must
  degrade to an unavailable plugin, never a crash or a Vala build failure.
- Run helpers out of process with a watchdog.  Tesseract and
  `shotbetter-ocrd` are killed on host cancellation or after 60 seconds; never
  use blocking `spawn_sync` without a timeout.  Temp crops/prepared images are
  removed in `finally` blocks.
- ONNX packs are user-supplied directories (`pack.json`, `det.onnx`,
  `rec.onnx`, optional `cls.onnx`, `dict.txt` and the upstream licence).  The
  helper search order is `--models`, `$SHOTBETTER_OCR_MODELS`, the source-tree
  `<plugin>/models/ocr`, the module directory,
  `~/.local/share/shotbetter/models/ocr/`,
  then the system share directories.  Never download models automatically.
- The ONNX plugin selects a `low`, `medium` or `high` tier from the
  `tier` config key (default `medium`) and looks for `<base>/<tier>/pack.json`.
  Installed standard packs are PP-OCRv4 mobile (low), PP-OCRv5 mobile
  (medium) and PP-OCRv5 server (high).  A `SHOTBETTER_OCR_MODELS` value that
  points directly at a pack is treated as a custom override.  The engine key
  includes the tier and model id, so changing either rescans rather than
  mixing rows.  `tools/install-ocr-models.sh` downloads and SHA-256-verifies
  the packs; it is a manual tool, not part of the application build.
- The search scope selector supports Everything, Text in photos, Visual labels
  and Text + labels.  It is only shown while an OCR provider is enabled (and
  its separator follows it); a labels-only setup still searches labels through
  the default Everything scope.  Preserve the existing content-search pending
  behaviour:
  keep the previous result set while a label query is pending and apply one
  OCR/label union refresh; `SearchViewFilter.is_search_pending()` is the source
  of truth.  Text in photos must not start a label query.
- `tools/ocr-benchmark.sh` is development-only and compares the engines when
  both are available.  It is not part of the application build.
- The Tesseract plugin runs an OSD orientation pass when the `osd` language
  data is installed, rotates the prepared image before recognition and includes
  the OSD availability in the engine key (`prep3-osd` / `prep3-noosd`).  The
  ONNX helper uses its optional angle classifier for the same corrections.
- `/apps/shotbetter/analysis/ocr/min_confidence` (0..1, default 0) hides lines
  below the threshold in the Text panels, the box overlay, the Text in Photos
  page and OCR search.  It is edited from the OCR section of Preferences.
- The search syntax accepts double-quoted phrases plus `ocr:` and `label:`
  term operators.  `ContentSearch.SearchQuery` is the pure parser;
  `content_search_text()` strips `ocr:` terms from the label query.  The search
  bar also has a "Has text" toggle that filters the current view to photos with
  stored text for the active engine.
- `/apps/shotbetter/analysis/ocr/prefer_screenshots` only reorders automatic
  import work so screenshot-like names are recognized first; it never skips a
  photo.  The OCR preferences section has per-engine Rescan and Delete-data
  controls in addition to the all-engine delete.

## Current label embedding integration

- `shotbetter-labeld` is an optional C++17/ONNX Runtime helper built from
  `shotbetter-plugins/helpers/labeld/` when OpenCV and ONNX Runtime development
  files are present.  It reads a model pack (pack.json, image.onnx,
  text.onnx, vocab.json, merges.txt) and never downloads anything.
- The helper reads the text encoder's integer input type from the graph, so
  both `int64` float exports and `int32` INT8-quantized exports work, and it
  masks the padded part of the context window in `attention_mask`.  Text
  prompts are prompt-ensembled over four templates and averaged.  The
  recommended small pack is the INT8 CLIP ViT-B/32 conversion from ReFra
  (`clip-vit-b32-quant-int8`, 512-d); see
  `shotbetter-plugins/helpers/labeld/README.md`.
- Content-search absolute floors in `src/contentsearch/SearchTypes.vala` are
  calibrated for INT8 CLIP score bands (`0.16..0.32`).  Do not raise
  `BALANCED_ABS_MIN` back toward float32 ViT-L values without re-measuring:
  doing so makes semantic search return nothing for the small packs.
- `shotbetter-plugins/plugins/shotbetter-label-analysis/` is distributed through
  the store and is disabled until installed and enabled.  It
  advertises `OBJECT_LABELS | SCENE_LABELS`, runs one long-lived
  `shotbetter-labeld serve` process and additionally implements the optional
  `Spit.MediaAnalysis.TextQuery` interface.  The plugin never opens the
  database, so persistence belongs to the host in a later stage.
- The helper serves concurrent image requests on a bounded worker pool sharing
  the one image session (`--workers N`), with a dedicated text worker so search
  queries do not queue behind image embeddings.  One process keeps one copy of
  both encoders in memory.  The plugin multiplexes requests by id without a
  round-trip mutex; host cancellation abandons a waiter and ignores its late
  response, while a 60 s timeout, stderr/EOF or protocol error fails all
  pending requests and restarts the helper with exponential backoff.  The host
  `LabelIndexer` runs a bounded worker pool (default
  `clamp(cpus / 2, 1, 4)`, override `SHOTBETTER_LABEL_WORKERS`) and persists
  embeddings in its GTK-loop completion callback.  `SHOTBETTER_LABEL_WORKERS`
  and `SHOTBETTER_LABEL_THREADS` tune the helper's concurrency and ONNX intra-op
  threads (default 1); parallel helper calls must not share the tokenizer
  outside its single text worker.
- `Spit.MediaAnalysis.Result.vector()` carries the model id, and text queries
  return `Spit.MediaAnalysis.TextEmbedding` with the same model id.  Never
  compare embeddings from different model ids.
- `tools/make-label-pack.py` is development-only and must not be part of the
  application build.  Model weights are not committed; keep their licence
  files with the pack.
- `PhotoEmbeddingTable` (schema version 16) stores one little-endian float32
  vector per `(photo_id, model_id)` plus `dim` and `created_at`;
  `LabelScanTable` is the per-model scan ledger.  `LabelIndexer` runs a bounded
  worker pool, resolves the current model through `Analysis.embed_text()`
  before a batch, filters already-embedded photos when dequeuing, and runs
  alongside face analysis at low automatic priority.  All SQLite writes happen
  in its GTK-loop completion callback.
- An attempt where a provider supported the photo but returned no embedding
  still writes a `LabelScanTable` row (with no matching embedding row), so
  failures are not retried by every automatic pass or shown as permanently
  pending.  Explicit scans and Analyze Photos retry them because they have no
  embedding.  When no provider supports a photo (for example the helper is
  absent), no scan row is written so installing the helper later works.
  `LabelIndexSummary` counts distinct eligible photos (online, not trashed/RAW,
  not in a blocked folder) for the active model; the toolbar shows only a
  compact `N photos not analysed` while photos are unattempted, plus active
  batch progress, and hides once every eligible photo has been attempted.
  Resolving a new model prunes rows for superseded models from both tables and
  resets a stale in-memory index.
- The Categories view is archived in `src/contentsearch/old/categories/` and
  is not built.  Its vocabulary, `CategoryLabelTable` cache, config keys and
  `ContentSearch.category_vocabulary_hash()` remain so it can be restored; the
  archive README lists the wiring that must be added back.
- Category vocabulary strings, when restored, are shipped English source
  strings passed through `GLib.dgettext()` for display only.  Prompts, model
  queries and rejection keys use the stable English identifiers; search text
  typed by the user is never translated.
- `CategoryLabelTable` caches normalized label vectors keyed by `(model_id,
  vocabulary_hash, label_id)`.  The vocabulary hash covers the ordered label
  ids, so changing the shipped vocabulary misses the cache instead of mixing
  vectors.

- **Photos → Analyze Photos** forces content-search embeddings for the current
  selection. It is hidden unless an enabled `OBJECT_LABELS`/`SCENE_LABELS`
  provider exists. The **Settings** page of the enabled Label Analysis plugin
  (Preferences → Plugins) scans the existing library, pauses/resumes and deletes
  only embedding and scan data.  Newly imported photos are accumulated during
  import and queued for automatic indexing only after all active and queued
  imports finish, alongside face and OCR analysis; master reimports queue the
  photo again after its content-search rows are cleared.  This requires an
  enabled provider; explicit Pause is still honoured.
- `src/contentsearch/` owns the in-memory flat embedding index, query cache,
  relative-rule scoring, search/category UI and `SearchRejectionTable`
  commands.  Scoring runs on a worker; results are emitted on the GTK loop and
  stale query serials are dropped.  `SearchRejectionTable` (schema version 17)
  stores user "not a match" corrections by normalized query key and survives
  re-embedding and model changes.
- The helper reports raw normalized embeddings and raw similarity only.  The
  host owns every threshold, sensitivity preset, ranking decision and user
  correction.  Do not move ABS_MIN/MARGIN or match cutoffs into
  `shotbetter-labeld`.
- Embeddings are derived data, never user tags.  Never write them into the tag
  tree or photo file metadata, and never compare vectors with different
  `model_id`s.  The in-memory index is one float32 value per dimension:
  100,000 photos at 512 dimensions is ~204.8 MB, while 500,000 is ~1.024 GB
  plus the photo-ID array and SQLite copy.  There is currently no lazy or
  float16 index; very large libraries should be documented as the practical
  limit.
- The index is loaded asynchronously.  `SearchService.ensure_index()` starts a
  `LoadJob`; `SearchIndex.install()` swaps in a prebuilt snapshot and
  `index_loaded` fires on the GTK loop.  `SearchService.prepare()` starts the
  load for the latest model when the search box is focused or the first query
  arrives, so the SQLite read overlaps typing and the text encoder; it is a
  no-op once a model is loaded or loading.  `read_embedding_vectors()` in
  `SearchIndex.vala` is the only worker-side database access: it opens its own
  connection and relies on WAL for a consistent snapshot.  Never touch
  `DatabaseTable.db` from that job.  Queries and Find Similar that arrive
  before the load completes are parked and dispatched after `index_loaded`;
  cancelling or changing the query must clear that parked state.
- `PhotoEmbeddingRow.embedding` and `SearchIndex.update()` use `float[]`;
  only the plugin-facing `Spit.MediaAnalysis` results use `double[]`.  Do not
  reintroduce per-photo `double[]` decoding into the index path.
- libgee 0.6 compares boxed value-type keys by pointer.  Every
  `Gee.HashMap<int64?, ...>` and `Gee.HashSet<int64?>` must be constructed with
  `Int64Keys.hash` and `Int64Keys.equal` (`src/util/Util.vala`), otherwise
  `has_key`/`contains`/`get` silently fail.
- `SHOTBETTER_DEBUG_SEARCH="query,query"` runs the development query logger;
  it reports text/scoring timings, sensitivity counts, top/bottom matches and
  the highest photo cut off by the relative margin.  Sensitivity presets and
  all constants live in `src/contentsearch/SearchTypes.vala`.
- The normal search box unions keyword matches with content matches after a
  350 ms debounce.  Content results are intersected with the current page by
  its existing search filter, so Library/Events/Tags/Albums/Favorites/Last
  Import all behave consistently.  While a content query is pending the page
  keeps the previous result set (it does not repaint with keyword-only
  matches) and shows **Searching photos...** until the new union is applied in
  one refresh; `SearchViewFilter.is_search_pending()` drives that state and
  `SearchService.cancel_query()` invalidates in-flight completions without
  dropping the last scores.  A compact status label beside the search box shows
  analysis progress or the count of unattempted eligible photos (with a
  tooltip; no catalogue query per photo), and the View → Sort Photos menu gains
  **Best Match** only while relevance scores exist.
- **Photos → Find Similar Photos** opens a transient **Similar to <title>**
  CollectionPage.  The Categories sidebar view is archived and does not
  currently appear.  Similar pages live in `src/contentsearch/` because
  plugins cannot import host UI namespaces.  Like `PersonPage`, it calls
  `LibraryWindow.reset_search_filters()` when opened or retargeted: the
  shared toolbar keeps camera/date tokens, text, rating and media filters
  across pages, and an inherited filter would hide the returned similar
  photos while the header still reports their count.  Reset before issuing
  the new `similar_to()` request because clearing also cancels in-flight
  content-search jobs.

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

## Temporary crash reporter

- The crash reporter is an opt-in testing feature. Consent is a one-time prompt
  on the first interactive library launch (after the welcome dialog) and for
  existing testers; closing it leaves the choice undecided. It is never asked
  during `--import`, `--version`, direct editing and headless runs. Consent and
  reports live under `<data-dir>/crash/`, outside `settings.ini` and backups.
  Preferences > Miscellaneous has the switch and a delete button. Disabled means
  no watcher and no reports; the manual support log is unchanged.
- `src/util/CrashReport.vala` is pure formatting, consent parsing, bounded log
  tails and GitHub URL construction and is covered by
  `tests/crash-report-test.vala`. `CrashReporter.vala` owns the dialog, consent,
  retention and the hidden `--crash-watch` process. `src/crash-handler.h` is
  included only by the generated `CrashReporter.c`, so its static signal state
  is shared by all bridge calls.
- When enabled, the app starts the same executable with `--crash-watch` and a
  control pipe. The watcher does not take the library lock, open the database or
  initialise GTK until a crash needs its dialog. The pipe carries `CLEAN` on
  normal exit, `FATAL` for handled `AppWindow.panic()` errors, `CRASH <signal>`
  from the signal handler and `DISABLE` from Preferences. EOF without a record
  (hard kill, logout, SIGTERM) produces no report and no false crash popup. A
  live watcher dialog uses `CrashReportDialog.run_dialog()`, not
  `Gtk.Dialog.run()`, because copy/GitHub responses must leave the dialog open.
- Signal traces go to the support log and a private per-session trace file. The
  watcher builds the report after the process exits. Only the current session's
  support log tail is included, and only when file logging and privacy filtering
  are active; console logging or `SHOTBETTER_LOG_UNSAFE` makes it omit the log.
  Sanitise fatal messages, traces and logs with `LogPrivacy` at this boundary
  too. Log lines are never a reason to widen what gets written; keep the
  `LogPrivacy` tests current when adding redaction rules and bump
  `PRIVACY_VERSION` so old logs are reset.
- Reports are plain text, mode 0600 in a 0700 directory. At most three are kept
  and reports older than seven days are pruned. A report is claimed as
  `*.showing-PID` while its dialog is open; dead claims are put back on the next
  interactive launch (also used when early startup or a lost display left a
  report pending). Closing the dialog deletes the report. Nothing is uploaded:
  Copy uses the clipboard, and Report on Gitea / Report on GitHub copy the full
  text and open a new issue URL (full report while it fits in 6000 characters,
  otherwise an excerpt plus a paste instruction). Neither tracker button needs
  an account in Shotbetter itself, but the tracker's own website may require
  one to submit. Never add a silent upload path.
- To remove the feature when testing ends, delete the two Vala files, the C
  bridge, the hidden option, the startup/shutdown and panic hooks, the consent
  block in `library_exec()`, the Miscellaneous section, tests and this section.
  It has no database schema or settings.ini keys.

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
5. Update this file, `README.md`, `ROADMAP.md`, or
   `../shotbetter-plugins/GUIDE.md` when behaviour or architecture changes.
6. Create a Git commit containing the completed work.
