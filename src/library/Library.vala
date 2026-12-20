/* SPDX-License-Identifier: GPL-3.0-or-later
 * Copyright 2011 Yorba Foundation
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

