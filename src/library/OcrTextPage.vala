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
 * The opt-in "Text in Photos" page.  It lists the photos that have recognized
 * text for the active OCR engine and shows the selected photo's paragraphs.
 * No thumbnails are decoded here: reading the line table is enough, and the
 * paragraph text is fetched only for the selected photo.
 */
public class OcrTextPage : Page {
    public const string NAME = _("Text in Photos");

    private Gtk.ListStore photo_store;
    private Gtk.TreeView photo_view;
    private Gtk.ScrolledWindow list_scroller;
    private Gtk.ScrolledWindow text_scroller;
    private Gtk.Label status_label;
    private Gtk.Label empty_label;
    private Gtk.Label photo_header;
    private Gtk.Label photo_meta;
    private Gtk.VBox paragraph_box;
    private Gtk.Button copy_all_button;
    private Gtk.Button open_button;
    private Gee.ArrayList<string> paragraphs = new Gee.ArrayList<string>();
    private int64 selected_photo_id = -1;
    private int64 changed_photo_id = -1;
    private bool syncing_selection = false;
    private ViewportPreserver list_viewport = new ViewportPreserver();
    private ViewportPreserver detail_viewport = new ViewportPreserver();

    public OcrTextPage() {
        base (NAME);

        set_policy(Gtk.PolicyType.AUTOMATIC, Gtk.PolicyType.AUTOMATIC);

        Gtk.VBox root = new Gtk.VBox(false, 8);
        root.set_border_width(8);

        Gtk.Label heading = new Gtk.Label(null);
        heading.set_markup("<b>%s</b>".printf(guarded_markup_escape_text(NAME)));
        heading.set_alignment(0, 0.5f);
        root.pack_start(heading, false, false, 0);

        status_label = new Gtk.Label("");
        status_label.set_alignment(0, 0.5f);
        status_label.set_line_wrap(true);
        root.pack_start(status_label, false, false, 0);

        photo_store = new Gtk.ListStore(2, typeof(int64), typeof(string));
        photo_view = new Gtk.TreeView.with_model(photo_store);
        photo_view.set_headers_visible(false);
        photo_view.set_enable_search(false);

        Gtk.CellRendererText title_renderer = new Gtk.CellRendererText();
        title_renderer.set_property("ellipsize", Pango.EllipsizeMode.END);
        Gtk.TreeViewColumn title_column = new Gtk.TreeViewColumn();
        title_column.set_title(_("Photo"));
        title_column.pack_start(title_renderer, true);
        title_column.add_attribute(title_renderer, "text", 1);
        title_column.set_resizable(true);
        photo_view.append_column(title_column);

        photo_view.get_selection().changed.connect(on_selection_changed);
        photo_view.row_activated.connect(on_row_activated);

        list_scroller = new Gtk.ScrolledWindow(null, null);
        list_scroller.set_policy(Gtk.PolicyType.AUTOMATIC, Gtk.PolicyType.AUTOMATIC);
        list_scroller.set_shadow_type(Gtk.ShadowType.IN);
        list_scroller.add(photo_view);
        list_scroller.set_size_request(240, -1);

        Gtk.VBox detail = new Gtk.VBox(false, 6);
        photo_header = new Gtk.Label("");
        photo_header.set_alignment(0, 0.5f);
        photo_header.set_line_wrap(true);
        detail.pack_start(photo_header, false, false, 0);

        photo_meta = new Gtk.Label("");
        photo_meta.set_alignment(0, 0.5f);
        photo_meta.set_line_wrap(true);
        detail.pack_start(photo_meta, false, false, 0);

        paragraph_box = new Gtk.VBox(false, 6);
        text_scroller = new Gtk.ScrolledWindow(null, null);
        text_scroller.set_policy(Gtk.PolicyType.AUTOMATIC, Gtk.PolicyType.AUTOMATIC);
        text_scroller.set_shadow_type(Gtk.ShadowType.IN);
        text_scroller.add_with_viewport(paragraph_box);
        detail.pack_start(text_scroller, true, true, 0);

        Gtk.HBox buttons = new Gtk.HBox(false, 6);
        open_button = new Gtk.Button.with_mnemonic(_("_Open"));
        open_button.clicked.connect(on_open_photo);
        buttons.pack_start(open_button, false, false, 0);
        copy_all_button = new Gtk.Button.with_mnemonic(_("Copy _All"));
        copy_all_button.clicked.connect(on_copy_all);
        buttons.pack_start(copy_all_button, false, false, 0);
        Gtk.Button export_button = new Gtk.Button.with_mnemonic(_("_Export..."));
        export_button.clicked.connect(on_export_all);
        buttons.pack_start(export_button, false, false, 0);
        detail.pack_start(buttons, false, false, 0);

        Gtk.HPaned paned = new Gtk.HPaned();
        paned.pack1(list_scroller, true, false);
        paned.pack2(detail, true, false);
        root.pack_start(paned, true, true, 0);

        empty_label = new Gtk.Label("");
        empty_label.set_line_wrap(true);
        empty_label.set_alignment(0.5f, 0.5f);
        empty_label.set_size_request(-1, 120);
        root.pack_start(empty_label, false, false, 0);

        Gtk.Viewport viewport = new Gtk.Viewport(null, null);
        viewport.set_shadow_type(Gtk.ShadowType.NONE);
        viewport.add(root);
        add(viewport);
        root.show_all();
        empty_label.visible = false;

        Analysis.OcrIndexer.get_instance().photo_changed.connect(on_photo_changed);
        Analysis.OcrIndexer.get_instance().index_reset.connect(on_index_reset);
        Plugins.Notifier.get_instance().pluggable_activation.connect(on_plugin_activation);
        Config.get_instance().double_changed.connect(on_config_double_changed);

        rebuild();
    }

