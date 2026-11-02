/* Copyright 2026
 *
 * This software is licensed under the GNU Lesser General Public License
 * (version 2.1 or later).  See the COPYING file in this distribution.
 */

namespace ContentSearch {

public class CategoriesBranch : Sidebar.RootOnlyBranch {
    public CategoriesBranch() {
        base (new CategoriesEntry());
    }
}

private class CategoriesEntry : Sidebar.SimplePageEntry {
    private Icon icon = new ThemedIcon("view-grid");
    
    public override string get_sidebar_name() {
        return CategoriesPage.NAME;
    }
    
    public override Icon? get_sidebar_icon() {
        return icon;
    }
    
    protected override Page create_page() {
        return new CategoriesPage();
    }
}

}
