package com.ecco.model.profile;

/**
 * Dedicated local runtime tuning profile for the Mistral model family
 * ({@code ministral-3:3b}, {@code mistral}, and Hugging Face Mistral GGUFs).
 *
 * <p>On 8 GB unified-memory Macs (such as Apple M2), loading a 3B–7B Mistral
 * model onto the Metal GPU wires several gigabytes of non-swappable RAM and can
 * freeze macOS. This profile automatically prevents freezes on constrained
 * hardware by:
 * <ul>
 *   <li>defaulting to {@code ministral-3:3b} (smallest official Apache 2.0 Mistral model
 *       with native tool calling and JSON output),</li>
 *   <li>running weights via pageable CPU {@code mmap} ({@code num_gpu=0}) on &lt;=10 GB
 *       machines so macOS always retains memory headroom for the UI,</li>
 *   <li>pinning CPU threads to performance cores ({@code num_thread=4} on an 8-core M2)
 *       so efficiency cores keep the desktop responsive,</li>
 *   <li>bounding KV cache and prompt scratch buffers ({@code num_ctx=2048},
 *       {@code num_batch=128}, {@code low_vram=true}), and</li>
 *   <li>keeping idle memory retention short ({@code keep_alive=2m}, with immediate unload
 *       on CLI exit).</li>
 * </ul>
 *
 * <p>On machines with 16 GB+ RAM, the same profile automatically scales up to
 * full GPU acceleration and larger context windows.
 */
public final class MistralLocalProfile implements ModelProfile {

    public static final String PROFILE_NAME = "mistral-local";
    /**
     * Official Mistral AI text-only GGUF on Hugging Face (~2.15 GB).
     * Avoids Ollama 0.40.21's fused-mmproj loader bug on {@code ministral-3:3b}
     * and saves ~800 MB of unused vision-encoder RAM in a text CLI.
     */
    public static final String RECOMMENDED_MODEL =
            "hf.co/mistralai/Ministral-3-3B-Instruct-2512-GGUF:Q4_K_M";

    @Override
    public String profileName() {
        return PROFILE_NAME;
    }

    @Override
    public boolean matches(String modelName) {
        if (modelName == null || modelName.isBlank()) {
            return false;
        }
        String normalized = modelName.trim().toLowerCase();
        int lastSlash = normalized.lastIndexOf('/');
        String leaf = lastSlash >= 0 ? normalized.substring(lastSlash + 1) : normalized;
        return leaf.startsWith("mistral") || leaf.startsWith("ministral");
    }

    @Override
    public String recommendedModel() {
        return RECOMMENDED_MODEL;
    }

    @Override
    public ModelInferenceOptions inferenceOptions(HardwareProfile hardware) {
        if (hardware.isConstrainedMemory()) {
            // 8 GB unified-memory Macs: keep weights pageable via CPU mmap (num_gpu=0)
            // so macOS never runs out of wired RAM, and run on P-cores only.
            return new ModelInferenceOptions(
                    2048,
                    0,
                    hardware.recommendedCpuThreads(),
                    128,
                    true,
                    true,
                    "2m");
        }
        if (hardware.isModerateMemory()) {
            // ~16 GB machines: Metal/GPU acceleration fits comfortably with a 4K context cap.
            return new ModelInferenceOptions(
                    4096,
                    null,
                    null,
                    256,
                    false,
                    true,
                    "5m");
        }
        // 24 GB+ machines: full GPU speed and wider context.
        return new ModelInferenceOptions(
                8192,
                null,
                null,
                512,
                false,
                true,
                "5m");
    }
}
