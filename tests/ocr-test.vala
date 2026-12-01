/* Copyright 2026
 *
 * Pure-logic tests for the Tesseract TSV parser.
 *
 * Run with ./build.sh test or tests/run-tests.sh.
 */

private int ocr_failures = 0;
private int ocr_checks = 0;

private void check(bool condition, string what) {
    ocr_checks++;
    if (condition) {
        stdout.printf("ok   - %s\n", what);
    } else {
        ocr_failures++;
        stderr.printf("FAIL - %s\n", what);
    }
}

private void check_near(double actual, double expected, double epsilon, string what) {
    check(Math.fabs(actual - expected) <= epsilon, "%s (expected %f, got %f)".printf(what,
        expected, actual));
}

private const string HEADER =
    "level\tpage_num\tblock_num\tpar_num\tline_num\tword_num\tleft\ttop\twidth\theight\tconf\ttext";

private void test_multiple_lines() {
    string tsv = HEADER + "\n"
        + "1\t1\t0\t0\t0\t0\t0\t0\t400\t100\t-1\t\n"
        + "5\t1\t1\t1\t1\t1\t10\t10\t60\t20\t90\tHello\n"
        + "5\t1\t1\t1\t1\t2\t80\t10\t70\t20\t80\tworld\n"
        + "5\t1\t1\t1\t2\t1\t10\t40\t100\t20\t100\tSecond\n"
        + "5\t1\t1\t2\t1\t1\t10\t90\t120\t20\t70\tParagraph\n";

    OcrTsvLine[] lines = OcrTsvParser.parse(tsv, 400, 200);
    check(lines.length == 3, "multiple lines: three lines are emitted");

    if (lines.length >= 3) {
        OcrTsvLine first = lines[0];
        check(first.text == "Hello world", "multiple lines: words join in order");
        check(first.block_index == 1 && first.paragraph_index == 1
            && first.line_index == 1, "multiple lines: structural indices are preserved");
        check_near(first.confidence, 0.85, 0.0001, "multiple lines: confidence is averaged");
        check_near(first.x, 10.0 / 400.0, 0.0001, "multiple lines: x is normalized");
        check_near(first.y, 10.0 / 200.0, 0.0001, "multiple lines: y is normalized");
        check_near(first.width, 140.0 / 400.0, 0.0001, "multiple lines: width is unioned");
        check_near(first.height, 20.0 / 200.0, 0.0001, "multiple lines: height is unioned");

        check(lines[1].text == "Second", "multiple lines: second line text");
        check(lines[1].line_index == 2, "multiple lines: second line index");
        check(lines[2].text == "Paragraph", "multiple lines: paragraph two is separate");
        check(lines[2].paragraph_index == 2, "multiple lines: paragraph index");
    }
}

private void test_empty_and_bad_rows() {
    string tsv = HEADER + "\n"
        + "\n"
        + "5\t1\n"
        + "not-a-row\n"
        + "5\t1\t1\t1\t1\t1\t0\t0\t0\t0\t90\tZero\n"
        + "5\t1\t1\t1\t1\t2\t10\t10\t50\t20\t90\t\n"
        + "5\t1\t1\t1\t2\t1\t10\t40\t90\t20\t-1\tUnknown\n";

    OcrTsvLine[] lines = OcrTsvParser.parse(tsv, 100, 100);
    check(lines.length == 1, "bad rows: only the line with text survives");
    if (lines.length == 1) {
        check(lines[0].text == "Unknown", "bad rows: empty words are skipped");
        check_near(lines[0].confidence, 0.0, 0.0001,
            "bad rows: missing confidence becomes zero");
    }
}

private void test_crlf() {
    string tsv = HEADER + "\r\n"
        + "5\t1\t1\t1\t1\t1\t10\t20\t30\t40\t95\tCRLF\r\n";

    OcrTsvLine[] lines = OcrTsvParser.parse(tsv, 100, 100);
    check(lines.length == 1, "crlf: row is parsed");
    if (lines.length == 1) {
        check(lines[0].text == "CRLF", "crlf: carriage return is stripped");
        check_near(lines[0].x, 0.1, 0.0001, "crlf: box still normalized");
    }
}

private void test_empty_input() {
    check(OcrTsvParser.parse("", 100, 100).length == 0, "empty: empty input yields no lines");
    check(OcrTsvParser.parse(HEADER, 100, 100).length == 0,
        "empty: header alone yields no lines");
}

private void test_raw_coordinates() {
    string tsv = HEADER + "\n"
        + "5\t1\t1\t1\t1\t1\t10\t20\t30\t40\t95\tRaw\n";

    OcrTsvLine[] lines = OcrTsvParser.parse(tsv, 0, 0);
    check(lines.length == 1, "raw: line is parsed");
    if (lines.length == 1) {
        check_near(lines[0].x, 10.0, 0.0001, "raw: x stays in pixels");
        check_near(lines[0].width, 30.0, 0.0001, "raw: width stays in pixels");
    }
}

private void test_screenshot_names() {
    check(Analysis.OcrNaming.is_screenshot("Screenshot 2026-12-01", "shot.png"),
        "screenshot: title is detected");
    check(Analysis.OcrNaming.is_screenshot("", "Screenshot_20261201.png"),
        "screenshot: file name is detected");
    check(Analysis.OcrNaming.is_screenshot("Screen Shot 2026-12-01", null),
        "screenshot: spaced form is detected");
    check(!Analysis.OcrNaming.is_screenshot("Holiday", "DSC_0001.jpg"),
        "screenshot: ordinary photo is not a screenshot");
    check(!Analysis.OcrNaming.is_screenshot(null, null),
        "screenshot: null values are safe");
}

public int main(string[] args) {
    test_multiple_lines();
    test_empty_and_bad_rows();
    test_crlf();
    test_empty_input();
    test_raw_coordinates();
    test_screenshot_names();

    stdout.printf("\n%d checks, %d failure(s)\n", ocr_checks, ocr_failures);

    return (ocr_failures == 0) ? 0 : 1;
}
