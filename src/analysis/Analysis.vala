/* Copyright 2026
 *
 * This software is licensed under the GNU Lesser General Public License
 * (version 2.1 or later).  See the COPYING file in this distribution.
 */

/**
 * Host-side entry point for the media-analysis extension point.
 *
 * The library does not need to know how OCR or image classifiers work; it only
 * needs to discover enabled providers and hand them {@link Spit.MediaAnalysis.MediaItem}
 * objects.  Future import/indexing code should call Analysis.analyze() from a
 * background job and persist the returned results through the analysis table.
 */
namespace Analysis {

// The bundled Tesseract provider ships with the application and is enabled by default.
// Third-party media analyzers remain opt-in.
private const string TESSERACT_OCR_PLUGIN_ID = "org.laki.shotbetter.ocr.tesseract";

public void init() throws Error {
    // Face Analysis is bundled but deliberately omitted here: a core ID is
    // enabled by default, and face recognition is opt-in.
    string[] core_ids = { TESSERACT_OCR_PLUGIN_ID };
    Plugins.register_extension_point(typeof(Spit.MediaAnalysis.Descriptor), _("Media Analysis"),
        "system-search", core_ids,
        _("Optional OCR, labels, faces, captions and other local or remote image analysis"),
        "analysis");
}

public void terminate() {
}

/**
 * Returns every enabled analysis provider, optionally restricted to providers
 * that implement at least one of the requested capabilities.
 */
public Gee.Collection<Spit.MediaAnalysis.Descriptor> get_analyzers(
    Spit.MediaAnalysis.Capabilities required = Spit.MediaAnalysis.Capabilities.NONE) {
    Gee.Collection<Spit.MediaAnalysis.Descriptor> analyzers =
        new Gee.ArrayList<Spit.MediaAnalysis.Descriptor>();

    Gee.Collection<Spit.Pluggable> pluggables = Plugins.get_pluggables_for_type(
        typeof(Spit.MediaAnalysis.Descriptor), Plugins.compare_pluggable_names);
    foreach (Spit.Pluggable pluggable in pluggables) {
        Spit.MediaAnalysis.Descriptor? descriptor = pluggable as Spit.MediaAnalysis.Descriptor;
        if (descriptor == null)
            continue;

        if (required != Spit.MediaAnalysis.Capabilities.NONE
            && (descriptor.get_capabilities() & required) == 0) {
            continue;
        }

        analyzers.add(descriptor);
    }

    return analyzers;
}

/**
 * Returns the union of capabilities offered by enabled providers.
 */
public Spit.MediaAnalysis.Capabilities get_capabilities() {
    Spit.MediaAnalysis.Capabilities capabilities = Spit.MediaAnalysis.Capabilities.NONE;
    foreach (Spit.MediaAnalysis.Descriptor descriptor in get_analyzers())
        capabilities |= descriptor.get_capabilities();

    return capabilities;
}

/**
 * Returns enabled providers that can encode a text query with their image
 * model.  Implementations are discovered through the optional TextQuery
 * interface, so ordinary analysis plugins do not need to implement it.
 */
public Gee.Collection<Spit.MediaAnalysis.TextQuery> get_text_query_providers() {
    Gee.ArrayList<Spit.MediaAnalysis.TextQuery> providers =
        new Gee.ArrayList<Spit.MediaAnalysis.TextQuery>();

    Gee.Collection<Spit.Pluggable> pluggables = Plugins.get_pluggables_for_type(
        typeof(Spit.MediaAnalysis.Descriptor), Plugins.compare_pluggable_names);
    foreach (Spit.Pluggable pluggable in pluggables) {
        Spit.MediaAnalysis.TextQuery? provider = pluggable as Spit.MediaAnalysis.TextQuery;
        if (provider != null)
            providers.add(provider);
    }

    return providers;
}

/**
 * Encodes a free-text query with the first enabled provider that supports text
 * queries.  This method blocks and must be called from a worker thread, never
 * from the GTK main loop.
 */
public Spit.MediaAnalysis.TextEmbedding? embed_text(string query,
    Cancellable? cancellable = null) {
    if (query.strip() == "")
        return null;

    foreach (Spit.MediaAnalysis.TextQuery provider in get_text_query_providers()) {
        if (cancellable != null && cancellable.is_cancelled())
            return null;

        try {
            Spit.MediaAnalysis.TextEmbedding? result = provider.embed_text(query, cancellable);
            if (result != null && result.embedding.length > 0)
                return result;
        } catch (Error err) {
            warning("Text embedding provider failed: %s", err.message);
        }
    }

    return null;
}

/**
 * Runs every matching provider over one item and returns their results.
 *
 * This method blocks and must be called from a worker thread, not the GTK main
 * loop.  It deliberately does not persist anything: callers decide how results
 * are stored (for example in an analysis table that feeds search).
 */
public Gee.Collection<Spit.MediaAnalysis.Result> analyze(Spit.MediaAnalysis.MediaItem item,
    Spit.MediaAnalysis.Capabilities required = Spit.MediaAnalysis.Capabilities.NONE,
    Cancellable? cancellable = null) {
    Gee.ArrayList<Spit.MediaAnalysis.Result> results =
        new Gee.ArrayList<Spit.MediaAnalysis.Result>();

    foreach (Spit.MediaAnalysis.Descriptor descriptor in get_analyzers(required)) {
        if (cancellable != null && cancellable.is_cancelled())
            break;

        if (!descriptor.supports(item))
            continue;

        AnalysisHost host = new AnalysisHost(descriptor, cancellable);
        try {
            Spit.MediaAnalysis.Result[]? item_results = descriptor.analyze(item, host);
            if (item_results == null)
                continue;

            foreach (Spit.MediaAnalysis.Result result in item_results) {
                if (result == null)
                    continue;

                result.provider_id = descriptor.get_id();
                results.add(result);
            }
        } catch (Error err) {
            warning("Media analysis provider %s failed on %s: %s", descriptor.get_id(),
                item.file.get_path(), err.message);
        }
    }

    return results;
}

private class AnalysisHost : Plugins.StandardHostInterface,
    Spit.MediaAnalysis.HostInterface {
    private Cancellable? cancellable;

    public AnalysisHost(Spit.Pluggable pluggable, Cancellable? cancellable) {
        base (pluggable, "analysis");
        this.cancellable = cancellable;
    }

    public bool is_cancelled() {
        return cancellable != null && cancellable.is_cancelled();
    }

    public void report_progress(double fraction, string? message) {
        debug("Analysis progress %.0f%%%s", fraction * 100.0,
            (message != null) ? ": " + message : "");
    }
}

}
