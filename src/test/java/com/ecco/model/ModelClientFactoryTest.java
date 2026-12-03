package com.ecco.model;

import org.junit.jupiter.api.Test;

import static org.junit.jupiter.api.Assertions.assertEquals;
import static org.junit.jupiter.api.Assertions.assertInstanceOf;
import static org.junit.jupiter.api.Assertions.assertThrows;

class ModelClientFactoryTest {

    @Test
    void createsBuiltInProvidersWithSensibleDefaults() {
        ModelClient ollama = ModelClientFactory.create("ollama", null, null);
        assertInstanceOf(OllamaModelClient.class, ollama);
        assertEquals("http://localhost:11434", ollama.endpoint());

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
