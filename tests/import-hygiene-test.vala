/* SPDX-License-Identifier: GPL-3.0-or-later
 *
 * Pure-logic tests for import directory timestamps and BMFF ftyp brands.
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

private void write_u32(uint8[] data, int offset, uint32 value) {
    data[offset] = (uint8) ((value >> 24) & 0xff);
    data[offset + 1] = (uint8) ((value >> 16) & 0xff);
    data[offset + 2] = (uint8) ((value >> 8) & 0xff);
    data[offset + 3] = (uint8) (value & 0xff);
}

private uint8[] make_ftyp(string major, string[] compatible, uint32 declared_size = 0) {
    int length = 16 + (compatible.length * 4);
    uint8[] data = new uint8[length];
    write_u32(data, 0, declared_size == 0 ? (uint32) length : declared_size);
    data[4] = 'f';
    data[5] = 't';
    data[6] = 'y';
    data[7] = 'p';
    for (int i = 0; i < 4; i++) {
        data[8 + i] = (uint8) major[i];
        data[12 + i] = 0;
    }
    for (int j = 0; j < compatible.length; j++) {
        for (int i = 0; i < 4; i++)
            data[16 + (j * 4) + i] = (uint8) compatible[j][i];
    }

    return data;
}

private int main(string[] args) {
    check(ImportHygiene.resolve_import_timestamp(0, 1234) == 1234,
        "zero import timestamp falls back to now");
    check(ImportHygiene.resolve_import_timestamp(5678, 1234) == 5678,
        "non-zero import timestamp is preserved");

    // The test runner sets TZ=America/New_York.  A local late-evening time is
    // the next day in UTC, so this verifies local rather than UTC formatting.
    time_t local_evening = (time_t) new DateTime.local(2026, 1, 1, 23, 30, 0).to_unix();
    check(ImportHygiene.format_import_directory_pattern("%Y/%m/%d", local_evening)
        == "2026/01/01", "import directory uses local calendar date");
    check(ImportHygiene.safe_import_directory_pattern("%Y/%m/%d", local_evening)
        == "2026/01/01", "safe import pattern keeps normal relative path");
    check(ImportHygiene.safe_import_directory_pattern("../outside", local_evening) == null,
        "import pattern with parent traversal is rejected");
    check(ImportHygiene.safe_import_directory_pattern("%Y/../../outside", local_evening)
        == null, "formatted import pattern cannot escape upward");
    check(ImportHygiene.safe_import_directory_pattern("/absolute", local_evening) == null,
        "absolute import pattern is rejected");
    check(ImportHygiene.safe_import_directory_pattern("%Y\\..\\escape", local_evening)
        == null, "import pattern with backslash is rejected");

    uint8[] avif_major = make_ftyp("avif", {});
    check(ImportHygiene.bmff_ftyp_matches(avif_major, { "avif", "avis" }),
        "AVIF major brand is recognized");
    check(!ImportHygiene.bmff_ftyp_matches(avif_major, { "heic", "mif1" }),
        "AVIF major brand is not treated as HEIF");

    uint8[] mif1_avif = make_ftyp("mif1", { "mif1", "avif" });
    check(ImportHygiene.bmff_ftyp_matches(mif1_avif, { "avif", "avis" }),
        "mif1 container with compatible avif brand is recognized as AVIF");
    check(ImportHygiene.bmff_ftyp_matches(mif1_avif, { "heic", "mif1" }),
        "mif1 container still matches HEIF brands");

    uint8[] heic_mif1 = make_ftyp("heic", { "mif1" });
    check(!ImportHygiene.bmff_ftyp_matches(heic_mif1, { "avif", "avis" }),
        "HEIC container is not recognized as AVIF");

    uint8[] not_ftyp = make_ftyp("avif", {});
    not_ftyp[4] = 'm';
    check(!ImportHygiene.bmff_ftyp_matches(not_ftyp, { "avif" }),
        "non-ftyp BMFF box is rejected");

    uint8[] truncated = new uint8[12];
    check(!ImportHygiene.bmff_ftyp_matches(truncated, { "avif" }),
        "truncated BMFF header is rejected");

    uint8[] bad_size = make_ftyp("avif", {}, 8);
    check(!ImportHygiene.bmff_ftyp_matches(bad_size, { "avif" }),
        "invalid ftyp box size is rejected");

    stdout.printf("\n%d checks, %d failures\n", checks, failures);
    return failures == 0 ? 0 : 1;
}
