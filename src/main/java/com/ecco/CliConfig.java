package com.ecco;

import com.ecco.model.ModelClientFactory;
import com.ecco.model.profile.MistralLocalProfile;
import com.ecco.model.profile.ModelInferenceOptions;

import java.io.IOException;
import java.nio.charset.StandardCharsets;
import java.nio.file.Files;
import java.nio.file.Path;
import java.util.ArrayList;
import java.util.List;
import java.util.Map;
import java.util.Optional;

/**
 * Startup configuration for the Ecco CLI.
 */
public record CliConfig(
        Path storageDir,
        String provider,
        String model,
        String host,
        String apiKey,
        Integer maxMemoryTokensOverride,
        int maxMemoryMessages,
        ModelInferenceOptions inferenceOverrides,
        String systemPrompt,
        List<Path> initialFiles,
        boolean autoStartRuntime,
        boolean showHelp) {

    public static final String DEFAULT_PROVIDER = ModelClientFactory.PROVIDER_OLLAMA;
    public static final String DEFAULT_MODEL = MistralLocalProfile.RECOMMENDED_MODEL;
    public static final String DEFAULT_STORAGE_DIR = "./ecco-chats";
    public static final int DEFAULT_MAX_MEMORY_TOKENS = 4096;
    public static final int DEFAULT_MAX_MEMORY_MESSAGES = 40;
    public static final String DEFAULT_SYSTEM_PROMPT =
            "You are Ecco, a helpful command-line AI assistant.";

    public CliConfig {
        inferenceOverrides = inferenceOverrides == null ? ModelInferenceOptions.empty() : inferenceOverrides;
        initialFiles = initialFiles == null ? List.of() : List.copyOf(initialFiles);
    }

    /** Convenience constructor for callers/tests that do not specify initial files or autoStart flags. */
    public CliConfig(
            Path storageDir,
            String provider,
            String model,
            String host,
            String apiKey,
            Integer maxMemoryTokensOverride,
            int maxMemoryMessages,
            ModelInferenceOptions inferenceOverrides,
            String systemPrompt,
            boolean showHelp) {
        this(storageDir, provider, model, host, apiKey, maxMemoryTokensOverride,
                maxMemoryMessages, inferenceOverrides, systemPrompt, List.of(), true, showHelp);
    }

    public static CliConfig parseArgs(String[] args) {
        return parseArgs(args, System.getenv());
    }

    static CliConfig parseArgs(String[] args, Map<String, String> env) {
        String envStorage = firstNonBlank(env.get("ECCO_STORAGE_DIR"));
        Path storageDir = envStorage != null ? expandPath(envStorage) : null;
        String provider = firstNonBlank(env.get("ECCO_PROVIDER"), DEFAULT_PROVIDER);
        String model = firstNonBlank(env.get("ECCO_MODEL"), DEFAULT_MODEL);
        String host = firstNonBlank(env.get("ECCO_HOST"), env.get("ECCO_OLLAMA_HOST"));
        String apiKey = env.get("ECCO_API_KEY");
        String systemPrompt = firstNonBlank(env.get("ECCO_SYSTEM_PROMPT"), DEFAULT_SYSTEM_PROMPT);
        Integer maxTokensOverride = null;
        int maxMessages = DEFAULT_MAX_MEMORY_MESSAGES;
        String envNumCtx = firstNonBlank(env.get("ECCO_NUM_CTX"));
        Integer numCtx = envNumCtx != null ? parsePositiveInt(envNumCtx, "ECCO_NUM_CTX") : null;
        String envNumGpu = firstNonBlank(env.get("ECCO_NUM_GPU"));
        Integer numGpu = envNumGpu != null ? parseNonNegativeInt(envNumGpu, "ECCO_NUM_GPU") : null;
        String envNumThread = firstNonBlank(env.get("ECCO_NUM_THREAD"));
        Integer numThread = envNumThread != null ? parsePositiveInt(envNumThread, "ECCO_NUM_THREAD") : null;
        List<Path> initialFiles = new ArrayList<>();
        boolean autoStartRuntime = true;
        boolean showHelp = false;

        for (int i = 0; i < args.length; i++) {
            String arg = args[i];
            switch (arg) {
                case "-h", "--help" -> showHelp = true;
                case "-s", "--storage" -> storageDir = expandPath(requireValue(args, ++i, arg));
                case "-p", "--provider" -> provider = requireValue(args, ++i, arg);
                case "-m", "--model" -> model = requireValue(args, ++i, arg);
                case "-f", "--file" -> initialFiles.add(expandPath(requireValue(args, ++i, arg)));
                case "--host" -> host = requireValue(args, ++i, arg);
                case "--api-key" -> apiKey = requireValue(args, ++i, arg);
                case "--system" -> systemPrompt = requireValue(args, ++i, arg);
                case "--system-file" -> systemPrompt = readSystemPromptFile(expandPath(requireValue(args, ++i, arg)));
                case "--max-tokens" -> maxTokensOverride = parsePositiveInt(requireValue(args, ++i, arg), arg);
                case "--max-messages" -> maxMessages = parsePositiveInt(requireValue(args, ++i, arg), arg);
                case "--num-ctx" -> numCtx = parsePositiveInt(requireValue(args, ++i, arg), arg);
                case "--num-gpu" -> numGpu = parseNonNegativeInt(requireValue(args, ++i, arg), arg);
                case "--num-thread" -> numThread = parsePositiveInt(requireValue(args, ++i, arg), arg);
                case "--no-autostart" -> autoStartRuntime = false;
                default -> throw new IllegalArgumentException("Unknown argument: " + arg + " (use --help for usage)");
            }
        }

        if (host == null || host.isBlank()) {
            host = ModelClientFactory.defaultHostFor(provider);
        }

        ModelInferenceOptions inferenceOverrides = new ModelInferenceOptions(
                numCtx, numGpu, numThread, null, null, null, null);

        return new CliConfig(
                storageDir,
                provider,
                model,
                host,
                apiKey,
                maxTokensOverride,
                maxMessages,
                inferenceOverrides,
                systemPrompt,
                initialFiles,
                autoStartRuntime,
                showHelp);
    }

    public CliConfig withStorageDir(Path resolvedStorageDir) {
        return new CliConfig(
                resolvedStorageDir,
                provider,
                model,
                host,
                apiKey,
                maxMemoryTokensOverride,
                maxMemoryMessages,
                inferenceOverrides,
                systemPrompt,
                initialFiles,
                autoStartRuntime,
                showHelp);
    }

    public Path resolvedStorageDir() {
        return storageDir != null ? storageDir : expandPath(DEFAULT_STORAGE_DIR);
    }

    public int maxMemoryTokens() {
        return maxMemoryTokensOverride != null ? maxMemoryTokensOverride : DEFAULT_MAX_MEMORY_TOKENS;
    }

    public int resolveMaxMemoryTokens(int profileRecommendation) {
        if (maxMemoryTokensOverride != null) {
            return maxMemoryTokensOverride;
        }
        return profileRecommendation > 0 ? profileRecommendation : DEFAULT_MAX_MEMORY_TOKENS;
    }

    public Integer numCtx() {
        return inferenceOverrides.numCtx();
    }

    public Integer numGpu() {
        return inferenceOverrides.numGpu();
    }

    public Integer numThread() {
        return inferenceOverrides.numThread();
    }

    public Optional<Path> optionalStorageDir() {
        return Optional.ofNullable(storageDir);
    }

    public static Path expandPath(String rawPath) {
        String trimmed = rawPath.trim();
        if (trimmed.equals("~")) {
            return Path.of(System.getProperty("user.home"));
        }
        if (trimmed.startsWith("~/") || trimmed.startsWith("~\\")) {
            return Path.of(System.getProperty("user.home"), trimmed.substring(2));
        }
        return Path.of(trimmed);
    }

    public static String usageText() {
        return """
                Usage: ./ecco [options]   (or: java -jar target/ecco-cli.jar [options])

                Options:
                  -s, --storage <dir>       Folder for sessions and context files (default: %s or $ECCO_STORAGE_DIR)
                  -f, --file <path>         Attach a file or directory to examine at startup (repeatable)
                  -p, --provider <name>     Model backend: %s (default: %s or $ECCO_PROVIDER)
                  -m, --model <name>        Model to pull/use (default: %s or $ECCO_MODEL)
                      --host <url>          Model server URL (default depends on provider, or $ECCO_HOST)
                      --api-key <key>       Optional API key for OpenAI-compatible endpoints (or $ECCO_API_KEY)
                      --system <text>       System prompt text (or $ECCO_SYSTEM_PROMPT)
                      --system-file <file>  Path to a plain-text file containing the system prompt
                      --max-tokens <n>      Approximate token budget for session memory (auto-aligned to profile, or %d)
                      --max-messages <n>    Maximum messages kept in session memory (default: %d)
                      --num-ctx <n>         Override local context window tokens (default: auto-tuned per model/RAM, or $ECCO_NUM_CTX)
                      --num-gpu <n>         Override GPU layers offloaded (0 = CPU-only mmap; default: auto-tuned, or $ECCO_NUM_GPU)
                      --num-thread <n>      Override CPU thread count (default: auto-tuned, or $ECCO_NUM_THREAD)
                      --no-autostart        Do not auto-start a local Ollama server process
                  -h, --help                Show this help message
                """.formatted(
                DEFAULT_STORAGE_DIR,
                String.join(", ", ModelClientFactory.supportedProviders()),
                DEFAULT_PROVIDER,
                DEFAULT_MODEL,
                DEFAULT_MAX_MEMORY_TOKENS,
                DEFAULT_MAX_MEMORY_MESSAGES);
    }

    private static String firstNonBlank(String... values) {
        for (String value : values) {
            if (value != null && !value.isBlank()) {
                return value.trim();
            }
        }
        return null;
    }

    private static String requireValue(String[] args, int index, String flag) {
        if (index >= args.length) {
            throw new IllegalArgumentException("Missing value for " + flag);
        }
        return args[index];
    }

    private static String readSystemPromptFile(Path path) {
        try {
            return Files.readString(path, StandardCharsets.UTF_8).trim();
        } catch (IOException e) {
            throw new IllegalArgumentException("Could not read system prompt file '" + path + "': " + e.getMessage(), e);
        }
    }

    private static int parsePositiveInt(String value, String flag) {
        try {
            int parsed = Integer.parseInt(value);
            if (parsed <= 0) {
                throw new IllegalArgumentException(flag + " must be a positive integer, got: " + value);
            }
            return parsed;
        } catch (NumberFormatException e) {
            throw new IllegalArgumentException(flag + " must be a valid integer, got: " + value, e);
        }
    }

    private static int parseNonNegativeInt(String value, String flag) {
        try {
            int parsed = Integer.parseInt(value);
            if (parsed < 0) {
                throw new IllegalArgumentException(flag + " must be a non-negative integer, got: " + value);
            }
            return parsed;
        } catch (NumberFormatException e) {
            throw new IllegalArgumentException(flag + " must be a valid integer, got: " + value, e);
        }
    }
}
