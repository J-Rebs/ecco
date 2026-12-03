package com.ecco;

import com.ecco.model.ChatMessage;
import com.ecco.model.ModelClient;
import com.ecco.storage.PlainTextSessionStore;
import org.junit.jupiter.api.Test;
import org.junit.jupiter.api.io.TempDir;

import java.io.BufferedReader;
import java.io.IOException;
import java.io.PrintWriter;
import java.io.StringReader;
import java.io.StringWriter;
import java.nio.file.Path;
import java.util.ArrayList;
import java.util.HashSet;
import java.util.List;
import java.util.Set;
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
                "mistral",
                "http://localhost:11434",
                null,
                4096,
                40,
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
        assertEquals(List.of("mistral", "llama3.2:3b"), fakeClient.pulledModels);
        assertTrue(output.contains("Successfully pulled model: mistral"));
        assertTrue(output.contains("Updated system prompt: Speak like a concise scientist."));
        assertTrue(output.contains("Successfully pulled model: llama3.2:3b"));
        assertTrue(output.contains("[mistral] Echo: Hello Ecco"));
        assertTrue(output.contains("[llama3.2:3b] Echo: Still remember me?"));
        assertTrue(output.contains("Active model : llama3.2:3b"));
        assertTrue(output.contains("Messages     : 4 / 40"));

        // Verify note block doesn't pollute reloaded conversation messages.
        List<Path> savedSessions = store.listSessions();
        assertEquals(1, savedSessions.size());

        List<ChatMessage> savedMessages = store.loadMessages(savedSessions.get(0));
        assertEquals(4, savedMessages.size());
        assertEquals("Hello Ecco", savedMessages.get(0).content());
        assertEquals("[mistral] Echo: Hello Ecco", savedMessages.get(1).content());
        assertEquals("Still remember me?", savedMessages.get(2).content());
        assertEquals("[llama3.2:3b] Echo: Still remember me?", savedMessages.get(3).content());
    }

    private static final class FakeModelClient implements ModelClient {
        private final Set<String> available = new HashSet<>();
        private final List<String> pulledModels = new ArrayList<>();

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
            return true;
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
            String last = messages.get(messages.size() - 1).content();
            String reply = "[" + modelName + "] Echo: " + last;
            tokenConsumer.accept(reply);
            return reply;
        }
    }
}
