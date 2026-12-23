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

// Pure geometry helpers for keeping top-level windows inside a monitor's
// work area.  The caller supplies window-manager frame allowances because
// they are not known reliably before the window is mapped.
namespace WindowGeometry {
    public void constrain_size(int desired_width, int desired_height,
        int workarea_width, int workarea_height, int frame_width, int frame_height,
        out int width, out int height) {
        int available_width = int.max(1, workarea_width - frame_width);
        int available_height = int.max(1, workarea_height - frame_height);

        width = desired_width.clamp(1, available_width);
        height = desired_height.clamp(1, available_height);
    }

    // Returns the frame origin needed to place it inside the work area.  A
    // frame larger than the work area is aligned to its top-left corner so
    // the title bar stays accessible.
    public void constrain_frame_position(int frame_x, int frame_y,
        int frame_width, int frame_height, int workarea_x, int workarea_y,
        int workarea_width, int workarea_height, out int x, out int y) {
        int max_x = workarea_x + int.max(0, workarea_width - frame_width);
        int max_y = workarea_y + int.max(0, workarea_height - frame_height);

        x = frame_x.clamp(workarea_x, max_x);
        y = frame_y.clamp(workarea_y, max_y);
    }
}
