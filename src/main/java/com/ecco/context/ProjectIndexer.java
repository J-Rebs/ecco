package com.ecco.context;

import java.io.BufferedReader;
import java.io.IOException;
import java.io.InputStream;
import java.nio.charset.StandardCharsets;
import java.nio.file.Files;
import java.nio.file.Path;
import java.util.ArrayList;
import java.util.Comparator;
import java.util.List;
import java.util.Set;
import java.util.regex.Matcher;
import java.util.regex.Pattern;
import java.util.stream.Stream;

/**
 * Grug-simple, read-only shallow project indexer.
 *
 * <p>Scans a directory up to bounded depth/file counts, detects common build
 * manifests, lists real files, and extracts at most one top-level heading or
 * type/function declaration per file.
 *
 * <p><b>Explicit Limitations (stated in output so neither the user nor the LLM
 * over-assumes what was indexed):</b>
 * <ul>
 *   <li>Shallow structural map only (max depth {@value #MAX_DEPTH}, max
 *       {@value #MAX_FILES} files, inspects at most first {@value #MAX_SCAN_LINES}
 *       lines / {@value #MAX_SCAN_BYTES} bytes per file).</li>
 *   <li>Does NOT read method bodies, full ASTs, cross-file call graphs, or git history.</li>
 *   <li>Skips binary files, symlinks, and build/cache folders ({@code .git},
 *       {@code target}, {@code node_modules}, {@code ecco-chats}, etc.).</li>
 * </ul>
 */
public final class ProjectIndexer {

    public static final int MAX_DEPTH = 7;
    public static final int MAX_FILES = 120;
    public static final int MAX_SCAN_LINES = 60;
    public static final long MAX_SCAN_BYTES = 64L * 1024L;
    public static final int DEFAULT_MAX_OUTPUT_CHARS = 2800;

    private static final Set<String> IGNORED_DIRS = Set.of(
            ".git", "target", "build", "dist", "out", "node_modules", ".idea",
            ".vscode", ".gradle", ".venv", "venv", "__pycache__", "ecco-chats");

    private static final Set<String> KNOWN_MANIFESTS = Set.of(
            "pom.xml", "build.gradle", "build.gradle.kts", "package.json",
            "pyproject.toml", "requirements.txt", "Cargo.toml", "go.mod", "Makefile");

    private static final Pattern DECLARATION_PATTERN = Pattern.compile(
            "^\\s*(?:public\\s+|protected\\s+|private\\s+|abstract\\s+|final\\s+|sealed\\s+)*"
                    + "(class|interface|record|enum|def|fn|func|struct|trait)\\s+([A-Za-z_][A-Za-z0-9_]*)");

    public record ProjectIndexResult(
            Path rootDir,
            int includedFiles,
            boolean capped,
            List<String> detectedManifests,
            String markdown) {
    }

    public ProjectIndexResult index(Path directory) throws IOException {
        return index(directory, DEFAULT_MAX_OUTPUT_CHARS);
    }

    public ProjectIndexResult index(Path directory, int maxOutputChars) throws IOException {
        if (maxOutputChars <= 0) {
            throw new IllegalArgumentException("maxOutputChars must be positive");
        }
        Path root = directory.toAbsolutePath().normalize();
        if (!Files.exists(root) || !Files.isDirectory(root)) {
            throw new IOException("Not a valid directory: " + directory);
        }

        List<Path> files = new ArrayList<>();
        boolean[] hitFileCap = {false};
        collectRegularFiles(root, root, 0, files, hitFileCap);
        files.sort(Comparator.comparing(Path::toString));

        List<String> manifests = new ArrayList<>();
        for (Path rel : files) {
            if (rel.getNameCount() == 1 && KNOWN_MANIFESTS.contains(rel.getFileName().toString())) {
                manifests.add(rel.getFileName().toString());
            }
        }

        StringBuilder sb = new StringBuilder();
        sb.append("# Shallow Project Index: ").append(root.getFileName() != null ? root.getFileName() : root).append("\n\n");
        sb.append("> **Scope & Limits:** Read-only shallow file & top-symbol map (")
                .append(files.size()).append(hitFileCap[0] ? "+" : "")
                .append(" files scanned, max depth ").append(MAX_DEPTH)
                .append(", max ").append(MAX_FILES).append(" files). ")
                .append("Method bodies and internal logic were **not** read—use `read_file` on specific files for details.\n\n");

        if (!manifests.isEmpty()) {
            sb.append("## Detected Build / Manifest Files\n");
            for (String m : manifests) {
                String hint = summarizeManifest(root.resolve(m));
                sb.append("- `").append(m).append("`").append(hint.isEmpty() ? "" : " — " + hint).append("\n");
            }
            sb.append("\n");
        }

        sb.append("## Files & Top-Level Symbols\n");
        boolean outputTruncated = hitFileCap[0];
        int listed = 0;

        Path cwd = Path.of("").toAbsolutePath().normalize();
        Path displayBase = (root.startsWith(cwd) && !root.equals(cwd)) ? cwd : root;

        for (Path rel : files) {
            Path full = root.resolve(rel);
            Path displayPath = displayBase.relativize(full);
            String summary = summarizeSingleFile(full);
            String line = "- `" + displayPath + "`" + (summary.isEmpty() ? "" : " — " + summary) + "\n";
            if (sb.length() + line.length() > maxOutputChars - 120) {
                outputTruncated = true;
                break;
            }
            sb.append(line);
            listed++;
        }

        if (outputTruncated) {
            sb.append("- ... *(index output capped at ").append(listed).append(" entries to fit context budget; ")
                    .append("use `list_files` or `read_file` on specific subdirectories)*\n");
        }

        return new ProjectIndexResult(root, listed, outputTruncated, List.copyOf(manifests), sb.toString());
    }

