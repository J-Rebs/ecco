package com.ecco.model;

import com.ecco.model.ChatMessage.Role;
import com.ecco.model.ModelClient.PullProgress;
import com.ecco.model.profile.HardwareProfile;
import com.ecco.model.profile.ModelInferenceOptions;
import com.ecco.model.profile.ModelProfileRegistry;
import com.google.gson.JsonObject;
import com.google.gson.JsonParser;
import com.sun.net.httpserver.HttpServer;
import org.junit.jupiter.api.AfterEach;
import org.junit.jupiter.api.BeforeEach;
import org.junit.jupiter.api.Test;

import java.io.IOException;
import java.io.OutputStream;
import java.net.InetSocketAddress;
import java.net.http.HttpClient;
import java.nio.charset.StandardCharsets;
import java.util.ArrayList;
import java.util.List;
import java.util.concurrent.atomic.AtomicReference;

import static org.junit.jupiter.api.Assertions.assertEquals;
import static org.junit.jupiter.api.Assertions.assertFalse;
import static org.junit.jupiter.api.Assertions.assertThrows;
import static org.junit.jupiter.api.Assertions.assertTrue;

class OllamaModelClientTest {

    private static final HardwareProfile MAC_M2_8GB =
            new HardwareProfile(8L * HardwareProfile.BYTES_PER_GIB, 8, true);

    private HttpServer server;
    private String baseUrl;
    private OllamaModelClient client;
    private final AtomicReference<String> lastChatRequestBody = new AtomicReference<>();

    @BeforeEach
    void setUp() throws IOException {
        server = HttpServer.create(new InetSocketAddress("127.0.0.1", 0), 0);

        server.createContext("/api/tags", exchange -> {
            String body = "{\"models\":[{\"name\":\"mistral:latest\"},{\"name\":\"llama3.2:3b\"}]}";
            sendResponse(exchange, 200, body);
        });

        server.createContext("/api/ps", exchange -> {
            String body = "{\"models\":[{\"name\":\"mistral:latest\",\"model\":\"mistral:latest\"}]}";
            sendResponse(exchange, 200, body);
        });

        server.createContext("/api/pull", exchange -> {
            String body = """
                    {"status":"pulling manifest"}
                    {"status":"downloading","completed":50,"total":100}
                    {"status":"success"}
                    """;
            sendResponse(exchange, 200, body);
        });

        server.createContext("/api/chat", exchange -> {
            String reqBody = new String(exchange.getRequestBody().readAllBytes(), StandardCharsets.UTF_8);
            lastChatRequestBody.set(reqBody);
            String body;
            if (reqBody.contains("\"tools\"")) {
                body = """
                        {"message":{"role":"assistant","content":"","tool_calls":[{"function":{"name":"read_file","arguments":{"path":"README.md"}}}]},"done":false}
                        {"message":{"role":"assistant","content":""},"done":true,"prompt_eval_count":120,"prompt_eval_duration":4000000000,"eval_count":18,"eval_duration":1500000000,"load_duration":500000000}
                        """;
            } else {
                body = """
                        {"message":{"role":"assistant","content":"Hello "},"done":false}
                        {"message":{"role":"assistant","content":"from Mistral!"},"done":false}
                        {"message":{"role":"assistant","content":""},"done":true,"prompt_eval_count":80,"prompt_eval_duration":2000000000,"eval_count":10,"eval_duration":1000000000,"load_duration":100000000}
                        """;
            }
            sendResponse(exchange, 200, body);
        });

        server.start();
        baseUrl = "http://127.0.0.1:" + server.getAddress().getPort();
        client = new OllamaModelClient(
                baseUrl,
                HttpClient.newHttpClient(),
                new ModelProfileRegistry(),
                MAC_M2_8GB,
                ModelInferenceOptions.empty());
    }

    @AfterEach
    void tearDown() {
        server.stop(0);
    }

    @Test
    void checksServerAndNormalizesModelAvailability() throws IOException {
        assertTrue(client.isServerReachable());
        assertTrue(client.isModelAvailable("mistral"));
        assertTrue(client.isModelAvailable("mistral:latest"));
        assertTrue(client.isModelAvailable("llama3.2:3b"));
        assertFalse(client.isModelAvailable("gemma:2b"));
    }

    @Test
    void streamsPullProgressUntilComplete() throws IOException {
        List<PullProgress> updates = new ArrayList<>();

        client.pullModel("mistral", updates::add);

        assertEquals(3, updates.size());
        assertEquals("pulling manifest", updates.get(0).status());
        assertEquals(50, updates.get(1).percent());
        assertEquals("success", updates.get(2).status());
    }

    @Test
    void streamsChatTokensAndReturnsFullReply() throws IOException {
        List<String> tokens = new ArrayList<>();
        List<ChatMessage> messages = List.of(ChatMessage.of(Role.USER, "Hi"));

        String reply = client.chat("mistral", messages, tokens::add);

        assertEquals("Hello from Mistral!", reply);
        assertEquals(List.of("Hello ", "from Mistral!"), tokens);

        JsonObject sentPayload = JsonParser.parseString(lastChatRequestBody.get()).getAsJsonObject();
        assertEquals("2m", sentPayload.get("keep_alive").getAsString());
        JsonObject options = sentPayload.getAsJsonObject("options");
        assertEquals(2048, options.get("num_ctx").getAsInt());
        assertEquals(0, options.get("num_gpu").getAsInt());
        assertEquals(4, options.get("num_thread").getAsInt());
        assertEquals(128, options.get("num_batch").getAsInt());
        assertTrue(options.get("low_vram").getAsBoolean());
        assertTrue(options.get("use_mmap").getAsBoolean());
    }

