package com.ecco.model.profile;

/**
 * Strategy interface encapsulating model-family-specific local runtime tuning.
 *
 * <p>To optimize Ecco for another local model family in the future (for example,
 * Gemma, Llama, or Qwen), implement this interface and register it in
 * {@link ModelProfileRegistry}. No changes are needed in the CLI loop,
 * session memory, or plain-text storage.
 */
public interface ModelProfile {

    /**
     * Short identifier for this profile (e.g., {@code "mistral-local"}, {@code "default"}).
     */
    String profileName();

    /**
     * Returns true if this profile should tune requests for the given model name.
     */
    boolean matches(String modelName);

    /**
     * Default model tag recommended by this profile when no model is specified.
     */
    String recommendedModel();

    /**
     * Computes hardware-aware inference options for this model family.
     */
    ModelInferenceOptions inferenceOptions(HardwareProfile hardware);

    /**
     * Computes hardware-aware inference options tailored to a specific model tag
     * (for example, allowing light partial Metal GPU offload on a 3B model while
     * keeping a 7B model strictly on CPU {@code mmap} on an 8 GB Mac).
     */
    default ModelInferenceOptions inferenceOptions(String modelName, HardwareProfile hardware) {
        return inferenceOptions(hardware);
    }

    /**
     * Recommended session-memory token budget that stays comfortably inside
     * {@code options.numCtx()}, reserving headroom for both native tool JSON
     * schemas (~400 tokens) and the model's reply (~512 tokens) so Ollama does
     * not silently truncate mid-response.
     */
    default int recommendedMaxMemoryTokens(ModelInferenceOptions options) {
        int ctx = options.numCtx() != null ? options.numCtx() : 2048;
        int reserve = Math.min(912, ctx / 2);
        return Math.max(256, ctx - reserve);
    }

    /**
     * Concise human-readable description of the active tuning for display in the CLI.
     */
    default String describe(HardwareProfile hardware, ModelInferenceOptions resolvedOptions) {
        return profileName() + " [" + resolvedOptions.summary() + "]";
    }
}
