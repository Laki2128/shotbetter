/* SPDX-License-Identifier: GPL-3.0-or-later
 * Copyright 2009-2011 Yorba Foundation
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

// Preferences dialog and shared scan controls.  Section-specific widgets
// (grouping controls, OCR engine summary
// and engine actions) stay with their callers.
private class AnalysisScanPanel {
    public delegate bool BoolFunc();
    public delegate void VoidFunc();

    public Gtk.ProgressBar progress;
    public Gtk.Label status;
    public Gtk.Button scan_button;
    public Gtk.Button pause_button;
    public Gtk.Button delete_button;

    private BoolFunc can_scan;
    private BoolFunc is_active;
    private BoolFunc is_paused;
    private BoolFunc confirm_and_delete;
    private VoidFunc toggle_pause;
    private VoidFunc scan_action;
    private VoidFunc update_extra;
    private string idle_text;
    private string paused_text;
    private string deleted_text;
    private string disabled_tooltip;

    public AnalysisScanPanel(Gtk.VBox page, Gtk.Widget? before_progress,
        string idle_text, string paused_text, string deleted_text,
        string disabled_tooltip, string delete_label, bool wrap_status) {
        this.idle_text = idle_text;
        this.paused_text = paused_text;
        this.deleted_text = deleted_text;
        this.disabled_tooltip = disabled_tooltip;

        scan_button = new Gtk.Button.with_mnemonic(_("_Scan Existing Library"));
        scan_button.clicked.connect(on_scan_clicked);
        page.pack_start(scan_button, false, false, 4);

        if (before_progress != null)
            page.pack_start(before_progress, false, false, 0);

        Gtk.Label progress_heading = new Gtk.Label(_("Scan progress"));
        progress_heading.set_alignment(0, 0.5f);
        page.pack_start(progress_heading, false, false, 8);

        Gtk.HBox progress_row = new Gtk.HBox(false, 6);
        progress = new Gtk.ProgressBar();
        progress.set_fraction(0.0);
        progress_row.pack_start(progress, true, true, 0);

        pause_button = new Gtk.Button.with_mnemonic(_("_Pause"));
        pause_button.clicked.connect(on_pause_clicked);
        progress_row.pack_start(pause_button, false, false, 0);
        page.pack_start(progress_row, false, false, 0);

        status = new Gtk.Label(idle_text);
        status.set_alignment(0, 0.5f);
        status.set_line_wrap(wrap_status);
        page.pack_start(status, false, false, 0);

        delete_button = new Gtk.Button.with_mnemonic(delete_label);
        delete_button.clicked.connect(on_delete_clicked);
        page.pack_start(delete_button, false, false, 12);
    }

    public void set_actions(BoolFunc can_scan, BoolFunc is_active, BoolFunc is_paused,
        VoidFunc toggle_pause, VoidFunc scan_action, BoolFunc confirm_and_delete) {
        this.can_scan = can_scan;
        this.is_active = is_active;
        this.is_paused = is_paused;
        this.toggle_pause = toggle_pause;
        this.scan_action = scan_action;
        this.confirm_and_delete = confirm_and_delete;
    }

    public void set_update_extra(VoidFunc update_extra) {
        this.update_extra = update_extra;
    }

    public void update_controls() {
        if (scan_button == null)
            return;

        bool available = can_scan != null && can_scan();
        bool active = is_active != null && is_active();

        scan_button.set_sensitive(available);
        scan_button.set_tooltip_text(available ? null : disabled_tooltip);
        pause_button.set_sensitive(active);
        pause_button.set_label((is_paused != null && is_paused()) ? _("_Resume") : _("_Pause"));

        if (!active && progress.get_fraction() <= 0.0)
            status.set_text(idle_text);

        if (update_extra != null)
            update_extra();
    }

    public void show_started(string text) {
        progress.set_fraction(0.0);
        status.set_text(text);
        update_controls();
    }

    public void show_progress(int completed, int total, string text) {
        if (total > 0)
            progress.set_fraction((double) completed / (double) total);
        status.set_text(text);
        update_controls();
    }

    public void show_finished(string text) {
        progress.set_fraction(1.0);
        status.set_text(text);
        update_controls();
    }

    public void show_paused(bool paused, string text) {
        update_controls();

        if (paused)
            status.set_text(text);
    }

    public void show_deleted(string text) {
        progress.set_fraction(0.0);
        update_controls();
        status.set_text(text);
    }

    private void on_scan_clicked() {
        if (scan_action != null)
            scan_action();
        update_controls();
    }

    private void on_pause_clicked() {
        if (toggle_pause != null)
            toggle_pause();
        update_controls();
    }

    private void on_delete_clicked() {
        if (confirm_and_delete == null || !confirm_and_delete())
            return;

        progress.set_fraction(0.0);
        update_controls();
        status.set_text(deleted_text);
    }
}

public class PreferencesDialog {
    public static void warm_up_types() {
        Application.ensure_type(typeof(PreferencesDialog));
        Application.ensure_type(typeof(PathFormat));
        Application.ensure_type(typeof(AnalysisScanPanel));
    }

    private class PathFormat {
        public PathFormat(string name, string? pattern) {
            this.name = name;
            this.pattern = pattern;
        }
        public string name;
        public string? pattern;
    } 
    
    private static PreferencesDialog preferences_dialog;
    
    private Gtk.Dialog dialog;
    private Gtk.Builder builder;
    private Gtk.Adjustment bg_color_adjustment;
    private Gtk.HScale bg_color_slider;
    private Gtk.ComboBox photo_editor_combo;
    private Gtk.ComboBox raw_editor_combo;
    private SortedList<AppInfo> external_raw_apps;
    private SortedList<AppInfo> external_photo_apps;
    private Gtk.FileChooserButton library_dir_button;
    private Gtk.ComboBox dir_pattern_combo;
    private Gtk.Entry dir_pattern_entry;
    private Gtk.Label dir_pattern_example;
    private bool allow_closing = false;
    private string? lib_dir = null;
    private Gee.ArrayList<PathFormat> path_formats = new Gee.ArrayList<PathFormat>();
    private GLib.DateTime example_date = new GLib.DateTime.local(2009, 3, 10, 18, 16, 11);
    private Gtk.CheckButton lowercase;
    private Gtk.Button close_button;
    private Gtk.ListStore blocked_folders_store;
    private Gtk.TreeView blocked_folders_view;
    private Gtk.Button blocked_folders_remove;
    private Plugins.ManifestWidgetMediator plugins_mediator = new Plugins.ManifestWidgetMediator();
    private Gtk.Notebook notebook;
    private AnalysisScanPanel face_panel;
    private AnalysisScanPanel label_panel;
    private AnalysisScanPanel ocr_panel;
    private Gtk.Label ocr_engine;
    private Gtk.Button ocr_rescan_button;
    private Gtk.Button ocr_delete_engine_button;
    private Gtk.ListStore sidebar_order_store;
    private Gtk.TreeView sidebar_order_view;
    private Gtk.Button sidebar_up_button;
    private Gtk.Button sidebar_down_button;
    private Gtk.Widget? face_settings_widget;
    private Gtk.Widget? label_settings_widget;
    private Gtk.Widget? ocr_settings_widget;
    private Gtk.CheckButton crash_reports_check;

    private PreferencesDialog() {
        builder = AppWindow.create_builder();
        
        dialog = builder.get_object("preferences_dialog") as Gtk.Dialog;
        dialog.set_parent_window(AppWindow.get_instance().get_parent_window());
        dialog.set_transient_for(AppWindow.get_instance());
        dialog.delete_event.connect(on_delete);
        dialog.response.connect(on_close);
        
        bg_color_adjustment = builder.get_object("bg_color_adjustment") as Gtk.Adjustment;
        bg_color_adjustment.set_value(bg_color_adjustment.get_upper() - 
            Config.get_instance().get_bg_color().red);
        bg_color_adjustment.value_changed.connect(on_value_changed);

        bg_color_slider = builder.get_object("bg_color_slider") as Gtk.HScale;
        bg_color_slider.button_press_event.connect(on_bg_color_reset);

        library_dir_button = builder.get_object("library_dir_button") as Gtk.FileChooserButton;
        
        close_button = builder.get_object("close_button") as Gtk.Button;
        
        Gtk.Label pattern_help = builder.get_object("pattern_help") as Gtk.Label;

        // Ticket #3162 - Move dir pattern blurb into Gnome help. 
        // Because specifying a particular snippet of the help requires 
        // us to know where its located, we can't hardcode a URL anymore;
        // instead, we ask for the help path, and if we find it, we tell
        // yelp to read from there, otherwise, we read from system-wide. 
        string help_path = Resources.get_help_path();
        
        if (help_path == null) {
            // We're installed system-wide, so use the system help.
            pattern_help.set_markup("<a href=\"" + Resources.DIR_PATTERN_URI_SYSWIDE + "\">" + _("(Help)") + "</a>");
        } else {
            // We're being run from the build directory; we'll have to handle clicks to this
            // link manually ourselves, due to a limitation ghelp: URIs.
            pattern_help.set_markup("<a href=\"dummy:\">" + _("(Help)") + "</a>");
            pattern_help.activate_link.connect(on_local_pattern_help);
        }
        
        dir_pattern_combo = new Gtk.ComboBox.text();
        Gtk.Alignment dir_choser_align = builder.get_object("dir choser") as Gtk.Alignment;
        dir_choser_align.add(dir_pattern_combo);
        dir_pattern_entry = builder.get_object("dir_pattern_entry") as Gtk.Entry;
        dir_pattern_example = builder.get_object("dynamic example") as Gtk.Label;
        add_to_dir_formats(_("Year%sMonth%sDay").printf(Path.DIR_SEPARATOR_S, Path.DIR_SEPARATOR_S), 
            "%Y" + Path.DIR_SEPARATOR_S + "%m" + Path.DIR_SEPARATOR_S + "%d");
        add_to_dir_formats(_("Year%sMonth").printf(Path.DIR_SEPARATOR_S), "%Y" +
            Path.DIR_SEPARATOR_S + "%m");
        add_to_dir_formats(_("Year%sMonth-Day").printf(Path.DIR_SEPARATOR_S), 
            "%Y" + Path.DIR_SEPARATOR_S + "%m-%d");
        add_to_dir_formats(_("Year-Month-Day"), "%Y-%m-%d");
        add_to_dir_formats(_("Custom"), null); // Custom must always be last.
        dir_pattern_combo.changed.connect(on_dir_pattern_combo_changed);
        dir_pattern_entry.changed.connect(on_dir_pattern_entry_changed);
        
        lowercase = builder.get_object("lowercase") as Gtk.CheckButton;
        lowercase.toggled.connect(on_lowercase_toggled);
        
        Gtk.Bin plugin_manifest_container = builder.get_object("plugin-manifest-bin") as Gtk.Bin;
        plugins_mediator.host_settings_available = has_analysis_settings;
        plugins_mediator.host_settings_widget = create_analysis_settings;
        plugin_manifest_container.add(plugins_mediator.widget);
        
        notebook = builder.get_object("notebook1") as Gtk.Notebook;
        setup_dates_section();
        setup_faces_section();
        setup_content_search_section();
        setup_ocr_section();
        setup_miscellaneous_section();
        configure_notebook_tabs();
        populate_preference_options();

        photo_editor_combo.changed.connect(on_photo_editor_changed);
        raw_editor_combo.changed.connect(on_raw_editor_changed);
        
        Gtk.CheckButton auto_import_button = builder.get_object("autoimport") as Gtk.CheckButton;
        auto_import_button.set_active(Config.get_instance().get_auto_import_from_library());
        
        Gtk.CheckButton commit_metadata_button = builder.get_object("write_metadata") as Gtk.CheckButton;
        commit_metadata_button.set_active(Config.get_instance().get_commit_metadata_to_masters());
        
        dialog.map_event.connect(map_event);
    }
    
    private static Gtk.Label build_section_heading(string text) {
        Gtk.Label heading = new Gtk.Label(null);
        heading.set_markup("<b>%s</b>".printf(text));
        heading.set_alignment(0, 0.5f);

        return heading;
    }

    private static Gtk.Label build_section_note(string text) {
        Gtk.Label note = new Gtk.Label(text);
        note.set_line_wrap(true);
        note.set_alignment(0, 0.5f);

        return note;
    }

    private void setup_dates_section() {
        Gtk.VBox section = new Gtk.VBox(false, 4);
        
        Gtk.Label heading = build_section_heading(_("Dates"));
        section.pack_start(heading, false, false, 0);
        
        Gtk.CheckButton use_file_dates = new Gtk.CheckButton.with_mnemonic(
            _("Use file _modification date for undated photos and videos"));
        use_file_dates.set_active(Config.get_instance().get_use_file_date_for_undated());
        use_file_dates.toggled.connect(() => {
            Config.get_instance().set_use_file_date_for_undated(use_file_dates.get_active());
        });
        section.pack_start(use_file_dates, false, false, 0);
        
        Gtk.Label note = build_section_note(
            _("Photos and videos without a capture date are shown and sorted using their " +
            "file modification date.  The date is not stored in the library and the original " +
            "files are not changed."));
        section.pack_start(note, false, false, 0);
        
        // Add the Dates section to the bottom of the Library page rather than
        // giving it a tab of its own.
        Gtk.Table table = builder.get_object("table1") as Gtk.Table;
        table.resize(13, 2);
        Gtk.Alignment alignment = new Gtk.Alignment(0, 0, 1, 1);
        alignment.set_padding(14, 3, 0, 0);
        alignment.add(section);
        table.attach(alignment, 0, 2, 12, 13,
            Gtk.AttachOptions.FILL | Gtk.AttachOptions.EXPAND, Gtk.AttachOptions.FILL, 0, 0);
        
        alignment.show_all();
    }
    
    private void setup_faces_section() {
        Gtk.VBox page = new Gtk.VBox(false, 8);
        page.set_border_width(12);
        
        Gtk.Label heading = build_section_heading(_("Faces"));
        page.pack_start(heading, false, false, 0);
        
        Gtk.Label note = build_section_note(
            _("Face detection runs locally on this computer.  Photos, face boxes and " +
            "embeddings are never uploaded.  Enabling Face Analysis in Plugins is optional."));
        page.pack_start(note, false, false, 0);
        
        Gtk.Label grouping_heading = build_section_heading(_("Grouping"));
        page.pack_start(grouping_heading, false, false, 8);
        
        Gtk.Label grouping_note = build_section_note(
            _("Grouping decides which faces become people.  Changes apply to the " +
            "next grouping pass, e.g. after Scan Existing Library."));
        page.pack_start(grouping_note, false, false, 0);
        
        Gtk.Table grouping = new Gtk.Table(3, 2, false);
        grouping.set_row_spacings(4);
        grouping.set_col_spacings(8);
        
        Gtk.Label min_photos_label = new Gtk.Label(
            _("Minimum photos for a new person:"));
        min_photos_label.set_alignment(0, 0.5f);
        Gtk.Adjustment min_photos_adjustment = new Gtk.Adjustment(
            Config.get_instance().get_people_min_new_person_photos(),
            1, 50, 1, 5, 0);
        Gtk.SpinButton min_photos_spin = new Gtk.SpinButton(min_photos_adjustment,
            1, 0);
        min_photos_spin.set_tooltip_text(
            _("Clusters with fewer distinct photos stay unassigned instead of " +
            "becoming people on their own."));
        min_photos_spin.value_changed.connect(on_people_min_photos_changed);
        grouping.attach(min_photos_label, 0, 1, 0, 1, Gtk.AttachOptions.FILL, 0, 0, 0);
        grouping.attach(min_photos_spin, 1, 2, 0, 1, Gtk.AttachOptions.SHRINK, 0, 0, 0);
        
        Gtk.Label assign_label = new Gtk.Label(
            _("Automatic match similarity:"));
        assign_label.set_alignment(0, 0.5f);
        Gtk.Adjustment assign_adjustment = new Gtk.Adjustment(
            Config.get_instance().get_people_assign_threshold(),
            0.0, 1.0, 0.01, 0.05, 0);
        Gtk.SpinButton assign_spin = new Gtk.SpinButton(assign_adjustment, 0.01, 2);
        assign_spin.set_tooltip_text(
            _("Higher values group only very similar faces.  The historical " +
            "value is 0.45."));
        assign_spin.value_changed.connect(on_people_assign_threshold_changed);
        grouping.attach(assign_label, 0, 1, 1, 2, Gtk.AttachOptions.FILL, 0, 0, 0);
        grouping.attach(assign_spin, 1, 2, 1, 2, Gtk.AttachOptions.SHRINK, 0, 0, 0);
        
        Gtk.Label merge_label = new Gtk.Label(
            _("Merge unnamed people above similarity:"));
        merge_label.set_alignment(0, 0.5f);
        Gtk.Adjustment merge_adjustment = new Gtk.Adjustment(
            Config.get_instance().get_people_unnamed_merge_threshold(),
            0.0, 1.0, 0.01, 0.05, 0);
        Gtk.SpinButton merge_spin = new Gtk.SpinButton(merge_adjustment, 0.01, 2);
        merge_spin.set_tooltip_text(
            _("Only unnamed people without confirmed faces are merged.  This is " +
            "deliberately stricter than single-face matching."));
        merge_spin.value_changed.connect(on_people_merge_threshold_changed);
        grouping.attach(merge_label, 0, 1, 2, 3, Gtk.AttachOptions.FILL, 0, 0, 0);
        grouping.attach(merge_spin, 1, 2, 2, 3, Gtk.AttachOptions.SHRINK, 0, 0, 0);
        
        page.pack_start(grouping, false, false, 4);
        
        face_panel = new AnalysisScanPanel(page, null,
            _("No face scan running."), _("Face analysis paused."),
            _("Face data deleted."),
            _("Enable Face Analysis in Plugins to scan photos."),
            _("Delete All Face _Data"), false);
        face_settings_widget = page;
        
        Analysis.FaceIndexer indexer = Analysis.FaceIndexer.get_instance();
        face_panel.set_actions(
            () => (Analysis.get_capabilities()
                & Spit.MediaAnalysis.Capabilities.FACES) != 0,
            () => indexer.is_active(),
            () => indexer.is_paused(),
            () => {
                if (indexer.is_paused())
                    indexer.resume();
                else
                    indexer.pause();
            },
            () => indexer.scan_existing_library(),
            () => {
                if (!Dialogs.confirm_delete_face_data())
                    return false;
                indexer.delete_all_face_data();
                return true;
            });
        indexer.started.connect((total) => face_panel.show_started(
            ngettext("Analysing %d photo...", "Analysing %d photos...",
                total).printf(total)));
        indexer.progress.connect((completed, total) => face_panel.show_progress(
            completed, total, ngettext("Analysed %d of %d photo.",
                "Analysed %d of %d photos.", total).printf(completed, total)));
        indexer.finished.connect((total) => face_panel.show_finished(
            _("Face analysis finished.")));
        indexer.paused_changed.connect((paused) => face_panel.show_paused(
            paused, _("Face analysis paused.")));
        Plugins.Notifier.get_instance().pluggable_activation.connect(
            on_face_pluggable_activation);
        
        page.show_all();
        face_panel.update_controls();
    }
    
    private void update_face_controls() {
        face_panel.update_controls();
    }
    
    private void on_face_pluggable_activation(Spit.Pluggable pluggable, bool enabled) {
        update_face_controls();
    }
    
    private void on_people_min_photos_changed(Gtk.SpinButton spin) {
        Config.get_instance().set_people_min_new_person_photos(
            spin.get_value_as_int());
    }
    
    private void on_people_assign_threshold_changed(Gtk.SpinButton spin) {
        Config.get_instance().set_people_assign_threshold(spin.get_value());
    }
    
    private void on_people_merge_threshold_changed(Gtk.SpinButton spin) {
        Config.get_instance().set_people_unnamed_merge_threshold(spin.get_value());
    }
    
    private void setup_content_search_section() {
        Gtk.VBox page = new Gtk.VBox(false, 8);
        page.set_border_width(12);
        
        Gtk.Label heading = build_section_heading(_("Photo Content Search"));
        page.pack_start(heading, false, false, 0);
        
        Gtk.Label note = build_section_note(
            _("Photo content search runs locally on this computer.  Photos and " +
            "embeddings are never uploaded.  Enable Label Analysis in Plugins to use it."));
        page.pack_start(note, false, false, 0);
        
        label_panel = new AnalysisScanPanel(page, null,
            _("No content search running."), _("Content-search indexing paused."),
            _("Content-search data deleted."),
            _("Enable Label Analysis in Plugins to scan photos."),
            _("Delete All Content-Search _Data"), false);
        label_settings_widget = page;
        
        Analysis.LabelIndexer indexer = Analysis.LabelIndexer.get_instance();
        label_panel.set_actions(
            () => (Analysis.get_capabilities()
                & (Spit.MediaAnalysis.Capabilities.OBJECT_LABELS
                | Spit.MediaAnalysis.Capabilities.SCENE_LABELS)) != 0,
            () => indexer.is_active(),
            () => indexer.is_paused(),
            () => {
                if (indexer.is_paused())
                    indexer.resume();
                else
                    indexer.pause();
            },
            () => indexer.scan_existing_library(),
            () => {
                if (!Dialogs.confirm_delete_content_search_data())
                    return false;
                indexer.delete_all_content_data();
                return true;
            });
        indexer.started.connect((total) => label_panel.show_started(
            ngettext("Analysing %d photo...", "Analysing %d photos...",
                total).printf(total)));
        indexer.progress.connect((completed, total) => label_panel.show_progress(
            completed, total, ngettext("Analysed %d of %d photo.",
                "Analysed %d of %d photos.", total).printf(completed, total)));
        indexer.finished.connect((total) => {
            Analysis.LabelIndexSummary summary = indexer.get_index_summary();
            if (summary.eligible > 0 && summary.failed > 0) {
                label_panel.show_finished(
                    _("Analysed %d of %d photos; %d could not be analysed.").printf(
                        summary.analysed, summary.eligible, summary.failed));
            } else if (summary.eligible > 0 && summary.unattempted > 0) {
                label_panel.show_finished(
                    _("Analysed %d of %d photos.").printf(
                        summary.analysed, summary.eligible));
            } else {
                label_panel.show_finished(_("Content-search indexing finished."));
            }
        });
        indexer.paused_changed.connect((paused) => label_panel.show_paused(
            paused, _("Content-search indexing paused.")));
        Plugins.Notifier.get_instance().pluggable_activation.connect(
            on_label_pluggable_activation);
        
        page.show_all();
        label_panel.update_controls();
    }
    
    private void update_label_controls() {
        label_panel.update_controls();
    }
    
    private void on_label_pluggable_activation(Spit.Pluggable pluggable, bool enabled) {
        update_label_controls();
    }
    
    private void setup_ocr_section() {
        Gtk.VBox page = new Gtk.VBox(false, 8);
        page.set_border_width(12);
        
        Gtk.Label heading = build_section_heading(_("Text Recognition (OCR)"));
        page.pack_start(heading, false, false, 0);
        
        Gtk.Label note = build_section_note(
            _("Text recognition runs locally on this computer.  Photos and recognized " +
            "text are never uploaded.  Enable one OCR engine in Plugins to use it."));
        page.pack_start(note, false, false, 0);
        
        ocr_engine = new Gtk.Label("");
        ocr_engine.set_alignment(0, 0.5f);
        ocr_engine.set_line_wrap(true);
        page.pack_start(ocr_engine, false, false, 0);
        
        Gtk.HBox confidence_row = new Gtk.HBox(false, 6);
        Gtk.Label confidence_caption = new Gtk.Label(_("Minimum line confidence:"));
        confidence_caption.set_alignment(0, 0.5f);
        confidence_row.pack_start(confidence_caption, false, false, 0);
        Gtk.SpinButton confidence_spin = new Gtk.SpinButton.with_range(0.0, 100.0, 5.0);
        confidence_spin.set_value(Config.get_instance().get_ocr_min_confidence() * 100.0);
        confidence_spin.set_tooltip_text(
            _("Hide recognized lines below this confidence in the Text panel and search"));
        confidence_spin.value_changed.connect(() => {
            Config.get_instance().set_ocr_min_confidence(confidence_spin.get_value() / 100.0);
        });
        confidence_row.pack_start(confidence_spin, false, false, 0);
        page.pack_start(confidence_row, false, false, 0);
        
        Gtk.CheckButton screenshot_check = new Gtk.CheckButton.with_label(
            _("Analyze screenshots first during automatic indexing"));
        screenshot_check.active = Config.get_instance().get_ocr_prefer_screenshots();
        screenshot_check.toggled.connect(() => {
            Config.get_instance().set_ocr_prefer_screenshots(screenshot_check.active);
        });
        page.pack_start(screenshot_check, false, false, 0);
        
        Gtk.HBox engine_actions = new Gtk.HBox(false, 6);
        ocr_rescan_button = new Gtk.Button.with_mnemonic(_("_Rescan This Engine"));
        ocr_rescan_button.clicked.connect(on_rescan_ocr_engine);
        engine_actions.pack_start(ocr_rescan_button, false, false, 0);
        ocr_delete_engine_button = new Gtk.Button.with_mnemonic(
            _("Delete This Engine's Data"));
        ocr_delete_engine_button.clicked.connect(on_delete_ocr_engine_data);
        engine_actions.pack_start(ocr_delete_engine_button, false, false, 0);
        
        ocr_panel = new AnalysisScanPanel(page, engine_actions,
            _("No OCR scan running."), _("OCR indexing paused."),
            _("OCR data deleted."),
            _("Enable an OCR plugin in Plugins to scan photos."),
            _("Delete All OCR _Data"), true);
        ocr_settings_widget = page;
        
        Analysis.OcrIndexer indexer = Analysis.OcrIndexer.get_instance();
        ocr_panel.set_actions(
            () => indexer.get_active_descriptor() != null,
            () => indexer.is_active(),
            () => indexer.is_paused(),
            () => {
                if (indexer.is_paused())
                    indexer.resume();
                else
                    indexer.pause();
            },
            () => indexer.scan_existing_library(),
            () => {
                if (!Dialogs.confirm_delete_ocr_data())
                    return false;
                indexer.delete_all_ocr_data();
                return true;
            });
        ocr_panel.set_update_extra(() => {
            Spit.MediaAnalysis.Descriptor? descriptor = indexer.get_active_descriptor();
            bool has_ocr = descriptor != null;
            bool active = indexer.is_active();
            string? engine_key = indexer.get_active_engine_key();
            
            if (descriptor == null) {
                ocr_engine.set_text(_("No OCR engine is enabled."));
            } else {
                int indexed = (engine_key != null) ? OcrScanTable.get_instance().count(
                    engine_key) : 0;
                ocr_engine.set_text(
                    _("Active engine: %s (%s)\nIndexed photos: %d, failures: %d").printf(
                    descriptor.get_pluggable_name(),
                    (engine_key != null) ? engine_key : _("no engine key"),
                    indexed, indexer.get_failed_count()));
            }
            
            ocr_rescan_button.set_sensitive(has_ocr && !active);
            ocr_delete_engine_button.set_sensitive(has_ocr && engine_key != null
                && !active && OcrScanTable.get_instance().count(engine_key) > 0);
            
            bool has_data = OcrScanTable.get_instance().count() > 0
                || OcrLineTable.get_instance().has_any();
            ocr_panel.delete_button.set_sensitive(has_data);
        });
        indexer.started.connect((total) => ocr_panel.show_started(
            ngettext("Recognizing text in %d photo...",
                "Recognizing text in %d photos...", total).printf(total)));
        indexer.progress.connect((completed, total) => ocr_panel.show_progress(
            completed, total, ngettext("Recognized %d of %d photo.",
                "Recognized %d of %d photos.", total).printf(completed, total)));
        indexer.finished.connect((total) => ocr_panel.show_finished(
            _("OCR indexing finished.")));
        indexer.paused_changed.connect((paused) => ocr_panel.show_paused(
            paused, _("OCR indexing paused.")));
        Plugins.Notifier.get_instance().pluggable_activation.connect(
            on_ocr_pluggable_activation);
        
        page.show_all();
        ocr_panel.update_controls();
    }
    
    private void update_ocr_controls() {
        ocr_panel.update_controls();
    }
    
    private void on_ocr_pluggable_activation(Spit.Pluggable pluggable, bool enabled) {
        update_ocr_controls();
    }
    
    private void on_rescan_ocr_engine() {
        Analysis.OcrIndexer.get_instance().rescan_active_engine();
        ocr_panel.update_controls();
    }
    
    private void on_delete_ocr_engine_data() {
        Analysis.OcrIndexer indexer = Analysis.OcrIndexer.get_instance();
        string? engine_key = indexer.get_active_engine_key();
        if (engine_key == null)
            return;
        
        if (!Dialogs.confirm_delete_ocr_engine_data())
            return;
        
        indexer.delete_engine_data(engine_key);
        ocr_panel.show_deleted(_("Data for the active OCR engine was deleted."));
    }
    
    private bool has_analysis_settings(Spit.Pluggable pluggable) {
        Spit.MediaAnalysis.Descriptor? descriptor =
            pluggable as Spit.MediaAnalysis.Descriptor;
        if (descriptor == null)
            return false;
        
        Spit.MediaAnalysis.Capabilities capabilities = descriptor.get_capabilities();
        return (capabilities & Spit.MediaAnalysis.Capabilities.FACES) != 0
            || (capabilities & Spit.MediaAnalysis.Capabilities.OCR) != 0
            || (capabilities & (Spit.MediaAnalysis.Capabilities.OBJECT_LABELS
            | Spit.MediaAnalysis.Capabilities.SCENE_LABELS)) != 0;
    }
    
    private Gtk.Widget? create_analysis_settings(Spit.Pluggable pluggable) {
        Spit.MediaAnalysis.Descriptor? descriptor =
            pluggable as Spit.MediaAnalysis.Descriptor;
        if (descriptor == null)
            return null;
        
        Spit.MediaAnalysis.Capabilities capabilities = descriptor.get_capabilities();
        if ((capabilities & Spit.MediaAnalysis.Capabilities.FACES) != 0)
            return face_settings_widget;
        
        if ((capabilities & Spit.MediaAnalysis.Capabilities.OCR) != 0)
            return ocr_settings_widget;
        
        if ((capabilities & (Spit.MediaAnalysis.Capabilities.OBJECT_LABELS
            | Spit.MediaAnalysis.Capabilities.SCENE_LABELS)) != 0)
            return label_settings_widget;
        
        return null;
    }
    
    private void setup_miscellaneous_section() {
        Gtk.VBox content = new Gtk.VBox(false, 18);
        content.set_border_width(12);
        
        content.pack_start(build_sidebar_section(), false, false, 0);
        
        Gtk.HSeparator separator = new Gtk.HSeparator();
        content.pack_start(separator, false, false, 0);
        
        content.pack_start(build_blocked_folders_section(), false, false, 0);
        
        Gtk.HSeparator editor_separator = new Gtk.HSeparator();
        content.pack_start(editor_separator, false, false, 0);
        
        content.pack_start(build_external_editors_section(), false, false, 0);

        Gtk.HSeparator crash_separator = new Gtk.HSeparator();
        content.pack_start(crash_separator, false, false, 0);

        content.pack_start(build_crash_reports_section(), false, false, 0);
        
        // Keep both sections in one scrollable page so neither is clipped when
        // the preferences window is short.
        Gtk.Viewport viewport = new Gtk.Viewport(null, null);
        viewport.set_shadow_type(Gtk.ShadowType.NONE);
        viewport.add(content);
        
        Gtk.ScrolledWindow scrolled = new Gtk.ScrolledWindow(null, null);
        scrolled.set_policy(Gtk.PolicyType.NEVER, Gtk.PolicyType.AUTOMATIC);
        scrolled.add(viewport);
        
        notebook.append_page(scrolled, new Gtk.Label(_("Miscellaneous")));
        scrolled.show_all();
        
        refresh_sidebar_order();
    }
    
    private void configure_notebook_tabs() {
        notebook.set_tab_pos(Gtk.PositionType.LEFT);
        
        notebook.set_tab_label(notebook.get_nth_page(0),
            build_tab_label("folder", Gtk.Stock.DIRECTORY, _("Library")));
        notebook.set_tab_label(notebook.get_nth_page(1),
            build_tab_label("application-x-addon", Gtk.Stock.EXECUTE, _("Plugins")));
        notebook.set_tab_label(notebook.get_nth_page(2),
            build_tab_label("preferences-system", Gtk.Stock.PREFERENCES,
            _("Miscellaneous")));
    }
    
    private Gtk.Widget build_tab_label(string icon_name, string fallback_stock, string text) {
        Gtk.HBox box = new Gtk.HBox(false, 6);
        
        Gtk.Image image;
        if (Gtk.IconTheme.get_default().has_icon(icon_name))
            image = new Gtk.Image.from_icon_name(icon_name, Gtk.IconSize.MENU);
        else
            image = new Gtk.Image.from_stock(fallback_stock, Gtk.IconSize.MENU);
        
        box.pack_start(image, false, false, 0);
        
        Gtk.Label label = new Gtk.Label(text);
        box.pack_start(label, false, false, 0);
        
        box.show_all();
        return box;
    }
    
    private Gtk.Widget build_external_editors_section() {
        Gtk.VBox page = new Gtk.VBox(false, 8);
        
        Gtk.Label heading = build_section_heading(_("External Editors"));
        page.pack_start(heading, false, false, 0);
        
        Gtk.Label note = build_section_note(
            _("Choose the applications used to open photos and RAW files."));
        page.pack_start(note, false, false, 0);
        
        Gtk.Table table = new Gtk.Table(2, 2, false);
        table.set_row_spacing(0, 6);
        table.set_col_spacing(1, 8);
        
        Gtk.Label photo_label = new Gtk.Label.with_mnemonic(_("E_xternal photo editor:"));
        photo_label.set_alignment(0, 0.5f);
        
        photo_editor_combo = new Gtk.ComboBox();
        photo_label.set_mnemonic_widget(photo_editor_combo);
        table.attach(photo_label, 0, 1, 0, 1, Gtk.AttachOptions.FILL,
            Gtk.AttachOptions.FILL, 0, 0);
        table.attach(photo_editor_combo, 1, 2, 0, 1,
            Gtk.AttachOptions.FILL | Gtk.AttachOptions.EXPAND, Gtk.AttachOptions.FILL, 0, 0);
        
        Gtk.Label raw_label = new Gtk.Label.with_mnemonic(_("External _RAW editor:"));
        raw_label.set_alignment(0, 0.5f);
        
        raw_editor_combo = new Gtk.ComboBox();
        raw_label.set_mnemonic_widget(raw_editor_combo);
        table.attach(raw_label, 0, 1, 1, 2, Gtk.AttachOptions.FILL,
            Gtk.AttachOptions.FILL, 0, 0);
        table.attach(raw_editor_combo, 1, 2, 1, 2,
            Gtk.AttachOptions.FILL | Gtk.AttachOptions.EXPAND, Gtk.AttachOptions.FILL, 0, 0);
        
        page.pack_start(table, false, false, 0);
        
        return page;
    }
    
    private Gtk.Widget build_crash_reports_section() {
        Gtk.VBox page = new Gtk.VBox(false, 6);

        Gtk.Label heading = build_section_heading(_("Crash Reports (testing)"));
        page.pack_start(heading, false, false, 0);

        Gtk.Label note = build_section_note(
            _("Keep crash details on this computer and show a report when Shotbetter " +
            "crashes. Nothing is uploaded automatically. Reports stay private until " +
            "you choose to copy them or post them on GitHub."));
        page.pack_start(note, false, false, 0);

        crash_reports_check = new Gtk.CheckButton.with_mnemonic(
            _("_Keep crash reports on this computer"));
        crash_reports_check.set_active(CrashReporter.is_enabled());
        crash_reports_check.toggled.connect(on_crash_reports_toggled);
        page.pack_start(crash_reports_check, false, false, 0);

        Gtk.Button delete_button = new Gtk.Button.with_mnemonic(
            _("_Delete Saved Crash Reports"));
        delete_button.clicked.connect(on_delete_crash_reports);
        Gtk.Alignment delete_align = new Gtk.Alignment(0, 0.5f, 0, 0);
        delete_align.add(delete_button);
        page.pack_start(delete_align, false, false, 0);

        return page;
    }

    private void on_crash_reports_toggled() {
        CrashReporter.set_enabled(crash_reports_check.active, "library");
    }

    private void on_delete_crash_reports() {
        CrashReporter.delete_all_reports();
    }

    private Gtk.Widget build_sidebar_section() {
        Gtk.VBox page = new Gtk.VBox(false, 8);
        
        Gtk.Label heading = build_section_heading(_("Sidebar"));
        page.pack_start(heading, false, false, 0);
        
        Gtk.Label note = build_section_note(
            _("Untick a section to remove it from the sidebar.  Select a section and use " +
            "the arrows to change its order.  Changes are applied immediately."));
        page.pack_start(note, false, false, 0);
        
        sidebar_order_store = new Gtk.ListStore(3, typeof(string), typeof(string),
            typeof(bool));
        sidebar_order_view = new Gtk.TreeView.with_model(sidebar_order_store);
        sidebar_order_view.set_headers_visible(false);
        sidebar_order_view.set_enable_search(false);
        
        Gtk.CellRendererToggle toggle = new Gtk.CellRendererToggle();
        toggle.activatable = true;
        toggle.toggled.connect(on_sidebar_section_toggled);
        Gtk.TreeViewColumn toggle_column = new Gtk.TreeViewColumn();
        toggle_column.pack_start(toggle, false);
        toggle_column.add_attribute(toggle, "active", 2);
        sidebar_order_view.append_column(toggle_column);
        
        Gtk.CellRendererText renderer = new Gtk.CellRendererText();
        Gtk.TreeViewColumn column = new Gtk.TreeViewColumn();
        column.pack_start(renderer, true);
        column.add_attribute(renderer, "text", 1);
        sidebar_order_view.append_column(column);
        
        Gtk.ScrolledWindow scroll = new Gtk.ScrolledWindow(null, null);
        scroll.set_policy(Gtk.PolicyType.NEVER, Gtk.PolicyType.AUTOMATIC);
        scroll.set_shadow_type(Gtk.ShadowType.IN);
        scroll.set_size_request(300, 220);
        scroll.add(sidebar_order_view);
        page.pack_start(scroll, true, true, 0);
        
        Gtk.HBox buttons = new Gtk.HBox(false, 6);
        sidebar_up_button = new Gtk.Button.with_mnemonic(_("Move _Up"));
        sidebar_up_button.clicked.connect(on_sidebar_move_up);
        buttons.pack_start(sidebar_up_button, false, false, 0);
        
        sidebar_down_button = new Gtk.Button.with_mnemonic(_("Move _Down"));
        sidebar_down_button.clicked.connect(on_sidebar_move_down);
        buttons.pack_start(sidebar_down_button, false, false, 0);
        
        page.pack_start(buttons, false, false, 0);
        
        sidebar_order_view.get_selection().changed.connect(update_sidebar_buttons);
        
        return page;
    }
    
    private void refresh_sidebar_order() {
        if (sidebar_order_store == null)
            return;

        string? selected_key = ViewState.selected_key(sidebar_order_view, 0);
        ViewportPreserver viewport = new ViewportPreserver();
        viewport.capture(sidebar_order_view.get_hadjustment(),
            sidebar_order_view.get_vadjustment());
        
        sidebar_order_store.clear();
        
        foreach (Sidebar.SectionInfo section in LibraryWindow.get_app().get_sidebar_sections()) {
            Gtk.TreeIter iter;
            sidebar_order_store.append(out iter);
            sidebar_order_store.set(iter, 0, section.key, 1, section.name, 2, section.visible);
        }
        
        bool restored = false;
        if (selected_key != null)
            restored = ViewState.select_key(sidebar_order_view, 0, selected_key);
        if (!restored) {
            Gtk.TreeIter first;
            if (sidebar_order_store.get_iter_first(out first))
                sidebar_order_view.get_selection().select_iter(first);
        }

        viewport.restore();
        viewport.restore_deferred();
        update_sidebar_buttons();
    }
    
    private void on_sidebar_section_toggled(Gtk.CellRendererToggle renderer, string path) {
        Gtk.TreeIter iter;
        if (!sidebar_order_store.get_iter_from_string(out iter, path))
            return;
        
        Value key_value;
        Value visible_value;
        sidebar_order_store.get_value(iter, 0, out key_value);
        sidebar_order_store.get_value(iter, 2, out visible_value);
        bool visible = visible_value.get_boolean();
        
        LibraryWindow.get_app().set_sidebar_section_visible(key_value.get_string(), !visible);
        sidebar_order_store.set(iter, 2, !visible);
    }
    
    private void update_sidebar_buttons() {
        if (sidebar_up_button == null || sidebar_down_button == null)
            return;
        
        Gtk.TreeModel model;
        Gtk.TreeIter iter;
        bool selected = sidebar_order_view.get_selection().get_selected(out model, out iter);
        int index = selected ? int.parse(model.get_path(iter).to_string()) : -1;
        int count = sidebar_order_store.iter_n_children(null);
        
        sidebar_up_button.set_sensitive(index > 0);
        sidebar_down_button.set_sensitive(index >= 0 && index < count - 1);
    }
    
    private void on_sidebar_move_up() {
        move_sidebar_row(-1);
    }
    
    private void on_sidebar_move_down() {
        move_sidebar_row(1);
    }
    
    private void move_sidebar_row(int delta) {
        Gtk.TreeModel model;
        Gtk.TreeIter iter;
        if (!sidebar_order_view.get_selection().get_selected(out model, out iter))
            return;
        
        int index = int.parse(model.get_path(iter).to_string());
        int target = index + delta;
        if (target < 0 || target >= sidebar_order_store.iter_n_children(null))
            return;
        
        Gtk.TreeIter other;
        if (!sidebar_order_store.iter_nth_child(out other, null, target))
            return;
        
        if (delta < 0)
            sidebar_order_store.move_before(ref iter, other);
        else
            sidebar_order_store.move_after(ref iter, other);
        
        Gtk.TreeIter moved;
        if (sidebar_order_store.iter_nth_child(out moved, null, target))
            sidebar_order_view.get_selection().select_iter(moved);
        
        Gee.ArrayList<string> keys = new Gee.ArrayList<string>();
        Gtk.TreeIter current;
        bool found = sidebar_order_store.get_iter_first(out current);
        while (found) {
            Value value;
            sidebar_order_store.get_value(current, 0, out value);
            keys.add(value.get_string());
            
            found = sidebar_order_store.iter_next(ref current);
        }
        
        LibraryWindow.get_app().set_sidebar_order(keys);
        update_sidebar_buttons();
    }
    
    public void populate_preference_options() {
        populate_app_combo_box(photo_editor_combo, PhotoFileFormat.get_editable_mime_types(), 
            Config.get_instance().get_external_photo_app(), out external_photo_apps);

        populate_app_combo_box(raw_editor_combo, PhotoFileFormat.RAW.get_mime_types(), 
            Config.get_instance().get_external_raw_app(), out external_raw_apps);
        
        setup_dir_pattern(dir_pattern_combo, dir_pattern_entry);
        
        lowercase.set_active(Config.get_instance().get_use_lowercase_filenames());
        
        populate_blocked_folders();
        update_face_controls();
    }
    
    private Gtk.Widget build_blocked_folders_section() {
        blocked_folders_store = new Gtk.ListStore(1, typeof(string));
        
        Gtk.Label heading = build_section_heading(_("Blocked Folders"));
        
        blocked_folders_view = new Gtk.TreeView();
        blocked_folders_view.set_model(blocked_folders_store);
        blocked_folders_view.set_headers_visible(false);
        
        Gtk.CellRendererText renderer = new Gtk.CellRendererText();
        Gtk.TreeViewColumn column = new Gtk.TreeViewColumn();
        column.set_title(_("Folder"));
        column.pack_start(renderer, true);
        column.add_attribute(renderer, "text", 0);
        blocked_folders_view.append_column(column);
        
        Gtk.ScrolledWindow scroll = new Gtk.ScrolledWindow(null, null);
        scroll.set_policy(Gtk.PolicyType.AUTOMATIC, Gtk.PolicyType.AUTOMATIC);
        scroll.set_shadow_type(Gtk.ShadowType.IN);
        scroll.set_size_request(-1, 160);
        scroll.add(blocked_folders_view);
        
        Gtk.Label description = new Gtk.Label(
            _("Photos and videos in these folders are hidden from Shotbetter. " +
            "Their files are not changed or deleted."));
        description.set_line_wrap(true);
        description.xalign = 0;
        
        Gtk.Button add_button = new Gtk.Button.with_mnemonic(_("_Add Folder..."));
        add_button.clicked.connect(on_add_blocked_folder);
        
        blocked_folders_remove = new Gtk.Button.with_mnemonic(_("_Remove"));
        blocked_folders_remove.set_sensitive(false);
        blocked_folders_remove.clicked.connect(on_remove_blocked_folder);
        
        Gtk.HBox buttons = new Gtk.HBox(false, 6);
        buttons.pack_start(add_button, false, false, 0);
        buttons.pack_start(blocked_folders_remove, false, false, 0);
        
        Gtk.VBox page = new Gtk.VBox(false, 6);
        page.pack_start(heading, false, false, 0);
        page.pack_start(description, false, false, 0);
        page.pack_start(scroll, true, true, 0);
        page.pack_start(buttons, false, false, 0);
        
        blocked_folders_view.get_selection().changed.connect(on_blocked_folder_selection_changed);
        
        page.show_all();
        return page;
    }
    
    private void populate_blocked_folders() {
        if (blocked_folders_store == null)
            return;
        
        blocked_folders_store.clear();
        
        Gtk.TreeIter iter;
        foreach (string path in Config.get_instance().get_blocked_folders()) {
            blocked_folders_store.append(out iter);
            blocked_folders_store.set_value(iter, 0, path);
        }
        
        blocked_folders_remove.set_sensitive(false);
    }
    
    private void on_blocked_folder_selection_changed() {
        Gtk.TreeModel model;
        Gtk.TreeIter iter;
        blocked_folders_remove.set_sensitive(
            blocked_folders_view.get_selection().get_selected(out model, out iter));
    }
    
    private void on_add_blocked_folder() {
        Gtk.FileChooserDialog chooser = new Gtk.FileChooserDialog(
            _("Choose a folder to block"), dialog, Gtk.FileChooserAction.SELECT_FOLDER,
            Gtk.Stock.CANCEL, Gtk.ResponseType.CANCEL, Gtk.Stock.OPEN, Gtk.ResponseType.OK, null);
        chooser.set_local_only(false);
        
        if (chooser.run() == Gtk.ResponseType.OK) {
            Config.get_instance().add_blocked_folder(
                File.new_for_path(chooser.get_filename()).get_path());
            populate_blocked_folders();
        }
        
        chooser.destroy();
    }
    
    private void on_remove_blocked_folder() {
        Gtk.TreeModel model;
        Gtk.TreeIter iter;
        if (!blocked_folders_view.get_selection().get_selected(out model, out iter))
            return;
        
        string path;
        model.get(iter, 0, out path);
        Config.get_instance().remove_blocked_folder(path);
        populate_blocked_folders();
    }
    
    // Ticket #3162, part II - if we're not yet installed, then we have to manually launch
    // the help viewer and specify the full path to the subsection we want...
    private bool on_local_pattern_help(string ignore) {
        try {
            Resources.launch_help(AppWindow.get_instance().get_screen(), "?other-files");
        } catch (Error e) {
            message("Unable to launch help: %s", e.message);
        }
        return true;
    }
    
    private void populate_app_combo_box(Gtk.ComboBox combo_box, string[] mime_types,
        string current_app_executable, out SortedList<AppInfo> external_apps) {
        // get list of all applications for the given mime types
        assert(mime_types.length != 0);
        external_apps = DesktopIntegration.get_apps_for_mime_types(mime_types);
        
        if (external_apps.size == 0)
            return;
        
        // populate application ComboBox with app names and icons
        Gtk.CellRendererPixbuf pixbuf_renderer = new Gtk.CellRendererPixbuf();
        Gtk.CellRendererText text_renderer = new Gtk.CellRendererText();
        combo_box.clear();
        combo_box.pack_start(pixbuf_renderer, false);
        combo_box.pack_start(text_renderer, false);
        combo_box.add_attribute(pixbuf_renderer, "pixbuf", 0);
        combo_box.add_attribute(text_renderer, "text", 1);
        
        // TODO: need more space between icons and text
        Gtk.ListStore combo_store = new Gtk.ListStore(2, typeof(Gdk.Pixbuf), typeof(string));
        Gtk.TreeIter iter;
        
        int current_app = -1;
        
        foreach (AppInfo app in external_apps) {
            combo_store.append(out iter);

            Icon app_icon = app.get_icon();
            try {
                if (app_icon is FileIcon) {
                    combo_store.set_value(iter, 0, scale_pixbuf(new Gdk.Pixbuf.from_file(
                        ((FileIcon) app_icon).get_file().get_path()), Resources.DEFAULT_ICON_SCALE,
                        Gdk.InterpType.BILINEAR, false));
                } else if (app_icon is ThemedIcon) {
                    Gdk.Pixbuf icon_pixbuf = 
                        Gtk.IconTheme.get_default().load_icon(((ThemedIcon) app_icon).get_names()[0],
                        Resources.DEFAULT_ICON_SCALE, Gtk.IconLookupFlags.FORCE_SIZE);
                    
                    combo_store.set_value(iter, 0, icon_pixbuf);
                }
            } catch (GLib.Error error) {
                warning("Error loading icon pixbuf: " + error.message);
            }

            combo_store.set_value(iter, 1, app.get_name());
            
            if (app.get_commandline() == current_app_executable)
                current_app = external_apps.index_of(app);
        }
        
        // TODO: allow users to choose unlisted applications like Nautilus's "Open with -> Other Application..."

        combo_box.set_model(combo_store);

        if (current_app != -1)
            combo_box.set_active(current_app);
    }
    
    private void setup_dir_pattern(Gtk.ComboBox combo_box, Gtk.Entry entry) {
        string? pattern = Config.get_instance().get_directory_pattern();
        bool found = false;
        if (null != pattern) {
            // Locate pre-built text.
            int i = 0;
            foreach (PathFormat pf in path_formats) {
                if (pf.pattern == pattern) {
                    combo_box.set_active(i);
                    found = true;
                    break;
                }
                i++;
            }
        } else {
            // Custom path.
            string? s = Config.get_instance().get_directory_pattern_custom();
            if (!is_string_empty(s)) {
                combo_box.set_active(path_formats.size - 1); // Assume "custom" is last.
                found = true;
            }
        }
        
        if (!found) {
            combo_box.set_active(0);
        }
        
        on_dir_pattern_combo_changed();
    }
    
    public static void show() {
        if (preferences_dialog == null) 
            preferences_dialog = new PreferencesDialog();
        
        preferences_dialog.populate_preference_options();
        preferences_dialog.refresh_sidebar_order();
        preferences_dialog.dialog.show_all();
        preferences_dialog.library_dir_button.set_current_folder(AppDirs.get_import_dir().get_path());

        // Ticket #3001: Cause the dialog to become active if the user chooses 'Preferences'
        // from the menus a second time.
        preferences_dialog.dialog.present();
    }

    // For items that should only be committed when the dialog is closed, not as soon as the change
    // is made.
    private void commit_on_close() {
        Config.get_instance().commit_bg_color();
        
        Gtk.CheckButton? autoimport = builder.get_object("autoimport") as Gtk.CheckButton;
        if (autoimport != null)
            Config.get_instance().set_auto_import_from_library(autoimport.active);
        
        Gtk.CheckButton? commit_metadata = builder.get_object("write_metadata") as Gtk.CheckButton;
        if (commit_metadata != null)
            Config.get_instance().set_commit_metadata_to_masters(commit_metadata.active);
       
        if (lib_dir != null)
            AppDirs.set_import_dir(lib_dir);
        
        PathFormat pf = path_formats.get(dir_pattern_combo.get_active());
        if (null == pf.pattern) {
            Config.get_instance().set_directory_pattern_custom(dir_pattern_entry.text);
            Config.get_instance().unset_directory_pattern();
        } else {
            Config.get_instance().set_directory_pattern(pf.pattern);
        }
    }
    
    private bool on_delete() {
        if (!get_allow_closing())
            return true;
        
        commit_on_close();
        return dialog.hide_on_delete(); //prevent widgets from getting destroyed
    }
    
    private void on_close() {
        if (!get_allow_closing())
            return;
            
        dialog.hide();
        commit_on_close();
    }
    
    private void on_value_changed() {
        set_background_color(bg_color_adjustment.get_upper() - bg_color_adjustment.get_value());
    }

    private bool on_bg_color_reset(Gdk.EventButton event) {
        if (event.button == 1 && event.type == Gdk.EventType.BUTTON_PRESS
            && has_only_key_modifier(event.state, Gdk.ModifierType.CONTROL_MASK)) {
            // Left Mouse Button and CTRL pressed
            bg_color_slider.set_value(bg_color_adjustment.get_upper() - parse_color(Config.DEFAULT_BG_COLOR).red);

            return true;
        }

        return false;
    }
    
    private void on_dir_pattern_combo_changed() {
        PathFormat pf = path_formats.get(dir_pattern_combo.get_active());
        if (null == pf.pattern) {
            // Custom format.
            string? dir_pattern = Config.get_instance().get_directory_pattern_custom();
            if (is_string_empty(dir_pattern))
                dir_pattern = "";
            dir_pattern_entry.set_text(dir_pattern);
            dir_pattern_entry.editable = true;
            dir_pattern_entry.sensitive = true;
        } else {
            dir_pattern_entry.set_text(pf.pattern);
            dir_pattern_entry.editable = false;
            dir_pattern_entry.sensitive = false;
        }
    }
    
    private void on_dir_pattern_entry_changed() {
         string? example = ImportHygiene.safe_import_directory_pattern(
             dir_pattern_entry.text, (time_t) example_date.to_unix());
         bool invalid = is_string_empty(example)
             && !is_string_empty(dir_pattern_entry.text);
         if (invalid) {
            // Invalid pattern.
            dir_pattern_example.set_text(_("Invalid pattern"));
            dir_pattern_entry.set_icon_from_stock(Gtk.EntryIconPosition.SECONDARY, Gtk.Stock.DIALOG_ERROR);
            dir_pattern_entry.set_icon_activatable(Gtk.EntryIconPosition.SECONDARY, false);
            set_allow_closing(false);
         } else {
            // Valid pattern.
            dir_pattern_example.set_text(example ?? "");
            dir_pattern_entry.set_icon_from_stock(Gtk.EntryIconPosition.SECONDARY, null);
            set_allow_closing(true);
         }
    }
    
    private void set_allow_closing(bool allow) {
        dialog.set_deletable(allow);
        close_button.set_sensitive(allow);
        allow_closing = allow;
    }
    
    private bool get_allow_closing() {
        return allow_closing;
    }

    private void set_background_color(double bg_color_value) {
        Config.get_instance().set_bg_color(to_grayscale((uint16) bg_color_value));
    }

    private Gdk.Color to_grayscale(uint16 color_value) {
        Gdk.Color color = Gdk.Color();
        
        color.red = color_value;
        color.green = color_value;
        color.blue = color_value;
        
        return color;
    }
    
    private void on_photo_editor_changed() {
        AppInfo app = external_photo_apps.get_at(photo_editor_combo.get_active());

        Config.get_instance().set_external_photo_app(DesktopIntegration.get_app_open_command(app));

        debug("setting external photo editor to: %s", DesktopIntegration.get_app_open_command(app));

    }
    
    private void on_raw_editor_changed() {
        AppInfo app = external_raw_apps.get_at(raw_editor_combo.get_active());
        
        Config.get_instance().set_external_raw_app(app.get_commandline());
        
        debug("setting external raw editor to: %s", app.get_commandline());
    }
    
    private void on_current_folder_changed() {
        lib_dir = library_dir_button.get_current_folder();
    }
    
    private bool map_event() {
        // Set the signal for the lib dir button after the dialog is displayed, 
        // because the FileChooserButton has a nasty habbit of selecting a
        // different folder when displayed if the provided path doesn't exist.
        // See ticket #3000 for more info.
        library_dir_button.current_folder_changed.connect(on_current_folder_changed);
        return true;
    }
    
    private void add_to_dir_formats(string name, string? pattern) {
        PathFormat pf = new PathFormat(name, pattern);
        path_formats.add(pf);
        dir_pattern_combo.append_text(name);
    }
    
    private void on_lowercase_toggled() {
        Config.get_instance().set_use_lowercase_filenames(lowercase.get_active());
    }
}
