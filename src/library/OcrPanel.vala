/* Copyright 2026
 *
 * This software is licensed under the GNU Lesser General Public License
 * (version 2.1 or later).  See the COPYING file in this distribution.
 */

/**
 * Per-photo OCR panel shown beside the photo view.
 *
 * It is deliberately self-contained: status comes from OcrIndexer, text and boxes come from
 * the catalogue, and the panel only asks the host to toggle the page overlay when the user
 * presses "Show boxes".
 */
public class OcrPanel : Gtk.VBox {
    public signal void boxes_toggled(bool active);
    
    private Photo? photo = null;
    private Gtk.Label status_label = new Gtk.Label("");
    private Gtk.Label detail_label = new Gtk.Label("");
    private Gtk.TextView text_view = new Gtk.TextView();
    private Gtk.Button action_button;
    private Gtk.Button cancel_button;
    private Gtk.Button copy_button;
    private Gtk.CheckButton boxes_button;
    private bool updating_boxes = false;
    
    public OcrPanel() {
        set_homogeneous(false);
        set_spacing(6);
        
        set_border_width(8);
        set_size_request(270, -1);
        
        Gtk.Label title = new Gtk.Label("");
        title.set_markup("<b>Text in this photo</b>");
        title.set_alignment(0, 0.5f);
        pack_start(title, false, false, 0);
        
        status_label.set_alignment(0, 0.5f);
        status_label.set_line_wrap(true);
        pack_start(status_label, false, false, 0);
        
        detail_label.set_alignment(0, 0.5f);
        detail_label.set_line_wrap(true);
        pack_start(detail_label, false, false, 0);
        
        Gtk.ScrolledWindow scrolled = new Gtk.ScrolledWindow(null, null);
        scrolled.set_policy(Gtk.PolicyType.AUTOMATIC, Gtk.PolicyType.AUTOMATIC);
        scrolled.set_shadow_type(Gtk.ShadowType.IN);
        
        text_view.set_editable(false);
        text_view.set_cursor_visible(false);
        text_view.set_wrap_mode(Gtk.WrapMode.WORD_CHAR);
        text_view.set_left_margin(6);
        text_view.set_right_margin(6);
        scrolled.add(text_view);
        pack_start(scrolled, true, true, 0);
        
        Gtk.VBox actions = new Gtk.VBox(false, 4);
        
        action_button = new Gtk.Button.with_mnemonic("_Recognize");
        action_button.clicked.connect(on_action);
        actions.pack_start(action_button, false, false, 0);
        
        Gtk.HButtonBox secondary = new Gtk.HButtonBox();
        secondary.set_layout(Gtk.ButtonBoxStyle.START);
        secondary.set_spacing(4);
        
        cancel_button = new Gtk.Button.with_mnemonic("_Cancel");
        cancel_button.clicked.connect(on_cancel);
        secondary.add(cancel_button);
        
        copy_button = new Gtk.Button.with_mnemonic("Cop_y");
        copy_button.clicked.connect(on_copy);
        secondary.add(copy_button);
        
        actions.pack_start(secondary, false, false, 0);
        pack_start(actions, false, false, 0);
        
        boxes_button = new Gtk.CheckButton.with_mnemonic("Show _boxes");
        boxes_button.toggled.connect(() => {
            if (!updating_boxes)
                boxes_toggled(boxes_button.active);
        });
        pack_start(boxes_button, false, false, 0);
        
        Analysis.OcrIndexer.get_instance().status_changed.connect(on_status_changed);
        Plugins.Notifier.get_instance().pluggable_activation.connect(on_plugin_activation);
        
        show_all();
        update_for_photo();
    }
    
    ~OcrPanel() {
        Analysis.OcrIndexer.get_instance().status_changed.disconnect(on_status_changed);
        Plugins.Notifier.get_instance().pluggable_activation.disconnect(on_plugin_activation);
    }
    
