import com.ecco.model.ToolDefinition;
import com.ecco.tools.Tool;
import com.google.gson.JsonArray;
import com.google.gson.JsonObject;

import java.io.BufferedReader;
import java.io.IOException;
import java.nio.charset.StandardCharsets;
import java.nio.file.Files;
import java.nio.file.Path;
import java.util.ArrayList;
import java.util.List;
import java.util.Locale;
import java.util.Map;
import java.util.Set;

/**
 * Finite single-file Java plugin ({@code csv_summary}) that summarizes local
 * {@code .csv} or {@code .tsv} record files (row count, columns, numeric
 * sum/min/max/mean, and sample rows) deterministically so a 3B model never
 * guesses spreadsheet math.
 */
public final class CsvSummaryTool implements Tool {

    private static final int MAX_ROWS = 5000;

    @Override
    public String name() {
        return "csv_summary";
    }

    @Override
    public String description() {
        return "Inspect a local CSV/TSV records file and compute exact row count, columns, and numeric column stats (sum, mean, min, max).";
    }

    @Override
    public Set<String> triggerKeywords() {
        return Set.of("csv", "tsv", "records", "rows", "columns", "spreadsheet", "dataset");
    }

    @Override
    public String scopeAndLimits() {
        return "Read-only CSV/TSV inspector (max " + MAX_ROWS + " rows, simple comma/tab splitting; does not modify files or run SQL joins).";
    }

    @Override
    public ToolDefinition definition() {
        JsonObject pathProp = new JsonObject();
        pathProp.addProperty("type", "string");
        pathProp.addProperty("description", "Path to the local .csv or .tsv file.");

        JsonObject props = new JsonObject();
        props.add("path", pathProp);

        JsonArray req = new JsonArray();
        req.add("path");

        JsonObject schema = new JsonObject();
        schema.addProperty("type", "object");
        schema.add("properties", props);
        schema.add("required", req);
        return new ToolDefinition(name(), description(), schema);
    }

    @Override
    public String describeAction(Map<String, String> arguments) {
        return "Summarize CSV/TSV records & numeric column stats in `" + arguments.getOrDefault("path", "").trim() + "`";
    }

    @Override
    public String execute(Map<String, String> arguments) throws IOException {
        String rawPath = arguments.getOrDefault("path", "").trim();
        if (rawPath.isEmpty()) {
            return "[error] Missing required argument: path";
        }
        Path file = Path.of(rawPath).toAbsolutePath().normalize();
        if (!Files.isRegularFile(file)) {
            return "[error] File not found: " + rawPath;
        }

        String delimiter = rawPath.toLowerCase(Locale.ROOT).endsWith(".tsv") ? "\t" : ",";
        try (BufferedReader reader = Files.newBufferedReader(file, StandardCharsets.UTF_8)) {
            String headerLine = reader.readLine();
            if (headerLine == null || headerLine.isBlank()) {
                return "[error] CSV file is empty: " + rawPath;
            }
            String[] headers = splitRow(headerLine, delimiter);
            int cols = headers.length;
            long[] numCount = new long[cols];
            double[] sum = new double[cols];
            double[] min = new double[cols];
            double[] max = new double[cols];
            for (int c = 0; c < cols; c++) {
                min[c] = Double.POSITIVE_INFINITY;
                max[c] = Double.NEGATIVE_INFINITY;
            }

            List<String> samples = new ArrayList<>();
            int rows = 0;
            String line;
            while (rows < MAX_ROWS && (line = reader.readLine()) != null) {
                if (line.isBlank()) {
                    continue;
                }
                rows++;
                if (samples.size() < 3) {
                    samples.add(line.length() > 120 ? line.substring(0, 120) + "..." : line);
                }
                String[] cells = splitRow(line, delimiter);
                for (int c = 0; c < Math.min(cols, cells.length); c++) {
                    String cleaned = cells[c].replace("$", "").replace(",", "").trim();
                    if (cleaned.isEmpty()) {
                        continue;
                    }
                    try {
                        double v = Double.parseDouble(cleaned);
                        numCount[c]++;
                        sum[c] += v;
                        if (v < min[c]) min[c] = v;
                        if (v > max[c]) max[c] = v;
                    } catch (NumberFormatException ignored) {
                        // Text column cell
                    }
                }
            }

            StringBuilder out = new StringBuilder();
            out.append("CSV Summary: ").append(file.getFileName())
                    .append(" (").append(rows).append(rows >= MAX_ROWS ? "+ rows scanned" : " rows")
                    .append(", ").append(cols).append(" columns)\n");
            out.append("Columns: ").append(String.join(", ", headers)).append("\n\nNumeric Column Stats:\n");
            boolean anyNumeric = false;
            for (int c = 0; c < cols; c++) {
                if (numCount[c] > 0) {
                    anyNumeric = true;
                    out.append(String.format(Locale.US,
                            "- %s (n=%d): sum=%.2f | mean=%.2f | min=%.2f | max=%.2f\n",
                            headers[c], numCount[c], sum[c], sum[c] / numCount[c], min[c], max[c]));
                }
            }
            if (!anyNumeric) {
                out.append("- (no numeric columns detected)\n");
            }
            if (!samples.isEmpty()) {
                out.append("\nSample Rows:\n");
                for (String s : samples) {
                    out.append("  ").append(s).append("\n");
                }
            }
            return out.toString().stripTrailing();
        }
    }

    private static String[] splitRow(String line, String delimiter) {
        String[] parts = line.split(delimiter, -1);
        for (int i = 0; i < parts.length; i++) {
            String p = parts[i].trim();
            if (p.length() >= 2 && p.startsWith("\"") && p.endsWith("\"")) {
                p = p.substring(1, p.length() - 1);
            }
            parts[i] = p;
        }
        return parts;
    }
}
