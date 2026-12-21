/* SPDX-License-Identifier: GPL-3.0-or-later
 *
 * Small GTK2 helpers for preserving a list selection and viewport while the
 * model behind it is refreshed.
 */

public class ViewportPreserver : Object {
    private Gtk.Adjustment? hadjustment = null;
    private Gtk.Adjustment? vadjustment = null;
    private double h_value = 0.0;
    private double v_value = 0.0;
    private bool has_h = false;
    private bool has_v = false;
    private uint generation = 0;

    public void capture(Gtk.Adjustment? h, Gtk.Adjustment? v) {
        generation++;
        hadjustment = h;
        vadjustment = v;
        has_h = false;
        has_v = false;

        Gtk.Adjustment? h_adj = hadjustment;
        if (h_adj != null) {
            h_value = h_adj.get_value();
            has_h = true;
        }

        Gtk.Adjustment? v_adj = vadjustment;
        if (v_adj != null) {
            v_value = v_adj.get_value();
            has_v = true;
        }
    }

    public void restore() {
        generation++;
        restore_values();
    }

    public void restore_deferred() {
        uint current = ++generation;
        Idle.add(() => {
            if (current != generation)
                return false;

            restore_values();
            return false;
        });
    }

    private void restore_values() {
        Gtk.Adjustment? h_adj = hadjustment;
        if (has_h && h_adj != null)
            ViewState.set_adjustment_value(h_adj, h_value);

        Gtk.Adjustment? v_adj = vadjustment;
        if (has_v && v_adj != null)
            ViewState.set_adjustment_value(v_adj, v_value);
    }
}

public class ViewState : Object {
    public static void set_adjustment_value(Gtk.Adjustment adjustment, double value) {
        double lower = adjustment.get_lower();
        double upper = adjustment.get_upper() - adjustment.get_page_size();
        if (upper < lower)
            upper = lower;

        adjustment.set_value(value.clamp(lower, upper));
    }

    public static string? value_to_key(GLib.Value value) {
        if (value.holds(typeof(string))) {
            unowned string? text = value.get_string();

            return text;
        }

        if (value.holds(typeof(int64)))
            return value.get_int64().to_string();

        if (value.holds(typeof(int)))
            return value.get_int().to_string();

        return null;
    }

    public static string? selected_key(Gtk.TreeView view, int key_column) {
        unowned Gtk.TreeModel model;
        Gtk.TreeIter iter;
        if (!view.get_selection().get_selected(out model, out iter))
            return null;

        GLib.Value value;
        model.get_value(iter, key_column, out value);

        return value_to_key(value);
    }

    public static Gtk.TreePath? find_path_by_key(Gtk.TreeModel? model, int key_column,
        string key) {
        if (model == null)
            return null;

        return find_path_recursive(model, null, key_column, key);
    }

    private static Gtk.TreePath? find_path_recursive(Gtk.TreeModel model,
        Gtk.TreeIter? parent, int key_column, string key) {
        Gtk.TreeIter iter;
        if (!model.iter_children(out iter, parent))
            return null;

        do {
            GLib.Value value;
            model.get_value(iter, key_column, out value);
            string? row_key = value_to_key(value);
            if (row_key == key)
                return model.get_path(iter);

            Gtk.TreePath? child = find_path_recursive(model, iter, key_column, key);
            if (child != null)
                return child;
        } while (model.iter_next(ref iter));

        return null;
    }

    public static bool select_key(Gtk.TreeView view, int key_column, string key) {
        Gtk.TreePath? path = find_path_by_key(view.get_model(), key_column, key);
        if (path == null)
            return false;

        view.get_selection().select_path(path);
        view.set_cursor(path, null, false);

        return true;
    }
}
