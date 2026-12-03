package com.ecco.model;

import java.io.IOException;
import java.util.List;
import java.util.function.Consumer;

/**
 * Abstraction over a local or remote LLM runtime.
 *
 * <p>To add a new model backend, implement this interface and register it in
 * {@link ModelClientFactory}. The CLI, session memory, and storage layers do
 * not depend on any provider-specific types.
 */
public interface ModelClient {

    record PullProgress(String status, long completed, long total) {
        public int percent() {
            if (total <= 0) {
                return -1;
            }
            return (int) Math.min(100, (completed * 100) / total);
        }
    }

    /**
     * Short human-readable provider name (e.g., "ollama", "openai-compatible").
     */
    String providerName();

    /**
     * Endpoint URL this client connects to.
     */
    String endpoint();

    /**
     * Concise hint shown if the server cannot be reached.
     */
    String connectionHint();

    /**
     * Whether this provider supports pulling/downloading models on demand.
     */
    boolean supportsPull();

    /**
     * Returns true if the backing model server responds to a reachability check.
     */
    boolean isServerReachable();

    /**
     * Lists the names of models currently available from this provider.
     */
    List<String> listModels() throws IOException;

    /**
     * Returns true if the requested model is already available to use.
     */
    boolean isModelAvailable(String modelName) throws IOException;

    /**
     * Pulls (downloads) a model, reporting progress updates until complete.
     */
    void pullModel(String modelName, Consumer<PullProgress> progressConsumer) throws IOException;

    /**
     * Sends conversation messages to the model and streams output chunks to
     * {@code tokenConsumer}, returning the complete assistant reply.
     */
    String chat(String modelName, List<ChatMessage> messages, Consumer<String> tokenConsumer) throws IOException;
}
