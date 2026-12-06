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

    /**
     * Sends conversation messages to the model with cooperative cancellation
     * support so a streaming reply can be interrupted mid-response.
     */
    default String chat(
            String modelName,
            List<ChatMessage> messages,
            Consumer<String> tokenConsumer,
            CancellationToken cancellationToken) throws IOException {
        return chat(modelName, messages, tokenConsumer);
    }

    /**
     * Sends conversation messages along with optional tool definitions, returning
     * streamed text, any requested tool calls, and backend timing metrics.
     */
    default ChatTurnResult chatWithTools(
            String modelName,
            List<ChatMessage> messages,
            List<ToolDefinition> tools,
            Consumer<String> tokenConsumer,
            CancellationToken cancellationToken) throws IOException {
        String text = chat(modelName, messages, tokenConsumer, cancellationToken);
        return new ChatTurnResult(text, List.of(), ChatMetrics.empty());
    }

    /**
     * Sends conversation messages with optional tool definitions and a real-time
     * {@link InferenceObserver} for stage-by-stage terminal visualization.
     */
    default ChatTurnResult chatWithTools(
            String modelName,
            List<ChatMessage> messages,
            List<ToolDefinition> tools,
            Consumer<String> tokenConsumer,
            InferenceObserver observer,
            CancellationToken cancellationToken) throws IOException {
        InferenceObserver obs = observer == null ? InferenceObserver.NOOP : observer;
        obs.onSendingPayload(0, messages == null ? 0 : messages.size(), tools == null ? 0 : tools.size());
        obs.onProcessingPrompt(isModelLoaded(modelName));
        Consumer<String> wrappedConsumer = piece -> {
            obs.onReplyChunk(piece);
            if (tokenConsumer != null) {
                tokenConsumer.accept(piece);
            }
        };
        return chatWithTools(modelName, messages, tools, wrappedConsumer, cancellationToken);
    }

    /**
     * Returns {@code true} if {@code modelName} is currently warm in runtime
     * memory/VRAM (or if the backend does not expose residency state).
     */
    default boolean isModelLoaded(String modelName) {
        return true;
    }

    /**
     * Configured maximum output tokens per reply for {@code modelName} (used to
     * scale reply progress bars accurately).
     */
    default int replyTokenBudget(String modelName) {
        return 600;
    }

    /**
     * Returns a view of this client configured with a higher/custom maximum reply
     * token budget (for example, when {@code /forge} drafts a full Java source
     * file). Providers that do not support per-call overrides return {@code this}.
     */
    default ModelClient withReplyBudget(int maxReplyTokens) {
        return this;
    }

    /**
     * Releases the given model from local memory if supported by the backend.
     * Remote or stateless providers can leave this as a no-op.
     */
    default void unloadModel(String modelName) throws IOException {
        // Default no-op for providers that do not manage local model memory.
    }

    /**
     * Returns a concise description of any active runtime tuning profile for
     * {@code modelName}, or an empty string if none applies.
     */
    default String tuningDescription(String modelName) {
        return "";
    }

    /**
     * Optional token-budget hint for {@code SessionMemory} aligned with this
     * backend's active context window for {@code modelName}, or {@code -1} if
     * the backend has no preference.
     */
    default int recommendedMaxMemoryTokens(String modelName) {
        return -1;
    }
}
