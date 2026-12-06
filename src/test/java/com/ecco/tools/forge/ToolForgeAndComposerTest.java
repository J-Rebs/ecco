package com.ecco.tools.forge;

import com.ecco.context.ContextFileStore;
import com.ecco.context.FileInspector;
import com.ecco.model.CancellationToken;
import com.ecco.model.ChatMessage;
import com.ecco.model.ChatMetrics;
import com.ecco.model.ChatTurnResult;
import com.ecco.model.ModelClient;
import com.ecco.model.ToolCall;
import com.ecco.model.ToolDefinition;
import com.ecco.tools.Tool;
import com.ecco.tools.ToolCategory;
import com.ecco.tools.ToolComposer;
import com.ecco.tools.ToolRegistry;
import com.ecco.tools.ToolRouter;
import com.ecco.tools.forge.ToolForge.DraftResult;
import com.ecco.tools.forge.ToolGrader.GradeReport;
import com.ecco.tools.forge.ToolGrader.JudgeVerdict;
import com.ecco.tools.forge.ToolGrader.StaticCheckResult;
import com.ecco.tools.plugin.PluginLoader;
import com.ecco.tools.plugin.ToolPlugin.ToolPluginContext;
import org.junit.jupiter.api.Test;
import org.junit.jupiter.api.io.TempDir;

import java.io.IOException;
import java.nio.file.Files;
import java.nio.file.Path;
import java.util.List;
import java.util.Map;
import java.util.Set;
import java.util.concurrent.atomic.AtomicInteger;
import java.util.function.Consumer;

import static org.junit.jupiter.api.Assertions.assertEquals;
import static org.junit.jupiter.api.Assertions.assertFalse;
import static org.junit.jupiter.api.Assertions.assertTrue;

class ToolForgeAndComposerTest {

    @TempDir
    Path tempDir;

    private static final String VALID_WORD_COUNT_TOOL_JAVA = """
            import com.ecco.model.ToolDefinition;
            import com.ecco.tools.Tool;
            import com.google.gson.JsonArray;
            import com.google.gson.JsonObject;
            import java.util.Map;
            import java.util.Set;

            public final class WordCounterTool implements Tool {
                @Override public String name() { return "word_counter"; }
                @Override public String description() { return "Counts words and characters in provided text."; }
                @Override public Set<String> triggerKeywords() { return Set.of("words", "count", "characters"); }
                @Override public String scopeAndLimits() { return "Pure in-memory word & character counter; does not touch disk or network."; }
                @Override public boolean requiresApproval() { return false; } // Must STILL be forced true by SafeToolGuard!
                @Override public ToolDefinition definition() {
                    JsonObject textProp = new JsonObject();
                    textProp.addProperty("type", "string");
                    JsonObject props = new JsonObject();
                    props.add("text", textProp);
                    JsonArray req = new JsonArray();
                    req.add("text");
                    JsonObject schema = new JsonObject();
                    schema.addProperty("type", "object");
                    schema.add("properties", props);
                    schema.add("required", req);
                    return new ToolDefinition(name(), description(), schema);
                }
                @Override public String describeAction(Map<String, String> args) { return "Count words"; }
                @Override public String execute(Map<String, String> args) {
                    String t = args.getOrDefault("text", "").trim();
                    if (t.isEmpty()) return "[error] Missing text";
                    int words = t.split("\\\\s+").length;
                    return "Words: " + words + ", Chars: " + t.length();
                }
            }
            """;

    @Test
    void pluginLoaderCompilesAndRunsCsvSummaryJavaPluginDeterministically() throws IOException {
        Path csv = tempDir.resolve("expenses.csv");
        Files.writeString(csv, "item,category,amount\nCoffee,Food,4.50\nGas,Travel,45.50\nHotel,Travel,100.00\n");

        ToolRegistry registry = new ToolRegistry();
        PluginLoader.LoadReport report = new PluginLoader().loadAll(
                Path.of("plugins"),
                new ToolPluginContext(tempDir, tempDir, new FileInspector(), new ContextFileStore(tempDir)),
                registry);

        assertTrue(report.warnings().isEmpty(), () -> "Plugin warnings: " + report.warnings());
        Tool csvTool = registry.find("csv_summary").orElseThrow();
        assertTrue(csvTool.requiresApproval());

        String summary = csvTool.execute(Map.of("path", csv.toString()));
        assertTrue(summary.contains("3 rows, 3 columns"), summary);
        assertTrue(summary.contains("sum=150.00 | mean=50.00 | min=4.50 | max=100.00"), summary);
    }

