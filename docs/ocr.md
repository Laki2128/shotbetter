# OCR integration

- Two store-distributed plugins implement the OCR descriptor:
  `shotbetter-plugins/plugins/shotbetter-ocr-tesseract/` (system `tesseract`)
  and `shotbetter-plugins/plugins/shotbetter-ocr-onnx/` (the optional
  `shotbetter-ocrd` helper).
  Both implement `Spit.ExclusiveGroup` with the group `"ocr"`, and the host
  enforces that only one can be enabled at a time and at startup.  The
  Tesseract pluggable ID `org.laki.shotbetter.ocr.tesseract` is deliberately
  the old provider's ID so existing settings survive.
- `Analysis.analyze_with_checked(descriptor, item, cancellable)` is the
  single-provider path used by OCR.  `OcrIndexer` resolves exactly one active
  descriptor per batch, checks `supports()` and propagates provider failures;
  never call `Analysis.analyze()` (the run-every-provider path) from OCR or two
  engines will write duplicate rows.  Both OCR plugins throw on helper errors,
  timeouts, missing models and unreadable images; failed or unsupported jobs
  leave existing rows and the scan ledger untouched.
- `OcrLineTable` stores `provider_id`/`engine_key`, block/paragraph/line
  indices, normalized boxes, confidence and language; `OcrScanTable` records
  empty results as well, so zero-text photos are not rescanned forever.
  Tables are created on demand (no schema bump) and are cleaned up by
  `PhotoTable.remove()`, `remove_by_file()`, reimport and duplicate copy.
  Search and the Text panel read only the active engine key.
- Recognition runs on one worker.  Every SQLite read/write happens in the
  GTK-loop completion callback; a cancelled or failed job is not marked as
  scanned.  Missing Tesseract, helper, model pack, OpenCV or ONNX Runtime must
  degrade to an unavailable plugin, never a crash or a Vala build failure.
- `OcrIndexer.photo_changed(photo_id)` fires after one photo's stored result
  changes and `index_reset()` after an all-engine or per-engine delete.  The
  photo-page text panel refreshes only when its displayed photo changed, and
  both it and the Text in Photos page preserve list/detail selection and
  scroll positions while OCR jobs complete (`OcrTextPage` reconciles rows in
  place rather than clearing the model).
- Run helpers out of process with a watchdog.  Tesseract and
  `shotbetter-ocrd` are killed on host cancellation or after 60 seconds; never
  use blocking `spawn_sync` without a timeout.  Temp crops/prepared images are
  removed in `finally` blocks.
- ONNX packs are user-supplied directories (`pack.json`, `det.onnx`,
  `rec.onnx`, optional `cls.onnx`, `dict.txt` and the upstream licence).  The
  helper search order is `--models`, `$SHOTBETTER_OCR_MODELS`, the source-tree
  `<plugin>/models/ocr`, the module directory,
  `~/.local/share/shotbetter/models/ocr/`,
  then the system share directories.  Never download models automatically.
- The ONNX plugin selects a `low`, `medium` or `high` tier from the
  `tier` config key (default `medium`) and looks for `<base>/<tier>/pack.json`.
  Installed standard packs are PP-OCRv4 mobile (low), PP-OCRv5 mobile
  (medium) and PP-OCRv5 server (high).  A `SHOTBETTER_OCR_MODELS` value that
  points directly at a pack is treated as a custom override.  The engine key
  includes the tier and model id, so changing either rescans rather than
  mixing rows.  `tools/install-ocr-models.sh` downloads and SHA-256-verifies
  the packs; it is a manual tool, not part of the application build.
- The search scope selector supports Everything, Text in photos, Visual labels
  and Text + labels.  It is only shown while an OCR provider is enabled (and
  its separator follows it); a labels-only setup still searches labels through
  the default Everything scope.  Preserve the existing content-search pending
  behaviour:
  keep the previous result set while a label query is pending and apply one
  OCR/label union refresh; `SearchViewFilter.is_search_pending()` is the source
  of truth.  Text in photos must not start a label query.
- `tools/ocr-benchmark.sh` is development-only and compares the engines when
  both are available.  It is not part of the application build.
- The Tesseract plugin runs an OSD orientation pass when the `osd` language
  data is installed, rotates the prepared image before recognition, maps the
  returned boxes back to the original display orientation, and includes the OSD
  availability in the engine key (`prep3-osd` / `prep3-noosd`).  The ONNX
  helper uses its optional angle classifier for the same corrections.  Source
  tree helper/model lookups use `helpers/<name>` (never the old top-level
  directories).
- `/apps/shotbetter/analysis/ocr/min_confidence` (0..1, default 0) hides lines
  below the threshold in the Text panels, the box overlay, the Text in Photos
  page and OCR search.  It is edited from the OCR section of Preferences.
- The search syntax accepts double-quoted phrases plus `ocr:` and `label:`
  term operators.  `ContentSearch.SearchQuery` is the pure parser;
  `content_search_text()` strips `ocr:` terms from the label query.  The search
  bar also has a "Has text" toggle that filters the current view to photos with
  stored text for the active engine.
- `/apps/shotbetter/analysis/ocr/prefer_screenshots` only reorders automatic
  import work so screenshot-like names are recognized first; it never skips a
  photo.  The OCR preferences section has per-engine Rescan and Delete-data
  controls in addition to the all-engine delete.
