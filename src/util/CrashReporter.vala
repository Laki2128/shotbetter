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

[CCode (cname = "shotbetter_install_crash_handlers", cheader_filename = "crash-handler.h")]
extern void shotbetter_install_crash_handlers();

[CCode (cname = "shotbetter_crash_set_channel", cheader_filename = "crash-handler.h")]
extern void shotbetter_crash_set_channel(int fd);

[CCode (cname = "shotbetter_crash_set_trace_path", cheader_filename = "crash-handler.h")]
extern void shotbetter_crash_set_trace_path(string path);

[CCode (cname = "shotbetter_crash_send", cheader_filename = "crash-handler.h")]
extern void shotbetter_crash_send(string record);

[CCode (cname = "shotbetter_crash_close_channel", cheader_filename = "crash-handler.h")]
extern void shotbetter_crash_close_channel();

/**
 * The crash dialog.  It is also used by the watcher mode, so it must not rely
 * on Library or Config being initialised.
 */
public class CrashReportDialog : Gtk.Dialog {
    public const int RESPONSE_COPY = 1;
    public const int RESPONSE_GITHUB = 2;
    public const int RESPONSE_GITEA = 3;

    private Gtk.TextView report_view;
    private Gtk.Entry description_entry;
    private Gtk.Label status_label;
    private bool closed = false;

    public CrashReportDialog(Gtk.Window? parent, string report) {
        set_title(_("Shotbetter Crash Report"));
        if (parent != null) {
            set_transient_for(parent);
            set_modal(true);
            set_destroy_with_parent(true);
        } else {
            set_type_hint(Gdk.WindowTypeHint.DIALOG);
            set_urgency_hint(true);
        }
        set_default_size(720, 580);

        add_button(_("_Close"), Gtk.ResponseType.CLOSE);
        add_button(_("_Copy Report"), RESPONSE_COPY);
        add_button(_("Report on _Gitea..."), RESPONSE_GITEA);
        add_button(_("Report on Git_Hub..."), RESPONSE_GITHUB);
        set_default_response(Gtk.ResponseType.CLOSE);

        Gtk.VBox content = get_content_area() as Gtk.VBox;
        content.set_spacing(8);
        content.set_border_width(12);

        Gtk.Label heading = new Gtk.Label(null);
        heading.set_markup("<b><big>%s</big></b>".printf(
            Markup.escape_text(_("Shotbetter closed unexpectedly"))));
        heading.set_alignment(0, 0.5f);
        content.pack_start(heading, false, false, 0);

        Gtk.Label privacy = new Gtk.Label(
            _("Crash details were saved on this computer. Nothing has been sent. " +
            "Review the report below before you copy it or post it on Gitea or GitHub."));
        privacy.set_line_wrap(true);
        privacy.set_max_width_chars(78);
        privacy.set_alignment(0, 0.5f);
        content.pack_start(privacy, false, false, 0);

        Gtk.Label description_label = new Gtk.Label(
            _("What were you doing when it happened? (optional)"));
        description_label.set_alignment(0, 0.5f);
        content.pack_start(description_label, false, false, 2);

        description_entry = new Gtk.Entry();
        description_entry.set_activates_default(false);
        content.pack_start(description_entry, false, false, 0);

        Gtk.Label details_label = new Gtk.Label(
            _("Report details (you can edit these before sharing):"));
        details_label.set_alignment(0, 0.5f);
        content.pack_start(details_label, false, false, 2);

        report_view = new Gtk.TextView();
        report_view.set_wrap_mode(Gtk.WrapMode.WORD_CHAR);
        report_view.set_editable(true);
        report_view.set_cursor_visible(true);
        report_view.set_left_margin(8);
        report_view.set_right_margin(8);
        Gtk.TextBuffer buffer = report_view.get_buffer();
        buffer.set_text(report);

        Gtk.ScrolledWindow scroll = new Gtk.ScrolledWindow(null, null);
        scroll.set_policy(Gtk.PolicyType.AUTOMATIC, Gtk.PolicyType.AUTOMATIC);
        scroll.set_shadow_type(Gtk.ShadowType.IN);
        scroll.set_size_request(680, 300);
        scroll.add(report_view);
        content.pack_start(scroll, true, true, 0);

        Gtk.Label issue_note = new Gtk.Label(
            _("Gitea and GitHub issues are public. The full report is copied when you use " +
            "either issue button; review the issue before submitting it."));
        issue_note.set_line_wrap(true);
        issue_note.set_max_width_chars(78);
        issue_note.set_alignment(0, 0.5f);
        content.pack_start(issue_note, false, false, 0);

        status_label = new Gtk.Label("");
        status_label.set_ellipsize(Pango.EllipsizeMode.END);
        status_label.set_alignment(0, 0.5f);
        content.pack_start(status_label, false, false, 0);

        response.connect(on_response);
        show_all();
    }

