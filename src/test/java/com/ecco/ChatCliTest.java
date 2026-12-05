package com.ecco;

import com.ecco.context.ContextFileStore;
import com.ecco.context.FileInspector;
import com.ecco.model.CancellationToken;
import com.ecco.model.ChatMessage;
import com.ecco.model.ChatMetrics;
import com.ecco.model.ChatTurnResult;
import com.ecco.model.ModelClient;
import com.ecco.model.ToolCall;
import com.ecco.model.ToolDefinition;
import com.ecco.model.profile.ModelInferenceOptions;
import com.ecco.runtime.LocalRuntime;
import com.ecco.storage.PlainTextSessionStore;
import com.ecco.tools.ToolRegistry;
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
import java.util.HashSet;
import java.util.List;
import java.util.Map;
import java.util.Set;
import java.util.concurrent.atomic.AtomicBoolean;
import java.util.concurrent.atomic.AtomicInteger;
import java.util.function.Consumer;

import static org.junit.jupiter.api.Assertions.assertEquals;
import static org.junit.jupiter.api.Assertions.assertTrue;

class ChatCliTest {

    @TempDir
    Path tempDir;

    @Test
    void pullsMissingModelSwapsModelMidSessionAndPersistsCleanly() throws IOException {
        FakeModelClient fakeClient = new FakeModelClient();
        PlainTextSessionStore store = new PlainTextSessionStore(tempDir);
        CliConfig config = new CliConfig(
                tempDir,
                "ollama",
                "ministral-3:3b",
                "http://localhost:11434",
                null,
                4096,
                40,
                ModelInferenceOptions.empty(),
                "You are Ecco.",
                false);

        String userScript = String.join("\n",
                "Hello Ecco",
                "/system Speak like a concise scientist.",
                "/model llama3.2:3b",
                "Still remember me?",
                "/memory",
                "/sessions",
                "/exit") + "\n";

        StringWriter outputBuffer = new StringWriter();
        ChatCli cli = new ChatCli(
                config,
                fakeClient,
                store,
                new BufferedReader(new StringReader(userScript)),
                new PrintWriter(outputBuffer, true));

        cli.run();

        String output = outputBuffer.toString();
        assertEquals(List.of("ministral-3:3b", "llama3.2:3b"), fakeClient.pulledModels);
        assertEquals(List.of("ministral-3:3b", "llama3.2:3b"), fakeClient.unloadedModels);
        assertTrue(output.contains("Successfully pulled model: ministral-3:3b"));
        assertTrue(output.contains("Updated system prompt: Speak like a concise scientist."));
        assertTrue(output.contains("Successfully pulled model: llama3.2:3b"));
        assertTrue(output.contains("[ministral-3:3b] Echo: Hello Ecco"));
        assertTrue(output.contains("[llama3.2:3b] Echo: Still remember me?"));
        assertTrue(output.contains("Active model : llama3.2:3b"));
        assertTrue(output.contains("Messages     : 4 / 40"));
        assertTrue(output.contains("you [ctx "));
        assertTrue(output.contains("% left] > "));

        // Verify note block doesn't pollute reloaded conversation messages.
        List<Path> savedSessions = store.listSessions();
        assertEquals(1, savedSessions.size());

        List<ChatMessage> savedMessages = store.loadMessages(savedSessions.get(0));
        assertEquals(4, savedMessages.size());
        assertEquals("Hello Ecco", savedMessages.get(0).content());
        assertEquals("[ministral-3:3b] Echo: Hello Ecco", savedMessages.get(1).content());
        assertEquals("Still remember me?", savedMessages.get(2).content());
        assertEquals("[llama3.2:3b] Echo: Still remember me?", savedMessages.get(3).content());
    }

