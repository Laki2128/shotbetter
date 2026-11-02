# Archived plugins

Plugins in this directory are kept for reference but are not built, installed
or enabled. To restore one, move its directory back under `plugins/`, add it to
`plugins/plugins.mk`, and restore any host-side registration it needs.

## Contents

- `shotbetter-undated/` — the former **Undated Photos** sidebar view, which
  listed photos without a library date and assigned dates to them. The host
  still supports its `Spit.Views.HostInterface` methods; see the plugin README
  and `plugins/GUIDE.md` for details.
