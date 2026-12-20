
// Minimal libunique compatibility shim (libunique is no longer available).
namespace Unique {
    public enum Response {
        OK,
        PASSTHROUGH
    }

    public enum Command {
        ACTIVATE
    }

    public class MessageData : GLib.Object {
        private string text = "";

        public void set_text(string text, int length) {
            this.text = text;
        }

        public string get_text() {
            return text;
        }
    }

    public class App : GLib.Object {
        public signal Response message_received(int command, MessageData data, uint timestamp);

        private bool running = false;
        public bool is_running { get { return running; } }

        public App(string name, string? data) {
        }

        public void add_command(string name, int command) {
        }

        public void send_message(int command, MessageData? data) {
        }
    }
}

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

enum ShotbetterCommand {
    // user-defined commands must be positive ints
    MOUNTED_CAMERA = 1
}

Unique.Response on_shotbetter_message(Unique.App shotbetter, int command, Unique.MessageData data, 
    uint timestamp) {
    Unique.Response response = Unique.Response.OK;
    
    switch (command) {
        case ShotbetterCommand.MOUNTED_CAMERA:
            LibraryWindow.get_app().mounted_camera_shell_notification(data.get_text(), false);
        break;
        
        case Unique.Command.ACTIVATE:
            LibraryWindow.get_app().present_with_time(timestamp);
        break;
        
        default:
            // should be Unique.Response.PASSTHROUGH, but value isn't bound in vapi
            response = (Unique.Response) 4;
        break;
    }
    
    return response;
}

private Timer startup_timer = null;
private double startup_stage_mark = 0.0;
private bool was_already_running = false;

// Logs the time spent since the previous startup stage.  The helper is silent
// unless SHOTBETTER_DEBUG is set, so normal runs pay only a getenv call.
void log_startup_stage(string stage) {
    if (startup_timer == null || Environment.get_variable("SHOTBETTER_DEBUG") == null)
        return;
    
    double elapsed = startup_timer.elapsed();
    debug("startup: %s at %.3f s (+%.3f s)", stage, elapsed, elapsed - startup_stage_mark);
    startup_stage_mark = elapsed;
}

