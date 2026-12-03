package com.ecco.model;

import com.google.gson.Gson;
import com.google.gson.JsonArray;
import com.google.gson.JsonElement;
import com.google.gson.JsonObject;
import com.google.gson.JsonParser;

import java.io.BufferedReader;
import java.io.IOException;
import java.io.InputStream;
import java.io.InputStreamReader;
import java.net.URI;
import java.net.http.HttpClient;
import java.net.http.HttpRequest;
import java.net.http.HttpResponse;
import java.nio.charset.StandardCharsets;
import java.time.Duration;
import java.util.ArrayList;
import java.util.List;
import java.util.Objects;
import java.util.function.Consumer;

/**
 * {@link ModelClient} implementation talking to a local Ollama server over HTTP.
 *
 * <p>Uses Ollama's streaming NDJSON endpoints for pulling models ({@code /api/pull})
 * and running chat completions ({@code /api/chat}).
 */
public class OllamaModelClient implements ModelClient {

    private static final Duration CONNECT_TIMEOUT = Duration.ofSeconds(5);
    private static final Duration TAGS_TIMEOUT = Duration.ofSeconds(10);

    private final String baseUrl;
    private final HttpClient httpClient;
    private final Gson gson = new Gson();

    public OllamaModelClient(String baseUrl) {
        this(baseUrl, HttpClient.newBuilder()
                .connectTimeout(CONNECT_TIMEOUT)
                .build());
    }

    public OllamaModelClient(String baseUrl, HttpClient httpClient) {
        Objects.requireNonNull(baseUrl, "baseUrl must not be null");
        this.baseUrl = baseUrl.endsWith("/") ? baseUrl.substring(0, baseUrl.length() - 1) : baseUrl;
        this.httpClient = Objects.requireNonNull(httpClient, "httpClient must not be null");
    }

    public String baseUrl() {
        return baseUrl;
    }

    @Override
    public String providerName() {
        return "ollama";
    }

    @Override
    public String endpoint() {
        return baseUrl;
    }

    @Override
    public String connectionHint() {
        return "Start Ollama locally (e.g., `ollama serve` or via Docker).";
    }

    @Override
    public boolean supportsPull() {
        return true;
    }

    @Override
    public boolean isServerReachable() {
        try {
            HttpRequest request = HttpRequest.newBuilder()
                    .uri(URI.create(baseUrl + "/api/tags"))
                    .timeout(TAGS_TIMEOUT)
                    .GET()
                    .build();
            HttpResponse<Void> response = httpClient.send(request, HttpResponse.BodyHandlers.discarding());
            return response.statusCode() >= 200 && response.statusCode() < 300;
        } catch (IOException | InterruptedException e) {
            if (e instanceof InterruptedException) {
                Thread.currentThread().interrupt();
            }
            return false;
        }
    }

    @Override
    public List<String> listModels() throws IOException {
        HttpRequest request = HttpRequest.newBuilder()
                .uri(URI.create(baseUrl + "/api/tags"))
                .timeout(TAGS_TIMEOUT)
                .GET()
                .build();

        HttpResponse<String> response = send(request, HttpResponse.BodyHandlers.ofString(StandardCharsets.UTF_8));
        ensureSuccess(response.statusCode(), response.body(), "list models");

        JsonObject root = JsonParser.parseString(response.body()).getAsJsonObject();
        List<String> names = new ArrayList<>();
        if (root.has("models") && root.get("models").isJsonArray()) {
            for (JsonElement element : root.getAsJsonArray("models")) {
                JsonObject obj = element.getAsJsonObject();
                if (obj.has("name")) {
                    names.add(obj.get("name").getAsString());
                }
            }
        }
        return names;
    }

    @Override
    public boolean isModelAvailable(String modelName) throws IOException {
        String target = normalizeModelName(modelName);
        for (String installed : listModels()) {
            if (normalizeModelName(installed).equalsIgnoreCase(target)) {
                return true;
            }
        }
        return false;
    }

