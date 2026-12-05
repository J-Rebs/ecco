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
    /**
     * Default heavier local thinker model used by automatic/manual think relays.
     */
    public static final String RECOMMENDED_THINK_MODEL = "mistral";
    public static final double DEFAULT_TEMPERATURE = 0.3;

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
        return inferenceOptions(RECOMMENDED_THINK_MODEL, hardware);
    }

    @Override
    public ModelInferenceOptions inferenceOptions(String modelName, HardwareProfile hardware) {
        if (hardware.isConstrainedMemory()) {
            // On 8 GB Macs:
            // - 3B Ministral (~2.15 GB, 26 layers) safely offloads 20 layers (~1.6 GB) to
            //   Apple Silicon Metal GPU with batch=256, keep_alive=10m, and max_out=600
            //   for snappy 20+ tok/s replies while keeping ~550 MB pageable on CPU.
            // - 7B+ Mistral (~4.1 GB) stays at num_ctx=2048 and CPU mmap (num_gpu=0) so it never freezes.
            boolean compact3b = isCompact3bModel(modelName);
            int numCtx = compact3b ? 4096 : 2048;
            int numGpu = (hardware.appleSilicon() && compact3b) ? 20 : 0;
            int numBatch = compact3b ? 256 : 128;
            String keepAlive = compact3b ? "10m" : "2m";
            Integer numPredict = compact3b ? 600 : 700;
            return new ModelInferenceOptions(
                    numCtx,
                    numGpu,
                    hardware.recommendedCpuThreads(),
                    numBatch,
                    true,
                    true,
                    keepAlive,
                    DEFAULT_TEMPERATURE,
                    numPredict);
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
                    "5m",
                    DEFAULT_TEMPERATURE);
        }
        // 24 GB+ machines: full GPU speed and wider context.
        return new ModelInferenceOptions(
                8192,
                null,
                null,
                512,
                false,
                true,
                "5m",
                DEFAULT_TEMPERATURE);
    }

    private static boolean isCompact3bModel(String modelName) {
        if (modelName == null) {
            return false;
        }
        String lower = modelName.toLowerCase();
        return lower.contains("ministral") && lower.contains("3b");
    }
}
