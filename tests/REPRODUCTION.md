# Stage 0 reproduction notes

These notes record how to reproduce the bugs in `BUGS.md` and what to look for.
They are development notes for the staged bug-fix plan, not user documentation.

All runs use a throwaway library. Never point `--datadir` at the real library.

```sh
rm -rf /tmp/shotbetter-repro
mkdir -p /tmp/shotbetter-repro/home/.config \
         /tmp/shotbetter-repro/home/.cache \
         /tmp/shotbetter-repro/data /tmp/shotbetter-repro/empty
HOME=/tmp/shotbetter-repro/home \
XDG_CONFIG_HOME=/tmp/shotbetter-repro/home/.config \
XDG_CACHE_HOME=/tmp/shotbetter-repro/home/.cache \
LD_LIBRARY_PATH=../shotbetter-buildenv/sysroot/lib \
SHOTBETTER_LOG_FILE=/tmp/shotbetter-repro/app.log \
./shotbetter --datadir=/tmp/shotbetter-repro/data
```

Import a few dated photos, then follow the steps for the matching bug.

## Bug 1/5 - Adjust Date and Time runs twice / appears twice

Steps:

1. Select exactly one photo with a known exposure time.
2. Open **Photos** and expand the date section.
   - Expected failure: **Adjust Date and Time** appears twice, once from the
     DateTime placeholder and once from the externals placeholder.
3. Run it, choose **+1 minute**, and confirm.
4. Compare the stored time before and after.
   - Expected failure: the time advances by 120 seconds.
5. Undo.
   - Expected failure: it may need two undos, or the first undo restores only
     half of the shift.

Code path: `CollectionPage.create_photos_menu_date_injectables()` and
`create_photos_menu_externals_injectables()` both inject `AdjustDateTime`.

## Bug 2 - Categories stuck on "Preparing categories..."

Prerequisites: install a label model pack and enable the Label Analysis plugin.

Steps:

1. Open **Categories** in the sidebar.
2. Watch the status line and empty state.
3. Close Categories, reopen it, and toggle the plugin off and on.
   - Expected failure: the page can remain on **Preparing categories...** with
     no job in flight, including after a cancelled or failed load.

Code path: `CategoryStore.loading` has several exit paths and
`CategoryJob` has no cancellation callback; `CategoriesPage` only updates the
status label instead of rebuilding.

## Bug 3 - Find Similar crashes when done twice

Prerequisites: a content-search embedding model and at least a few embedded
photos.

Steps:

1. Open photo A.
2. **Photos -> Find Similar Photos**, wait for the Similar page.
3. On the Similar page, select photo B and run **Find Similar Photos** again.
4. Repeat five times, then close the Similar page.
5. Run Find Similar from the library page again.
   - Expected failure: a crash or GTK warning caused by destroying the page
     while its own action callback is still running, or a late
     `similar_ready`/`similar_failed` signal reaching a destroyed page.

Code path: `SimilarPage.show_for_photo()` closes and destroys `current_page`
synchronously; signal disconnection happens only in the destructor.

## Bug 4/4.1 - People view is slow and counts are wrong

Prerequisites: a face-scanned library, preferably one with several faces in the
same photo. `tests/fixtures/make-people-library.py` creates a deterministic
version of that scenario.

Steps:

1. Open **People** and time the first paint.
   - Expected failure: N+1 queries - one `get_for_person()` per person - and a
     full clear/rebuild on each scan-progress tick.
2. Find the "one-photo trio" person from the fixture (three faces in one photo).
   - Expected failure: the tile says **3 Photos** even though it shows one
     distinct photo.
3. Reproduce with the fixture:

```sh
# after initialising /tmp/shotbetter-repro/data with the app once
python3 tests/fixtures/make-people-library.py \
    /tmp/shotbetter-repro/data/data/photo.db
```

Expected fixture counts:

| person | state | faces | distinct photos |
| --- | --- | ---: | ---: |
| Alice | named | 5 | 3 (3 faces in photo 1) |
| Bob | named | 3 | 2 (2 faces in photo 4) |
| unnamed cluster | AUTO | 4 | 4 |
| unnamed singleton | AUTO | 1 | 1 |
| Hidden Person | hidden | 3 | 2 (2 faces in photo 12) |
| Carol | named | 2 | 2 |
| one-photo trio | AUTO | 3 | 1 (3 faces in photo 15) |

Code path: `PersonTable.PEOPLE_COLUMNS` reports face detections as
`face_count`; `DirectoryPage.reload()` calls `get_for_person()` per person and
sorts by `face_count`.

## Bug 8 - Cameras crash the program

Steps:

1. Start the application with no camera attached. It must start and exit
   normally; the Cameras branch must be absent, not broken.
2. Attach a camera (or simulate a gPhoto camera whose udev device file is
   missing) and start the application.
   - Expected failure: a null `GUdev.Device` is dereferenced in
     `CameraTable.update_camera_table()`, or one of the `assert()` calls aborts
     the process. A gPhoto error may also escape to the GTK main loop.

Code path: `CameraTable.update_camera_table()` and `Camera.Branch` contain
`assert()` calls and an unchecked `query_by_device_file()` result;
`ImportPage` does not always initialise `camera_name` or handle `init()` errors.
