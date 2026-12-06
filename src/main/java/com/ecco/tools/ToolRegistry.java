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
 * Registry of built-in and plugin tools exposed to the local model, with
 * per-tool enable/disable controls to manage the "3B schema tax" (keeping only
 * relevant tools active so JSON schemas don't bloat {@code num_ctx} or confuse
 * small local models).
 */
public final class ToolRegistry {

    public static final String ESCALATE_TO_THINKER_TOOL = "escalate_to_thinker";
    /** Small 3B models route tools most reliably with <= 7 active schemas at once. */
    public static final int RECOMMENDED_MAX_ACTIVE_TOOLS = 7;

    public record RegisteredTool(Tool tool, boolean enabled, String source) {
        public boolean isPlugin() {
            return source != null && !source.equals("built-in");
        }
    }

    private final Map<String, RegisteredTool> entries = new LinkedHashMap<>();

    public void register(Tool tool) {
        register(tool, true, "built-in");
    }

    public void register(Tool tool, boolean enabled, String source) {
        Objects.requireNonNull(tool, "tool must not be null");
        String src = (source == null || source.isBlank()) ? "built-in" : source;
        entries.put(tool.name(), new RegisteredTool(tool, enabled, src));
    }

    public void removePluginEntries() {
        entries.entrySet().removeIf(e -> e.getValue().isPlugin());
    }

    public boolean setEnabled(String name, boolean enabled) {
        if (name == null) {
            return false;
        }
        RegisteredTool existing = entries.get(name.trim());
        if (existing == null) {
            return false;
        }
        entries.put(existing.tool().name(), new RegisteredTool(existing.tool(), enabled, existing.source()));
        return true;
    }

    public Optional<Tool> find(String name) {
        if (name == null) {
            return Optional.empty();
        }
        RegisteredTool entry = entries.get(name.trim());
        return (entry != null && entry.enabled()) ? Optional.of(entry.tool()) : Optional.empty();
    }

    public List<Tool> registeredTools() {
        return entries.values().stream().map(RegisteredTool::tool).toList();
    }

    public List<RegisteredTool> registeredEntries() {
        return List.copyOf(entries.values());
    }

    public int activeToolCount() {
        int count = 0;
        for (RegisteredTool entry : entries.values()) {
            if (entry.enabled()) {
                count++;
            }
        }
        return count;
    }

    public List<ToolDefinition> definitions(boolean includeThinkRelay, String thinkModelName) {
        List<ToolDefinition> defs = new ArrayList<>();
        for (RegisteredTool entry : entries.values()) {
            if (entry.enabled()) {
                defs.add(entry.tool().definition());
            }
        }
        if (includeThinkRelay && thinkModelName != null && !thinkModelName.isBlank()) {
            defs.add(escalateToThinkerDefinition(thinkModelName));
        }
        return List.copyOf(defs);
    }

    public List<ToolDefinition> definitionsForRoute(
            ToolRouter.RouteDecision decision,
            String thinkModelName) {
        if (decision == null) {
            return List.of();
        }
        List<ToolDefinition> defs = new ArrayList<>();
        java.util.Set<ToolCategory> cats = decision.categories();
        java.util.Set<String> pluginNames = decision.matchedPluginNames();
        for (RegisteredTool entry : entries.values()) {
            if (!entry.enabled()) {
                continue;
            }
            if (entry.isPlugin()) {
                if (pluginNames.contains(entry.tool().name())) {
                    defs.add(entry.tool().definition());
                }
            } else if (cats.contains(entry.tool().category())) {
                defs.add(entry.tool().definition());
            }
        }
        if (decision.includeThinkRelay() && thinkModelName != null && !thinkModelName.isBlank()) {
            defs.add(escalateToThinkerDefinition(thinkModelName));
        }
        return List.copyOf(defs);
    }

    public List<ToolDefinition> definitionsForCategories(
            java.util.Set<ToolCategory> allowedCategories,
            boolean includeThinkRelay,
            String thinkModelName) {
        return definitionsForRoute(
                new ToolRouter.RouteDecision(
                        allowedCategories == null ? java.util.Set.of() : allowedCategories,
                        java.util.Set.of(),
                        includeThinkRelay),
                thinkModelName);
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