    private string collect_report() {
        Gtk.TextBuffer buffer = report_view.get_buffer();
        Gtk.TextIter start;
        Gtk.TextIter end;
        buffer.get_start_iter(out start);
        buffer.get_end_iter(out end);
        string text = buffer.get_text(start, end, false);

        string description = description_entry.get_text().strip();
        if (description != "")
            text += "\n\nWhat the user was doing:\n%s\n".printf(description);

        return text;
    }

    private void copy_to_clipboard(string text) {
        Gtk.Clipboard clipboard = Gtk.Clipboard.get(Gdk.SELECTION_CLIPBOARD);
        clipboard.set_text(text, -1);
    }

    public void run_dialog() {
        while (!closed)
            Gtk.main();
    }

    private void open_issue_page(string service_name, bool gitea) {
        string text = collect_report();
        copy_to_clipboard(text);

        bool full_report = false;
        string url;
        if (gitea)
            url = CrashReport.make_gitea_url(text, Resources.APP_VERSION, out full_report);
        else
            url = CrashReport.make_github_url(text, Resources.APP_VERSION, out full_report);

        try {
            AppInfo.launch_default_for_uri(url, null);
            if (full_report) {
                status_label.set_text(
                    _("%s opened with this report. Review it before submitting; issues are public.").printf(
                    service_name));
            } else {
                status_label.set_text(
                    _("%s opened. The full report was copied; paste it into the issue.").printf(
                    service_name));
            }
        } catch (Error err) {
            status_label.set_text(
                _("Could not open a browser. The report was copied; open the %s issues page manually.").printf(
                service_name));
        }
    }

    private void on_response(int response_id) {
        if (response_id == Gtk.ResponseType.CLOSE
            || response_id == Gtk.ResponseType.DELETE_EVENT) {
            closed = true;
            Gtk.main_quit();
            return;
        }

        if (response_id == RESPONSE_COPY) {
            copy_to_clipboard(collect_report());
            status_label.set_text(
                _("Report copied. Paste it before closing this window."));
        } else if (response_id == RESPONSE_GITEA) {
            open_issue_page("Gitea", true);
        } else if (response_id == RESPONSE_GITHUB) {
            open_issue_page("GitHub", false);
        }
    }
}

/**
 * Runtime side of the temporary, opt-in crash reporter.  Consent and reports
 * live in a private directory beside the library, outside settings.ini and
 * backups.  Nothing in this class uploads anything.
 */
public class CrashReporter : Object {
    private const string CONSENT_FILE = "consent";
    private const string REPORTS_DIR = "reports";
    private const int MAX_STORED_REPORTS = 3;
    private const int MAX_REPORT_AGE_SECONDS = 7 * 24 * 60 * 60;

    private static bool watcher_active = false;
    private static string watcher_trace_path = "";
    private static string watcher_fatal_path = "";

    public static void install_signal_handlers() {
        shotbetter_install_crash_handlers();
    }

    private static string get_base_path() {
        return AppDirs.get_data_dir().get_child("crash").get_path();
    }

