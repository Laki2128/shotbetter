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
 * The media-analysis extension point.
 *
 * Image intelligence features (OCR, object/scene labels, face detection,
 * embeddings, captions, quality scoring) are deliberately kept behind this
 * interface rather than being wired directly into the library.  A plugin can
 * therefore provide local inference, a small helper process, or an optional
 * cloud-backed implementation without changing the core application.
 *
 * The host calls {@link Descriptor.analyze} from a worker thread, one item at
 * a time.  Implementations may block while they run a local model or helper
 * process, but must respect {@link HostInterface.is_cancelled}.  Results are
 * returned as plain values; persistence and search indexing remain the host's
 * responsibility.
 *
 * This keeps the GTK2/Vala 0.56 application build independent of any ML
 * runtime.  An OCR plugin, for example, can shell out to Tesseract, while an
 * object-label plugin can bundle ONNX Runtime or launch a Python helper.
 */
namespace Spit.MediaAnalysis {

/**
 * The current version of the media-analysis plugin interface.
 */
public const int CURRENT_INTERFACE = 0;

/**
 * Capabilities an analysis plugin can advertise.  The host can then avoid
 * loading or running providers that cannot contribute to a requested task and
 * can present meaningful choices in the UI.
 */
[Flags]
public enum Capabilities {
    NONE = 0,
    // Text recognition (OCR) for receipts, signs, screenshots and documents.
    OCR = 1 << 0,
    // Discrete object labels such as "dog", "car" or "food".
    OBJECT_LABELS = 1 << 1,
    // Scene/place labels such as "beach", "mountain" or "city".
    SCENE_LABELS = 1 << 2,
    // Face detection boxes and/or face embeddings.
    FACES = 1 << 3,
    // Vector embeddings used for visual similarity and near-duplicate search.
    EMBEDDINGS = 1 << 4,
    // Natural-language captions.
    CAPTIONS = 1 << 5,
    // Aesthetic/technical quality scores (sharpness, exposure, eyes open...).
    QUALITY = 1 << 6,
    ALL = 0x7FFFFFFF
}

/**
 * The kind of value carried by a {@link Result}.
 */
public enum ResultKind {
    TEXT,
    OBJECT_LABEL,
    SCENE_LABEL,
    FACE,
    EMBEDDING,
    CAPTION,
    QUALITY
}

/**
 * One image or video frame presented to an analyzer.
 *
 * File access is intentionally read-only.  If a provider needs a normalized
 * image (for example a downscaled RGB buffer), it should create a temporary
 * file or process the original itself.  media_id is stable for the lifetime of
 * the library entry and lets the host associate results with a photo.
 */
public class MediaItem : Object {
    public File file { get; private set; }
    public int64 media_id { get; private set; }
    public bool is_video { get; private set; }
    public int width { get; private set; }
    public int height { get; private set; }
    public string? title { get; private set; }
    // EXIF orientation (1-8).  Providers that decode the file themselves should apply this
    // before running recognition.
    public int orientation { get; private set; }
    // True when the host explicitly asked for a thorough analysis (for example from a menu
    // command).  Automatic background work should use a fast path.
    public bool thorough { get; private set; }

    public MediaItem(File file, int64 media_id, bool is_video, int width, int height,
        string? title = null, int orientation = 1, bool thorough = false) {
        this.file = file;
        this.media_id = media_id;
        this.is_video = is_video;
        this.width = width;
        this.height = height;
        this.title = title;
        this.orientation = orientation;
        this.thorough = thorough;
    }
}

/**
 * A single analysis result.  A provider may return multiple results per item
 * (several labels, several text blocks, several faces, etc.).
 */
public class Result : Object {
    public ResultKind kind { get; private set; }
    public string? value { get; private set; }
    public double confidence { get; private set; }
    public string? language { get; private set; }
    // Optional embedding/vector.  The meaning is provider-defined.
    public double[]? embedding { get; private set; }
    // Optional normalized bounding box (0..1) in display orientation.  Text providers
    // should populate this so the host can draw an overlay and support text selection.
    public double box_x { get; private set; }
    public double box_y { get; private set; }
    public double box_width { get; private set; }
    public double box_height { get; private set; }
    // Optional document structure for text results.  OCR providers that expose
    // block/paragraph/line grouping set these; the host uses them to build
    // readable paragraphs.  A negative value means "not supplied".
    public int block_index { get; private set; }
    public int paragraph_index { get; private set; }
    public int line_index { get; private set; }
    // Optional face landmarks as normalized x/y pairs (five points in the order
    // left eye, right eye, nose, left mouth corner, right mouth corner).
    public double[]? landmarks { get; private set; }
    // Optional 0..1 quality score for a face detection (sharpness, size, pose).
    public double quality_score { get; private set; }
    // The model that produced an embedding or face result.  Embeddings from
    // different models must never be compared.
    public string? model_id { get; private set; }
    // Filled in by the host with the ID of the provider that produced it.
    public string? provider_id { get; set; default = null; }

    public Result(ResultKind kind, string? value = null, double confidence = 0.0,
        string? language = null, double[]? embedding = null,
        double box_x = -1.0, double box_y = -1.0, double box_width = -1.0,
        double box_height = -1.0, double[]? landmarks = null,
        string? model_id = null, int block_index = -1, int paragraph_index = -1,
        int line_index = -1, double quality = 0.0) {
        this.kind = kind;
        this.value = value;
        this.confidence = confidence;
        this.language = language;
        this.embedding = embedding;
        this.box_x = box_x;
        this.box_y = box_y;
        this.box_width = box_width;
        this.box_height = box_height;
        this.landmarks = landmarks;
        this.quality_score = quality;
        this.model_id = model_id;
        this.block_index = block_index;
        this.paragraph_index = paragraph_index;
        this.line_index = line_index;
    }

