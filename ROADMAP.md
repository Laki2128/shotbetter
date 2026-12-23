# Shotbetter roadmap

This roadmap describes features that would bring Shotbetter closer to the
experience of Apple Photos and Google Photos. Items are grouped by theme and
tagged by rough size:

- **S** — small, mostly wiring up existing code
- **M** — a contained feature with schema or UI work
- **L** — a substantial feature, new subsystem, or external dependency

The final section proposes a phasing order. Nothing here is committed work;
it is a backlog for discussion.

4. Product gaps worth closing next
From the roadmap, the ones I'd argue for first, because they use infrastructure that already exists:
- Places / map view — GPS is parsed but only displayed. Adding latitude/longitude columns + a Places branch is the single largest visual win, and the migration machinery is already solid.
- Stacks / bursts and duplicate review — exposure timestamps and preview hashes already exist; a stack model plus a review page would remove real clutter.
- Metadata editing (capture date, title, caption, GPS, XMP round-trip) — MetadataWriter already writes keywords, so this is mostly UI and field plumbing.
- "This is not <person>" as a constraint (ROADMAP line 83) — currently a rejection only affects that face; users expect it to inform later clustering. The FaceConstraintTable exists, so the hard part is done.
- Timeline polish and "On this day" — cheap, high-delight, and CollectionPage already supports the layout.

## Current baseline

Shotbetter is a fork of Shotwell 0.10.1 (GTK2, Vala 0.56). It already has:

- Import from folders, cameras, and F-Spot, with optional library copying
- Date-based Events, hierarchical Tags, ratings, favorites, and Last Import
- Saved Searches with text, title, tag, event, filename, media type, favorite,
  and rating conditions
- Non-destructive rotate, crop, straighten, red-eye, colour adjustment, and
  auto-enhance
- Basic video playback, slideshows, printing, folder export, and desktop
  background setting
- Exact-file duplicate checks (MD5) during import
- GPS read-out in Properties, but no place indexing or map view

Notably absent: map and place browsing, stacks, timeline polish, some modern
image formats, and working sharing plugins.  People/faces, object and scene
labels, OCR and duplicate review are available through optional bundled
plugins and local helpers.

---

## 1. Quick wins

Mostly plumbing and UI, high visible impact.

- [x] **Real albums** *(M)* — manual collections separate from date-based
      Events and hierarchical Tags. Implemented with `AlbumTable` and
      `AlbumPhotoTable`, an Albums sidebar branch and overview page,
      single-cover or multi-image collage tiles, drag-and-drop, and
      add/remove/rename/delete commands with undo. Manual cover selection and
      custom sorting are still open.
- [x] **Favorites** *(S)* — promoted the existing flag to a first-class
      Favorites view with a heart icon, sidebar section, toolbar action, and
      filter labels. The database flag is retained for compatibility.
- [~] **Places and map view** *(L)* — basic Map view implemented: GPS is
      stored on `PhotoTable` and backfilled, and the optional Places plugin
      adds clustered photo thumbnails, opt-in OSM tiles and downloadable
      offline MBTiles packs. Still open: reverse-geocoded place names, Grid
      view, Trips and maps scoped to albums or searches.
- [ ] **Unified search with qualifiers** *(M)* — extend `SearchFilter` beyond
      substring matching to `person:`, `place:`, `tag:`, `date:`, `camera:`,
      `type:`, and `rating:`, plus date ranges and "this day/month/year".
      Move predicates into SQLite FTS so search scales beyond the in-memory
      `DataView` scan.
- [ ] **Smart albums** *(S)* — Saved Searches already exist; surface them as
      album-like sidebar entries with live counts and cover/sort options.
- [ ] **Duplicate and near-duplicate review** *(M)* — keep exact MD5 dedupe
      at import, add perceptual hashing (dHash/pHash), and add a Duplicates
      screen with keep-best and delete-all actions.
- [ ] **Burst and stack grouping** *(M)* — group shots taken within seconds
      of each other into collapsible stacks with a best-shot pick. Uses
      existing exposure timestamps.
- [ ] **Timeline polish** *(M)* — month/year section headers (its a preference that can be set to be on/off and is remembered after program restart), a draggable
      year scrubber, density control, and a proper chronological "All photos"
      view. Builds on `CollectionPage` and `CheckerboardLayout`.
