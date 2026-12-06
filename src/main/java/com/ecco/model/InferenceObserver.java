package com.ecco.model;

/**
 * Real-time lifecycle observer for a single model turn so terminal UI can show
 * clearly whether Ecco is:
 * <ol>
 *   <li><b>Sending</b> prompt &amp; tool tokens to the runtime,</li>
 *   <li><b>Loading</b> cold model weights into RAM/GPU (when not already resident),</li>
 *   <li><b>Processing</b> (prefilling) input tokens into the KV attention cache, or</li>
 *   <li><b>Writing</b> reply tokens (or requesting a tool call).</li>
 * </ol>
 */
public interface InferenceObserver {

    InferenceObserver NOOP = new InferenceObserver() {};

    /**
     * Fired right as Ecco serializes and dispatches the chat payload.
     *
     * @param payloadBytes UTF-8 JSON request size in bytes
     * @param messageCount number of chat messages included
     * @param toolCount    number of routed tool schemas attached
     */
    default void onSendingPayload(int payloadBytes, int messageCount, int toolCount) {}

    /**
     * Fired once the payload is handed to the local runtime and prompt processing
     * (plus cold weight loading if {@code !modelWarmInMemory}) begins.
     */
    default void onProcessingPrompt(boolean modelWarmInMemory) {}

    /**
     * Fired during a cold start at the exact moment {@code /api/ps} confirms the
     * model weights have finished loading into RAM/GPU and prompt prefill begins.
     */
    default void onModelLoaded() {}

    /**
     * Fired on each streamed assistant text piece during reply generation.
     */
    default void onReplyChunk(String piece) {}

    /**
     * Fired when the model emits a structured tool call in the stream.
     */
    default void onToolCallRequested(String toolName) {}
}
