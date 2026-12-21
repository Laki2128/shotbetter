/* SPDX-License-Identifier: GPL-3.0-or-later
 *
 * Pure date-adjustment calculations shared by the dialog and commands.
 */

public class DateAdjust : Object {
    public static int64 shift_for(time_t target, time_t original) {
        return ((int64) target) - ((int64) original);
    }

    // The target time for undated photos (and for "set all to this time").
    // A dialog opened on an undated photo reports an absolute target time.
    public static time_t batch_target(time_t first_exposure, int64 time_shift,
        bool set_absolute, time_t absolute_time) {
        if (set_absolute)
            return absolute_time;

        return (time_t) (((int64) first_exposure) + time_shift);
    }

    public static time_t adjusted_time(time_t old_exposure, int64 time_shift,
        bool keep_relativity, time_t batch_target) {
        if (keep_relativity && old_exposure != 0)
            return (time_t) (((int64) old_exposure) + time_shift);

        return batch_target;
    }
}