void library_exec(string[] mounts) {
    // Only one library instance may run at a time.  Two instances sharing the
    // same database and thumbnail cache can corrupt both.
    File instance_lock = AppDirs.get_data_dir().get_child("shotbetter.lock");
    if (!shotbetter_acquire_instance_lock(instance_lock.get_path())) {
        stderr.printf(_("Shotbetter is already running.\n"));
        return;
    }

    // the library is single-instance; editing windows are one-process-per
    Unique.App shotbetter = new Unique.App("org.laki.shotbetter", null);
    shotbetter.add_command("MOUNTED_CAMERA", (int) ShotbetterCommand.MOUNTED_CAMERA);
    shotbetter.message_received.connect(on_shotbetter_message);

    was_already_running = shotbetter.is_running;
    
    if (shotbetter.is_running) {
        // send attached cameras & activate the window
        foreach (string mount in mounts) {
            Unique.MessageData data = new Unique.MessageData();
            data.set_text(mount, -1);
            
            shotbetter.send_message((int) ShotbetterCommand.MOUNTED_CAMERA, data);
        }
        
        shotbetter.send_message((int) Unique.Command.ACTIVATE, null);
        
        // notified running app; this one exits
        return;
    }
    
    // Apply a restore that was staged from the UI on the previous run.  This
    // must happen before Config is loaded and before the database is opened,
    // so the swapped files are the ones this process actually uses.
    Backup.apply_pending_restore();
    log_startup_stage("restore check");

    // preconfigure units
    Db.preconfigure(AppDirs.get_data_subdir("data").get_child("photo.db"));
    
    // initialize units
    try {
        Library.app_init();
    } catch (Error err) {
        AppWindow.panic(err.message);
        
        return;
    }
    log_startup_stage("Library.app_init");
    
    // validate the databases prior to using them
    message("Verifying database ...");
    string errormsg = null;
    string app_version;
    int schema_version;
    Db.VerifyResult result = Db.verify_database(out app_version, out schema_version);
    switch (result) {
        case Db.VerifyResult.OK:
            // do nothing; no problems
        break;
        
        case Db.VerifyResult.FUTURE_VERSION:
            errormsg = _("Your photo library is not compatible with this version of Shotbetter.  It appears it was created by Shotbetter %s (schema %d).  This version is %s (schema %d).  Please use the latest version of Shotbetter.").printf(
                app_version, schema_version, Resources.APP_VERSION, DatabaseTable.SCHEMA_VERSION);
        break;
        
        case Db.VerifyResult.UPGRADE_ERROR:
            errormsg = _("Shotbetter was unable to upgrade your photo library from version %s (schema %d) to %s (schema %d).  For more information please check the Shotbetter Wiki at %s").printf(
                app_version, schema_version, Resources.APP_VERSION, DatabaseTable.SCHEMA_VERSION,
                Resources.WIKI_URL);
        break;
        
        case Db.VerifyResult.NO_UPGRADE_AVAILABLE:
            errormsg = _("Your photo library is not compatible with this version of Shotbetter.  It appears it was created by Shotbetter %s (schema %d).  This version is %s (schema %d).  Please clear your library by deleting %s and re-import your photos.").printf(
                app_version, schema_version, Resources.APP_VERSION, DatabaseTable.SCHEMA_VERSION,
                AppDirs.get_data_dir().get_path());
        break;
        
        default:
            errormsg = _("Unknown error attempting to verify Shotbetter's database: %s").printf(
                result.to_string());
        break;
    }
    
    if (errormsg != null) {
        Gtk.MessageDialog dialog = new Gtk.MessageDialog(null, Gtk.DialogFlags.MODAL, 
            Gtk.MessageType.ERROR, Gtk.ButtonsType.OK, "%s", errormsg);
        dialog.title = Resources.APP_TITLE;
        dialog.run();
        dialog.destroy();
        
        DatabaseTable.terminate();
        
        return;
    }
    log_startup_stage("verify database");

    Video.init_gstreamer();
    log_startup_stage("Video.init_gstreamer (early)");
    
    ProgressDialog progress_dialog = null;
    AggregateProgressMonitor aggregate_monitor = null;
    ProgressMonitor monitor = null;
    
    if (!CommandlineOptions.no_startup_progress) {
        // The aggregate total must match what the init steps actually report.
        // An item count per table is exact; the old photo_count * 3 guess made
        // the dialog close around 40% instead of 100%.
        uint64 grand_total = (uint64) PhotoTable.get_instance().get_row_count()
            + (uint64) VideoTable.get_instance().get_row_count()
            + (uint64) EventTable.get_instance().get_row_count()
            + (uint64) TagTable.get_instance().get_row_count()
            + (uint64) AlbumTable.get_instance().get_row_count();
        if (grand_total > 5000) {
            progress_dialog = new ProgressDialog(null, _("Loading Shotbetter"));
            progress_dialog.update_display_every(100);
            progress_dialog.set_minimum_on_screen_time_msec(250);
            
            aggregate_monitor = new AggregateProgressMonitor(grand_total, progress_dialog.monitor);
            monitor = aggregate_monitor.monitor;
        }
    }
    
    ThumbnailCache.init();
    Tombstone.init();
    
    if (aggregate_monitor != null)
        aggregate_monitor.next_step("LibraryPhoto.init");
    LibraryPhoto.init(monitor);
    log_startup_stage("LibraryPhoto.init");
    if (aggregate_monitor != null)
        aggregate_monitor.next_step("Video.init");
    Video.init(monitor);
    log_startup_stage("Video.init");
    
    LibraryMonitorPool.init();
    MediaCollectionRegistry.init();
    MediaCollectionRegistry registry = MediaCollectionRegistry.get_instance();
    registry.register_collection(LibraryPhoto.global);
    registry.register_collection(Video.global);
    
    if (aggregate_monitor != null)
        aggregate_monitor.next_step("Event.init");
    Event.init(monitor);
    log_startup_stage("Event.init");
    if (aggregate_monitor != null)
        aggregate_monitor.next_step("Tag.init");
    Tag.init(monitor);
    log_startup_stage("Tag.init");
    if (aggregate_monitor != null)
        aggregate_monitor.next_step("Album.init");
    Album.init(monitor);
    log_startup_stage("Album.init");
    
    MetadataWriter.init();
    DesktopIntegration.init();
    log_startup_stage("MetadataWriter/DesktopIntegration.init");
    
    // create main library application window
    if (aggregate_monitor != null)
        aggregate_monitor.next_step("LibraryWindow");
    LibraryWindow library_window = new LibraryWindow(monitor);
    log_startup_stage("LibraryWindow constructor");
    
    if (aggregate_monitor != null)
        aggregate_monitor.next_step("done");
    
    // destroy and tear down everything ... no need for them to stick around the lifetime of the
    // application
    
    monitor = null;
    aggregate_monitor = null;
    if (progress_dialog != null)
        progress_dialog.destroy();
    progress_dialog = null;

    // report mount points
    foreach (string mount in mounts)
        library_window.mounted_camera_shell_notification(mount, true);

    library_window.show_all();
    log_startup_stage("show_all");
    // Process the initial expose synchronously: --import exits as soon as the
    // import finishes, often before an idle can run, and we still want a
    // first-paint number for benchmark runs.
    Gdk.Window.process_all_updates();
    log_startup_stage("first paint");

    if (CommandlineOptions.import_dir != null) {
        // Automation/scripting: import the requested folder, then quit.  The
        // welcome dialog would otherwise block an unattended run.
        run_commandline_import(CommandlineOptions.import_dir);
    } else {
        CrashReporter.show_pending_reports(library_window);

        if (Config.get_instance().get_show_welcome_dialog() &&
            LibraryPhoto.global.get_count() == 0) {
            WelcomeDialog welcome = new WelcomeDialog(library_window);
            Config.get_instance().set_show_welcome_dialog(
                welcome.execute(out do_system_pictures_import));
        } else {
            Config.get_instance().set_show_welcome_dialog(false);
        }

        // Existing testers upgrade into this prompt too, even when their
        // library is not empty and the welcome dialog is long gone.  Closing
        // the window leaves the choice undecided so it is asked again later.
        if (CrashReporter.consent_needed()) {
            CrashReport.Consent consent = CrashReporter.ask_for_consent(library_window);
            if (consent != CrashReport.Consent.UNDECIDED) {
                CrashReporter.set_consent(consent);
                if (consent == CrashReport.Consent.ENABLED)
                    CrashReporter.start_monitor("library");
            }
        }
    }
    
    if (do_system_pictures_import)
        run_system_pictures_import();
    
    log_startup_stage("Gtk.main()");
    debug("%lf seconds to Gtk.main()", startup_timer.elapsed());
    
    Application.get_instance().start();
    
    DesktopIntegration.terminate();
    MetadataWriter.terminate();
    Album.terminate();
    Tag.terminate();
    Event.terminate();
    LibraryPhoto.terminate();
    MediaCollectionRegistry.terminate();
    LibraryMonitorPool.terminate();
    Tombstone.terminate();
    ThumbnailCache.terminate();
    Video.terminate();

    Library.app_terminate();
}

