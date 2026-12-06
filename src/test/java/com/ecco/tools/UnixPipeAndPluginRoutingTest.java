package com.ecco.tools;

import com.ecco.ChatCli;
import com.ecco.CliConfig;
import com.ecco.context.ContextFileStore;
import com.ecco.context.FileInspector;
import com.ecco.model.CancellationToken;
import com.ecco.model.ChatMessage;
import com.ecco.model.ChatMetrics;
import com.ecco.model.ChatTurnResult;
import com.ecco.model.ModelClient;
import com.ecco.model.ToolDefinition;
import com.ecco.storage.PlainTextSessionStore;
import com.ecco.tools.plugin.PluginLoader;
import com.ecco.tools.plugin.ToolPlugin.ToolPluginContext;
import com.ecco.ui.ProgressVisualizer;
import com.ecco.ui.ReplyRenderer;
import org.junit.jupiter.api.Test;
import org.junit.jupiter.api.io.TempDir;

import java.io.BufferedReader;
import java.io.IOException;
import java.io.PrintWriter;
import java.io.StringReader;
import java.io.StringWriter;
import java.nio.file.Files;
import java.nio.file.Path;
import java.util.ArrayList;
import java.util.List;
import java.util.Map;
import java.util.function.Consumer;

import static org.junit.jupiter.api.Assertions.assertEquals;
import static org.junit.jupiter.api.Assertions.assertFalse;
import static org.junit.jupiter.api.Assertions.assertTrue;

class UnixPipeAndPluginRoutingTest {

    @TempDir
    Path tempDir;

    @Test
    void runOneShotComposesPipedStdinWithAskPromptCleanly() throws IOException {
        Path storageDir = tempDir.resolve("chats");
        List<ChatMessage> capturedMessages = new ArrayList<>();
        ModelClient fakeModel = new SimpleStubModelClient(msgs -> {
            capturedMessages.addAll(msgs);
            return "3-bullet summary ready.";
        });

        CliConfig config = CliConfig.parseArgs(new String[]{
                "--storage", storageDir.toString(),
                "--ask", "Highlight urgency",
                "--no-autostart"
        });
        assertTrue(config.isOneShot());

        StringWriter stdout = new StringWriter();
        StringWriter stderr = new StringWriter();
        PlainTextSessionStore store = new PlainTextSessionStore(storageDir);
        ContextFileStore ctxStore = new ContextFileStore(storageDir);
        FileInspector inspector = new FileInspector();

        ChatCli cli = new ChatCli(
                config,
                fakeModel,
                store,
                ctxStore,
                inspector,
                ChatCli.defaultToolRegistry(inspector, ctxStore),
                new ProgressVisualizer(new PrintWriter(stderr), false),
                new ReplyRenderer(false),
                null,
                new BufferedReader(new StringReader("")),
                new PrintWriter(stdout, true));

        int exit = cli.runOneShot("ERROR 503 upstream timeout on /checkout", true, new PrintWriter(stderr, true));
        assertEquals(0, exit);
        assertEquals("3-bullet summary ready.", stdout.toString().trim());
        assertEquals(2, capturedMessages.size());
        String userTurn = capturedMessages.get(1).content();
        assertTrue(userTurn.contains("Highlight urgency"));
        assertTrue(userTurn.contains("ERROR 503 upstream timeout on /checkout"));
    }

    @Test
    void searchFilesToolAndPluginBundleSubfoldersRouteIndividuallyByKeyword() throws IOException {
        Path srcDir = tempDir.resolve("src");
        Files.createDirectories(srcDir);
        Files.writeString(srcDir.resolve("App.java"), "public class App {\n  String greeting = \"Hello Ecco\";\n}\n");

        SearchFilesTool searchTool = new SearchFilesTool(tempDir);
        String hits = searchTool.execute(Map.of("query", "hello ecco"));
        assertTrue(hits.contains("src/App.java:2:"));
        assertTrue(hits.contains("Hello Ecco"));

        // Organize plugins into bundle subfolders (./plugins/git/ and ./plugins/data/)
        Path gitBundle = tempDir.resolve("plugins/git");
        Path dataBundle = tempDir.resolve("plugins/data");
        Files.createDirectories(gitBundle);
        Files.createDirectories(dataBundle);
        Files.writeString(gitBundle.resolve("git-log.json"), """
                {
                  "name": "git_recent",
                  "description": "Show recent commits",
                  "keywords": ["commit", "commits", "changelog"],
                  "enabled": true,
                  "commandTemplate": "echo ok"
                }
                """);
        Files.writeString(dataBundle.resolve("sqlite-stats.json"), """
                {
                  "name": "sqlite_tables",
                  "description": "List sqlite tables",
                  "keywords": ["sqlite", "database", "tables"],
                  "enabled": true,
                  "commandTemplate": "echo db"
                }
                """);

        ToolRegistry registry = new ToolRegistry();
        new PluginLoader().loadAll(
                tempDir.resolve("plugins"),
                new ToolPluginContext(tempDir, tempDir, new FileInspector(), new ContextFileStore(tempDir)),
                registry);

        ToolRouter router = new ToolRouter();
        ToolRouter.RouteDecision decision = router.route(
                ToolRouter.Mode.SMART,
                "list the sqlite database tables",
                false,
                false,
                registry.registeredEntries());

        List<ToolDefinition> routedDefs = registry.definitionsForRoute(decision, null);
        assertEquals(1, routedDefs.size());
        assertEquals("sqlite_tables", routedDefs.get(0).name());
        assertFalse(decision.matchedPluginNames().contains("git_recent"));
    }

    private static final class SimpleStubModelClient implements ModelClient {
        private final java.util.function.Function<List<ChatMessage>, String> responder;

        SimpleStubModelClient(java.util.function.Function<List<ChatMessage>, String> responder) {
            this.responder = responder;
        }

        @Override
        public String providerName() { return "stub"; }
        @Override
        public String endpoint() { return "http://localhost"; }
        @Override
        public String connectionHint() { return ""; }
        @Override
        public boolean supportsPull() { return false; }
        @Override
        public boolean isServerReachable() { return true; }
        @Override
        public List<String> listModels() { return List.of("stub"); }
        @Override
        public boolean isModelAvailable(String modelName) { return true; }
        @Override
        public void pullModel(String modelName, Consumer<PullProgress> progressConsumer) {}

        @Override
        public String chat(String modelName, List<ChatMessage> messages, Consumer<String> tokenConsumer) {
            return responder.apply(messages);
        }

        @Override
        public ChatTurnResult chatWithTools(
                String modelName,
                List<ChatMessage> messages,
                List<ToolDefinition> tools,
                Consumer<String> tokenConsumer,
                CancellationToken cancellationToken) {
            return new ChatTurnResult(responder.apply(messages), List.of(), ChatMetrics.empty());
        }
    }
}
