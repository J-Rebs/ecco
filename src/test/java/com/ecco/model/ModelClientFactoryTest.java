package com.ecco.model;

import com.ecco.model.profile.ModelInferenceOptions;
import org.junit.jupiter.api.Test;

import static org.junit.jupiter.api.Assertions.assertEquals;
import static org.junit.jupiter.api.Assertions.assertInstanceOf;
import static org.junit.jupiter.api.Assertions.assertThrows;

class ModelClientFactoryTest {

    @Test
    void createsBuiltInProvidersWithSensibleDefaults() {
        ModelClient ollama = ModelClientFactory.create("ollama", null, null);
        OllamaModelClient ollamaClient = assertInstanceOf(OllamaModelClient.class, ollama);
        assertEquals("http://localhost:11434", ollamaClient.endpoint());
        assertEquals(OllamaModelClient.DEFAULT_NUM_CTX, ollamaClient.resolveOptions("gemma3:1b").numCtx());

        OllamaModelClient cappedOllama = assertInstanceOf(
                OllamaModelClient.class,
                ModelClientFactory.create(
                        "ollama",
                        null,
                        null,
                        new ModelInferenceOptions(1024, 0, 4, null, null, null, null)));
        assertEquals(1024, cappedOllama.resolveOptions("ministral-3:3b").numCtx());
        assertEquals(0, cappedOllama.resolveOptions("ministral-3:3b").numGpu());
        assertEquals(4, cappedOllama.resolveOptions("ministral-3:3b").numThread());

        ModelClient openAi = ModelClientFactory.create("openai-compatible", null, "key");
        assertInstanceOf(OpenAiCompatibleModelClient.class, openAi);
        assertEquals("http://localhost:8080/v1", openAi.endpoint());

        ModelClient alias = ModelClientFactory.create("openai", "http://localhost:9000", null);
        assertInstanceOf(OpenAiCompatibleModelClient.class, alias);
        assertEquals("http://localhost:9000/v1", alias.endpoint());
    }

    @Test
    void rejectsUnknownProviderWithHelpfulError() {
        IllegalArgumentException ex = assertThrows(
                IllegalArgumentException.class,
                () -> ModelClientFactory.create("nonexistent", null, null));
        assertEquals(true, ex.getMessage().contains("ollama"));
        assertEquals(true, ex.getMessage().contains("openai-compatible"));
    }
}
