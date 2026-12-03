package com.ecco.model;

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

    private static final Map<String, ProviderBuilder> REGISTRY = new LinkedHashMap<>();

    static {
        REGISTRY.put(PROVIDER_OLLAMA, (host, apiKey) -> new OllamaModelClient(host));
        REGISTRY.put(PROVIDER_OPENAI_COMPATIBLE, OpenAiCompatibleModelClient::new);
    }

    private ModelClientFactory() {
    }

    public static void register(String providerName, ProviderBuilder builder) {
        Objects.requireNonNull(providerName, "providerName must not be null");
        Objects.requireNonNull(builder, "builder must not be null");
        REGISTRY.put(providerName.trim().toLowerCase(), builder);
    }

    public static ModelClient create(String providerName, String host, String apiKey) {
        String key = normalizeProvider(providerName);
        ProviderBuilder builder = REGISTRY.get(key);
        if (builder == null) {
            throw new IllegalArgumentException(
                    "Unknown provider '" + providerName + "'. Supported providers: "
                            + String.join(", ", supportedProviders()));
        }
        String resolvedHost = (host == null || host.isBlank()) ? defaultHostFor(key) : host.trim();
        return builder.build(resolvedHost, apiKey);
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
