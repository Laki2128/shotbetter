/* Copyright 2026
 *
 * This software is licensed under the GNU Lesser General Public License
 * (version 2.1 or later).  See the COPYING file in this distribution.
 */

namespace ContentSearch {

public void init() throws Error {
    // Loading the index here happens before the main loop, so query scoring
    // never has to read the database from a worker thread.
    SearchService.get_instance();
    DebugSearchRunner.start_if_requested();
}

public void terminate() {
}

}