    ~OcrTextPage() {
        Analysis.OcrIndexer.get_instance().photo_changed.disconnect(on_photo_changed);
        Analysis.OcrIndexer.get_instance().index_reset.disconnect(on_index_reset);
        Plugins.Notifier.get_instance().pluggable_activation.disconnect(on_plugin_activation);
        Config.get_instance().double_changed.disconnect(on_config_double_changed);
    }

    public override void switched_to() {
        base.switched_to();
        rebuild();
    }

    protected override void init_collect_ui_filenames(Gee.List<string> ui_filenames) {
        ui_filenames.add("ocr_text.ui");
        base.init_collect_ui_filenames(ui_filenames);
    }

    protected override Gtk.ActionEntry[] init_collect_action_entries() {
        Gtk.ActionEntry[] actions = base.init_collect_action_entries();

        Gtk.ActionEntry file = { "FileMenu", null, TRANSLATABLE, null, null, null };
        file.label = _("_File");
        actions += file;

        Gtk.ActionEntry edit = { "EditMenu", null, TRANSLATABLE, null, null, null };
        edit.label = _("_Edit");
        actions += edit;

        Gtk.ActionEntry view = { "ViewMenu", null, TRANSLATABLE, null, null, null };
        view.label = _("_View");
        actions += view;

        Gtk.ActionEntry help = { "HelpMenu", null, TRANSLATABLE, null, null, null };
        help.label = _("_Help");
        actions += help;

        return actions;
    }

    private void on_photo_changed(int64 photo_id) {
        changed_photo_id = photo_id;
        rebuild();
    }

    private void on_index_reset() {
        changed_photo_id = -1;
        rebuild();
    }
    
    private void on_plugin_activation(Spit.Pluggable pluggable, bool enabled) {
        changed_photo_id = -1;
        rebuild(true);
    }

    private void on_config_double_changed(string path, double value) {
        if (path == "/apps/shotbetter/analysis/ocr/min_confidence") {
            changed_photo_id = -1;
            rebuild(true);
        }
    }

