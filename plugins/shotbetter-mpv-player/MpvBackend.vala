/* Copyright 2026
 *
 * Minimal runtime binding to libmpv for the Shotbetter video player plugin.
 *
 * libmpv is loaded with GModule so the plugin builds and installs without mpv
 * development headers or a link-time dependency.  When the runtime library is
 * missing the plugin reports itself unavailable and the host falls back to the
 * system video player.
 *
 * This software is licensed under the GNU Lesser General Public License
 * (version 2.1 or later).  See the COPYING file in this distribution.
 */

private const int MPV_FORMAT_FLAG = 3;
private const int MPV_FORMAT_DOUBLE = 5;

[CCode (has_target = false)]
private delegate void* MpvCreateFunc();

[CCode (has_target = false)]
private delegate int MpvInitializeFunc(void* handle);

[CCode (has_target = false)]
private delegate void MpvTerminateDestroyFunc(void* handle);

[CCode (has_target = false)]
private delegate int MpvSetOptionStringFunc(void* handle, string name, string value);

[CCode (has_target = false)]
private delegate int MpvCommandStringFunc(void* handle, string command);

[CCode (has_target = false)]
private delegate int MpvSetDoubleFunc(void* handle, string name, int format, double* data);

[CCode (has_target = false)]
private delegate int MpvSetFlagFunc(void* handle, string name, int format, int* data);

[CCode (has_target = false)]
private delegate int MpvGetDoubleFunc(void* handle, string name, int format, double* data);

[CCode (has_target = false)]
private delegate int MpvGetFlagFunc(void* handle, string name, int format, int* data);

// libmpv requires LC_NUMERIC to be the C locale for its number parsing.  Kino
// does this globally as well; GTK owns the rest of the process locale.
[CCode (cname = "setlocale", cheader_filename = "locale.h")]
private extern unowned string? set_locale(int category, string locale);

private class MpvBackend : Object {
    private static int library_state = 0; // 0 unknown, 1 available, -1 unavailable

    private GLib.Module? module = null;
    private void* handle = null;

    private MpvCreateFunc? create_fn = null;
    private MpvInitializeFunc? initialize_fn = null;
    private MpvTerminateDestroyFunc? terminate_destroy_fn = null;
    private MpvSetOptionStringFunc? set_option_string_fn = null;
    private MpvCommandStringFunc? command_string_fn = null;
    private MpvSetDoubleFunc? set_double_fn = null;
    private MpvSetFlagFunc? set_flag_fn = null;
    private MpvGetDoubleFunc? get_double_fn = null;
    private MpvGetFlagFunc? get_flag_fn = null;

    public static bool is_available() {
        if (library_state == 0) {
            MpvBackend probe = new MpvBackend();
            library_state = probe.load_library() ? 1 : -1;
            probe.unload_library();
        }

        return library_state == 1;
    }

    public bool load_library() {
        if (module != null)
            return true;

        string[] names = {};
        string? override = Environment.get_variable("SHOTBETTER_MPV_LIB");
        if (override != null && override.strip() != "")
            names += override;

        names += "./lib/libmpv.so.2";
        names += "./libmpv.so.2";
        names += "libmpv.so.2";
        names += "libmpv.so.1";
        names += "libmpv.so";

        foreach (string name in names) {
            module = GLib.Module.open(name, GLib.ModuleFlags.LAZY);
            if (module != null)
                break;
        }

        if (module == null)
            return false;

        void* symbol = null;
        if (!module.symbol("mpv_create", out symbol)) {
            unload_library();
            return false;
        }
        create_fn = (MpvCreateFunc) symbol;

        if (!module.symbol("mpv_initialize", out symbol)) {
            unload_library();
            return false;
        }
        initialize_fn = (MpvInitializeFunc) symbol;

        if (!module.symbol("mpv_terminate_destroy", out symbol)) {
            unload_library();
            return false;
        }
        terminate_destroy_fn = (MpvTerminateDestroyFunc) symbol;

        if (!module.symbol("mpv_set_option_string", out symbol)) {
            unload_library();
            return false;
        }
        set_option_string_fn = (MpvSetOptionStringFunc) symbol;

        if (!module.symbol("mpv_command_string", out symbol)) {
            unload_library();
            return false;
        }
        command_string_fn = (MpvCommandStringFunc) symbol;

        if (!module.symbol("mpv_set_property", out symbol)) {
            unload_library();
            return false;
        }
        set_double_fn = (MpvSetDoubleFunc) symbol;
        set_flag_fn = (MpvSetFlagFunc) symbol;

        if (!module.symbol("mpv_get_property", out symbol)) {
            unload_library();
            return false;
        }
        get_double_fn = (MpvGetDoubleFunc) symbol;
        get_flag_fn = (MpvGetFlagFunc) symbol;

        return true;
    }

    public void unload_library() {
        if (module != null) {
            module.close();
            module = null;
        }

        create_fn = null;
        initialize_fn = null;
        terminate_destroy_fn = null;
        set_option_string_fn = null;
        command_string_fn = null;
        set_double_fn = null;
        set_flag_fn = null;
        get_double_fn = null;
        get_flag_fn = null;
    }

    public bool create() {
        if (create_fn == null)
            return false;

        // LC_NUMERIC is category 1 in glibc and musl.
        set_locale(1, "C");

        handle = create_fn();
        return handle != null;
    }

    public bool initialize(string wid) {
        if (initialize_fn == null || handle == null)
            return false;

        set_option_string("wid", wid);
        set_option_string("vo", "x11");
        set_option_string("osc", "no");
        set_option_string("input-default-bindings", "no");
        set_option_string("input-vo-keyboard", "no");
        set_option_string("input-cursor", "no");
        set_option_string("osd-level", "1");
        set_option_string("keep-open", "yes");
        set_option_string("idle", "yes");

        return initialize_fn(handle) >= 0;
    }

    public void destroy() {
        if (handle != null && terminate_destroy_fn != null)
            terminate_destroy_fn(handle);

        handle = null;
    }

    public void set_option_string(string name, string value) {
        if (handle != null && set_option_string_fn != null)
            set_option_string_fn(handle, name, value);
    }

    public void command(string command) {
        if (handle != null && command_string_fn != null)
            command_string_fn(handle, command);
    }

    public void set_double(string name, double value) {
        if (handle == null || set_double_fn == null)
            return;

        double current = value;
        set_double_fn(handle, name, MPV_FORMAT_DOUBLE, &current);
    }

    public void set_flag(string name, int value) {
        if (handle == null || set_flag_fn == null)
            return;

        int current = value;
        set_flag_fn(handle, name, MPV_FORMAT_FLAG, &current);
    }

    public bool get_double(string name, out double value) {
        value = 0.0;
        if (handle == null || get_double_fn == null)
            return false;

        return get_double_fn(handle, name, MPV_FORMAT_DOUBLE, &value) >= 0;
    }

    public bool get_flag(string name, out int value) {
        value = 0;
        if (handle == null || get_flag_fn == null)
            return false;

        return get_flag_fn(handle, name, MPV_FORMAT_FLAG, &value) >= 0;
    }
}
