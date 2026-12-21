# Plugins, the store, and feature templates

See `AGENTS.md` for the always-applicable plugin rules and `../shotbetter-plugins/GUIDE.md` for the plugin repository.

## Plugin store and separated plugins

- Repository: `../shotbetter-plugins` (remote
  `git@git.lakiweb.net:laki/shotbetter-plugins.git`).
- The app ships **no** plugin `.so` files.  `src/plugins/` keeps only the SPIT
  interfaces, the plugin host, and the store client/UI.
- The store fetches the latest `store.json` asset from a Gitea release of the
  plugin repository.  Each plugin has one or more variants: a lean variant that
  uses system OpenCV/ONNX Runtime, and/or a self-contained variant that uses a
  shared hidden `ml-runtime-1` directory.
- Installed plugins live in `~/.gnome2/shotbetter/plugins/<module-id>/`, with
  the module, helper binary, `manifest.json` and `models/` beside each other.
  The hidden `.runtime/` directory holds shared native libraries.
- Downloads are HTTPS-only (plain HTTP is accepted only for exact loopback
  hosts `localhost`, `127.0.0.1` and `::1`; every redirect is revalidated),
  SHA-256 verified, download size is enforced while reading, and installs go
  through a staging directory.  Online and local bundles share `PluginArchive`
  validation: safe unique paths, no links or special files, and file-count and
  expanded-size limits checked from the archive listing before extraction.
  There is no signing
  layer; the release is trusted through TLS plus the per-file hash in
  `store.json`.
- Installing or removing enables/disables the pluggable IDs and asks the user
  to restart.  Loaded GModules are never replaced in place.  Bundle manifests
  carry `min_app_version` and, for self-contained variants, the shared
  `runtime` id; the builder requires the plugin `.so` for every plugin,
  including ML plugins.  The Store disables Install for plugins requiring a
  newer application version, ignores worker callbacks after the dialog is
  closed, reports removal failures, and coalesces download progress updates
  to one GTK idle at a time.
- Opening the Plugin Store is offline until **Load from Internet** is clicked.
  It lists installed plugins from disk and offers **Install from File...** for
  local `.zip` and gzip-compressed tar bundles.  Local bundles are inspected by
  `PluginBundle.vala`/`PluginArchive` before confirmation: manifest paths must
  be safe, links and special files are rejected, extraction is size/file-count
  bounded, and installs replace atomically through staging.  Local archives
  are unverified native code and must show a trust warning.  The dialog also
  links to `https://git.lakiweb.net/laki/shotbetter-plugins/releases`; manual
  downloads must be complete bundles (a bundle needing a shared runtime is
  rejected locally and should be installed through **Load from Internet**).
- Do not bundle model weights, helper binaries or plugins into this repository
  or its release package.

## Current feature templates

- `shotbetter-plugins/plugins/shotbetter-face-analysis/` is the FACES
  provider.  It is distributed through the store and disabled until installed
  and enabled.  It runs the `shotbetter-faced` helper out of process; see
  `docs/face-recognition.md`.
- `shotbetter-plugins/plugins/shotbetter-label-analysis/` is the optional
  CLIP-style embedding provider.  It is distributed through the store and runs
  the local `shotbetter-labeld` helper out of process.
- The old `shotbetter-face-detection` and `shotbetter-people` template plugins
  have been removed. The People view is being rebuilt in core in later stages.
- `shotbetter-plugins/plugins/shotbetter-find-duplicates/` is an optional
  sidebar view. The host
  groups photos by embedded-preview hash first, then by full-file MD5 for
  photos without previews, through `Spit.Views.HostInterface`. The plugin only
  presents groups, lets the user mark one copy to keep, and calls the host's
  trash command for the rest. Never do direct database deletion from the
  plugin.
- The **Undated Photos** view plugin is archived in
  `shotbetter-plugins/plugins/old/shotbetter-undated/` and is no longer built or
  enabled. The host
  still provides `Spit.Views.HostInterface.get_undated_photos()` /
  `set_photo_dates()` and `PhotoTable.get_undated()`; `SetPhotoDatesCommand` is
  undoable and attaches photos that had no event to the matching event day.
  Date changes are stored in the catalogue only.  Restore the directory under
  `shotbetter-plugins/plugins/shotbetter-undated/`, add it to
  `shotbetter-plugins/plugins/plugins.mk`, and register its ID as a core view
  ID in `src/library/Library.vala` to bring it back.
