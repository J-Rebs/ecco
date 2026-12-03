package com.ecco.storage;

import com.ecco.model.ChatMessage;
import com.ecco.model.ChatMessage.Role;

import java.io.IOException;
import java.nio.charset.StandardCharsets;
import java.nio.file.Files;
import java.nio.file.Path;
import java.nio.file.StandardOpenOption;
import java.time.Instant;
import java.time.ZoneId;
import java.time.format.DateTimeFormatter;
import java.time.format.DateTimeParseException;
import java.util.ArrayList;
import java.util.Comparator;
import java.util.List;
import java.util.Objects;
import java.util.regex.Matcher;
import java.util.regex.Pattern;
import java.util.stream.Stream;

/**
 * Persists chat sessions as human-readable plain-text (.txt) files inside a
 * user-chosen local directory.
 */
public class PlainTextSessionStore {

    private static final String FILE_EXTENSION = ".txt";
    private static final String HEADER_PREFIX = "=== ";
    private static final Pattern ESCAPABLE_LINE_PATTERN = Pattern.compile("^\\\\*=== .*");
    private static final Pattern ESCAPED_LINE_PATTERN = Pattern.compile("^\\\\+=== .*");
    private static final Pattern MESSAGE_HEADER_PATTERN =
            Pattern.compile("^=== (USER|ASSISTANT|SYSTEM|NOTE) \\(([^)]+)\\) ===$");
    private static final DateTimeFormatter SESSION_ID_FORMATTER =
            DateTimeFormatter.ofPattern("yyyy-MM-dd_HH-mm-ss").withZone(ZoneId.systemDefault());

    private final Path storageDir;

    public PlainTextSessionStore(Path storageDir) throws IOException {
        this.storageDir = Objects.requireNonNull(storageDir, "storageDir must not be null")
                .toAbsolutePath()
                .normalize();
        Files.createDirectories(this.storageDir);
    }

    public Path storageDir() {
        return storageDir;
    }

    /**
     * Creates a new plain-text session file and writes its metadata header.
     */
    public Path createSession(String modelName) throws IOException {
        Instant now = Instant.now();
        String baseName = "session-" + SESSION_ID_FORMATTER.format(now);
        Path sessionFile = storageDir.resolve(baseName + FILE_EXTENSION);
        int suffix = 1;
        while (Files.exists(sessionFile)) {
            sessionFile = storageDir.resolve(baseName + "-" + suffix + FILE_EXTENSION);
            suffix++;
        }

        String header = """
                # Ecco Chat Session
                # Session: %s
                # Model: %s
                # Created: %s

                """.formatted(stripExtension(sessionFile.getFileName().toString()), modelName, now);

        Files.writeString(sessionFile, header, StandardCharsets.UTF_8,
                StandardOpenOption.CREATE_NEW, StandardOpenOption.WRITE);
        return sessionFile;
    }

    /**
     * Appends a single message to the given plain-text session file.
     */
    public void appendMessage(Path sessionFile, ChatMessage message) throws IOException {
        Objects.requireNonNull(sessionFile, "sessionFile must not be null");
        Objects.requireNonNull(message, "message must not be null");

        StringBuilder block = new StringBuilder();
        block.append(HEADER_PREFIX)
                .append(message.role().name())
                .append(" (")
                .append(message.timestamp())
                .append(") ===\n");
        block.append(escapeContent(message.content()));
        block.append("\n\n");

        Files.writeString(sessionFile, block.toString(), StandardCharsets.UTF_8,
                StandardOpenOption.CREATE, StandardOpenOption.APPEND);
    }

    /**
     * Appends a human-readable session note (e.g. model switch) to the session file.
     * Note blocks are preserved on disk for readability and skipped when reloading messages.
     */
    public void appendNote(Path sessionFile, String note) throws IOException {
        Objects.requireNonNull(sessionFile, "sessionFile must not be null");
        Objects.requireNonNull(note, "note must not be null");

        String block = HEADER_PREFIX + "NOTE (" + Instant.now() + ") ===\n"
                + escapeContent(note) + "\n\n";
        Files.writeString(sessionFile, block, StandardCharsets.UTF_8,
                StandardOpenOption.CREATE, StandardOpenOption.APPEND);
    }

