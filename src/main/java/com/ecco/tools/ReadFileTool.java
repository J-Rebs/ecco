package com.ecco.tools;

import com.ecco.CliConfig;
import com.ecco.context.FileInspector;
import com.ecco.context.FileInspector.FileSnapshot;
import com.ecco.model.ToolDefinition;
import com.google.gson.JsonArray;
import com.google.gson.JsonObject;

import java.io.IOException;
import java.nio.file.Files;
import java.nio.file.Path;
import java.util.ArrayList;
import java.util.List;
import java.util.Map;
import java.util.Objects;
import java.util.Set;
import java.util.stream.Stream;

/**
 * Permissioned local tool that reads a text file (or a line range) using
 * {@link FileInspector} with context-safe truncation.
 */
public final class ReadFileTool implements Tool {

    public static final String NAME = "read_file";
    private static final int MAX_TOOL_FILE_CHARS = 2000;
    private static final int MAX_SEARCH_DEPTH = 7;
    private static final Set<String> IGNORED_DIRS = Set.of(
            ".git", "target", "build", "dist", "out", "node_modules",
            ".idea", ".vscode", ".gradle", ".venv", "venv", "__pycache__", "ecco-chats");

    private final FileInspector inspector;
    private final Path searchRoot;

    public ReadFileTool(FileInspector inspector) {
        this(inspector, Path.of("").toAbsolutePath().normalize());
    }

    public ReadFileTool(FileInspector inspector, Path searchRoot) {
        this.inspector = Objects.requireNonNull(inspector, "inspector must not be null");
        this.searchRoot = Objects.requireNonNull(searchRoot, "searchRoot must not be null");
    }

    @Override
    public String name() {
        return NAME;
    }

    @Override
    public ToolCategory category() {
        return ToolCategory.WORKSPACE;
    }

    @Override
    public String description() {
        return "Read a local UTF-8 text file (optionally a start_line..end_line slice). "
                + "Use this before making claims about a file's internal code or contents.";
    }

    @Override
    public String scopeAndLimits() {
        return "Read-only UTF-8 text slice (capped at " + MAX_TOOL_FILE_CHARS
                + " chars per call; skips binary files; cannot edit or write files).";
    }

    @Override
    public ToolDefinition definition() {
        JsonObject props = new JsonObject();
        props.add("path", stringProp("Relative or absolute path to the local file."));
        props.add("start_line", stringProp("Optional 1-based start line number."));
        props.add("end_line", stringProp("Optional 1-based end line number."));

        JsonArray required = new JsonArray();
        required.add("path");

        JsonObject schema = new JsonObject();
        schema.addProperty("type", "object");
        schema.add("properties", props);
        schema.add("required", required);
        return new ToolDefinition(name(), description(), schema);
    }

    @Override
    public String describeAction(Map<String, String> arguments) {
        String path = arguments.getOrDefault("path", "").trim();
        String start = arguments.getOrDefault("start_line", "").trim();
        String end = arguments.getOrDefault("end_line", "").trim();
        if (!start.isEmpty() || !end.isEmpty()) {
            return "Read file `" + path + "` (lines " + (start.isEmpty() ? "1" : start)
                    + "-" + (end.isEmpty() ? "end" : end) + ")";
        }
        return "Read file `" + path + "`";
    }

    @Override
    public String execute(Map<String, String> arguments) throws IOException {
        String rawPath = arguments.getOrDefault("path", "").trim();
        if (rawPath.isEmpty()) {
            return "[error] Missing required argument: path";
        }
        Path target = resolveWithWorkspaceFallback(rawPath);
        Integer start = parseOptionalInt(arguments.get("start_line"));
        Integer end = parseOptionalInt(arguments.get("end_line"));
        FileSnapshot snap = inspector.inspect(target, start, end, MAX_TOOL_FILE_CHARS);
        return snap.toPromptBlock();
    }

    /**
     * Resolves {@code rawPath} directly if it exists; otherwise searches the
     * workspace for a case-insensitive filename or path-suffix match so requests
     * like {@code "FileInspector.java"} or {@code "main/java/.../Foo.java"}
     * succeed in a single turn when unambiguous.
     */
    Path resolveWithWorkspaceFallback(String rawPath) throws IOException {
        Path direct = CliConfig.expandPath(rawPath);
        if (Files.exists(direct)) {
            return direct;
        }
        Path againstRoot = searchRoot.resolve(rawPath).normalize();
        if (Files.exists(againstRoot)) {
            return againstRoot;
        }
        if (!Files.isDirectory(searchRoot)) {
            return direct;
        }

        String normalizedQuery = rawPath.replace('\\', '/').toLowerCase();
        int slash = normalizedQuery.lastIndexOf('/');
        String targetFileName = slash >= 0 ? normalizedQuery.substring(slash + 1) : normalizedQuery;

        List<Path> matches = new ArrayList<>();
        findMatchingFiles(searchRoot, 0, normalizedQuery, targetFileName, matches);

        if (matches.size() == 1) {
            return matches.get(0);
        }
        if (matches.size() > 1) {
            List<String> rels = matches.stream()
                    .limit(6)
                    .map(p -> searchRoot.relativize(p).toString())
                    .toList();
            throw new IOException("Multiple files match '" + rawPath + "': " + String.join(", ", rels)
                    + " — specify the exact path.");
        }
        return direct;
    }

    private void findMatchingFiles(
            Path dir,
            int depth,
            String normalizedQuery,
            String targetFileName,
            List<Path> matches) throws IOException {
        if (depth > MAX_SEARCH_DEPTH || matches.size() > 8) {
            return;
        }
        List<Path> children;
        try (Stream<Path> stream = Files.list(dir)) {
            children = stream.toList();
        }
        for (Path child : children) {
            if (Files.isSymbolicLink(child)) {
                continue;
            }
            String name = child.getFileName().toString();
            if (Files.isDirectory(child)) {
                if (IGNORED_DIRS.contains(name) || name.startsWith(".")) {
                    continue;
                }
                findMatchingFiles(child, depth + 1, normalizedQuery, targetFileName, matches);
            } else if (Files.isRegularFile(child)) {
                String relNorm = searchRoot.relativize(child).toString().replace('\\', '/').toLowerCase();
                if (relNorm.endsWith(normalizedQuery) || name.equalsIgnoreCase(targetFileName)) {
                    matches.add(child);
                }
            }
        }
    }

    private static Integer parseOptionalInt(String raw) {
        if (raw == null || raw.isBlank()) {
            return null;
        }
        try {
            return Integer.parseInt(raw.trim());
        } catch (NumberFormatException e) {
            return null;
        }
    }

    private static JsonObject stringProp(String desc) {
        JsonObject obj = new JsonObject();
        obj.addProperty("type", "string");
        obj.addProperty("description", desc);
        return obj;
    }
}
