/* Copyright 2026
 *
 * This software is licensed under the GNU Lesser General Public License
 * (version 2.1 or later).  See the COPYING file in this distribution.
 */

namespace People {

public class Branch : Sidebar.Branch {
    public Branch() {
        base (new People.MasterDirectoryEntry(), Sidebar.Branch.Options.NONE,
            comparator);
    }
    
    private static int comparator(Sidebar.Entry a, Sidebar.Entry b) {
        if (a == b)
            return 0;
        
        return 0;
    }
}

public class MasterDirectoryEntry : Sidebar.SimplePageEntry {
    public override string get_sidebar_name() {
        return _("People");
    }
    
    public override Icon? get_sidebar_icon() {
        return People.people_icon;
    }
    
    protected override Page create_page() {
        return new People.DirectoryPage();
    }
}

}
