/* Copyright 2026
 *
 * This software is licensed under the GNU Lesser General Public License
 * (version 2.1 or later).  See the COPYING file in this distribution.
 */

namespace People {

internal static Icon people_icon;
internal static Icon person_icon;

public void init() throws Error {
    people_icon = new ThemedIcon("system-users");
    person_icon = new ThemedIcon("avatar-default");
}

public void terminate() {
    people_icon = null;
    person_icon = null;
}

}
