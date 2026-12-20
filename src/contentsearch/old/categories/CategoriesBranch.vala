/* SPDX-License-Identifier: GPL-3.0-or-later
 * Copyright 2026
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