    private static string get_reports_path() {
        return Path.build_filename(get_base_path(), REPORTS_DIR);
    }

    private static bool ensure_private_dir(string path) {
        try {
            DirUtils.create_with_parents(path, 0700);
            FileUtils.chmod(path, 0700);
        } catch (Error err) {
            warning("Crash reporter: unable to prepare its private directory");
            return false;
        }

        return true;
    }

    private static string? read_file(string path) {
        try {
            string contents;
            FileUtils.get_contents(path, out contents);
            return contents;
        } catch (Error err) {
            return null;
        }
    }

    private static void remove_file(string path) {
        if (path != "")
            FileUtils.unlink(path);
    }

    public static CrashReport.Consent get_consent() {
        string? contents = read_file(Path.build_filename(get_base_path(), CONSENT_FILE));
        return CrashReport.parse_consent(contents);
    }

    public static bool consent_needed() {
        return get_consent() == CrashReport.Consent.UNDECIDED;
    }

    public static bool is_enabled() {
        return get_consent() == CrashReport.Consent.ENABLED;
    }

    public static void set_consent(CrashReport.Consent consent) {
        string dir = get_base_path();
        if (!ensure_private_dir(dir))
            return;

        string path = Path.build_filename(dir, CONSENT_FILE);
        if (consent == CrashReport.Consent.UNDECIDED) {
            FileUtils.unlink(path);
            return;
        }

        try {
            string value = CrashReport.consent_value(consent) + "\n";
            FileUtils.set_contents_full(path, value, value.length,
                FileSetContentsFlags.CONSISTENT, 0600);
        } catch (Error err) {
            warning("Crash reporter: unable to save the crash-report preference");
        }
    }

    /**
     * Shows the one-time consent prompt.  Closing the window leaves the choice
     * undecided; it never enables reporting on its own.
     */
    public static CrashReport.Consent ask_for_consent(Gtk.Window? parent) {
        Gtk.Dialog dialog = new Gtk.Dialog();
        if (parent != null) {
            dialog.set_transient_for(parent);
            dialog.set_modal(true);
            dialog.set_destroy_with_parent(true);
        }
        dialog.set_title(_("Crash Reports"));
        dialog.add_button(_("_No Thanks"), Gtk.ResponseType.NO);
        dialog.add_button(_("_Enable Crash Reports"), Gtk.ResponseType.YES);
        dialog.set_default_response(Gtk.ResponseType.NO);
        dialog.set_default_size(560, -1);

        Gtk.VBox content = dialog.get_content_area() as Gtk.VBox;
        content.set_spacing(10);
        content.set_border_width(14);
        content.set_size_request(520, -1);

        Gtk.Label heading = new Gtk.Label(null);
        heading.set_markup("<b><big>%s</big></b>".printf(
            Markup.escape_text(_("Help improve Shotbetter during testing"))));
        heading.set_alignment(0, 0.5f);
        content.pack_start(heading, false, false, 0);

        // Keep the lines short explicitly: GTK2's wrapped-label geometry can
        // clip this dialog on themes with wider fonts.
        Gtk.Label description = new Gtk.Label(
            _("Crash reports stay on this computer. Nothing is uploaded automatically.\n\n" +
            "If Shotbetter crashes, it will show you the details and let you\n" +
            "copy them or prepare a GitHub issue. Reports contain the Shotbetter\n" +
            "version, the crash trace and recent privacy-filtered log messages.\n" +
            "They do not include photos, search text or library paths.\n\n" +
            "You can change this at any time in Edit > Preferences > Miscellaneous."));
        description.set_alignment(0, 0.5f);
        content.pack_start(description, false, false, 0);

        dialog.show_all();
        CrashReport.Consent result = CrashReport.Consent.UNDECIDED;
        int response = dialog.run();
        if (response == Gtk.ResponseType.YES)
            result = CrashReport.Consent.ENABLED;
        else if (response == Gtk.ResponseType.NO)
            result = CrashReport.Consent.DISABLED;
        dialog.destroy();

        return result;
    }

