package com.ecco.model;

import java.time.Instant;
import java.util.List;
import java.util.Objects;

/**
 * A single message in a chat conversation.
 */
public record ChatMessage(Role role, String content, Instant timestamp, List<ToolCall> toolCalls) {

    public enum Role {
        SYSTEM("system"),
        USER("user"),
        ASSISTANT("assistant"),
        TOOL("tool");

        private final String apiValue;

        Role(String apiValue) {
            this.apiValue = apiValue;
        }

        public String apiValue() {
            return apiValue;
        }

        public static Role fromLabel(String label) {
            for (Role role : values()) {
                if (role.name().equalsIgnoreCase(label) || role.apiValue.equalsIgnoreCase(label)) {
                    return role;
                }
            }
            throw new IllegalArgumentException("Unknown message role: " + label);
        }
    }

    public ChatMessage {
        Objects.requireNonNull(role, "role must not be null");
        Objects.requireNonNull(content, "content must not be null");
        Objects.requireNonNull(timestamp, "timestamp must not be null");
        toolCalls = toolCalls == null ? List.of() : List.copyOf(toolCalls);
    }

    public ChatMessage(Role role, String content, Instant timestamp) {
        this(role, content, timestamp, List.of());
    }

    public static ChatMessage of(Role role, String content) {
        return new ChatMessage(role, content, Instant.now(), List.of());
    }

    public static ChatMessage assistantToolCalls(String content, List<ToolCall> toolCalls) {
        return new ChatMessage(Role.ASSISTANT, content == null ? "" : content, Instant.now(), toolCalls);
    }

    public static ChatMessage toolResult(String output) {
        return new ChatMessage(Role.TOOL, output == null ? "" : output, Instant.now(), List.of());
    }
}
