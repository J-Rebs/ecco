package com.ecco.tools;

import com.ecco.context.ContextFileStore;
import com.ecco.context.FileInspector;
import com.ecco.context.ProjectIndexer;
import com.ecco.model.ToolDefinition;
import com.ecco.tools.plugin.JsonCommandTool;
import com.ecco.tools.plugin.PluginLoader;
import com.ecco.tools.plugin.PluginLoader.LoadReport;
import com.ecco.tools.plugin.ToolPlugin.ToolPluginContext;
import org.junit.jupiter.api.Test;
import org.junit.jupiter.api.io.TempDir;

import java.io.IOException;
import java.nio.file.Files;
import java.nio.file.Path;
import java.time.Duration;
import java.util.List;
import java.util.Map;

import static org.junit.jupiter.api.Assertions.assertEquals;
import static org.junit.jupiter.api.Assertions.assertFalse;
import static org.junit.jupiter.api.Assertions.assertTrue;

class LocalToolsTest {

    @TempDir
    Path tempDir;

    @Test
    void readAndListToolsRequireApprovalAndReturnBoundedContent() throws IOException {
        Path file = tempDir.resolve("hello.txt");
        Files.writeString(file, "alpha\nbeta\ngamma\n");

        FileInspector inspector = new FileInspector();
        ReadFileTool readTool = new ReadFileTool(inspector);
        ListFilesTool listTool = new ListFilesTool(inspector);

        assertTrue(readTool.requiresApproval());
        assertTrue(listTool.requiresApproval());

        String content = readTool.execute(Map.of(
                "path", file.toString(),
                "start_line", "2",
                "end_line", "3"));
        assertTrue(content.contains("2: beta"));
        assertTrue(content.contains("3: gamma"));

        String dirList = listTool.execute(Map.of("path", tempDir.toString()));
        assertTrue(dirList.contains("hello.txt"));
    }

    @Test
    void runCommandToolExecutesTruncatesAndEnforcesTimeout() throws IOException {
        RunCommandTool tool = new RunCommandTool(tempDir, Duration.ofSeconds(2), 60);
        assertTrue(tool.requiresApproval());

        String echo = tool.execute(Map.of("command", "echo ecco-local-ok"));
        assertTrue(echo.contains("exit code 0"));
        assertTrue(echo.contains("ecco-local-ok"));

        String truncated = tool.execute(Map.of("command", "printf 'x%.0s' {1..200}"));
        assertTrue(truncated.contains("truncated to 60 chars"));

        RunCommandTool fastTimeout = new RunCommandTool(tempDir, Duration.ofMillis(200), 200);
        String timedOut = fastTimeout.execute(Map.of("command", "sleep 2"));
        assertTrue(timedOut.contains("[timeout]"));
    }

    @Test
    void registryExposesToolsAndOptionalDeepThinkRelaySchema() {
        ToolRegistry registry = new ToolRegistry();
        registry.register(new ReadFileTool(new FileInspector()));

        List<ToolDefinition> withoutRelay = registry.definitions(false, "mistral");
        assertEquals(1, withoutRelay.size());

        List<ToolDefinition> withRelay = registry.definitions(true, "mistral");
        assertEquals(2, withRelay.size());
        assertEquals(ToolRegistry.ESCALATE_TO_THINKER_TOOL, withRelay.get(1).name());
    }

    @Test
    void indexProjectToolScansDeepJavaPackagesStatesLimitsAndFlagsRiskyShellCommands() throws IOException {
        Files.writeString(tempDir.resolve("pom.xml"),
                "<project><artifactId>demo-app</artifactId><properties><maven.compiler.release>21</maven.compiler.release></properties></project>");
        Path deepPkg = tempDir.resolve("src/main/java/com/demo/sub");
        Files.createDirectories(deepPkg);
        Files.writeString(deepPkg.resolve("SampleService.java"),
                "package com.demo.sub;\npublic final class SampleService {\n    void run() {}\n}\n");

        ContextFileStore ctxStore = new ContextFileStore(tempDir);
        IndexProjectTool indexTool = new IndexProjectTool(new ProjectIndexer(), ctxStore);

        assertTrue(indexTool.requiresApproval());
        assertTrue(indexTool.scopeAndLimits().contains("does NOT parse method bodies"));

        String md = indexTool.execute(Map.of("path", tempDir.toString()));
        assertTrue(md.contains("Scope & Limits:"));
        assertTrue(md.contains("Maven Java project"));
        assertTrue(md.contains("src/main/java/com/demo/sub/SampleService.java"));
        assertTrue(md.contains("class `SampleService`"));
        assertTrue(Files.exists(ctxStore.resolve(IndexProjectTool.CONTEXT_FILE_NAME)));

        // Risky shell commands must trigger explicit safety warnings; safe ones do not.
        RunCommandTool cmdTool = new RunCommandTool(tempDir, Duration.ofSeconds(2), 200);
        assertTrue(cmdTool.safetyWarning(Map.of("command", "curl -I https://example.com")).isEmpty());
        assertFalse(cmdTool.safetyWarning(Map.of("command", "rm -rf build")).isEmpty());
        assertFalse(cmdTool.safetyWarning(Map.of("command", "git reset --hard HEAD")).isEmpty());
    }

