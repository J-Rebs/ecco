package com.ecco.tools;

import com.ecco.model.ToolDefinition;
import com.google.gson.JsonArray;
import com.google.gson.JsonObject;

import java.io.ByteArrayOutputStream;
import java.io.IOException;
import java.io.InputStream;
import java.nio.charset.StandardCharsets;
import java.nio.file.Path;
import java.time.Duration;
import java.util.Map;
import java.util.concurrent.TimeUnit;

/**
 * Permissioned local terminal command tool (e.g., {@code curl} to fetch web info,
 * {@code git status}, or {@code mvn test}).
 *
 * <p>Always requires explicit user approval ({@code [y/N]}), enforces a strict
 * execution timeout, and truncates captured output so noisy commands cannot
 * overflow a local model's {@code num_ctx} window.
 */
public final class RunCommandTool implements Tool {

    public static final String NAME = "run_command";
    public static final Duration DEFAULT_TIMEOUT = Duration.ofSeconds(15);
    public static final int DEFAULT_MAX_OUTPUT_CHARS = 1500;

    private final Path workingDir;
    private final Duration timeout;
    private final int maxOutputChars;

    public RunCommandTool() {
        this(Path.of("").toAbsolutePath().normalize(), DEFAULT_TIMEOUT, DEFAULT_MAX_OUTPUT_CHARS);
    }

    public RunCommandTool(Path workingDir, Duration timeout, int maxOutputChars) {
        this.workingDir = workingDir;
        this.timeout = timeout;
        this.maxOutputChars = maxOutputChars;
    }

    @Override
    public String name() {
        return NAME;
    }

    @Override
    public String description() {
        return "Run a local shell command (such as curl to fetch web info, git status, or tests). "
                + "Requires explicit user confirmation before executing.";
    }

    @Override
    public ToolDefinition definition() {
        JsonObject cmdProp = new JsonObject();
        cmdProp.addProperty("type", "string");
        cmdProp.addProperty("description", "The exact shell command to run (keep output concise).");

        JsonObject props = new JsonObject();
        props.add("command", cmdProp);

        JsonArray required = new JsonArray();
        required.add("command");

        JsonObject schema = new JsonObject();
        schema.addProperty("type", "object");
        schema.add("properties", props);
        schema.add("required", required);
        return new ToolDefinition(name(), description(), schema);
    }

    @Override
    public String describeAction(Map<String, String> arguments) {
        return "Run terminal command:\n  $ " + arguments.getOrDefault("command", "").trim();
    }

    @Override
    public String execute(Map<String, String> arguments) throws IOException {
        String command = arguments.getOrDefault("command", "").trim();
        if (command.isEmpty()) {
            return "[error] Missing required argument: command";
        }

        ProcessBuilder pb = new ProcessBuilder("/bin/sh", "-c", command);
        if (workingDir != null) {
            pb.directory(workingDir.toFile());
        }
        pb.redirectErrorStream(true);

        Process process = pb.start();
        ByteArrayOutputStream buffer = new ByteArrayOutputStream();
        Thread readerThread = new Thread(() -> {
            byte[] chunk = new byte[1024];
            try (InputStream in = process.getInputStream()) {
                int read;
                int limitBytes = maxOutputChars * 2;
                while ((read = in.read(chunk)) != -1) {
                    if (buffer.size() < limitBytes) {
                        int toWrite = Math.min(read, limitBytes - buffer.size());
                        buffer.write(chunk, 0, toWrite);
                    }
                }
            } catch (IOException ignored) {
                // Stream closed on process exit/destroy.
            }
        }, "ecco-tool-cmd-reader");
        readerThread.setDaemon(true);
        readerThread.start();

        boolean finished;
        try {
            finished = process.waitFor(timeout.toMillis(), TimeUnit.MILLISECONDS);
        } catch (InterruptedException e) {
            process.destroyForcibly();
            Thread.currentThread().interrupt();
            return "[interrupted] Command cancelled.";
        }

        if (!finished) {
            process.destroyForcibly();
            joinQuietly(readerThread);
            return "[timeout] Command exceeded " + timeout.toSeconds() + "s limit.\n"
                    + truncateOutput(buffer.toString(StandardCharsets.UTF_8));
        }

        joinQuietly(readerThread);
        int exitCode = process.exitValue();
        String output = truncateOutput(buffer.toString(StandardCharsets.UTF_8));
        if (output.isEmpty()) {
            return "(exit code " + exitCode + ", no output)";
        }
        return "(exit code " + exitCode + ")\n" + output;
    }

    private String truncateOutput(String raw) {
        String trimmed = raw.strip();
        if (trimmed.length() <= maxOutputChars) {
            return trimmed;
        }
        return trimmed.substring(0, maxOutputChars).stripTrailing()
                + "\n... (output truncated to " + maxOutputChars + " chars)";
    }

    private static void joinQuietly(Thread t) {
        try {
            t.join(500);
        } catch (InterruptedException e) {
            Thread.currentThread().interrupt();
        }
    }
}
