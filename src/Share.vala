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

// Share selected media using the desktop's regular applications and services.
namespace ShareUI {

private const string KDE_CONNECT = "kdeconnect-cli";
private const string XDG_EMAIL = "xdg-email";

public void share(Gee.Collection<MediaSource> media) {
    if (media.size == 0)
        return;
    
    Gee.ArrayList<File> files = new Gee.ArrayList<File>();
    foreach (MediaSource source in media)
        files.add(source.get_file());
    
    ShareDialog dialog = new ShareDialog(files);
    dialog.show_all();
}

private void spawn_process(string[] argv) {
    try {
        Pid child_pid;
        Process.spawn_async("/", argv, null, SpawnFlags.SEARCH_PATH, null, out child_pid);
    } catch (Error err) {
        AppWindow.error_message(_("Unable to open share target: %s").printf(err.message));
    }
}

private void share_by_email(Gee.ArrayList<File> files) {
    if (Environment.find_program_in_path(XDG_EMAIL) == null) {
        AppWindow.error_message(_("No email application is configured on this system."));
        
        return;
    }
    
    string[] argv = { XDG_EMAIL, "--utf8" };
    foreach (File file in files) {
        argv += "--attach";
        argv += file.get_path();
    }
    
    spawn_process(argv);
}

private class DeviceDialog : Gtk.Dialog {
    private Gee.ArrayList<string> device_ids = new Gee.ArrayList<string>();
    private Gtk.ComboBox combo;
    
    public DeviceDialog(Gee.ArrayList<string> ids, Gee.ArrayList<string> names) {
        title = _("Share via KDE Connect");
        set_transient_for(AppWindow.get_instance());
        set_modal(true);
        set_default_size(320, -1);
        add_button(Gtk.Stock.CANCEL, Gtk.ResponseType.CANCEL);
        add_button(Gtk.Stock.OK, Gtk.ResponseType.OK);
        
        Gtk.Label label = new Gtk.Label(_("Send to device:"));
        label.xalign = 0;
        
        combo = new Gtk.ComboBox.text();
        for (int ctr = 0; ctr < ids.size; ctr++) {
            device_ids.add(ids[ctr]);
            combo.append_text(names[ctr]);
        }
        combo.set_active(0);
        
        Gtk.VBox content = get_content_area() as Gtk.VBox;
        content.set_border_width(12);
        content.set_spacing(8);
        content.pack_start(label, false, false, 0);
        content.pack_start(combo, false, false, 0);
        
        response.connect(on_response);
    }
    
    private void on_response(int response_id) {
        if (response_id == Gtk.ResponseType.OK)
            on_device_selected(device_ids.get(combo.get_active()));
        
        destroy();
    }
    
    public signal void device_selected(string device_id);
    
    private void on_device_selected(string device_id) {
        device_selected(device_id);
    }
}

private void share_by_kde_connect(Gee.ArrayList<File> files) {
    string stdout_text;
    string stderr_text;
    int exit_status;
    
    try {
        Process.spawn_command_line_sync("%s --list-available --id-name-only".printf(KDE_CONNECT),
            out stdout_text, out stderr_text, out exit_status);
    } catch (Error err) {
        AppWindow.error_message(_("Unable to start KDE Connect: %s").printf(err.message));
        
        return;
    }
    
    Gee.ArrayList<string> ids = new Gee.ArrayList<string>();
    Gee.ArrayList<string> names = new Gee.ArrayList<string>();
    foreach (string line in stdout_text.split("\n")) {
        string entry = line.strip();
        if (is_string_empty(entry))
            continue;
        
        int separator = entry.index_of(" ");
        if (separator <= 0)
            continue;
        
        ids.add(entry.substring(0, separator));
        names.add(entry.substring(separator + 1));
    }
    
    if (ids.size == 0) {
        AppWindow.error_message(_("No reachable KDE Connect devices were found."));
        
        return;
    }
    
    if (ids.size == 1) {
        send_to_kde_connect(files, ids.get(0));
        
        return;
    }
    
    DeviceDialog dialog = new DeviceDialog(ids, names);
    dialog.device_selected.connect((device_id) => send_to_kde_connect(files, device_id));
    dialog.show_all();
}

private void send_to_kde_connect(Gee.ArrayList<File> files, string device_id) {
    foreach (File file in files) {
        string[] argv = { KDE_CONNECT, "--share", file.get_path(), "--device", device_id };
        spawn_process(argv);
    }
}

private class AppDialog : Gtk.Dialog {
    private SortedList<AppInfo> apps;
    private Gee.ArrayList<File> files;
    private Gtk.ComboBox combo;
    
