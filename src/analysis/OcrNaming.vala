/* Copyright 2026
 *
 * Small pure helpers for OCR scheduling.  Kept free of GTK and the database so
 * they can be unit-tested with the other pure-logic suites.
 *
 * This software is licensed under the GNU Lesser General Public License
 * (version 2.1 or later).  See the COPYING file in this distribution.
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
