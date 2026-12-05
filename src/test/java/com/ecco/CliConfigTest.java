package com.ecco;

import org.junit.jupiter.api.Test;
import org.junit.jupiter.api.io.TempDir;

import java.io.IOException;
import java.nio.file.Files;
import java.nio.file.Path;
import java.util.Map;

import static org.junit.jupiter.api.Assertions.assertEquals;
import static org.junit.jupiter.api.Assertions.assertNull;
import static org.junit.jupiter.api.Assertions.assertThrows;

class CliConfigTest {

    @TempDir
    Path tempDir;

    @Test
    void respectsEnvironmentDefaultsAndCliFlagOverrides() {
        Map<String, String> env = Map.of(
                "ECCO_PROVIDER", "openai-compatible",
                "ECCO_MODEL", "mistral-small",
                "ECCO_HOST", "http://localhost:8080",
                "ECCO_API_KEY", "env-key",
                "ECCO_NUM_CTX", "1024",
                "ECCO_NUM_GPU", "0",
                "ECCO_NUM_THREAD", "4",
                "ECCO_SYSTEM_PROMPT", "Be a Socratic tutor.");

        CliConfig fromEnv = CliConfig.parseArgs(new String[]{}, env);
        assertEquals("openai-compatible", fromEnv.provider());
        assertEquals("mistral-small", fromEnv.model());
        assertEquals("http://localhost:8080", fromEnv.host());
        assertEquals("env-key", fromEnv.apiKey());
        assertEquals(1024, fromEnv.numCtx());
        assertEquals(0, fromEnv.numGpu());
        assertEquals(4, fromEnv.numThread());
        assertEquals("Be a Socratic tutor.", fromEnv.systemPrompt());

        CliConfig overridden = CliConfig.parseArgs(
                new String[]{
                        "--provider", "ollama",
                        "--model", "mistral:7b",
                        "--host", "http://127.0.0.1:11434",
                        "--num-ctx", "4096",
                        "--num-gpu", "8",
                        "--num-thread", "6",
                        "--system", "Answer in haikus."
                },
                env);
        assertEquals("ollama", overridden.provider());
        assertEquals("mistral:7b", overridden.model());
        assertEquals("http://127.0.0.1:11434", overridden.host());
        assertEquals(4096, overridden.numCtx());
        assertEquals(8, overridden.numGpu());
        assertEquals(6, overridden.numThread());
        assertEquals("Answer in haikus.", overridden.systemPrompt());
    }

    @Test
    void leavesOverridesNullByDefaultForProfileTuningAndRejectsInvalidValues() {
        CliConfig defaults = CliConfig.parseArgs(new String[]{}, Map.of());
        assertEquals(CliConfig.DEFAULT_MODEL, defaults.model());
        assertNull(defaults.numCtx());
        assertNull(defaults.numGpu());
        assertNull(defaults.numThread());
        assertEquals(1536, defaults.resolveMaxMemoryTokens(1536));

        CliConfig explicitTokens = CliConfig.parseArgs(new String[]{"--max-tokens", "3000"}, Map.of());
        assertEquals(3000, explicitTokens.resolveMaxMemoryTokens(1536));

        assertThrows(IllegalArgumentException.class,
                () -> CliConfig.parseArgs(new String[]{"--num-ctx", "0"}, Map.of()));
        assertThrows(IllegalArgumentException.class,
                () -> CliConfig.parseArgs(new String[]{"--num-gpu", "-1"}, Map.of()));
        assertThrows(IllegalArgumentException.class,
                () -> CliConfig.parseArgs(new String[]{"--num-thread", "0"}, Map.of()));
        assertThrows(IllegalArgumentException.class,
                () -> CliConfig.parseArgs(new String[]{}, Map.of("ECCO_NUM_CTX", "abc")));
    }

    @Test
    void loadsSystemPromptFromPlainTextFile() throws IOException {
        Path promptFile = tempDir.resolve("prompt.txt");
        Files.writeString(promptFile, "You are a concise code reviewer.\n");

        CliConfig config = CliConfig.parseArgs(
                new String[]{"--system-file", promptFile.toString()},
                Map.of());

        assertEquals("You are a concise code reviewer.", config.systemPrompt());
    }

    @Test
    void parsesFileFlagsAutoStartAndStorageDefaults() {
        CliConfig defaults = CliConfig.parseArgs(new String[]{}, Map.of());
        assertEquals(Path.of("./ecco-chats"), defaults.resolvedStorageDir());
        assertEquals(true, defaults.autoStartRuntime());
        assertEquals(0, defaults.initialFiles().size());

        CliConfig custom = CliConfig.parseArgs(
                new String[]{
                        "--file", "README.md", "-f", "pom.xml",
                        "--think-model", "mistral:7b",
                        "--temperature", "0.2",
                        "--no-autostart"
                },
                Map.of("ECCO_STORAGE_DIR", tempDir.toString()));
        assertEquals(tempDir, custom.resolvedStorageDir());
        assertEquals("mistral:7b", custom.thinkModel());
        assertEquals(0.2, custom.temperature());
        assertEquals(false, custom.autoStartRuntime());
        assertEquals(2, custom.initialFiles().size());
        assertEquals(Path.of("README.md"), custom.initialFiles().get(0));
        assertEquals(Path.of("pom.xml"), custom.initialFiles().get(1));

        assertThrows(IllegalArgumentException.class,
                () -> CliConfig.parseArgs(new String[]{"--temperature", "3.5"}, Map.of()));
    }
}
