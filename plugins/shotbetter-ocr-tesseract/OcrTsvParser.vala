/* Copyright 2026
 *
 * Pure parser for Tesseract's TSV output.
 *
 * Tesseract emits one row per word at level 5, with block/paragraph/line
 * indices in columns 3-5.  This parser groups the words back into lines,
 * unions their boxes, averages their confidence and joins the text with
 * single spaces.  It has no GTK, Spit or database dependency so it can be
 * exercised by the pure-logic test suite.
 *
 * This software is licensed under the GNU Lesser General Public License
 * (version 2.1 or later).  See the COPYING file in this distribution.
 */

/**
 * One recognized text line produced from a group of Tesseract word rows.
 */
public class OcrTsvLine : Object {
    public int block_index = 0;
    public int paragraph_index = 0;
    public int line_index = 0;
    public string text = "";
    // Normalized 0..1 in display orientation when image dimensions are known;
    // raw pixels otherwise.
    public double x = 0.0;
    public double y = 0.0;
    public double width = 0.0;
    public double height = 0.0;
    // Average word confidence normalized to 0..1.
    public double confidence = 0.0;
}

/**
 * Groups level-5 Tesseract TSV word rows into lines.
 */
public class OcrTsvParser : Object {
    private const int WORD_LEVEL = 5;
    private const int MIN_COLUMNS = 12;

    /**
     * Parses TSV text.  image_width and image_height are used to normalize the
     * unioned boxes; pass 0 for both to keep raw pixel coordinates.
     */
    public static OcrTsvLine[] parse(string tsv, int image_width,
        int image_height) {
        OcrTsvLine[] lines = new OcrTsvLine[0];
        if (tsv == null || tsv == "")
            return lines;

        OcrLineAccumulator? current = null;
        string key = "";

        string[] rows = tsv.split("\n");
        foreach (string raw_row in rows) {
            string row = raw_row;
            if (row.has_suffix("\r"))
                row = row.substring(0, row.length - 1);

            if (row.strip() == "")
                continue;

            string[] fields = row.split("\t", MIN_COLUMNS);
            if (fields.length < MIN_COLUMNS)
                continue;

            int level = int.parse(fields[0].strip());
            if (level != WORD_LEVEL)
                continue;

            int block = int.parse(fields[2].strip());
            int paragraph = int.parse(fields[3].strip());
            int line = int.parse(fields[4].strip());

            int left = int.parse(fields[6].strip());
            int top = int.parse(fields[7].strip());
            int box_width = int.parse(fields[8].strip());
            int box_height = int.parse(fields[9].strip());

            double confidence = double.parse(fields[10].strip());

            string word_text = fields[11].strip();

            string row_key = "%d:%d:%d".printf(block, paragraph, line);
            if (current == null || row_key != key) {
                if (current != null) {
                    OcrTsvLine? flushed = current.finish(image_width, image_height);
                    if (flushed != null)
                        lines += flushed;
                }

                current = new OcrLineAccumulator(block, paragraph, line);
                key = row_key;
            }

            current.add_word(word_text, left, top, box_width, box_height, confidence);
        }

        if (current != null) {
            OcrTsvLine? flushed = current.finish(image_width, image_height);
            if (flushed != null)
                lines += flushed;
        }

        return lines;
    }
}

/**
 * Collects the words of one line and flushes them into an {@link OcrTsvLine}.
 */
private class OcrLineAccumulator : Object {
    private int block_index;
    private int paragraph_index;
    private int line_index;

    private int left = int.MAX;
    private int top = int.MAX;
    private int right = int.MIN;
    private int bottom = int.MIN;

    private double confidence_sum = 0.0;
    private int confidence_count = 0;
    private StringBuilder text = new StringBuilder();
    private bool has_text = false;

    public OcrLineAccumulator(int block_index, int paragraph_index, int line_index) {
        this.block_index = block_index;
        this.paragraph_index = paragraph_index;
        this.line_index = line_index;
    }

    public void add_word(string word_text, int word_left, int word_top,
        int word_width, int word_height, double confidence) {
        // TSV is emitted in reading order, so word numbers are not needed for
        // ordering.  A zero-width word should not corrupt the box.
        if (word_width <= 0 || word_height <= 0)
            return;

        if (word_text != "") {
            if (has_text)
                text.append_c(' ');
            text.append(word_text);
            has_text = true;
        }

        left = int.min(left, word_left);
        top = int.min(top, word_top);
        right = int.max(right, word_left + word_width);
        bottom = int.max(bottom, word_top + word_height);

        if (confidence >= 0.0) {
            confidence_sum += confidence;
            confidence_count++;
        }
    }

    public OcrTsvLine? finish(int image_width, int image_height) {
        if (!has_text || left == int.MAX || right <= left || bottom <= top)
            return null;

        OcrTsvLine line = new OcrTsvLine();
        line.block_index = block_index;
        line.paragraph_index = paragraph_index;
        line.line_index = line_index;
        line.text = text.str;
        line.confidence = (confidence_count > 0)
            ? (confidence_sum / confidence_count) / 100.0 : 0.0;

        if (image_width > 0 && image_height > 0) {
            line.x = (double) left / image_width;
            line.y = (double) top / image_height;
            line.width = (double) (right - left) / image_width;
            line.height = (double) (bottom - top) / image_height;
        } else {
            line.x = left;
            line.y = top;
            line.width = right - left;
            line.height = bottom - top;
        }

        return line;
    }
}
