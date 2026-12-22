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

namespace Debug {
    private const LogLevelFlags DEFAULT_LOG_MASK =
        LogLevelFlags.LEVEL_ERROR |
        LogLevelFlags.LEVEL_CRITICAL |
        LogLevelFlags.LEVEL_WARNING |
        LogLevelFlags.LEVEL_MESSAGE;
    
    public const string VIEWER_PREFIX = "V";
    public const string LIBRARY_PREFIX = "L";
    
    // Ideally, there would be a LogLevelFlags.NONE constant to use as
    // empty value but failing that, 0 works as well
    private LogLevelFlags log_mask = 0;
    private string log_app_version_prefix;
    // log_file_stream is the canonical reference to the file stream (and owns
    // it), while log_out and log_err are indirections that can point to
    // log_file_stream or stdout and stderr respectively
    private unowned FileStream log_out = null;
    private unowned FileStream log_err = null;
    private FileStream log_file_stream = null;
    private File? active_log_file = null;
    private bool privacy_filter_enabled = true;
    private int64 session_log_offset = -1;

    private const string PRIVACY_MARKER_SUFFIX = ".privacy";
    private const string UNSAFE_MARKER = "unsafe";

    private static bool log_has_current_privacy_marker(File log_file) {
        File marker = log_file.get_parent().get_child(log_file.get_basename() + PRIVACY_MARKER_SUFFIX);
        try {
            string contents;
            if (!FileUtils.get_contents(marker.get_path(), out contents))
                return false;

            return contents.strip() == LogPrivacy.PRIVACY_VERSION;
        } catch (Error err) {
            return false;
        }
    }

    private static void set_log_privacy_marker(File log_file, string value) {
        File marker = log_file.get_parent().get_child(log_file.get_basename() + PRIVACY_MARKER_SUFFIX);
        try {
            FileUtils.set_contents(marker.get_path(), value);
        } catch (Error err) {
            // Logging is about to start; a missing marker only costs a log reset next run.
        }
    }
    
    public static void init(string app_version_prefix) {
        log_app_version_prefix = app_version_prefix;
        
        // default to stdout/stderr if file cannot be opened or console is specified
        log_out = stdout;
        log_err = stderr;
        
        string log_file_error_msg = null;
        
        // SHOTBETTER_LOG_UNSAFE is a local development escape hatch.  Normal
        // runs always pass messages through LogPrivacy before writing them.
        privacy_filter_enabled = (Environment.get_variable("SHOTBETTER_LOG_UNSAFE") == null);

        // logging to disk is currently off for viewer more; see http://trac.yorba.org/ticket/2078
        File? log_file = (log_app_version_prefix == LIBRARY_PREFIX) ? AppDirs.get_log_file() : null;
        if(log_file != null) {
            File log_dir = log_file.get_parent();
            try {
                if (log_dir.query_exists(null) == false) {
                    if (!log_dir.make_directory_with_parents(null)) {
                        log_file_error_msg = "Unable to create data directory %s".printf(log_dir.get_path());
                    }
                } 
            } catch (Error err) {
                log_file_error_msg = err.message;
            }
            // A log written before privacy filtering, or by a run with
            // SHOTBETTER_LOG_UNSAFE, must not be appended to or submitted by
            // mistake.  Start it fresh once; within a safe version we keep
            // appending so earlier crashes remain available.
            if (!log_has_current_privacy_marker(log_file) && log_file.query_exists()) {
                try {
                    FileUtils.set_contents(log_file.get_path(), "");
                } catch (Error err) {
                    log_file_error_msg = "Unable to reset private log file: %s".printf(err.message);
                }
            }

            // Append rather than truncate.  A second instance used to wipe the
            // first instance's crash log before it noticed that another copy
            // was already running.
            log_file_stream = FileStream.open(log_file.get_path(), "a");
            if(log_file_stream != null) {
                log_out = log_file_stream;
                log_err = log_file_stream;
                active_log_file = log_file;
                try {
                    FileUtils.chmod(log_file.get_path(), 0600);
                } catch (Error err) {
                    // The log is still usable if permissions cannot be tightened.
                }
                set_log_privacy_marker(log_file,
                    privacy_filter_enabled ? LogPrivacy.PRIVACY_VERSION : UNSAFE_MARKER);
                try {
                    FileInfo info = log_file.query_info(FileAttribute.STANDARD_SIZE,
                        FileQueryInfoFlags.NONE, null);
                    session_log_offset = info.get_size();
                } catch (Error err) {
                    session_log_offset = -1;
                }
            } else {
                log_file_error_msg = "Unable to open or create log file %s".printf(log_file.get_path());
            }
        }
        
        if (Environment.get_variable("SHOTBETTER_LOG") != null) {
            log_mask = LogLevelFlags.LEVEL_MASK;
        } else {
            log_mask = ((Environment.get_variable("SHOTBETTER_INFO") != null) ?
                log_mask | LogLevelFlags.LEVEL_INFO :
                log_mask);
            log_mask = ((Environment.get_variable("SHOTBETTER_DEBUG") != null) ?
                log_mask | LogLevelFlags.LEVEL_DEBUG :
                log_mask);
            log_mask = ((Environment.get_variable("SHOTBETTER_MESSAGE") != null) ?
                log_mask | LogLevelFlags.LEVEL_MESSAGE :
                log_mask);
            log_mask = ((Environment.get_variable("SHOTBETTER_WARNING") != null) ?
                log_mask | LogLevelFlags.LEVEL_WARNING :
                log_mask);
            log_mask = ((Environment.get_variable("SHOTBETTER_CRITICAL") != null) ?
                log_mask | LogLevelFlags.LEVEL_CRITICAL :
                log_mask);
        }

        Log.set_handler(null, LogLevelFlags.LEVEL_INFO, info_handler);
        Log.set_handler(null, LogLevelFlags.LEVEL_DEBUG, debug_handler);
        Log.set_handler(null, LogLevelFlags.LEVEL_MESSAGE, message_handler);
        Log.set_handler(null, LogLevelFlags.LEVEL_WARNING, warning_handler);
        Log.set_handler(null, LogLevelFlags.LEVEL_CRITICAL, critical_handler);
        Log.set_handler(null, LogLevelFlags.LEVEL_ERROR, error_handler);
        // GLib libraries log under their own domains (GLib-GObject, Gdk, ...),
        // which bypass the default-domain handlers above.  Route them through
        // the same privacy-filtered handlers so fatal GLib errors reach the
        // support log and crash reporter instead of only stderr.
        Log.set_default_handler(default_log_handler);
        
        if(log_mask == 0 && log_file != null) {
            // if the log mask is still 0 and we have a log file, set the
            // mask to the default
            log_mask = DEFAULT_LOG_MASK;
        }

        // Fatal assertions are logged at ERROR level; always keep those in the
        // log so a crash leaves something behind to inspect.
        log_mask |= LogLevelFlags.LEVEL_ERROR;
        
        if (log_file != null) {
            Environment.set_variable("SHOTBETTER_CRASH_LOG", log_file.get_path(), true);
        }

        if(log_file_error_msg != null) {
            warning("%s", log_file_error_msg);
        }
    }
    