    public static bool start_if_enabled(string mode) {
        if (!is_enabled())
            return false;

        return start_monitor(mode);
    }

    public static void set_enabled(bool enabled, string mode) {
        if (enabled) {
            set_consent(CrashReport.Consent.ENABLED);
            start_monitor(mode);
        } else {
            set_consent(CrashReport.Consent.DISABLED);
            stop_monitor();
            delete_all_reports();
        }
    }

    /**
     * Starts the sleeping watcher process.  It is the same executable in a
     * hidden mode, and does not acquire the library lock or open the database.
     */
    public static bool start_monitor(string mode) {
        if (watcher_active || !is_enabled())
            return false;

        string base_dir = get_base_path();
        if (!ensure_private_dir(base_dir) || !ensure_private_dir(get_reports_path()))
            return false;

        string executable;
        try {
            executable = FileUtils.read_link("/proc/self/exe");
        } catch (Error err) {
            warning("Crash reporter: unable to locate the running executable");
            return false;
        }

        int pid = (int) Posix.getpid();
        time_t now = time_t();
        int stamp = (int) now;
        watcher_trace_path = Path.build_filename(base_dir,
            "current-%d-%d.trace".printf(stamp, pid));
        watcher_fatal_path = Path.build_filename(base_dir,
            "current-%d-%d.fatal".printf(stamp, pid));

        string log_path = "";
        int64 log_offset = -1;
        if (Debug.get_active_log_file() != null && Debug.is_privacy_filter_enabled()) {
            log_path = Debug.get_active_log_file().get_path();
            log_offset = Debug.get_session_log_offset();
        }

        string[] envp = {};
        foreach (string name in Environment.list_variables()) {
            if (name.has_prefix("SHOTBETTER_CRASH_WATCH_"))
                continue;
            string? value = Environment.get_variable(name);
            if (value != null)
                envp += name + "=" + value;
        }
        envp += "SHOTBETTER_CRASH_WATCH_DIR=" + base_dir;
        envp += "SHOTBETTER_CRASH_WATCH_MODE=" + mode;
        envp += "SHOTBETTER_CRASH_WATCH_LOG=" + log_path;
        envp += "SHOTBETTER_CRASH_WATCH_OFFSET=" + log_offset.to_string();
        envp += "SHOTBETTER_CRASH_WATCH_TRACE=" + watcher_trace_path;
        envp += "SHOTBETTER_CRASH_WATCH_FATAL=" + watcher_fatal_path;

        string[] argv = { executable, "--crash-watch" };
        int input_fd = -1;
        Pid child_pid;
        try {
            Process.spawn_async_with_pipes(null, argv, envp, 0, null,
                out child_pid, out input_fd, null, null);
        } catch (Error err) {
            warning("Crash reporter: unable to start the watcher: %s", err.message);
            return false;
        }

        if (input_fd < 0) {
            warning("Crash reporter: watcher did not provide a control pipe");
            return false;
        }

        watcher_active = true;
        shotbetter_crash_set_channel(input_fd);
        shotbetter_crash_set_trace_path(watcher_trace_path);
        debug("Crash reporter: watching for crashes (%s)", mode);

        return true;
    }

    /**
     * Sends a handled fatal error to the live watcher.  Returns true only when
     * the watcher accepted it; otherwise the caller should keep showing its
     * normal error dialog.
     */
    public static bool report_fatal(string message) {
        if (!watcher_active || watcher_fatal_path == "")
            return false;

        string sanitized = LogPrivacy.sanitize(message);
        try {
            FileUtils.set_contents_full(watcher_fatal_path, sanitized, sanitized.length,
                FileSetContentsFlags.CONSISTENT, 0600);
        } catch (Error err) {
            warning("Crash reporter: unable to prepare the fatal-error report");
            return false;
        }

        shotbetter_crash_send("FATAL\n");
        shotbetter_crash_close_channel();
        shotbetter_crash_set_trace_path("");
        watcher_active = false;
        watcher_trace_path = "";
        watcher_fatal_path = "";

        return true;
    }

