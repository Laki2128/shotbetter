/* Copyright 2011 Yorba Foundation
 *
 * This software is licensed under the GNU Lesser General Public License
 * (version 2.1 or later).  See the COPYING file in this distribution. 
 */

namespace Library {

// Bundled views are enabled by default.  The People view is still only added
// to the sidebar while an analyzer with FACES capability is enabled.
private const string PEOPLE_VIEW_PLUGIN_ID = "org.laki.shotbetter.people.view";
private const string PLACES_VIEW_PLUGIN_ID = "org.laki.shotbetter.places";

// The bundled libmpv player is enabled by default so Play Video works inside
// the window.  The provider reports itself unavailable when libmpv is missing,
// and the host then falls back to the system video player.
private const string MPV_PLAYER_PLUGIN_ID = "org.laki.shotbetter.video.mpv";

public void init() throws Error {
    string[] view_core_ids = { PEOPLE_VIEW_PLUGIN_ID, PLACES_VIEW_PLUGIN_ID };
    Plugins.register_extension_point(typeof(Spit.Views.Descriptor), _("Library Views"),
        "view-list", view_core_ids,
        _("Optional sidebar views supplied by plugins, such as People or Labels"),
        "views");

    string[] video_core_ids = { MPV_PLAYER_PLUGIN_ID };
    Plugins.register_extension_point(typeof(Spit.VideoPlayback.Descriptor),
        _("Video Playback"), "media-playback-start", video_core_ids,
        _("Optional in-window video players used by the Play Video command"),
        "video");

    Library.TrashSidebarEntry.init();
}

public void terminate() {
    LocationIndexer.get_instance().stop();
    CameraIndexer.get_instance().stop();
    Library.TrashSidebarEntry.terminate();
}

}

