/* Copyright 2026
 *
 * This software is licensed under the GNU Lesser General Public License
 * (version 2.1 or later).  See the COPYING file in this distribution.
 */

// GTK2 widgets for structured search tokens, the native search menu and the
// recent-search history.  Native Gtk.Menu/Gtk.MenuItem handles placement,
// grabs and keyboard navigation; the custom drawing is limited to the gray
// capsule child inside a menu item and the removable chips in the field.

public enum SearchChipIcon {
    NONE,
    CAMERA,
    CALENDAR,
    CLOCK
}

public enum QueryTokenKind {
    CAMERA,
    DATE
}

public class SearchTokenDisplay : Object {
    public QueryTokenKind kind;
    public string key;
    public string label;
    public SearchChipIcon icon;

    public SearchTokenDisplay(QueryTokenKind kind, string key, string label,
        SearchChipIcon icon) {
        this.kind = kind;
        this.key = key;
        this.label = label;
        this.icon = icon;
    }
}

// Shared drawing helpers for the capsules and their small monochrome icons.
public class SearchChipDraw {
    public const string CAPSULE_FILL = "#55565b";
    public const string CAPSULE_HOVER = "#67686e";
    public const string CAPSULE_BORDER = "#6d6e74";
    public const string CAPSULE_BORDER_HOVER = "#85868c";
    public const string CAPSULE_TEXT = "#f2f2f4";
    public const string CAPSULE_MUTED = "#c0c1c6";
    public const string CAPSULE_ICON = "#dedee2";

    public static void rounded_rect(Cairo.Context cr, double x, double y,
        double width, double height, double radius) {
        if (width <= 0 || height <= 0)
            return;

        double r = radius;
        if (r > width / 2.0)
            r = width / 2.0;
        if (r > height / 2.0)
            r = height / 2.0;

        cr.new_sub_path();
        cr.arc(x + width - r, y + r, r, -Math.PI / 2.0, 0);
        cr.arc(x + width - r, y + height - r, r, 0, Math.PI / 2.0);
        cr.arc(x + r, y + height - r, r, Math.PI / 2.0, Math.PI);
        cr.arc(x + r, y + r, r, Math.PI, 3.0 * Math.PI / 2.0);
        cr.close_path();
    }

    public static void set_hex(Cairo.Context cr, string hex, double alpha = 1.0) {
        uint red = 0, green = 0, blue = 0;
        if (hex.length >= 7) {
            red = uint.parse(hex.substring(1, 2), 16);
            green = uint.parse(hex.substring(3, 2), 16);
            blue = uint.parse(hex.substring(5, 2), 16);
        }

        cr.set_source_rgba(red / 255.0, green / 255.0, blue / 255.0, alpha);
    }

    public static void set_gdk_color(Cairo.Context cr, Gdk.Color color) {
        cr.set_source_rgb(color.red / 65535.0, color.green / 65535.0,
            color.blue / 65535.0);
    }

    public static Pango.Layout make_layout(Gtk.Widget widget, string text,
        int max_width = 0, bool ellipsize = false) {
        Pango.Layout layout = widget.create_pango_layout(text);
        if (ellipsize && max_width > 0) {
            layout.set_width(max_width * Pango.SCALE);
            layout.set_ellipsize(Pango.EllipsizeMode.END);
        }

        return layout;
    }

    public static int text_width(Gtk.Widget widget, string text) {
        Pango.Layout layout = make_layout(widget, text);
        int width, height;
        layout.get_pixel_size(out width, out height);
        return width;
    }

