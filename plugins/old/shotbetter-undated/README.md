# Undated Photos

Optional sidebar view for assigning dates to photos that were imported without
a usable capture date.

- Lists every photo whose library exposure time is still unset.
- Shows thumbnails and the file path for each photo.
- Select any number of photos, type a date (`YYYY-MM-DD`), and press Enter.
- **Select All** selects every listed photo.
- **Today** fills the date field with today's date.
- **Use File Date** assigns each selected photo its current file modification
  date and time.
- **Auto from file** keeps this setting for future refreshes and automatically
  dates undated photos from their file modification date and time. It never
  changes photos that already have a date.
- **Refresh** picks up newly imported undated photos.

Only visible thumbnails are loaded, with a small preload buffer, and each
thumbnail is fetched from an idle callback. Opening a large undated collection
therefore does not decode thousands of off-screen images.

The date is stored in the Shotbetter library only; original files are not
modified. Assigning a date is an undoable command, and photos that had no event
are attached to the matching day's event automatically.

The plugin owns no database code. It uses `Spit.Views.HostInterface` to list
undated photos and to request the date change; the host performs the edit,
event assignment and undo bookkeeping.
