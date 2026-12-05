package com.ecco.model;

import com.google.gson.JsonObject;

import java.util.Objects;

/**
 * JSON-schema descriptor for a tool exposed to a tool-capable {@link ModelClient}.
 */
public record ToolDefinition(String name, String description, JsonObject parametersSchema) {

    public ToolDefinition {
        Objects.requireNonNull(name, "name must not be null");
        Objects.requireNonNull(description, "description must not be null");
        Objects.requireNonNull(parametersSchema, "parametersSchema must not be null");
    }

    public JsonObject toOllamaToolJson() {
        JsonObject fn = new JsonObject();
        fn.addProperty("name", name);
        fn.addProperty("description", description);
        fn.add("parameters", parametersSchema);

        JsonObject wrapper = new JsonObject();
        wrapper.addProperty("type", "function");
        wrapper.add("function", fn);
        return wrapper;
    }
}
