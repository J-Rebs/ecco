package com.ecco.model;

import com.ecco.model.ChatMessage.Role;
import com.sun.net.httpserver.HttpServer;
import org.junit.jupiter.api.AfterEach;
import org.junit.jupiter.api.BeforeEach;
import org.junit.jupiter.api.Test;

import java.io.IOException;
import java.io.OutputStream;
import java.net.InetSocketAddress;
import java.nio.charset.StandardCharsets;
import java.util.ArrayList;
import java.util.List;
import java.util.concurrent.atomic.AtomicReference;

import static org.junit.jupiter.api.Assertions.assertEquals;
import static org.junit.jupiter.api.Assertions.assertFalse;
import static org.junit.jupiter.api.Assertions.assertTrue;

class OpenAiCompatibleModelClientTest {

    private HttpServer server;
    private OpenAiCompatibleModelClient client;
    private final AtomicReference<String> lastAuthHeader = new AtomicReference<>();

    @BeforeEach
    void setUp() throws IOException {
        server = HttpServer.create(new InetSocketAddress("127.0.0.1", 0), 0);

        server.createContext("/v1/models", exchange -> {
            lastAuthHeader.set(exchange.getRequestHeaders().getFirst("Authorization"));
            String body = "{\"data\":[{\"id\":\"mistral-small\"},{\"id\":\"qwen2.5-7b\"}]}";
            sendResponse(exchange, 200, "application/json", body);
        });

        server.createContext("/v1/chat/completions", exchange -> {
            lastAuthHeader.set(exchange.getRequestHeaders().getFirst("Authorization"));
            String sse = """
                    data: {"choices":[{"delta":{"content":"Hi "}}]}

                    data: {"choices":[{"delta":{"content":"there!"}}]}

                    data: [DONE]
                    """;
            sendResponse(exchange, 200, "text/event-stream", sse);
        });

        server.start();
        String baseUrl = "http://127.0.0.1:" + server.getAddress().getPort();
        client = new OpenAiCompatibleModelClient(baseUrl, "test-secret");
    }

    @AfterEach
    void tearDown() {
        server.stop(0);
    }

    @Test
    void listsModelsAndChecksAvailabilityWithAuthHeader() throws IOException {
        assertTrue(client.isServerReachable());
        assertFalse(client.supportsPull());
        assertTrue(client.isModelAvailable("mistral-small"));
        assertFalse(client.isModelAvailable("unknown-model"));
        assertEquals("Bearer test-secret", lastAuthHeader.get());
    }

    @Test
    void streamsSseChatCompletionTokens() throws IOException {
        List<String> tokens = new ArrayList<>();
        String reply = client.chat("mistral-small", List.of(ChatMessage.of(Role.USER, "Hey")), tokens::add);

        assertEquals("Hi there!", reply);
        assertEquals(List.of("Hi ", "there!"), tokens);
        assertEquals("Bearer test-secret", lastAuthHeader.get());
    }

    private static void sendResponse(
            com.sun.net.httpserver.HttpExchange exchange, int status, String contentType, String body)
            throws IOException {
        byte[] bytes = body.getBytes(StandardCharsets.UTF_8);
        exchange.getResponseHeaders().add("Content-Type", contentType);
        exchange.sendResponseHeaders(status, bytes.length);
        try (OutputStream out = exchange.getResponseBody()) {
            out.write(bytes);
        }
    }
}
