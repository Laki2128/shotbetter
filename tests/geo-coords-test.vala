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

void assert_true(bool value, string message) {
    if (!value) {
        stderr.printf("FAIL: %s\n", message);
        Process.exit(1);
    }
}

int main(string[] args) {
    double lat, lon;

    assert_true(GeoCoords.normalize(46.05, 14.50, out lat, out lon), "valid coordinates");
    assert_true(lat == 46.05 && lon == 14.50, "coordinates are preserved");
    assert_true(!GeoCoords.normalize(0.0, 0.0, out lat, out lon), "null island is rejected");
    assert_true(!GeoCoords.normalize(91.0, 10.0, out lat, out lon), "latitude above 90 is rejected");
    assert_true(!GeoCoords.normalize(10.0, -181.0, out lat, out lon), "longitude below -180 is rejected");
    assert_true(!GeoCoords.normalize(double.NAN, 10.0, out lat, out lon), "NaN is rejected");
    assert_true(!GeoCoords.normalize(double.INFINITY, 10.0, out lat, out lon), "infinity is rejected");
    assert_true(GeoCoords.clamp_mercator_latitude(89.0) == GeoCoords.MAX_MERCATOR_LATITUDE,
        "Mercator latitude clamps north");
    assert_true(GeoCoords.clamp_mercator_latitude(-89.0) == -GeoCoords.MAX_MERCATOR_LATITUDE,
        "Mercator latitude clamps south");

    print("Geo coordinate tests passed.\n");
    return 0;
}
