/* SPDX-License-Identifier: GPL-3.0-or-later
 * Copyright 2026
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

namespace Library {

/**
 * Widget and clipboard helpers shared by the photo text panel and the Text in
 * Photos page.  Both show the same paragraph rows and export the same text.
 */
public class OcrTextUi : Object {
    public static void copy_to_clipboard(string text) {
        Gtk.Clipboard clipboard = Gtk.Clipboard.get(Gdk.SELECTION_CLIPBOARD);
        clipboard.set_text(text, -1);
        clipboard.store();
    }

    public static Gtk.HBox create_paragraph_row(string text) {
        Gtk.HBox row = new Gtk.HBox(false, 4);
        Gtk.Label label = new Gtk.Label(text);
        label.set_selectable(true);
        label.set_line_wrap(true);
        label.set_alignment(0, 0);
        label.set_justify(Gtk.Justification.LEFT);
        row.pack_start(label, true, true, 0);

        Gtk.Button copy = new Gtk.Button.with_mnemonic(_("Cop_y"));
        copy.clicked.connect(() => copy_to_clipboard(text));
        row.pack_start(copy, false, false, 0);

        return row;
    }

    /**
     * Runs the export save dialog for recognized text.  Returns true when a
     * file was written; status_message is empty when the dialog was cancelled.
     */
    public static bool export_text(Gtk.Window? parent, string text,
        string suggested_name, out string status_message) {
        status_message = "";

        Gtk.FileChooserDialog chooser = new Gtk.FileChooserDialog(
            _("Export Recognized Text"), parent, Gtk.FileChooserAction.SAVE,
            Gtk.Stock.CANCEL, Gtk.ResponseType.CANCEL,
            Gtk.Stock.SAVE, Gtk.ResponseType.ACCEPT);
        chooser.set_do_overwrite_confirmation(true);
        chooser.set_current_name(suggested_name);

        bool saved = false;
        if (chooser.run() == Gtk.ResponseType.ACCEPT) {
            try {
                FileUtils.set_contents_full(chooser.get_filename(), text, -1,
                    FileSetContentsFlags.CONSISTENT, 0644);
                status_message = _("Recognized text exported.");
                saved = true;
            } catch (Error err) {
                status_message = _("Unable to export text: %s").printf(err.message);
            }
        }

        chooser.destroy();

        return saved;
    }
}

}