    private static void stop_monitor() {
        if (watcher_active) {
            shotbetter_crash_send("DISABLE\n");
            shotbetter_crash_close_channel();
            shotbetter_crash_set_trace_path("");
            watcher_active = false;
            watcher_trace_path = "";
            watcher_fatal_path = "";
        }
    }

    /**
     * Called on a normal application exit.  The watcher sees CLEAN and exits
     * without showing anything; a hard kill sends no record at all.
     */
    public static void shutdown() {
        if (!watcher_active)
            return;

        shotbetter_crash_send("CLEAN\n");
        shotbetter_crash_close_channel();
        shotbetter_crash_set_trace_path("");
        watcher_active = false;
        watcher_trace_path = "";
        watcher_fatal_path = "";
    }

    private static int compare_report_files(File a, File b) {
        try {
            FileInfo ai = a.query_info(FileAttribute.TIME_MODIFIED,
                FileQueryInfoFlags.NONE, null);
            FileInfo bi = b.query_info(FileAttribute.TIME_MODIFIED,
                FileQueryInfoFlags.NONE, null);
            int64 am = (int64) ai.get_modification_time().tv_sec;
            int64 bm = (int64) bi.get_modification_time().tv_sec;
            if (am < bm)
                return -1;
            if (am > bm)
                return 1;
        } catch (Error err) {
        }

        return strcmp(a.get_path(), b.get_path());
    }

    private static void sort_report_files(Gee.ArrayList<File> files) {
        for (int i = 1; i < files.size; i++) {
            File current = files[i];
            int j = i - 1;
            while (j >= 0 && compare_report_files(files[j], current) > 0) {
                files[j + 1] = files[j];
                j--;
            }
            files[j + 1] = current;
        }
    }

    private static Gee.ArrayList<File> list_report_files(string reports_path) {
        Gee.ArrayList<File> files = new Gee.ArrayList<File>();
        File dir = File.new_for_path(reports_path);
        try {
            FileEnumerator enumerator = dir.enumerate_children(
                FileAttribute.STANDARD_NAME, FileQueryInfoFlags.NONE, null);
            FileInfo? info;
            while ((info = enumerator.next_file(null)) != null) {
                string name = info.get_name();
                if (info.get_file_type() == FileType.REGULAR && name.has_suffix(".report"))
                    files.add(dir.get_child(name));
            }
            enumerator.close(null);
        } catch (Error err) {
        }

        return files;
    }

    private static void prune_reports(string reports_path) {
        Gee.ArrayList<File> files = list_report_files(reports_path);
        sort_report_files(files);
        int64 now = (int64) time_t();

        for (int i = 0; i < files.size; i++) {
            bool too_old = false;
            string path = files[i].get_path();
            try {
                FileInfo info = files[i].query_info(FileAttribute.TIME_MODIFIED,
                    FileQueryInfoFlags.NONE, null);
                int64 modified = (int64) info.get_modification_time().tv_sec;
                too_old = (now - modified) > MAX_REPORT_AGE_SECONDS;
            } catch (Error err) {
            }

            if (too_old || i < files.size - MAX_STORED_REPORTS)
                FileUtils.unlink(path);
        }
    }

    private static File? persist_report(string base_path, string report) {
        string reports_path = Path.build_filename(base_path, REPORTS_DIR);
        if (!ensure_private_dir(reports_path))
            return null;

        time_t now = time_t();
        string path = Path.build_filename(reports_path,
            "crash-%d-%d.report".printf((int) now, (int) Posix.getpid()));
        try {
            FileUtils.set_contents_full(path, report, report.length,
                FileSetContentsFlags.CONSISTENT, 0600);
        } catch (Error err) {
            warning("Crash reporter: unable to save the crash report");
            return null;
        }

        prune_reports(reports_path);
        return File.new_for_path(path);
    }

    private static bool pid_is_alive(int pid) {
        if (pid <= 0)
            return false;

        return File.new_for_path("/proc/%d".printf(pid)).query_exists(null);
    }

