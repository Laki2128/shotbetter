/* Copyright 2026
 *
 * This software is licensed under the GNU Lesser General Public License
 * (version 2.1 or later).  See the COPYING file in this distribution.
 */

/**
 * The library-view extension point.
 *
 * Image-intelligence features often need a dedicated place in the sidebar, but
 * they should remain optional plugins.  A provider implements this interface
 * and returns a self-contained GTK widget; the host wraps it in a normal Page
 * and creates a sidebar entry.
 *
 * Views can declare a media-analysis capability requirement.  The host only
 * adds the view while an enabled analyzer supplies those capabilities, which
 * keeps, for example, a People view out of the sidebar until face detection is
 * available.
 */
namespace Spit.Views {

public const int CURRENT_INTERFACE = 0;

/**
 * Search controls a view wants the host to show.  The names mirror the host's
 * SearchFilterCriteria but are kept in the Spit namespace so plugins do not
 * depend on application-only types.
 */
[Flags]
public enum SearchCapabilities {
    NONE = 0,
    TEXT = 1 << 0,
    FLAG = 1 << 1,
    MEDIA = 1 << 2,
    RATING = 1 << 3,
    ALL = 0x7FFFFFFF
}

public interface Descriptor : Object, Spit.Pluggable {
    /**
     * User-visible name for the sidebar entry and page title.
     */
    public abstract unowned string get_view_name();
    
    /**
     * Icon name for the sidebar entry, or null for the host default.
     */
    public abstract string? get_view_icon_name();
    
    /**
     * Capabilities that must be available from enabled media analyzers before
     * this view is shown.  Use Spit.MediaAnalysis.Capabilities.NONE for an
     * unconditional view.
     */
    public abstract Spit.MediaAnalysis.Capabilities get_required_capabilities();
    
    /**
     * Search controls to show for this view.  The People overview, for
     * example, asks for TEXT only; a future person detail view can request ALL.
     */
    public abstract SearchCapabilities get_search_capabilities();
    
    /**
     * Creates the widget shown by the host.  Called on the GTK main thread.
     * The returned widget is owned by the host after return.
     */
    public abstract Gtk.Widget create_view_widget();
    
    //
    // For future expansion.
    //
    protected virtual void reserved0() {}
    protected virtual void reserved1() {}
    protected virtual void reserved2() {}
    protected virtual void reserved3() {}
    protected virtual void reserved4() {}
    protected virtual void reserved5() {}
    protected virtual void reserved6() {}
    protected virtual void reserved7() {}
}

}
