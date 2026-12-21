/* SPDX-License-Identifier: GPL-3.0-or-later
 * Copyright 2026
 *
 * This program is free software: you can redistribute it and/or modify
 * it under the terms of the GNU General Public License as published by
 * the Free Software Foundation, either version 3 of the License, or
 * (at your option) any later version.
 *
 * This program is distributed in the hope that it will be useful,
 * but WITHOUT ANY WARRANTY; without even the implied warranty of
 * MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE.  See the
 * GNU General Public License for more details.
 *
 * You should have received a copy of the GNU General Public License
 * along with this program.  If not, see <https://www.gnu.org/licenses/>.
 */

/**
 * Host-side entry point for the media-analysis extension point.
 *
 * The library does not need to know how image classifiers work; it only
 * needs to discover enabled providers and hand them {@link Spit.MediaAnalysis.MediaItem}
 * objects.  Future import/indexing code should call Analysis.analyze() from a
 * background job and persist the returned results through the analysis table.
 */
namespace Analysis {

// Shared per-photo scan state for the analysis indexers.
public enum PhotoStatus {
    NONE,
    QUEUED,
    RUNNING,
    DONE,
    EMPTY,
    FAILED
}

// Library photos eligible for scanning, in library order.
public Gee.ArrayList<LibraryPhoto> get_indexable_library_photos() {
    Gee.ArrayList<LibraryPhoto> photos = new Gee.ArrayList<LibraryPhoto>();
    foreach (DataObject object in LibraryPhoto.global.get_all()) {
        LibraryPhoto? photo = object as LibraryPhoto;
        if (photo != null && !Config.get_instance().is_file_blocked(photo.get_file()))
            photos.add(photo);
    }

    return photos;
}

// Resolves the single active provider for a capability, warning if more than
// one provider is enabled.  Used by the indexers that run one engine at a time.
public Spit.MediaAnalysis.Descriptor? resolve_single_descriptor(
    Spit.MediaAnalysis.Capabilities capability, string provider_kind) {
    Spit.MediaAnalysis.Descriptor? descriptor = null;
    foreach (Spit.MediaAnalysis.Descriptor candidate in get_analyzers(capability)) {
        if (descriptor == null) {
            descriptor = candidate;
        } else {
            warning("Multiple %s providers are enabled; using %s and ignoring %s",
                provider_kind, descriptor.get_id(), candidate.get_id());
        }
    }

    return descriptor;
}

// True when a batch descriptor and scan key still match the current provider.
public bool descriptor_is_current(bool active,
    Spit.MediaAnalysis.Descriptor? batch_descriptor, string? batch_engine_key,
    Spit.MediaAnalysis.Descriptor? current_descriptor) {
    if (!active || batch_descriptor == null || batch_engine_key == null)
        return true;

    if (current_descriptor == null)
        return false;

    return current_descriptor == batch_descriptor
        && get_scan_key(current_descriptor) == batch_engine_key;
}

public void init() throws Error {
    // No bundled analyzer is enabled by default: face analysis and content
    // labels are opt-in, and third-party media analyzers remain opt-in too.
    string[] core_ids = new string[0];
    Plugins.register_extension_point(typeof(Spit.MediaAnalysis.Descriptor), _("Media Analysis"),
        "system-search", core_ids,
        _("Optional labels, faces, captions and other local or remote image analysis"),
        "analysis");
}

public void terminate() {
}

/**
 * Returns the scan-ledger key for a provider.  Providers that care about the
 * engine version, language or preprocessing revision implement ScanKey;
 * everything else is identified by its pluggable ID.
 */
public string get_scan_key(Spit.MediaAnalysis.Descriptor descriptor) {
    Spit.MediaAnalysis.ScanKey? scan_key = descriptor as Spit.MediaAnalysis.ScanKey;
    if (scan_key != null) {
        string key = scan_key.get_scan_key();
        if (!is_string_empty(key))
            return key;
    }

    return descriptor.get_id();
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
 * Runs one provider over one item and returns its results.  This is the
 * single-provider path used by background indexers that must resolve exactly
 * one active engine, for example OCR.
 *
 * This method blocks and must be called from a worker thread, not the GTK main
 * loop.  It deliberately does not persist anything.
 */
public Gee.Collection<Spit.MediaAnalysis.Result> analyze_with(
    Spit.MediaAnalysis.Descriptor descriptor, Spit.MediaAnalysis.MediaItem item,
    Cancellable? cancellable = null) {
    try {
        return analyze_with_checked(descriptor, item, cancellable);
    } catch (Error err) {
        warning("Media analysis provider %s failed on %s: %s", descriptor.get_id(),
            item.file.get_path(), err.message);
        return new Gee.ArrayList<Spit.MediaAnalysis.Result>();
    }
}

/**
 * Same as analyze_with(), but propagates provider failures so an indexer can
 * distinguish a failed analysis from a successful empty result.
 */
public Gee.Collection<Spit.MediaAnalysis.Result> analyze_with_checked(
    Spit.MediaAnalysis.Descriptor descriptor, Spit.MediaAnalysis.MediaItem item,
    Cancellable? cancellable = null) throws Error {
    Gee.ArrayList<Spit.MediaAnalysis.Result> results =
        new Gee.ArrayList<Spit.MediaAnalysis.Result>();

    if (cancellable != null && cancellable.is_cancelled())
        return results;

    if (!descriptor.supports(item))
        return results;

    AnalysisHost host = new AnalysisHost(descriptor, cancellable);
    Spit.MediaAnalysis.Result[]? item_results = descriptor.analyze(item, host);
    if (item_results == null)
        return results;

    foreach (Spit.MediaAnalysis.Result result in item_results) {
        if (result == null)
            continue;

        result.provider_id = descriptor.get_id();
        results.add(result);
    }

    return results;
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

        results.add_all(analyze_with(descriptor, item, cancellable));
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
