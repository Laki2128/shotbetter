/* Copyright 2026
 *
 * In-window libmpv video player for Shotbetter.
 *
 * This plugin owns playback and its control bar; the host supplies a page and
 * the file to play.  libmpv is loaded at runtime, so the plugin is simply
 * unavailable when the library is missing and the host keeps using the system
 * video player.
 *
 * This software is licensed under the GNU Lesser General Public License
 * (version 2.1 or later).  See the COPYING file in this distribution.
 */

extern const string _VERSION;

public Spit.Module? spit_entry_point(Spit.EntryPointParams *params) {
    params->module_spit_interface = Spit.negotiate_interfaces(
        params->host_min_spit_interface, params->host_max_spit_interface,
        Spit.CURRENT_INTERFACE);

    return (params->module_spit_interface != Spit.UNSUPPORTED_INTERFACE)
        ? new MpvPlayerModule(params->module_file) : null;
}

private class MpvPlayerModule : Object, Spit.Module {
    private Spit.Pluggable[] pluggables = new Spit.Pluggable[0];

    public MpvPlayerModule(GLib.File module_file) {
        pluggables += new MpvPlayerDescriptor();
    }

    public unowned string get_module_name() {
        return "MPV Video Player";
    }

    public unowned string get_version() {
        return _VERSION;
    }

    public unowned string get_id() {
        return "org.laki.shotbetter.video.mpv.module";
    }

    public unowned Spit.Pluggable[]? get_pluggables() {
        return pluggables;
    }
}

private class MpvPlayerDescriptor : Object, Spit.Pluggable,
    Spit.VideoPlayback.Descriptor {
    public const string ID = "org.laki.shotbetter.video.mpv";

    public int get_pluggable_interface(int min_host_interface, int max_host_interface) {
        return Spit.negotiate_interfaces(min_host_interface, max_host_interface,
            Spit.VideoPlayback.CURRENT_INTERFACE);
    }

    public unowned string get_id() {
        return ID;
    }

    public unowned string get_pluggable_name() {
        return "MPV Video Player";
    }

    public void get_info(out Spit.PluggableInfo info) {
        info = Spit.PluggableInfo();
        info.version = _VERSION;
        info.brief_description =
            "Play videos inside Shotbetter using the system libmpv library.";
        info.authors = "Shotbetter contributors";
        info.copyright = "Copyright 2026 Shotbetter contributors";
        info.license = "LGPL-2.1-or-later";
        info.is_license_wordwrapped = false;
        info.website_name = "Shotbetter";
    }

    public void activation(bool enabled) {
    }

    public bool is_available() {
        return MpvBackend.is_available();
    }

    public Spit.VideoPlayback.Player? create_player(Spit.HostInterface host) {
        if (!MpvBackend.is_available())
            return null;

        return new MpvPlayer();
    }
}
