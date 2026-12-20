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

#
# Development-only menu checker for the Shotbetter UI definitions.
#
# GTK's GtkUIManager merges the UI files for a page, so an action key can be
# added to the same menubar from more than one file.  This script reports any
# action key that appears twice in one merged menubar or popup and can print a
# short inventory of every menu.
#
# Usage:
#   tools/check-menus.py                 # check ui/*.ui
#   tools/check-menus.py --inventory     # check and list the menu contents
#   tools/check-menus.py --ui-dir ui     # check a different directory
#
# It is not part of the application build.

import argparse
import os
import sys
import xml.etree.ElementTree as ET


MENU_TAGS = ("menubar", "popup")


def menu_entries(menu):
    """Yield every action key below a menubar or popup, in document order."""
    for element in menu.iter():
        if element is menu:
            continue
        if element.tag in ("menuitem", "menu"):
            action = element.get("action")
            if action:
                yield action, element.tag, element.get("name") or action


def top_level_menus(root):
    for element in root:
        if element.tag in MENU_TAGS:
            yield element


def inventory(root):
    for menu in top_level_menus(root):
        print("%s %s" % (menu.tag, menu.get("name") or "(unnamed)"))
        for action, tag, name in menu_entries(menu):
            print("    %-9s %-24s %s" % (tag, name, action))


def check(root, path):
    problems = 0
    for menu in top_level_menus(root):
        seen = {}
        for action, tag, name in menu_entries(menu):
            if action in seen:
                previous = seen[action]
                print("%s: %s %s has duplicate action %r (%s and %s)" % (
                    path, menu.tag, menu.get("name") or "(unnamed)", action,
                    previous, name))
                problems += 1
            else:
                seen[action] = name
    return problems


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--ui-dir", default=os.path.join(
        os.path.dirname(os.path.dirname(os.path.abspath(__file__))), "ui"))
    parser.add_argument("--inventory", action="store_true",
                        help="print every menubar and popup after checking it")
    args = parser.parse_args()

    ui_files = sorted(
        os.path.join(args.ui_dir, name)
        for name in os.listdir(args.ui_dir)
        if name.endswith(".ui"))
    if not ui_files:
        print("no .ui files found in %s" % args.ui_dir, file=sys.stderr)
        return 1

    problems = 0
    for path in ui_files:
        try:
            root = ET.parse(path).getroot()
        except ET.ParseError as error:
            print("%s: %s" % (path, error), file=sys.stderr)
            problems += 1
            continue
        problems += check(root, path)
        if args.inventory:
            inventory(root)

    # Each UI file is checked on its own.  Pages that merge several files (for
    # example media.ui plus event.ui) cannot be assembled here without the
    # application's page inheritance, so duplicate action keys must be avoided
    # per file and across files that share a menubar.
    if problems:
        print("%d menu problem(s)" % problems, file=sys.stderr)
        return 1

    print("checked %d UI file(s): no duplicate actions per menubar or popup" %
          len(ui_files))
    return 0


if __name__ == "__main__":
    sys.exit(main())