    @Test
    void inspectsFilesCreatesContextFilesAndManagesLocalRuntimeLifecycle() throws IOException {
        Path inspectedFile = tempDir.resolve("Demo.java");
        Files.writeString(inspectedFile, "public class Demo {\n    int answer = 42;\n}\n");

        FakeModelClient fakeClient = new FakeModelClient();
        fakeClient.reachable = false;
        AtomicBoolean runtimeStarted = new AtomicBoolean(false);
        AtomicBoolean runtimeClosed = new AtomicBoolean(false);
        LocalRuntime fakeRuntime = new LocalRuntime() {
            @Override
            public boolean ensureRunning(ModelClient client, PrintWriter out) {
                runtimeStarted.set(true);
                fakeClient.reachable = true;
                return true;
            }

            @Override
            public void close() {
                runtimeClosed.set(true);
            }
        };

        PlainTextSessionStore store = new PlainTextSessionStore(tempDir);
        ContextFileStore contextStore = new ContextFileStore(tempDir);
        CliConfig config = new CliConfig(
                tempDir,
                "ollama",
                "ministral-3:3b",
                "http://localhost:11434",
                null,
                4096,
                40,
                ModelInferenceOptions.empty(),
                "You are Ecco.",
                false);

        String userScript = String.join("\n",
                "/file " + inspectedFile + " what is answer?",
                "/files",
                "/remember Keep everything simple.",
                "/context save demo-summary",
                "/context",
                "/drop all",
                "/exit") + "\n";

        StringWriter outputBuffer = new StringWriter();
        ChatCli cli = new ChatCli(
                config,
                fakeClient,
                store,
                contextStore,
                new FileInspector(),
                fakeRuntime,
                new BufferedReader(new StringReader(userScript)),
                new PrintWriter(outputBuffer, true));

        cli.run();

        String output = outputBuffer.toString();
        assertTrue(runtimeStarted.get());
        assertTrue(runtimeClosed.get());
        assertTrue(output.contains("Attached file:"));
        assertTrue(fakeClient.lastSystemPromptSent.contains("int answer = 42;"));
        assertTrue(Files.exists(contextStore.resolve("demo-summary")));
        assertTrue(Files.readString(contextStore.resolve("ecco-context")).contains("Keep everything simple."));
        assertTrue(output.contains("demo-summary.md (loaded)"));
        assertTrue(output.contains("Detached 1 file(s)"));
    }

    @Test
    void interruptsStreamingReplyMidResponseAndKeepsSessionRunning() throws IOException {
        PlainTextSessionStore store = new PlainTextSessionStore(tempDir);
        ContextFileStore contextStore = new ContextFileStore(tempDir);
        CliConfig config = new CliConfig(
                tempDir,
                "ollama",
                "ministral-3:3b",
                "http://localhost:11434",
                null,
                4096,
                40,
                ModelInferenceOptions.empty(),
                "You are Ecco.",
                false);

        AtomicBoolean firstCall = new AtomicBoolean(true);
        ChatCli[] cliHolder = new ChatCli[1];
        FakeModelClient interruptingClient = new FakeModelClient() {
            @Override
            public String chat(
                    String modelName,
                    List<ChatMessage> messages,
                    Consumer<String> tokenConsumer,
                    CancellationToken cancellationToken) throws IOException {
                if (firstCall.compareAndSet(true, false)) {
                    tokenConsumer.accept("Partial start");
                    assertTrue(cliHolder[0].interruptActiveRequest());
                    assertTrue(cancellationToken.isCancelled());
                    return "Partial start";
                }
                return super.chat(modelName, messages, tokenConsumer, cancellationToken);
            }
        };

        String userScript = String.join("\n",
                "Tell me a very long story",
                "Actually just say hi",
                "/exit") + "\n";

        StringWriter outputBuffer = new StringWriter();
        ChatCli cli = new ChatCli(
                config,
                interruptingClient,
                store,
                contextStore,
                new FileInspector(),
                null,
                new BufferedReader(new StringReader(userScript)),
                new PrintWriter(outputBuffer, true));
        cliHolder[0] = cli;

        cli.run();

        String output = outputBuffer.toString();
        assertTrue(output.contains("Partial start"));
        assertTrue(output.contains("interrupted"));
        assertTrue(output.contains("[ministral-3:3b] Echo: Actually just say hi"));
    }