    public void set_photo(Photo? photo) {
        this.photo = photo;
        update_for_photo();
    }
    
    public void set_boxes_active(bool active) {
        updating_boxes = true;
        boxes_button.active = active;
        updating_boxes = false;
    }
    
    private void update_for_photo() {
        text_view.buffer.set_text("");
        detail_label.set_text("");
        
        if (photo == null) {
            status_label.set_text(_("No photo selected"));
            action_button.sensitive = false;
            cancel_button.sensitive = false;
            copy_button.sensitive = false;
            boxes_button.sensitive = false;
            
            return;
        }
        
        string? text = photo.get_ocr_text();
        if (text != null)
            text_view.buffer.set_text(text);
        
        Gee.List<OcrLineRow> lines = OcrLineTable.get_instance().get_for_photo(
            photo.get_photo_id());
        if (lines.size > 0) {
            double confidence_sum = 0.0;
            int count = 0;
            foreach (OcrLineRow line in lines) {
                if (line.confidence > 0.0) {
                    confidence_sum += line.confidence;
                    count++;
                }
            }
            
            string confidence = (count > 0)
                ? _("%.0f%% confidence").printf((confidence_sum / count) * 100.0) : "";
            detail_label.set_text(ngettext("%d line", "%d lines", lines.size).printf(lines.size)
                + (confidence != "" ? " · " + confidence : ""));
        }
        
        Analysis.OcrStatus status = Analysis.OcrIndexer.get_instance().get_status(photo.get_photo_id().id);
        bool has_text = !is_string_empty(text);
        bool working = (status == Analysis.OcrStatus.QUEUED || status == Analysis.OcrStatus.RUNNING);
        bool ocr_available = (Analysis.get_capabilities()
            & Spit.MediaAnalysis.Capabilities.OCR) != 0;
        
        switch (status) {
            case Analysis.OcrStatus.QUEUED:
                status_label.set_text(_("Queued for recognition"));
            break;
            
            case Analysis.OcrStatus.RUNNING:
                status_label.set_text(_("Recognizing text..."));
            break;
            
            case Analysis.OcrStatus.FAILED:
                status_label.set_text(_("Recognition failed"));
            break;
            
            case Analysis.OcrStatus.EMPTY:
                status_label.set_text(_("No text found"));
            break;
            
            case Analysis.OcrStatus.DONE:
                status_label.set_text(_("Recognized text"));
            break;
            
            default:
                if (!ocr_available && !has_text)
                    status_label.set_text(_("OCR plugin is disabled"));
                else
                    status_label.set_text(has_text ? _("Recognized text") : _("Not recognized yet"));
            break;
        }
        
        action_button.set_label(has_text ? _("_Re-run") : _("_Recognize"));
        action_button.sensitive = !working && ocr_available && photo is LibraryPhoto;
        cancel_button.sensitive = working;
        copy_button.sensitive = has_text;
        boxes_button.sensitive = has_text;
    }
    
    private void on_status_changed(int64 photo_id, Analysis.OcrStatus status) {
        if (photo == null || photo.get_photo_id().id != photo_id)
            return;
        
        // Text and detailed rows are written before the final status is emitted.
        update_for_photo();
    }
    
    private void on_plugin_activation() {
        update_for_photo();
    }
    
    private void on_action() {
        if (!(photo is LibraryPhoto))
            return;
        
        Gee.ArrayList<LibraryPhoto> photos = new Gee.ArrayList<LibraryPhoto>();
        photos.add((LibraryPhoto) photo);
        Analysis.OcrIndexer.get_instance().index_photos(photos, true, true);
    }
    
    private void on_cancel() {
        if (photo != null)
            Analysis.OcrIndexer.get_instance().cancel_photo(photo.get_photo_id().id);
    }
    
    private void on_copy() {
        string text = text_view.buffer.text;
        if (text != "")
            Gtk.Clipboard.get(Gdk.SELECTION_CLIPBOARD).set_text(text, -1);
    }
}
