package com.ecco.tools;

import com.ecco.context.ContextFileStore;
import com.ecco.context.FileInspector;
import com.ecco.context.ProjectIndexer;
import com.ecco.model.ToolDefinition;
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
}
