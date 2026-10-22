/* Copyright 2026
 *
 * This software is licensed under the GNU Lesser General Public License
 * (version 2.1 or later).  See the COPYING file in this distribution.
 */

public class People.Branch : Sidebar.RootOnlyBranch {
    public Branch() {
        base (new People.SidebarEntry());
    }
}

public class People.SidebarEntry : Sidebar.SimplePageEntry {
    public SidebarEntry() {
    }
    
    public override string get_sidebar_name() {
        return PeoplePage.NAME;
    }
    
    public override Icon? get_sidebar_icon() {
        return People.people_icon;
    }
    
    protected override Page create_page() {
        return new PeoplePage();
    }
}