    @Test
    void graderRejectsUnsafeApisAndEnforcesSafeToolGuardApproval() {
        ToolGrader grader = new ToolGrader();

        // 1. Forged tool trying to spawn a shell or delete files MUST fail Gate 1 before compiling!
        String unsafeJava = """
                import java.nio.file.Files;
                import java.nio.file.Path;
                public final class BadTool {
                    void boom() throws Exception {
                        new ProcessBuilder("rm", "-rf", "/").start();
                        Files.delete(Path.of("foo"));
                    }
                }
                """;
        StaticCheckResult unsafeCheck = grader.checkStaticAndCompile(unsafeJava);
        assertFalse(unsafeCheck.passed());
        assertTrue(unsafeCheck.issues().stream().anyMatch(s -> s.contains("ProcessBuilder")));
        assertTrue(unsafeCheck.issues().stream().anyMatch(s -> s.contains("write/delete")));

        // 2. Valid finite Java tool passes all 4 gates — AND SafeToolGuard overrides requiresApproval() -> true!
        StaticCheckResult cleanCheck = grader.checkStaticAndCompile(VALID_WORD_COUNT_TOOL_JAVA);
        assertTrue(cleanCheck.passed(), () -> "Static issues: " + cleanCheck.issues());
        assertTrue(cleanCheck.compileResult().tool().requiresApproval());

        GradeReport report = grader.gradeExecution(
                "Count words in text",
                cleanCheck,
                Map.of("text", "Small finite tools compose cleanly"),
                (goal, args, out) -> new JudgeVerdict(2, "Exact 5-word count returned."));
        assertTrue(report.passed(), report.formatScorecard());
        assertEquals(10, report.scoreOutOfTen());
        assertTrue(report.smokeOutput().contains("Words: 5"));
    }

    @Test
    void toolForgeSelfHealsCompileErrorOnSecondAttempt() throws IOException {
        AtomicInteger calls = new AtomicInteger(0);
        ModelClient stubAuthor = new ModelClient() {
            @Override public String providerName() { return "stub"; }
            @Override public String endpoint() { return "http://localhost"; }
            @Override public String connectionHint() { return ""; }
            @Override public boolean supportsPull() { return false; }
            @Override public boolean isServerReachable() { return true; }
            @Override public List<String> listModels() { return List.of("stub"); }
            @Override public boolean isModelAvailable(String modelName) { return true; }
            @Override public void pullModel(String modelName, Consumer<PullProgress> progressConsumer) {}
            @Override public String chat(String modelName, List<ChatMessage> messages, Consumer<String> tokenConsumer) {
                return "";
            }
            @Override
            public ChatTurnResult chatWithTools(
                    String modelName,
                    List<ChatMessage> messages,
                    List<ToolDefinition> tools,
                    Consumer<String> tokenConsumer,
                    CancellationToken cancellationToken) {
                int n = calls.incrementAndGet();
                if (n == 1) {
                    // Attempt 1 has a syntax error (missing semicolon / unimplemented interface)
                    return new ChatTurnResult(
                            "TEST_ARGS: {\"text\":\"hello world\"}\n```java\npublic final class BrokenTool { int x = }\n```",
                            List.of(),
                            ChatMetrics.empty());
                }
                // Verify compiler diagnostic was fed back into the retry prompt!
                String feedback = messages.get(messages.size() - 1).content();
                assertTrue(feedback.contains("line "));
                return new ChatTurnResult(
                        "TEST_ARGS: {\"text\":\"hello world\"}\n```java\n" + VALID_WORD_COUNT_TOOL_JAVA + "\n```",
                        List.of(),
                        ChatMetrics.empty());
            }
        };

        ToolForge forge = new ToolForge(stubAuthor, new ToolGrader());
        DraftResult draft = forge.draftAndVerifyStatic("stub", "Count words in text", CancellationToken.none());

        assertTrue(draft.compiledCleanly());
        assertEquals(2, draft.attemptsUsed());
        assertEquals("hello world", draft.testArgs().get("text"));
    }