    @Test
    void appliesFallbackProfileForNonMistralAndRespectsUserOverrides() throws IOException {
        client.chat("gemma3:1b", List.of(ChatMessage.of(Role.USER, "Hi")), null);
        JsonObject gemmaOptions = JsonParser.parseString(lastChatRequestBody.get())
                .getAsJsonObject()
                .getAsJsonObject("options");
        assertEquals(2048, gemmaOptions.get("num_ctx").getAsInt());
        assertFalse(gemmaOptions.has("num_gpu"));

        OllamaModelClient customClient = new OllamaModelClient(
                baseUrl,
                HttpClient.newHttpClient(),
                new ModelProfileRegistry(),
                MAC_M2_8GB,
                new ModelInferenceOptions(1024, 6, 3, null, null, null, null));
        customClient.chat("ministral-3:3b", List.of(ChatMessage.of(Role.USER, "Hi")), null);

        JsonObject customOptions = JsonParser.parseString(lastChatRequestBody.get())
                .getAsJsonObject()
                .getAsJsonObject("options");
        assertEquals(1024, customOptions.get("num_ctx").getAsInt());
        assertEquals(6, customOptions.get("num_gpu").getAsInt());
        assertEquals(3, customOptions.get("num_thread").getAsInt());
        assertEquals(256, customOptions.get("num_batch").getAsInt());
        assertEquals(600, customOptions.get("num_predict").getAsInt());

        assertThrows(IllegalArgumentException.class, () -> new OllamaModelClient(baseUrl, 0));
        assertThrows(IllegalArgumentException.class, () -> new OllamaModelClient(baseUrl, -512));
    }

    @Test
    void unloadsModelWithKeepAliveZero() throws IOException {
        client.unloadModel("ministral-3:3b");

        JsonObject sentPayload = JsonParser.parseString(lastChatRequestBody.get()).getAsJsonObject();
        assertEquals("ministral-3:3b", sentPayload.get("model").getAsString());
        assertEquals(0, sentPayload.get("keep_alive").getAsInt());
        assertEquals(0, sentPayload.getAsJsonArray("messages").size());
    }

    @Test
    void stopsStreamingMidReplyWhenCancelledAndReturnsPartialText() throws IOException {
        CancellationToken cancellation = new CancellationToken();
        List<String> tokens = new ArrayList<>();

        String partial = client.chat("mistral", List.of(ChatMessage.of(Role.USER, "Hi")), piece -> {
            tokens.add(piece);
            cancellation.cancel();
        }, cancellation);

        assertTrue(cancellation.isCancelled());
        assertEquals("Hello ", partial);
        assertEquals(List.of("Hello "), tokens);
    }

    @Test
    void sendsToolDefinitionsParsesToolCallsAndCapturesMetrics() throws IOException {
        JsonObject schema = new JsonObject();
        schema.addProperty("type", "object");
        ToolDefinition readTool = new ToolDefinition("read_file", "Read a file", schema);

        assertTrue(client.isModelLoaded("mistral"));
        assertFalse(client.isModelLoaded("llama3.2:3b"));

        List<String> events = new ArrayList<>();
        InferenceObserver observer = new InferenceObserver() {
            @Override
            public void onSendingPayload(int payloadBytes, int messageCount, int toolCount) {
                events.add("send:" + toolCount);
            }

            @Override
            public void onProcessingPrompt(boolean modelWarmInMemory) {
                events.add("proc:" + (modelWarmInMemory ? "warm" : "cold"));
            }

            @Override
            public void onToolCallRequested(String toolName) {
                events.add("tool:" + toolName);
            }
        };

        ChatTurnResult result = client.chatWithTools(
                "mistral",
                List.of(ChatMessage.of(Role.USER, "Inspect README")),
                List.of(readTool),
                null,
                observer,
                CancellationToken.none());

        assertTrue(result.hasToolCalls());
        assertEquals(List.of("send:1", "proc:warm", "tool:read_file"), events);
        assertEquals("read_file", result.toolCalls().get(0).name());
        assertEquals("README.md", result.toolCalls().get(0).arg("path"));
        assertEquals(120, result.metrics().promptTokens());
        assertEquals(18, result.metrics().outputTokens());
        assertTrue(result.metrics().outputTokensPerSecond() > 10.0);

        JsonObject sentPayload = JsonParser.parseString(lastChatRequestBody.get()).getAsJsonObject();
        assertTrue(sentPayload.has("tools"));
        assertEquals(0.3, sentPayload.getAsJsonObject("options").get("temperature").getAsDouble());
    }

    private static void sendResponse(com.sun.net.httpserver.HttpExchange exchange, int status, String body)
            throws IOException {
        byte[] bytes = body.getBytes(StandardCharsets.UTF_8);
        exchange.getResponseHeaders().add("Content-Type", "application/json");
        exchange.sendResponseHeaders(status, bytes.length);
        try (OutputStream out = exchange.getResponseBody()) {
            out.write(bytes);
        }
    }
}
