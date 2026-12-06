package com.ecco.piazza;

import java.io.IOException;
import java.nio.charset.StandardCharsets;
import java.nio.file.Files;
import java.nio.file.Path;
import java.nio.file.StandardOpenOption;
import java.time.Instant;
import java.time.temporal.ChronoUnit;
import java.util.Comparator;
import java.util.List;
import java.util.Locale;
import java.util.Objects;
import java.util.Optional;
import java.util.regex.Pattern;
import java.util.stream.Stream;

/**
 * The <b>Piazza</b> ({@code ./piazza/}): Ecco's plain-text town square where
 * humans, scripts, reusable prompt patterns, tool plugins, and models work together
 * using standard Linux/Unix files and pipes.
 *
 * <p>Directory layout:
 * <ul>
 *   <li>{@code patterns/*.md} — Reusable plain-Markdown prompt lenses (inspired by
 *       Daniel Miessler's open-source <a href="https://github.com/danielmiessler/fabric">Fabric</a>
 *       patterns), usable via Unix pipes ({@code cat file | ./ecco -p summarize}) or
 *       in chat ({@code /pattern summarize ...}).</li>
 *   <li>{@code spaces/<name>/board.txt} — Shared plain-text project worktables with
 *       simple {@code # Key: Value} headers and timestamped entries that humans,
 *       shell scripts, and Ecco can read and append to concurrently.</li>
 *   <li>{@code plugins/*.json} — Optional Piazza tool stalls scanned alongside {@code ./plugins/}.</li>
 * </ul>
 */
public final class Piazza {

    public static final String BOARD_FILE = "board.txt";
    private static final Pattern SAFE_NAME = Pattern.compile("^[a-zA-Z0-9][a-zA-Z0-9._-]{0,60}$");

    private final Path rootDir;

    public Piazza(Path rootDir) {
        this.rootDir = Objects.requireNonNull(rootDir, "rootDir must not be null").toAbsolutePath().normalize();
    }

    public Path rootDir() {
        return rootDir;
    }

    public Path patternsDir() {
        return rootDir.resolve("patterns");
    }

    public Path spacesDir() {
        return rootDir.resolve("spaces");
    }

    public Path pluginsDir() {
        return rootDir.resolve("plugins");
    }

    /** Lists available pattern names (without {@code .md} suffix) sorted alphabetically. */
    public List<String> listPatterns() throws IOException {
        Path dir = patternsDir();
        if (!Files.isDirectory(dir)) {
            return List.of();
        }
        try (Stream<Path> s = Files.list(dir)) {
            return s.filter(Files::isRegularFile)
                    .map(p -> p.getFileName().toString())
                    .filter(n -> n.endsWith(".md") && !n.equalsIgnoreCase("README.md"))
                    .map(n -> n.substring(0, n.length() - 3))
                    .sorted(String.CASE_INSENSITIVE_ORDER)
                    .toList();
        }
    }

    /** Loads a named pattern's Markdown instructions from {@code patterns/<name>.md}. */
    public Optional<String> loadPattern(String rawName) throws IOException {
        String name = normalizePatternStem(rawName);
        if (name.isEmpty()) {
            return Optional.empty();
        }
        Path candidate = patternsDir().resolve(name + ".md").normalize();
        if (!candidate.startsWith(patternsDir()) || !Files.isRegularFile(candidate)) {
            // Also try hyphen <-> underscore alias (e.g. review_code vs review-code)
            String alt = name.contains("_") ? name.replace('_', '-') : name.replace('-', '_');
            candidate = patternsDir().resolve(alt + ".md").normalize();
            if (!candidate.startsWith(patternsDir()) || !Files.isRegularFile(candidate)) {
                return Optional.empty();
            }
        }
        return Optional.of(Files.readString(candidate, StandardCharsets.UTF_8).strip());
    }

    /** Lists shared space folder names under {@code spaces/}. */
    public List<String> listSpaces() throws IOException {
        Path dir = spacesDir();
        if (!Files.isDirectory(dir)) {
            return List.of();
        }
        try (Stream<Path> s = Files.list(dir)) {
            return s.filter(Files::isDirectory)
                    .map(p -> p.getFileName().toString())
                    .filter(n -> !n.startsWith("."))
                    .sorted(Comparator.naturalOrder())
                    .toList();
        }
    }

    /** Ensures {@code spaces/<spaceName>/board.txt} exists with a Linux-friendly plain-text header. */
    public Path ensureSpace(String rawSpaceName) throws IOException {
        String space = validateName(rawSpaceName, "space");
        Path spaceFolder = spacesDir().resolve(space).normalize();
        if (!spaceFolder.startsWith(spacesDir())) {
            throw new IllegalArgumentException("Invalid space name: " + rawSpaceName);
        }
        Files.createDirectories(spaceFolder);
        Path board = spaceFolder.resolve(BOARD_FILE);
        if (!Files.exists(board)) {
            String header = "# Ecco Piazza Shared Space\n"
                    + "# Space: " + space + "\n"
                    + "# Created: " + Instant.now().truncatedTo(ChronoUnit.SECONDS) + "\n"
                    + "# Format: Plain UTF-8 text — readable & appendable by humans, scripts, and Ecco.\n";
            Files.writeString(board, header, StandardCharsets.UTF_8, StandardOpenOption.CREATE_NEW);
        }
        return board;
    }

    /** Appends a timestamped plain-text note to {@code spaces/<spaceName>/board.txt}. */
    public Path postToSpace(String rawSpaceName, String author, String content) throws IOException {
        if (content == null || content.isBlank()) {
            throw new IllegalArgumentException("Cannot post empty content to Piazza space.");
        }
        Path board = ensureSpace(rawSpaceName);
        String who = (author == null || author.isBlank()) ? "user" : author.trim();
        String ts = Instant.now().truncatedTo(ChronoUnit.SECONDS).toString();
        String entry = "\n=== " + who + " (" + ts + ") ===\n" + content.strip() + "\n";
        Files.writeString(board, entry, StandardCharsets.UTF_8, StandardOpenOption.APPEND);
        return board;
    }

    /** Reads the tail of {@code spaces/<spaceName>/board.txt} bounded to {@code maxChars}. */
    public String readSpaceBoard(String rawSpaceName, int maxChars) throws IOException {
        Path board = ensureSpace(rawSpaceName);
        String full = Files.readString(board, StandardCharsets.UTF_8).strip();
        if (full.length() <= maxChars) {
            return full;
        }
        int start = full.length() - maxChars;
        int nextNewline = full.indexOf('\n', start);
        String tail = nextNewline >= 0 ? full.substring(nextNewline + 1) : full.substring(start);
        return "# Ecco Piazza Shared Space (" + rawSpaceName.trim() + " — recent excerpt)\n...\n" + tail;
    }

    private static String normalizePatternStem(String raw) {
        if (raw == null || raw.isBlank()) {
            return "";
        }
        String trimmed = raw.trim();
        if (trimmed.toLowerCase(Locale.ROOT).endsWith(".md")) {
            trimmed = trimmed.substring(0, trimmed.length() - 3);
        }
        return SAFE_NAME.matcher(trimmed).matches() ? trimmed : "";
    }

    private static String validateName(String raw, String kind) {
        if (raw == null || raw.isBlank()) {
            throw new IllegalArgumentException("Missing " + kind + " name.");
        }
        String trimmed = raw.trim();
        if (!SAFE_NAME.matcher(trimmed).matches()) {
            throw new IllegalArgumentException(
                    "Invalid " + kind + " name '" + trimmed + "' (use letters, digits, hyphens, underscores).");
        }
        return trimmed;
    }
}
