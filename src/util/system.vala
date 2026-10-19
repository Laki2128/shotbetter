/* Copyright 2009-2011 Yorba Foundation
 *
 * This software is licensed under the GNU LGPL (version 2.1 or later).
 * See the COPYING file in this distribution. 
 */

int number_of_processors() {
    int n = (int) ExtendedPosix.sysconf(ExtendedPosix.ConfName._SC_NPROCESSORS_ONLN);
    return n <= 0 ? 1 : n;
}

// Return the directory in which Shotbetter is installed, or null if uninstalled.
File? get_sys_install_dir(File exec_dir) {
    File prefix_dir = File.new_for_path(Resources.PREFIX);
    return exec_dir.has_prefix(prefix_dir) ? prefix_dir : null;
}

void sys_show_uri(Gdk.Screen screen, string uri) throws Error {
    Gtk.show_uri(screen, uri, Gdk.CURRENT_TIME);
}

int posix_wexitstatus(int status) {
    return (status & 0xff00) >> 8;
}

[CCode (cname="shotbetter_editable_insert_text", cheader_filename="editable-helper.h")]
extern void shotbetter_editable_insert_text(Gtk.Editable editable, string text, int length,
    ref int position);

[CCode (cname="shotbetter_install_crash_handlers", cheader_filename="crash-handler.h")]
extern void shotbetter_install_crash_handlers();

[CCode (cname="shotbetter_acquire_instance_lock", cheader_filename="single-instance.h")]
extern bool shotbetter_acquire_instance_lock(string path);

[CCode (cname="shotbetter_release_instance_lock", cheader_filename="single-instance.h")]
extern void shotbetter_release_instance_lock();