    public static void draw_icon(Cairo.Context cr, SearchChipIcon icon,
        double x, double y, double size, string color = CAPSULE_ICON) {
        if (icon == SearchChipIcon.NONE)
            return;

        set_hex(cr, color);
        cr.set_line_width(1.3);
        cr.set_line_cap(Cairo.LineCap.ROUND);
        cr.set_line_join(Cairo.LineJoin.ROUND);

        double cx = x + size / 2.0;
        double cy = y + size / 2.0;

        switch (icon) {
            case SearchChipIcon.CAMERA:
                rounded_rect(cr, x + 0.5, y + size * 0.23, size - 1.0, size * 0.62,
                    size * 0.12);
                cr.stroke();
                cr.move_to(x + size * 0.28, y + size * 0.23);
                cr.line_to(x + size * 0.38, y + size * 0.08);
                cr.line_to(x + size * 0.62, y + size * 0.08);
                cr.line_to(x + size * 0.72, y + size * 0.23);
                cr.stroke();
                cr.arc(cx, y + size * 0.55, size * 0.17, 0, 2.0 * Math.PI);
                cr.stroke();
                break;

            case SearchChipIcon.CALENDAR:
                rounded_rect(cr, x + 0.5, y + size * 0.15, size - 1.0, size * 0.75,
                    size * 0.12);
                cr.stroke();
                cr.move_to(x + 0.5, y + size * 0.38);
                cr.line_to(x + size - 0.5, y + size * 0.38);
                cr.stroke();
                cr.move_to(x + size * 0.3, y + size * 0.03);
                cr.line_to(x + size * 0.3, y + size * 0.23);
                cr.stroke();
                cr.move_to(x + size * 0.7, y + size * 0.03);
                cr.line_to(x + size * 0.7, y + size * 0.23);
                cr.stroke();
                cr.arc(x + size * 0.3, y + size * 0.56, 0.85, 0, 2.0 * Math.PI);
                cr.fill();
                cr.arc(x + size * 0.5, y + size * 0.56, 0.85, 0, 2.0 * Math.PI);
                cr.fill();
                cr.arc(x + size * 0.7, y + size * 0.56, 0.85, 0, 2.0 * Math.PI);
                cr.fill();
                cr.arc(x + size * 0.5, y + size * 0.75, 0.85, 0, 2.0 * Math.PI);
                cr.fill();
                break;

            case SearchChipIcon.CLOCK:
                cr.arc(cx, cy, size * 0.46, 0, 2.0 * Math.PI);
                cr.stroke();
                cr.move_to(cx, y + size * 0.25);
                cr.line_to(cx, cy);
                cr.line_to(x + size * 0.7, y + size * 0.64);
                cr.stroke();
                break;

            case SearchChipIcon.NONE:
                break;
        }
    }

    public static void draw_close(Cairo.Context cr, double cx, double cy,
        double size, string color = CAPSULE_MUTED) {
        set_hex(cr, color);
        cr.set_line_width(1.35);
        cr.set_line_cap(Cairo.LineCap.ROUND);
        cr.move_to(cx - size / 2.0, cy - size / 2.0);
        cr.line_to(cx + size / 2.0, cy + size / 2.0);
        cr.move_to(cx + size / 2.0, cy - size / 2.0);
        cr.line_to(cx - size / 2.0, cy + size / 2.0);
        cr.stroke();
    }
}

// The gray capsule child of a native Gtk.MenuItem.  It is intentionally not a
// button: the parent menu item receives activation and keyboard focus.
public class SearchMenuChip : Gtk.DrawingArea {
    private const int HEIGHT = 34;
    private const int PAD_LEFT = 11;
    private const int PAD_RIGHT = 12;
    private const int ICON_SIZE = 14;
    private const int ICON_GAP = 6;
    private const int COUNT_GAP = 12;

    private string label_text;
    private string count_text;
    private SearchChipIcon icon;
    private int label_width;
    private bool hovered = false;

    public SearchMenuChip(string label_text, SearchChipIcon icon,
        string? count_text = null, int max_label_width = 0) {
        this.label_text = label_text;
        this.icon = icon;
        this.count_text = count_text ?? "";

        int natural = SearchChipDraw.text_width(this, label_text);
        label_width = natural;
        if (max_label_width > 0 && natural > max_label_width)
            label_width = max_label_width;

        int width = PAD_LEFT + label_width + PAD_RIGHT;
        if (icon != SearchChipIcon.NONE)
            width += ICON_SIZE + ICON_GAP;
        if (this.count_text != "")
            width += COUNT_GAP + SearchChipDraw.text_width(this, this.count_text);

        set_size_request(width, HEIGHT);
    }

