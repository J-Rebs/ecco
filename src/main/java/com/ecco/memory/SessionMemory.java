package com.ecco.memory;

import com.ecco.model.ChatMessage;
import com.ecco.model.ChatMessage.Role;

import java.util.ArrayDeque;
import java.util.ArrayList;
import java.util.Deque;
import java.util.List;
import java.util.Objects;

/**
 * Bounded sliding-window memory for a single chat session.
 *
 * <p>Keeps the system prompt pinned at the beginning and retains the most recent
 * conversation messages that fit within both a message-count limit and an
 * approximate token budget. Older messages are evicted from active model context
 * while still remaining on disk in the session's plain-text log.
 */
public class SessionMemory {

    /** Conservative rough approximation: ~4 characters per token plus per-message framing. */
    private static final int CHARS_PER_TOKEN = 4;
    private static final int MESSAGE_OVERHEAD_TOKENS = 4;

    private ChatMessage systemPrompt;
    private final int maxTokens;
    private final int maxMessages;
    private final Deque<ChatMessage> messages = new ArrayDeque<>();
    private int currentTokens;
    private int evictedCount;

    public SessionMemory(String systemPromptText, int maxTokens, int maxMessages) {
        if (maxTokens <= 0) {
            throw new IllegalArgumentException("maxTokens must be positive");
        }
        if (maxMessages <= 0) {
            throw new IllegalArgumentException("maxMessages must be positive");
        }
        this.maxTokens = maxTokens;
        this.maxMessages = maxMessages;
        setSystemPrompt(systemPromptText);
    }

    public String systemPrompt() {
        return systemPrompt == null ? "" : systemPrompt.content();
    }

    public void setSystemPrompt(String systemPromptText) {
        int previousTokens = systemPrompt == null ? 0 : estimateTokens(systemPrompt);
        this.systemPrompt = (systemPromptText == null || systemPromptText.isBlank())
                ? null
                : ChatMessage.of(Role.SYSTEM, systemPromptText.trim());
        int updatedTokens = systemPrompt == null ? 0 : estimateTokens(systemPrompt);
        this.currentTokens = Math.max(0, this.currentTokens - previousTokens + updatedTokens);
        trimToBudget();
    }

    public void add(ChatMessage message) {
        Objects.requireNonNull(message, "message must not be null");
        if (message.role() == Role.SYSTEM) {
            return;
        }
        messages.addLast(message);
        currentTokens += estimateTokens(message);
        trimToBudget();
    }

    public void loadAll(List<ChatMessage> history) {
        clear();
        for (ChatMessage message : history) {
            add(message);
        }
    }

    public void clear() {
        messages.clear();
        evictedCount = 0;
        currentTokens = systemPrompt == null ? 0 : estimateTokens(systemPrompt);
    }

    /**
     * Returns the ordered list of messages to send to the model, starting with
     * the pinned system prompt (if configured) followed by active session messages.
     */
    public List<ChatMessage> getContextMessages() {
        List<ChatMessage> context = new ArrayList<>(messages.size() + (systemPrompt != null ? 1 : 0));
        if (systemPrompt != null) {
            context.add(systemPrompt);
        }
        context.addAll(messages);
        return List.copyOf(context);
    }

    /**
     * Returns only the conversation messages currently held in memory (excluding system prompt).
     */
    public List<ChatMessage> getConversationMessages() {
        return List.copyOf(messages);
    }

    public int messageCount() {
        return messages.size();
    }

    public int maxMessages() {
        return maxMessages;
    }

    public int estimatedTokens() {
        return currentTokens;
    }

    public int maxTokens() {
        return maxTokens;
    }

    public int evictedCount() {
        return evictedCount;
    }

    public static int estimateTokens(ChatMessage message) {
        int contentChars = message.content().length();
        return Math.max(1, (contentChars + CHARS_PER_TOKEN - 1) / CHARS_PER_TOKEN) + MESSAGE_OVERHEAD_TOKENS;
    }

    private void trimToBudget() {
        // Always keep at least the most recent message so the current prompt can be sent.
        while (messages.size() > 1 && (messages.size() > maxMessages || currentTokens > maxTokens)) {
            ChatMessage oldest = messages.removeFirst();
            currentTokens -= estimateTokens(oldest);
            evictedCount++;
        }
    }
}
