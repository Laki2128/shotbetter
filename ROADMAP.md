# Shotbetter roadmap

This roadmap describes features that would bring Shotbetter closer to the
experience of Apple Photos and Google Photos. Items are grouped by theme and
tagged by rough size:

- **S** — small, mostly wiring up existing code
- **M** — a contained feature with schema or UI work
- **L** — a substantial feature, new subsystem, or external dependency

The final section proposes a phasing order. Nothing here is committed work;
it is a backlog for discussion.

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

Notably absent: albums, people/faces, object or scene recognition, OCR, map
and place browsing, near-duplicate detection, stacks, timeline polish, modern
image formats, and working sharing plugins.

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
- [ ] **Places and map view** *(L)* — extract GPS from EXIF on import (today
      it is only shown in Properties), store lat/lon on `PhotoTable`,
      reverse-geocode city/country once, and add a `Places` branch plus a
      clustered map page. The largest visual "Google Photos" win for the
      effort.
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
- [ ] **Timeline polish** *(M)* — month/year section headers, a draggable
      year scrubber, density control, and a proper chronological "All photos"
      view. Builds on `CollectionPage` and `CheckerboardLayout`.
- [ ] **Modern formats** *(M)* — HEIC, AVIF, and WebP import, and re-enable
      RAW via libraw (the code exists but is disabled in this build). Both
      Apple and Google Photos accept these by default.
- [ ] **Metadata editing** *(M)* — capture date/time, timezone, title,
      caption, keywords, and GPS, with XMP round-tripping. `MetadataWriter`
      already handles keyword writes.

## 2. Smart library

Local-first intelligence, opt-in and private by default.

- [ ] **Face detection and People view** *(L)* — run face detection and
      embeddings locally (ONNX Runtime, dlib, or OpenCV DNN via a helper
      process), cluster into people, allow naming and merging, then expose a
      `People` sidebar branch and a search facet. The most recognisable
      Apple/Google Photos feature.
- [ ] **Object and scene labels** *(L)* — local image classifier for places,
      food, pets, documents, and landscapes, stored as searchable tags that
      feed search suggestions and smart albums.
- [ ] **OCR text search** *(M)* — run Tesseract over imported photos and
      store text in FTS. Enables searching receipts, signs, and screenshots.
- [ ] **Natural-language-ish search UI** *(M)* — one search box that suggests
      people, places, labels, and dates as you type, with chips for active
      filters.
- [ ] **Memories / "On this day"** *(M)* — deterministic first: same date in
      past years, trips clustered by GPS and date, high-rated bursts.
      ML-curated later. A dedicated Memories page with generated collections
      is relatively cheap and high-delight.
- [ ] **Aesthetic ranking and best-shot selection** *(M)* — score sharpness,
      exposure, and faces to pick covers, stack representatives, and memory
      highlights.
- [ ] **Semantic similarity search** *(L)* — image embeddings for "more like
      this", duplicate detection beyond hashes, and visual search, sharing
      the local inference stack used for faces and labels.

## 3. Viewing and organisation

- [ ] **Map browsing** *(L)* — clustered pins, place albums, "photos near
      here", and geotagged timeline scrubbing.
- [ ] **People and pets pages** *(L)* — face clusters with cover thumbnails,
      merge/split, hide-from-surfacing, and per-person photo counts.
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

## 6. Platform and UX

- [ ] **GTK3 (or GTK4) port** *(L)* — the strategic prerequisite for HiDPI,
      dark mode, touchpad gestures, and modern file choosers. GTK2 is the
      biggest ceiling on a modern-gallery feel.
- [ ] **Dark mode and accent-aware theming** *(M)*, proper HiDPI thumbnails,
      and smooth inertial scrolling/zoom.
- [ ] **Gestures** *(M)* — pinch-to-zoom, two-finger swipe, and trackpad
      scrubbing in the timeline.
- [ ] **Command palette and powerful shortcuts** *(M)* — quick jump to a
      person, place, album, or date; keyboard-first triage (`P` pick, `X`
      reject, `1`–`5` rating) like Lightroom and Apple Photos.
- [ ] **Onboarding and empty states** *(S)* — explain events vs albums vs
      tags, suggest enabling face/place indexing, and show indexing progress
      with privacy messaging.
- [ ] **Accessibility** *(M)* — screen-reader labels on thumbnails, keyboard
      navigation for the checkerboard, and high-contrast support.
- [ ] **Privacy-first AI messaging** *(S)* — all indexing local and opt-in;
      this is the credible advantage over Apple and Google Photos and should
      be visible in Preferences.

---

## Suggested phasing

| Phase | Contents |
| --- | --- |
| **1. Foundation** | Albums, favorites, GPS/map, FTS and qualified search, smart albums, duplicate review, timeline polish, modern formats |
| **2. Intelligence** | Faces/People, OCR, scene labels, memories, stacks, best-shot ranking, semantic search |
| **3. Editing and media** | Advanced adjustments, healing, presets/batch edit, video trim, live photos, slideshow upgrades |
| **4. Reach** | WebDAV/cloud backup, sharing presets, optional web albums/mobile sync, GTK3 port |

## Engineering notes

- The schema needs new tables and columns (GPS, collections, people, labels,
  FTS index) plus a migration path through `VersionTable`.
- ML features should run out of process or through a small local inference
  library so GTK2, Vala 0.56, and the current build pipeline stay viable.
- Search should move from in-memory `DataView` filtering to SQLite FTS to
  keep large libraries responsive.
- The most valuable first three items are **albums**, **GPS/map**, and
  **duplicate review**.
