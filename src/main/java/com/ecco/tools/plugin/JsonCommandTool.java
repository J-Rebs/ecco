package com.ecco.tools.plugin;

import com.ecco.model.ToolDefinition;
import com.ecco.tools.RunCommandTool;
import com.ecco.tools.Tool;
import com.google.gson.JsonArray;
import com.google.gson.JsonObject;

import java.io.IOException;
import java.nio.file.Path;
import java.time.Duration;
import java.util.LinkedHashMap;
import java.util.LinkedHashSet;
import java.util.List;
import java.util.Locale;
import java.util.Map;
import java.util.Objects;
import java.util.Set;
import java.util.regex.Matcher;
import java.util.regex.Pattern;

/**
 * A local {@link Tool} backed by a declarative JSON manifest ({@code ./plugins/*.json}).
 *
 * <p>Safety invariants:
 * <ul>
 *   <li>Always requires explicit user {@code [y/N]} approval before running.</li>
 *   <li>Every {@code {{param}}} placeholder is POSIX single-quote escaped so
 *       model-supplied arguments cannot inject arbitrary shell commands.</li>
 *   <li>Executes via {@link RunCommandTool} with closed {@code stdin}, a bounded
 *       timeout (1–60s), bounded output (100–2,500 chars), and risky-command warnings.</li>
 * </ul>
 */
public final class JsonCommandTool implements Tool {

    private static final Pattern PLACEHOLDER = Pattern.compile("\\{\\{\\s*([a-zA-Z0-9_]+)\\s*\\}\\}");
    private static final Pattern VALID_TOOL_NAME = Pattern.compile("^[a-z][a-z0-9_]{1,48}$");

    private final String name;
    private final String description;
    private final String scopeAndLimits;
    private final String commandTemplate;
    private final Map<String, String> parameterDescriptions;
    private final List<String> requiredParameters;
    private final Map<String, String> defaultValues;
    private final Set<String> triggerKeywords;
    private final boolean enabledByDefault;
    private final RunCommandTool runner;

    public JsonCommandTool(
            String name,
            String description,
            String scopeAndLimits,
            String commandTemplate,
            Map<String, String> parameterDescriptions,
            List<String> requiredParameters,
            Map<String, String> defaultValues,
            boolean enabledByDefault,
            Path workingDir,
            int timeoutSeconds,
            int maxOutputChars) {
        this(name, description, scopeAndLimits, commandTemplate, parameterDescriptions,
                requiredParameters, defaultValues, Set.of(), enabledByDefault,
                workingDir, timeoutSeconds, maxOutputChars);
    }

    public JsonCommandTool(
            String name,
            String description,
            String scopeAndLimits,
            String commandTemplate,
            Map<String, String> parameterDescriptions,
            List<String> requiredParameters,
            Map<String, String> defaultValues,
            Set<String> explicitKeywords,
            boolean enabledByDefault,
            Path workingDir,
            int timeoutSeconds,
            int maxOutputChars) {
        Objects.requireNonNull(name, "name must not be null");
        if (!VALID_TOOL_NAME.matcher(name).matches()) {
            throw new IllegalArgumentException(
                    "Invalid plugin tool name '" + name + "' (use lowercase letters, digits, underscores)");
        }
        if (description == null || description.isBlank()) {
            throw new IllegalArgumentException("Plugin '" + name + "' description must not be blank");
        }
        if (commandTemplate == null || commandTemplate.isBlank()) {
            throw new IllegalArgumentException("Plugin '" + name + "' commandTemplate must not be blank");
        }
        int clampedTimeout = Math.max(1, Math.min(60, timeoutSeconds));
        int clampedChars = Math.max(100, Math.min(2500, maxOutputChars));

        this.name = name;
        this.description = description.trim();
        String baseScope = (scopeAndLimits == null || scopeAndLimits.isBlank())
                ? "Custom command plugin"
                : scopeAndLimits.trim();
        this.scopeAndLimits = baseScope + " (requires [y/N] approval, "
                + clampedTimeout + "s timeout, " + clampedChars + "-char cap).";
        this.commandTemplate = commandTemplate.trim();
        this.parameterDescriptions = parameterDescriptions == null
                ? Map.of()
                : Map.copyOf(new LinkedHashMap<>(parameterDescriptions));
        this.requiredParameters = requiredParameters == null ? List.of() : List.copyOf(requiredParameters);
        this.defaultValues = defaultValues == null ? Map.of() : Map.copyOf(defaultValues);
        this.triggerKeywords = deriveKeywords(name, explicitKeywords);
        this.enabledByDefault = enabledByDefault;
        this.runner = new RunCommandTool(workingDir, Duration.ofSeconds(clampedTimeout), clampedChars);
    }