    /**
     * A claimed report is named *.showing-PID while its dialog is open, so a
     * second launch does not show it again.  If the reporter process is gone,
     * put the report back for the next launch.
     */
    private static void recover_stale_claims(string reports_path) {
        File dir = File.new_for_path(reports_path);
        try {
            FileEnumerator enumerator = dir.enumerate_children(
                FileAttribute.STANDARD_NAME, FileQueryInfoFlags.NONE, null);
            FileInfo? info;
            while ((info = enumerator.next_file(null)) != null) {
                if (info.get_file_type() != FileType.REGULAR)
                    continue;
                string name = info.get_name();
                int index = name.index_of(".showing-");
                if (index < 0)
                    continue;

                string suffix = name.substring(index + ".showing-".length);
                int pid = int.parse(suffix);
                if (pid_is_alive(pid))
                    continue;

                string original = name.substring(0, index);
                FileUtils.rename(dir.get_child(name).get_path(),
                    dir.get_child(original).get_path());
            }
            enumerator.close(null);
        } catch (Error err) {
        }
    }

    private static void show_report_file(File file, Gtk.Window? parent) {
        string original_path = file.get_path();
        string claimed_path = original_path + ".showing-%d".printf((int) Posix.getpid());
        if (FileUtils.rename(original_path, claimed_path) != 0)
            return;

        string? report = read_file(claimed_path);
        if (report == null || report.strip() == "") {
            FileUtils.unlink(claimed_path);
            return;
        }

        CrashReportDialog dialog = new CrashReportDialog(parent, report);
        dialog.run_dialog();
        dialog.destroy();
        FileUtils.unlink(claimed_path);
    }

    /**
     * Shows reports left by a crash that the live watcher could not present
     * (early startup, no display at crash time, or a dead reporter process).
     */
    public static void show_pending_reports(Gtk.Window? parent) {
        if (!is_enabled())
            return;

        string reports_path = get_reports_path();
        if (!ensure_private_dir(reports_path))
            return;
        recover_stale_claims(reports_path);

        Gee.ArrayList<File> files = list_report_files(reports_path);
        sort_report_files(files);
        foreach (File file in files)
            show_report_file(file, parent);

        prune_reports(reports_path);
    }

    public static void delete_all_reports() {
        string reports_path = get_reports_path();
        Gee.ArrayList<File> files = list_report_files(reports_path);
        foreach (File file in files)
            FileUtils.unlink(file.get_path());

        // Also remove claims (including a report whose dialog was interrupted)
        // and per-session trace files.  None are needed once reporting is off.
        File dir = File.new_for_path(reports_path);
        try {
            FileEnumerator enumerator = dir.enumerate_children(
                FileAttribute.STANDARD_NAME, FileQueryInfoFlags.NONE, null);
            FileInfo? info;
            while ((info = enumerator.next_file(null)) != null) {
                if (info.get_file_type() == FileType.REGULAR)
                    FileUtils.unlink(dir.get_child(info.get_name()).get_path());
            }
            enumerator.close(null);
        } catch (Error err) {
        }

        File base_file = File.new_for_path(get_base_path());
        try {
            FileEnumerator enumerator = base_file.enumerate_children(
                FileAttribute.STANDARD_NAME, FileQueryInfoFlags.NONE, null);
            FileInfo? info;
            while ((info = enumerator.next_file(null)) != null) {
                string name = info.get_name();
                if (info.get_file_type() == FileType.REGULAR &&
                    (name.has_suffix(".trace") || name.has_suffix(".fatal"))) {
                    FileUtils.unlink(base_file.get_child(name).get_path());
                }
            }
            enumerator.close(null);
        } catch (Error err) {
        }
    }

    private static string env_value(string name) {
        string? value = Environment.get_variable(name);
        return (value != null) ? value : "";
    }

    private static string display_mode(string mode) {
        if (mode == "editor")
            return "Photo editor";
        return "Library";
    }