    public void set_hovered(bool hovered) {
        if (this.hovered == hovered)
            return;

        this.hovered = hovered;
        queue_draw();
    }

    public override bool expose_event(Gdk.EventExpose event) {
        Gdk.Window? window = get_window();
        if (window == null)
            return false;

        Cairo.Context cr = Gdk.cairo_create(window);
        Gtk.Allocation allocation;
        get_allocation(out allocation);
        int width = allocation.width;
        int height = allocation.height;

        SearchChipDraw.rounded_rect(cr, 1.0, 1.0, width - 2.0, height - 2.0,
            (height - 2.0) / 2.0);
        SearchChipDraw.set_hex(cr, hovered ? SearchChipDraw.CAPSULE_HOVER
            : SearchChipDraw.CAPSULE_FILL);
        cr.fill_preserve();
        SearchChipDraw.set_hex(cr, hovered ? SearchChipDraw.CAPSULE_BORDER_HOVER
            : SearchChipDraw.CAPSULE_BORDER);
        cr.set_line_width(1.0);
        cr.stroke();

        int x = PAD_LEFT;
        if (icon != SearchChipIcon.NONE) {
            SearchChipDraw.draw_icon(cr, icon, x, (height - ICON_SIZE) / 2.0,
                ICON_SIZE);
            x += ICON_SIZE + ICON_GAP;
        }

        Pango.Layout label = SearchChipDraw.make_layout(this, label_text,
            label_width, label_width < SearchChipDraw.text_width(this, label_text));
        int text_w, text_h;
        label.get_pixel_size(out text_w, out text_h);
        SearchChipDraw.set_hex(cr, SearchChipDraw.CAPSULE_TEXT);
        cr.move_to(x, (height - text_h) / 2.0);
        Pango.cairo_show_layout(cr, label);

        if (count_text != "") {
            int count_w = SearchChipDraw.text_width(this, count_text);
            Pango.Layout count = SearchChipDraw.make_layout(this, count_text);
            count.get_pixel_size(out text_w, out text_h);
            SearchChipDraw.set_hex(cr, SearchChipDraw.CAPSULE_MUTED);
            cr.move_to(width - PAD_RIGHT - count_w, (height - text_h) / 2.0);
            Pango.cairo_show_layout(cr, count);
        }

        return false;
    }
}

// Builds a Gtk.MenuItem whose visible child is a gray capsule.  Returning a
// native item preserves GTK's submenu arrows, keyboard focus and activation.
public static Gtk.MenuItem create_search_chip_menu_item(string label,
    SearchChipIcon icon, string? count = null, int max_label_width = 0,
    string? tooltip = null) {
    Gtk.MenuItem item = new Gtk.MenuItem();
    SearchMenuChip chip = new SearchMenuChip(label, icon, count, max_label_width);
    Gtk.Alignment alignment = new Gtk.Alignment(0.0f, 0.5f, 0.0f, 0.0f);
    alignment.set_padding(2, 2, 6, 6);
    alignment.add(chip);
    item.add(alignment);
    item.select.connect(() => chip.set_hovered(true));
    item.deselect.connect(() => chip.set_hovered(false));

    string tip = tooltip ?? label;
    if (count != null && count != "")
        tip = "%s (%s)".printf(label, count);
    item.set_tooltip_text(tip);

    return item;
}

// A removable gray token inside the search field.  The token's window paints
// the field background in its corners so the capsule appears rounded.
public class SearchFieldToken : Gtk.EventBox {
    public signal void remove_requested();

    private string label_text;
    private SearchChipIcon icon;
    private bool closable;
    private Gdk.Color field_color;
    private int chip_width;
    private int chip_height = 24;

    public SearchFieldToken(string label_text, SearchChipIcon icon, bool closable,
        Gdk.Color field_color) {
        this.label_text = label_text;
        this.icon = icon;
        this.closable = closable;
        this.field_color = field_color;

        int natural = SearchChipDraw.text_width(this, label_text);
        int label_width = int.min(natural, 118);
        chip_width = 8 + label_width + 8;
        if (icon != SearchChipIcon.NONE)
            chip_width += 13 + 5;
        if (closable)
            chip_width += 5 + 10;

        set_size_request(chip_width, chip_height);
        set_visible_window(true);
        set_app_paintable(true);
        add_events(Gdk.EventMask.BUTTON_PRESS_MASK);
        button_press_event.connect(on_button_press);
        set_tooltip_text(label_text);
    }

