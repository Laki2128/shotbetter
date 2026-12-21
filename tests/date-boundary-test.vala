/* SPDX-License-Identifier: GPL-3.0-or-later
 *
 * Pure-logic tests for local calendar-day event boundaries.
 */

private int failures = 0;
private int checks = 0;

private void check(bool condition, string what) {
    checks++;
    if (condition)
        stdout.printf("ok   - %s\n", what);
    else {
        failures++;
        stderr.printf("FAIL - %s\n", what);
    }
}

private time_t local_time(int year, int month, int day, int hour, int minute, int second) {
    return (time_t) new DateTime.local(year, month, day, hour, minute, second).to_unix();
}

private int main(string[] args) {
    const int boundary_hour = 4;

    // The test runner sets TZ=America/New_York.  DST springs forward on
    // 2026-03-08 (23-hour day) and falls back on 2026-11-01 (25-hour day).
    time_t spring_noon = local_time(2026, 3, 8, 12, 0, 0);
    time_t spring_start = DateBoundary.calculate_start_boundary(spring_noon, boundary_hour);
    check(spring_start == local_time(2026, 3, 8, 4, 0, 0),
        "spring-forward day starts at local 04:00");
    time_t spring_end = DateBoundary.calculate_end_boundary(spring_start, boundary_hour);
    check(spring_end == local_time(2026, 3, 9, 4, 0, 0) - 1,
        "spring-forward end is the next local 04:00 minus one second");
    check(DateBoundary.is_in_starting_day(local_time(2026, 3, 9, 3, 59, 59),
        spring_start, boundary_hour), "03:59:59 on the next day is still in the event day");
    check(!DateBoundary.is_in_starting_day(local_time(2026, 3, 9, 4, 0, 0),
        spring_start, boundary_hour), "04:00 on the next day starts a new event day");

    // The event day that contains the spring-forward transition starts on the
    // previous calendar day at 04:00 and is only 23 hours long.
    time_t spring_early = local_time(2026, 3, 8, 3, 30, 0);
    time_t spring_prev_start = DateBoundary.calculate_start_boundary(spring_early, boundary_hour);
    check(spring_prev_start == local_time(2026, 3, 7, 4, 0, 0),
        "before-boundary time on spring-forward day belongs to the previous calendar day");
    time_t spring_prev_end = DateBoundary.calculate_end_boundary(spring_prev_start, boundary_hour);
    check(spring_prev_end - spring_prev_start + 1 == 23 * 60 * 60,
        "event day across spring-forward lasts 23 hours");
    check(spring_prev_end == local_time(2026, 3, 8, 4, 0, 0) - 1,
        "event day across spring-forward ends at local 04:00 minus one second");

    time_t fall_noon = local_time(2026, 11, 1, 12, 0, 0);
    time_t fall_start = DateBoundary.calculate_start_boundary(fall_noon, boundary_hour);
    check(fall_start == local_time(2026, 11, 1, 4, 0, 0),
        "fall-back day starts at local 04:00");
    time_t fall_end = DateBoundary.calculate_end_boundary(fall_start, boundary_hour);
    check(fall_end == local_time(2026, 11, 2, 4, 0, 0) - 1,
        "fall-back end is the next local 04:00 minus one second");
    check(DateBoundary.is_in_starting_day(local_time(2026, 11, 2, 3, 30, 0),
        fall_start, boundary_hour), "03:30 on the day after fall-back is still in the event day");
    check(!DateBoundary.is_in_starting_day(local_time(2026, 11, 2, 4, 0, 0),
        fall_start, boundary_hour), "04:00 after fall-back starts a new event day");

    // The event day that contains the fall-back transition starts on the
    // previous calendar day at 04:00 and is 25 hours long.
    time_t fall_early = local_time(2026, 11, 1, 2, 30, 0);
    time_t fall_prev_start = DateBoundary.calculate_start_boundary(fall_early, boundary_hour);
    check(fall_prev_start == local_time(2026, 10, 31, 4, 0, 0),
        "before-boundary time on fall-back day belongs to the previous calendar day");
    time_t fall_prev_end = DateBoundary.calculate_end_boundary(fall_prev_start, boundary_hour);
    check(fall_prev_end - fall_prev_start + 1 == 25 * 60 * 60,
        "event day across fall-back lasts 25 hours");
    check(fall_prev_end == local_time(2026, 11, 1, 4, 0, 0) - 1,
        "event day across fall-back ends at local 04:00 minus one second");

    check(DateBoundary.calculate_start_boundary(local_time(2026, 1, 1, 3, 0, 0), boundary_hour)
        == local_time(2025, 12, 31, 4, 0, 0),
        "early January time rolls back into the previous year");
    check(DateBoundary.calculate_start_boundary(local_time(2024, 3, 1, 2, 0, 0), boundary_hour)
        == local_time(2024, 2, 29, 4, 0, 0),
        "early March time rolls back into the leap day");
    check(DateBoundary.calculate_start_boundary(local_time(2026, 3, 1, 2, 0, 0), boundary_hour)
        == local_time(2026, 2, 28, 4, 0, 0),
        "early March time rolls back into the non-leap February");

    check(DateBoundary.same_local_date(local_time(2026, 12, 21, 0, 5, 0),
        local_time(2026, 12, 21, 23, 55, 0)),
        "times on the same local calendar date compare equal");
    check(!DateBoundary.same_local_date(local_time(2025, 12, 21, 12, 0, 0),
        local_time(2026, 12, 21, 12, 0, 0)),
        "same month and day in different years are not the same date");

    stdout.printf("\n%d checks, %d failures\n", checks, failures);
    return failures == 0 ? 0 : 1;
}
