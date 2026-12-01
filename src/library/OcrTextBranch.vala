/* Copyright 2026
 *
 * This software is licensed under the GNU Lesser General Public License
 * (version 2.1 or later).  See the COPYING file in this distribution.
 */

namespace Library {

/**
 * The opt-in "Text in Photos" sidebar branch.  It is only registered while an
 * OCR provider is enabled, and the LibraryWindow keeps it hidden unless the
 * user enabled it in Preferences > Sidebar.
 */
public class OcrTextBranch : Sidebar.RootOnlyBranch {
    public OcrTextBranch() {
        base (new OcrTextEntry());
    }
}

private class OcrTextEntry : Sidebar.SimplePageEntry {
    private Icon icon = new ThemedIcon("insert-text");

    public override string get_sidebar_name() {
        return OcrTextPage.NAME;
    }

    public override Icon? get_sidebar_icon() {
        return icon;
    }

    protected override Page create_page() {
        return new OcrTextPage();
    }
}

}
