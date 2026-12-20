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

public class Library.LastImportBranch : Sidebar.RootOnlyBranch {
    public LastImportBranch() {
        base (new Library.LastImportSidebarEntry());
        
        foreach (MediaSourceCollection media_sources in MediaCollectionRegistry.get_instance().get_all())
            media_sources.import_roll_altered.connect(on_import_rolls_altered);
        
        set_show_branch(MediaCollectionRegistry.get_instance().get_last_import_id() != null);
    }
    
    ~LastImportBranch() {
        foreach (MediaSourceCollection media_sources in MediaCollectionRegistry.get_instance().get_all())
            media_sources.import_roll_altered.disconnect(on_import_rolls_altered);
    }
    
    public Library.LastImportSidebarEntry get_main_entry() {
        return (Library.LastImportSidebarEntry) get_root();
    }
    
    private void on_import_rolls_altered() {
        set_show_branch(MediaCollectionRegistry.get_instance().get_last_import_id() != null);
    }
}

public class Library.LastImportSidebarEntry : Sidebar.SimplePageEntry {
    public LastImportSidebarEntry() {
    }
    
    public override string get_sidebar_name() {
        return LastImportPage.NAME;
    }
    
    public override Icon? get_sidebar_icon() {
        return new ThemedIcon(Resources.ICON_LAST_IMPORT);
    }
    
    protected override Page create_page() {
        return new LastImportPage();
    }
}

