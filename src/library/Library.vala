/* Copyright 2011 Yorba Foundation
 *
 * This software is licensed under the GNU Lesser General Public License
 * (version 2.1 or later).  See the COPYING file in this distribution. 
 */

namespace Library {

// Bundled views are enabled by default.  The People view is still only added
// to the sidebar while an analyzer with FACES capability is enabled.
private const string PEOPLE_VIEW_PLUGIN_ID = "org.laki.shotbetter.people.view";

public void init() throws Error {
    string[] view_core_ids = { PEOPLE_VIEW_PLUGIN_ID };
    Plugins.register_extension_point(typeof(Spit.Views.Descriptor), _("Library Views"),
        "view-list", view_core_ids,
        _("Optional sidebar views supplied by plugins, such as People or Labels"),
        "views");
    
    Library.TrashSidebarEntry.init();
}

public void terminate() {
    Library.TrashSidebarEntry.terminate();
}

}