- [x] **Modern formats** *(M)* — BMP, GIF, WebP, AVIF, HEIF and JPEG XL
      import through the system GdkPixbuf loaders. Both Apple and Google
      Photos accept these by default.
- [ ] **Re-enable RAW** *(L)* — restore the disabled libraw path so RAW files
      can be imported and developed. The code exists but is not built into
      `PhotoFileFormat.get_supported()`.
- [ ] **Metadata editing** *(M)* — capture date/time, timezone, title,
      caption, keywords, and GPS, with XMP round-tripping. `MetadataWriter`
      already handles keyword writes.

-     duplicate detection using hashing
-     pet detection
-     add people to favourites
-     some kind of image priority (looks at high quality image and uses that)
-     "this is not the person" needs to tell training data that anyone that looks like that is not that person
-     slight issues, e.g. when clicking on a face with the box it only shows up sometimes
add is this x person functionality

-     add sidebar, bottom bar and fullscreen to view tab - DONE, but FIX implementation
export and save database feature

add auto tagging
add people to the search bar

add hard drive support (it adds the photos to a database on the hard drive, and the computer itself)

move extended info to a sidebar

TRAY ICON - apple photos takes "days-weeks" to scan photos. tray icon could help optimise shotbetter by letting it run in the background as a service.


## 2. Smart library

Local-first intelligence, opt-in and private by default.

**Content search status:** local CLIP-style embeddings, the `shotbetter-labeld`
helper, the opt-in Label Analysis plugin, content search and Find Similar are
implemented.  The Categories view is archived for now in
`archive/categories/`.  Remaining work is model tiers,
auto-tagging into user tags, smart albums driven by content, and multilingual
model packs.

- [x] **Face detection and People view** *(L)* — local YuNet/SFace face
      detection and embeddings through the `shotbetter-faced` helper, clustered
      into people with naming, merging, hidden people, per-person pages,
      suggestions, search integration, face overlays and undoable corrections.
      **Remaining:** configurable model tiers and body/person matching beyond
      faces.
- [ ] **Object and scene labels** *(L)* — local CLIP-style image/text
      embeddings through `shotbetter-labeld` and the opt-in **Label Analysis**
      plugin.  The normal search box unions content matches with keyword
      matches.  *Remaining: restoring the archived Categories view, auto-tagging
      into the tag tree, content-based smart albums, and multilingual models.*
- [ ] **OCR text search** *(M)* — two opt-in engines, **OCR (Tesseract)** and
      **OCR (ONNX)** through the optional `shotbetter-ocrd` helper, recognize
      text on import and through **Photos → Recognize Text**.  Only one engine
      can be enabled at a time.  Line boxes, confidence, language and paragraph
      grouping are stored in SQLite, searched alongside titles, filenames,
      events and tags, and shown in a per-photo Text panel and selectable image
      overlay.  *Remaining: a left-hand Text in Photos sidebar, richer search
      operators and optional orientation retries.*
- [x] **Natural-language-ish search UI** *(M)* — one search box that suggests
      people, places, labels, and dates as you type, with chips for active
      filters.
- [ ] **Memories / "On this day"** *(M)* — deterministic first: same date in
      past years, trips clustered by GPS and date, high-rated bursts.
      ML-curated later. A dedicated Memories page with generated collections
      is relatively cheap and high-delight.
- [ ] **Semantic similarity search** *(L)* — image embeddings for "more like
      this", duplicate detection beyond hashes, and visual search, sharing
      the local inference stack used for faces and labels.  Implemented with
      the local `shotbetter-labeld` helper, **Photos > Find Similar Photos**,
      content search in the normal search box, sensitivity presets and
      undoable "not a match" corrections.  *Remaining: model tiers, automatic
      tagging, content-based smart albums, and multilingual models.*

## 3. Viewing and organisation

- [ ] **Map browsing** *(L)* — clustered pins, place albums, "photos near
      here", and geotagged timeline scrubbing.
- [x] **People page** *(L)* — face clusters with circular cover thumbnails,
      merge, hide-from-surfacing, suggestions and per-person photo counts.
- [ ] **Categories page** - This was tried before but failed because the categories were predetermined. Instead, the categories should be auto generated based on images that pop up often, e.g. of pets. The categories also can't be too niche, like "insects" would be too niche. Also the design of it should match the Albums page design.
- [ ] **Pets pages** *(M)* — extend the People data model to animals; body
      matching and model tiers remain future work.
