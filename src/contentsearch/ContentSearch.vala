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

namespace ContentSearch {

public void init() throws Error {
    // Creates the service early so it can observe embedding-table changes.
    // SearchService.prepare() starts the background index load when the search
    // box is focused or the first query arrives; queries that arrive before it
    // finishes wait for index_loaded instead of scoring an empty set.
    SearchService.get_instance();
    DebugSearchRunner.start_if_requested();
}

public void terminate() {
}

}