    public bool has_box() {
        return box_x >= 0.0 && box_y >= 0.0 && box_width > 0.0 && box_height > 0.0;
    }

    public static Result text(string text, double confidence = 0.0, string? language = null) {
        return new Result(ResultKind.TEXT, text, confidence, language);
    }

    public static Result text_block(string text, double confidence, double x, double y,
        double width, double height, string? language = null, int block_index = -1,
        int paragraph_index = -1, int line_index = -1) {
        return new Result(ResultKind.TEXT, text, confidence, language, null, x, y, width,
            height, null, null, block_index, paragraph_index, line_index);
    }

    public static Result object_label(string label, double confidence = 0.0) {
        return new Result(ResultKind.OBJECT_LABEL, label, confidence);
    }

    public static Result scene_label(string label, double confidence = 0.0) {
        return new Result(ResultKind.SCENE_LABEL, label, confidence);
    }

    public static Result caption(string caption, double confidence = 0.0) {
        return new Result(ResultKind.CAPTION, caption, confidence);
    }

    public static Result quality(double score) {
        return new Result(ResultKind.QUALITY, null, score);
    }

    public static Result vector(double[] embedding, string? model_id = null) {
        return new Result(ResultKind.EMBEDDING, null, 0.0, null, embedding, -1.0, -1.0, -1.0,
            -1.0, null, model_id);
    }

    public static Result face(double x, double y, double width, double height,
        double confidence, double[]? landmarks, double[]? embedding, string? model_id,
        double quality = 0.0) {
        return new Result(ResultKind.FACE, null, confidence, null, embedding, x, y,
            width, height, landmarks, model_id, -1, -1, -1, quality);
    }
}

/**
 * Services offered to analysis plugins in addition to the common host
 * configuration API.  Methods may be called from the worker thread that is
 * running {@link Descriptor.analyze}.
 */
public interface HostInterface : Spit.HostInterface {
    /**
     * Returns true when the host wants the current analysis to stop.  Long
     * running implementations should poll this between expensive steps.
     */
    public abstract bool is_cancelled();

    /**
     * Reports progress from 0.0 to 1.0.  Implementations may call this often;
     * the host is responsible for throttling UI updates.
     */
    public abstract void report_progress(double fraction, string? message);

    //
    // For future expansion.
    //
    protected virtual void reserved0() {}
    protected virtual void reserved1() {}
    protected virtual void reserved2() {}
    protected virtual void reserved3() {}
    protected virtual void reserved4() {}
    protected virtual void reserved5() {}
    protected virtual void reserved6() {}
    protected virtual void reserved7() {}
}

/**
 * One text-query embedding returned by a {@link TextQuery} provider.
 *
 * The embedding is a plain vector; the model id identifies the text encoder that
 * produced it.  The host must never compare it with an image embedding from a
 * different model id.
 */
public class TextEmbedding : Object {
    public double[] embedding { get; private set; }
    public string model_id { get; private set; }

    public TextEmbedding(double[] embedding, string model_id) {
        this.embedding = embedding;
        this.model_id = model_id;
    }
}

/**
 * Optional interface for analysis providers that can also encode a free-text
 * query with the same model that produced their image embeddings.
 *
 * embed_text() may be called from a worker thread and may block while the
 * provider runs its local model or helper.  Providers must make analyze() and
 * embed_text() safe for concurrent calls from multiple worker threads (for
 * example by multiplexing requests to one helper process).  Return null when
 * the query cannot be encoded.
 */
public interface TextQuery : Object {
    public abstract TextEmbedding? embed_text(string query, Cancellable? cancellable) throws Error;
}

/**
 * Optional interface for analysis providers that need a per-configuration scan
 * ledger.  OCR providers return a key such as
 * "tesseract-5.5.0|eng|prep2" so changing the engine, language or preprocessing
 * revision causes photos to be scanned again.  The host falls back to the
 * pluggable ID when this interface is absent or returns an empty key.
 */
public interface ScanKey : Object {
    public abstract string get_scan_key();
}

/**
 * A media-analysis provider.
 *
 * Plugins register one Descriptor per supported capability set.  analyze() is
 * called in a background thread; return null or an empty array when nothing
 * useful was found.  Throwing an error only fails this one item, not the whole
 * library pass.
 */
public interface Descriptor : Object, Spit.Pluggable {
    /**
     * The capabilities implemented by this provider.
     */
    public abstract Capabilities get_capabilities();

    /**
     * Returns true if this provider wants to process the supplied item.  The
     * default convention for plugins is to accept every image when OCR,
     * labels, captions, embeddings or quality are requested; providers that
     * only handle e.g. screenshots can filter here.
     */
    public abstract bool supports(MediaItem item);

    /**
     * Analyse one item and return zero or more results.
     */
    public abstract Result[] analyze(MediaItem item, HostInterface host) throws Error;

    //
    // For future expansion.
    //
    protected virtual void reserved0() {}
    protected virtual void reserved1() {}
    protected virtual void reserved2() {}
    protected virtual void reserved3() {}
    protected virtual void reserved4() {}
    protected virtual void reserved5() {}
    protected virtual void reserved6() {}
    protected virtual void reserved7() {}
}

}
