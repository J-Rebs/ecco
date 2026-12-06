package com.ecco.tools;

import com.ecco.CliConfig;
import com.ecco.model.ToolDefinition;
import com.google.gson.JsonArray;
import com.google.gson.JsonObject;

import java.io.IOException;
import java.io.InputStream;
import java.nio.charset.StandardCharsets;
import java.nio.file.FileVisitResult;
import java.nio.file.Files;
import java.nio.file.Path;
import java.nio.file.SimpleFileVisitor;
import java.nio.file.attribute.BasicFileAttributes;
import java.util.ArrayList;
import java.util.EnumSet;
import java.util.List;
import java.util.Locale;
import java.util.Map;
import java.util.Objects;
import java.util.Set;

/**
 * Pure-Java, read-only workspace text search tool ({@code search_files}) — the
 * built-in "grep" primitive completing Ecco's {@link ToolCategory#WORKSPACE} stdlib.
 */
public final class SearchFilesTool implements Tool {

    public static final String NAME = "search_files";
    private static final int MAX_DEPTH = 7;
    private static final int MAX_FILES_SCANNED = 150;
    private static final int MAX_HITS = 25;
    private static final int MAX_OUTPUT_CHARS = 2000;
    private static final long MAX_FILE_BYTES = 512 * 1024L;

    private static final Set<String> SKIPPED_DIRS = Set.of(
            ".git", "target", "build", "node_modules", ".idea", ".gradle", "dist", "out", "ecco-chats", "__pycache__");

    private final Path workspaceRoot;

    public SearchFilesTool() {
        this(Path.of("").toAbsolutePath().normalize());
    }

    public SearchFilesTool(Path workspaceRoot) {
        this.workspaceRoot = Objects.requireNonNull(workspaceRoot, "workspaceRoot must not be null")
                .toAbsolutePath().normalize();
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
        return "Search local text/code files for a case-insensitive keyword or phrase "
                + "(returns matching `file:line: excerpt` hits without shelling out).";
    }

    @Override
    public String scopeAndLimits() {
        return "Read-only plain-text substring search (requires [y/N] approval, max depth " + MAX_DEPTH
                + ", max " + MAX_FILES_SCANNED + " text files <= 512 KB, top " + MAX_HITS
                + " line hits; skips binaries, build dirs, and symlinks).";
    }

    @Override
    public ToolDefinition definition() {
        JsonObject queryProp = new JsonObject();
        queryProp.addProperty("type", "string");
        queryProp.addProperty("description", "Keyword, symbol, or phrase to search for (e.g. 'ToolRouter' or 'num_ctx').");

        JsonObject pathProp = new JsonObject();
        pathProp.addProperty("type", "string");
        pathProp.addProperty("description", "Optional directory or file path to scope the search (defaults to '.').");

        JsonObject props = new JsonObject();
        props.add("query", queryProp);
        props.add("path", pathProp);

        JsonArray required = new JsonArray();
        required.add("query");

        JsonObject schema = new JsonObject();
        schema.addProperty("type", "object");
        schema.add("properties", props);
        schema.add("required", required);
        return new ToolDefinition(name(), description(), schema);
    }

    @Override
    public String describeAction(Map<String, String> arguments) {
        String q = arguments.getOrDefault("query", "").trim();
        String p = arguments.getOrDefault("path", ".").trim();
        return "Search workspace files in `" + (p.isEmpty() ? "." : p) + "` for \"" + q + "\"";
    }

