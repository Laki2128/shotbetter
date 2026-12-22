# Import performance invariants

Import performance invariants: the preparation stage only hashes and stats files
on a persistent bounded worker pool (`PrepareFilesJob`; workers pull without a
per-batch barrier and the coordinator emits results in original order). The
coordinator delivers prepared-file clusters without holding its worker mutex
across the interlocked GTK callback. Import and prepare concurrency is capped
(default at most 4 workers; `SHOTBETTER_IMPORT_WORKERS` overrides it) so a
large import leaves CPU and disk bandwidth for the UI. Plain Vala classes used by import workers (`PhotoImportParams`,
`VideoImportParams`, `Thumbnails`, metadata helpers, etc.) are registered on
the main thread in `Application.warm_up_types()` before any worker pool
starts; adding another plain class to an import worker path requires the same
warm-up because Vala fundamental type registration is not thread-safe.
Import callbacks use
`Priority.DEFAULT_IDLE`; startup verification/tombstone scan work stays at
`Priority.LOW` and batches its progress updates. EXIF hashes and thumbnails come
from the single metadata parse and single image decode in the import worker
(`generate_for_photo` decodes the largest size and scales the smaller size from
it); metadata parsed while choosing a copy destination is passed through
`PhotoImportParams.preloaded_metadata` rather than parsed again, and libexif is
loaded lazily only when `flatten_exif()` is needed. Prepared-file clusters are
processed with periodic yields, ready database inserts run in nested
transactions, and ready sources are integrated in batches of 64 on the GTK main
loop. Photo membership changes must not trigger whole-library People keyword
refreshes; face/person changes use `People.Notifier.changed`, while add/remove
uses `photos_changed` and participants coalesce keyword alterations.
Custom import directory patterns are validated as safe relative paths:
absolute paths, backslashes and `.`/`..` components are rejected or fall back
to the default date pattern, so imports cannot escape the library root.
Automatic label, face and OCR analysis is gated by `Analysis.ImportGate`:
`BatchImport` active imports, LibraryMonitor auto-import queues and a 1.5 s
settle period pause all analyzers (independent of user pause/resume), and
auto-import waits for a short filesystem quiet period (bounded wait), skips
configured blocked folders, and suppresses duplicate imports. Default automatic
face/label concurrency is capped at 4/2 workers. Import completion is tracked
independently of the 125 ms preview animation.
