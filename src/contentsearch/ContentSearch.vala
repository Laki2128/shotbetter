/* Copyright 2026
 *
 * This software is licensed under the GNU Lesser General Public License
 * (version 2.1 or later).  See the COPYING file in this distribution.
 */

namespace ContentSearch {

public void init() throws Error {
    // The service starts loading the index on a worker immediately.  Queries
    // that arrive first wait for index_loaded instead of scoring an empty set.
    SearchService.get_instance();
    DebugSearchRunner.start_if_requested();
}

public void terminate() {
}

}
