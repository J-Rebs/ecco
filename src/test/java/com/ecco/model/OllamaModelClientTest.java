package com.ecco.model;

import com.ecco.model.ChatMessage.Role;
import com.ecco.model.ModelClient.PullProgress;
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

import static org.junit.jupiter.api.Assertions.assertEquals;
import static org.junit.jupiter.api.Assertions.assertFalse;
import static org.junit.jupiter.api.Assertions.assertTrue;

class OllamaModelClientTest {

    private HttpServer server;
    private OllamaModelClient client;

    @BeforeEach
    void setUp() throws IOException {
        server = HttpServer.create(new InetSocketAddress("127.0.0.1", 0), 0);

        server.createContext("/api/tags", exchange -> {
            String body = "{\"models\":[{\"name\":\"mistral:latest\"},{\"name\":\"llama3.2:3b\"}]}";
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
            String body = """
                    {"message":{"role":"assistant","content":"Hello "},"done":false}
                    {"message":{"role":"assistant","content":"from Mistral!"},"done":false}
                    {"message":{"role":"assistant","content":""},"done":true}
                    """;
            sendResponse(exchange, 200, body);
        });

        server.start();
        String baseUrl = "http://127.0.0.1:" + server.getAddress().getPort();
        client = new OllamaModelClient(baseUrl);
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
