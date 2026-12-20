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

private void expect_clean(string input, string must_not_contain, string must_contain) {
    string result = LogPrivacy.sanitize(input);
    if (must_not_contain != "" && result.contains(must_not_contain)) {
        stderr.printf("FAIL: %s\n  still contains: %s\n", input, must_not_contain);
        Process.exit(1);
    }
    if (must_contain != "" && !result.contains(must_contain)) {
        stderr.printf("FAIL: %s\n  missing: %s\n  got: %s\n", input, must_contain, result);
        Process.exit(1);
    }
}

int main(string[] args) {
    expect_clean("Unable to open /home/alice/Pictures/Private Holiday.jpg: permission denied",
        "Private Holiday", "[path]");
    expect_clean("Unable to open /home/alice/Pictures/Private Holiday.jpg: permission denied",
        "/home/alice", "");
    expect_clean("Importing \"My Secret Photo.png\" from camera", "My Secret Photo", "[file]");
    expect_clean("Importing '/media/usb/Family/secret-picture.CR2' failed", "secret-picture", "[path]");
    expect_clean("Thumbnail failed: file:///home/alice/Pictures/private%20name.jpg", "alice", "[path]");
    expect_clean("Skipping clip_2026_final.MP4: unrecognized file extension", "clip_2026_final", "[file]");
    expect_clean("Path C:\\Users\\Alice\\Pictures\\secret.jpg is unavailable", "Alice", "[path]");
    expect_clean("Photo /home/alice/Pictures/scan 01.jpeg failed to load", "scan 01", "");

    expect_clean("Unable to retrieve info on “/home/alice/Pictures/Private”: No such file or directory",
        "/home/alice", "[path]");
    expect_clean("Loaded ‘/home/alice/Pictures/Private Holiday.jpg’", "/home/alice", "[path]");

    expect_clean("gps_latitude=52.370216 gps_longitude=4.895168", "52.370216", "gps_latitude=[location]");
    expect_clean("gps_latitude=52.370216 gps_longitude=4.895168", "4.895168", "");
    expect_clean("latitude: -33.8688, longitude: 151.2093", "33.8688", "[location]");
    expect_clean("map center 52.3702, 4.8952 zoom 12", "52.3702", "[coordinates]");
    expect_clean("picked location 48.8566;2.3522", "2.3522", "[coordinates]");
    expect_clean("GPS 52°22'13.2\"N 4°53'42.6\"E", "52°22", "[coordinates]");
    expect_clean("location near 37.7749°N", "37.7749", "[coordinates]");

    expect_clean("Database schema version 21 created by app version 0.1.0", "", "Database schema version 21");
    expect_clean("Unable to store embedding for photo 42: SQLITE_BUSY", "", "photo 42: SQLITE_BUSY");
    expect_clean("People clustering: 12 people, 3 unnamed, 1 singleton(s)", "", "12 people");
    expect_clean("Content search: 4 result(s)", "", "Content search: 4 result(s)");
    expect_clean("", "", "");

    stdout.printf("log privacy tests passed\n");
    return 0;
}