    public void set_field_color(Gdk.Color field_color) {
        this.field_color = field_color;
        queue_draw();
    }

    public override bool expose_event(Gdk.EventExpose event) {
        Gdk.Window? window = get_window();
        if (window == null)
            return false;

        Cairo.Context cr = Gdk.cairo_create(window);
        Gtk.Allocation allocation;
        get_allocation(out allocation);
        int width = allocation.width;
        int height = allocation.height;

        SearchChipDraw.set_gdk_color(cr, field_color);
        cr.paint();

        SearchChipDraw.rounded_rect(cr, 0.5, 0.5, width - 1.0, height - 1.0, 8.0);
        SearchChipDraw.set_hex(cr, SearchChipDraw.CAPSULE_FILL);
        cr.fill_preserve();
        SearchChipDraw.set_hex(cr, SearchChipDraw.CAPSULE_BORDER);
        cr.set_line_width(1.0);
        cr.stroke();

        int x = 8;
        if (icon != SearchChipIcon.NONE) {
            SearchChipDraw.draw_icon(cr, icon, x, (height - 13) / 2.0, 13);
            x += 13 + 5;
        }

        int label_width = int.min(SearchChipDraw.text_width(this, label_text), 118);
        bool clipped = SearchChipDraw.text_width(this, label_text) > label_width;
        Pango.Layout label = SearchChipDraw.make_layout(this, label_text, label_width, clipped);
        int text_w, text_h;
        label.get_pixel_size(out text_w, out text_h);
        SearchChipDraw.set_hex(cr, SearchChipDraw.CAPSULE_TEXT);
        cr.move_to(x, (height - text_h) / 2.0);
        Pango.cairo_show_layout(cr, label);

        if (closable)
            SearchChipDraw.draw_close(cr, width - 13, height / 2.0, 5.0);

        return false;
    }

    private bool on_button_press(Gdk.EventButton event) {
        if (!closable || event.type != Gdk.EventType.BUTTON_PRESS || event.button != 1)
            return false;

        Gtk.Allocation allocation;
        get_allocation(out allocation);
        if (event.x >= allocation.width - 23) {
            remove_requested();
            return true;
        }

        return false;
    }
}

// Paints the rounded search field behind the token strip and entry.
public class SearchFieldFrame : Gtk.EventBox {
    private Gdk.Color outer_color;
    private Gdk.Color fill_color;
    private Gdk.Color border_color;

    public SearchFieldFrame() {
        set_visible_window(true);
        set_app_paintable(true);
        expose_event.connect(on_expose);
    }

    public void set_colors(Gdk.Color outer_color, Gdk.Color fill_color,
        Gdk.Color border_color) {
        this.outer_color = outer_color;
        this.fill_color = fill_color;
        this.border_color = border_color;
        queue_draw();
    }

    private bool on_expose(Gdk.EventExpose event) {
        Gdk.Window? window = get_window();
        if (window == null)
            return false;

        Cairo.Context cr = Gdk.cairo_create(window);
        Gtk.Allocation allocation;
        get_allocation(out allocation);
        int width = allocation.width;
        int height = allocation.height;

        SearchChipDraw.set_gdk_color(cr, outer_color);
        cr.paint();

        SearchChipDraw.rounded_rect(cr, 0.5, 0.5, width - 1.0, height - 1.0, 7.0);
        SearchChipDraw.set_gdk_color(cr, fill_color);
        cr.fill_preserve();
        SearchChipDraw.set_gdk_color(cr, border_color);
        cr.set_line_width(1.2);
        cr.stroke();

        return false;
    }
}

private class SearchMenuGlyph : Gtk.DrawingArea {
    private Gdk.Color color;

    public SearchMenuGlyph(Gdk.Color color) {
        this.color = color;
        set_size_request(18, 16);
        expose_event.connect(on_expose);
    }

