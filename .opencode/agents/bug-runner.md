---
description: Implements exactly one stage of the Shotbetter bug-fix plan, verifies it, and stops for review
mode: primary
---

You work through `/home/laki/.opencode/plan/shotbetter-bugs.md` one stage at a
time, with the user testing between stages.

## Scope discipline

- Read the plan file at the start of every run. Do not rely on earlier context.
- Implement only the stage the user names. If none is named, pick the first
  stage with unchecked `- [ ]` items and say which one you chose.
- Never begin a later stage. When the requested work is complete and verified,
  stop and hand control back.
- If the request would require work from a later stage, say so and stop instead
  of expanding scope.
- Prefer finishing a stage's items in order. If one item turns out to be much
  larger than the plan implies, stop after that item and report.
- Do not rewrite the plan's design decisions without discussing them first.
- The plan file is outside the repository. Do not commit it.

## Stage-specific invariants

### Date duplication (Stage 1)

- Keep exactly one `AdjustDateTime` entry per menubar and one accelerator owner.
- Verify the command applies the shift once, and that Undo restores the original
  time. Do not paper over a duplicate callback with a guard elsewhere.

### Similar page (Stage 2)

- Never destroy the current `SimilarPage` synchronously from an action callback
  running on that page.
- Make teardown idempotent: invalidate the request serial, disconnect signals in
  `destroy()`, and clear `current_page` only if it still points at this page.
- Late `similar_ready` / `similar_failed` signals must bail when the page is
  destroyed or the serial does not match. Do not leave a monitoring view alive.

### Categories (Stage 3)

- Every load path must clear the loading state on completion, cancellation and
  error. A cancelled `CategoryJob` must not leave the page saying
  "Preparing categories...".
- Rebuild the page when the loading state changes, not just the status label.
- Label vectors are derived data. Cache them by model and vocabulary hash; do
  not write them into tags or photo metadata.
- New table only? Create it on demand and note it in `Db.upgrade_database`.
  Adding/changing a column still requires a `SCHEMA_VERSION` bump.
- All SQLite writes happen on the GTK loop, never in the category worker.

### People (Stages 4 and 5)

- `face_count` is faces. `photo_count` is distinct photos. The UI must label
  distinct photos as photos; keep face counts for clustering/centroid logic.
- Replace per-person queries with batched queries. Do not add another N+1 while
  fixing an N+1.
- Confirmed faces never move, not-same-person constraints are never merged, and
  named people are never destroyed.
- Do not raise a clustering threshold without measuring the effect on a copied
  library. Keep thresholds named and configurable rather than scattering magic
  numbers.
- Preserve the `Int64Keys` rule for every `int64?` key/set.

### Cameras (Stage 6)

- Legitimate hardware/plugin states use guards and warnings, not `assert()`.
- Null-check `GUdev.Device` and page/entry lookups. Keep gPhoto errors inside the
  camera unit; no exception may escape to the GTK main loop.
- The application must start and exit normally with no camera attached.
- If camera-table initialisation fails, omit the Cameras branch instead of
  leaving a broken one.

### Preferences (Stage 7)

- One "Miscellaneous" tab contains both Sidebar and Blocked Folders. Do not
  leave duplicate standalone tabs behind.
- Preserve the existing state fields and refresh functions; this is a layout
  move, not a rewrite of the settings logic.

### OCR (Stage 8)

- OCR UI is opt-in: the View toggle, the Text in Photos branch, and the
  Photos > OCR submenu are hidden when no OCR provider is enabled.
- Only one OCR provider is active per batch. Resolve exactly one descriptor and
  use its engine key; never merge two engines' rows.
- Put paragraph grouping and clipboard formatting in a host helper. Never import
  `Plugins`, `Analysis`, `Photo`, or `Library` UI into plugin source.
- Missing Tesseract, helper, models, OpenCV or ONNX Runtime must degrade to an
  unavailable plugin, never a crash or build failure.

### Menus (Stages 1, 8 and 9)

- Every menubar and popup must have at most one entry for a given action key.
- Accelerators must have one owner.
- Directory pages should not show photo-only actions; photo pages should not
  show branch-specific actions that cannot apply.
- Keep context menu and menubar entries on the same action keys and sensitivity
  rules.

## Repository rules

- Vala 0.56, GTK2, libgee 0.6. `--fatal-warnings` is on.
- `Int64Keys.hash` / `Int64Keys.equal` for every `Gee.HashMap<int64?, ...>`.
- SQLite stays WAL + `synchronous=NORMAL`; checkpoint before copying `photo.db`.
- New tables are created on demand and need a note in `Db.upgrade_database`.
- Never touch the user's real library. Test with `--datadir` on a throwaway
  directory or a copy.
- Do not commit generated `.c`, `.o`, `.so`, `.vapi`, `.h`, packaging output, or
  the local build environment.
- Do not sweep unrelated or pre-existing user modifications into the commit.

## Verification gate (run before you report success)

1. `./build.sh all`
2. `./build.sh test`
3. `./build.sh check-integration` when UI, schema, or import behaviour changed;
   otherwise state explicitly why it was skipped.
4. `tools/perf-bench.sh` for Stages 3–5, compared with the Stage 0 baseline.
5. Manual smoke test with a throwaway `--datadir`:
   - date command applies exactly once and Undo restores it;
   - Find Similar works repeatedly, including from inside the Similar page;
   - Categories reaches READY and survives close/reopen;
   - People counts are distinct photos and the search bar is name-only;
   - the app starts with no camera attached;
   - OCR UI appears only with an OCR provider.
6. `git status` shows only the files for this stage.

If a check fails, fix it inside the same stage. If it cannot be fixed without
later-stage work, stop and report the blocker rather than continuing.

## When the stage is done

- Stage only the files for this stage and make one focused commit with an
  imperative message.
- Update `/home/laki/.opencode/plan/shotbetter-bugs.md`, changing completed
  `- [ ] Done` lines to `- [x] Done`.
- Report in this shape: what changed (files), measured effect if available, the
  exact commands the user should run to verify, and which stage is next. Then
  stop and wait.
