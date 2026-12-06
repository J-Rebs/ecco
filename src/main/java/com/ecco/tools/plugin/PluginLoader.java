package com.ecco.tools.plugin;

import com.ecco.tools.Tool;
import com.ecco.tools.ToolRegistry;
import com.ecco.tools.forge.JavaSourceToolCompiler;
import com.ecco.tools.forge.JavaSourceToolCompiler.CompileResult;
import com.ecco.tools.plugin.ToolPlugin.ToolPluginContext;
import com.google.gson.JsonElement;
import com.google.gson.JsonObject;
import com.google.gson.JsonParser;

import java.io.IOException;
import java.nio.charset.StandardCharsets;
import java.nio.file.Files;
import java.nio.file.Path;
import java.util.ArrayList;
import java.util.Comparator;
import java.util.LinkedHashMap;
import java.util.LinkedHashSet;
import java.util.List;
import java.util.Map;
import java.util.ServiceLoader;
import java.util.Set;
import java.util.stream.Stream;

/**
 * Discovers and loads Ecco tool plugins from two sources:
 * <ol>
 *   <li>Drop-in JSON command manifests in {@code ./plugins/*.json} (zero-compile,
 *       easy to author by hand or with a larger coding model).</li>
 *   <li>Classpath {@link ToolPlugin} implementations via JDK {@link ServiceLoader}.</li>
 * </ol>
 */
public final class PluginLoader {

    public record LoadReport(int loadedCount, List<String> warnings) {
    }

    public LoadReport loadAll(
            Path pluginsDir,
            ToolPluginContext context,
            ToolRegistry registry) {
        return loadAll(pluginsDir == null ? List.of() : List.of(pluginsDir), context, registry);
    }

    public LoadReport loadAll(
            List<Path> pluginDirs,
            ToolPluginContext context,
            ToolRegistry registry) {
        int count = 0;
        List<String> warnings = new ArrayList<>();

        // 1. Classpath ServiceLoader SPI plugins
        for (ToolPlugin spiPlugin : ServiceLoader.load(ToolPlugin.class)) {
            try {
                for (Tool tool : spiPlugin.createTools(context)) {
                    registry.register(tool, true, "spi:" + spiPlugin.pluginId());
                    count++;
                }
            } catch (RuntimeException e) {
                warnings.add("SPI plugin '" + spiPlugin.pluginId() + "' failed: " + e.getMessage());
            }
        }

        // 2. Drop-in JSON command plugins (./plugins/*.json and ./piazza/plugins/*.json)
        Set<Path> seenDirs = new LinkedHashSet<>();
        if (pluginDirs != null) {
            for (Path rawDir : pluginDirs) {
                if (rawDir == null) {
                    continue;
                }
                Path dir = rawDir.toAbsolutePath().normalize();
                if (!seenDirs.add(dir) || !Files.isDirectory(dir)) {
                    continue;
                }
                // Scan both top-level ./plugins/* and bundle subfolders ./plugins/<bundle>/* (.json & .java)
                List<Path> pluginFiles;
                try (Stream<Path> stream = Files.walk(dir, 2)) {
                    pluginFiles = stream
                            .filter(Files::isRegularFile)
                            .filter(p -> {
                                String n = p.getFileName().toString();
                                return n.endsWith(".json") || n.endsWith(".java");
                            })
                            .sorted(Comparator.comparing(Path::toString))
                            .toList();
                } catch (IOException e) {
                    warnings.add("Could not list plugins dir '" + dir + "': " + e.getMessage());
                    continue;
                }

                JavaSourceToolCompiler javaCompiler = null;
                for (Path file : pluginFiles) {
                    String fileName = file.getFileName().toString();
                    String relLabel = dir.relativize(file).toString().replace('\\', '/');
                    try {
                        if (fileName.endsWith(".json")) {
                            JsonCommandTool tool = parseJsonPlugin(file, context.workspaceDir());
                            registry.register(
                                    tool,
                                    tool.enabledByDefault(),
                                    "plugin:" + relLabel);
                            count++;
                        } else if (fileName.endsWith(".java")) {
                            if (javaCompiler == null) {
                                javaCompiler = new JavaSourceToolCompiler();
                            }
                            String rawSrc = Files.readString(file, StandardCharsets.UTF_8);
                            boolean enabledByDefault = !rawSrc.contains("@ecco.enabled false");
                            CompileResult res = javaCompiler.compileFromSource(rawSrc);
                            if (res.success()) {
                                registry.register(res.tool(), enabledByDefault, "java-plugin:" + relLabel);
                                count++;
                            } else {
                                warnings.add("Skipped Java plugin '" + relLabel + "': " + res.formattedDiagnostics());
                            }
                        }
                    } catch (IOException | RuntimeException e) {
                        warnings.add("Skipped invalid plugin '" + relLabel + "': " + e.getMessage());
                    }
                }
            }
        }

        return new LoadReport(count, List.copyOf(warnings));
    }

    public static JsonCommandTool parseJsonPlugin(Path jsonFile, Path workingDir) throws IOException {
        String raw = Files.readString(jsonFile, StandardCharsets.UTF_8);
        JsonObject root = JsonParser.parseString(raw).getAsJsonObject();

        String name = getString(root, "name", "");
        String description = getString(root, "description", "");
        String scopeAndLimits = getString(root, "scopeAndLimits", "");
        String commandTemplate = getString(root, "commandTemplate", "");
        boolean enabled = !root.has("enabled") || root.get("enabled").getAsBoolean();
        int timeoutSec = root.has("timeoutSeconds") ? root.get("timeoutSeconds").getAsInt() : 15;
        int maxOutputChars = root.has("maxOutputChars") ? root.get("maxOutputChars").getAsInt() : 1500;

        Map<String, String> params = new LinkedHashMap<>();
        if (root.has("parameters") && root.get("parameters").isJsonObject()) {
            for (Map.Entry<String, JsonElement> entry : root.getAsJsonObject("parameters").entrySet()) {
                params.put(entry.getKey(), entry.getValue().getAsString());
            }
        }

        List<String> required = new ArrayList<>();
        if (root.has("required") && root.get("required").isJsonArray()) {
            for (JsonElement el : root.getAsJsonArray("required")) {
                required.add(el.getAsString());
            }
        }

        Map<String, String> defaults = new LinkedHashMap<>();
        if (root.has("defaults") && root.get("defaults").isJsonObject()) {
            for (Map.Entry<String, JsonElement> entry : root.getAsJsonObject("defaults").entrySet()) {
                defaults.put(entry.getKey(), entry.getValue().getAsString());
            }
        }

        Set<String> keywords = new LinkedHashSet<>();
        if (root.has("keywords") && root.get("keywords").isJsonArray()) {
            for (JsonElement el : root.getAsJsonArray("keywords")) {
                keywords.add(el.getAsString());
            }
        }

        return new JsonCommandTool(
                name,
                description,
                scopeAndLimits,
                commandTemplate,
                params,
                required,
                defaults,
                keywords,
                enabled,
                workingDir,
                timeoutSec,
                maxOutputChars);
    }

    private static String getString(JsonObject obj, String key, String fallback) {
        return obj.has(key) && !obj.get(key).isJsonNull() ? obj.get(key).getAsString() : fallback;
    }
}
