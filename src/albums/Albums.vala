/* Copyright 2011 Yorba Foundation
 *
 * This software is licensed under the GNU Lesser General Public License
 * (version 2.1 or later).  See the COPYING file in this distribution.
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