    @Override
    public void pullModel(String modelName, Consumer<PullProgress> progressConsumer) throws IOException {
        JsonObject payload = new JsonObject();
        payload.addProperty("name", modelName);
        payload.addProperty("stream", true);

        HttpRequest request = HttpRequest.newBuilder()
                .uri(URI.create(baseUrl + "/api/pull"))
                .header("Content-Type", "application/json")
                .POST(HttpRequest.BodyPublishers.ofString(gson.toJson(payload), StandardCharsets.UTF_8))
                .build();

        HttpResponse<InputStream> response = send(request, HttpResponse.BodyHandlers.ofInputStream());
        if (response.statusCode() < 200 || response.statusCode() >= 300) {
            String errorBody = readAll(response.body());
            ensureSuccess(response.statusCode(), errorBody, "pull model '" + modelName + "'");
        }

        try (BufferedReader reader = new BufferedReader(
                new InputStreamReader(response.body(), StandardCharsets.UTF_8))) {
            String line;
            while ((line = reader.readLine()) != null) {
                if (line.isBlank()) {
                    continue;
                }
                JsonObject chunk = JsonParser.parseString(line).getAsJsonObject();
                if (chunk.has("error")) {
                    throw new IOException("Ollama pull error: " + chunk.get("error").getAsString());
                }
                String status = chunk.has("status") ? chunk.get("status").getAsString() : "";
                long completed = chunk.has("completed") ? chunk.get("completed").getAsLong() : 0L;
                long total = chunk.has("total") ? chunk.get("total").getAsLong() : 0L;
                if (progressConsumer != null) {
                    progressConsumer.accept(new PullProgress(status, completed, total));
                }
            }
        }
    }

    @Override
    public String chat(String modelName, List<ChatMessage> messages, Consumer<String> tokenConsumer)
            throws IOException {
        JsonObject payload = new JsonObject();
        payload.addProperty("model", modelName);
        payload.addProperty("stream", true);

        JsonArray messageArray = new JsonArray();
        for (ChatMessage msg : messages) {
            JsonObject msgObj = new JsonObject();
            msgObj.addProperty("role", msg.role().apiValue());
            msgObj.addProperty("content", msg.content());
            messageArray.add(msgObj);
        }
        payload.add("messages", messageArray);

        HttpRequest request = HttpRequest.newBuilder()
                .uri(URI.create(baseUrl + "/api/chat"))
                .header("Content-Type", "application/json")
                .POST(HttpRequest.BodyPublishers.ofString(gson.toJson(payload), StandardCharsets.UTF_8))
                .build();

        HttpResponse<InputStream> response = send(request, HttpResponse.BodyHandlers.ofInputStream());
        if (response.statusCode() < 200 || response.statusCode() >= 300) {
            String errorBody = readAll(response.body());
            ensureSuccess(response.statusCode(), errorBody, "chat with model '" + modelName + "'");
        }

        StringBuilder fullReply = new StringBuilder();
        try (BufferedReader reader = new BufferedReader(
                new InputStreamReader(response.body(), StandardCharsets.UTF_8))) {
            String line;
            while ((line = reader.readLine()) != null) {
                if (line.isBlank()) {
                    continue;
                }
                JsonObject chunk = JsonParser.parseString(line).getAsJsonObject();
                if (chunk.has("error")) {
                    throw new IOException("Ollama chat error: " + chunk.get("error").getAsString());
                }
                if (chunk.has("message") && chunk.get("message").isJsonObject()) {
                    JsonObject msg = chunk.getAsJsonObject("message");
                    if (msg.has("content") && !msg.get("content").isJsonNull()) {
                        String token = msg.get("content").getAsString();
                        fullReply.append(token);
                        if (tokenConsumer != null && !token.isEmpty()) {
                            tokenConsumer.accept(token);
                        }
                    }
                }
                if (chunk.has("done") && chunk.get("done").getAsBoolean()) {
                    break;
                }
            }
        }
        return fullReply.toString();
    }

    static String normalizeModelName(String modelName) {
        String trimmed = modelName.trim();
        return trimmed.contains(":") ? trimmed : trimmed + ":latest";
    }

    private <T> HttpResponse<T> send(HttpRequest request, HttpResponse.BodyHandler<T> bodyHandler)
            throws IOException {
        try {
            return httpClient.send(request, bodyHandler);
        } catch (InterruptedException e) {
            Thread.currentThread().interrupt();
            throw new IOException("HTTP request interrupted", e);
        }
    }

    private static void ensureSuccess(int statusCode, String body, String action) throws IOException {
        if (statusCode < 200 || statusCode >= 300) {
            throw new IOException("Failed to " + action + " (HTTP " + statusCode + "): " + body);
        }
    }

    private static String readAll(InputStream in) throws IOException {
        try (in) {
            return new String(in.readAllBytes(), StandardCharsets.UTF_8);
        }
    }
}
