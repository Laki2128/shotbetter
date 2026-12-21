/* SPDX-License-Identifier: GPL-3.0-or-later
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

// Pure row lookup used by the checkerboard hit-test.  Entries with a negative
// height represent absent (null) rows and are skipped.
public class RowSearch : Object {
    public static int find_row(int y, int[] row_tops, int[] row_heights) {
        int count = int.min(row_tops.length, row_heights.length);
        if (count <= 0)
            return -1;

        int min = 0;
        int max = count - 1;
        while (min <= max) {
            int mid = min + ((max - min) / 2);
            if (row_heights[mid] < 0) {
                int probe = mid - 1;
                while (probe >= min && row_heights[probe] < 0)
                    probe--;
                if (probe < min) {
                    min = mid + 1;
                    continue;
                }
                mid = probe;
            }

            int top = row_tops[mid];
            int bottom = top + row_heights[mid];
            if (y < top)
                max = mid - 1;
            else if (y > bottom)
                min = mid + 1;
            else
                return mid;
        }

        return -1;
    }
}