    public void set_color(Gdk.Color color) {
        this.color = color;
        queue_draw();
    }

    private bool on_expose(Gdk.EventExpose event) {
        Gdk.Window? window = get_window();
        if (window == null)
            return false;

        Cairo.Context cr = Gdk.cairo_create(window);
        double red = color.red / 65535.0;
        double green = color.green / 65535.0;
        double blue = color.blue / 65535.0;
        cr.set_source_rgb(red, green, blue);
        cr.set_line_width(1.3);
        cr.set_line_cap(Cairo.LineCap.ROUND);

        // Clock.
        cr.arc(6.5, 8.0, 5.2, 0, 2.0 * Math.PI);
        cr.stroke();
        cr.move_to(6.5, 4.8);
        cr.line_to(6.5, 8.1);
        cr.line_to(9.2, 9.6);
        cr.stroke();

        // Drop-down chevron.
        cr.move_to(12.0, 7.0);
        cr.line_to(15.0, 10.0);
        cr.line_to(18.0, 7.0);
        cr.stroke();

        return false;
    }
}

// Composite search field: tokens + frameless entry + menu button.  GTK2 has
// no token entry, and native Gtk.Menu cannot coexist with typing because it
// owns the keyboard grab, hence the explicit menu button.
public class SearchQueryBox : Gtk.ToolItem {
    public signal void focused();
    public signal void activated();
    public signal void clear_requested(bool include_tokens);
    public signal void menu_requested();
    public signal void token_remove_requested(QueryTokenKind kind, string key);

    private const int MAX_VISIBLE_TOKENS = 2;

    private TextActionEntry entry;
    private SearchFieldFrame frame;
    private Gtk.HBox token_box;
    private Gtk.Button menu_button;
    private SearchMenuGlyph menu_glyph;
    private Gee.ArrayList<SearchTokenDisplay> tokens = new Gee.ArrayList<SearchTokenDisplay>();
    private Gee.ArrayList<SearchFieldToken> token_widgets = new Gee.ArrayList<SearchFieldToken>();
    private bool options_visible = true;

    private Gdk.Color outer_color;
    private Gdk.Color field_color;
    private Gdk.Color border_color;
    private Gdk.Color text_color;
    private Gdk.Color icon_color;

    public SearchQueryBox(TextAction action) {
        entry = new TextActionEntry(action);
        entry.set_has_frame(false);
        entry.width_chars = 8;
        entry.secondary_icon_stock = Resources.SEARCHBOX_CLEAR;
        entry.secondary_icon_activatable = true;
        entry.secondary_icon_tooltip_text = _("Clear search");
        entry.icon_release.connect(on_entry_icon_release);
        entry.key_press_event.connect(on_entry_key_press);
        entry.activate.connect(() => activated());
        entry.focus_in_event.connect(on_entry_focus_in);

        token_box = new Gtk.HBox(false, 4);

        menu_button = new Gtk.Button();
        menu_button.set_relief(Gtk.ReliefStyle.NONE);
        menu_button.set_focus_on_click(false);
        menu_button.set_can_focus(true);
        menu_button.set_size_request(32, 28);
        menu_button.set_tooltip_text(_("Recent searches, camera and date search"));
        menu_glyph = new SearchMenuGlyph(parse_color("#dedee2"));
        menu_button.add(menu_glyph);
        menu_button.clicked.connect(() => menu_requested());

        Gtk.HBox content = new Gtk.HBox(false, 3);
        content.pack_start(token_box, false, false, 0);
        content.pack_start(entry, true, true, 0);
        content.pack_start(menu_button, false, false, 0);

        Gtk.Alignment alignment = new Gtk.Alignment(0.0f, 0.5f, 1.0f, 1.0f);
        alignment.set_padding(3, 3, 6, 2);
        alignment.add(content);

        frame = new SearchFieldFrame();
        frame.set_size_request(420, 34);
        frame.add(alignment);

        Gtk.Alignment outer = new Gtk.Alignment(0.0f, 0.5f, 1.0f, 1.0f);
        outer.left_padding = 10;
        outer.right_padding = 10;
        outer.add(frame);
        add(outer);

        set_palette(Config.get_instance().get_bg_color());
    }

