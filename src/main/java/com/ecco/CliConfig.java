package com.ecco;

import com.ecco.model.ModelClientFactory;

import java.io.IOException;
import java.nio.charset.StandardCharsets;
import java.nio.file.Files;
import java.nio.file.Path;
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
        int maxMemoryTokens,
        int maxMemoryMessages,
        String systemPrompt,
        boolean showHelp) {

    public static final String DEFAULT_PROVIDER = ModelClientFactory.PROVIDER_OLLAMA;
    public static final String DEFAULT_MODEL = "mistral";
    public static final String DEFAULT_STORAGE_DIR = "./ecco-chats";
    public static final int DEFAULT_MAX_MEMORY_TOKENS = 4096;
    public static final int DEFAULT_MAX_MEMORY_MESSAGES = 40;
    public static final String DEFAULT_SYSTEM_PROMPT =
            "You are Ecco, a helpful command-line AI assistant.";

    public static CliConfig parseArgs(String[] args) {
        return parseArgs(args, System.getenv());
    }

    static CliConfig parseArgs(String[] args, Map<String, String> env) {
        Path storageDir = null;
        String provider = firstNonBlank(env.get("ECCO_PROVIDER"), DEFAULT_PROVIDER);
        String model = firstNonBlank(env.get("ECCO_MODEL"), DEFAULT_MODEL);
        String host = firstNonBlank(env.get("ECCO_HOST"), env.get("ECCO_OLLAMA_HOST"));
        String apiKey = env.get("ECCO_API_KEY");
        String systemPrompt = firstNonBlank(env.get("ECCO_SYSTEM_PROMPT"), DEFAULT_SYSTEM_PROMPT);
        int maxTokens = DEFAULT_MAX_MEMORY_TOKENS;
        int maxMessages = DEFAULT_MAX_MEMORY_MESSAGES;
        boolean showHelp = false;

        for (int i = 0; i < args.length; i++) {
            String arg = args[i];
            switch (arg) {
                case "-h", "--help" -> showHelp = true;
                case "-s", "--storage" -> storageDir = expandPath(requireValue(args, ++i, arg));
                case "-p", "--provider" -> provider = requireValue(args, ++i, arg);
                case "-m", "--model" -> model = requireValue(args, ++i, arg);
                case "--host" -> host = requireValue(args, ++i, arg);
                case "--api-key" -> apiKey = requireValue(args, ++i, arg);
                case "--system" -> systemPrompt = requireValue(args, ++i, arg);
                case "--system-file" -> systemPrompt = readSystemPromptFile(expandPath(requireValue(args, ++i, arg)));
                case "--max-tokens" -> maxTokens = parsePositiveInt(requireValue(args, ++i, arg), arg);
                case "--max-messages" -> maxMessages = parsePositiveInt(requireValue(args, ++i, arg), arg);
                default -> throw new IllegalArgumentException("Unknown argument: " + arg + " (use --help for usage)");
            }
        }

        if (host == null || host.isBlank()) {
            host = ModelClientFactory.defaultHostFor(provider);
        }

        return new CliConfig(
                storageDir,
                provider,
                model,
                host,
                apiKey,
                maxTokens,
                maxMessages,
                systemPrompt,
                showHelp);
    }

    public CliConfig withStorageDir(Path resolvedStorageDir) {
        return new CliConfig(
                resolvedStorageDir,
                provider,
                model,
                host,
                apiKey,
                maxMemoryTokens,
                maxMemoryMessages,
                systemPrompt,
                showHelp);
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
                Usage: java -jar target/ecco-cli.jar [options]

                Options:
                  -s, --storage <dir>       Folder for plain-text session files (prompted on startup if omitted)
                  -p, --provider <name>     Model backend: %s (default: %s or $ECCO_PROVIDER)
                  -m, --model <name>        Model to pull/use (default: %s or $ECCO_MODEL)
                      --host <url>          Model server URL (default depends on provider, or $ECCO_HOST)
                      --api-key <key>       Optional API key for OpenAI-compatible endpoints (or $ECCO_API_KEY)
                      --system <text>       System prompt text (or $ECCO_SYSTEM_PROMPT)
                      --system-file <file>  Path to a plain-text file containing the system prompt
                      --max-tokens <n>      Approximate token budget for session memory (default: %d)
                      --max-messages <n>    Maximum messages kept in session memory (default: %d)
                  -h, --help                Show this help message
                """.formatted(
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
}
