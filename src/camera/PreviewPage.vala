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

/**
 * A transient, read-only full-size preview of a single photo on a camera.
 * Closing it returns to the camera's ImportPage without importing anything.
 */
public class Camera.PreviewPage : SinglePhotoPage {
    private ImportPage return_page;
    private Gdk.Pixbuf? pending_pixbuf;
    private Gtk.HBox header;
    private Gtk.Label title_label;

    public PreviewPage(ImportPage return_page, string title, Gdk.Pixbuf pixbuf) {
        base (_("Camera Preview"), false);

        this.return_page = return_page;
        this.pending_pixbuf = pixbuf;

        set_page_name(title);
        build_header(title);

        Gtk.Toolbar toolbar = get_toolbar();
        toolbar.set_no_show_all(true);
        toolbar.visible = false;
    }

    ~PreviewPage() {
    }

    private void build_header(string title) {
        header = new Gtk.HBox(false, 10);
        header.set_border_width(12);

        title_label = new Gtk.Label(title);
        title_label.set_ellipsize(Pango.EllipsizeMode.END);
        title_label.set_alignment(0, 0.5f);
        header.pack_start(title_label, true, true, 0);

        Gtk.Button close = new Gtk.Button();
        close.set_image(new Gtk.Image.from_stock(Gtk.Stock.CLOSE, Gtk.IconSize.BUTTON));
        close.set_relief(Gtk.ReliefStyle.NONE);
        close.set_tooltip_text(_("Close"));
        close.clicked.connect(on_close_clicked);
        header.pack_end(close, false, false, 0);
        header.show_all();
    }

    public override Gtk.Widget? get_page_header() {
        return header;
    }

    public override void switched_to() {
        base.switched_to();

        // add_to_notebook() re-applies the global bottom-bar preference; keep
        // this page's empty toolbar hidden while the preview is visible.
        get_toolbar().visible = false;

        if (pending_pixbuf != null) {
            Gdk.Pixbuf pixbuf = pending_pixbuf;
            pending_pixbuf = null;
            set_pixbuf(pixbuf, Dimensions.for_pixbuf(pixbuf));
        }
    }

    protected override bool on_app_key_pressed(Gdk.EventKey event) {
        if (Gdk.keyval_name(event.keyval) == "Escape") {
            on_close_clicked();

            return true;
        }

        return base.on_app_key_pressed(event);
    }

    private void on_close(Gtk.Action action) {
        on_close_clicked();
    }

    private void on_close_clicked() {
        LibraryWindow.get_app().close_camera_preview(this, return_page);
    }

    protected override void init_collect_ui_filenames(Gee.List<string> ui_filenames) {
        base.init_collect_ui_filenames(ui_filenames);

        ui_filenames.add("camera_preview.ui");
    }

    protected override Gtk.ActionEntry[] init_collect_action_entries() {
        Gtk.ActionEntry[] actions = base.init_collect_action_entries();

        Gtk.ActionEntry file = { "FileMenu", null, TRANSLATABLE, null, null, null };
        file.label = _("_File");
        actions += file;

        Gtk.ActionEntry close = { "CloseCameraPreview", Gtk.Stock.CLOSE, TRANSLATABLE,
            "<Ctrl>W", TRANSLATABLE, on_close };
        close.label = _("_Close Preview");
        actions += close;

        Gtk.ActionEntry view = { "ViewMenu", null, TRANSLATABLE, null, null, null };
        view.label = _("_View");
        actions += view;

        Gtk.ActionEntry help = { "HelpMenu", null, TRANSLATABLE, null, null, null };
        help.label = _("_Help");
        actions += help;

        return actions;
    }
}
