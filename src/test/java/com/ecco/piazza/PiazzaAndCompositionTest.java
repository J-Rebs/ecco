package com.ecco.piazza;

import com.ecco.ChatCli;
import com.ecco.CliConfig;
import com.ecco.context.ContextFileStore;
import com.ecco.context.FileInspector;
import com.ecco.model.CancellationToken;
import com.ecco.model.ChatMessage;
import com.ecco.model.ChatTurnResult;
import com.ecco.model.ChatMetrics;
import com.ecco.model.ModelClient;
import com.ecco.model.ToolDefinition;
import com.ecco.model.profile.ModelInferenceOptions;
import com.ecco.storage.PlainTextSessionStore;
import com.ecco.tools.SearchFilesTool;
import com.ecco.tools.ToolRegistry;
import com.ecco.tools.ToolRouter;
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

class PiazzaAndCompositionTest {

    @TempDir
    Path tempDir;

    @Test
    void piazzaManagesPatternsAndPlainTextSharedSpaces() throws IOException {
        Piazza piazza = new Piazza(tempDir.resolve("piazza"));
        Files.createDirectories(piazza.patternsDir());
        Files.writeString(piazza.patternsDir().resolve("summarize.md"), "Summarize in 3 bullets.");

        assertEquals(List.of("summarize"), piazza.listPatterns());
        assertEquals("Summarize in 3 bullets.", piazza.loadPattern("summarize").orElseThrow());

        Path board = piazza.postToSpace("sf-move", "joe", "Check January I-40 vs I-10 snow.");
        piazza.postToSpace("sf-move", "ecco", "I-10 via Phoenix avoids 6,900 ft Flagstaff snow.");

        assertEquals(List.of("sf-move"), piazza.listSpaces());
        assertTrue(Files.exists(board));

        String boardText = piazza.readSpaceBoard("sf-move", 2000);
        assertTrue(boardText.contains("# Ecco Piazza Shared Space"));
        assertTrue(boardText.contains("=== joe ("));
        assertTrue(boardText.contains("I-10 via Phoenix avoids 6,900 ft Flagstaff snow."));
    }

    @Test
    void runOneShotComposesPipedStdinWithPatternAndSharedSpaceCleanly() throws IOException {
        Path storageDir = tempDir.resolve("chats");
        Path piazzaDir = tempDir.resolve("piazza");
        Files.createDirectories(piazzaDir.resolve("patterns"));
        Files.writeString(piazzaDir.resolve("patterns/summarize.md"), "PATTERN_SUMMARIZE_HEADER");

        Piazza setupPiazza = new Piazza(piazzaDir);
        setupPiazza.postToSpace("ops-team", "monitor", "Disk usage at 84% on node-2.");

        List<ChatMessage> capturedMessages = new ArrayList<>();
        ModelClient fakeModel = new SimpleStubModelClient(msgs -> {
            capturedMessages.addAll(msgs);
            return "3-bullet summary ready.";
        });

        CliConfig config = CliConfig.parseArgs(new String[]{
                "--storage", storageDir.toString(),
                "--piazza", piazzaDir.toString(),
                "--space", "ops-team",
                "--pattern", "summarize",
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

        // Verify system prompt received the shared Piazza board and user turn combined pattern + ask + piped stdin!
        assertEquals(2, capturedMessages.size());
        assertTrue(capturedMessages.get(0).content().contains("Disk usage at 84% on node-2."));
        String userTurn = capturedMessages.get(1).content();
        assertTrue(userTurn.contains("PATTERN_SUMMARIZE_HEADER"));
        assertTrue(userTurn.contains("Highlight urgency"));
        assertTrue(userTurn.contains("ERROR 503 upstream timeout on /checkout"));
    }

    @Test
    void searchFilesToolAndPerPluginKeywordRoutingKeepSchemasTargeted() throws IOException {
        Path srcDir = tempDir.resolve("src");
        Files.createDirectories(srcDir);
        Files.writeString(srcDir.resolve("App.java"), "public class App {\n  String greeting = \"Ciao Piazza\";\n}\n");

        SearchFilesTool searchTool = new SearchFilesTool(tempDir);
        String hits = searchTool.execute(Map.of("query", "ciao piazza"));
        assertTrue(hits.contains("src/App.java:2:"));
        assertTrue(hits.contains("Ciao Piazza"));

        // Create two enabled plugins with distinct keywords and verify ToolRouter selects ONLY the matching one!
        Path pluginsDir = tempDir.resolve("plugins");
        Files.createDirectories(pluginsDir);
        Files.writeString(pluginsDir.resolve("git-log.json"), """
                {
                  "name": "git_recent",
                  "description": "Show recent commits",
                  "keywords": ["commit", "commits", "changelog"],
                  "enabled": true,
                  "commandTemplate": "echo ok"
                }
                """);
        Files.writeString(pluginsDir.resolve("sqlite-stats.json"), """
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
                pluginsDir,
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