    private int photo_row_count() {
        return photo_store.iter_n_children(null);
    }

    private int64 photo_id_at(int index) {
        Gtk.TreeIter iter;
        if (!photo_store.get_iter_from_string(out iter, index.to_string()))
            return -1;

        Value value;
        photo_store.get_value(iter, 0, out value);

        return value.get_int64();
    }

    private string? photo_name_at(int index) {
        Gtk.TreeIter iter;
        if (!photo_store.get_iter_from_string(out iter, index.to_string()))
            return null;

        Value value;
        photo_store.get_value(iter, 1, out value);

        return value.get_string();
    }

    private int find_photo_row(int64 photo_id) {
        int count = photo_row_count();
        for (int i = 0; i < count; i++) {
            if (photo_id_at(i) == photo_id)
                return i;
        }

        return -1;
    }

    private static bool contains_photo_id(int64[] ids, int64 photo_id) {
        foreach (int64 id in ids) {
            if (id == photo_id)
                return true;
        }

        return false;
    }

    private void sync_photo_rows(int64[] ids, string[] names) {
        for (int i = photo_row_count() - 1; i >= 0; i--) {
            if (contains_photo_id(ids, photo_id_at(i)))
                continue;

            Gtk.TreeIter iter;
            if (photo_store.get_iter_from_string(out iter, i.to_string()))
                photo_store.remove(ref iter);
        }

        for (int target = 0; target < ids.length; target++) {
            int current = find_photo_row(ids[target]);
            if (current == target) {
                if (photo_name_at(current) != names[target]) {
                    Gtk.TreeIter iter;
                    if (photo_store.get_iter_from_string(out iter,
                        current.to_string()))
                        photo_store.set(iter, 1, names[target]);
                }
                continue;
            }

            if (current > target) {
                Gtk.TreeIter remove_iter;
                if (photo_store.get_iter_from_string(out remove_iter,
                    current.to_string()))
                    photo_store.remove(ref remove_iter);
            }

            Gtk.TreeIter row;
            if (target >= photo_row_count())
                photo_store.append(out row);
            else
                photo_store.insert(out row, target);
            photo_store.set(row, 0, ids[target], 1, names[target]);
        }
    }

    private void restore_detail_scroll(bool preserve_scroll) {
        if (text_scroller == null)
            return;

        if (preserve_scroll) {
            detail_viewport.restore();
            detail_viewport.restore_deferred();
        } else {
            ViewState.set_adjustment_value(text_scroller.get_vadjustment(), 0.0);
        }
    }

