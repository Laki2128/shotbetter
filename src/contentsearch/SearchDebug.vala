/* Copyright 2026
 *
 * This software is licensed under the GNU Lesser General Public License
 * (version 2.1 or later).  See the COPYING file in this distribution.
 */

namespace ContentSearch {

/**
 * Development-only query runner.  Set
 * SHOTBETTER_DEBUG_SEARCH="laptop,dog,receipt,sunset" to log one query at a
 * time through the normal asynchronous SearchService.
 */
public class DebugSearchRunner : Object {
    private const string ENV_SEARCH = "SHOTBETTER_DEBUG_SEARCH";
    
    private static DebugSearchRunner? active_runner = null;
    private SearchService service;
    private string[] queries = new string[0];
    private int next_query = 0;
    private uint expected_serial = 0;
    private string current_query = "";
    
    private DebugSearchRunner(SearchService service, string[] queries) {
        this.service = service;
        this.queries = queries;
        
        service.results_ready.connect(on_results_ready);
        service.search_failed.connect(on_search_failed);
    }
    
    public static void start_if_requested() {
        string? raw = Environment.get_variable(ENV_SEARCH);
        if (raw == null || raw.strip() == "")
            return;
        
        Gee.ArrayList<string> queries = new Gee.ArrayList<string>();
        foreach (string part in raw.split(",")) {
            string query = part.strip();
            if (query != "")
                queries.add(query);
        }
        
        if (queries.size == 0)
            return;
        
        string[] values = new string[queries.size];
        for (int ctr = 0; ctr < queries.size; ctr++)
            values[ctr] = queries[ctr];
        
        active_runner = new DebugSearchRunner(SearchService.get_instance(), values);
        Idle.add(() => {
            if (active_runner != null)
                active_runner.run_next();
            
            return false;
        });
    }
    
    private void run_next() {
        if (next_query >= queries.length) {
            log_line("CONTENT SEARCH DEBUG: finished %d queries".printf(queries.length));
            
            return;
        }
        
        current_query = queries[next_query++];
        log_line("");
        log_line("CONTENT SEARCH DEBUG: query %d/%d \"%s\"".printf(next_query,
            queries.length, current_query));
        expected_serial = service.search(current_query);
    }
    
    private void on_results_ready(SearchResponse response) {
        if (response.serial != expected_serial)
            return;
        
        log_line("  model=%s sensitivity=%s text=%.1f ms scoring=%.1f ms".printf(
            response.model_id, sensitivity_to_string(response.sensitivity),
            response.text_ms, response.scoring_ms));
        log_line("  matches: strict=%d balanced=%d broad=%d rejected=%d".printf(
            response.strict_count, response.balanced_count, response.broad_count,
            response.rejected_count));
        log_line("  returned=%d".printf(response.results.size));
        
        int top_count = int.min(5, response.results.size);
        for (int ctr = 0; ctr < top_count; ctr++) {
            SearchResult result = response.results[ctr];
            log_line("  top %d %.4f %s".printf(ctr + 1, result.score,
                photo_name(result.photo_id)));
        }
        
        int first_bottom = int.max(0, response.results.size - 5);
        for (int ctr = first_bottom; ctr < response.results.size; ctr++) {
            SearchResult result = response.results[ctr];
            log_line("  bottom %d %.4f %s".printf(ctr - first_bottom + 1, result.score,
                photo_name(result.photo_id)));
        }
        
        if (response.cutoff_photo_id >= 0) {
            log_line("  highest rejected by margin: %.4f %s".printf(response.cutoff_score,
                photo_name(response.cutoff_photo_id)));
        } else {
            log_line("  highest rejected by margin: none");
        }
        
        run_next();
    }
    
    private void on_search_failed(uint serial, string query, string message_text) {
        if (serial != expected_serial)
            return;
        
        log_line("  failed: %s".printf(message_text));
        run_next();
    }
    
    private static void log_line(string text) {
        stdout.printf("%s\n", text);
        stdout.flush();
    }
    
    private static string photo_name(int64 photo_id) {
        PhotoRow? row = PhotoTable.get_instance().get_row(PhotoID(photo_id));
        if (row == null)
            return photo_id.to_string();
        
        return Path.get_basename(row.master.filepath);
    }
}

}
