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
import java.util.concurrent.CancellationException;
import java.util.concurrent.CompletableFuture;
import java.util.concurrent.ExecutionException;
import java.util.function.Consumer;

/**
 * {@link ModelClient} implementation for any OpenAI-compatible HTTP API.
 *
 * <p>Works with local servers like llama.cpp ({@code llama-server}), LM Studio,
 * vLLM, LocalAI, and hosted endpoints like Mistral API by pointing {@code --host}
 * at the server base URL (e.g. {@code http://localhost:8080/v1} or
 * {@code http://localhost:8080}).
 */
public class OpenAiCompatibleModelClient implements ModelClient {

    private static final Duration CONNECT_TIMEOUT = Duration.ofSeconds(5);
    private static final Duration MODELS_TIMEOUT = Duration.ofSeconds(10);

    private final String baseUrl;
    private final String apiKey;
    private final HttpClient httpClient;
    private final Gson gson = new Gson();

    public OpenAiCompatibleModelClient(String baseUrl, String apiKey) {
        this(baseUrl, apiKey, HttpClient.newBuilder()
                .connectTimeout(CONNECT_TIMEOUT)
                .build());
    }

    public OpenAiCompatibleModelClient(String baseUrl, String apiKey, HttpClient httpClient) {
        Objects.requireNonNull(baseUrl, "baseUrl must not be null");
        String normalized = baseUrl.endsWith("/") ? baseUrl.substring(0, baseUrl.length() - 1) : baseUrl;
        this.baseUrl = normalized.endsWith("/v1") ? normalized : normalized + "/v1";
        this.apiKey = (apiKey == null || apiKey.isBlank()) ? null : apiKey.trim();
        this.httpClient = Objects.requireNonNull(httpClient, "httpClient must not be null");
    }

    @Override
    public String providerName() {
        return "openai-compatible";
    }

    @Override
    public String endpoint() {
        return baseUrl;
    }

    @Override
    public String connectionHint() {
        return "Ensure your OpenAI-compatible server (e.g., llama-server, LM Studio, vLLM) is running at "
                + baseUrl + ".";
    }

    @Override
    public boolean supportsPull() {
        return false;
    }

