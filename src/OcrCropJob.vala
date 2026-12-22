/* SPDX-License-Identifier: GPL-3.0-or-later
 * Copyright 2009-2011 Yorba Foundation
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
 * Recognizes text in an arbitrary on-screen crop without writing anything to
 * OcrLineTable.  The cropped pixbuf is saved to a temporary PNG, handed to the
 * active OCR provider, and always removed in a finally block.
 */
private class OcrCropJob : BackgroundJob {
    public Gdk.Pixbuf crop;
    public Spit.MediaAnalysis.Descriptor descriptor;
    public int generation;
    public string text = "";
    public string error_text = "";
    public bool failed = false;

    public OcrCropJob(Object owner, Gdk.Pixbuf crop,
        Spit.MediaAnalysis.Descriptor descriptor, int generation,
        CompletionCallback completed, CancellationCallback cancelled) {
        base (owner, completed, new Cancellable(), cancelled);

        this.crop = crop;
        this.descriptor = descriptor;
        this.generation = generation;
    }

    public override void execute() {
        if (is_cancelled())
            return;

        string? directory = null;
        string? path = null;

        try {
            directory = DirUtils.make_tmp("shotbetter-ocr-crop-XXXXXX");
            path = Path.build_filename(directory, "crop.png");
            crop.save(path, "png", "compression", "1", null);

            if (is_cancelled())
                return;

            Spit.MediaAnalysis.MediaItem item = new Spit.MediaAnalysis.MediaItem(
                File.new_for_path(path), 0, false, crop.get_width(), crop.get_height(),
                null, 1, true);

            Gee.Collection<Spit.MediaAnalysis.Result> results =
                Analysis.analyze_with(descriptor, item, get_cancellable());

            if (is_cancelled())
                return;

            text = build_text(results);
        } catch (Error err) {
            if (!is_cancelled()) {
                failed = true;
                error_text = err.message;
            }
        } finally {
            if (path != null)
                FileUtils.unlink(path);
            if (directory != null)
                DirUtils.remove(directory);
        }
    }

    private static string build_text(Gee.Collection<Spit.MediaAnalysis.Result> results) {
        StringBuilder builder = new StringBuilder();
        int last_block = int.MIN;
        int last_paragraph = int.MIN;
        double last_bottom = -1.0;

        foreach (Spit.MediaAnalysis.Result result in results) {
            if (result.kind != Spit.MediaAnalysis.ResultKind.TEXT)
                continue;

            string? value = result.value;
            if (value == null || value.strip() == "")
                continue;

            bool grouped = result.block_index >= 0 && result.paragraph_index >= 0;
            bool new_paragraph;

            if (grouped) {
                new_paragraph = result.block_index != last_block
                    || result.paragraph_index != last_paragraph;
                last_block = result.block_index;
                last_paragraph = result.paragraph_index;
            } else {
                new_paragraph = builder.len > 0
                    && (!result.has_box() || result.box_y > last_bottom
                        + result.box_height * 0.6);
            }

            if (builder.len > 0) {
                builder.append_c('\n');
                if (new_paragraph)
                    builder.append_c('\n');
            }

            builder.append(value);

            if (result.has_box())
                last_bottom = result.box_y + result.box_height;
        }

        return builder.str;
    }
}
