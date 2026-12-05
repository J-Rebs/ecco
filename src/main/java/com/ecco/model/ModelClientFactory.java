package com.ecco.model;

import com.ecco.model.profile.ModelInferenceOptions;

import java.util.Collections;
import java.util.LinkedHashMap;
import java.util.Map;
import java.util.Objects;
import java.util.Set;

/**
 * Registry and factory for creating {@link ModelClient} implementations by provider name.
 *
 * <p>Built-in providers:
 * <ul>
 *   <li>{@code ollama} — Local Ollama server (default {@code http://localhost:11434})</li>
 *   <li>{@code openai-compatible} — Any OpenAI-compatible server such as llama-server,
 *       LM Studio, vLLM, or Mistral API (default {@code http://localhost:8080/v1})</li>
 * </ul>
 *
 * <p>To add another provider in the future, implement {@link ModelClient} and
 * register a builder here.
 */
public final class ModelClientFactory {

    public static final String PROVIDER_OLLAMA = "ollama";
    public static final String PROVIDER_OPENAI_COMPATIBLE = "openai-compatible";

    @FunctionalInterface
    public interface ProviderBuilder {
        ModelClient build(String host, String apiKey);
    }

    @FunctionalInterface
    private interface InternalProviderBuilder {
        ModelClient build(String host, String apiKey, ModelInferenceOptions inferenceOverrides);
    }

    private static final Map<String, InternalProviderBuilder> REGISTRY = new LinkedHashMap<>();

    static {
        REGISTRY.put(PROVIDER_OLLAMA, (host, apiKey, inferenceOverrides) ->
                new OllamaModelClient(host, inferenceOverrides));
        REGISTRY.put(PROVIDER_OPENAI_COMPATIBLE, (host, apiKey, inferenceOverrides) ->
                new OpenAiCompatibleModelClient(host, apiKey));
    }

    private ModelClientFactory() {
    }

    public static void register(String providerName, ProviderBuilder builder) {
        Objects.requireNonNull(providerName, "providerName must not be null");
        Objects.requireNonNull(builder, "builder must not be null");
        REGISTRY.put(providerName.trim().toLowerCase(), (host, apiKey, opts) -> builder.build(host, apiKey));
    }

    public static ModelClient create(String providerName, String host, String apiKey) {
        return create(providerName, host, apiKey, ModelInferenceOptions.empty());
    }

    public static ModelClient create(String providerName, String host, String apiKey, Integer numCtx) {
        ModelInferenceOptions overrides = numCtx == null
                ? ModelInferenceOptions.empty()
                : new ModelInferenceOptions(numCtx, null, null, null, null, null, null);
        return create(providerName, host, apiKey, overrides);
    }

    public static ModelClient create(
            String providerName,
            String host,
            String apiKey,
            ModelInferenceOptions inferenceOverrides) {
        String key = normalizeProvider(providerName);
        InternalProviderBuilder builder = REGISTRY.get(key);
        if (builder == null) {
            throw new IllegalArgumentException(
                    "Unknown provider '" + providerName + "'. Supported providers: "
                            + String.join(", ", supportedProviders()));
        }
        String resolvedHost = (host == null || host.isBlank()) ? defaultHostFor(key) : host.trim();
        return builder.build(resolvedHost, apiKey, inferenceOverrides);
    }

    public static String defaultHostFor(String providerName) {
        return switch (normalizeProvider(providerName)) {
            case PROVIDER_OPENAI_COMPATIBLE -> "http://localhost:8080/v1";
            default -> "http://localhost:11434";
        };
    }

    public static Set<String> supportedProviders() {
        return Collections.unmodifiableSet(REGISTRY.keySet());
    }

    private static String normalizeProvider(String providerName) {
        if (providerName == null || providerName.isBlank()) {
            return PROVIDER_OLLAMA;
        }
        String normalized = providerName.trim().toLowerCase();
        if (normalized.equals("openai")) {
            return PROVIDER_OPENAI_COMPATIBLE;
        }
        return normalized;
    }
}
