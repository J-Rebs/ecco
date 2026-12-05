package com.ecco.model.profile;

/**
 * Neutral fallback {@link ModelProfile} used for any model that does not have a
 * dedicated family profile registered in {@link ModelProfileRegistry}.
 *
 * <p>Applies a conservative context window cap ({@code num_ctx=2048}) and
 * memory-mapping ({@code use_mmap=true}) without forcing CPU-only execution,
 * so smaller models (e.g., {@code gemma3:1b} or {@code qwen2.5:1.5b}) can still
 * use full GPU acceleration out of the box.
 */
public final class DefaultModelProfile implements ModelProfile {

    public static final String PROFILE_NAME = "default";
    public static final int DEFAULT_NUM_CTX = 2048;

    @Override
    public String profileName() {
        return PROFILE_NAME;
    }

    @Override
    public boolean matches(String modelName) {
        return true;
    }

    @Override
    public String recommendedModel() {
        return MistralLocalProfile.RECOMMENDED_MODEL;
    }

    @Override
    public ModelInferenceOptions inferenceOptions(HardwareProfile hardware) {
        int numCtx = hardware.isConstrainedMemory() ? DEFAULT_NUM_CTX : 4096;
        return new ModelInferenceOptions(
                numCtx,
                null,
                null,
                null,
                hardware.isConstrainedMemory() ? true : null,
                true,
                "5m");
    }
}