    private void rebuild(bool force_detail_refresh = false) {
        int64 selected_id = -1;
        int selected_index = -1;
        unowned Gtk.TreeModel model;
        Gtk.TreeIter iter;
        if (photo_view.get_selection().get_selected(out model, out iter)) {
            Value val;
            photo_store.get_value(iter, 0, out val);
            selected_id = val.get_int64();
            Gtk.TreePath? selected_path = photo_store.get_path(iter);
            if (selected_path != null)
                int.try_parse(selected_path.to_string(), out selected_index);
        }

        int64 dirty_id = changed_photo_id;
        changed_photo_id = -1;
        list_viewport.capture(list_scroller.get_hadjustment(),
            list_scroller.get_vadjustment());

        int64[] desired_ids = new int64[0];
        string[] desired_names = new string[0];
        Analysis.OcrIndexer indexer = Analysis.OcrIndexer.get_instance();
        Spit.MediaAnalysis.Descriptor? descriptor = indexer.get_active_descriptor();
        string? engine_key = indexer.get_active_engine_key();

        if (descriptor == null || engine_key == null) {
            status_label.set_text(_("No OCR engine is enabled."));
            empty_label.set_text(
                _("Enable an OCR plugin in Preferences > Plugins to recognize text."));
            empty_label.visible = true;
        } else {
            Gee.List<int64?> photo_ids =
                OcrLineTable.get_instance().get_indexed_photo_ids(engine_key,
                Config.get_instance().get_ocr_min_confidence());
            foreach (int64? photo_id in photo_ids) {
                if (photo_id == null)
                    continue;

                int64 id = photo_id ?? -1;
                LibraryPhoto? photo = LibraryPhoto.global.fetch(PhotoID(id));
                if (photo == null)
                    continue;

                desired_ids += id;
                desired_names += photo.get_name();
            }

            status_label.set_text(ngettext(
                "%d photo with recognized text — engine: %s",
                "%d photos with recognized text — engine: %s", desired_ids.length).printf(
                desired_ids.length, descriptor.get_pluggable_name()));
            if (desired_ids.length == 0) {
                empty_label.set_text(
                    _("No photos have recognized text yet. Use Preferences > Plugins or " +
                    "Photos > Recognize Text to scan the library."));
                empty_label.visible = true;
            } else {
                empty_label.visible = false;
            }
        }

        syncing_selection = true;
        sync_photo_rows(desired_ids, desired_names);
        Gtk.TreeSelection selection = photo_view.get_selection();
        selection.unselect_all();
        int target_index = -1;
        if (selected_id >= 0) {
            target_index = find_photo_row(selected_id);
            if (target_index < 0) {
                target_index = SelectionRestore.nearest_index(selected_index,
                    desired_ids.length);
            }
        }
        if (target_index >= 0) {
            Gtk.TreePath path = new Gtk.TreePath.from_string(target_index.to_string());
            selection.select_path(path);
            photo_view.set_cursor(path, null, false);
        }
        syncing_selection = false;

        if (desired_ids.length == 0 || target_index < 0) {
            clear_detail();
            restore_detail_scroll(false);
        } else {
            int64 target_id = desired_ids[target_index];
            bool same_photo = selected_id == target_id && selected_photo_id == target_id;
            bool refresh_detail = !same_photo || force_detail_refresh
                || dirty_id == target_id;
            if (refresh_detail)
                show_photo(target_id, same_photo);
        }

        list_viewport.restore();
        list_viewport.restore_deferred();
    }

    private void clear_detail() {
        selected_photo_id = -1;
        paragraphs.clear();
        photo_header.set_text("");
        photo_meta.set_text("");

        GLib.List<weak Gtk.Widget> children = paragraph_box.get_children();
        foreach (Gtk.Widget child in children)
            paragraph_box.remove(child);

        copy_all_button.set_sensitive(false);
        open_button.set_sensitive(false);
    }

    private void on_selection_changed(Gtk.TreeSelection selection) {
        if (syncing_selection)
            return;

        Gtk.TreeModel model;
        Gtk.TreeIter iter;
        if (!selection.get_selected(out model, out iter)) {
            clear_detail();
            restore_detail_scroll(false);

            return;
        }

        Value val;
        model.get_value(iter, 0, out val);
        show_photo(val.get_int64());
    }

    private void on_row_activated(Gtk.TreeView view, Gtk.TreePath path,
        Gtk.TreeViewColumn column) {
        int64 photo_id;
        if (get_selected_photo_id(out photo_id))
            LibraryWindow.get_app().open_photo_by_id(photo_id, true);
    }

    private void on_open_photo() {
        int64 photo_id;
        if (get_selected_photo_id(out photo_id))
            LibraryWindow.get_app().open_photo_by_id(photo_id, true);
    }

    private bool get_selected_photo_id(out int64 photo_id) {
        photo_id = -1;

        Gtk.TreeModel model;
        Gtk.TreeIter iter;
        if (!photo_view.get_selection().get_selected(out model, out iter))
            return false;

        Value val;
        model.get_value(iter, 0, out val);
        photo_id = val.get_int64();

        return photo_id >= 0;
    }

