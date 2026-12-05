package com.ecco.model.profile;

import org.junit.jupiter.api.Test;

import static org.junit.jupiter.api.Assertions.assertEquals;
import static org.junit.jupiter.api.Assertions.assertFalse;
import static org.junit.jupiter.api.Assertions.assertNull;
import static org.junit.jupiter.api.Assertions.assertThrows;
import static org.junit.jupiter.api.Assertions.assertTrue;

class ModelProfileTest {

    private static final HardwareProfile MAC_M2_8GB =
            new HardwareProfile(8L * HardwareProfile.BYTES_PER_GIB, 8, true);
    private static final HardwareProfile MAC_16GB =
            new HardwareProfile(16L * HardwareProfile.BYTES_PER_GIB, 10, true);
    private static final HardwareProfile WORKSTATION_32GB =
            new HardwareProfile(32L * HardwareProfile.BYTES_PER_GIB, 12, false);

    @Test
    void mistralProfileMatchesOfficialAndHuggingFaceMistralModelsOnly() {
        MistralLocalProfile profile = new MistralLocalProfile();

        assertTrue(profile.matches("hf.co/mistralai/Ministral-3-3B-Instruct-2512-GGUF:Q4_K_M"));
        assertTrue(profile.matches("ministral-3:3b"));
        assertTrue(profile.matches("mistral"));
        assertTrue(profile.matches("mistral:latest"));
        assertTrue(profile.matches("hf.co/bartowski/Mistral-7B-Instruct-v0.3-GGUF:IQ3_XS"));

        assertFalse(profile.matches("gemma3:1b"));
        assertFalse(profile.matches("llama3.2:1b"));
        assertFalse(profile.matches(""));
        assertFalse(profile.matches(null));
    }

    @Test
    void mistralProfileAppliesAntiFreezeTuningOn8GbMacAndScalesUpOnLargerMachines() {
        MistralLocalProfile profile = new MistralLocalProfile();

        // 7B Mistral stays strictly on CPU mmap (num_gpu=0, num_ctx=2048) on 8 GB Macs.
        ModelInferenceOptions mistral7bOn8Gb = profile.inferenceOptions("mistral", MAC_M2_8GB);
        assertEquals(2048, mistral7bOn8Gb.numCtx());
        assertEquals(0, mistral7bOn8Gb.numGpu());
        assertEquals(4, mistral7bOn8Gb.numThread());
        assertEquals(128, mistral7bOn8Gb.numBatch());
        assertEquals(true, mistral7bOn8Gb.lowVram());
        assertEquals(true, mistral7bOn8Gb.useMmap());
        assertEquals("2m", mistral7bOn8Gb.keepAlive());
        assertEquals(0.3, mistral7bOn8Gb.temperature());
        assertEquals(1136, profile.recommendedMaxMemoryTokens(mistral7bOn8Gb));

        // 3B Ministral (~2.15 GB) safely uses num_ctx=4096 + 20 Metal GPU layers on M2.
        ModelInferenceOptions ministral3bOn8Gb = profile.inferenceOptions(
                MistralLocalProfile.RECOMMENDED_MODEL, MAC_M2_8GB);
        assertEquals(4096, ministral3bOn8Gb.numCtx());
        assertEquals(20, ministral3bOn8Gb.numGpu());
        assertEquals(256, ministral3bOn8Gb.numBatch());
        assertEquals("10m", ministral3bOn8Gb.keepAlive());
        assertEquals(600, ministral3bOn8Gb.numPredict());
        assertEquals(0.3, ministral3bOn8Gb.temperature());
        assertEquals(3184, profile.recommendedMaxMemoryTokens(ministral3bOn8Gb));

        ModelInferenceOptions on16Gb = profile.inferenceOptions("mistral", MAC_16GB);
        assertEquals(4096, on16Gb.numCtx());
        assertNull(on16Gb.numGpu());
        assertEquals(256, on16Gb.numBatch());
        assertEquals(false, on16Gb.lowVram());

        ModelInferenceOptions on32Gb = profile.inferenceOptions("mistral", WORKSTATION_32GB);
        assertEquals(8192, on32Gb.numCtx());
        assertNull(on32Gb.numGpu());
        assertEquals(512, on32Gb.numBatch());
    }

    @Test
    void defaultProfileAllowsGpuAccelerationForSmallNonMistralModels() {
        DefaultModelProfile fallback = new DefaultModelProfile();
        ModelInferenceOptions opts = fallback.inferenceOptions(MAC_M2_8GB);

        assertEquals(2048, opts.numCtx());
        assertNull(opts.numGpu());
        assertEquals(true, opts.useMmap());
    }

    @Test
    void registryResolvesMistralByDefaultAndSupportsAddingFutureModelProfiles() {
        ModelProfileRegistry registry = new ModelProfileRegistry();

        assertEquals(MistralLocalProfile.PROFILE_NAME, registry.resolve("ministral-3:3b").profileName());
        assertEquals(MistralLocalProfile.PROFILE_NAME, registry.resolve("mistral").profileName());
        assertEquals(DefaultModelProfile.PROFILE_NAME, registry.resolve("gemma3:1b").profileName());

        // Proves clean OOP extensibility: register a custom profile for another local model family.
        ModelProfile customGemmaProfile = new ModelProfile() {
            @Override
            public String profileName() {
                return "gemma-local";
            }

            @Override
            public boolean matches(String modelName) {
                return modelName != null && modelName.toLowerCase().startsWith("gemma");
            }

            @Override
            public String recommendedModel() {
                return "gemma3:1b-it-qat";
            }

            @Override
            public ModelInferenceOptions inferenceOptions(HardwareProfile hardware) {
                return new ModelInferenceOptions(4096, null, null, null, false, true, "5m");
            }
        };

        registry.register(customGemmaProfile);
        assertEquals("gemma-local", registry.resolve("gemma3:1b-it-qat").profileName());
        assertEquals(MistralLocalProfile.PROFILE_NAME, registry.resolve("ministral-3:3b").profileName());
    }

    @Test
    void inferenceOptionsSupportPartialOverridesAndRejectInvalidBounds() {
        ModelInferenceOptions base = new MistralLocalProfile().inferenceOptions(MAC_M2_8GB);
        ModelInferenceOptions overrides = new ModelInferenceOptions(1024, 6, null, null, null, null, null);

        ModelInferenceOptions merged = base.withOverrides(overrides);
        assertEquals(1024, merged.numCtx());
        assertEquals(6, merged.numGpu());
        assertEquals(4, merged.numThread());
        assertEquals(128, merged.numBatch());
        assertEquals(true, merged.lowVram());

        assertThrows(IllegalArgumentException.class,
                () -> new ModelInferenceOptions(0, null, null, null, null, null, null));
        assertThrows(IllegalArgumentException.class,
                () -> new ModelInferenceOptions(null, -1, null, null, null, null, null));
        assertThrows(IllegalArgumentException.class,
                () -> new ModelInferenceOptions(null, null, 0, null, null, null, null));
    }
}