    private void collectRegularFiles(
            Path root,
            Path current,
            int depth,
            List<Path> results,
            boolean[] hitCap) throws IOException {
        if (depth > MAX_DEPTH) {
            hitCap[0] = true;
            return;
        }
        if (results.size() >= MAX_FILES) {
            hitCap[0] = true;
            return;
        }
        List<Path> children;
        try (Stream<Path> stream = Files.list(current)) {
            children = stream.sorted(Comparator.comparing(p -> p.getFileName().toString())).toList();
        }
        for (Path child : children) {
            if (results.size() >= MAX_FILES) {
                hitCap[0] = true;
                return;
            }
            if (Files.isSymbolicLink(child)) {
                continue; // Safety: never follow symlinks outside workspace.
            }
            String name = child.getFileName().toString();
            if (Files.isDirectory(child)) {
                if (IGNORED_DIRS.contains(name) || name.startsWith(".")) {
                    if (!".gitignore".equals(name)) {
                        continue;
                    }
                }
                collectRegularFiles(root, child, depth + 1, results, hitCap);
            } else if (Files.isRegularFile(child)) {
                if (".DS_Store".equals(name)) {
                    continue;
                }
                results.add(root.relativize(child));
            }
        }
    }

    private static String summarizeManifest(Path manifest) {
        String name = manifest.getFileName().toString();
        try {
            if ("pom.xml".equals(name) && Files.size(manifest) <= MAX_SCAN_BYTES) {
                String xml = Files.readString(manifest, StandardCharsets.UTF_8);
                String artifact = extractXmlTag(xml, "artifactId");
                String javaRel = extractXmlTag(xml, "maven.compiler.release");
                List<String> bits = new ArrayList<>();
                bits.add("Maven Java project");
                if (!artifact.isEmpty()) {
                    bits.add("artifact `" + artifact + "`");
                }
                if (!javaRel.isEmpty()) {
                    bits.add("Java " + javaRel);
                }
                return String.join(", ", bits);
            }
            if ("package.json".equals(name)) {
                return "Node/JavaScript package manifest";
            }
            if ("pyproject.toml".equals(name) || "requirements.txt".equals(name)) {
                return "Python project manifest";
            }
            if ("Cargo.toml".equals(name)) {
                return "Rust Cargo manifest";
            }
            if ("go.mod".equals(name)) {
                return "Go module manifest";
            }
        } catch (IOException ignored) {
            // Best-effort hint only.
        }
        return "";
    }

    private static String extractXmlTag(String xml, String tag) {
        Matcher m = Pattern.compile("<" + Pattern.quote(tag) + ">([^<]+)</" + Pattern.quote(tag) + ">").matcher(xml);
        return m.find() ? m.group(1).trim() : "";
    }

    private static String summarizeSingleFile(Path file) {
        try {
            long size = Files.size(file);
            if (size == 0) {
                return "(empty)";
            }
            if (isBinary(file)) {
                return "(binary, " + size + " B)";
            }
            String fileName = file.getFileName().toString().toLowerCase();
            try (BufferedReader reader = Files.newBufferedReader(file, StandardCharsets.UTF_8)) {
                String line;
                int lineCount = 0;
                while (lineCount < MAX_SCAN_LINES && (line = reader.readLine()) != null) {
                    lineCount++;
                    String trimmed = line.trim();
                    if (trimmed.isEmpty()) {
                        continue;
                    }
                    if (fileName.endsWith(".md") && trimmed.startsWith("#")) {
                        return clip(trimmed.replaceFirst("^#+\\s*", ""), 70);
                    }
                    Matcher decl = DECLARATION_PATTERN.matcher(trimmed);
                    if (decl.find()) {
                        return decl.group(1) + " `" + decl.group(2) + "`";
                    }
                }
            }
        } catch (IOException ignored) {
            // Unreadable or non-UTF8 text; omit hint.
        }
        return "";
    }

    private static boolean isBinary(Path file) throws IOException {
        byte[] sample = new byte[512];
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

    private static String clip(String s, int max) {
        return s.length() <= max ? s : s.substring(0, max - 3).stripTrailing() + "...";
    }
}
