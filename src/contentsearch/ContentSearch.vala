/* Copyright 2026
 *
 * This software is licensed under the GNU Lesser General Public License
 * (version 2.1 or later).  See the COPYING file in this distribution.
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
