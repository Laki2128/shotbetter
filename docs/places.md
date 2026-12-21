# Places and map integration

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
  with a seven-day fallback.  The initial fit waits for the real widget
  allocation so pins are not cropped on smaller windows, and selecting a
  marker moves keyboard focus to the selected photo in the side panel so Enter
  opens it instead of re-activating the cluster.
- Offline maps are standard raster MBTiles archives in
  `~/.local/share/shotbetter/places/maps/`, read before the HTTP cache or live
  tiles. The plugin's **Download Maps…** dialog loads a JSON catalogue URL
  (saved in plugin config), suggests regional packs containing photo
  locations, and downloads over HTTPS/localhost with progress, SHA-256
  verification and atomic replacement. Redirects are handled manually and
  every target URL is revalidated as HTTPS/localhost before it is requested. No catalogue endpoint is bundled and
  the built-in map is not populated by bulk-downloading OSM tiles.
- Plugin views open photos through `HostInterface.open_photo()` /
  `LibraryWindow.open_photo_by_id()`. If the library's current search/filter
  hides that photo, `open_photo_by_id` displays it using a one-photo
  `ViewCollection`, because the library page's filtered view would otherwise
  not contain a matching view and `PhotoPage.set_photo` would assert.
- The Places side-panel grid updates in place when the selected marker's
  cluster is unchanged, and keeps the selected photo and scroll position across
  refreshes when that photo survives.  The Download Maps dialog preserves the
  selected pack and list viewport when its catalogue or installed status list
  refreshes, and double-clicking an installed pack does not download it again.
  Plugin view widgets can implement the optional `Spit.Views.Refreshable`
  interface; the host calls `refresh()` when the library changes while the
  view is open (Places and Find Duplicates implement it).
- Place names, reverse geocoding, Grid view, Trips, vector packs and scoped
  maps for individual albums/searches are deliberately not part of this first
  version.
