package com.ecco.tools;

import com.ecco.model.ToolDefinition;
import com.google.gson.JsonArray;
import com.google.gson.JsonObject;

import java.util.ArrayList;
import java.util.LinkedHashMap;
import java.util.List;
import java.util.Map;
import java.util.Objects;
import java.util.Optional;

/**
 * Registry of local tools exposed to the model, plus the built-in schema for
 * the automatic local deep-think relay ({@value #ESCALATE_TO_THINKER_TOOL}).
 */
public final class ToolRegistry {

    public static final String ESCALATE_TO_THINKER_TOOL = "escalate_to_thinker";

    private final Map<String, Tool> tools = new LinkedHashMap<>();

    public void register(Tool tool) {
        Objects.requireNonNull(tool, "tool must not be null");
        tools.put(tool.name(), tool);
    }

    public Optional<Tool> find(String name) {
        if (name == null) {
            return Optional.empty();
        }
        return Optional.ofNullable(tools.get(name.trim()));
    }

    public List<Tool> registeredTools() {
        return List.copyOf(tools.values());
    }

    public List<ToolDefinition> definitions(boolean includeThinkRelay, String thinkModelName) {
        List<ToolDefinition> defs = new ArrayList<>();
        for (Tool tool : tools.values()) {
            defs.add(tool.definition());
        }
        if (includeThinkRelay && thinkModelName != null && !thinkModelName.isBlank()) {
            defs.add(escalateToThinkerDefinition(thinkModelName));
        }
        return List.copyOf(defs);
    }

    public static ToolDefinition escalateToThinkerDefinition(String thinkModelName) {
        JsonObject briefProp = new JsonObject();
        briefProp.addProperty("type", "string");
        briefProp.addProperty("description",
                "Self-contained, concise brief of the user's hard problem (include key constraints or file snippets).");

        JsonObject reasonProp = new JsonObject();
        reasonProp.addProperty("type", "string");
        reasonProp.addProperty("description",
                "Short 1-line reason why deeper local reasoning is helpful.");

        JsonObject props = new JsonObject();
        props.add("problem_brief", briefProp);
        props.add("reason", reasonProp);

        JsonArray required = new JsonArray();
        required.add("problem_brief");

        JsonObject schema = new JsonObject();
        schema.addProperty("type", "object");
        schema.add("properties", props);
        schema.add("required", required);

        return new ToolDefinition(
                ESCALATE_TO_THINKER_TOOL,
                "Hand off a complex math, algorithm, debugging, or deep reasoning problem to the larger local "
                        + "thinking model (" + thinkModelName + "). NEVER call this to guess project structure or "
                        + "unseen files—always call index_project, list_files, or read_file FIRST to gather real "
                        + "workspace facts, and include those facts in problem_brief.",
                schema);
    }
}