- [ ] **Albums with sharing semantics** *(M)* — albums, shared albums,
      collaborative albums, cover photos, custom sort, and drag-to-album.
      Reuse the existing tag drag-target interaction.
- [ ] **Hidden / private folder** *(M)* — a locked section excluded from
      normal browsing (encrypted or at least password-gated), like Apple's
      Hidden album.
- [ ] **Recently added / edited / shared** *(S)* — additional smart views.
- [ ] **Live and Motion photo awareness** *(M)* — pair stills with companion
      videos by filename or metadata, play as motion, and export as GIF or
      video.
- [ ] **360 and panorama viewer** *(M)* — plus basic panorama stitching if
      the project wants to match phone-gallery expectations.
- [ ] **Slideshow upgrades** *(M)* — music, Ken Burns motion, theme presets,
      per-album slideshows, and screensaver integration (the screensaver
      module already exists).

## 4. Editing

- [ ] **Deeper non-destructive adjustments** *(M)* — highlights/shadows,
      whites/blacks, clarity, dehaze, HSL per channel, tone curves, vignette,
      grain, and perspective/keystone correction. The alteration and command
      architecture supports adding these as new `Alteration` types.
- [ ] **Healing/spot removal and portrait blur** *(L)* — the two edits users
      most notice missing versus phone galleries.
- [ ] **Filters and presets** *(M)* — named looks with thumbnails, copy/paste
      edits across a selection, and batch editing. Multi-select rotate and
      enhance already exist.
- [ ] **Before/after compare** *(S)* — press-and-hold or split view in the
      photo page.
- [ ] **ML auto-enhance** *(M)* — replace or extend the current heuristic
      auto-enhance with scene-aware enhancement and per-photo suggestions.
- [ ] **Video editing** *(L)* — trim, rotate, crop, mute, extract frame, and
      export presets. Video support is explicitly basic; this closes a large
      gap with phone galleries.
- [ ] **Crop presets** *(S)* — social aspect ratios (1:1, 4:5, 16:9) and an
      improved straighten grid.

## 5. Import, storage, and sync

- [ ] **Watched-folder auto-import** *(M)* — the directory monitor already
      exists; make "import anything added to Pictures" a background
      behaviour with an activity log.
- [ ] **Optimized originals / free up space** *(L)* — keep previews locally,
      move originals to an external or network location, and restore on
      demand.
- [ ] **Library verification and repair** *(M)* — checksum audit, relink
      missing files (the Offline page exists), and guided backup/restore of
      `~/.shotbetter`.
- [ ] **Cloud backup and sync** *(L)* — WebDAV/Nextcloud first (no vendor
      account required), then optional Google Photos/Drive import-export.
      Local-first sync preserves the privacy differentiator.
- [ ] **Device and mobile companion** *(L)* — auto-import from phones over
      USB/MTP or a simple LAN sync endpoint; a read-only web gallery would
      already help.
- [ ] **Sharing without dead plugins** *(M)* — the WebKitGTK 1.0 publishing
      plugins are gone; replace them with XDG desktop-portal sharing, email
      attachment presets, export-for-web presets, and copy-to-clipboard.
- [ ] **Shared links / web albums** *(L)* — optional self-hosted static
      gallery export, for "send a link" behaviour without running a service.


# INSTALLER SCRIPT that checks whether the machine can directly install or has dependencies and if they can be installed, and if it doesnt have them, it downloads and builds a complete shotbetter package which contains all deps
---

## Suggested phasing

| Phase | Contents |
| --- | --- |
| **1. Foundation** | Albums, favorites, GPS/map, FTS and qualified search, smart albums, duplicate review, timeline polish, modern formats |
| **2. Intelligence** | Faces/People, OCR, scene labels, memories, stacks, best-shot ranking, semantic search |
| **3. Editing and media** | Advanced adjustments, healing, presets/batch edit, video trim, live photos, slideshow upgrades |
| **4. Reach** | WebDAV/cloud backup, sharing presets, optional web albums/mobile sync |

## Engineering notes

- The schema needs new tables and columns (GPS, collections, people, labels,
  FTS index) plus a migration path through `VersionTable`.
- ML features should run out of process or through a small local inference
  library so GTK2, Vala 0.56, and the current build pipeline stay viable.
- Search should move from in-memory `DataView` filtering to SQLite FTS to
  keep large libraries responsive.
