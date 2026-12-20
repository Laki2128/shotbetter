/* SPDX-License-Identifier: GPL-3.0-or-later
 * Copyright 2026
 *
 * Host-side helpers for grouping OCR lines into paragraphs and formatting them
 * for the clipboard.  Shared by the Text in Photos page and the Photos > OCR
 * menu actions so both produce identical text.  Kept free of plugin interfaces
 * and of UI widgets.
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

namespace Analysis {

/**
 * Extracted paragraph text and the summary values the text panels display.
 */
public class OcrExtractedText : Object {
    public Gee.ArrayList<string> paragraphs = new Gee.ArrayList<string>();
    public double confidence = 0.0;
    public string? language = null;
}

public class OcrText {
    /**
     * Groups ordered OcrLineRows into paragraphs.  A new block or paragraph
     * index starts a new paragraph; empty lines are skipped.  Confidence is
     * averaged over the non-empty lines and the first language wins.
     */
    public static OcrExtractedText extract(Gee.List<OcrLineRow> lines) {
        OcrExtractedText result = new OcrExtractedText();

        StringBuilder paragraph = new StringBuilder();
        int current_block = int.MIN;
        int current_paragraph = int.MIN;
        double confidence_sum = 0.0;
        int confidence_count = 0;

        foreach (OcrLineRow line in lines) {
            if (line.block_index != current_block
                || line.paragraph_index != current_paragraph) {
                add_paragraph(result.paragraphs, paragraph);
                paragraph = new StringBuilder();
                current_block = line.block_index;
                current_paragraph = line.paragraph_index;
            }

            if (line.text.strip() == "")
                continue;

            if (paragraph.len > 0)
                paragraph.append_c('\n');
            paragraph.append(line.text);

            confidence_sum += line.confidence;
            confidence_count++;
            if (result.language == null && line.language != null && line.language != "")
                result.language = line.language;
        }
        add_paragraph(result.paragraphs, paragraph);

        if (confidence_count > 0)
            result.confidence = confidence_sum / (double) confidence_count;

        return result;
    }

    /**
     * Joins paragraphs with a blank line between each, matching what the Text
     * in Photos page and the photo text panel put on the clipboard.
     */
    public static string format_paragraphs(Gee.List<string> paragraphs) {
        StringBuilder builder = new StringBuilder();
        foreach (string paragraph in paragraphs) {
            if (builder.len > 0)
                builder.append_c('\n');
            if (builder.len > 0)
                builder.append_c('\n');
            builder.append(paragraph);
        }

        return builder.str;
    }

    /**
     * Formats one photo's paragraphs with a heading, used when several photos
     * are copied at once.
     */
    public static string format_with_heading(string heading, Gee.List<string> paragraphs) {
        string body = format_paragraphs(paragraphs);
        if (body == "")
            return heading;

        return "%s\n\n%s".printf(heading, body);
    }

    private static void add_paragraph(Gee.ArrayList<string> paragraphs,
        StringBuilder paragraph) {
        if (paragraph.len == 0)
            return;

        string text = paragraph.str.strip();
        if (text == "")
            return;

        paragraphs.add(text);
    }
}

}
