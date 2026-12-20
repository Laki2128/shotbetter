/* SPDX-License-Identifier: GPL-3.0-or-later
 * Copyright 2011 Yorba Foundation
 *
 * This program is free software: you can redistribute it and/or modify
 * it under the terms of the GNU General Public License as published by
 * the Free Software Foundation, either version 3 of the License, or
 * (at your option) any later version.
 *
 * This program is distributed in the hope that it will be useful,
 * but WITHOUT ANY WARRANTY; without even the implied warranty of
 * MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE.  See the
 * GNU General Public License for more details.
 *
 * You should have received a copy of the GNU General Public License
 * along with this program.  If not, see <https://www.gnu.org/licenses/>.
 */

namespace Albums {

internal static Icon albums_icon;
internal static Icon albums_open_icon;
internal static Icon albums_closed_icon;
internal static Icon album_icon;

public void init() throws Error {
    albums_icon = new ThemedIcon("folder");
    albums_open_icon = new ThemedIcon("folder-open");
    albums_closed_icon = new ThemedIcon("folder");
    album_icon = new ThemedIcon("folder");
}

public void terminate() {
    albums_icon = null;
    albums_open_icon = null;
    albums_closed_icon = null;
    album_icon = null;
}

}