private bool do_system_pictures_import = false;

public void run_system_pictures_import() {
    if (!do_system_pictures_import)
        return;

    Gee.ArrayList<FileImportJob> jobs = new Gee.ArrayList<FileImportJob>();
    jobs.add(new FileImportJob(AppDirs.get_import_dir(), false));
    
    LibraryWindow library_window = (LibraryWindow) AppWindow.get_instance();
    
    BatchImport batch_import = new BatchImport(jobs, "startup_import",
        report_system_pictures_import, null, null, null, null);
    library_window.enqueue_batch_import(batch_import, true);

    library_window.switch_to_import_queue_page();
}

private void report_system_pictures_import(ImportManifest manifest, BatchImportRoll import_roll) {
    ImportUI.report_manifest(manifest, true);
}

// Imports one folder for --import.  The completion callback quits so the
// process can be used from scripts and integration tests.
public void run_commandline_import(string path) {
    Gee.ArrayList<FileImportJob> jobs = new Gee.ArrayList<FileImportJob>();
    jobs.add(new FileImportJob(File.new_for_path(path), false));

    LibraryWindow library_window = (LibraryWindow) AppWindow.get_instance();
    BatchImport batch_import = new BatchImport(jobs, "commandline_import",
        on_commandline_import_completed, null, null, null, null);
    library_window.enqueue_batch_import(batch_import, true);
    library_window.switch_to_import_queue_page();
}

