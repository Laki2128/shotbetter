/* SPDX-License-Identifier: GPL-3.0-or-later
 * Copyright 2026
 *
 * Pure-logic tests for video metadata date parsing.  No GTK or database.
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

private void write_mvhd_file(string path, uint version, uint64 quicktime_time) throws Error {
    if (FileUtils.test(path, FileTest.EXISTS))
        FileUtils.unlink(path);

    DataOutputStream stream = new DataOutputStream(
        File.new_for_path(path).create(FileCreateFlags.NONE));
    stream.set_byte_order(DataStreamByteOrder.BIG_ENDIAN);

    // Minimal QuickTime file: an empty ftyp atom followed by moov/mvhd.
    stream.put_uint32(8);
    stream.put_string("ftyp");

    uint32 mvhd_payload_size = (version == 1) ? 12 : 8;
    uint32 mvhd_size = 8 + mvhd_payload_size;
    stream.put_uint32(8 + mvhd_size);
    stream.put_string("moov");
    stream.put_uint32(mvhd_size);
    stream.put_string("mvhd");
    stream.put_uint32(version << 24);
    if (version == 1)
        stream.put_uint64(quicktime_time);
    else
        stream.put_uint32((uint32) quicktime_time);

    stream.close();
}

private MetadataDateTime? read_creation_date(string path) throws Error {
    VideoMetadata metadata = new VideoMetadata();
    metadata.read_from_file(File.new_for_path(path));
    return metadata.get_creation_date_time();
}

private int main(string[] args) {
    string path = Path.build_filename(Environment.get_tmp_dir(),
        "shotbetter-video-metadata-test-" + get_monotonic_time().to_string() + ".mp4");
    const int64 EXPECTED = 1704164645; // 2024-01-02 03:04:05 UTC
    const uint64 QUICKTIME_TIME = (uint64) EXPECTED + 2082844800;

    try {
        write_mvhd_file(path, 0, QUICKTIME_TIME);
        MetadataDateTime? v0 = read_creation_date(path);
        check(v0 != null && v0.get_timestamp() == EXPECTED,
            "QuickTime mvhd version 0 creation time is decoded");

        write_mvhd_file(path, 1, QUICKTIME_TIME);
        MetadataDateTime? v1 = read_creation_date(path);
        check(v1 != null && v1.get_timestamp() == EXPECTED,
            "QuickTime mvhd version 1 64-bit creation time is decoded");

        write_mvhd_file(path, 0, 0);
        check(read_creation_date(path) == null,
            "unset version 0 creation time is treated as missing");

        write_mvhd_file(path, 1, 0);
        check(read_creation_date(path) == null,
            "unset version 1 creation time is treated as missing");

        write_mvhd_file(path, 2, QUICKTIME_TIME);
        check(read_creation_date(path) == null,
            "unsupported mvhd version is treated as missing");
    } catch (Error err) {
        failures++;
        stderr.printf("FAIL - %s\n", err.message);
    }

    FileUtils.unlink(path);
    stdout.printf("\n%d checks, %d failures\n", checks, failures);
    return failures == 0 ? 0 : 1;
}
