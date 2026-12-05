package com.ecco.context;

import java.io.IOException;
import java.io.InputStream;
import java.nio.charset.StandardCharsets;
import java.nio.file.Files;
import java.nio.file.Path;
import java.util.ArrayList;
import java.util.Comparator;
import java.util.List;
import java.util.Set;
import java.util.stream.Stream;

/**
 * Simple, context-budget-safe reader for local files and directories.
 *
 * <p>Formats text files with line numbers and caps output length so inspecting a
 * large file cannot overflow a constrained local model's {@code num_ctx} window.
 */
public final class FileInspector {

    public static final int DEFAULT_MAX_CHARS = 3000;
    private static final int MAX_DIR_DEPTH = 7;
    private static final int MAX_DIR_ENTRIES = 120;
    private static final Set<String> IGNORED_DIRS = Set.of(
            ".git", "target", "build", "dist", "node_modules", ".idea", ".vscode", ".gradle",
            ".venv", "venv", "__pycache__", "ecco-chats");

    public record FileSnapshot(
            String displayPath,
            Path path,
            boolean directory,
            String content,
            int totalLines,
            int startLine,
            int endLine,
            boolean truncated) {

        public String toPromptBlock() {
            String header;
            if (directory) {
                header = "--- Directory: " + displayPath
                        + (truncated ? " (truncated)" : "") + " ---";
            } else {
                String range = totalLines == 0
                        ? "empty"
                        : "lines " + startLine + "-" + endLine + " of " + totalLines;
                header = "--- File: " + displayPath + " (" + range
                        + (truncated ? ", truncated" : "") + ") ---";
            }
            return header + "\n" + content;
        }
    }

    public FileSnapshot inspect(Path path) throws IOException {
        return inspect(path, null, null, DEFAULT_MAX_CHARS);
    }

    public FileSnapshot inspect(Path path, Integer startLine, Integer endLine, int maxChars) throws IOException {
        if (maxChars <= 0) {
            throw new IllegalArgumentException("maxChars must be positive");
        }
        Path normalized = path.toAbsolutePath().normalize();
        if (!Files.exists(normalized)) {
            throw new IOException("Path does not exist: " + path);
        }
        String displayPath = relativizeForDisplay(normalized);

        if (Files.isDirectory(normalized)) {
            return inspectDirectory(displayPath, normalized, maxChars);
        }
        if (isLikelyBinary(normalized)) {
            throw new IOException("Skipping binary file: " + displayPath);
        }
        return inspectTextFile(displayPath, normalized, startLine, endLine, maxChars);
    }

    private FileSnapshot inspectTextFile(
            String displayPath,
            Path file,
            Integer requestedStart,
            Integer requestedEnd,
            int maxChars) throws IOException {
        List<String> lines = Files.readAllLines(file, StandardCharsets.UTF_8);
        int total = lines.size();
        if (total == 0) {
            return new FileSnapshot(displayPath, file, false, "(empty file)", 0, 0, 0, false);
        }

        int start = requestedStart == null ? 1 : Math.max(1, requestedStart);
        int end = requestedEnd == null ? total : Math.min(total, requestedEnd);
        if (start > total) {
            throw new IOException("Start line " + start + " exceeds file length (" + total + " lines).");
        }
        if (end < start) {
            throw new IOException("End line (" + end + ") must be >= start line (" + start + ").");
        }

        StringBuilder sb = new StringBuilder();
        int lastIncluded = start - 1;
        boolean truncated = false;

        for (int lineNum = start; lineNum <= end; lineNum++) {
            String formatted = lineNum + ": " + lines.get(lineNum - 1) + "\n";
            if (sb.length() + formatted.length() > maxChars) {
                if (sb.isEmpty()) {
                    // Include at least a clipped prefix of the first requested line.
                    sb.append(formatted, 0, Math.min(formatted.length(), maxChars));
                    lastIncluded = lineNum;
                }
                truncated = true;
                break;
            }
            sb.append(formatted);
            lastIncluded = lineNum;
        }

        if (end < total) {
            truncated = true;
        }

        return new FileSnapshot(
                displayPath,
                file,
                false,
                sb.toString().stripTrailing(),
                total,
                start,
                Math.max(start, lastIncluded),
                truncated);
    }

    private FileSnapshot inspectDirectory(String displayPath, Path dir, int maxChars) throws IOException {
        List<Path> entries = new ArrayList<>();
        collectEntries(dir, dir, 0, entries);
        entries.sort(Comparator.comparing(Path::toString));

        StringBuilder sb = new StringBuilder();
        boolean truncated = entries.size() >= MAX_DIR_ENTRIES;
        int included = 0;

        for (Path rel : entries) {
            Path full = dir.resolve(rel);
            String line = rel + (Files.isDirectory(full) ? "/" : "") + "\n";
            if (sb.length() + line.length() > maxChars) {
                truncated = true;
                break;
            }
            sb.append(line);
            included++;
        }

        String content = sb.isEmpty() ? "(empty directory)" : sb.toString().stripTrailing();
        if (truncated) {
            content += "\n... (directory listing capped at depth " + MAX_DIR_DEPTH
                    + " / " + MAX_DIR_ENTRIES + " entries; inspect subdirectories for more)";
        }
        return new FileSnapshot(displayPath, dir, true, content, entries.size(), 1, included, truncated);
    }

    private void collectEntries(Path root, Path current, int depth, List<Path> results) throws IOException {
        if (depth > MAX_DIR_DEPTH || results.size() >= MAX_DIR_ENTRIES) {
            return;
        }
        List<Path> children;
        try (Stream<Path> stream = Files.list(current)) {
            children = stream.sorted(Comparator.comparing(p -> p.getFileName().toString())).toList();
        }
        for (Path child : children) {
            if (results.size() >= MAX_DIR_ENTRIES) {
                return;
            }
            String name = child.getFileName().toString();
            if (Files.isDirectory(child)) {
                if (IGNORED_DIRS.contains(name)) {
                    continue;
                }
                results.add(root.relativize(child));
                collectEntries(root, child, depth + 1, results);
            } else {
                results.add(root.relativize(child));
            }
        }
    }

    private static boolean isLikelyBinary(Path file) throws IOException {
        byte[] sample = new byte[1024];
        try (InputStream in = Files.newInputStream(file)) {
            int read = in.read(sample);
            for (int i = 0; i < read; i++) {
                if (sample[i] == 0) {
                    return true;
                }
            }
        }
        return false;
    }

    private static String relativizeForDisplay(Path absolutePath) {
        Path cwd = Path.of("").toAbsolutePath().normalize();
        if (absolutePath.startsWith(cwd) && !absolutePath.equals(cwd)) {
            return cwd.relativize(absolutePath).toString();
        }
        return absolutePath.toString();
    }
}
