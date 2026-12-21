# Label embedding and content search

- `shotbetter-labeld` is an optional C++17/ONNX Runtime helper built from
  `shotbetter-plugins/helpers/labeld/` when OpenCV and ONNX Runtime development
  files are present.  It reads a model pack (pack.json, image.onnx,
  text.onnx, vocab.json, merges.txt) and never downloads anything.
- The helper reads the text encoder's integer input type from the graph, so
  both `int64` float exports and `int32` INT8-quantized exports work, and it
  masks the padded part of the context window in `attention_mask`.  Text
  prompts are prompt-ensembled over four templates and averaged.  The
  recommended small pack is the INT8 CLIP ViT-B/32 conversion from ReFra
  (`clip-vit-b32-quant-int8`, 512-d); see
  `shotbetter-plugins/helpers/labeld/README.md`.
- Content-search absolute floors in `src/contentsearch/SearchTypes.vala` are
  calibrated for INT8 CLIP score bands (`0.16..0.32`).  Do not raise
  `BALANCED_ABS_MIN` back toward float32 ViT-L values without re-measuring:
  doing so makes semantic search return nothing for the small packs.
- `shotbetter-plugins/plugins/shotbetter-label-analysis/` is distributed through
  the store and is disabled until installed and enabled.  It
  advertises `OBJECT_LABELS | SCENE_LABELS`, runs one long-lived
  `shotbetter-labeld serve` process and additionally implements the optional
  `Spit.MediaAnalysis.TextQuery` interface.  The plugin never opens the
  database, so persistence belongs to the host in a later stage.
- The helper serves concurrent image requests on a bounded worker pool sharing
  the one image session (`--workers N`), with a dedicated text worker so search
  queries do not queue behind image embeddings.  One process keeps one copy of
  both encoders in memory.  The plugin multiplexes requests by id without a
  round-trip mutex; host cancellation abandons a waiter and ignores its late
  response, while a 60 s timeout, stderr/EOF or protocol error fails all
  pending requests and restarts the helper with exponential backoff.  The host
  `LabelIndexer` runs a bounded worker pool (default
  `clamp(cpus / 2, 1, 4)`, override `SHOTBETTER_LABEL_WORKERS`) and persists
  embeddings in its GTK-loop completion callback.  `SHOTBETTER_LABEL_WORKERS`
  and `SHOTBETTER_LABEL_THREADS` tune the helper's concurrency and ONNX intra-op
  threads (default 1); parallel helper calls must not share the tokenizer
  outside its single text worker.
- `Spit.MediaAnalysis.Result.vector()` carries the model id, and text queries
  return `Spit.MediaAnalysis.TextEmbedding` with the same model id.  Never
  compare embeddings from different model ids.
- `tools/make-label-pack.py` is development-only and must not be part of the
  application build.  Model weights are not committed; keep their licence
  files with the pack.
- `PhotoEmbeddingTable` (schema version 16) stores one little-endian float32
  vector per `(photo_id, model_id)` plus `dim` and `created_at`;
  `LabelScanTable` is the per-model scan ledger.  `LabelIndexer` runs a bounded
  worker pool, resolves the current model through `Analysis.embed_text()`
  before a batch, filters already-embedded photos when dequeuing, and runs
  alongside face analysis at low automatic priority.  All SQLite writes happen
  in its GTK-loop completion callback.
- An attempt where a provider supported the photo but returned no embedding
  still writes a `LabelScanTable` row (with no matching embedding row), so
  failures are not retried by every automatic pass or shown as permanently
  pending.  Explicit scans and Analyze Photos retry them because they have no
  embedding.  When no provider supports a photo (for example the helper is
  absent), no scan row is written so installing the helper later works.
  `LabelIndexSummary` counts distinct eligible photos (online, not trashed/RAW,
  not in a blocked folder) for the active model; the toolbar shows only a
  compact `N photos not analysed` while photos are unattempted, plus active
  batch progress, and hides once every eligible photo has been attempted.
  Resolving a new model prunes rows for superseded models from both tables and
  resets a stale in-memory index.
- The Categories view is archived in `src/contentsearch/old/categories/` and
  is not built.  Its vocabulary, `CategoryLabelTable` cache, config keys and
  `ContentSearch.category_vocabulary_hash()` remain so it can be restored; the
  archive README lists the wiring that must be added back.
- Category vocabulary strings, when restored, are shipped English source
  strings passed through `GLib.dgettext()` for display only.  Prompts, model
  queries and rejection keys use the stable English identifiers; search text
  typed by the user is never translated.
- `CategoryLabelTable` caches normalized label vectors keyed by `(model_id,
  vocabulary_hash, label_id)`.  The vocabulary hash covers the ordered label
  ids, so changing the shipped vocabulary misses the cache instead of mixing
  vectors.

