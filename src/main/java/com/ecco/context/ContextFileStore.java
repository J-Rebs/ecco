package com.ecco.context;

import java.io.IOException;
import java.nio.charset.StandardCharsets;
import java.nio.file.Files;
import java.nio.file.Path;
import java.nio.file.StandardOpenOption;
import java.time.Instant;
import java.util.Comparator;
import java.util.List;
import java.util.Objects;
import java.util.stream.Stream;

/**
 * Plain-text Markdown context file store for Ecco ({@code <storageDir>/context/*.md}).
 *
 * <p>Context files let a local model with a small {@code num_ctx} window keep
 * distilled project notes, examined-file summaries, and durable facts across
 * turns and sessions—stored as simple human-editable {@code .md} files on disk.
 */
public class ContextFileStore {

    public static final String CONTEXT_SUBDIR = "context";
    public static final String DEFAULT_CONTEXT_NAME = "ecco-context";
    public static final int DEFAULT_MAX_LOAD_CHARS = 2400;
    private static final String FILE_EXTENSION = ".md";

    private final Path contextDir;

    public ContextFileStore(Path storageDir) throws IOException {
        Objects.requireNonNull(storageDir, "storageDir must not be null");
        this.contextDir = storageDir.toAbsolutePath().normalize().resolve(CONTEXT_SUBDIR);
        Files.createDirectories(this.contextDir);
    }

    public Path contextDir() {
        return contextDir;
    }

    /**
     * Ensures the default {@code ecco-context.md} file exists on disk so Ecco
     * always maintains an editable workspace context file.
     */
    public Path ensureDefaultContextFile() throws IOException {
        Path defaultFile = resolve(DEFAULT_CONTEXT_NAME);
        if (!Files.exists(defaultFile)) {
            String initial = """
                    # Ecco Context

                    Durable notes and summaries created by Ecco (safe to edit by hand).
                    """;
            Files.writeString(defaultFile, initial, StandardCharsets.UTF_8, StandardOpenOption.CREATE_NEW);
        }
        return defaultFile;
    }

    public Path save(String name, String markdownContent) throws IOException {
        Path file = resolve(name);
        String body = markdownContent == null ? "" : markdownContent.strip() + "\n";
        Files.writeString(
                file,
                body,
                StandardCharsets.UTF_8,
                StandardOpenOption.CREATE,
                StandardOpenOption.TRUNCATE_EXISTING);
        return file;
    }

    public Path appendNote(String name, String note) throws IOException {
        if (note == null || note.isBlank()) {
            throw new IllegalArgumentException("Note must not be blank");
        }
        Path file = resolve(name);
        if (!Files.exists(file)) {
            String title = "# " + stripExtension(file.getFileName().toString()) + "\n\n";
            Files.writeString(file, title, StandardCharsets.UTF_8, StandardOpenOption.CREATE_NEW);
        }
        String entry = "- [" + Instant.now() + "] " + note.trim() + "\n";
        Files.writeString(file, entry, StandardCharsets.UTF_8, StandardOpenOption.APPEND);
        return file;
    }

    public String load(String name, int maxChars) throws IOException {
        if (maxChars <= 0) {
            throw new IllegalArgumentException("maxChars must be positive");
        }
        Path file = resolve(name);
        if (!Files.exists(file)) {
            throw new IOException("Context file not found: " + file.getFileName());
        }
        String raw = Files.readString(file, StandardCharsets.UTF_8).strip();
        if (raw.length() <= maxChars) {
            return raw;
        }
        return raw.substring(0, maxChars) + "\n... (truncated to fit context budget)";
    }

    public List<Path> list() throws IOException {
        if (!Files.exists(contextDir)) {
            return List.of();
        }
        try (Stream<Path> stream = Files.list(contextDir)) {
            return stream
                    .filter(Files::isRegularFile)
                    .filter(p -> p.getFileName().toString().endsWith(FILE_EXTENSION))
                    .sorted(Comparator.comparing(p -> p.getFileName().toString()))
                    .toList();
        }
    }

    public Path resolve(String rawName) {
        if (rawName == null || rawName.isBlank()) {
            throw new IllegalArgumentException("Context name must not be empty.");
        }
        String cleaned = rawName.trim();
        if (cleaned.contains("/") || cleaned.contains("\\") || cleaned.contains("..")) {
            throw new IllegalArgumentException("Invalid context name: " + rawName);
        }
        String safe = cleaned.replaceAll("[^a-zA-Z0-9._-]", "-");
        String fileName = safe.endsWith(FILE_EXTENSION) ? safe : safe + FILE_EXTENSION;
        return contextDir.resolve(fileName).normalize();
    }

    public static String stripExtension(String fileName) {
        return fileName.endsWith(FILE_EXTENSION)
                ? fileName.substring(0, fileName.length() - FILE_EXTENSION.length())
                : fileName;
    }
}
