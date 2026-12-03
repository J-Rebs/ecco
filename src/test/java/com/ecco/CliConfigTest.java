package com.ecco;

import org.junit.jupiter.api.Test;
import org.junit.jupiter.api.io.TempDir;

import java.io.IOException;
import java.nio.file.Files;
import java.nio.file.Path;
import java.util.Map;

import static org.junit.jupiter.api.Assertions.assertEquals;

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
                "ECCO_SYSTEM_PROMPT", "Be a Socratic tutor.");

        CliConfig fromEnv = CliConfig.parseArgs(new String[]{}, env);
        assertEquals("openai-compatible", fromEnv.provider());
        assertEquals("mistral-small", fromEnv.model());
        assertEquals("http://localhost:8080", fromEnv.host());
        assertEquals("env-key", fromEnv.apiKey());
        assertEquals("Be a Socratic tutor.", fromEnv.systemPrompt());

        CliConfig overridden = CliConfig.parseArgs(
                new String[]{
                        "--provider", "ollama",
                        "--model", "mistral:7b",
                        "--host", "http://127.0.0.1:11434",
                        "--system", "Answer in haikus."
                },
                env);
        assertEquals("ollama", overridden.provider());
        assertEquals("mistral:7b", overridden.model());
        assertEquals("http://127.0.0.1:11434", overridden.host());
        assertEquals("Answer in haikus.", overridden.systemPrompt());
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
}
