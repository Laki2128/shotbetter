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

namespace ContentSearch {

public class CategoryTile : Gtk.EventBox {
    public signal void activated(CategoryMatch match);
    public signal void hide_requested(CategoryMatch match);
    
    private CategoryMatch match;
    private bool hidden;
    private Gtk.Label name_label;
    private Gtk.Label count_label;
    private RoundedCover cover;
    
    public CategoryTile(CategoryMatch match, bool hidden) {
        this.match = match;
        this.hidden = hidden;
        
        set_size_request(150, -1);
        set_visible_window(false);
        set_tooltip_text(match.label.display_name());
        add_events(Gdk.EventMask.BUTTON_PRESS_MASK);
        button_press_event.connect(on_button_press);
        
        Gtk.VBox box = new Gtk.VBox(false, 4);
        cover = new RoundedCover(132, 6.0);
        cover.set_photo(match.cover_photo_id);
        cover.add_events(Gdk.EventMask.BUTTON_PRESS_MASK);
        cover.button_press_event.connect(on_button_press);
        // Keep the cover square instead of stretching it across the tile cell.
        Gtk.Alignment cover_alignment = new Gtk.Alignment(0.5f, 0.5f, 0.0f, 0.0f);
        cover_alignment.add(cover);
        box.pack_start(cover_alignment, false, false, 0);
        
        name_label = new Gtk.Label(null);
        name_label.set_markup("<b>%s</b>".printf(guarded_markup_escape_text(
            match.label.display_name())));
        name_label.set_alignment(0.5f, 0.5f);
        name_label.set_ellipsize(Pango.EllipsizeMode.END);
        name_label.set_max_width_chars(18);
        box.pack_start(name_label, false, false, 0);
        
        count_label = new Gtk.Label(ngettext("%d photo", "%d photos", match.count()).printf(
            match.count()));
        count_label.set_alignment(0.5f, 0.5f);
        box.pack_start(count_label, false, false, 0);
        
        add(box);
        box.show_all();
        
        if (hidden) {
            Gdk.Color color = Config.get_instance().get_unselected_color();
            name_label.modify_fg(Gtk.StateType.NORMAL, color);
            count_label.modify_fg(Gtk.StateType.NORMAL, color);
            cover.set_sensitive(false);
        } else {
            count_label.modify_fg(Gtk.StateType.NORMAL,
                Config.get_instance().get_unselected_color());
        }
    }
    
    private bool on_button_press(Gdk.EventButton event) {
        if (event.button == 3) {
            Gtk.Menu menu = new Gtk.Menu();
            Gtk.MenuItem item = new Gtk.MenuItem.with_label(
                hidden ? _("Show Category") : _("Hide Category"));
            item.activate.connect(() => hide_requested(match));
            menu.append(item);
            menu.show_all();
            menu.popup(null, null, null, event.button, event.time);
            
            return true;
        }
        
        if (event.button == 1 && event.type == Gdk.EventType.2BUTTON_PRESS) {
            activated(match);
            
            return true;
        }
        
        return false;
    }
}

}