    @Override
    public String execute(Map<String, String> arguments) throws IOException {
        String query = arguments.getOrDefault("query", "").trim();
        if (query.isEmpty()) {
            return "[error] Missing required argument: query";
        }
        String rawPath = arguments.getOrDefault("path", ".").trim();
        Path target = rawPath.isEmpty() || ".".equals(rawPath)
                ? workspaceRoot
                : resolveTarget(rawPath);

        if (!Files.exists(target)) {
            return "[error] Path does not exist: " + rawPath;
        }

        String needle = query.toLowerCase(Locale.ROOT);
        List<String> hits = new ArrayList<>();
        int[] filesScanned = {0};

        if (Files.isRegularFile(target)) {
            searchSingleFile(target, needle, hits);
            filesScanned[0] = 1;
        } else {
            Files.walkFileTree(target, EnumSet.noneOf(java.nio.file.FileVisitOption.class), MAX_DEPTH, new SimpleFileVisitor<>() {
                @Override
                public FileVisitResult preVisitDirectory(Path dir, BasicFileAttributes attrs) {
                    if (attrs.isSymbolicLink()) {
                        return FileVisitResult.SKIP_SUBTREE;
                    }
                    if (!dir.equals(target) && dir.getFileName() != null) {
                        String name = dir.getFileName().toString();
                        if (SKIPPED_DIRS.contains(name) || (name.startsWith(".") && name.length() > 1)) {
                            return FileVisitResult.SKIP_SUBTREE;
                        }
                    }
                    return FileVisitResult.CONTINUE;
                }

                @Override
                public FileVisitResult visitFile(Path file, BasicFileAttributes attrs) {
                    if (attrs.isSymbolicLink() || !attrs.isRegularFile() || attrs.size() > MAX_FILE_BYTES) {
                        return FileVisitResult.CONTINUE;
                    }
                    if (filesScanned[0] >= MAX_FILES_SCANNED || hits.size() >= MAX_HITS) {
                        return FileVisitResult.TERMINATE;
                    }
                    if (!looksBinary(file)) {
                        filesScanned[0]++;
                        searchSingleFile(file, needle, hits);
                    }
                    return hits.size() >= MAX_HITS ? FileVisitResult.TERMINATE : FileVisitResult.CONTINUE;
                }
            });
        }

        if (hits.isEmpty()) {
            return "No matches for \"" + query + "\" (scanned " + filesScanned[0] + " text files).";
        }

        StringBuilder sb = new StringBuilder("Matches for \"" + query + "\" (")
                .append(hits.size()).append(hits.size() >= MAX_HITS ? "+ hits" : " hits")
                .append(", ").append(filesScanned[0]).append(" files scanned):\n");
        for (String h : hits) {
            if (sb.length() + h.length() + 2 > MAX_OUTPUT_CHARS) {
                sb.append("... (truncated)");
                break;
            }
            sb.append(h).append("\n");
        }
        return sb.toString().stripTrailing();
    }

    private void searchSingleFile(Path file, String lowerNeedle, List<String> hits) {
        try {
            List<String> lines = Files.readAllLines(file, StandardCharsets.UTF_8);
            String rel = formatRelative(file);
            for (int i = 0; i < lines.size() && hits.size() < MAX_HITS; i++) {
                String line = lines.get(i);
                if (line.toLowerCase(Locale.ROOT).contains(lowerNeedle)) {
                    String excerpt = line.trim();
                    if (excerpt.length() > 120) {
                        excerpt = excerpt.substring(0, 120) + "...";
                    }
                    hits.add(rel + ":" + (i + 1) + ": " + excerpt);
                }
            }
        } catch (IOException ignored) {
            // Skip non-UTF-8 or unreadable files quietly.
        }
    }

    private String formatRelative(Path file) {
        Path abs = file.toAbsolutePath().normalize();
        if (abs.startsWith(workspaceRoot)) {
            return workspaceRoot.relativize(abs).toString();
        }
        return abs.toString();
    }

    private Path resolveTarget(String rawPath) {
        Path expanded = CliConfig.expandPath(rawPath);
        return expanded.isAbsolute() ? expanded.normalize() : workspaceRoot.resolve(expanded).normalize();
    }

    private static boolean looksBinary(Path file) {
        try (InputStream in = Files.newInputStream(file)) {
            byte[] buf = in.readNBytes(512);
            for (byte b : buf) {
                if (b == 0) {
                    return true;
                }
            }
            return false;
        } catch (IOException e) {
            return true;
        }
    }
}