    private static string current_os_name() {
        string? pretty = Environment.get_os_info("PRETTY_NAME");
        if (pretty != null && pretty.strip() != "")
            return pretty.strip();
        string? name = Environment.get_os_info("NAME");
        return (name != null && name.strip() != "") ? name.strip() : "Unknown";
    }

    private static string? read_log_tail(string log_path, string offset_text) {
        if (log_path == "")
            return null;

        string? contents = read_file(log_path);
        if (contents == null)
            return null;

        int64 offset = 0;
        if (offset_text != "")
            offset = int64.parse(offset_text);
        if (offset > 0) {
            if (offset >= contents.length)
                return "";
            contents = contents.substring((long) offset);
        }

        return LogPrivacy.sanitize(CrashReport.tail(contents));
    }

    private static string? read_optional_sanitized(string path) {
        if (path == "")
            return null;
        string? contents = read_file(path);
        if (contents == null || contents.strip() == "")
            return null;

        return LogPrivacy.sanitize(contents);
    }

    private static void cleanup_watch_temp(string trace_path, string fatal_path) {
        remove_file(trace_path);
        remove_file(fatal_path);
    }

    private static string? build_watcher_report(string record) {
        string failure;
        string? fatal_message = null;
        string? trace = null;

        if (record.has_prefix("CRASH ")) {
            int signal = int.parse(record.substring("CRASH ".length).strip());
            failure = CrashReport.format_signal(signal);
            trace = read_optional_sanitized(env_value("SHOTBETTER_CRASH_WATCH_TRACE"));
        } else if (record == "FATAL") {
            failure = "handled fatal error";
            fatal_message = read_optional_sanitized(env_value("SHOTBETTER_CRASH_WATCH_FATAL"));
            trace = read_optional_sanitized(env_value("SHOTBETTER_CRASH_WATCH_TRACE"));
        } else {
            return null;
        }

        string when = new DateTime.now_local().format("%Y-%m-%d %H:%M:%S");
        string? log_tail = read_log_tail(env_value("SHOTBETTER_CRASH_WATCH_LOG"),
            env_value("SHOTBETTER_CRASH_WATCH_OFFSET"));

        return CrashReport.format_report(Resources.APP_VERSION,
            display_mode(env_value("SHOTBETTER_CRASH_WATCH_MODE")), when,
            current_os_name(), failure, fatal_message, trace, log_tail);
    }

    private static string read_watcher_record() {
        string last = "";
        try {
            DataInputStream input = new DataInputStream(new UnixInputStream(0, false));
            while (true) {
                string? line = input.read_line_utf8(null);
                if (line == null)
                    break;
                string cleaned = line.strip();
                if (cleaned != "")
                    last = cleaned;
            }
        } catch (Error err) {
        }

        return last;
    }

    /**
     * Hidden --crash-watch mode.  It blocks on the parent's control pipe, and
     * only initialises a dialog after the parent has actually crashed.
     */
    public static void run_watcher_mode() {
        // Detach from the launching terminal and close inherited stdout/stderr
        // so a crashed app does not leave a shell pipeline waiting on us.
        Posix.setsid();
        int devnull = Posix.open("/dev/null", Posix.O_RDWR);
        if (devnull >= 0) {
            Posix.dup2(devnull, 1);
            Posix.dup2(devnull, 2);
            if (devnull > 2)
                Posix.close(devnull);
        }

        string watch_dir = env_value("SHOTBETTER_CRASH_WATCH_DIR");
        if (watch_dir == "")
            return;

        string trace_path = env_value("SHOTBETTER_CRASH_WATCH_TRACE");
        string fatal_path = env_value("SHOTBETTER_CRASH_WATCH_FATAL");
        string record = read_watcher_record();

        string? report = build_watcher_report(record);
        cleanup_watch_temp(trace_path, fatal_path);
        if (report == null)
            return;

        File? file = persist_report(watch_dir, report);
        if (file != null)
            show_report_file(file, null);
    }
}
