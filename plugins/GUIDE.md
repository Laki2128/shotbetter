# Shotbetter plugin development guide

This guide is for two audiences:

- **Humans** writing or maintaining a Shotbetter plugin.
- **AI coding agents** asked to add a plugin or an extension point.

It describes the current SPIT plugin system, the build rules, the extension
points that exist today, and a complete working example. Read the
[AI agent checklist](#ai-agent-checklist) at the end before making changes.

The reference implementation lives at
[`plugins/old/shotbetter-example/`](old/shotbetter-example/).

---

## 1. Quick start

Build the application and every bundled plugin:

```sh
./build.sh all
```

Install the application and plugins (`update-installed.sh` does the build for
you if needed):

```sh
./update-installed.sh
```

Run from the source tree:

```sh
HOME=/home/laki DISPLAY=:0 \
LD_LIBRARY_PATH=../shotbetter-buildenv/sysroot/lib \
./shotbetter --datadir="$HOME/.shotbetter-dev"
```

Open **Edit → Preferences → Plugins**. A newly built plugin appears under its
extension point. Third-party plugins are disabled by default; enable them with
the checkbox.

Debug plugin loading:

```sh
SHOTBETTER_DEBUG=1 SHOTBETTER_LOG_FILE=:console: ./shotbetter
```

---

## 2. Mental model

Shotbetter plugins are shared libraries (`.so`) loaded with `GModule`. Each
library is a **module**, and each module exposes one or more **pluggables**.

| Term | Meaning |
| --- | --- |
| **Module** | One `.so` file. Has an ID, a name, a version and a list of pluggables. |
| **Pluggable** | One feature inside a module. Implements `Spit.Pluggable` plus one extension-point interface. |
| **Extension point** | A typed hook registered by the host, for example `Spit.MediaAnalysis.Descriptor`. |
| **Host interface** | Services the host gives the plugin: config storage, cancellation, progress, module location. |
| **Activation** | Notification that the user enabled or disabled the pluggable. |

The host:

1. searches `~/.gnome2/shotbetter/plugins/` and
   `<prefix>/lib/shotbetter/plugins/`,
2. loads each shared library and calls its `spit_entry_point`,
3. collects pluggables,
4. registers extension points during application startup,
5. activates matching pluggables and shows them in Preferences.

A user-installed module wins over a bundled module with the same module ID.
Duplicate pluggable IDs are ignored.

### Load locations

| Location | Purpose |
| --- | --- |
| `~/.gnome2/shotbetter/plugins/` | user-installed plugins |
| `<prefix>/lib/shotbetter/plugins/builtin/` | bundled plugins installed by `make install` |
| `plugins/<name>/` next to the binary when running from the source tree | development builds |

Directories are searched recursively, except for a directory named `old`, which
holds archived plugins.

---

## 3. Repository layout for a plugin

A bundled plugin needs a directory under `plugins/` with:

```text
plugins/<name>/
├── Makefile
└── <name>.vala
```

Register it in `plugins/plugins.mk`:

```make
PLUGINS := \
	shotbetter-face-analysis \
	shotbetter-find-duplicates \
	shotbetter-label-analysis \
	shotbetter-transitions
```

The generic `Makefile` is tiny:

```make
PLUGIN := <name>

SRC_FILES := \
	<name>.vala

include ../Makefile.plugin.mk
```

That is enough: `../Makefile.plugin.mk` compiles the Vala sources, adds the
common `Resources.vala`, links a shared library, and uses
`shotbetter-plugin-dev-1.0` for the `Spit` interfaces.

If the plugin needs more pkg-config packages:

```make
PKGS := gio-2.0 gio-unix-2.0
```

If it needs extra link flags:

```make
PLUGIN_LDFLAGS := -lsomelibrary
```

Do **not** assign `CFLAGS` or `LDFLAGS` in a plugin Makefile: the top-level
build passes those on the command line and would override yours, dropping the
pkg-config include paths.

Generated files:

```text
plugins/shotbetter-plugin-dev-1.0.vapi   Vala API for plugin authors
plugins/shotbetter-plugin-dev-1.0.h      C header
plugins/shotbetter-plugin-dev-1.0.deps   pkg-config dependencies
```

These are build products; they are already ignored by Git.

---

## 4. The example plugin

`plugins/old/shotbetter-example/shotbetter-example.vala` is archived for
reference and is not built or installed. Restore the directory under `plugins/`
and add it to `plugins.mk` if you want to build it. It implements a harmless
**Media Analysis** provider. It does not use ML. It turns filename words into
object labels and returns a caption, which demonstrates the complete API:

- module ID and entry point,
- pluggable interface negotiation,
- a `Spit.MediaAnalysis.Descriptor`,
- capability flags,
- `supports()`,
- worker-thread `analyze()`,
- cancellation and progress,
- `Result` construction.

Once enabled, other host code can call `Analysis.analyze()` and receive its
results. The example is intentionally disabled by default because it has no
core ID.

`plugins/shotbetter-face-analysis/` implements `FACES` with the local
`shotbetter-faced` helper (`faced/` at the repository root). It is bundled but
disabled by default, so face analysis stays opt-in. The helper uses YuNet and
SFace models supplied by the user and returns normalized face boxes, five
landmarks, confidence and an L2-normalized embedding, plus the model ID.

`plugins/shotbetter-label-analysis/` is the optional CLIP-style embedding
provider. It is bundled but disabled by default and runs the local
`shotbetter-labeld` helper out of process.  It advertises object/scene labels
and also implements the optional `Spit.MediaAnalysis.TextQuery` interface so
the host can encode a free-text query with the same model.  The helper reports
only normalized embeddings and raw similarity numbers; the host owns every
threshold, sensitivity preset, ranking decision and user correction.  Model
packs are not bundled, and embeddings are only comparable when their stored
`model_id` matches the text encoder's `model_id`.  Embeddings are derived data:
never write them into tags or original file metadata.

The former **Undated Photos** sidebar view is archived in
`plugins/old/shotbetter-undated/` and is no longer built. It remains a useful
example of a view that displays library data and asks the host to make an
undoable change: it lists photos with a zero exposure time and calls
`Spit.Views.HostInterface.set_photo_dates()` for the selected thumbnails.

### Optional settings UI

A pluggable can optionally implement `Spit.Configurable` in addition to its
extension-point interface:

```vala
public Gtk.Widget create_settings_widget(Spit.HostInterface host) {
    Gtk.Entry entry = new Gtk.Entry();
    entry.set_text(host.get_config_string("language", "eng"));
    entry.changed.connect(() => host.set_config_string("language", entry.get_text()));

    return entry;
}
```

When such a pluggable is selected in **Edit → Preferences → Plugins**, the
**Settings** button opens a small host-owned dialog around the returned widget.
The host passes a config interface for the extension point's domain, so values
written here are the same ones the plugin reads during normal operation. The
plugin must not show the widget itself.

Run this to confirm it builds:

```sh
./build.sh all
```

Then enable **Filename Insights (example)** in Preferences → Plugins.

### Optional exclusivity

A pluggable that must not be enabled beside a sibling can implement
`Spit.ExclusiveGroup`:

```vala
public interface ExclusiveGroup : Object {
    public abstract string get_exclusive_group();
}
```

Return the same stable group string from every competing pluggable, for example
`"ocr"`.  The host disables the other member when either is enabled, persists
both states, and normalises a stale settings file at startup.  The bundled
**OCR (Tesseract)** and **OCR (ONNX)** providers are the reference
implementation.  Exclusivity is enforced by the host, not only by the
Preferences checkbox, so a third-party OCR provider should implement the same
interface.

---

## 5. Writing a module

Every module must export a C entry point named `spit_entry_point`:

```vala
public Spit.Module? spit_entry_point(Spit.EntryPointParams *params) {
    params->module_spit_interface = Spit.negotiate_interfaces(
        params->host_min_spit_interface,
        params->host_max_spit_interface,
        Spit.CURRENT_INTERFACE);

    return (params->module_spit_interface != Spit.UNSUPPORTED_INTERFACE)
        ? new MyModule(params->module_file) : null;
}
```

The module object:

```vala
private class MyModule : Object, Spit.Module {
    private Spit.Pluggable[] pluggables = new Spit.Pluggable[0];

    public MyModule(GLib.File module_file) {
        // module_file.get_parent() is the directory containing the .so.
        pluggables += new MyPluggable();
    }

    public unowned string get_module_name() { return "My Plugin"; }
    public unowned string get_version() { return "1.0"; }
    public unowned string get_id() { return "org.example.shotbetter.myplugin"; }
    public unowned Spit.Pluggable[]? get_pluggables() { return pluggables; }
}
```

Use reverse-DNS IDs, for example
`org.example.shotbetter.myplugin`. IDs must be unique and stable across
releases because they are the key for saved settings.

### Module lifecycle

- The module object is created by `spit_entry_point`.
- The host keeps the module loaded for the lifetime of the process.
- Dropping the last module reference unloads the library.
- Do not call `gtk_main()` or create an application instance from a plugin.

---

## 6. Writing a pluggable

Every pluggable implements `Spit.Pluggable` plus one extension-point
interface:

```vala
private class MyAnalyzer : Object, Spit.Pluggable,
    Spit.MediaAnalysis.Descriptor {

    public int get_pluggable_interface(int min_host_interface,
        int max_host_interface) {
        return Spit.negotiate_interfaces(min_host_interface, max_host_interface,
            Spit.MediaAnalysis.CURRENT_INTERFACE);
    }

    public unowned string get_id() {
        return "org.example.shotbetter.myplugin.analyzer";
    }

    public unowned string get_pluggable_name() {
        return "My Analyzer";
    }

    public void get_info(out Spit.PluggableInfo info) {
        info = Spit.PluggableInfo(); // required in current Vala
        info.version = "1.0";
        info.brief_description = "What this plugin does.";
        info.authors = "Your Name";
        info.copyright = "Copyright 2026 Your Name";
        info.license = "LGPL-2.1-or-later";
        info.is_license_wordwrapped = false;
    }

    public void activation(bool enabled) {
        // Optional: acquire or release long-lived resources.
    }
}
```

### Important rules

- Always initialize `out Spit.PluggableInfo info` with
  `info = Spit.PluggableInfo();`.
- `activation()` is informational. It can be called once when the extension
  point registers. Do not rely on it being called again for every action.
- Disabling a plugin does not destroy objects already handed to the host.
  Release caches and helpers you own.
- Keep `get_id()` and module IDs stable. Changing them loses user settings.
- Do not touch GTK widgets from analysis/worker callbacks.

---

## 7. Extension points

| Interface | Registered by | Use for |
| --- | --- | --- |
| `Spit.Transitions.Descriptor` | Slideshow unit | slideshow transition effects |
| `Spit.MediaAnalysis.Descriptor` | Analysis unit | OCR, labels, faces, embeddings, captions, quality |
| `Spit.Views.Descriptor` | Library unit | optional sidebar views such as People |
| `Spit.VideoPlayback.Descriptor` | Library unit | in-window video players |

Core IDs in `Plugins.register_extension_point()` mark bundled plugins as
enabled by default. The example plugin has no core ID, so it starts disabled.

### 7.1 Media analysis

The interface is in `src/plugins/AnalysisInterfaces.vala`:

```vala
namespace Spit.MediaAnalysis {
    public const int CURRENT_INTERFACE = 0;

    [Flags]
    public enum Capabilities {
        NONE = 0,
        OCR = 1 << 0,
        OBJECT_LABELS = 1 << 1,
        SCENE_LABELS = 1 << 2,
        FACES = 1 << 3,
        EMBEDDINGS = 1 << 4,
        CAPTIONS = 1 << 5,
        QUALITY = 1 << 6,
        ALL = 0x7FFFFFFF
    }

    public enum ResultKind {
        TEXT, OBJECT_LABEL, SCENE_LABEL, FACE,
        EMBEDDING, CAPTION, QUALITY
    }

    public class MediaItem : Object {
        public File file { get; private set; }
        public int64 media_id { get; private set; }
        public bool is_video { get; private set; }
        public int width { get; private set; }
        public int height { get; private set; }
        public string? title { get; private set; }
    }

    public class Result : Object {
        public ResultKind kind { get; private set; }
        public string? value { get; private set; }
        public double confidence { get; private set; }
        public string? language { get; private set; }
        public double[]? embedding { get; private set; }
        public double[]? landmarks { get; private set; }
        public string? model_id { get; private set; }
        public string? provider_id { get; set; }
    }

    public interface HostInterface : Spit.HostInterface {
        public abstract bool is_cancelled();
        public abstract void report_progress(double fraction, string? message);
    }

    public interface Descriptor : Object, Spit.Pluggable {
        public abstract Capabilities get_capabilities();
        public abstract bool supports(MediaItem item);
        public abstract Result[] analyze(MediaItem item,
            HostInterface host) throws Error;
    }
}
```

`analyze()` is called on a worker thread, one item at a time. It may block while
running a model or helper process. Poll `host.is_cancelled()` between expensive
steps. Return an empty array when there is nothing useful to report. Throwing
an error fails only the current item.

The host-side entry point is `src/analysis/Analysis.vala`:

```vala
Gee.Collection<Spit.MediaAnalysis.Result> Analysis.analyze(
    Spit.MediaAnalysis.MediaItem item,
    Spit.MediaAnalysis.Capabilities required = Spit.MediaAnalysis.Capabilities.NONE,
    Cancellable? cancellable = null);
```

Call it from a `BackgroundJob` (or another worker context), never directly from
the GTK main loop. The current API returns results; persistence and search
indexing are host responsibilities and are not implemented by the example.

#### Result helpers

```vala
Spit.MediaAnalysis.Result.text("receipt total 12.99", 0.92);
Spit.MediaAnalysis.Result.object_label("dog", 0.87);
Spit.MediaAnalysis.Result.scene_label("beach", 0.74);
Spit.MediaAnalysis.Result.caption("A dog on a beach at sunset", 0.61);
Spit.MediaAnalysis.Result.quality(0.83);
Spit.MediaAnalysis.Result.vector(embedding_values);
Spit.MediaAnalysis.Result.face(0.1, 0.2, 0.3, 0.4, 0.97, landmarks, embedding,
    "yunet-2023mar+sface-2021dec");
```

A face result carries a normalized box, `confidence`, five normalized
landmarks in `landmarks` (x/y pairs), an L2-normalized `embedding`, and the
`model_id` that produced it. Embeddings from different models must never be
compared.

#### OCR example

An OCR plugin can spawn Tesseract from `analyze()`:

```vala
public Spit.MediaAnalysis.Result[] analyze(
    Spit.MediaAnalysis.MediaItem item,
    Spit.MediaAnalysis.HostInterface host) throws Error {

    if (host.is_cancelled())
        return new Spit.MediaAnalysis.Result[0];

    string stdout_text, stderr_text;
    int status;
    Process.spawn_command_line_sync(
        "tesseract \"%s\" stdout".printf(item.file.get_path()),
        out stdout_text, out stderr_text, out status);

    if (status != 0 || stdout_text.strip() == "")
        return new Spit.MediaAnalysis.Result[0];

    return { Spit.MediaAnalysis.Result.text(stdout_text.strip()) };
}
```

Add `PKGS := gio-2.0` if you use GIO process APIs.

The bundled **OCR (Tesseract)** plugin is a fuller example: it bounds the image
decode, applies EXIF orientation, parses Tesseract TSV into normalized line
boxes and implements `ScanKey` so the host rescans when the version, language
or preprocessing changes.  The **OCR (ONNX)** plugin runs
`ocrd/shotbetter-ocrd` and parses the helper's JSON.  Both implement
`Spit.ExclusiveGroup("ocr")` and must not be enabled together.

#### Text queries

An analysis provider that can encode free text with the same model as its image
embeddings can additionally implement `Spit.MediaAnalysis.TextQuery`:

```vala
public interface TextQuery : Object {
    public abstract TextEmbedding? embed_text(string query,
        Cancellable? cancellable) throws Error;
}

public class TextEmbedding : Object {
    public double[] embedding { get; private set; }
    public string model_id { get; private set; }
}
```

The host calls `Analysis.embed_text()` from a worker thread.  Providers that
use one helper process for both image and text work must serialise the
requests internally; the bundled label plugin uses a mutex around a single
`serve` process, which keeps one copy of the image and text models in memory
instead of two.  Return null when the query cannot be encoded.  The `model_id`
must match the id stored with the image embeddings; never compare vectors from
different models.

Image embeddings are returned as `Result.vector(embedding, model_id)`.  The
host still decides thresholds, ranking and any user corrections.  Search-box
integration, find-similar, the Categories overview and correction commands all
live in the host `src/contentsearch/` unit because plugins cannot import host
namespaces.  A disabled provider removes those UI surfaces; re-enabling it
reuses the stored embeddings without forcing a rescan.

#### AI / model example

For an ONNX/OpenCV/Python helper:

1. advertise `OBJECT_LABELS`, `SCENE_LABELS`, `FACES`, `EMBEDDINGS`, etc.;
2. spawn the helper from `analyze()`;
3. pass the image path and read back JSON/CSV over stdout;
4. convert each item to a `Result`;
5. respect cancellation and keep memory bounded.

Keep heavy inference out of process when practical. That keeps the GTK2 host
alive if a model or native dependency crashes.

### 7.2 Library views

The interface is in `src/plugins/ViewInterfaces.vala`:

```vala
namespace Spit.Views {
    public const int CURRENT_INTERFACE = 3;

    public class PersonSummary : Object {
        public int64 id { get; private set; }
        public string? name { get; private set; }
        public int64 cover_face_id { get; private set; }
        public int face_count { get; private set; }
    }

    public interface HostInterface : Spit.HostInterface {
        public abstract PersonSummary[] get_people();
        public abstract int64[] get_person_photo_ids(int64 person_id);
        public abstract Gdk.Pixbuf? get_face_thumbnail(int64 face_id, int size);
        public abstract Gdk.Pixbuf? get_photo_thumbnail(int64 photo_id, int size);
        public abstract void rename_person(int64 person_id, string? name);
        public abstract void merge_people(int64 target_person_id, int64 source_person_id);
        public abstract void delete_person(int64 person_id);
        public abstract void open_photo(int64 photo_id);
        public abstract UndatedPhoto[] get_undated_photos();
        public abstract void set_photo_dates(int64[] photo_ids, int64[] timestamps);
    }

    public interface Descriptor : Object, Spit.Pluggable {
        public abstract unowned string get_view_name();
        public abstract string? get_view_icon_name();
        public abstract Spit.MediaAnalysis.Capabilities get_required_capabilities();
        public abstract SearchCapabilities get_search_capabilities();
        public abstract Gtk.Widget create_view_widget(HostInterface host);
    }
}
```

The host wraps `create_view_widget(host)` in a Page and adds one sidebar entry
per view plugin. A view is only shown while all capabilities returned by
`get_required_capabilities()` are supplied by an enabled media analyzer. For
example, a People view plugin can require `FACES`, so enabling face analysis
adds the view and disabling it removes the view again. Such a view can fetch
clusters, thumbnails and photo IDs through the host interface without importing
application-only namespaces. `delete_person()` forgets a cluster (clears the
person assignment) without deleting photos or their face rows.

`get_search_capabilities()` controls the shared search toolbar. Returning
`SearchCapabilities.TEXT` shows only the search box, like the Events directory;
returning `ALL` shows the full photo filters, like the Library page. A future
person detail view can therefore use the full bar while the People overview
stays text-only.

Use `Capabilities.NONE` for a view that should always be available. The
returned widget must be self-contained and may use GTK; do not import
application-only namespaces such as `Page`, `Library`, or `Analysis`.

`get_undated_photos()` lists photos whose library exposure time is still zero.
`set_photo_dates()` takes matching arrays of photo IDs and Unix timestamps; the
host applies the change on the GTK thread as one undoable command and attaches
photos that had no event to the matching day's event.  This keeps date editing
inside the host while still letting a view own its own presentation.  The
archived `plugins/old/shotbetter-undated/` plugin is a complete example: it shows thumbnails,
lets the user select several photos or all of them, accepts a `YYYY-MM-DD`
date, can use each photo's file modification time instead, and can automatically
date undated photos from their file mtime as a persistent option.  Its
thumbnail loader fetches only the visible range plus a small buffer, one item
per idle callback, so large libraries open without decoding every photo.

### 7.3 Slideshow transitions

`Spit.Transitions.Descriptor` creates an `Effect`. See
`plugins/shotbetter-transitions/` for three complete implementations. Effects
must not block and should tolerate skipped/out-of-order frames. The host calls
`paint()` on the GTK thread.

### 7.4 Video playback

`Spit.VideoPlayback.Descriptor` (in `src/plugins/VideoInterfaces.vala`) lets a
plugin play videos inside the main window. The host asks enabled providers for
a `Player`, embeds its widget in a transient page, and forwards the page menu
commands to it. Providers that cannot start (missing engine, unsupported
display) return false from `is_available()`; the host then falls back to the
system video player.

```vala
public interface Player : Object {
    public abstract Gtk.Widget get_widget();
    public abstract Gtk.Toolbar get_toolbar();
    public abstract void open(string path, string? title);
    public abstract void close();
    public abstract void play();
    public abstract void pause();
    public abstract void toggle_pause();
    public abstract void stop();
    public abstract void seek_relative(double seconds);
    public abstract void adjust_volume(double delta);
    public abstract void toggle_mute();
}
```

The bundled `plugins/shotbetter-mpv-player/` is the reference implementation.
It loads the system `libmpv` at runtime with `GModule`, renders into the X11
window of a `GtkDrawingArea` through mpv's `wid` option, and keeps a GTK control
bar. Player methods run on the GTK main thread; `close()` must release the
engine and must be safe to call more than once.

---

## 8. Configuration and host services

Every pluggable receives a host object through its extension-point method or
constructor. `Spit.HostInterface` provides persistent config:

```vala
bool use_cache = host.get_config_bool("use_cache", true);
host.set_config_bool("use_cache", false);

int min_dpi = host.get_config_int("min_dpi", 150);
string? language = host.get_config_string("language", "eng");
double threshold = host.get_config_double("threshold", 0.5);
host.unset_config_key("language");
```

Values are namespaced by the host under the plugin ID, so keys only need to be
unique inside your plugin.

`Spit.MediaAnalysis.HostInterface` adds:

```vala
bool cancelled = host.is_cancelled();
host.report_progress(0.5, "Half way");
```

Do not use GSettings or GConf directly from a plugin; the host config API keeps
the plugin portable and easy to reset.

---

## 9. Threading and performance

- `MediaAnalysis.analyze()` runs on a worker thread. Do not call GTK or widget
  code from it.
- Return promptly when `is_cancelled()` is true.
- A plugin should not start its own thread pool for every image. Reuse helpers
  or processes across calls.
- Cache large models and release them when `activation(false)` arrives.
- Keep results bounded. A single page of recognized text is fine; do not return
  thousands of near-duplicate labels.
- Handle missing external programs and models with a normal error or an empty
  result. Never crash the host.

---

## 10. Build, install, and test

### Build

```sh
./build.sh all
```

The app, thumbnailer and every plugin in `plugins/plugins.mk` are built.

Build one plugin directly (requires the bundled Vala toolchain on `PATH`):

```sh
export PATH="../shotbetter-buildenv:$PATH"
make -C plugins/shotbetter-transitions
```

### Install

```sh
make install PREFIX=/usr
```

or, for the installed copy on this machine:

```sh
./update-installed.sh
```

Bundled plugins and their resources go to
`/usr/lib/shotbetter/plugins/builtin/`.

### Test checklist

- `./build.sh all` exits 0.
- The `.so` exists at `plugins/<name>/<name>.so`.
- `make install DESTDIR=/tmp/stage PREFIX=/usr` places the `.so` under
  `usr/lib/shotbetter/plugins/builtin/`.
- Run with `SHOTBETTER_DEBUG=1` and look for
  `Loaded SPIT module "<name>"`.
- Open **Edit → Preferences → Plugins** and confirm the category and plugin
  appear.
- Enable the plugin; the checkbox and
  `~/.config/shotbetter/settings.ini` should agree.
- Exercise the feature and check the log for warnings.
- Disable the plugin and verify it stops being used.

---

## 11. Distribution

A user can install a plugin by copying its `.so` and any adjacent data files
into:

```text
~/.gnome2/shotbetter/plugins/
```

Keep the module ID stable so upgrades replace the old module cleanly.

When shipping a plugin that needs a `pkg-config` dependency, document it in
your README and set `PKGS` in the plugin Makefile. Plugins are linked with
`-nostdlib` and resolve host symbols at load time; they do not link against the
Shotbetter executable.

### Security and privacy

- Media analysis and AI processing should be local-first and opt-in.
- Do not upload photos without explicit user action and clear disclosure.
- Do not store image content in global config keys.
- Treat filenames, metadata and recognized text as untrusted input.
- If you write temporary files, remove them in `finally` blocks.

---

## 12. Troubleshooting

| Symptom | Likely cause |
| --- | --- |
| Extension point shows “No plugins installed” | plugin was not built, not installed, or has the wrong module ID |
| Plugin missing under Preferences → Plugins | module failed to load; check the “Failed plugins” section and debug log |
| `fatal error: glib.h: No such file` | plugin Makefile overrode `CFLAGS`; use `PKGS` instead |
| Vala error “Creation method of abstract class cannot be public” | make abstract constructors `protected` |
| `Use of possibly unassigned parameter info` | initialize `out Spit.PluggableInfo` |
| Checkbox does not reflect changes | the model was not updated; see `ManifestWidget.vala` for the host-side pattern |
| Duplicate module warning | two copies of the same module ID are installed |

---

## 13. AI agent checklist

Use this when an AI agent is asked to create or modify a plugin.

### Before writing code

1. Read:
   - `src/plugins/SpitInterfaces.vala`
   - `src/plugins/AnalysisInterfaces.vala` (or the relevant extension file)
   - `src/plugins/mk/interfaces.mk`
   - `plugins/plugins.mk`
   - `plugins/Makefile.plugin.mk`
   - the closest existing plugin (`shotbetter-transitions` or an analysis
     plugin)
2. Identify the extension point. Do not invent a new API when an existing one
   fits.
3. Decide whether the feature belongs in a plugin or in core. Plugins are best
   for optional providers; they should not depend on private application
   classes that are not exported through `Spit`.

### Invariants

- Target Vala 0.56, GTK2, and the legacy ABI. Do not use modern Vala syntax
  that the bundled compiler does not support.
- Plugin code may reference only:
  - the `Spit` interfaces,
  - GLib/GObject/GIO/GDK/GTK (add packages to `PKGS` as needed),
  - resources explicitly exposed through a host interface.
- Plugin source must not import application-only namespaces such as
  `Plugins`, `Analysis`, `Photo`, or `Library`.
- Always export exactly one `spit_entry_point` with the signature shown above.
- Every pluggable must implement `Spit.Pluggable` and one extension interface.
- Initialize every `out` struct.
- Use `protected` constructors for abstract Vala classes.
- Keep IDs reverse-DNS and stable.
- Do not edit generated files (`*.c`, `*.o`, `*.so`, generated `.vapi`/`.h`).
- Add new bundled plugins to `plugins/plugins.mk`.
- If you add a source file with new interfaces, add it to
  `src/plugins/mk/interfaces.mk` and the plugin unit `UNIT_FILES`.

### Build and test commands

```sh
./build.sh all
make install DESTDIR=/tmp/shotbetter-stage PREFIX=/usr \
    DISABLE_ICON_UPDATE=1 DISABLE_DESKTOP_UPDATE=1 DISABLE_HELP_INSTALL=1
```

Then verify the installed tree contains:

```text
/tmp/shotbetter-stage/usr/lib/shotbetter/plugins/builtin/<plugin>.so
```

Runtime smoke test:

```sh
SHOTBETTER_DEBUG=1 SHOTBETTER_LOG_FILE=:console: ./shotbetter \
    --datadir=/tmp/shotbetter-plugin-test
```

Look for `Loaded SPIT module`.

### Common Vala 0.56 pitfalls

- `out` parameters: assign a new struct/object before use.
- Abstract classes cannot have public creation methods; use `protected`.
- `Gtk.TreeView` / UI work must stay on the GTK thread.
- `File` is `GLib.File`; `Process` requires `gio-2.0`.
- Arrays are value types in Vala; return a fresh array for each result.
- Compilation uses `--fatal-warnings`; warnings fail the plugin build.

### Definition of done

- `./build.sh all` succeeds.
- The example/test plugin loads in the debug log.
- Preferences shows the plugin under the correct extension point.
- Enabling/disabling persists in `settings.ini`.
- No generated artifacts are committed.
- The guide and example still match the code if an interface changed.

---

## 14. Copy-paste template

```vala
extern const string _VERSION;

public Spit.Module? spit_entry_point(Spit.EntryPointParams *params) {
    params->module_spit_interface = Spit.negotiate_interfaces(
        params->host_min_spit_interface, params->host_max_spit_interface,
        Spit.CURRENT_INTERFACE);

    return (params->module_spit_interface != Spit.UNSUPPORTED_INTERFACE)
        ? new ExampleModule(params->module_file) : null;
}

private class ExampleModule : Object, Spit.Module {
    private Spit.Pluggable[] pluggables = new Spit.Pluggable[0];

    public ExampleModule(GLib.File module_file) {
        pluggables += new ExampleDescriptor();
    }

    public unowned string get_module_name() { return "Example"; }
    public unowned string get_version() { return _VERSION; }
    public unowned string get_id() { return "org.example.shotbetter.example"; }
    public unowned Spit.Pluggable[]? get_pluggables() { return pluggables; }
}

private class ExampleDescriptor : Object, Spit.Pluggable,
    Spit.MediaAnalysis.Descriptor {

    public int get_pluggable_interface(int min_host_interface,
        int max_host_interface) {
        return Spit.negotiate_interfaces(min_host_interface, max_host_interface,
            Spit.MediaAnalysis.CURRENT_INTERFACE);
    }

    public unowned string get_id() {
        return "org.example.shotbetter.example.analyzer";
    }

    public unowned string get_pluggable_name() { return "Example Analyzer"; }

    public void get_info(out Spit.PluggableInfo info) {
        info = Spit.PluggableInfo();
        info.version = _VERSION;
        info.brief_description = "An example media analyzer.";
        info.authors = "Your Name";
        info.license = "LGPL-2.1-or-later";
        info.is_license_wordwrapped = false;
    }

    public void activation(bool enabled) { }

    public Spit.MediaAnalysis.Capabilities get_capabilities() {
        return Spit.MediaAnalysis.Capabilities.OBJECT_LABELS;
    }

    public bool supports(Spit.MediaAnalysis.MediaItem item) {
        return !item.is_video;
    }

    public Spit.MediaAnalysis.Result[] analyze(
        Spit.MediaAnalysis.MediaItem item,
        Spit.MediaAnalysis.HostInterface host) throws Error {

        if (host.is_cancelled())
            return new Spit.MediaAnalysis.Result[0];

        host.report_progress(1.0, "Done");

        return { Spit.MediaAnalysis.Result.object_label("example", 0.5) };
    }
}
```
