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
 * Pure formatting and consent helpers for the temporary opt-in crash reporter.
 * Nothing here touches the disk, the network or GTK, so it can be unit tested
 * without a display or a library.
 */
public class CrashReport : Object {
    public const string GITHUB_ISSUES_URL = "https://github.com/Laki2128/shotbetter/issues";
    public const string GITHUB_NEW_ISSUE_URL = GITHUB_ISSUES_URL + "/new";
    public const string GITEA_ISSUES_URL = "https://git.lakiweb.net/laki/shotbetter/issues";
    public const string GITEA_NEW_ISSUE_URL = GITEA_ISSUES_URL + "/new";
    public const string CONSENT_VALUE_ENABLED = "enabled";
    public const string CONSENT_VALUE_DISABLED = "disabled";
    public const string CONSENT_VALUE_UNDECIDED = "";

    public const int MAX_LOG_LINES = 80;
    public const int MAX_LOG_BYTES = 16384;
    public const long MAX_ISSUE_URL_LENGTH = 6000;

    public enum Consent {
        UNDECIDED,
        ENABLED,
        DISABLED
    }

    public static Consent parse_consent(string? value) {
        if (value == null)
            return Consent.UNDECIDED;

        string cleaned = value.strip().down();
        if (cleaned == CONSENT_VALUE_ENABLED)
            return Consent.ENABLED;
        if (cleaned == CONSENT_VALUE_DISABLED)
            return Consent.DISABLED;

        return Consent.UNDECIDED;
    }

    public static string consent_value(Consent consent) {
        switch (consent) {
            case Consent.ENABLED:
                return CONSENT_VALUE_ENABLED;
            case Consent.DISABLED:
                return CONSENT_VALUE_DISABLED;
            default:
                return CONSENT_VALUE_UNDECIDED;
        }
    }

    public static string signal_name(int signal) {
        switch (signal) {
            case 4:
                return "SIGILL";
            case 5:
                return "SIGTRAP";
            case 6:
                return "SIGABRT";
            case 7:
                return "SIGBUS";
            case 8:
                return "SIGFPE";
            case 11:
                return "SIGSEGV";
            default:
                return "signal %d".printf(signal);
        }
    }

    public static string format_signal(int signal) {
        string name = signal_name(signal);
        if (name.has_prefix("SIG"))
            return "%s (%d)".printf(name, signal);

        return name;
    }

    /**
     * Keeps the last max_lines lines and at most max_bytes bytes of a log
     * string.  The result may start after a partial line abandoned at the
     * start, but never cuts a line on the right.
     */
    public static string tail(string text, int max_lines = MAX_LOG_LINES,
        int max_bytes = MAX_LOG_BYTES) {
        if (text == "")
            return text;

        string result = text;
        if (max_bytes > 0 && result.length > max_bytes) {
            int start = result.length - max_bytes;
            int newline = result.index_of_char('\n', start);
            if (newline >= 0 && newline + 1 <= result.length)
                start = newline + 1;
            result = result.substring(start);
        }

        if (max_lines <= 0)
            return result;

        int newlines = 0;
        for (int i = 0; i < result.length; i++) {
            if (result[i] == '\n')
                newlines++;
        }

        // A trailing newline does not introduce another visible line.
        int visible_lines = newlines + ((result.length > 0 && !result.has_suffix("\n")) ? 1 : 0);
        if (visible_lines <= max_lines)
            return result;

        int to_skip = visible_lines - max_lines;
        int skipped = 0;
        int pos = 0;
        while (pos < result.length && skipped < to_skip) {
            if (result[pos] == '\n')
                skipped++;
            pos++;
        }

        return result.substring(pos);
    }

    public static string percent_encode(string text) {
        const string hex = "0123456789ABCDEF";
        StringBuilder builder = new StringBuilder();
        uint8[] bytes = text.data;
        for (int i = 0; i < bytes.length; i++) {
            uint8 c = bytes[i];
            bool unreserved = (c >= 'A' && c <= 'Z') || (c >= 'a' && c <= 'z')
                || (c >= '0' && c <= '9') || c == '-' || c == '_' || c == '.' || c == '~';
            if (unreserved) {
                builder.append_c((char) c);
            } else {
                builder.append_c('%');
                builder.append_c(hex[c >> 4]);
                builder.append_c(hex[c & 0x0f]);
            }
        }

        return builder.str;
    }

