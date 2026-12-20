/* Copyright 2026
 *
 * This software is licensed under the GNU Lesser General Public License
 * (version 2.1 or later).  See the COPYING file in this distribution.
 */

private int failures = 0;

private void expect(bool condition, string message) {
    if (!condition) {
        stderr.printf("FAIL: %s\n", message);
        failures++;
    }
}

int main(string[] args) {
    expect(CrashReport.parse_consent(null) == CrashReport.Consent.UNDECIDED, "null consent");
    expect(CrashReport.parse_consent(" enabled\n") == CrashReport.Consent.ENABLED, "enabled consent");
    expect(CrashReport.parse_consent("disabled") == CrashReport.Consent.DISABLED, "disabled consent");
    expect(CrashReport.parse_consent("maybe") == CrashReport.Consent.UNDECIDED, "unknown consent");
    expect(CrashReport.consent_value(CrashReport.Consent.ENABLED) == "enabled", "consent output");

    expect(CrashReport.format_signal(11) == "SIGSEGV (11)", "SIGSEGV name");
    expect(CrashReport.format_signal(6) == "SIGABRT (6)", "SIGABRT name");
    expect(CrashReport.format_signal(99) == "signal 99", "unknown signal name");

    expect(CrashReport.tail("a\nb\nc\n", 2) == "b\nc\n", "tail line limit");
    expect(CrashReport.tail("a\nb\nc", 2) == "b\nc", "tail without trailing newline");
    expect(CrashReport.tail("one\ntwo\n", 5) == "one\ntwo\n", "tail short input");
    string big = "discard this line\n" + string.nfill(100, 'x') + "\nkeep me\n";
    expect(CrashReport.tail(big, 10, 50) == "keep me\n", "tail byte limit starts on a line");

    string text = "Crash report: a b\n/tmp/photo.jpg?x=1&y=2";
    string encoded = CrashReport.percent_encode(text);
    expect(encoded == "Crash%20report%3A%20a%20b%0A%2Ftmp%2Fphoto.jpg%3Fx%3D1%26y%3D2",
        "percent encoding: " + encoded);

    string report = "Shotbetter crash report\nFailure: SIGSEGV (11)\n";
    bool full = false;
    string url = CrashReport.make_github_url(report, "0.2.2", out full);
    expect(full, "short report fits in URL");
    expect(url.has_prefix(CrashReport.GITHUB_ISSUES_URL + "/new?title="), "GitHub issue URL");
    expect(url.contains("SIGSEGV"), "report text is encoded in URL");

    string gitea_url = CrashReport.make_gitea_url(report, "0.2.2", out full);
    expect(full, "short report fits in Gitea URL");
    expect(gitea_url.has_prefix(CrashReport.GITEA_ISSUES_URL + "/new?title="),
        "Gitea issue URL: " + gitea_url);
    expect(gitea_url.contains("SIGSEGV"), "Gitea URL contains encoded report");

    string long_report = report + string.nfill(10000, 'x');
    string short_url = CrashReport.make_github_url(long_report, "0.2.2", out full, 2000);
    expect(!full, "long report is not included in full");
    expect(short_url.length <= 2000, "long report URL is bounded");
    expect(short_url.contains("clipboard"), "shortened URL mentions clipboard");

    string short_gitea_url = CrashReport.make_gitea_url(long_report, "0.2.2", out full, 2000);
    expect(!full, "long report is not included in full for Gitea");
    expect(short_gitea_url.has_prefix(CrashReport.GITEA_ISSUES_URL + "/new?title="),
        "shortened Gitea issue URL");
    expect(short_gitea_url.length <= 2000, "shortened Gitea URL is bounded");

    string formatted = CrashReport.format_report("0.2.2", "Library", "now", "Debian",
        "SIGSEGV (11)", "boom", "trace line", "log line\n");
    expect(formatted.contains("Version: 0.2.2"), "report version");
    expect(formatted.contains("Failure: SIGSEGV (11)"), "report failure");
    expect(formatted.contains("Fatal error:\nboom"), "report fatal message");
    expect(formatted.contains("trace line"), "report trace");
    expect(formatted.contains("log line"), "report log");
    expect(formatted.contains("Nothing has been sent"), "report privacy note");

    string omitted = CrashReport.format_report("0.2.2", "Library", "now", "Debian",
        "SIGSEGV (11)", null, null, null);
    expect(omitted.contains("omitted"), "log omission is explicit");

    if (failures > 0) {
        stderr.printf("%d crash report test(s) failed\n", failures);
        return 1;
    }

    stdout.printf("crash report tests passed\n");
    return 0;
}
