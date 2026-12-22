# Camera, date, and recent searches

Search code lives in the `src/searches/` unit: `SearchFilter.vala` holds the
filter model and predicate, `SearchFilterActions.vala` the shared actions,
`SearchFilterToolbar.vala` the toolbar, `SearchWidgets.vala` the date and
recent-search widgets, and `SearchQuery.vala` the structured criteria.

- The search field is the original themed `Gtk.Entry` (`SearchBox` in
  `src/searches/SearchFilterToolbar.vala`). Camera and date selection lives in a separate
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
  not text syntax. They live in `src/searches/SearchQuery.vala` (pure logic, unit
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
  fallback preference refreshes an active date filter. The custom date dialog's
  hint describes this same effective display date rather than the stored date.
- **Adjust Date and Time** and the custom date filter accept typed dates as
  `DD/MM/YYYY` in addition to the calendars. `DateText` in
  `src/searches/SearchQuery.vala` (pure logic, unit tested) accepts padded or unpadded
  day/month and a four-digit year, validates real calendar dates and
  canonicalizes to `DD/MM/YYYY`. `DateEntryField` in `src/searches/SearchWidgets.vala`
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