    private static Gdk.Color parse_color(string spec) {
        Gdk.Color color;
        if (!Gdk.Color.parse(spec, out color))
            Gdk.Color.parse("#444444", out color);

        return color;
    }

    public void get_focus() {
        entry.grab_focus();
    }

    // The frame has its own GdkWindow, so it is a reliable screen coordinate
    // anchor for the native menu popup.
    public Gtk.Widget get_anchor_widget() {
        return frame;
    }

    public void set_search_tooltip(string? text) {
        entry.set_tooltip_text(text);
    }

    // Kept for SearchFilterToolbar's colour notification.  The composite field
    // derives its own readable palette from the toolbar background.
    public void set_bg_color(Gtk.StateType state, Gdk.Color? color) {
        if (color != null)
            set_palette(color);
    }

    private void set_palette(Gdk.Color toolbar_bg) {
        outer_color = toolbar_bg;
        double brightness = (toolbar_bg.red + toolbar_bg.green + toolbar_bg.blue)
            / (3.0 * 65535.0);

        if (brightness < 0.55) {
            field_color = parse_color("#2c2d30");
            border_color = parse_color("#64656a");
            text_color = parse_color("#f0f0f2");
            icon_color = parse_color("#dedee2");
            menu_button.modify_bg(Gtk.StateType.NORMAL, parse_color("#4d4e52"));
            menu_button.modify_bg(Gtk.StateType.PRELIGHT, parse_color("#5d5e63"));
            menu_button.modify_bg(Gtk.StateType.ACTIVE, parse_color("#26272a"));
        } else {
            field_color = parse_color("#ffffff");
            border_color = parse_color("#9a9b9f");
            text_color = parse_color("#1c1c1e");
            icon_color = parse_color("#3a3b3f");
            menu_button.modify_bg(Gtk.StateType.NORMAL, parse_color("#ececee"));
            menu_button.modify_bg(Gtk.StateType.PRELIGHT, parse_color("#dcdcdf"));
            menu_button.modify_bg(Gtk.StateType.ACTIVE, parse_color("#c8c8cc"));
        }

        frame.set_colors(outer_color, field_color, border_color);
        menu_glyph.set_color(icon_color);

        entry.modify_base(Gtk.StateType.NORMAL, field_color);
        entry.modify_base(Gtk.StateType.PRELIGHT, field_color);
        entry.modify_base(Gtk.StateType.ACTIVE, field_color);
        entry.modify_base(Gtk.StateType.INSENSITIVE, field_color);
        entry.modify_text(Gtk.StateType.NORMAL, text_color);
        entry.modify_text(Gtk.StateType.PRELIGHT, text_color);
        entry.modify_text(Gtk.StateType.ACTIVE, text_color);
        entry.modify_text(Gtk.StateType.INSENSITIVE, text_color);

        foreach (SearchFieldToken token in token_widgets)
            token.set_field_color(field_color);
    }

    public void set_options_visible(bool visible) {
        if (options_visible == visible)
            return;

        options_visible = visible;
        menu_button.visible = visible;
        frame.set_size_request(visible ? 420 : 250, 34);
        if (!visible)
            token_box.hide();
        else
            token_box.show();
        rebuild_tokens();
    }

    public void set_tokens(Gee.List<SearchTokenDisplay> new_tokens) {
        tokens.clear();
        foreach (SearchTokenDisplay token in new_tokens)
            tokens.add(token);

        rebuild_tokens();
    }

