/* SPDX-License-Identifier: GPL-3.0-or-later
 * Copyright 2009-2011 Yorba Foundation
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

[DBus (name="org.gnome.ScreenSaver")]
interface ScreensaverControl : Object {
    public abstract void Inhibit(string app, string reason, out uint32 cookie) throws IOError;
    
    public abstract void UnInhibit(uint32 cookie) throws IOError;
}

public class Screensaver {
    private ScreensaverControl? ctrl = null;
    private uint32 cookie = 0;
    
    public Screensaver() {
        try {
            ctrl = Bus.get_proxy_sync(BusType.SESSION, "org.gnome.ScreenSaver",
                "/org/gnome/ScreenSaver");
        } catch (IOError ioe) {
            warning("Unable to obtain connection to screensaver control: %s", ioe.message);
        }
    }
    
    public void inhibit(string reason) {
        if (ctrl == null || cookie != 0)
            return;
        
        try {
            ctrl.Inhibit("Shotbetter", reason, out cookie);
        } catch (IOError ioe) {
            warning("Unable to inhibit screensaver: %s", ioe.message);
        }
    }
    
    public void uninhibit() {
        if (ctrl == null || cookie == 0)
            return;
        
        try {
            ctrl.UnInhibit(cookie);
        } catch (IOError ioe) {
            warning("Unable to uninhibit screensaver: %s", ioe.message);
        }
        
        cookie = 0;
    }
}

