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
 * Permissioned local tool that lists files in a local directory tree
 * (skipping build artifacts and {@code .git}).
 */
public final class ListFilesTool implements Tool {

    public static final String NAME = "list_files";
    private static final int MAX_DIR_CHARS = 1600;

    private final FileInspector inspector;

    public ListFilesTool(FileInspector inspector) {
        this.inspector = Objects.requireNonNull(inspector, "inspector must not be null");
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
        return "List files inside a local directory up to depth 7 (skips .git, target, node_modules, ecco-chats).";
    }

    @Override
    public String scopeAndLimits() {
        return "Read-only file path tree (max depth 7, max 120 entries, " + MAX_DIR_CHARS
                + "-char cap; filenames only—does not read file contents).";
    }

    @Override
    public ToolDefinition definition() {
        JsonObject pathProp = new JsonObject();
        pathProp.addProperty("type", "string");
        pathProp.addProperty("description", "Directory path to list (defaults to current directory '.').");

        JsonObject props = new JsonObject();
        props.add("path", pathProp);

        JsonObject schema = new JsonObject();
        schema.addProperty("type", "object");
        schema.add("properties", props);
        schema.add("required", new JsonArray());
        return new ToolDefinition(name(), description(), schema);
    }

    @Override
    public String describeAction(Map<String, String> arguments) {
        String path = arguments.getOrDefault("path", ".").trim();
        return "List files in `" + (path.isEmpty() ? "." : path) + "`";
    }

    @Override
    public String execute(Map<String, String> arguments) throws IOException {
        String rawPath = arguments.getOrDefault("path", ".").trim();
        Path target = CliConfig.expandPath(rawPath.isEmpty() ? "." : rawPath);
        FileSnapshot snap = inspector.inspect(target, null, null, MAX_DIR_CHARS);
        return snap.toPromptBlock();
    }
}
