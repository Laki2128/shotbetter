## Done
1. Adjust date and time twice

3. Similar photos crashes when done twice

4. People view is slow and needs design improvements
4.1. Counts are off (people view)
4.2. Search bar looks inconsistent
4.3. There are thousands of people, there are too many, it has to be better accuracy (higher value), or more people needed to make a person

5. Adjust date and time appears twice

6. Clean up the menu system

7. Add "blocked folders" and "Sidebar" to "miscellaneous" tab in settings

9. Make the OCR sidebar a view in the view menu, and add more OCR options for copying text to the menu (photos -> OCR -> copy all text, for example), and make the sidebar only appear when the plugin is active.

10. When the events, tags, etc is turned off in sidebar, remove from menu too

### Places plugin
 - Once it was made, people's faces stopped showing up in people view, and the program crashes when selecting a person.

- The pin design is not what I want. I want a full GTK2 version of the pin that uses GTK2 design. I know it's possible. It looks like ~/Downloads/shotbetter-places-pin.png. 

- The width of the "select a marker" panel should be remembered and should take up around maybe 1/3 of the area on default.

- Double clicking on images is slow

- The "select a marker" view doesn't look clean - It should show images as if they are in the main library panel.

- Find other bugs and possible points of improvement yourself.

8. Make "cameras" not crash the program

### Bug-fix pass (2026-12-21)

- OCR failures are no longer stored as successful empty scans, schema upgrades preserve OCR data, backup/WAL handling and transaction nesting are safe, and stored numeric zero settings are preserved.
- Direct-editor save/Save As safety, undo snapshots for favorites, tags and dates, welcome/camera/export/trash data-loss cases, and import/archive/download security bounds are fixed.
- Selection and scroll are preserved during People, OCR, Places, Find Duplicates, Preferences and plugin-list refreshes.
- Places double-click no longer flashes the Library page; transient pages, video Escape, fullscreen toolbars, slideshow controls, search state and sidebar ordering are fixed.
- People caches and face dialogs, plugin store and maps lifecycle, OCR/label helpers, transitions and video player state are corrected.
- Final polish: backup filenames are normalized to `.sbb`, restore counts use singular/plural text, export Enter respects a disabled OK button, home-directory import offers a Library Location button, no-op title/event renames no longer create undo entries, the Offline branch disconnects the right signal, the date hint describes the effective display date, and direct-editor tooltips/labels match their actions.

## Almost done/unsure

## Needs work

1. People view needs slight design improvements - ignore for now