    @Override
    public Set<String> triggerKeywords() {
        return triggerKeywords;
    }

    private static Set<String> deriveKeywords(String toolName, Set<String> explicit) {
        Set<String> set = new LinkedHashSet<>();
        if (explicit != null) {
            for (String kw : explicit) {
                if (kw != null && !kw.isBlank()) {
                    set.add(kw.trim().toLowerCase(Locale.ROOT));
                }
            }
        }
        for (String part : toolName.toLowerCase(Locale.ROOT).split("_")) {
            if (part.length() >= 3) {
                set.add(part);
            }
        }
        return Set.copyOf(set);
    }

    public boolean enabledByDefault() {
        return enabledByDefault;
    }

    @Override
    public String name() {
        return name;
    }

    @Override
    public String description() {
        return description;
    }

    @Override
    public String scopeAndLimits() {
        return scopeAndLimits;
    }

    @Override
    public boolean requiresApproval() {
        // Safety invariant: external JSON plugins ALWAYS require human [y/N] confirmation.
        return true;
    }

    @Override
    public ToolDefinition definition() {
        JsonObject props = new JsonObject();
        for (Map.Entry<String, String> entry : parameterDescriptions.entrySet()) {
            JsonObject p = new JsonObject();
            p.addProperty("type", "string");
            p.addProperty("description", entry.getValue());
            props.add(entry.getKey(), p);
        }
        JsonArray req = new JsonArray();
        for (String r : requiredParameters) {
            req.add(r);
        }
        JsonObject schema = new JsonObject();
        schema.addProperty("type", "object");
        schema.add("properties", props);
        schema.add("required", req);
        return new ToolDefinition(name, description, schema);
    }

    @Override
    public String safetyWarning(Map<String, String> arguments) {
        String rendered = renderCommandSafe(arguments);
        return runner.safetyWarning(Map.of("command", rendered));
    }

    @Override
    public String describeAction(Map<String, String> arguments) {
        return "Run plugin `" + name + "`:\n  $ " + renderCommandSafe(arguments);
    }

    @Override
    public String execute(Map<String, String> arguments) throws IOException {
        for (String req : requiredParameters) {
            String val = resolveParam(req, arguments);
            if (val.isEmpty()) {
                return "[error] Missing required parameter '" + req + "' for plugin '" + name + "'";
            }
        }
        String rendered = renderCommandSafe(arguments);
        return runner.execute(Map.of("command", rendered));
    }

    String renderCommandSafe(Map<String, String> arguments) {
        Matcher m = PLACEHOLDER.matcher(commandTemplate);
        StringBuilder sb = new StringBuilder();
        while (m.find()) {
            String key = m.group(1);
            String rawValue = resolveParam(key, arguments);
            String escaped = shellSingleQuote(rawValue);
            m.appendReplacement(sb, Matcher.quoteReplacement(escaped));
        }
        m.appendTail(sb);
        return sb.toString();
    }

    private String resolveParam(String key, Map<String, String> arguments) {
        if (arguments != null && arguments.containsKey(key)) {
            String val = arguments.get(key);
            if (val != null && !val.isBlank()) {
                return val.trim();
            }
        }
        return defaultValues.getOrDefault(key, "");
    }

    static String shellSingleQuote(String value) {
        if (value == null || value.isEmpty()) {
            return "''";
        }
        // Safe unquoted fast-path for simple alphanumeric/path/number tokens.
        if (value.matches("^[a-zA-Z0-9._:/=-]+$")) {
            return value;
        }
        return "'" + value.replace("'", "'\\''") + "'";
    }
}