    private void show_photo(int64 photo_id, bool preserve_scroll = false) {
        if (preserve_scroll && text_scroller != null)
            detail_viewport.capture(null, text_scroller.get_vadjustment());
        clear_detail();

        LibraryPhoto? photo = LibraryPhoto.global.fetch(PhotoID(photo_id));
        if (photo == null) {
            restore_detail_scroll(preserve_scroll);

            return;
        }

        string? engine_key = Analysis.OcrIndexer.get_instance().get_active_engine_key();
        if (engine_key == null) {
            photo_header.set_text(photo.get_name());
            restore_detail_scroll(preserve_scroll);

            return;
        }

        Gee.List<OcrLineRow> lines = OcrLineTable.get_instance().get_for_photo(
            PhotoID(photo_id), engine_key,
            Config.get_instance().get_ocr_min_confidence());

        if (lines.size == 0) {
            photo_header.set_text(photo.get_name());
            photo_meta.set_text(_("No text was found in this photo."));
            restore_detail_scroll(preserve_scroll);

            return;
        }

        selected_photo_id = photo_id;
        photo_header.set_text(photo.get_name());

        Analysis.OcrExtractedText extracted = Analysis.OcrText.extract(lines);
        paragraphs = extracted.paragraphs;

        foreach (string text in paragraphs)
            add_paragraph_row(text);

        photo_meta.set_text(
            _("%d paragraph(s), %d%% confidence, language %s").printf(
            paragraphs.size, (int) Math.round(extracted.confidence * 100.0),
            (extracted.language != null) ? extracted.language : _("unknown")));

        copy_all_button.set_sensitive(paragraphs.size > 0);
        open_button.set_sensitive(true);
        restore_detail_scroll(preserve_scroll);
    }

    private void add_paragraph_row(string text) {
        Gtk.HBox row = new Gtk.HBox(false, 4);
        Gtk.Label label = new Gtk.Label(text);
        label.set_selectable(true);
        label.set_line_wrap(true);
        label.set_alignment(0, 0);
        label.set_justify(Gtk.Justification.LEFT);
        row.pack_start(label, true, true, 0);

        Gtk.Button copy = new Gtk.Button.with_mnemonic(_("Cop_y"));
        copy.clicked.connect(() => copy_text_to_clipboard(text));
        row.pack_start(copy, false, false, 0);

        paragraph_box.pack_start(row, false, false, 0);
        row.show_all();
    }

    private void on_copy_all() {
        copy_text_to_clipboard(Analysis.OcrText.format_paragraphs(paragraphs));
    }
    
    private void on_export_all() {
        if (paragraphs.size == 0)
            return;
        
        string builder = Analysis.OcrText.format_paragraphs(paragraphs);
        
        string filename = "recognized-text.txt";
        if (selected_photo_id >= 0) {
            LibraryPhoto? photo = LibraryPhoto.global.fetch(PhotoID(selected_photo_id));
            if (photo != null)
                filename = "%s-text.txt".printf(photo.get_name());
        }
        
        Gtk.FileChooserDialog chooser = new Gtk.FileChooserDialog(
            _("Export Recognized Text"), LibraryWindow.get_app(),
            Gtk.FileChooserAction.SAVE, Gtk.Stock.CANCEL, Gtk.ResponseType.CANCEL,
            Gtk.Stock.SAVE, Gtk.ResponseType.ACCEPT);
        chooser.set_do_overwrite_confirmation(true);
        chooser.set_current_name(filename);
        
        if (chooser.run() == Gtk.ResponseType.ACCEPT) {
            try {
                FileUtils.set_contents_full(chooser.get_filename(), builder, -1,
                    FileSetContentsFlags.CONSISTENT, 0644);
                status_label.set_text(_("Recognized text exported."));
            } catch (Error err) {
                status_label.set_text(_("Unable to export text: %s").printf(err.message));
            }
        }
        
        chooser.destroy();
    }

    private void copy_text_to_clipboard(string text) {
        Gtk.Clipboard clipboard = Gtk.Clipboard.get(Gdk.SELECTION_CLIPBOARD);
        clipboard.set_text(text, -1);
        clipboard.store();
    }
}

}
