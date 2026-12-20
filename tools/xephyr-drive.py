#!/usr/bin/env python3
# SPDX-License-Identifier: GPL-3.0-or-later
# This program is free software: you can redistribute it and/or modify
# it under the terms of the GNU General Public License as published by
# the Free Software Foundation, either version 3 of the License, or
# (at your option) any later version.
#
# This program is distributed in the hope that it will be useful,
# but WITHOUT ANY WARRANTY; without even the implied warranty of
# MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE.  See the
# GNU General Public License for more details.
#
# You should have received a copy of the GNU General Public License
# along with this program.  If not, see <https://www.gnu.org/licenses/>.

"""Drive a nested X server with the XTEST extension.

This is a development helper for testing Shotbetter in Xephyr without sending
input to the real desktop.  Start Xephyr on a spare display and point DISPLAY at
it, then use this script to move, click, drag, type and focus windows.

Examples:
    Xephyr :2 -screen 1280x800 -ac -br -noreset &
    DISPLAY=:2 HOME=/tmp/x-home \\
        LD_LIBRARY_PATH=../shotbetter-buildenv/sysroot/lib \\
        ./shotbetter --datadir=/tmp/x-data &

    DISPLAY=:2 tools/xephyr-drive.py click 120 180
    DISPLAY=:2 tools/xephyr-drive.py key Return
    DISPLAY=:2 tools/xephyr-drive.py type "sunset"
    DISPLAY=:2 tools/xephyr-drive.py focus Shotbetter
    DISPLAY=:2 import -window root /tmp/shot.png

The script intentionally sends events only to the display named by DISPLAY.
Never point it at :0 while the user is working.
"""

import argparse
import os
import sys
import time

try:
    from Xlib import X, XK, display
    from Xlib.ext import xtest
except ImportError:
    sys.exit("error: python3-xlib is required (python3 -c 'import Xlib')")

SHIFTED = set("~!@#$%^&*()_+{}|:\"<>?")
KEYSYM_NAMES = {
    " ": "space",
    "\n": "Return",
    "\t": "Tab",
    "-": "minus",
    "_": "underscore",
    ".": "period",
    ",": "comma",
    "/": "slash",
    "?": "question",
    "!": "exclam",
    "@": "at",
    "#": "numbersign",
    ":": "colon",
    ";": "semicolon",
    "=": "equal",
    "+": "plus",
    "*": "asterisk",
    "(": "parenleft",
    ")": "parenright",
    "[": "bracketleft",
    "]": "bracketright",
    "{": "braceleft",
    "}": "braceright",
    "\\": "backslash",
    "'": "apostrophe",
    '"': "quotedbl",
}


def connect():
    name = os.environ.get("DISPLAY")
    if not name:
        sys.exit("error: set DISPLAY to the nested X server, e.g. DISPLAY=:2")
    return display.Display(name)


def pause(seconds=0.08):
    time.sleep(seconds)


def move(disp, x, y):
    xtest.fake_input(disp, X.MotionNotify, x=x, y=y)
    disp.sync()
    pause(0.15)


def click(disp, x, y, button=1, count=1):
    move(disp, x, y)
    for _ in range(count):
        xtest.fake_input(disp, X.ButtonPress, button)
        xtest.fake_input(disp, X.ButtonRelease, button)
        disp.sync()
        pause(0.08)


def drag(disp, x1, y1, x2, y2, button=1):
    move(disp, x1, y1)
    xtest.fake_input(disp, X.ButtonPress, button)
    disp.sync()
    pause(0.1)
    steps = 12
    for index in range(1, steps + 1):
        xtest.fake_input(
            disp,
            X.MotionNotify,
            x=int(x1 + (x2 - x1) * index / steps),
            y=int(y1 + (y2 - y1) * index / steps),
        )
        disp.sync()
        pause(0.03)
    xtest.fake_input(disp, X.ButtonRelease, button)
    disp.sync()
    pause(0.2)


def keycode(disp, name):
    keysym = XK.string_to_keysym(name)
    if keysym == 0:
        raise SystemExit("unknown key name: %s" % name)
    code = disp.keysym_to_keycode(keysym)
    if code == 0:
        raise SystemExit("key has no keycode: %s" % name)
    return code


def press(disp, name, ctrl=False, alt=False, shift=False):
    modifiers = []
    if ctrl:
        modifiers.append("Control_L")
    if alt:
        modifiers.append("Alt_L")
    if shift:
        modifiers.append("Shift_L")

    codes = [keycode(disp, modifier) for modifier in modifiers]
    for code in codes:
        xtest.fake_input(disp, X.KeyPress, code)
    code = keycode(disp, name)
    xtest.fake_input(disp, X.KeyPress, code)
    xtest.fake_input(disp, X.KeyRelease, code)
    for code in reversed(codes):
        xtest.fake_input(disp, X.KeyRelease, code)
    disp.sync()
    pause(0.15)


def type_text(disp, text):
    for char in text:
        shift = char.isupper() or char in SHIFTED
        name = KEYSYM_NAMES.get(char)
        if name is None:
            name = char.lower() if char.isalpha() else char
        press(disp, name, shift=shift)
        pause(0.03)


def find_window(window, title):
    try:
        name = window.get_wm_name()
        if name and title in name:
            if window.get_attributes().map_state == X.IsViewable:
                return window
    except Exception:
        pass

    try:
        for child in window.query_tree().children:
            found = find_window(child, title)
            if found is not None:
                return found
    except Exception:
        pass

    return None


def focus(disp, title):
    window = find_window(disp.screen().root, title)
    if window is None:
        raise SystemExit("no viewable window matching: %s" % title)
    window.configure(stack_mode=X.Above)
    window.set_input_focus(X.RevertToParent, X.CurrentTime)
    disp.sync()
    print("focused %s" % title)


def list_windows(window, depth=0):
    try:
        name = window.get_wm_name()
    except Exception:
        name = None

    if name:
        geometry = window.get_geometry()
        mapped = window.get_attributes().map_state == X.IsViewable
        print(
            "%s%s %dx%d%+d%+d %s"
            % (
                "  " * depth,
                repr(name),
                geometry.width,
                geometry.height,
                geometry.x,
                geometry.y,
                "viewable" if mapped else "unmapped",
            )
        )

    try:
        for child in window.query_tree().children:
            list_windows(child, depth + 1)
    except Exception:
        pass


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("command", choices=["move", "click", "drag", "key", "type", "focus", "windows"])
    parser.add_argument("args", nargs=argparse.REMAINDER)
    options = parser.parse_args()

    disp = connect()
    command = options.command
    args = options.args

    if command == "move":
        move(disp, int(args[0]), int(args[1]))
    elif command == "click":
        click(
            disp,
            int(args[0]),
            int(args[1]),
            int(args[2]) if len(args) > 2 else 1,
            int(args[3]) if len(args) > 3 else 1,
        )
    elif command == "drag":
        drag(disp, *[int(value) for value in args[:4]])
    elif command == "key":
        if not args:
            raise SystemExit("usage: key NAME [ctrl] [alt] [shift]")
        flags = args[1:]
        press(
            disp,
            args[0],
            ctrl="ctrl" in flags,
            alt="alt" in flags,
            shift="shift" in flags,
        )
    elif command == "type":
        if not args:
            raise SystemExit("usage: type TEXT")
        type_text(disp, " ".join(args))
    elif command == "focus":
        if not args:
            raise SystemExit("usage: focus TITLE")
        focus(disp, " ".join(args))
    elif command == "windows":
        list_windows(disp.screen().root)


if __name__ == "__main__":
    main()