private void on_commandline_import_completed(ImportManifest manifest, BatchImportRoll import_roll) {
    debug("Command-line import finished: %d imported, %d failed",
        manifest.imported.size, manifest.failed.size);
    Application.get_instance().exit();
}

void editing_exec(string filename) {
    File initial_file = File.new_for_commandline_arg(filename);
    
    // preconfigure units
    Direct.preconfigure(initial_file);
    Db.preconfigure(null);
    
    // initialize units for direct-edit mode
    try {
        Direct.app_init();
    } catch (Error err) {
        AppWindow.panic(err.message);
        
        return;
    }
    
    // init modules direct-editing relies on
    DesktopIntegration.init();
    
    // TODO: At some point in the future, to support mixed-media in direct-edit mode, we will
    //       refactor DirectPhotoSourceCollection to be a MediaSourceCollection. At that point,
    //       we'll need to register DirectPhoto.global with the MediaCollectionRegistry
    
    DirectWindow direct_window = new DirectWindow(initial_file);
    direct_window.show_all();
    
    debug("%lf seconds to Gtk.main()", startup_timer.elapsed());
    
    Application.get_instance().start();
    
    DesktopIntegration.terminate();
    
    // terminate units for direct-edit mode
    Direct.app_terminate();
}

namespace CommandlineOptions {

bool no_startup_progress = false;
bool no_mimicked_images = false;
string data_dir = null;
bool show_version = false;
bool no_runtime_monitoring = false;
string import_dir = null;
bool crash_watch = false;

private OptionEntry[]? entries = null;

public OptionEntry[] get_options() {
    if (entries != null)
        return entries;
    
    OptionEntry datadir = { "datadir", 'd', 0, OptionArg.FILENAME, &data_dir,
        N_("Path to Shotbetter's private data"), N_("DIRECTORY") };
    entries += datadir;
    
    OptionEntry no_mimics = { "no-mimicked-images", 0, 0, OptionArg.NONE, &no_mimicked_images,
        N_("Don't used JPEGs to display RAW images"), null };
    entries += no_mimics;
    
    OptionEntry no_monitoring = { "no-runtime-monitoring", 0, 0, OptionArg.NONE, &no_runtime_monitoring,
        N_("Do not monitor library directory at runtime for changes"), null };
    entries += no_monitoring;
    
    OptionEntry no_startup = { "no-startup-progress", 0, 0, OptionArg.NONE, &no_startup_progress,
        N_("Don't display startup progress meter"), null };
    entries += no_startup;
    
    OptionEntry import_from = { "import", 0, 0, OptionArg.FILENAME, &import_dir,
        N_("Import a folder and quit when the import finishes"), N_("DIRECTORY") };
    entries += import_from;

    // Internal mode used by the crash reporter watcher; not a user command.
    OptionEntry crash_watch = { "crash-watch", 0, 0, OptionArg.NONE, &crash_watch,
        null, null };
    entries += crash_watch;

    OptionEntry version = { "version", 'V', 0, OptionArg.NONE, &show_version, 
        N_("Show the application's version"), null };
    entries += version;
    
    OptionEntry terminator = { null, 0, 0, 0, null, null, null };
    entries += terminator;
    
    return entries;
}

}

