package com.ecco.model;

import java.util.Map;
import java.util.Objects;

/**
 * A tool invocation requested by the model during a chat turn.
 */
public record ToolCall(String name, Map<String, String> arguments) {

    public ToolCall {
        Objects.requireNonNull(name, "name must not be null");
        arguments = arguments == null ? Map.of() : Map.copyOf(arguments);
    }

    public String arg(String key) {
        return arguments.getOrDefault(key, "");
    }
}
