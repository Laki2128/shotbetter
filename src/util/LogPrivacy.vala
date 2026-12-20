/* Copyright 2026
 *
 * This software is licensed under the GNU Lesser General Public License
 * (version 2.1 or later).  See the COPYING file in this distribution.
 */

/**
 * Redacts personal data from diagnostic log messages before they are written
 * to disk or to the terminal.  Source-level logging should still avoid such
 * data; this is the safety net for GLib messages and plugin output.
 */
public class LogPrivacy : Object {
    public const string PRIVACY_VERSION = "2";
    public const string PATH_PLACEHOLDER = "[path]";
    public const string FILE_PLACEHOLDER = "[file]";
    public const string LOCATION_PLACEHOLDER = "[location]";
    public const string COORDINATES_PLACEHOLDER = "[coordinates]";
    public const string WITHHELD_MESSAGE = "[log message withheld: privacy filter error]";

    private const string MEDIA_EXTENSIONS =
        "jpe?g|png|gif|bmp|tiff?|webp|avif|hei[cf]|jxl|jp2|cr2|cr3|nef|arw|dng|orf|rw2|raf|pef|srw|x3f|mp4|m4v|mov|avi|mkv|webm|mpe?g|3gp|mts|m2ts|ogv";

    private static Regex? file_uri_regex = null;
    private static Regex? quoted_path_regex = null;
    private static Regex? absolute_path_regex = null;
    private static Regex? windows_path_regex = null;
    private static Regex? quoted_media_regex = null;
    private static Regex? media_token_regex = null;
    private static Regex? labelled_coordinate_regex = null;
    private static Regex? coordinate_pair_regex = null;
    private static Regex? dms_coordinate_regex = null;
    private static Regex? degree_coordinate_regex = null;

    private static void ensure_regexes() {
        if (file_uri_regex != null)
            return;

        try {
            file_uri_regex = new Regex("file://[^\\s\"'<>]+", RegexCompileFlags.CASELESS);
            quoted_path_regex = new Regex("([\"'])[^\"'\\n]*[/\\\\][^\"'\\n]*\\1");
            // GLib error messages often wrap paths in typographic quotes
            // (“/home/...”); treat those opening quotes like the ASCII ones.
            absolute_path_regex = new Regex("(^|[\\s=(:“”‘’])[~.]{0,2}/[^\\s\"'<>)]+");
            windows_path_regex = new Regex("[A-Za-z]:\\\\[^\\s\"'<>]+");
            quoted_media_regex = new Regex("[\"'][^\"'\\n]*\\.(?:" + MEDIA_EXTENSIONS + ")[\"']",
                RegexCompileFlags.CASELESS);
            media_token_regex = new Regex("[^\\s\"'<>]*\\.(?:" + MEDIA_EXTENSIONS + ")\\b",
                RegexCompileFlags.CASELESS);
            labelled_coordinate_regex = new Regex(
                "\\b(latitude|longitude|gps_latitude|gps_longitude|gps_lat|gps_lon|center_lat|center_lon|lat|lon|lng|gps)\\b\\s*[:=]?\\s*[-+]?\\d+(?:\\.\\d+)?(?:\\s*°?\\s*[NSEW])?",
                RegexCompileFlags.CASELESS);
            coordinate_pair_regex = new Regex(
                "[-+]?\\d{1,3}\\.\\d{2,}\\s*[,;]\\s*[-+]?\\d{1,3}\\.\\d{2,}");
            dms_coordinate_regex = new Regex(
                "[-+]?\\d{1,3}\\s*°\\s*\\d{1,2}\\s*['′]\\s*(?:\\d{1,2}(?:\\.\\d+)?\\s*[\"″]?\\s*)?[NSEW]?");
            degree_coordinate_regex = new Regex("[-+]?\\d{1,3}(?:\\.\\d+)?\\s*°\\s*[NSEW]",
                RegexCompileFlags.CASELESS);
        } catch (RegexError err) {
            critical("Unable to compile log privacy expressions: %s", err.message);
            file_uri_regex = null;
        }
    }

    private static string replace(Regex? regex, string text, string replacement) {
        if (regex == null)
            return WITHHELD_MESSAGE;

        try {
            return regex.replace(text, -1, 0, replacement);
        } catch (RegexError err) {
            return WITHHELD_MESSAGE;
        }
    }

    public static string sanitize(string message) {
        if (message == "")
            return message;

        ensure_regexes();
        if (file_uri_regex == null)
            return WITHHELD_MESSAGE;

        string text = message;
        text = replace(file_uri_regex, text, PATH_PLACEHOLDER);
        text = replace(quoted_path_regex, text, PATH_PLACEHOLDER);
        text = replace(absolute_path_regex, text, "\\1" + PATH_PLACEHOLDER);
        text = replace(windows_path_regex, text, PATH_PLACEHOLDER);
        text = replace(quoted_media_regex, text, FILE_PLACEHOLDER);
        text = replace(media_token_regex, text, FILE_PLACEHOLDER);
        text = replace(labelled_coordinate_regex, text, "\\1=" + LOCATION_PLACEHOLDER);
        text = replace(coordinate_pair_regex, text, COORDINATES_PLACEHOLDER);
        text = replace(dms_coordinate_regex, text, COORDINATES_PLACEHOLDER);
        text = replace(degree_coordinate_regex, text, COORDINATES_PLACEHOLDER);

        return text;
    }
}