void main(string[] args) {
    // Call AppDirs init *before* calling Gtk.init_with_args, as it will strip the
    // exec file from the array
    AppDirs.init(args[0]);

    // init GTK (valac has already called g_threads_init())
    try {
        Gtk.init_with_args(ref args, _("[FILE]"), CommandlineOptions.get_options(),
            Resources.APP_GETTEXT_PACKAGE);
    } catch (Error e) {
        print(e.message + "\n");
        print(_("Run '%s --help' to see a full list of available command line options.\n"), args[0]);
        AppDirs.terminate();
        return;
    }
    
    if (CommandlineOptions.crash_watch) {
        CrashReporter.run_watcher_mode();
        AppDirs.terminate();
        return;
    }

    if (CommandlineOptions.show_version) {
        print("%s %s\n", Resources.APP_TITLE, Resources.APP_VERSION);
        
        AppDirs.terminate();
        
        return;
    }
    
    // init debug prior to anything else (except Gtk, which it relies on, and AppDirs, which needs
    // to be set ASAP) ... since we need to know what mode we're in, examine the command-line
    // first
    
    // walk command-line arguments for camera mounts or filename for direct editing ... only one
    // filename supported for now, so take the first one and drop the rest ... note that URIs for
    // filenames are currently not permitted, to differentiate between mount points
    string[] mounts = new string[0];
    string filename = null;

    for (int ctr = 1; ctr < args.length; ctr++) {
        string arg = args[ctr];
        
        if (LibraryWindow.is_mount_uri_supported(arg)) {
            mounts += arg;
        } else if (is_string_empty(filename) && !arg.contains("://")) {
            filename = arg;
        }
    }
    
    Debug.init(is_string_empty(filename) ? Debug.LIBRARY_PREFIX : Debug.VIEWER_PREFIX);
    CrashReporter.install_signal_handlers();
    message("Shotbetter %s %s",
        is_string_empty(filename) ? Resources.APP_LIBRARY_ROLE : Resources.APP_DIRECT_ROLE,
        Resources.APP_VERSION);
    Application.init();
    
    // set custom data directory if it's been supplied
    if (CommandlineOptions.data_dir != null)
        AppDirs.set_data_dir(CommandlineOptions.data_dir);
    
    // Verify the private data directory before continuing
    AppDirs.verify_data_dir();
    
    // init internationalization with the default system locale
    InternationalSupport.init(Resources.APP_GETTEXT_PACKAGE, args);
    
    startup_timer = new Timer();
    startup_timer.start();
    
    // set up GLib environment
    GLib.Environment.set_application_name(Resources.APP_TITLE);
    
    // in both the case of running as the library or an editor, Resources is always
    // initialized
    Resources.init();
    CrashReporter.start_if_enabled(is_string_empty(filename) ? "library" : "editor");
    
    // since it's possible for a mount name to be passed that's not supported (and hence an empty
    // mount list), or for nothing to be on the command-line at all, only go to direct editing if a
    // filename is spec'd
    if (is_string_empty(filename))
        library_exec(mounts);
    else
        editing_exec(filename);

    CrashReporter.shutdown();
    
    // terminate mode-inspecific modules
    Resources.terminate();
    Application.terminate();
    Debug.terminate();
    AppDirs.terminate();

    // Back up db on successful run so we have something to roll back to if
    // it gets corrupted in the next session.  Don't do this if another shotbetter
    // is open or if we're in direct mode.
    if (is_string_empty(filename) && !was_already_running) {
        File db_file = AppDirs.get_data_subdir("data").get_child("photo.db");
        if (db_file.query_exists(null)) {
            File backup_file = File.new_for_path(db_file.get_path() + ".bak");
            string? backup_error = null;
            if (!Backup.copy_file(db_file, backup_file, out backup_error))
                warning("Unable to back up the photo database: %s", backup_error);
        }
    }
}