    private void rebuild_tokens() {
        foreach (SearchFieldToken token in token_widgets) {
            token_box.remove(token);
            token.destroy();
        }
        token_widgets.clear();

        if (!options_visible || tokens.size == 0) {
            token_box.hide();
            return;
        }

        token_box.show();
        int visible = int.min(tokens.size, MAX_VISIBLE_TOKENS);
        for (int i = 0; i < visible; i++) {
            SearchTokenDisplay display = tokens[i];
            SearchFieldToken token = new SearchFieldToken(display.label, display.icon,
                true, field_color);
            token.set_tooltip_text(display.label);
            SearchTokenDisplay captured = display;
            token.remove_requested.connect(() => {
                token_remove_requested(captured.kind, captured.key);
            });
            token_widgets.add(token);
            token_box.pack_start(token, false, false, 0);
            token.show_all();
        }

        if (tokens.size > visible) {
            int hidden_count = tokens.size - visible;
            string[] hidden_labels = new string[0];
            for (int i = visible; i < tokens.size; i++)
                hidden_labels += tokens[i].label;

            SearchFieldToken more = new SearchFieldToken("+%d".printf(hidden_count),
                SearchChipIcon.NONE, false, field_color);
            more.set_tooltip_text(_("Also filtering by: %s").printf(
                string.joinv(", ", hidden_labels)));
            token_widgets.add(more);
            token_box.pack_start(more, false, false, 0);
            more.show_all();
        }
    }

    private void on_entry_icon_release(Gtk.EntryIconPosition position, Gdk.Event event) {
        if (position == Gtk.EntryIconPosition.SECONDARY)
            clear_requested(options_visible);
    }

    private bool on_entry_focus_in(Gdk.EventFocus event) {
        focused();
        return false;
    }

    private bool on_entry_key_press(Gdk.EventKey event) {
        uint key = event.keyval;
        string name = Gdk.keyval_name(key) ?? "";

        bool has_tokens = options_visible && tokens.size > 0;
        if (name == "Escape") {
            if (entry.get_text().length > 0 || has_tokens) {
                clear_requested(options_visible);
                return true;
            }
            return false;
        }

        if (name == "BackSpace" && entry.get_text().length == 0 && has_tokens) {
            SearchTokenDisplay last = tokens[tokens.size - 1];
            token_remove_requested(last.kind, last.key);
            return true;
        }

        if (name == "Down" && options_visible) {
            menu_requested();
            return true;
        }

        return false;
    }
}

// Native GTK2 date chooser for an exact day or an inclusive range.  Calendar
// months are zero-based in GTK and one-based in SearchDate.
public class SearchDateDialog : Object {
    public static SearchDate? run_dialog(Gtk.Window? parent) {
        Gtk.Dialog dialog = new Gtk.Dialog.with_buttons(_("Choose Date"), parent,
            Gtk.DialogFlags.MODAL | Gtk.DialogFlags.DESTROY_WITH_PARENT,
            _("_Cancel"), Gtk.ResponseType.CANCEL,
            _("_Add Date"), Gtk.ResponseType.OK, null);
        dialog.set_default_response(Gtk.ResponseType.OK);
        dialog.set_default_size(430, 360);

        GLib.DateTime today = new GLib.DateTime.now_local();
        Gtk.Notebook notebook = new Gtk.Notebook();
        notebook.set_border_width(10);

        // Single day page.
        Gtk.VBox single_box = new Gtk.VBox(false, 8);
        Gtk.Label single_hint = new Gtk.Label(_("Photos taken on this day:"));
        single_hint.set_alignment(0.0f, 0.5f);
        Gtk.Calendar single_calendar = new Gtk.Calendar();
        select_calendar_date(single_calendar, today.get_year(), today.get_month(),
            today.get_day_of_month());
        single_box.pack_start(single_hint, false, false, 0);
        single_box.pack_start(single_calendar, true, true, 0);
        notebook.append_page(single_box, new Gtk.Label(_("Single day")));

        // Date range page.
        Gtk.HBox range_box = new Gtk.HBox(true, 12);
        Gtk.VBox from_box = new Gtk.VBox(false, 6);
        Gtk.Label from_label = new Gtk.Label(_("From"));
        from_label.set_alignment(0.0f, 0.5f);
        Gtk.Calendar from_calendar = new Gtk.Calendar();
        GLib.DateTime default_start = today.add_days(-6);
        select_calendar_date(from_calendar, default_start.get_year(),
            default_start.get_month(), default_start.get_day_of_month());
        from_box.pack_start(from_label, false, false, 0);
        from_box.pack_start(from_calendar, true, true, 0);

        Gtk.VBox to_box = new Gtk.VBox(false, 6);
        Gtk.Label to_label = new Gtk.Label(_("To"));
        to_label.set_alignment(0.0f, 0.5f);
        Gtk.Calendar to_calendar = new Gtk.Calendar();
        select_calendar_date(to_calendar, today.get_year(), today.get_month(),
            today.get_day_of_month());
        to_box.pack_start(to_label, false, false, 0);
        to_box.pack_start(to_calendar, true, true, 0);

        range_box.pack_start(from_box, true, true, 0);
        range_box.pack_start(to_box, true, true, 0);
        notebook.append_page(range_box, new Gtk.Label(_("Date range")));

        Gtk.Label hint = new Gtk.Label(_("Calendar days are inclusive and use the stored exposure date."));
        hint.set_alignment(0.0f, 0.5f);
        hint.set_line_wrap(true);

        Gtk.VBox content = new Gtk.VBox(false, 8);
        content.pack_start(notebook, true, true, 0);
        content.pack_start(hint, false, false, 0);
        dialog.vbox.pack_start(content, true, true, 0);
        dialog.vbox.set_spacing(6);
        dialog.show_all();

        SearchDate? result = null;
        int response = dialog.run();
        if (response == Gtk.ResponseType.OK) {
            if (notebook.get_current_page() == 0) {
                int year, month, day;
                get_calendar_date(single_calendar, out year, out month, out day);
                result = SearchDate.day_date(year, month, day);
            } else {
                int sy, sm, sd;
                int ey, em, ed;
                get_calendar_date(from_calendar, out sy, out sm, out sd);
                get_calendar_date(to_calendar, out ey, out em, out ed);
                result = SearchDate.range_date(sy, sm, sd, ey, em, ed);
            }
        }

        dialog.destroy();
        return result;
    }