    /**
     * Lists all plain-text session files in the storage folder, newest first.
     */
    public List<Path> listSessions() throws IOException {
        if (!Files.exists(storageDir)) {
            return List.of();
        }
        try (Stream<Path> files = Files.list(storageDir)) {
            return files
                    .filter(Files::isRegularFile)
                    .filter(p -> p.getFileName().toString().endsWith(FILE_EXTENSION))
                    .sorted(Comparator.comparing((Path p) -> p.getFileName().toString()).reversed())
                    .toList();
        }
    }

    /**
     * Resolves a user-supplied session name (with or without .txt) inside the storage folder.
     */
    public Path resolveSession(String sessionName) {
        String trimmed = sessionName.trim();
        if (trimmed.isEmpty() || trimmed.contains("/") || trimmed.contains("\\") || trimmed.contains("..")) {
            throw new IllegalArgumentException("Invalid session name: " + sessionName);
        }
        String fileName = trimmed.endsWith(FILE_EXTENSION) ? trimmed : trimmed + FILE_EXTENSION;
        Path resolved = storageDir.resolve(fileName).normalize();
        if (!resolved.startsWith(storageDir)) {
            throw new IllegalArgumentException("Session path escapes storage directory: " + sessionName);
        }
        return resolved;
    }

    /**
     * Parses all messages from a plain-text session file.
     */
    public List<ChatMessage> loadMessages(Path sessionFile) throws IOException {
        List<String> lines = Files.readAllLines(sessionFile, StandardCharsets.UTF_8);
        List<ChatMessage> messages = new ArrayList<>();

        Role currentRole = null;
        Instant currentTimestamp = null;
        List<String> currentBody = new ArrayList<>();

        for (String line : lines) {
            Matcher matcher = MESSAGE_HEADER_PATTERN.matcher(line);
            if (matcher.matches()) {
                if (currentRole != null) {
                    messages.add(buildMessage(currentRole, currentTimestamp, currentBody));
                    currentBody.clear();
                }
                String label = matcher.group(1);
                if ("NOTE".equals(label)) {
                    currentRole = null;
                    currentTimestamp = null;
                } else {
                    currentRole = Role.fromLabel(label);
                    currentTimestamp = parseTimestamp(matcher.group(2));
                }
            } else if (currentRole != null) {
                currentBody.add(unescapeLine(line));
            }
        }

        if (currentRole != null) {
            messages.add(buildMessage(currentRole, currentTimestamp, currentBody));
        }

        return messages;
    }

    public static String stripExtension(String fileName) {
        if (fileName.endsWith(FILE_EXTENSION)) {
            return fileName.substring(0, fileName.length() - FILE_EXTENSION.length());
        }
        return fileName;
    }

    private static ChatMessage buildMessage(Role role, Instant timestamp, List<String> lines) {
        // Trim the single trailing blank line added between message blocks.
        int end = lines.size();
        while (end > 0 && lines.get(end - 1).isEmpty()) {
            end--;
        }
        String content = String.join("\n", lines.subList(0, end));
        return new ChatMessage(role, content, timestamp);
    }

    private static Instant parseTimestamp(String raw) {
        try {
            return Instant.parse(raw);
        } catch (DateTimeParseException ignored) {
            return Instant.now();
        }
    }

    private static String escapeContent(String content) {
        String normalized = content.replace("\r\n", "\n");
        String[] lines = normalized.split("\n", -1);
        StringBuilder escaped = new StringBuilder(normalized.length());
        for (int i = 0; i < lines.length; i++) {
            if (i > 0) {
                escaped.append('\n');
            }
            String line = lines[i];
            if (ESCAPABLE_LINE_PATTERN.matcher(line).matches()) {
                escaped.append('\\').append(line);
            } else {
                escaped.append(line);
            }
        }
        return escaped.toString();
    }

    private static String unescapeLine(String line) {
        if (ESCAPED_LINE_PATTERN.matcher(line).matches()) {
            return line.substring(1);
        }
        return line;
    }
}
