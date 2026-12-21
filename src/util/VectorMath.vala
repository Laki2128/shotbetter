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

/**
 * Shared embedding vector helpers.  Zero-vector normalisation differs by
 * caller: person centroids keep the original vector while linkage clusters
 * return an empty vector, so that choice is explicit at each call site.
 */
public class VectorMath {
    public static double[] normalize(double[] values, bool zero_returns_empty) {
        double squared = 0.0;
        for (int ctr = 0; ctr < values.length; ctr++)
            squared += values[ctr] * values[ctr];
        if (squared <= 0.0)
            return zero_returns_empty ? new double[0] : values;

        double norm = Math.sqrt(squared);
        double[] result = new double[values.length];
        for (int ctr = 0; ctr < values.length; ctr++)
            result[ctr] = values[ctr] / norm;

        return result;
    }

    public static double dot(double[] a, double[] b) {
        if (a.length != b.length || a.length == 0)
            return -2.0;

        double sum = 0.0;
        for (int ctr = 0; ctr < a.length; ctr++)
            sum += a[ctr] * b[ctr];

        return sum;
    }

    public static double cosine(double[] a, double[] b) {
        if (a.length != b.length || a.length == 0)
            return -2.0;

        double product = 0.0;
        double norm_a = 0.0;
        double norm_b = 0.0;
        for (int ctr = 0; ctr < a.length; ctr++) {
            product += a[ctr] * b[ctr];
            norm_a += a[ctr] * a[ctr];
            norm_b += b[ctr] * b[ctr];
        }

        if (norm_a <= 0.0 || norm_b <= 0.0)
            return -2.0;

        return product / (Math.sqrt(norm_a) * Math.sqrt(norm_b));
    }
}
