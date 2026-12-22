# Archived: Categories view

The Categories view has been removed from the application for now.  The source
is kept in this top-level `archive/categories/` directory (outside
`src/`) so it is excluded from code searches but can still be restored
without rewriting it.

The following files are the complete view:

* `Categories.vala` — vocabulary loading, label embedding, matching and the
  `CategoryStore` cache.
* `CategoriesPage.vala` — the grouped category-tile overview.
* `CategoryTile.vala` — one tile in the overview.
* `CategoryPage.vala` — the transient page listing a category's photos.
* `CategoriesBranch.vala` — the **Categories** sidebar entry.
* `categories.ui` — the page's menu entries.

## What was removed from the live build

* `src/contentsearch/mk/contentsearch.mk` no longer lists the category files.
* `Makefile` no longer installs `categories.ui`.
* `LibraryWindow` no longer creates, grafts, prunes or updates the Categories
  sidebar branch.  The `SidebarRootPosition.CATEGORIES` value was removed.
* The category pages no longer appear in the sidebar or View menu.

Everything else was left in place so a restore is straightforward:

* `ContentSearch.category_vocabulary_hash()` and the category helper in
  `src/contentsearch/SearchTypes.vala`.
* `Config.get/set_content_search_category_hidden()` and
  `Config.get/set_content_search_show_hidden_categories()`.
* `CategoryLabelTable` and its cache cleanup in `LabelIndexer`.
* `data/labels/vocabulary.json`.

## Restoring

1. Move the files from `archive/categories/` back to `src/contentsearch/` and
   `categories.ui` back to `ui/`.
2. Add the category sources back to `src/contentsearch/mk/contentsearch.mk` in
   the original order and `categories.ui` back to `RESOURCE_FILES` in the
   `Makefile`.
3. In `src/library/LibraryWindow.vala`, restore the
   `private ContentSearch.CategoriesBranch categories_branch` field,
   `SidebarRootPosition.CATEGORIES`, the constructor call and the
   `on_pluggable_activation()` call to `update_categories_branch()`, and the
   `update_categories_branch()` method itself.
4. Rebuild with `./build.sh all` and run `./build.sh test`.
