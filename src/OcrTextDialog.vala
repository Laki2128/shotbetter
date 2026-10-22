/* Copyright 2026
 *
 * This software is licensed under the GNU Lesser General Public License
 * (version 2.1 or later).  See the COPYING file in this distribution.
 */

/**
 * Read-only viewer for the text recognized in one photo.
 */
public class OcrTextDialog : Gtk.Dialog {
    private const int DEFAULT_WIDTH = 560;
    private const int DEFAULT_HEIGHT = 380;
    
    private string text;
    
    public OcrTextDialog(Gtk.Window? parent, string photo_name, string? ocr_text) {
        set_title(_("Recognized Text"));
        set_transient_for(parent);
        set_modal(true);
        set_default_size(DEFAULT_WIDTH, DEFAULT_HEIGHT);
        set_has_separator(false);
        add_button(Gtk.Stock.CLOSE, Gtk.ResponseType.CLOSE);
        
        text = !is_string_empty(ocr_text) ? ocr_text : "";
        
        Gtk.VBox content = new Gtk.VBox(false, 6);
        content.set_border_width(8);
        
        Gtk.Label heading = new Gtk.Label("");
        heading.set_markup("<b>%s</b>".printf(guarded_markup_escape_text(photo_name)));
        heading.set_ellipsize(Pango.EllipsizeMode.MIDDLE);
        heading.set_alignment(0, 0.5f);
        content.pack_start(heading, false, false, 0);
        
        Gtk.ScrolledWindow scrolled = new Gtk.ScrolledWindow(null, null);
        scrolled.set_policy(Gtk.PolicyType.AUTOMATIC, Gtk.PolicyType.AUTOMATIC);
        scrolled.set_shadow_type(Gtk.ShadowType.IN);
        
        Gtk.TextView view = new Gtk.TextView();
        view.set_editable(false);
        view.set_cursor_visible(false);
        view.set_wrap_mode(Gtk.WrapMode.WORD_CHAR);
        view.set_left_margin(8);
        view.set_right_margin(8);
        
        if (text == "") {
            view.buffer.set_text(_("No text has been recognized in this photo.\n\n"
                + "Use Photos > Recognize Text in the library view, or import the photo "
                + "again with OCR enabled."));
        } else {
            view.buffer.set_text(text);
        }
        
        scrolled.add(view);
        content.pack_start(scrolled, true, true, 0);
        
        if (text != "") {
            Gtk.HButtonBox buttons = new Gtk.HButtonBox();
            buttons.set_layout(Gtk.ButtonBoxStyle.START);
            
            Gtk.Button copy_button = new Gtk.Button.from_stock(Gtk.Stock.COPY);
            copy_button.clicked.connect(on_copy);
            buttons.add(copy_button);
            
            content.pack_start(buttons, false, false, 0);
        }
        
        vbox.pack_start(content, true, true, 0);
        content.show_all();
    }
    
    private void on_copy() {
        Gtk.Clipboard.get(Gdk.SELECTION_CLIPBOARD).set_text(text, -1);
    }
    
    public static void show_for_photo(Photo photo) {
        OcrTextDialog dialog = new OcrTextDialog(AppWindow.get_instance(),
            photo.get_basename(), photo.get_ocr_text());
        dialog.run();
        dialog.destroy();
    }
}