    public static void terminate() {
    }

    public static void flush() {
        if (log_file_stream != null)
            log_file_stream.flush();
    }

    public static File? get_active_log_file() {
        return active_log_file;
    }

    // Byte offset where this run started appending to the support log, or -1
    // when no file is being written.  The crash reporter uses it so a report
    // contains only the current session's messages.
    public static int64 get_session_log_offset() {
        return session_log_offset;
    }

    public static bool is_privacy_filter_enabled() {
        return privacy_filter_enabled;
    }
    
    private bool is_enabled(LogLevelFlags flag) {
        return ((log_mask & flag) > 0);
    }
    
    private string filter_message(string message) {
        return privacy_filter_enabled ? LogPrivacy.sanitize(message) : message;
    }

    private void log(FileStream stream, string prefix, string message) {
        time_t now = time_t();
        stream.printf("%s %d %s [%s] %s\n",
            log_app_version_prefix,
            Posix.getpid(),
            Time.local(now).to_string(),
            prefix,
            filter_message(message)
        );
        stream.flush();
    }
    
    private void info_handler(string? domain, LogLevelFlags flags, string message) {
        if (is_enabled(LogLevelFlags.LEVEL_INFO))
            log(log_out, "INF", message);
    }
    
    private void debug_handler(string? domain, LogLevelFlags flags, string message) {
        if (is_enabled(LogLevelFlags.LEVEL_DEBUG))
            log(log_out, "DBG", message);
    }
    
    private void message_handler(string? domain, LogLevelFlags flags, string message) {
        if (is_enabled(LogLevelFlags.LEVEL_MESSAGE))
            log(log_err, "MSG", message);
    }

    private void warning_handler(string? domain, LogLevelFlags flags, string message) {
        if (is_enabled(LogLevelFlags.LEVEL_WARNING))
            log(log_err, "WRN", message);
    }

    private void critical_handler(string? domain, LogLevelFlags flags, string message) {
        if (is_enabled(LogLevelFlags.LEVEL_CRITICAL))
            log(log_err, "CRT", message);
    }

    private void error_handler(string? domain, LogLevelFlags flags, string message) {
        log(log_err, "ERR", message);
        stderr.printf("Shotbetter fatal error: %s\n", filter_message(message));
        stderr.flush();
    }

    private void default_log_handler(string? domain, LogLevelFlags flags, string message) {
        if ((flags & LogLevelFlags.LEVEL_ERROR) != 0) {
            error_handler(domain, flags, message);
        } else if ((flags & LogLevelFlags.LEVEL_CRITICAL) != 0) {
            critical_handler(domain, flags, message);
        } else if ((flags & LogLevelFlags.LEVEL_WARNING) != 0) {
            warning_handler(domain, flags, message);
        } else if ((flags & LogLevelFlags.LEVEL_MESSAGE) != 0) {
            message_handler(domain, flags, message);
        } else if ((flags & LogLevelFlags.LEVEL_INFO) != 0) {
            info_handler(domain, flags, message);
        } else if ((flags & LogLevelFlags.LEVEL_DEBUG) != 0) {
            debug_handler(domain, flags, message);
        }
    }
}

