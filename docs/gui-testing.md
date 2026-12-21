# Xephyr GUI testing

See `AGENTS.md` for the build and verification loop and `docs/import.md` for import rules.

For UI changes, drive a real GTK window in the background without taking over
the user's pointer. Start a nested X server on a spare display and point both
Shotbetter and the input helper at it:

```sh
Xephyr :2 -screen 1280x800 -ac -br -noreset \
    >/tmp/opencode/xephyr.log 2>&1 &
mkdir -p /tmp/opencode/gui/home /tmp/opencode/gui/data
HOME=/tmp/opencode/gui/home \
XDG_CONFIG_HOME=/tmp/opencode/gui/home/.config \
XDG_CACHE_HOME=/tmp/opencode/gui/home/.cache \
DISPLAY=:2 \
LD_LIBRARY_PATH=../shotbetter-buildenv/sysroot/lib \
SHOTBETTER_LOG_FILE=/tmp/opencode/gui/app.log \
./shotbetter --datadir=/tmp/opencode/gui/data &
sleep 2

DISPLAY=:2 import -window root /tmp/opencode/gui/shot.png
DISPLAY=:2 tools/xephyr-drive.py windows
DISPLAY=:2 tools/xephyr-drive.py click 120 180
DISPLAY=:2 tools/xephyr-drive.py key Return
DISPLAY=:2 tools/xephyr-drive.py type "sunset"
DISPLAY=:2 tools/xephyr-drive.py focus Shotbetter
```

`tools/xephyr-drive.py` uses python3-xlib and XTEST. It can move, click, drag,
press keys, type ASCII text, focus a window by title, and list windows.
Screenshots use ImageMagick's `import` (or `scrot`) with `DISPLAY=:2`.

- Xephyr needs an existing session display (normally `:0`) to embed its window;
  use `Xvfb`/`xvfb-run` only when no real display is available.
- Keep every command on the nested display. Never run XTEST against the user's
  real `DISPLAY`; that moves their pointer and can click their windows.
- Shotbetter takes a per-data-directory instance lock (`<datadir>/shotbetter.lock`
  with `flock`), so a nested instance using its own `--datadir` can run beside
  a normal app. There is currently no cross-process activation or camera-mount
  forwarding; a second instance against the same data directory exits.
- Tear down the app and Xephyr when done. Remove a stale `/tmp/.X2-lock` only
  after confirming that no Xephyr process is using it.