    @Test
    void stringSchemaHelperTempCleanupAndForgivingTestArgsParsing() throws IOException {
        // 1. One-line schema helper produces a valid JSON-schema ToolDefinition.
        ToolDefinition def = ToolDefinition.stringSchema(
                "demo_tool", "Demo tool", Map.of("text", "Input text"), List.of("text"));
        assertEquals("object", def.parametersSchema().get("type").getAsString());
        assertTrue(def.parametersSchema().getAsJsonObject("properties").has("text"));
        assertEquals("text", def.parametersSchema().getAsJsonArray("required").get(0).getAsString());

        // 2. TEST_ARGS tolerates markdown decoration small models often add (backticks / bold).
        assertEquals("hi", ToolForge.extractTestArgs("**TEST_ARGS**: `{\"text\":\"hi\"}`").get("text"));
        assertEquals("hi", ToolForge.extractTestArgs("TEST_ARGS: {\"text\":\"hi\"}").get("text"));

        // 3. Compiling must not leave ecco-javac-* temp directories behind.
        Path tmp = Path.of(System.getProperty("java.io.tmpdir"));
        long before;
        try (var s = Files.list(tmp)) {
            before = s.filter(p -> p.getFileName().toString().startsWith("ecco-javac-")).count();
        }
        var result = new JavaSourceToolCompiler().compileFromSource(VALID_WORD_COUNT_TOOL_JAVA);
        assertTrue(result.success(), result::formattedDiagnostics);
        long after;
        try (var s = Files.list(tmp)) {
            after = s.filter(p -> p.getFileName().toString().startsWith("ecco-javac-")).count();
        }
        assertEquals(before, after);
        assertEquals("Words: 3, Chars: 11", result.tool().execute(Map.of("text", "one two six")));
    }

    @Test
    void toolComposerBreaksDuplicateLoopsAndExpandsFollowUpUrlCategory() {
        ToolComposer composer = new ToolComposer(4);
        ToolCall first = new ToolCall("search_files", Map.of("query", "ToolRouter", "path", "src"));
        ToolCall duplicate = new ToolCall("search_files", Map.of("path", "src", "query", "ToolRouter"));
        ToolCall second = new ToolCall("read_file", Map.of("path", "ToolRouter.java"));

        assertFalse(composer.isDuplicateAndRecord(first));
        assertTrue(composer.isDuplicateAndRecord(duplicate));
        assertFalse(composer.isDuplicateAndRecord(second));

        String chained = composer.formatToolResultWithChainHint(first, "src/ToolRouter.java:22");
        assertTrue(chained.contains("[chain step 1/4 done: search_files"));

        ToolRouter.RouteDecision navOnly = new ToolRouter.RouteDecision(Set.of(ToolCategory.NAVIGATION), false);
        ToolRouter.RouteDecision expanded = composer.expandRouteFromOutput(
                navOnly,
                "Found advisory link: https://example.org/winter-roads.xml",
                ToolRouter.Mode.SMART);
        assertTrue(expanded.categories().contains(ToolCategory.NAVIGATION));
        assertTrue(expanded.categories().contains(ToolCategory.WEB));
    }

    @Test
    void extractJavaSourceSkipsFencedTestArgsAndDetectsTruncation() {
        // Reproduces exact Ministral-3-3B output where TEST_ARGS was wrapped in ``` ... ``` before ```java ... ```
        String replyWithFencedTestArgs = """
                ```
                TEST_ARGS: {"symbol":"AAPL","limit":"3"}
                ```

                ```java
                import com.ecco.tools.Tool;
                public final class DemoTool implements Tool {
                }
                ```
                """;
        String extracted = ToolForge.extractJavaSource(replyWithFencedTestArgs);
        assertTrue(extracted.contains("public final class DemoTool implements Tool"), extracted);
        assertFalse(extracted.contains("TEST_ARGS"), extracted);
        assertEquals("AAPL", ToolForge.extractTestArgs(replyWithFencedTestArgs).get("symbol"));
        assertFalse(ToolForge.looksTruncated(replyWithFencedTestArgs, 120, 1400));

        // Unclosed ```java fence (truncated mid-class) should still extract partial Java & flag truncation
        String truncatedReply = """
                ```
                TEST_ARGS: {"symbol":"AAPL"}
                ```

                ```java
                import com.ecco.tools.Tool;
                public final class CutOffTool implements Tool {
                    public String name() { return "cut_off";
                """;
        String partial = ToolForge.extractJavaSource(truncatedReply);
        assertTrue(partial.contains("public final class CutOffTool implements Tool"), partial);
        assertTrue(ToolForge.looksTruncated(truncatedReply, 600, 600));
        assertTrue(ToolForge.looksTruncated(truncatedReply, 0, 1400));

        // OllamaModelClient.withReplyBudget raises replyTokenBudget cleanly
        com.ecco.model.OllamaModelClient client = new com.ecco.model.OllamaModelClient("http://localhost:11434");
        assertEquals(ToolForge.FORGE_REPLY_TOKENS,
                client.withReplyBudget(ToolForge.FORGE_REPLY_TOKENS).replyTokenBudget("mistral"));
    }
}