    @Override
    public boolean isServerReachable() {
        try {
            HttpRequest request = requestBuilder("/models")
                    .timeout(MODELS_TIMEOUT)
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
        HttpRequest request = requestBuilder("/models")
                .timeout(MODELS_TIMEOUT)
                .GET()
                .build();

        HttpResponse<String> response = send(request, HttpResponse.BodyHandlers.ofString(StandardCharsets.UTF_8));
        ensureSuccess(response.statusCode(), response.body(), "list models");

        JsonObject root = JsonParser.parseString(response.body()).getAsJsonObject();
        List<String> names = new ArrayList<>();
        if (root.has("data") && root.get("data").isJsonArray()) {
            for (JsonElement element : root.getAsJsonArray("data")) {
                JsonObject obj = element.getAsJsonObject();
                if (obj.has("id")) {
                    names.add(obj.get("id").getAsString());
                }
            }
        }
        return names;
    }

    @Override
    public boolean isModelAvailable(String modelName) throws IOException {
        List<String> models = listModels();
        if (models.isEmpty()) {
            // Some lightweight local servers (like llama-server) serve one loaded model
            // without requiring exact ID matching in /v1/models.
            return true;
        }
        for (String id : models) {
            if (id.equalsIgnoreCase(modelName.trim())) {
                return true;
            }
        }
        return false;
    }

    @Override
    public void pullModel(String modelName, Consumer<PullProgress> progressConsumer) throws IOException {
        throw new IOException("Provider '" + providerName()
                + "' does not support pulling models over HTTP. Load '" + modelName + "' on your server first.");
    }

    @Override
    public String chat(String modelName, List<ChatMessage> messages, Consumer<String> tokenConsumer)
            throws IOException {
        return chat(modelName, messages, tokenConsumer, CancellationToken.none());
    }

    @Override
    public String chat(
            String modelName,
            List<ChatMessage> messages,
            Consumer<String> tokenConsumer,
            CancellationToken cancellationToken)
            throws IOException {
        CancellationToken token = cancellationToken == null ? CancellationToken.none() : cancellationToken;
        if (token.isCancelled()) {
            return "";
        }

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

        HttpRequest request = requestBuilder("/chat/completions")
                .header("Content-Type", "application/json")
                .POST(HttpRequest.BodyPublishers.ofString(gson.toJson(payload), StandardCharsets.UTF_8))
                .build();

        HttpResponse<InputStream> response = sendCancellable(request, token);
        if (response == null) {
            return "";
        }
        if (response.statusCode() < 200 || response.statusCode() >= 300) {
            String errorBody = readAll(response.body());
            ensureSuccess(response.statusCode(), errorBody, "chat with model '" + modelName + "'");
        }

        InputStream bodyStream = response.body();
        token.onCancel(() -> closeQuietly(bodyStream));

        StringBuilder fullReply = new StringBuilder();
        try (BufferedReader reader = new BufferedReader(
                new InputStreamReader(bodyStream, StandardCharsets.UTF_8))) {
            String line;
            while (!token.isCancelled() && (line = reader.readLine()) != null) {
                if (line.isBlank() || !line.startsWith("data:")) {
                    continue;
                }
                String data = line.substring("data:".length()).trim();
                if (data.equals("[DONE]")) {
                    break;
                }
                JsonObject chunk = JsonParser.parseString(data).getAsJsonObject();
                if (chunk.has("error") && !chunk.get("error").isJsonNull()) {
                    throw new IOException("Chat API error: " + chunk.get("error"));
                }
                if (chunk.has("choices") && chunk.get("choices").isJsonArray()) {
                    JsonArray choices = chunk.getAsJsonArray("choices");
                    if (!choices.isEmpty()) {
                        JsonObject first = choices.get(0).getAsJsonObject();
                        if (first.has("delta") && first.get("delta").isJsonObject()) {
                            JsonObject delta = first.getAsJsonObject("delta");
                            if (delta.has("content") && !delta.get("content").isJsonNull()) {
                                String piece = delta.get("content").getAsString();
                                fullReply.append(piece);
                                if (tokenConsumer != null && !piece.isEmpty()) {
                                    tokenConsumer.accept(piece);
                                }
                            }
                        }
                    }
                }
            }
        } catch (IOException e) {
            if (token.isCancelled()) {
                return fullReply.toString();
            }
            throw e;
        }
        return fullReply.toString();
    }

    private HttpRequest.Builder requestBuilder(String path) {
        HttpRequest.Builder builder = HttpRequest.newBuilder().uri(URI.create(baseUrl + path));
        if (apiKey != null) {
            builder.header("Authorization", "Bearer " + apiKey);
        }
        return builder;
    }

    private HttpResponse<InputStream> sendCancellable(HttpRequest request, CancellationToken token)
            throws IOException {
        CompletableFuture<HttpResponse<InputStream>> future =
                httpClient.sendAsync(request, HttpResponse.BodyHandlers.ofInputStream());
        token.onCancel(() -> future.cancel(true));
        try {
            return future.get();
        } catch (CancellationException e) {
            return null;
        } catch (InterruptedException e) {
            future.cancel(true);
            if (token.isCancelled()) {
                return null;
            }
            Thread.currentThread().interrupt();
            throw new IOException("HTTP request interrupted", e);
        } catch (ExecutionException e) {
            if (token.isCancelled()) {
                return null;
            }
            if (e.getCause() instanceof IOException ioe) {
                throw ioe;
            }
            throw new IOException("HTTP request failed: " + e.getCause(), e.getCause());
        }
    }

    private static void closeQuietly(InputStream in) {
        try {
            in.close();
        } catch (IOException ignored) {
            // Stream closed during cancellation.
        }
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
