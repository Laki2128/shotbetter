/* Copyright 2026
 *
 * This software is licensed under the GNU Lesser General Public License
 * (version 2.1 or later).  See the COPYING file in this distribution.
 */

/**
 * Little-endian float32 encoding shared by PhotoEmbeddingTable and the
 * content-search index.
 *
 * Keeping the byte-twiddling here means the storage and query paths use the
 * same conversion, and the conversion can be tested without a database.
 */
public class Float32Codec {
    public static uint8[] encode(double[] values) {
        uint8[] bytes = new uint8[values.length * 4];
        for (int ctr = 0; ctr < values.length; ctr++) {
            float value = (float) values[ctr];
            uint32 bits = 0;
            Memory.copy(&bits, &value, 4);
            int offset = ctr * 4;
            bytes[offset] = (uint8) (bits & 0xFF);
            bytes[offset + 1] = (uint8) ((bits >> 8) & 0xFF);
            bytes[offset + 2] = (uint8) ((bits >> 16) & 0xFF);
            bytes[offset + 3] = (uint8) ((bits >> 24) & 0xFF);
        }

        return bytes;
    }

    /**
     * Decodes into destination starting at destination_offset and returns the
     * number of values written.  A short or malformed blob is decoded as far
     * as it goes instead of raising; callers treat a short result as corrupt
     * data.
     */
    public static int decode(uint8* raw, int length, int dim, float[] destination,
        int destination_offset) {
        if (raw == null || length <= 0 || dim <= 0)
            return 0;

        int available = int.min(dim, length / 4);
        for (int ctr = 0; ctr < available; ctr++) {
            int offset = ctr * 4;
            uint32 bits = (uint32) raw[offset]
                | ((uint32) raw[offset + 1] << 8)
                | ((uint32) raw[offset + 2] << 16)
                | ((uint32) raw[offset + 3] << 24);
            float value = 0.0f;
            Memory.copy(&value, &bits, 4);
            destination[destination_offset + ctr] = value;
        }

        return available;
    }
}
