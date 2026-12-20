/* SPDX-License-Identifier: GPL-3.0-or-later
 * Copyright 2010-2011 Yorba Foundation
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

public class Application {
    private static Application instance = null;
    
    public virtual signal void starting() {
    }
    
    public virtual signal void exiting(bool panicked) {
    }
    
    private bool running = false;
    private bool exiting_fired = false;
    
    private Application() {
    }
    
    public static void init() {
        get_instance();
    }
    
    public static void terminate() {
        get_instance().exit();
    }
    
    public static Application get_instance() {
        if (instance == null)
            instance = new Application();
        
        return instance;
    }
    
    public void start() {
        if (running)
            return;
        
        running = true;
        
        starting();
        Gtk.main();
        
        running = false;
    }
    
    public void exit() {
        // only fire this once, but thanks to terminate(), it will be fired at least once (even
        // if start() is not called and "starting" is not fired)
        if (exiting_fired || !running)
            return;
        
        exiting_fired = true;
        
        exiting(false);
        Gtk.main_quit();
    }
    
    // This will fire the exiting signal with panicked set to true, but only if exit() hasn't
    // already been called.  This call will immediately halt the application.
    public void panic() {
        if (!exiting_fired) {
            exiting_fired = true;
            exiting(true);
        }
        
        Posix.exit(1);
    }
}

