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

// Calendar-day helpers that keep local event boundaries correct across DST
// transitions and month/year changes.
public class DateBoundary : Object {
    public static time_t calculate_start_boundary(time_t time, int boundary_hour) {
        DateTime local = new DateTime.from_unix_local((int64) time);
        int year = local.get_year();
        int month = local.get_month();
        int day = local.get_day_of_month();

        if (local.get_hour() < boundary_hour) {
            DateTime previous = local.add_days(-1);
            year = previous.get_year();
            month = previous.get_month();
            day = previous.get_day_of_month();
        }

        DateTime boundary = new DateTime.local(year, month, day, boundary_hour, 0, 0);

        return (time_t) boundary.to_unix();
    }

    public static time_t calculate_end_boundary(time_t start_boundary, int boundary_hour) {
        DateTime start = new DateTime.from_unix_local((int64) start_boundary);
        DateTime next = start.add_days(1);
        DateTime next_boundary = new DateTime.local(next.get_year(), next.get_month(),
            next.get_day_of_month(), boundary_hour, 0, 0);

        return (time_t) next_boundary.to_unix() - 1;
    }

    public static bool is_in_starting_day(time_t time, time_t start_boundary, int boundary_hour) {
        time_t end_boundary = calculate_end_boundary(start_boundary, boundary_hour);

        return time >= start_boundary && time <= end_boundary;
    }

    public static bool same_local_date(time_t a, time_t b) {
        DateTime left = new DateTime.from_unix_local((int64) a);
        DateTime right = new DateTime.from_unix_local((int64) b);

        return left.get_year() == right.get_year()
            && left.get_month() == right.get_month()
            && left.get_day_of_month() == right.get_day_of_month();
    }
}
