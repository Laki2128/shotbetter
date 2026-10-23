# Find Duplicates

Optional sidebar view that groups photos with identical full-file MD5 hashes.
Filenames are ignored, so two different photos with the same basename in
different folders are not treated as duplicates.

Select a group, mark the copy to keep, then use **Trash Unkept**. Removal goes
through the normal Shotbetter trash command, so it is undoable and keeps the
library index consistent.

The plugin owns no database code or hash files. The host performs the lookup
through `Spit.Views.HostInterface` and only exposes photo IDs, paths, sizes and
timestamps to the view.
