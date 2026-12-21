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

namespace Analysis {

/**
 * Monotonic generation token for an indexer and its background jobs.
 * Jobs capture current() when created; next() invalidates every older job.
 */
public class GenerationTracker : Object {
    private int value = 0;

    public int current() {
        return value;
    }

    public int next() {
        value++;
        return value;
    }

    public bool owns(int generation) {
        return generation == value;
    }
}

}
