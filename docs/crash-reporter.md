# Crash reporter

- The crash reporter is an opt-in testing feature. Consent is a one-time prompt
  on the first interactive library launch (after the welcome dialog) and for
  existing testers; closing it leaves the choice undecided. It is never asked
  during `--import`, `--version`, direct editing and headless runs. Consent and
  reports live under `<data-dir>/crash/`, outside `settings.ini` and backups.
  Preferences > Miscellaneous has the switch and a delete button. Disabled means
  no watcher and no reports; the manual support log is unchanged.
- `src/util/CrashReport.vala` is pure formatting, consent parsing, bounded log
  tails and GitHub URL construction and is covered by
  `tests/crash-report-test.vala`. `CrashReporter.vala` owns the dialog, consent,
  retention and the hidden `--crash-watch` process. `src/crash-handler.h` is
  included only by the generated `CrashReporter.c`, so its static signal state
  is shared by all bridge calls.
- `Debug.init()` installs a default GLib log handler as well as per-level
  handlers, so fatal errors from foreign log domains (`GLib-GObject`, etc.)
  are written to the privacy-filtered support log and reach the watcher.
- When enabled, the app starts the same executable with `--crash-watch` and a
  control pipe. The watcher does not take the library lock, open the database or
  initialise GTK until a crash needs its dialog. The pipe carries `CLEAN` on
  normal exit, `FATAL` for handled `AppWindow.panic()` errors, `CRASH <signal>`
  from the signal handler (including SIGTRAP from GLib fatal log handlers) and
  `DISABLE` from Preferences. EOF without a record
  (hard kill, logout, SIGTERM) produces no report and no false crash popup. A
  live watcher dialog uses `CrashReportDialog.run_dialog()`, not
  `Gtk.Dialog.run()`, because copy/GitHub responses must leave the dialog open.
- Signal traces go to the support log and a private per-session trace file. The
  watcher builds the report after the process exits. Only the current session's
  support log tail is included, and only when file logging and privacy filtering
  are active; console logging or `SHOTBETTER_LOG_UNSAFE` makes it omit the log.
  Sanitise fatal messages, traces and logs with `LogPrivacy` at this boundary
  too. Log lines are never a reason to widen what gets written; keep the
  `LogPrivacy` tests current when adding redaction rules and bump
  `PRIVACY_VERSION` so old logs are reset.
- Reports are plain text, mode 0600 in a 0700 directory. At most three are kept
  and reports older than seven days are pruned. A report is claimed as
  `*.showing-PID` while its dialog is open; dead claims are put back on the next
  interactive launch (also used when early startup or a lost display left a
  report pending). Closing the dialog deletes the report. Nothing is uploaded:
  Copy uses the clipboard, and Report on Gitea / Report on GitHub copy the full
  text and open a new issue URL (full report while it fits in 6000 characters,
  otherwise an excerpt plus a paste instruction). Neither tracker button needs
  an account in Shotbetter itself, but the tracker's own website may require
  one to submit. Never add a silent upload path.
- To remove the feature when testing ends, delete the two Vala files, the C
  bridge, the hidden option, the startup/shutdown and panic hooks, the consent
  block in `library_exec()`, the Miscellaneous section, tests and this section.
  It has no database schema or settings.ini keys.
