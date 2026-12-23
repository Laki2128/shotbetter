# Video playback integration

- **Play Video** (double-click, Enter or Ctrl+Y on a video) opens an in-window
  player page instead of handing the file to the desktop.  The page is managed
  by `LibraryWindow.play_video()` and `Library.VideoPlayerPage`; playback itself
  comes from the `Spit.VideoPlayback` extension point.
- `src/plugins/VideoInterfaces.vala` defines the extension point.  A
  `Spit.VideoPlayback.Descriptor` reports `is_available()`, creates a `Player`,
  and the player owns its video widget and bottom `Gtk.Toolbar`.  The host
  overrides `VideoPlayerPage.get_toolbar()` so the player uses the same toolbar
  slot, size and theme style as the regular library pages.  `Library.init()`
  registers the extension point with `org.laki.shotbetter.video.mpv` as a core
  ID.
- `shotbetter-plugins/plugins/shotbetter-mpv-player/` implements the provider.  It
  loads the system libmpv at runtime with `GModule` (no mpv build dependency or
  headers), sets `wid` to the X11 id of a `GtkDrawingArea`, and uses `vo=x11` so
  embedded output scales reliably under Xephyr and XWayland.  It polls mpv
  properties from a GTK timeout and provides play/pause, stop, ten-second skip,
  seek, time, volume/mute and speed controls plus the Video menu.  Volume,
  mute and playback speed are remembered in the plugin's settings.  The player
  shows an opening message while loading and a native error panel with Retry,
  Open in Default Player and Close when initialization fails.
- The optional `Spit.VideoPlayback.PlayerInteraction` interface lets a provider
  request page-level actions without knowing the host UI.  The mpv provider
  uses it for double-click fullscreen and for closing from its error panel.
  Keyboard controls are owned by `VideoPlayerPage`: Space/K play or pause,
  Left/Right seek ten seconds, Shift+Left/Right seek thirty, Up/Down adjust
  volume, M mutes, S stops, F/F11 toggles fullscreen and Escape leaves
  fullscreen first and otherwise closes.  Enter toggles fullscreen when the
  video surface has focus; focused toolbar controls keep their normal Enter
  and arrow behaviour.  Close has no Ctrl+W shortcut.
- The provider calls `setlocale(LC_NUMERIC, "C")` because libmpv requires the C
  numeric locale, matching Kino's behaviour.  It does not touch the other
  locale categories.
- Playback is in-process and X11-only (GTK2 has no Wayland backend).  When the
  plugin is disabled, libmpv is missing, or the display cannot be initialized,
  `play_video()` falls back to the old `AppInfo.launch_default_for_uri()`
  behaviour.
- Browser fullscreen hides the viewer header and menus but keeps the video
  toolbar visible when the bottom-bar preference is enabled.  Closing the
  player while fullscreen leaves fullscreen before returning.
- Switching away from the player page pauses playback.  Closing the page calls
  `Player.close()` and releases the mpv context.  It returns to the page from
  which playback was opened (or the main library page if that page no longer
  exists).  Do not add database writes or schema changes to the player; videos
  remain ordinary library entries.
