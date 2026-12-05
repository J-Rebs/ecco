package com.ecco.runtime;

import com.ecco.model.ChatMessage;
import com.ecco.model.ModelClient;
import org.junit.jupiter.api.Test;

import java.io.PrintWriter;
import java.io.StringWriter;
import java.time.Duration;
import java.util.List;
import java.util.function.Consumer;

import static org.junit.jupiter.api.Assertions.assertEquals;
import static org.junit.jupiter.api.Assertions.assertFalse;
import static org.junit.jupiter.api.Assertions.assertTrue;

class OllamaLocalRuntimeTest {

    @Test
    void identifiesLocalEndpointsAndExtractsHostPort() {
        assertTrue(OllamaLocalRuntime.isLocalEndpoint("http://localhost:11434"));
        assertTrue(OllamaLocalRuntime.isLocalEndpoint("http://127.0.0.1:11434"));
        assertFalse(OllamaLocalRuntime.isLocalEndpoint("https://api.mistral.ai/v1"));

        assertEquals("localhost:11434", OllamaLocalRuntime.extractHostPort("http://localhost:11434"));
        assertEquals("127.0.0.1:11435", OllamaLocalRuntime.extractHostPort("http://127.0.0.1:11435"));
    }

    @Test
    void reusesAlreadyRunningServerAndSkipsRemoteEndpoints() {
        PrintWriter out = new PrintWriter(new StringWriter());
        try (OllamaLocalRuntime runtime = new OllamaLocalRuntime(
                List.of("false"), null, Duration.ofSeconds(1))) {
            assertTrue(runtime.ensureRunning(stubClient("ollama", "http://localhost:11434", true), out));
            assertFalse(runtime.isManagedProcessRunning());

            assertFalse(runtime.ensureRunning(stubClient("ollama", "https://remote.example:11434", false), out));
            assertFalse(runtime.isManagedProcessRunning());
        }
    }

    private static ModelClient stubClient(String provider, String endpoint, boolean reachable) {
        return new ModelClient() {
            @Override
            public String providerName() {
                return provider;
            }

            @Override
            public String endpoint() {
                return endpoint;
            }

            @Override
            public String connectionHint() {
                return "";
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
                return List.of();
            }

            @Override
            public boolean isModelAvailable(String modelName) {
                return true;
            }

            @Override
            public void pullModel(String modelName, Consumer<PullProgress> progressConsumer) {
            }

            @Override
            public String chat(String modelName, List<ChatMessage> messages, Consumer<String> tokenConsumer) {
                return "";
            }
        };
    }
}
