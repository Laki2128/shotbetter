/* SPDX-License-Identifier: GPL-3.0-or-later
 * This program is free software: you can redistribute it and/or modify
 * it under the terms of the GNU General Public License as published by
 * the Free Software Foundation, either version 3 of the License, or
 * (at your option) any later version.
 */

using Analysis;

int failures = 0;

void check(string label, bool condition, string? detail = null) {
    if (condition) {
        print("ok   - %s%s\n", label,
            detail != null ? " (" + detail + ")" : "");
    } else {
        print("not ok - %s%s\n", label,
            detail != null ? " (" + detail + ")" : "");
        failures++;
    }
}

int main(string[] args) {
    GenerationTracker tracker = new GenerationTracker();

    int first = tracker.current();
    check("initial job belongs to current generation",
        tracker.owns(first));
    check("a future generation is not owned yet",
        !tracker.owns(first + 1));

    int second = tracker.next();
    check("next advances the generation", second == first + 1,
        "expected %d, got %d".printf(first + 1, second));
    check("old job is rejected after next",
        !tracker.owns(first));
    check("new job belongs to current generation",
        tracker.owns(second));

    int third = tracker.next();
    check("both older jobs are rejected",
        !tracker.owns(first) && !tracker.owns(second));
    check("current job is the latest generation",
        tracker.owns(third));
    check("an unrelated older generation is rejected",
        !tracker.owns(0));

    print("%d checks, %d failures\n", 8, failures);

    return failures == 0 ? 0 : 1;
}
