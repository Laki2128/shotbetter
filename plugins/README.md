# Shotbetter plugins

> **Writing a plugin?** Start with the full
> [plugin development guide](GUIDE.md).  It covers the API for humans and AI
> agents, threading, packaging, debugging, and a complete
> [example analysis plugin](old/shotbetter-example/).

Shotbetter uses its own small plugin system, **SPIT** (Shotbetter Pluggable
Interface Technology).  Plugins are ordinary shared libraries with a
`spit_entry_point` symbol.  They are loaded from:

- `~/.gnome2/shotbetter/plugins/` for user-installed plugins
- `<prefix>/lib/shotbetter/plugins/builtin/` for bundled plugins

Directories are searched recursively, except for a directory named `old`, which
holds archived plugins.  A user copy takes precedence over the
bundled copy with the same module ID.

## Building and installing bundled plugins

`./build.sh` builds the application and all plugins listed in `plugins.mk`.
Plugins are installed by `make install` next to the application library.  To
build only one plugin:

```sh
export PATH="../shotbetter-buildenv:$PATH"
make -C plugins/shotbetter-transitions
```

A plugin can be developed against the generated development files:

- `plugins/shotbetter-plugin-dev-1.0.vapi`
- `plugins/shotbetter-plugin-dev-1.0.h`
- `plugins/shotbetter-plugin-dev-1.0.deps`

## Extension points

An extension point is a Vala interface in the `Spit` namespace.  The host
registers extension points during startup; every loaded plugin that implements
the interface is then activated and appears in **Preferences → Plugins**.
Each extension point has its own interface version so that it can evolve
without breaking existing plugins.

Core extension points:

| Interface | Purpose |
| --- | --- |
| `Spit.Transitions.Descriptor` | Slideshow transitions |
| `Spit.MediaAnalysis.Descriptor` | OCR, labels, faces, captions, embeddings and quality |
| `Spit.MediaAnalysis.TextQuery` | Optional text-query encoder for an analysis provider |
| `Spit.Views.Descriptor` | Optional sidebar views such as People and Find Duplicates |

A plugin module implements:

```vala
public class ExampleModule : Object, Spit.Module {
    private Spit.Pluggable[] pluggables;

    public ExampleModule(GLib.File module_file) {
        pluggables = { new ExampleDescriptor() };
    }

    public unowned string get_id() { return "org.example.shotbetter.example"; }
    public unowned string get_module_name() { return "Example"; }
    public unowned string get_version() { return "1.0"; }
    public unowned Spit.Pluggable[]? get_pluggables() { return pluggables; }
}

public Spit.Module? spit_entry_point(Spit.EntryPointParams *params) {
    params->module_spit_interface = Spit.negotiate_interfaces(
        params->host_min_spit_interface, params->host_max_spit_interface,
        Spit.CURRENT_INTERFACE);

    return (params->module_spit_interface == Spit.UNSUPPORTED_INTERFACE)
        ? null : new ExampleModule(params->module_file);
}
```

Each pluggable implements `Spit.Pluggable` and the extension point interface.
`activation(bool enabled)` is delivered once when the host knows the plugin's
state.  Plugins are disabled by default unless their ID is listed as a core ID
by the extension point, so third-party plugins are opt-in.

## Writing a media analysis plugin

`Spit.MediaAnalysis` is designed for local-first intelligence:

1. Advertise the capabilities you implement via
   `get_capabilities()` (`OCR`, `OBJECT_LABELS`, `FACES`, `EMBEDDINGS`,
   `CAPTIONS`, `QUALITY`).
2. Return `true` from `supports()` for items you can handle.
3. Implement `analyze()`.  It is called on a worker thread, one item at a time,
   so it may block on a model or helper process.  Poll
   `host.is_cancelled()` between steps and report progress with
   `host.report_progress()`.
4. Return one `Spit.MediaAnalysis.Result` per detected text block, label,
   face, caption or vector.

Example OCR provider that shells out to Tesseract:

```vala
public class TesseractDescriptor : Object, Spit.Pluggable,
        Spit.MediaAnalysis.Descriptor {
    public Spit.MediaAnalysis.Capabilities get_capabilities() {
        return Spit.MediaAnalysis.Capabilities.OCR;
    }

    public bool supports(Spit.MediaAnalysis.MediaItem item) {
        return !item.is_video;
    }

    public Spit.MediaAnalysis.Result[] analyze(Spit.MediaAnalysis.MediaItem item,
            Spit.MediaAnalysis.HostInterface host) throws Error {
        string stdout_text, stderr_text;
        int status;
        Process.spawn_command_line_sync(
            "tesseract \"%s\" stdout".printf(item.file.get_path()),
            out stdout_text, out stderr_text, out status);

        if (status != 0 || stdout_text.strip() == "")
            return new Spit.MediaAnalysis.Result[0];

        return { Spit.MediaAnalysis.Result.text(stdout_text.strip()) };
    }
}
```

The plugin only produces plain results.  The host decides where they are
stored and how they are indexed.  This keeps optional analysis providers
decoupled from the application build, so a provider can be added without tying
Shotbetter to Tesseract, ONNX Runtime or a specific cloud service.

Heavy ML providers should keep the inference machinery out of process (spawn a
helper and communicate over pipes, or load a small local library).  That keeps
the GTK2/Vala 0.56 host robust even when a model or dependency is missing.

Shotbetter also ships two complete OCR providers: **OCR (Tesseract)** and
**OCR (ONNX)**.  The ONNX provider runs `ocrd/shotbetter-ocrd` with a
user-supplied PaddleOCR-style model pack.  Both implement the optional
`Spit.ExclusiveGroup` interface with the group `"ocr"`; the host enforces that
only one can be enabled and persists both states.  A third-party OCR provider
should do the same if it must not run beside the bundled engines.  See
`ocrd/README.md` for the helper protocol and model-pack format.

## Debugging

Run with:

```sh
SHOTBETTER_DEBUG=1 SHOTBETTER_LOG_FILE=:console: ./shotbetter
```

The log reports each searched directory, loaded module and load error.  Broken
modules are also listed in **Preferences → Plugins** instead of being silently
ignored.