- **Photos → Analyze Photos** forces content-search embeddings for the current
  selection. It is hidden unless an enabled `OBJECT_LABELS`/`SCENE_LABELS`
  provider exists. The **Settings** page of the enabled Label Analysis plugin
  (Preferences → Plugins) scans the existing library, pauses/resumes and deletes
  only embedding and scan data.  Newly imported photos are accumulated during
  import and queued for automatic indexing only after all active and queued
  imports finish, alongside face and OCR analysis; master reimports queue the
  photo again after its content-search rows are cleared.  This requires an
  enabled provider; explicit Pause is still honoured.
- `src/contentsearch/` owns the in-memory flat embedding index, query cache,
  relative-rule scoring, search/category UI and `SearchRejectionTable`
  commands.  Scoring runs on a worker; results are emitted on the GTK loop and
  stale query serials are dropped.  `SearchRejectionTable` (schema version 17)
  stores user "not a match" corrections by normalized query key and survives
  re-embedding and model changes.
- The helper reports raw normalized embeddings and raw similarity only.  The
  host owns every threshold, sensitivity preset, ranking decision and user
  correction.  Do not move ABS_MIN/MARGIN or match cutoffs into
  `shotbetter-labeld`.
- Embeddings are derived data, never user tags.  Never write them into the tag
  tree or photo file metadata, and never compare vectors with different
  `model_id`s.  The in-memory index is one float32 value per dimension:
  100,000 photos at 512 dimensions is ~204.8 MB, while 500,000 is ~1.024 GB
  plus the photo-ID array and SQLite copy.  There is currently no lazy or
  float16 index; very large libraries should be documented as the practical
  limit.
- The index is loaded asynchronously.  `SearchService.ensure_index()` starts a
  `LoadJob`; `SearchIndex.install()` swaps in a prebuilt snapshot and
  `index_loaded` fires on the GTK loop.  `SearchService.prepare()` starts the
  load for the latest model when the search box is focused or the first query
  arrives, so the SQLite read overlaps typing and the text encoder; it is a
  no-op once a model is loaded or loading.  `read_embedding_vectors()` in
  `SearchIndex.vala` is the only worker-side database access: it opens its own
  connection and relies on WAL for a consistent snapshot.  Never touch
  `DatabaseTable.db` from that job.  Queries and Find Similar that arrive
  before the load completes are parked and dispatched after `index_loaded`;
  cancelling or changing the query must clear that parked state.
- `PhotoEmbeddingRow.embedding` and `SearchIndex.update()` use `float[]`;
  only the plugin-facing `Spit.MediaAnalysis` results use `double[]`.  Do not
  reintroduce per-photo `double[]` decoding into the index path.
- libgee 0.6 compares boxed value-type keys by pointer.  Every
  `Gee.HashMap<int64?, ...>` and `Gee.HashSet<int64?>` must be constructed with
  `Int64Keys.hash` and `Int64Keys.equal` (`src/util/Util.vala`), otherwise
  `has_key`/`contains`/`get` silently fail.
- `SHOTBETTER_DEBUG_SEARCH="query,query"` runs the development query logger;
  it reports text/scoring timings, sensitivity counts, top/bottom matches and
  the highest photo cut off by the relative margin.  Sensitivity presets and
  all constants live in `src/contentsearch/SearchTypes.vala`.
- The normal search box unions keyword matches with content matches after a
  350 ms debounce.  Content results are intersected with the current page by
  its existing search filter, so Library/Events/Tags/Albums/Favorites/Last
  Import all behave consistently.  While a content query is pending the page
  keeps the previous result set (it does not repaint with keyword-only
  matches) and shows **Searching photos...** until the new union is applied in
  one refresh; `SearchViewFilter.is_search_pending()` drives that state and
  `SearchService.cancel_query()` invalidates in-flight completions without
  dropping the last scores.  A compact status label beside the search box shows
  analysis progress or the count of unattempted eligible photos (with a
  tooltip; no catalogue query per photo), and the View → Sort Photos menu gains
  **Best Match** only while relevance scores exist.
- **Photos → Find Similar Photos** opens a transient **Similar to <title>**
  CollectionPage.  The Categories sidebar view is archived and does not
  currently appear.  Similar pages live in `src/contentsearch/` because
  plugins cannot import host UI namespaces.  Like `PersonPage`, it calls
  `LibraryWindow.reset_search_filters()` when opened or retargeted: the
  shared toolbar keeps camera/date tokens, text, rating and media filters
  across pages, and an inherited filter would hide the returned similar
  photos while the header still reports their count.  Reset before issuing
  the new `similar_to()` request because clearing also cancels in-flight
  content-search jobs.
