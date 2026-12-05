package com.ecco.tools;

import com.ecco.CliConfig;
import com.ecco.context.FileInspector;
import com.ecco.context.FileInspector.FileSnapshot;
import com.ecco.model.ToolDefinition;
import com.google.gson.JsonArray;
import com.google.gson.JsonObject;

import java.io.IOException;
import java.nio.file.Path;
import java.util.Map;
import java.util.Objects;

/**
 * Permissioned local tool that reads a text file (or a line range) using
 * {@link FileInspector} with context-safe truncation.
 */
public final class ReadFileTool implements Tool {

    public static final String NAME = "read_file";
    private static final int MAX_TOOL_FILE_CHARS = 2000;

    private final FileInspector inspector;

    public ReadFileTool(FileInspector inspector) {
        this.inspector = Objects.requireNonNull(inspector, "inspector must not be null");
    }

    @Override
    public String name() {
        return NAME;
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
        Path target = CliConfig.expandPath(rawPath);
        Integer start = parseOptionalInt(arguments.get("start_line"));
        Integer end = parseOptionalInt(arguments.get("end_line"));
        FileSnapshot snap = inspector.inspect(target, start, end, MAX_TOOL_FILE_CHARS);
        return snap.toPromptBlock();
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
