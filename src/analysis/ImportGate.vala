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
 * Coordinates automatic media analysis with import work.
 *
 * Importing is latency-sensitive and already uses disk and CPU heavily.
 * Automatic face/label/OCR indexing must not compete with an active or queued
 * import (including files still arriving in a monitored library).  Analysis
 * stays paused until the whole import queue has been quiet for a short grace
 * period.
 */
public class ImportGate : Object {
    private const int SETTLE_QUIET_MSEC = 1500;

    private static ImportGate? instance = null;

    private int active_imports = 0;
    private int pending_imports = 0;
    private bool holding_pause = false;
    private uint settle_timer_id = 0;

    public static ImportGate get_instance() {
        if (instance == null)
            instance = new ImportGate();

        return instance;
    }

    public bool is_busy() {
        return active_imports > 0 || pending_imports > 0;
    }

    public bool is_settling() {
        return settle_timer_id != 0;
    }

    /** Called when a BatchImport is scheduled. */
    public void begin_import() {
        active_imports++;
        cancel_settle_timer();
        update_pause_state();
    }

    /** Called once a BatchImport has completed or been cancelled. */
    public void end_import() {
        if (active_imports > 0)
            active_imports--;
        update_pause_state();
    }

    /** Number of files waiting in the auto-import queue, active or pending. */
    public void set_pending_imports(int count) {
        int next = int.max(0, count);
        if (pending_imports == next)
            return;

        pending_imports = next;
        update_pause_state();
    }

    private void update_pause_state() {
        if (is_busy()) {
            cancel_settle_timer();
            if (!holding_pause) {
                holding_pause = true;
                set_indexers_paused(true);
                debug("Import activity: automatic analysis paused (active=%d pending=%d)",
                    active_imports, pending_imports);
            }

            return;
        }

        if (holding_pause && settle_timer_id == 0)
            settle_timer_id = Timeout.add(SETTLE_QUIET_MSEC, on_settle_timer);
    }

    private bool on_settle_timer() {
        settle_timer_id = 0;

        if (is_busy()) {
            update_pause_state();

            return false;
        }

        if (holding_pause) {
            holding_pause = false;
            set_indexers_paused(false);
            debug("Import activity: automatic analysis resumed");
        }

        return false;
    }

    private void cancel_settle_timer() {
        if (settle_timer_id != 0) {
            Source.remove(settle_timer_id);
            settle_timer_id = 0;
        }
    }

    private void set_indexers_paused(bool paused) {
        FaceIndexer.get_instance().set_import_paused(paused);
        LabelIndexer.get_instance().set_import_paused(paused);
        OcrIndexer.get_instance().set_import_paused(paused);
    }
}

}
