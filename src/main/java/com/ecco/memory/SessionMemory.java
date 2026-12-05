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
    private String pinnedContext = "";
    private int maxTokens;
    private final int maxMessages;
    private final Deque<ChatMessage> messages = new ArrayDeque<>();
    private final List<ChatMessage> evictedBuffer = new ArrayList<>();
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
        int previousTokens = pinnedSystemTokens();
        this.systemPrompt = (systemPromptText == null || systemPromptText.isBlank())
                ? null
                : ChatMessage.of(Role.SYSTEM, systemPromptText.trim());
        int updatedTokens = pinnedSystemTokens();
        this.currentTokens = Math.max(0, this.currentTokens - previousTokens + updatedTokens);
        trimToBudget();
    }

    public String pinnedContext() {
        return pinnedContext;
    }

    /**
     * Attaches extra pinned context (such as loaded context files or examined
     * file excerpts) alongside the base system prompt, accounting for its
     * estimated tokens in the active memory budget.
     */
    public void setPinnedContext(String contextText) {
        int previousTokens = pinnedSystemTokens();
        this.pinnedContext = (contextText == null || contextText.isBlank()) ? "" : contextText.trim();
        int updatedTokens = pinnedSystemTokens();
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
        evictedBuffer.clear();
        evictedCount = 0;
        currentTokens = pinnedSystemTokens();
    }

    /**
     * Returns and clears messages evicted from working memory since the last drain,
     * allowing a scrolling-summary manager to preserve their gist.
     */
    public List<ChatMessage> drainEvictedMessages() {
        if (evictedBuffer.isEmpty()) {
            return List.of();
        }
        List<ChatMessage> drained = List.copyOf(evictedBuffer);
        evictedBuffer.clear();
        return drained;
    }

    /**
     * Returns the ordered list of messages to send to the model, starting with
     * the pinned system prompt + active context/files (if configured) followed
     * by active session messages.
     */
    public List<ChatMessage> getContextMessages() {
        ChatMessage effectiveSystem = buildEffectiveSystemMessage();
        List<ChatMessage> context = new ArrayList<>(messages.size() + (effectiveSystem != null ? 1 : 0));
        if (effectiveSystem != null) {
            context.add(effectiveSystem);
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

    public int remainingTokens() {
        return Math.max(0, maxTokens - currentTokens);
    }

    public int remainingPercent() {
        return (int) Math.max(0, Math.min(100, Math.round((remainingTokens() * 100.0) / maxTokens)));
    }

    public void setMaxTokens(int maxTokens) {
        if (maxTokens <= 0) {
            throw new IllegalArgumentException("maxTokens must be positive");
        }
        this.maxTokens = maxTokens;
        trimToBudget();
    }

    public int evictedCount() {
        return evictedCount;
    }

    public static int estimateTokens(ChatMessage message) {
        int contentChars = message.content().length();
        return Math.max(1, (contentChars + CHARS_PER_TOKEN - 1) / CHARS_PER_TOKEN) + MESSAGE_OVERHEAD_TOKENS;
    }

    private ChatMessage buildEffectiveSystemMessage() {
        String base = systemPrompt == null ? "" : systemPrompt.content();
        if (base.isEmpty() && pinnedContext.isEmpty()) {
            return null;
        }
        if (pinnedContext.isEmpty()) {
            return systemPrompt;
        }
        if (base.isEmpty()) {
            return ChatMessage.of(Role.SYSTEM, pinnedContext);
        }
        return ChatMessage.of(Role.SYSTEM, base + "\n\n" + pinnedContext);
    }

    private int pinnedSystemTokens() {
        ChatMessage effective = buildEffectiveSystemMessage();
        return effective == null ? 0 : estimateTokens(effective);
    }

    private void trimToBudget() {
        // Always keep at least the most recent message so the current prompt can be sent.
        while (messages.size() > 1 && (messages.size() > maxMessages || currentTokens > maxTokens)) {
            ChatMessage oldest = messages.removeFirst();
            currentTokens -= estimateTokens(oldest);
            evictedCount++;
            evictedBuffer.add(oldest);
        }
    }
}