    public AppDialog(SortedList<AppInfo> apps, Gee.ArrayList<File> files) {
        this.apps = apps;
        this.files = files;
        
        title = _("Share with Application");
        set_transient_for(AppWindow.get_instance());
        set_modal(true);
        set_default_size(320, -1);
        add_button(Gtk.Stock.CANCEL, Gtk.ResponseType.CANCEL);
        add_button(Gtk.Stock.OPEN, Gtk.ResponseType.OK);
        
        Gtk.Label label = new Gtk.Label(_("Open with:"));
        label.xalign = 0;
        
        combo = new Gtk.ComboBox.text();
        foreach (AppInfo app in apps)
            combo.append_text(app.get_name());
        combo.set_active(0);
        
        Gtk.VBox content = get_content_area() as Gtk.VBox;
        content.set_border_width(12);
        content.set_spacing(8);
        content.pack_start(label, false, false, 0);
        content.pack_start(combo, false, false, 0);
        
        response.connect(on_response);
    }
    
    private void on_response(int response_id) {
        if (response_id == Gtk.ResponseType.OK) {
            int index = combo.get_active();
            if (index >= 0 && index < apps.size) {
                GLib.List<File> file_list = null;
                foreach (File file in files)
                    file_list.append(file);
                
                try {
                    apps.get_at(index).launch(file_list, null);
                } catch (Error err) {
                    AppWindow.error_message(_("Unable to open with the selected application: %s").printf(
                        err.message));
                }
            }
        }
        
        destroy();
    }
}

private void open_with(Gee.ArrayList<File> files) {
    if (files.size == 0)
        return;
    
    string content_type = null;
    try {
        FileInfo info = files.get(0).query_info(FileAttribute.STANDARD_CONTENT_TYPE,
            FileQueryInfoFlags.NONE, null);
        content_type = info.get_content_type();
    } catch (Error err) {
        warning("Unable to determine content type: %s", err.message);
    }
    
    string[] mime_types = new string[0];
    if (content_type != null)
        mime_types += content_type;
    
    SortedList<AppInfo> apps = DesktopIntegration.get_apps_for_mime_types(mime_types);
    
    if (apps.size == 0) {
        try {
            foreach (File file in files)
                AppInfo.launch_default_for_uri(file.get_uri(), null);
        } catch (Error err) {
            AppWindow.error_message(_("Unable to open the selected files: %s").printf(err.message));
        }
        
        return;
    }
    
    AppDialog dialog = new AppDialog(apps, files);
    dialog.show_all();
}

private class ShareDialog : Gtk.Dialog {
    private Gee.ArrayList<File> files;
    
    public ShareDialog(Gee.ArrayList<File> files) {
        this.files = files;
        
        title = _("Share");
        set_transient_for(AppWindow.get_instance());
        set_modal(true);
        set_default_size(320, -1);
        add_button(Gtk.Stock.CLOSE, Gtk.ResponseType.CLOSE);
        
        Gtk.Label label = new Gtk.Label(
            ngettext("Share %d item using:", "Share %d items using:", files.size).printf(files.size));
        label.xalign = 0;
        
        Gtk.Button email_button = new Gtk.Button.with_mnemonic(_("_Email..."));
        email_button.sensitive = Environment.find_program_in_path(XDG_EMAIL) != null;
        email_button.clicked.connect(() => {
            destroy();
            share_by_email(files);
        });
        
        Gtk.Button kde_button = new Gtk.Button.with_mnemonic(_("Share via _KDE Connect..."));
        kde_button.sensitive = Environment.find_program_in_path(KDE_CONNECT) != null;
        kde_button.clicked.connect(() => {
            destroy();
            share_by_kde_connect(files);
        });
        
        Gtk.Button app_button = new Gtk.Button.with_mnemonic(_("Open With..."));
        app_button.clicked.connect(() => {
            destroy();
            open_with(files);
        });
        
        Gtk.VBox buttons = new Gtk.VBox(false, 6);
        buttons.pack_start(email_button, false, false, 0);
        buttons.pack_start(kde_button, false, false, 0);
        buttons.pack_start(app_button, false, false, 0);
        
        Gtk.VBox content = get_content_area() as Gtk.VBox;
        content.set_border_width(12);
        content.set_spacing(10);
        content.pack_start(label, false, false, 0);
        content.pack_start(buttons, false, false, 0);
        
        response.connect(() => destroy());
    }
}

}
