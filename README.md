# Shotbetter

Shotbetter is a photo manager for the GNOME desktop. It imports photos from
your disk or camera, sorts them into events, groups them into albums, lets you
tag and rate them, and handles basic editing, slideshows, printing and export.
It is a fork of Shotwell 0.10.1, so it uses the GTK2 interface from that
release.

**Downloads:** [GitHub Releases](https://github.com/Laki2128/shotbetter/releases)  
**Bug reports and feature requests:** [GitHub Issues](https://github.com/Laki2128/shotbetter/issues)  
**Contributing:** [CONTRIBUTING.md](CONTRIBUTING.md) · **Security:** [SECURITY.md](SECURITY.md)  
**Maintainer:** laki <mail@lakiweb.net> · **Development mirror:** [git.lakiweb.net/laki/shotbetter](https://git.lakiweb.net/laki/shotbetter)

Shotbetter keeps its own library in `~/.shotbetter`, separate from any
installed Shotwell copy. Your original photo files are not moved or changed
when you import them unless you ask Shotbetter to copy them into its library.

## Installing

From the source tree, install the current build with:

```sh
cd shotbetter
./update-installed.sh
```

Download the package for your system from the
[latest GitHub release](https://github.com/Laki2128/shotbetter/releases/latest).

### Debian or Ubuntu

```sh
sudo apt install ./shotbetter_0.1.0-alpha_amd64.deb
```

If `apt` refuses the local file, use `sudo dpkg -i` and then
`sudo apt -f install` to pull in missing dependencies.

### Fedora, openSUSE or another RPM distribution

```sh
sudo rpm -i shotbetter-0.1.0-alpha.x86_64.rpm
```

or:

```sh
sudo dnf install ./shotbetter-0.1.0-alpha.x86_64.rpm
```

### Another machine (including older distributions)

Copy `dist/shotbetter-0.1.0-portable-runtime-x86_64.tar.gz` to the machine,
extract it, and run `./shotbetter-0.1.0/shotbetter`. It contains the application,
GTK2, GStreamer, image loaders, camera drivers and a private glibc, so it does
not install packages or compile anything. Run `./shotbetter-0.1.0/install.sh`
to link it into `~/.local/bin`.

If the machine is not x86_64, use
`dist/shotbetter-0.1.0-offline-installer-x86_64.tar.gz` instead: it builds
against the target machine's libraries. See `BUILDING.md` for options.

### Tarball

The portable tarball can run from any directory:

```sh
tar xzf shotbetter-0.1.0-linux-x86_64.tar.gz
cd shotbetter-0.1.0
./bin/shotbetter
```

To put it under `/usr/local`:

```sh
sudo ./install.sh
```

After installation, start it from a terminal:

```sh
shotbetter
```

It also appears as **Shotbetter** in the applications menu under Graphics or
Photography.

## First run

The first time you start Shotbetter it asks where to get photos from. You can
import your `Pictures` folder, choose another folder, or skip the import and
add photos later. Shotbetter stores its catalogue and thumbnails in
`~/.shotbetter`; the pictures themselves stay where they are unless you choose
to copy them into the library.

If you already have photos in Shotwell 0.10.x and want to reuse that library,
copy the `.shotwell` folder to `.shotbetter` before starting Shotbetter:

```sh
cp -a ~/.shotwell ~/.shotbetter
```

Do this only once, while Shotwell is closed. Newer Shotwell databases use a
different schema and should not be copied this way.

## The main window

The left side is the sidebar. **Library** shows everything in your catalogue.
**Last Import** shows the most recent import. **Events** groups photos by date.
**Tags** holds the tags you create. Connected cameras appear in the sidebar as
well, and **Wastebasket** holds deleted photos until you empty it. Use
**Edit > Preferences > Sidebar** to reorder sections or remove them from the
sidebar. Press **F11** to toggle fullscreen, including for the thumbnail grid.

The main area shows thumbnails or a single photo. The toolbar at the bottom
changes depending on what you have selected. To the left of the zoom slider it
shows the date range of the thumbnails currently on screen, and updates as you
scroll. The status bar at the bottom-left shows the title, date, size and
exposure information for the current selection.

## Importing photos

Use **File > Import From Folder** to add a folder, or drag files and folders
from your file manager onto the Shotbetter window. You can also import directly
from a camera when it appears in the sidebar. Shotbetter scans subfolders too.
For scripted imports, `shotbetter --import DIR` imports the folder and quits
when it finishes.

During an import you can choose to copy the photos into the library or leave
them where they are. Leaving them in place is useful if you already have a
folder structure you like. If you move or rename a file later, Shotbetter will
mark it as missing the next time it scans the library.

Duplicate detection uses file-content hashes, not names. Two different photos
with the same filename in different folders are imported normally; only an
identical file is treated as a duplicate. To review duplicates already in the
library, enable **Find Duplicates** under **Edit > Preferences > Plugins** and
open it from the sidebar. It groups photos by full-file hash or by the same
embedded image preview, which also catches copies whose metadata changed. Mark
the copy to keep and move the rest to the Shotbetter trash.

If the library folder is set to your home directory, importing asks first:
choose **Library Location** to open Preferences and change it, or **Import** to
continue anyway.

Photos and videos without a capture date are shown as undated. Enable **Edit >
Preferences > Library > Dates > Use file modification date for undated photos
and videos** to display and sort them using their file timestamp. The date is
used for display only; it is not stored in the library and the original files
are not changed.

RAW files are not supported in this build. Shotbetter skips them during import
and ignores RAW entries left over from older libraries. JPEG, PNG, TIFF, BMP,
GIF, WebP, AVIF, HEIF and JPEG XL files are imported when the corresponding
GdkPixbuf loader is installed on the system.

## Organising

Select one or more photos and use the toolbar or the **Photos** menu to rate,
mark as favorite, or tag them. Tags live in the sidebar; you can drag photos onto a tag,
create nested tags with a slash (for example `Holiday/2026/Summer`), and rename
or delete tags from the right-click menu.

**Events** are created automatically from photo dates. You can rename an event,
change its cover photo, or merge two events by selecting photos from both and
using **Events > Merge Events**.

**People** is only shown while face analysis is enabled. Shotbetter groups
detected faces into people; open a person to see their photos, rename them,
merge two people, hide someone, or mark a photo as not being that person. The
People search bar can filter named and unnamed people, show hidden people,
switch between name and photo-count sorting, reveal small unnamed groups,
review suggestions, and start or pause a face scan. A status line at the right
of the search bar shows how many people are visible after filtering. All
recognition runs locally, and the Faces section of Preferences can scan the
library or delete all face data.

**Albums** are manual collections, separate from events and tags. Click
**Albums** in the sidebar to see all albums as tiles. Each tile shows a single
cover or a collage of up to four photos; toggle that with **View > Multiple
Images in Album Covers**. Create an album from **Albums > New Album...** or by
dragging photos onto the **Albums** section in the sidebar. To add a selection
to an existing album, use **Albums > Add to Album...** or drag the photos onto
the album in the sidebar. Double-click a tile to open the album. Deleting an
album removes the collection only; its photos stay in your library.

Use **Photos > Favorite** (or the heart button in the toolbar) to mark photos
and videos as favorites. The **Favorites** item in the sidebar collects them.
Clicking it, or dropping photos onto it, adds the selection to Favorites.

Ratings run from one to five stars. The filter bar above the thumbnails lets
you show only favorite photos, photos at a certain rating, or photos and videos
of a particular type. Saved searches in the sidebar keep a filter around for
later.

A separate filter button next to the search box opens a menu for **Camera**
and **Date** searches. Camera choices come from the camera make and model
stored in photo metadata; date choices include a specific day or range, Today,
Yesterday, Last 7 or 30 days, and This month or This year. Date filters match
the dates shown in the library, including the file-date fallback for undated
media when that preference is enabled. Checked entries
show which filters are active and combine with typed search text and the
current view; the filter button is pressed while filters are active and its
tooltip lists them. The same menu lists recent searches, which can be recalled
or cleared. Recent searches store the search criteria, not a copy of the
results, and stay with that library.

Shotbetter can also find faces and group photos by person.  Install **Face
Analysis** from **Edit > Preferences > Plugins > Get More Plugins**, enable it,
then use **Photos > Detect Faces** or the **Settings** button for Face
Analysis. The detector finds faces
locally with OpenCV and YuNet, and a local SFace model produces an embedding for
each face. Similar faces are grouped into the **People** sidebar view. Open a
person to see their photos, rename them, merge two people, hide someone, or use
**This Is Not ...** on a photo. A new unnamed person is only created after at
least three matching faces, so a single stray face does not clutter the list.
User corrections are stored as facts and are not overridden by later automatic
runs. Recognition runs entirely on your computer: images and face embeddings
never leave the machine. Face data lives in the library database; the Face
Analysis plugin's Settings page can delete it without touching your photos.
**View > Show Faces** outlines detected faces and labels known names in the
single-photo view.

The face model files (OpenCV Zoo YuNet, MIT, and SFace, Apache-2.0) are bundled
with the Face Analysis download.  The lean download uses the OpenCV libraries
already installed on your system; the self-contained download includes the
needed shared libraries.  `SHOTBETTER_FACE_MODELS` can still point at a custom
model directory.


## Plugins

Optional features are distributed separately through the built-in plugin
store. Open **Edit > Preferences > Plugins** and choose **Get More Plugins...**
to browse, install, update or remove them. The store reads published releases
from `git.lakiweb.net/laki/shotbetter-plugins`, verifies each download with
SHA-256, and installs into `~/.gnome2/shotbetter/plugins/`. A restart loads a
newly installed plugin. Use **Check for Updates** in the store when you want to
look for newer bundles; nothing is checked in the background.

Slideshow transitions, in-window video playback, Find Duplicates, Face
Analysis, Label Analysis and both OCR engines are available there. The
machine-learning plugins offer a small **lean** download that uses OpenCV and
ONNX Runtime from your system, and a **self-contained** download that includes
the needed shared libraries. Model packs are included with those downloads.

## Searching by content

Shotbetter can search photos by what is in them, not only by title, filename,
tag or event.  This is optional and runs entirely on your computer.

Install **Label Analysis** from **Edit > Preferences > Plugins > Get More
Plugins** and enable it.  The download includes a local CLIP-style model pack
(`pack.json`, `image.onnx`, `text.onnx`, `vocab.json` and `merges.txt`); the
lean download uses system OpenCV and ONNX Runtime, and the self-contained
download includes them.  `SHOTBETTER_LABEL_PACK` can still point at a custom
pack.  The plugin's Settings page explains the model and its licence.

The first scan can be started from **Photos > Analyze Photos** for a selection
or from **Edit > Preferences > Plugins**, selecting **Label Analysis** and using
its **Settings** page. Automatic analysis is queued for each newly imported
photo while the plugin is enabled, starting alongside face analysis, and a
reimported photo is queued again after its old embedding is cleared. The
Settings page also shows progress, allows pausing, and can delete the
content-search embeddings and scan history without touching your photos.

Type a word or short phrase in the normal search box, for example `laptop`,
`red car`, `birthday cake` or `snowy mountain`.  Keyword matches appear
immediately; content matches are added after a short pause.  The
**Sensitivity** control offers **Strict**, **Balanced** and **Broad**; changing
it re-ranks the current query without re-analysing photos.  When a content
search is active, **View > Sort Photos > Best Match** orders the grid by
similarity.  Right-click a photo and choose **This Isn't a Match for ...** to
exclude it; undo restores it.

**Photos > Find Similar Photos** opens a temporary page of visually similar
photos.  Opening it clears any active camera/date, text, rating or media
filter from the shared search bar so all returned photos are visible; filters
can still be applied within the similar page.  The Categories view is archived
for now; its source is kept in `archive/categories/`.

Content search is useful for common objects and scenes, but it is not a
caption reader or a guarantee.  It is weakest for rare concepts, fine-grained
counts, text-heavy images, non-English queries and abstract phrases.  Scores
are relative to each query, so **Balanced** intentionally uses a relative
margin rather than a fixed probability.  A model trained mainly on English
captions will not translate Spanish, German or other query languages.  The
feature never writes labels or embeddings into your tags or original files, and
embeddings from different model packs are never compared.

## Searching for text in photos

Shotbetter can recognize text in screenshots, documents, receipts, signs and
whiteboards, entirely on your computer.  Two OCR engines are available and
**only one may be enabled at a time**:

- **OCR (Tesseract)** uses the system `tesseract` executable and its installed
  language data.  It is the simplest option when Tesseract is already installed.
- **OCR (ONNX)** uses the `shotbetter-ocrd` helper and a bundled PaddleOCR-style
  model pack.  The store offers a lean download that uses system OpenCV and
  ONNX Runtime, and a self-contained download that includes them.

Install the engines from **Edit > Preferences > Plugins > Get More Plugins**
and enable one.  `tesseract` must be installed for the Tesseract engine.  Enabling the second
engine disables the first.  Automatic recognition runs for newly imported
photos while the plugin is enabled; **Photos > Recognize Text** re-runs the
current selection and **Photos > Show Recognized Text** (or the optional Text
panel under **View**) shows the stored paragraphs.  The engine's Settings page
can scan the existing library, pause or resume the queue, and delete all OCR
data without touching your photos.

Tesseract needs `tesseract-ocr` and the matching language pack (for example
`tesseract-ocr-eng`).  The ONNX download bundles the Low, Medium and High
PaddleOCR tiers.  The ONNX plugin's Settings page chooses a **Low**, **Medium**
or **High** model tier: Low is the smallest and fastest, Medium is the
recommended default, and High uses the much slower server models for difficult
images.  `SHOTBETTER_OCR_MODELS` can still point at a custom pack.  See the
`shotbetter-plugins` repository for the pack format and a local engine
benchmark.

Use the search scope selector beside the search box to search **Everything**,
**Text in photos**, **Visual labels** or **Text + labels**.  OCR text is derived
data: it is stored separately from tags and original file metadata, and is
deleted with the photo.  You can also switch on **Select Text** in the photo
view to drag over recognized lines, or to OCR an arbitrary region on demand.

## Viewing and editing

Double-click a photo to open it. Use the left and right arrow keys to move
between photos, `F11` for fullscreen, and `F5` to start a slideshow. Press
`Esc` to leave fullscreen or close the slideshow.

The photo view gives you rotate, crop, straighten, red-eye removal, colour
adjustment and auto-enhance. Edits are non-destructive: Shotbetter keeps the
original file and writes a developed copy when you export or share. You can
undo and redo changes from the **Edit** menu while the photo is open.
For very large photos the zoom view works from a screen-sized copy, so 1:1
is slightly softened on originals much larger than the display; this keeps
zooming responsive and memory use bounded.

Crop, straighten, auto-enhance, colour adjustments and red-eye are stored in
the Shotbetter catalogue (`~/.shotbetter/data/photo.db`); they are not painted
into the original JPEG, PNG or TIFF. The original file stays untouched, and
**Revert** removes the catalogue edits without changing it. Exporting,
printing or sharing applies the edits to the generated copy.

Tags, title, ratings, capture date and orientation are also stored in the
catalogue by default. If you enable **Write tags, titles, and other metadata
to photo files** in **Edit > Preferences**, Shotbetter also writes those fields
into the photo's metadata. That setting does not bake crop or enhancement into
the pixels; use **File > Export** if you need a file with the edits applied.

To rotate or enhance several photos at once, select them in the thumbnail view
and use the toolbar.

## Browsing photos on a map

The optional **Places** plugin adds a **Map** entry to the sidebar. It shows
geotagged photos as thumbnail clusters over a built-in world outline; clicking
a cluster zooms in and lists its photos on the right. GPS coordinates from
imports are stored in the catalogue, and older photos are scanned for location
metadata in the background the first time the view is opened.

Online OpenStreetMap tiles are off by default. Enable **Online map tiles** to
fetch only the visible area, or use **Download Maps…** with a map-pack catalogue
URL to download a global overview and regional offline maps. Offline packs are
standard MBTiles files stored in `~/.local/share/shotbetter/places/maps/`;
place names, reverse geocoding and vector maps are planned later.

## Playing videos

Double-click a video, press Enter on it, or use **Photos > Play Video**
(`Ctrl+Y`) to play it inside the Shotbetter window. The player page has a
control bar for play/pause, stop, seeking, volume, mute and playback speed, and
the **Video** menu mirrors those actions. Switching away from the page pauses
playback; **Close** stops it and returns to the library.

The bundled **MPV Video Player** plugin uses the system `libmpv` library and is
enabled by default. If libmpv is not installed, or the plugin is disabled under
**Edit > Preferences > Plugins**, Shotbetter falls back to your desktop's
default video player.

## Exporting, printing and sharing

**File > Export** (or `Ctrl+Shift+E`) writes copies of the selected photos to a
folder you choose. You can set the image format, quality and size in the export
dialog. **File > Print** (`Ctrl+P`) sends the selection to a printer.

**File > Share** opens a share dialog for the selected photos and videos. You
can send them through the system email composer, share them to a KDE Connect
device, or open them with an installed application. Images are shared from
their library files; use **File > Export** first if you need your non-destructive
edits baked into the shared copy.

You can set a photo as the desktop background from the photo view. This uses
the desktop settings exposed by GSettings on the current desktop.

## Settings and files

Preferences are under **Edit > Preferences**. Settings are kept in
`~/.config/shotbetter/settings.ini`. The catalogue and thumbnails are in
`~/.shotbetter`:

- `~/.shotbetter/data/photo.db` is the photo catalogue.
- `~/.shotbetter/thumbs` holds generated thumbnails.
- `~/.cache/shotbetter/shotbetter.log` is written when logging is enabled. It is
  privacy-filtered and readable only by your user.

The catalogue uses SQLite's write-ahead log, so a `photo.db-wal` file can
appear next to `photo.db` while Shotbetter is open. It is folded back into
`photo.db` when the application closes.

## Backing up and restoring

Use **File > Back Up Library...** to save your catalogue and settings to a
single `.sbb` backup file; if the chosen filename has no `.sbb` suffix,
Shotbetter appends it. The backup contains `photo.db` (photos, events,
tags, albums, faces, people and edits) and `settings.ini`. It does
**not** contain your original photo files; back those up with your normal file
backup tools, especially if you imported them in place.

**File > Restore Library Backup...** validates the chosen backup, then replaces
the catalogue and settings. Before replacing anything, Shotbetter keeps a copy
of the current catalogue as `photo.db.pre-restore-<date>` in the library data
folder, and the same for `settings.ini`. A restore is applied on the next
start, so Shotbetter asks to close after you confirm. Backups whose schema is
newer than the installed Shotbetter are rejected, and a damaged backup is
refused instead of being restored.

You can also stop Shotbetter and copy the whole `~/.shotbetter` folder; the
original photos are not inside it if you imported them in place.

## Troubleshooting

**The window looks different from the rest of my desktop.** Shotbetter uses
GTK2. It follows the GTK2 theme selected by your desktop, not the GTK3 theme.
If no GTK2 theme is configured, it falls back to a plain default theme.

**A camera does not appear.** Make sure gPhoto2 can see it. You can test from a
terminal with `gphoto2 --auto-detect`. Shotbetter uses the same library.

**Videos do not play or thumbnails are missing.** Video thumbnails need the
GStreamer 1.0 good, base and libav plugin packages. In-window playback needs
the system `libmpv` library (`libmpv2` on Debian) and the **MPV Video Player**
plugin; otherwise Shotbetter falls back to the default desktop player. Video
support is basic and not as well tested as still-image support.

**Something crashed.** On the first interactive launch, and once after
upgrading to a testing build, Shotbetter asks whether it may keep crash reports
on this computer. Reporting is off unless you choose **Enable Crash Reports**.
Nothing is uploaded automatically. When Shotbetter crashes, a dialog shows the
report first; you can edit it, copy it, or use **Report on Gitea...** or
**Report on GitHub...**, which copy the report and open a new public issue for
you to review and submit.
Reports contain the version, crash trace, recent privacy-filtered log messages
and any description you add. They do not include photos or library paths. You
can change this under **Edit > Preferences > Miscellaneous** and delete saved
reports there. When reporting is disabled no crash watcher or report is kept.

Shotbetter also writes a support log to
`~/.cache/shotbetter/shotbetter.log`. Fatal assertions and crash backtraces
are appended there automatically. For verbose logging, start it like this:

```sh
SHOTBETTER_LOG=1 shotbetter
```

To use a different log file:

```sh
SHOTBETTER_LOG_FILE=/tmp/shotbetter.log shotbetter
```

The log is filtered before it is written: photo paths and file names, home
directory paths and map coordinates are replaced with placeholders such as
`[path]`, `[file]` and `[coordinates]`. A log left by an older build is
started afresh on the first run, so old entries are not submitted by mistake.
Use **Help > Save Support Log...** to save a fresh, filtered copy to attach to
a bug report. For local development only, `SHOTBETTER_LOG_UNSAFE=1` disables
the filter; logs written that way are reset on the next normal start, and a
crash report made during such a run omits the log section.

**The applications menu entry does not update after installation.** Run
`sudo update-desktop-database` and
`sudo gtk-update-icon-cache -t -f /usr/share/icons/hicolor`, or log out and
back in.

## Building from source

The build uses Vala 0.56 and a few libraries that are no longer packaged on
current distributions. A ready-to-use toolchain is distributed as the separate
`shotbetter-buildenv` tarball. Install the packages listed in `BUILDING.md`,
then download `shotbetter-*-buildenv-x86_64.tar.xz` from the
[latest release](https://github.com/Laki2128/shotbetter/releases/latest) and
extract it next to the source checkout:

```sh
cd /path/to/shotbetter
tar -C .. -xJf /path/to/shotbetter-0.1.0-buildenv-x86_64.tar.xz
```

This creates `/path/to/shotbetter-buildenv`; use the version shown on the
release page. To keep it elsewhere, point `SHOTBETTER_BUILDENV` at the
directory containing `valac` and `sysroot`. See `BUILDING.md` for details and
the package names for Debian, Fedora and Arch.

Quick build:

```sh
./build.sh
```

Run the pure-logic test suite:

```sh
./build.sh test
```

Release packages:

```sh
./packaging/build-packages.sh
```

The packages are written to `dist/`:

- `shotbetter_<version>-<release>_amd64.deb`
- `shotbetter-<version>-<release>.x86_64.rpm`
- `shotbetter-<version>-x86_64.AppImage`
- `shotbetter-<version>-linux-x86_64.tar.gz` (portable tarball)
- `shotbetter-<version>-source.tar.gz`
- `shotbetter-<version>-offline-installer-x86_64.tar.gz`
- `shotbetter-<version>-portable-runtime-x86_64.tar.gz` (self-contained)

The AppImage is built when `appimagetool` is available; see
`packaging/make-appimage.sh` for the download link.

## Version control

The project is a Git repository with `main` as its development branch. The
initial album-capable snapshot is tagged `v0.10.1-3`.

Build products, generated Vala C files, object files, packages and the local
build environment are excluded by `.gitignore`, so a normal `./build.sh` does
not dirty the working tree.

Daily workflow:

```sh
git status
git diff
git add -A
git commit -m "Describe the change"
git log --oneline --decorate
```

Releases are built and published by GitHub Actions on GitHub-hosted runners.
Push a `v*` tag; the tag name supplies the version and packaging revision:

```sh
git tag -a v0.1.0-alpha -m "Shotbetter 0.1.0 Alpha"
git push github main v0.1.0-alpha
```

`v0.1.0-alpha` becomes version `0.1.0`, package release `alpha`, and is
published as a prerelease. A tag without a suffix such as `v0.2.0` uses
package release `1`. The workflow runs the tests, builds the Debian package,
RPM, AppImage, portable,
runtime, source and offline-installer tarballs plus `SHA256SUMS`, and attaches
them to the GitHub release. A Gitea Actions workflow then mirrors the verified
assets to the Gitea release. Both workflows can also be started manually with
an existing tag.

Build locally with the same version numbers:

```sh
SHOTBETTER_VERSION=0.1.0 SHOTBETTER_RELEASE=alpha ./packaging/build-packages.sh
```

The `origin` remote is the Gitea development repository at
`git.lakiweb.net` and `github` is the public GitHub repository. The hosted
release setup and the Gitea mirror are documented in `CI.md` and
`BUILDING.md`; report bugs through
[GitHub Issues](https://github.com/Laki2128/shotbetter/issues) or the
[Gitea tracker](https://git.lakiweb.net/laki/shotbetter/issues). See
`CONTRIBUTING.md` before opening a pull request.

## Updating an installed build

After changing and building the source, close Shotbetter and run:

```sh
./update-installed.sh
```

The script installs the current build under `/usr`, updates the private
`libgee` copy, and refreshes a `~/.local/bin/shotbetter` installation if one
exists (otherwise that older copy would shadow the system binary). It asks for
your password through `sudo`.

Use `./update-installed.sh --build` to force a rebuild first. The script
refuses to run while Shotbetter is open.

For a proper package upgrade instead, rebuild the packages and install the
Debian file:

```sh
./packaging/build-packages.sh
sudo apt install --reinstall ./dist/shotbetter_0.1.0-alpha_amd64.deb
```

## License and credits

Shotbetter is based on Shotwell 0.10.1 by the Yorba Foundation and Shotwell
contributors. Shotbetter source code, documentation, translations and scripts
are licensed under the GNU General Public License, version 3 or later.
See `COPYING` and `NOTICE`.

Some third-party icons remain under Creative Commons Attribution-ShareAlike
3.0 (CC BY-SA 3.0); see `COPYING.CC-BY-SA-3.0` and the credits in `NOTICE`.

Shotbetter is maintained by laki <mail@lakiweb.net>. Fork changes and the
Shotbetter branding are by laki.
