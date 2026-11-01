# Shotbetter

Shotbetter is a photo manager for the GNOME desktop. It imports photos from
your disk or camera, sorts them into events, groups them into albums, lets you
tag and rate them, and handles basic editing, slideshows, printing and export.
It is a fork of Shotwell 0.10.1, so it uses the GTK2 interface from that
release.

Shotbetter keeps its own library in `~/.shotbetter`, separate from any
installed Shotwell copy. Your original photo files are not moved or changed
when you import them unless you ask Shotbetter to copy them into its library.

## Installing

cd /home/laki/Other/Programs/shotbetter && ./update-installed.sh

### Debian or Ubuntu

```sh
sudo apt install ./shotbetter_0.10.1-2_amd64.deb
```

If `apt` refuses the local file, use `sudo dpkg -i` and then
`sudo apt -f install` to pull in missing dependencies.

### Fedora, openSUSE or another RPM distribution

```sh
sudo rpm -i shotbetter-0.10.1-2.x86_64.rpm
```

or:

```sh
sudo dnf install ./shotbetter-0.10.1-2.x86_64.rpm
```

### Tarball

The portable tarball can run from any directory:

```sh
tar xzf shotbetter-0.10.1-linux-x86_64.tar.gz
cd shotbetter-0.10.1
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
**Edit > Preferences > Sidebar** to reorder sections, remove them from the
sidebar, hide the sidebar or bottom toolbar, or toggle fullscreen. **F11** also
toggles fullscreen, including for the thumbnail grid.

The main area shows thumbnails or a single photo. The toolbar at the bottom
changes depending on what you have selected. To the left of the zoom slider it
shows the date range of the thumbnails currently on screen, and updates as you
scroll. The status bar at the bottom-left shows the title, date, size and
exposure information for the current selection.

## Importing photos

Use **File > Import From Folder** to add a folder, or drag files and folders
from your file manager onto the Shotbetter window. You can also import directly
from a camera when it appears in the sidebar. Shotbetter scans subfolders too.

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

If a photo was imported without a date, open **Undated Photos** in the
sidebar. Select one or more photos, type a date such as `2026-11-01`, and press
Enter. **Select All** chooses every undated photo. **Today** fills in today's
date, and **Use File Date** applies each photo's current file modification date
and time. Enable **Auto from file** to date new undated photos from their file
modification time automatically; it leaves already dated photos alone. The
change is stored in the library only and can be undone with **Edit > Undo**.

RAW files are not supported in this build. Shotbetter skips them during import
and ignores RAW entries left over from older libraries. JPEG, PNG, TIFF, BMP,
GIF, WebP, AVIF, HEIF and JPEG XL files are imported when the corresponding
GdkPixbuf loader is installed on the system.

The old F-Spot import is still available under **File > Import From F-Spot**.
It only works with an F-Spot database that is still present on the machine.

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
merge two people, hide someone, or mark a photo as not being that person. All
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

Shotbetter can recognize text in photos with the local Tesseract program.
Images are automatically oriented, small images are upscaled, and contrast is
normalized. Automatic OCR is opt-in: enable **Automatically recognize text when
photos are imported** in the OCR plugin settings, or run **Photos > Recognize
Text** on a selection. Automatic work uses one fast recognition pass; manual
runs use alternate layout modes when confidence is low. The recognized text is included
in the normal search box, so you can find receipts, signs, documents and
screenshots by their contents. OCR runs entirely on your computer and does
nothing if Tesseract is not installed. A progress bar appears while text is
being recognized. To read the full text found in one photo, select it and use
**Photos > Show Recognized Text...** (also available in the single-photo view);
the text can be copied from that window. The single-photo view has a **Text in
this photo** side panel showing status, recognized text, line count and
confidence, with **Recognize/Re-run**, **Cancel**, **Copy** and **Show boxes**
controls. The panel is hidden by default; enable it with **View > Text in This
Photo** and the choice is remembered between sessions. **View > Show Text
Boxes** also outlines recognized regions. OCR text
is stored with line-level boxes and indexed for fast search. To change the OCR
language or enable automatic OCR, select **Tesseract OCR** under **Edit >
Preferences > Plugins** and click **Settings**.

Shotbetter can also find faces and group photos by person. Enable **Face
Analysis** under **Edit > Preferences > Plugins**, then use **Photos > Detect
Faces** or the **Faces** preferences tab. The detector finds faces locally with
OpenCV and YuNet, and a local SFace model produces an embedding for each face.
Similar faces are grouped into the **People** sidebar view. Open a person to
see their photos, rename them, merge two people, hide someone, or use **This Is
Not ...** on a photo. A new unnamed person is only created after at least three
matching faces, so a single stray face does not clutter the list. User
corrections are stored as facts and are not overridden by later automatic
runs. Recognition runs entirely on your computer: images and face embeddings
never leave the machine. Face data lives in the library database; the Faces
preferences tab can delete it without touching your photos. **View > Show
Faces** outlines detected faces and labels known names in the single-photo view.

Face models are not bundled. Install OpenCV Zoo's
`face_detection_yunet_2023mar.onnx` (MIT) and
`face_recognition_sface_2021dec.onnx` (Apache-2.0) in
`~/.local/share/shotbetter/models/faces/` or
`/usr/share/shotbetter/models/faces/`, or point `SHOTBETTER_FACE_MODELS` at
their directory. The **Face Analysis** plugin must also be enabled under
**Edit > Preferences > Plugins**.

## Viewing and editing

Double-click a photo to open it. Use the left and right arrow keys to move
between photos, `F11` for fullscreen, and `F5` to start a slideshow. Press
`Esc` to leave fullscreen or close the slideshow.

The photo view gives you rotate, crop, straighten, red-eye removal, colour
adjustment and auto-enhance. Edits are non-destructive: Shotbetter keeps the
original file and writes a developed copy when you export or share. You can
undo and redo changes from the **Edit** menu while the photo is open.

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
- `~/.shotbetter/shotbetter.log` is written when logging is enabled.

To back up your catalogue, close Shotbetter and copy the whole `~/.shotbetter`
folder. The original photos are not inside it if you imported them in place.

## Troubleshooting

**The window looks different from the rest of my desktop.** Shotbetter uses
GTK2. It follows the GTK2 theme selected by your desktop, not the GTK3 theme.
If no GTK2 theme is configured, it falls back to a plain default theme.

**A camera does not appear.** Make sure gPhoto2 can see it. You can test from a
terminal with `gphoto2 --auto-detect`. Shotbetter uses the same library.

**Videos do not play or thumbnails are missing.** Install the GStreamer 1.0
good, base and libav plugin packages for your distribution. Video support is
basic and not as well tested as still-image support.

**Something crashed.** Shotbetter writes a log to
`~/.cache/shotbetter/shotbetter.log`. Fatal assertions and crash backtraces
are appended there automatically. For verbose logging, start it like this:

```sh
SHOTBETTER_LOG=1 shotbetter
```

To use a different log file:

```sh
SHOTBETTER_LOG_FILE=/tmp/shotbetter.log shotbetter
```

Send that file if you need help tracking down a problem.

**The applications menu entry does not update after installation.** Run
`sudo update-desktop-database` and
`sudo gtk-update-icon-cache -t -f /usr/share/icons/hicolor`, or log out and
back in.

## Building from source

The build uses Vala 0.56 and a few libraries that are no longer packaged on
current distributions. A ready-to-use toolchain is included in the separate
`shotbetter-buildenv` tarball. See `BUILDING.md` for the details and the
package names for Debian, Fedora and Arch.

Quick build:

```sh
./build.sh
```

Release packages:

```sh
./packaging/build-packages.sh
```

The packages are written to `dist/`.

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

When preparing a release, bump `RELEASE` in `packaging/build-packages.sh`,
then commit and tag the release:

```sh
git add -A
git commit -m "Prepare 0.10.1-4"
git tag -a v0.10.1-4 -m "Shotbetter 0.10.1 release 4"
./packaging/build-packages.sh
```

No remote is configured by default. To keep a copy on a Git host:

```sh
git remote add origin git@github.com:YOURUSER/shotbetter.git
git push -u origin main --tags
```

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
sudo apt install --reinstall ./dist/shotbetter_0.10.1-3_amd64.deb
```

## License and credits

Shotbetter is based on Shotwell 0.10.1 by the Yorba Foundation and Shotwell
contributors. The original code and artwork are licensed under the GNU Lesser
General Public License, version 2.1 or later. See `COPYING` and `NOTICE`.

Fork changes and the Shotbetter branding are by laki.
