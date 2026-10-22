/* Copyright 2026
 *
 * This software is licensed under the GNU Lesser General Public License
 * (version 2.1 or later).  See the COPYING file in this distribution.
 */

/**
 * A normal Page that hosts the widget supplied by a Spit.Views plugin.
 *
 * Keeping the Page object in the host means plugin views get the same window,
 * keyboard, toolbar and teardown behaviour as built-in pages, while the plugin
 * only owns ordinary GTK widgets.
 */
public class PluginViewPage : Page {
    private Gtk.MenuBar menubar = new Gtk.MenuBar();
    
    public PluginViewPage(string name, Gtk.Widget content) {
        base (name);
        
        set_border_width(0);
        set_shadow_type(Gtk.ShadowType.NONE);
        set_policy(Gtk.PolicyType.AUTOMATIC, Gtk.PolicyType.AUTOMATIC);
        
        add_with_viewport(content);
    }
    
    // Plugin views do not ship a Shotbetter UI definition, so give the page an
    // empty menu bar instead of tripping Page.get_menubar()'s assertion.
    public override Gtk.MenuBar get_menubar() {
        return menubar;
    }
}

public class PluginViewEntry : Sidebar.SimplePageEntry {
    private Spit.Views.Descriptor descriptor;
    private Icon? icon;
    
    public PluginViewEntry(Spit.Views.Descriptor descriptor) {
        this.descriptor = descriptor;
        
        string? icon_name = descriptor.get_view_icon_name();
        icon = (icon_name != null) ? new ThemedIcon(icon_name) : null;
    }
    
    public override string get_sidebar_name() {
        return descriptor.get_view_name();
    }
    
    public override Icon? get_sidebar_icon() {
        return icon;
    }
    
    protected override Page create_page() {
        return new PluginViewPage(descriptor.get_view_name(), descriptor.create_view_widget());
    }
}

public class PluginViewBranch : Sidebar.RootOnlyBranch {
    private Spit.Views.Descriptor descriptor;
    
    public PluginViewBranch(Spit.Views.Descriptor descriptor) {
        base (new PluginViewEntry(descriptor));
        
        this.descriptor = descriptor;
    }
    
    public string get_view_id() {
        return descriptor.get_id();
    }
}
