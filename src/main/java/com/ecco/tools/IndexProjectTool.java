package com.ecco.tools;

import com.ecco.CliConfig;
import com.ecco.context.ContextFileStore;
import com.ecco.context.ProjectIndexer;
import com.ecco.context.ProjectIndexer.ProjectIndexResult;
import com.ecco.model.ToolDefinition;
import com.google.gson.JsonArray;
import com.google.gson.JsonObject;

import java.io.IOException;
import java.nio.file.Path;
import java.util.Map;
import java.util.Objects;

/**
 * Permissioned local tool that builds a shallow, truthful structural index of a
 * project directory via {@link ProjectIndexer} and saves it to
 * {@code <storageDir>/context/project-index.md}.
 */
public final class IndexProjectTool implements Tool {

    public static final String NAME = "index_project";
    public static final String CONTEXT_FILE_NAME = "project-index";

    private final ProjectIndexer indexer;
    private final ContextFileStore contextStore;

    public IndexProjectTool(ProjectIndexer indexer, ContextFileStore contextStore) {
        this.indexer = Objects.requireNonNull(indexer, "indexer must not be null");
        this.contextStore = Objects.requireNonNull(contextStore, "contextStore must not be null");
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
        return "Build a shallow, factual index of a local project directory (detected build manifests, "
                + "file paths, and top-level class/function names) and save it to context/project-index.md. "
                + "Call this when asked to index, map, or understand a codebase.";
    }

    @Override
    public String scopeAndLimits() {
        return "Read-only shallow map (max depth " + ProjectIndexer.MAX_DEPTH + ", max "
                + ProjectIndexer.MAX_FILES + " files, skips binaries/symlinks/build dirs; extracts top symbol "
                + "name only—does NOT parse method bodies, full ASTs, or call graphs).";
    }

    @Override
    public ToolDefinition definition() {
        JsonObject pathProp = new JsonObject();
        pathProp.addProperty("type", "string");
        pathProp.addProperty("description", "Root project directory to index (defaults to '.').");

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
        String raw = arguments.getOrDefault("path", ".").trim();
        String target = raw.isEmpty() ? "." : raw;
        return "Scan shallow project index of `" + target + "` (saves to context/" + CONTEXT_FILE_NAME + ".md)";
    }

    @Override
    public String execute(Map<String, String> arguments) throws IOException {
        String raw = arguments.getOrDefault("path", ".").trim();
        Path target = CliConfig.expandPath(raw.isEmpty() ? "." : raw);
        ProjectIndexResult result = indexer.index(target);
        contextStore.save(CONTEXT_FILE_NAME, result.markdown());
        return result.markdown();
    }
}