    private static string report_excerpt(string report, int max_chars) {
        if (report.length <= max_chars)
            return report;

        string excerpt = report.substring(0, max_chars);
        int newline = excerpt.last_index_of_char('\n');
        if (newline > 0)
            excerpt = excerpt.substring(0, newline);

        return excerpt;
    }

    /**
     * Builds a "new issue" URL for a tracker that accepts title and body query
     * parameters.  When the full report would make the URL too long, the link
     * carries an excerpt and tells the user to paste the full text that the
     * dialog copied to the clipboard.
     */
    public static string make_issue_url(string new_issue_url, string report, string version,
        out bool full_report_included, long max_url_length = MAX_ISSUE_URL_LENGTH) {
        string title = "Crash report: Shotbetter %s".printf(version);
        string prefix = new_issue_url + "?title=" + percent_encode(title) + "&body=";
        string full_url = prefix + percent_encode(report);
        if (max_url_length <= 0 || (long) full_url.length <= max_url_length) {
            full_report_included = true;
            return full_url;
        }

        full_report_included = false;
        string notice = "\n\n[The full report was copied to the clipboard. " +
            "Paste it below before submitting.]";
        string excerpt = report_excerpt(report, 500);
        string shortened_url = prefix + percent_encode(excerpt + notice);
        if (max_url_length <= 0 || (long) shortened_url.length <= max_url_length)
            return shortened_url;

        string minimal = "Shotbetter crashed.\n" +
            "The full report was copied to the clipboard; paste it below.";
        return prefix + percent_encode(minimal);
    }

    public static string make_github_url(string report, string version,
        out bool full_report_included, long max_url_length = MAX_ISSUE_URL_LENGTH) {
        return make_issue_url(GITHUB_NEW_ISSUE_URL, report, version,
            out full_report_included, max_url_length);
    }

    public static string make_gitea_url(string report, string version,
        out bool full_report_included, long max_url_length = MAX_ISSUE_URL_LENGTH) {
        return make_issue_url(GITEA_NEW_ISSUE_URL, report, version,
            out full_report_included, max_url_length);
    }

    /**
     * Formats the report shown in the crash dialog.  Callers are responsible
     * for sanitising every field; fatal_message may be null and log_tail may
     * be null when the session log is deliberately omitted.
     */
    public static string format_report(string version, string mode, string when,
        string os, string? failure, string? fatal_message, string? trace,
        string? log_tail) {
        StringBuilder report = new StringBuilder();
        report.append("Shotbetter crash report\n");
        report.append("========================\n\n");
        report.append("Version: %s\n".printf(version));
        report.append("Mode: %s\n".printf(mode));
        report.append("Time: %s\n".printf(when));
        report.append("System: %s\n".printf(os));
        report.append("Failure: %s\n".printf(failure ?? "unknown"));

        if (fatal_message != null && fatal_message.strip() != "") {
            report.append("\nFatal error:\n");
            report.append(fatal_message.strip());
            report.append("\n");
        }

        report.append("\nCrash trace:\n");
        if (trace != null && trace.strip() != "") {
            report.append(trace.strip());
            report.append("\n");
        } else {
            report.append("(no native trace was captured)\n");
        }

        report.append("\nRecent log (privacy-filtered, this session only):\n");
        if (log_tail == null) {
            report.append("(omitted: file logging was unavailable or privacy filtering was disabled)\n");
        } else if (log_tail.strip() == "") {
            report.append("(no messages)\n");
        } else {
            report.append(log_tail);
            if (!log_tail.has_suffix("\n"))
                report.append("\n");
        }

        report.append("\nThis report was generated locally. Nothing has been sent.\n");
        return report.str;
    }
}
