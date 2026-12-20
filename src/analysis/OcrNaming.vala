/* SPDX-License-Identifier: GPL-3.0-or-later
 * Copyright 2026
 *
 * Small pure helpers for OCR scheduling.  Kept free of GTK and the database so
 * they can be unit-tested with the other pure-logic suites.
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

namespace Analysis {

public class OcrNaming {
    /**
     * Heuristic for "this looks like a screenshot", used only to order automatic
     * OCR work when the user enables the screenshot-first preference.  It never
     * skips a photo and never changes stored metadata.
     */
    public static bool is_screenshot(string? title, string? filename) {
        if (looks_like_screenshot(title))
            return true;
        
        return looks_like_screenshot(filename);
    }
    
    private static bool looks_like_screenshot(string? value) {
        if (value == null)
            return false;
        
        string text = value.down();
        if (text.contains("screenshot") || text.contains("screen shot")
            || text.contains("screen-shot") || text.contains("screen_capture")
            || text.contains("screen capture") || text.contains("screencap"))
            return true;
        
        return false;
    }
}

}