    @Test
    void readFileToolResolvesCaseInsensitiveUniqueFilenameAcrossSubdirectories() throws IOException {
        Path nested = tempDir.resolve("src/main/java/com/demo");
        Files.createDirectories(nested);
        Files.writeString(nested.resolve("FileInspector.java"), "class FileInspector {}\n");

        ReadFileTool readTool = new ReadFileTool(new FileInspector(), tempDir);
        String out = readTool.execute(Map.of("path", "fileinspector.java"));
        assertTrue(out.contains("class FileInspector {}"));

        // Ambiguous filename with two matches should report candidates instead of guessing!
        Path other = tempDir.resolve("src/test/java/com/demo");
        Files.createDirectories(other);
        Files.writeString(other.resolve("FileInspector.java"), "class Duplicate {}\n");
        org.junit.jupiter.api.Assertions.assertThrows(
                IOException.class,
                () -> readTool.execute(Map.of("path", "FileInspector.java")));
    }

    @Test
    void pluginLoaderLoadsJsonPluginsEscapesShellInjectionAndRespectsEnableToggle() throws IOException {
        Path pluginsDir = tempDir.resolve("plugins");
        Files.createDirectories(pluginsDir);
        Files.writeString(pluginsDir.resolve("echo-greeting.json"), """
                {
                  "name": "say_hello",
                  "description": "Echo a greeting safely.",
                  "scopeAndLimits": "Read-only echo test",
                  "enabled": false,
                  "commandTemplate": "printf '%s' {{message}}",
                  "parameters": { "message": "Text to print" },
                  "required": ["message"]
                }
                """);

        FileInspector inspector = new FileInspector();
        ContextFileStore ctxStore = new ContextFileStore(tempDir);
        ToolRegistry registry = new ToolRegistry();
        LoadReport report = new PluginLoader().loadAll(
                pluginsDir,
                new ToolPluginContext(tempDir, tempDir, inspector, ctxStore),
                registry);

        assertEquals(1, report.loadedCount());
        assertTrue(report.warnings().isEmpty());
        // Disabled by default -> 0 active schemas (avoids 3B schema tax until enabled!)
        assertEquals(0, registry.activeToolCount());
        assertTrue(registry.find("say_hello").isEmpty());

        assertTrue(registry.setEnabled("say_hello", true));
        assertEquals(1, registry.activeToolCount());
        Tool pluginTool = registry.find("say_hello").orElseThrow();
        assertTrue(pluginTool.requiresApproval());

        // Attempt shell command injection inside {{message}} -> must be neutralized as literal text!
        String safeOut = pluginTool.execute(Map.of("message", "hi; echo INJECTED_BAD"));
        assertTrue(safeOut.contains("hi; echo INJECTED_BAD"));

        // Verify direct single-quote escaping too
        JsonCommandTool jct = (JsonCommandTool) pluginTool;
        String withQuote = jct.execute(Map.of("message", "it's safe"));
        assertTrue(withQuote.contains("it's safe"));
    }

    @Test
    void toolRouterClassifiesIntentSoNonCodeQueriesNeverSeeWorkspaceTools() {
        ToolRouter router = new ToolRouter();

        // 1. Road-trip + January weather query -> NAVIGATION + WEB + WEATHER only (NO WORKSPACE!)
        ToolRouter.RouteDecision roadTrip = router.route(
                ToolRouter.Mode.SMART,
                "moving back to san francisco, which route makes sense for early january balancing weather and web searches?",
                false,
                true,
                List.of());
        assertTrue(roadTrip.categories().contains(ToolCategory.NAVIGATION));
        assertTrue(roadTrip.categories().contains(ToolCategory.WEB));
        assertTrue(roadTrip.categories().contains(ToolCategory.WEATHER));
        assertFalse(roadTrip.categories().contains(ToolCategory.WORKSPACE));

        // 2. Code / file query -> WORKSPACE
        ToolRouter.RouteDecision repoQuery = router.route(
                ToolRouter.Mode.SMART,
                "inspect ChatCli.java and explain the project classes",
                false,
                true,
                List.of());
        assertTrue(repoQuery.categories().contains(ToolCategory.WORKSPACE));
        assertFalse(repoQuery.categories().contains(ToolCategory.WEATHER));

        // 3. Casual chat -> 0 tool categories (saves schema tokens!)
        ToolRouter.RouteDecision casual = router.route(
                ToolRouter.Mode.SMART,
                "hey there, how is your day going?",
                false,
                true,
                List.of());
        assertTrue(casual.isEmpty());
    }
}