    @Test
    void gatesLocalToolsBehindApprovalAndRunsAutomaticDeepThinkRelay() throws IOException {
        Path secretNote = tempDir.resolve("note.txt");
        Files.writeString(secretNote, "magic-number=777\n");

        PlainTextSessionStore store = new PlainTextSessionStore(tempDir);
        ContextFileStore contextStore = new ContextFileStore(tempDir);
        CliConfig config = new CliConfig(
                tempDir,
                "ollama",
                "ministral-3:3b",
                "mistral",
                "http://localhost:11434",
                null,
                4096,
                40,
                ModelInferenceOptions.empty(),
                "You are Ecco.",
                List.of(),
                false,
                false);

        AtomicInteger callIndex = new AtomicInteger(0);
        FakeModelClient agentClient = new FakeModelClient() {
            @Override
            public boolean isModelAvailable(String modelName) {
                return true;
            }

            @Override
            public ChatTurnResult chatWithTools(
                    String modelName,
                    List<ChatMessage> messages,
                    List<ToolDefinition> tools,
                    Consumer<String> tokenConsumer,
                    CancellationToken cancellationToken) {
                int step = callIndex.getAndIncrement();
                if (step == 0) {
                    // Turn 1: model asks to read note.txt
                    return new ChatTurnResult(
                            "",
                            List.of(new ToolCall("read_file", Map.of("path", secretNote.toString()))),
                            ChatMetrics.empty());
                }
                if (step == 1) {
                    // Turn 1 follow-up after user approves read_file: verify tool output arrived!
                    String toolOut = messages.get(messages.size() - 1).content();
                    assertTrue(toolOut.contains("magic-number=777"));
                    String reply = "The file contains magic-number=777.";
                    if (tokenConsumer != null) {
                        tokenConsumer.accept(reply);
                    }
                    return new ChatTurnResult(reply, List.of(), ChatMetrics.empty());
                }
                if (step == 2) {
                    // Turn 2: model automatically decides to escalate to deeper local thinker!
                    return new ChatTurnResult(
                            "",
                            List.of(new ToolCall(ToolRegistry.ESCALATE_TO_THINKER_TOOL,
                                    Map.of("problem_brief", "Prove why 777 is divisible by 7",
                                            "reason", "multi-step math reasoning"))),
                            ChatMetrics.empty());
                }
                // Step 3: deeper thinker ("mistral") answers and sees prior conversation context!
                assertEquals("mistral", modelName);
                String deepUserMsg = messages.get(messages.size() - 1).content();
                assertTrue(deepUserMsg.contains("The file contains magic-number=777."));
                String deepReply = "777 = 7 * 111, so it is divisible by 7.";
                if (tokenConsumer != null) {
                    tokenConsumer.accept(deepReply);
                }
                return new ChatTurnResult(deepReply, List.of(),
                        new ChatMetrics(50, 12, 1_000_000_000L, 1_000_000_000L, 100_000_000L));
            }
        };

        String userScript = String.join("\n",
                "Check note.txt",
                "y", // Approve read_file tool!
                "Prove algorithmically why 777 is divisible by 7",
                "/exit") + "\n";

        StringWriter outputBuffer = new StringWriter();
        ChatCli cli = new ChatCli(
                config,
                agentClient,
                store,
                contextStore,
                new FileInspector(),
                null,
                new BufferedReader(new StringReader(userScript)),
                new PrintWriter(outputBuffer, true));

        cli.run();

        String output = outputBuffer.toString();
        assertTrue(output.contains("Allow? [y/N]"));
        assertTrue(output.contains("The file contains magic-number=777."));
        assertTrue(output.contains("[relay 1/3] Handing off to local deep thinker: mistral"));
        assertTrue(output.contains("777 = 7 * 111"));
        assertTrue(output.contains("[relay 3/3] Unloaded mistral"));
        // Verify fast model was unloaded before relay AND thinker was unloaded after relay!
        assertTrue(agentClient.unloadedModels.contains("ministral-3:3b"));
        assertTrue(agentClient.unloadedModels.contains("mistral"));
    }

    private static class FakeModelClient implements ModelClient {
        private boolean reachable = true;
        private String lastSystemPromptSent = "";
        private final Set<String> available = new HashSet<>();
        private final List<String> pulledModels = new ArrayList<>();
        private final List<String> unloadedModels = new ArrayList<>();

        @Override
        public String providerName() {
            return "fake-provider";
        }

        @Override
        public String endpoint() {
            return "http://localhost:11434";
        }

        @Override
        public String connectionHint() {
            return "Start fake provider.";
        }

        @Override
        public boolean supportsPull() {
            return true;
        }

        @Override
        public boolean isServerReachable() {
            return reachable;
        }

        @Override
        public List<String> listModels() {
            return List.copyOf(available);
        }

        @Override
        public boolean isModelAvailable(String modelName) {
            return available.contains(modelName);
        }

        @Override
        public void pullModel(String modelName, Consumer<PullProgress> progressConsumer) {
            pulledModels.add(modelName);
            progressConsumer.accept(new PullProgress("downloading", 100, 100));
            progressConsumer.accept(new PullProgress("success", 0, 0));
            available.add(modelName);
        }

        @Override
        public String chat(String modelName, List<ChatMessage> messages, Consumer<String> tokenConsumer) {
            if (!messages.isEmpty() && messages.get(0).role() == ChatMessage.Role.SYSTEM) {
                lastSystemPromptSent = messages.get(0).content();
            }
            String last = messages.get(messages.size() - 1).content();
            String reply = "[" + modelName + "] Echo: " + last;
            tokenConsumer.accept(reply);
            return reply;
        }

        @Override
        public void unloadModel(String modelName) {
            unloadedModels.add(modelName);
        }
    }
}
