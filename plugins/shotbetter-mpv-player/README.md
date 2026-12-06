# MPV Video Player

This bundled Shotbetter plugin plays videos inside the main window instead of
handing them to the desktop's default player.

- **Extension point:** `Spit.VideoPlayback`
- **Pluggable ID:** `org.laki.shotbetter.video.mpv`
- **Backend:** the system `libmpv` loaded at runtime with `GModule`

`libmpv` is not a build dependency. The plugin looks for
`$SHOTBETTER_MPV_LIB`, then the usual `libmpv.so.2`, `libmpv.so.1` and
`libmpv.so` names. If none is available the plugin reports itself unavailable,
and **Play Video** falls back to the system default application.

Video is rendered into a `GtkDrawingArea` X11 window through mpv's `wid`
option. The page control bar provides play/pause, stop, a seek range, elapsed
and total time, mute and volume, and playback speed. The **Video** menu and
keyboard shortcuts mirror those controls.

The player is in-process. A libmpv crash would also end Shotbetter, and
playback requires X11 or XWayland because GTK2 has no Wayland backend.