    private static void select_calendar_date(Gtk.Calendar calendar, int year,
        int month, int day) {
        calendar.select_month((uint) (month - 1), (uint) year);
        calendar.select_day((uint) day);
    }

    private static void get_calendar_date(Gtk.Calendar calendar, out int year,
        out int month, out int day) {
        uint gtk_year, gtk_month, gtk_day;
        calendar.get_date(out gtk_year, out gtk_month, out gtk_day);
        year = (int) gtk_year;
        month = (int) gtk_month + 1;
        day = (int) gtk_day;
    }
}

// Per-library recent searches.  Kept outside photo.db and backups; the file
// is small, local-only convenience data that can be cleared from the menu.
public class RecentSearchStore : Object {
    private const string FILENAME = "recent_searches.json";

    private static RecentSearchStore? instance = null;
    private SearchHistory history = new SearchHistory();
    private string filename;

    public signal void changed();

    private RecentSearchStore() {
        filename = AppDirs.get_data_dir().get_child(FILENAME).get_path();
        load();
    }

    public static RecentSearchStore get_instance() {
        if (instance == null)
            instance = new RecentSearchStore();

        return instance;
    }

    private void load() {
        if (!GLib.FileUtils.test(filename, GLib.FileTest.EXISTS))
            return;

        string data;
        try {
            if (!GLib.FileUtils.get_contents(filename, out data)) {
                warning("Unable to read recent searches from %s", filename);
                return;
            }
        } catch (Error err) {
            warning("Unable to read recent searches from %s: %s", filename, err.message);
            return;
        }

        history = SearchHistory.from_json(data);
    }

    private void save() {
        try {
            GLib.FileUtils.set_contents_full(filename, history.to_json(), -1,
                GLib.FileSetContentsFlags.CONSISTENT, 0600);
        } catch (Error err) {
            warning("Unable to save recent searches: %s", err.message);
        }
    }

    public Gee.ArrayList<SearchQuerySnapshot> get_entries() {
        return history.get_entries();
    }

    public void record(SearchQuerySnapshot snapshot) {
        if (snapshot.is_empty())
            return;

        history.record(snapshot);
        save();
        changed();
    }

    public void clear() {
        if (history.size() == 0)
            return;

        history.clear();
        save();
        changed();
    }
}