- The most valuable first three items are **albums**, **GPS/map**, and
  **duplicate review**.


What's missing compared with Apple/Google Photos:
1. Intelligent organization (biggest gap)
- ~~Automatic face detection~~ — implemented with the local `shotbetter-faced` helper.
- ~~Face recognition and clustering~~ — implemented with people, suggestions, merge, hide and undoable corrections. Model tiers and body matching remain.
- Scene/object auto-labeling — "beach", "dog", "food", "receipt", "screenshot".
- Natural-language semantic search — "photos of Mom at the lake last summer", not just filename/tag matching. Today search only scans title/tags/events/faces via get_indexable_keywords().
- ~~OCR / text-in-image search~~ — implemented with opt-in Tesseract and ONNX
  engines, SQLite line storage, scoped search, a Text panel and image selection.
- Similar-shot grouping and burst stacks — collapse near-duplicates, pick the best frame.
- Duplicate finder/cleanup UI — the DB already detects duplicates at import; expose a review-and-merge tool.
- Automatic quality/curation score — blur, exposure, eyes-open, framing, to power "best photos".
2. Location and maps
- Read and write GPS EXIF/XMP (gexiv2 is already the metadata backend, so the data is reachable).
- Map view with photo pins and clustering (e.g. libchamplain).
- Places sidebar and reverse geocoding: city/country/landmark albums.
- Search by place, edit/remove location, group by trip.
- Location-based Events and "trips" auto-albums.
3. Cloud, sync, and multi-device
- Optional cloud backup/sync of the library or selected albums.
- Phone auto-upload — watch a folder/device and ingest in the background (extend DirectoryMonitor/MediaMonitor).
- Web gallery and mobile/web clients to browse and share.
- Multi-computer library sync and conflict handling.
- Backup/restore and integrity verification (NAS, external drive, cloud).
- Selective offline cache and storage management.
4. Memories and rediscovery
- "On this day" / Memories feed.
- Auto-generated albums from events, trips, people, places, and date ranges.
- Highlight reels with music, titles, and transitions.
- Collages, animations, and short video stories.
- "Rediscover this day" notifications.
- Apple/Google-style For You home feed.
5. Sharing and collaboration
- Shared albums via link with permissions, expiry, download control, and passwords.
- Collaborative albums where others can add photos/comments.
- Comments and likes on shared albums.
- Direct share targets (email, messaging, social) beyond the current publish plugins — the plugins/shotwell-publishing architecture is a natural extension point.
- Face/contact-based share suggestions ("share these with Ana").
- Shared library / family album support.
6. Editing
- AI Enhance and one-tap auto-edit beyond the existing histogram-based Enhance.
- Object removal / healing / magic eraser, clone stamp.
- Portrait blur / depth effect, sky replacement, color pop.
- Filters, LUTs, and presets, plus copy/paste edits across photos.
- Curves, levels, HSL, clarity, dehaze in the Adjust tool.
- Auto crop and auto straighten suggestions.
- Version history / edit stack with compare-before/after (edits are already non-destructive, but there is no visual history).
- Batch editing across a selection.
- Video editing: trim, stabilize, auto-enhance, and export clips.
- Live Photo–style motion+still pairing and motion-photo playback.
7. Library and search experience
- Unified zoomable timeline (years → months → days → moments).
- Smart albums / rules-based collections exposed in the sidebar (extend SavedSearchDBTable + SearchFilter).
- Advanced metadata search: camera, lens, ISO, aperture, shutter speed, focal length, orientation, color, file type, date range, has-location, has-faces.
- Favorites as a first-class concept.
- Hidden / locked / encrypted vault for private photos.
- Storage cleanup dashboard: duplicates, screenshots, blurry shots, large videos.
- Stacking of RAW+JPEG pairs and edited/original pairs.
8. Presentation and output
- Web gallery / static site export.
- Cast to TV / smart display support.
- Animated slideshows with music and themes.
- Wallpaper/screensaver rotation from smart albums (some of this exists).
- Photo books, cards, and print products with layout templates.
9. Privacy-first differentiation
- On-device ML only — no upload required for faces, labels, or search. This is a legitimate selling point versus Google Photos.
- Opt-in face/ML processing, with easy deletion of face data.
- Encrypted local library option.
- Clear metadata controls: strip GPS/EXIF on export/share.
- Full data export with albums, tags, faces, and edits preserved.