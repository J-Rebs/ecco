package com.ecco.memory;

import com.ecco.model.ChatMessage;
import com.ecco.model.ChatMessage.Role;
import org.junit.jupiter.api.Test;

import java.util.List;

import static org.junit.jupiter.api.Assertions.assertEquals;
import static org.junit.jupiter.api.Assertions.assertTrue;

class SessionMemoryTest {

    @Test
    void preservesSystemPromptAndEvictsOldestWhenMessageLimitExceeded() {
        SessionMemory memory = new SessionMemory("System instructions", 4096, 3);

        memory.add(ChatMessage.of(Role.USER, "first"));
        memory.add(ChatMessage.of(Role.ASSISTANT, "second"));
        memory.add(ChatMessage.of(Role.USER, "third"));
        memory.add(ChatMessage.of(Role.ASSISTANT, "fourth"));

        assertEquals(3, memory.messageCount());
        assertEquals(1, memory.evictedCount());

        List<ChatMessage> context = memory.getContextMessages();
        assertEquals(4, context.size());
        assertEquals(Role.SYSTEM, context.get(0).role());
        assertEquals("second", context.get(1).content());
        assertEquals("third", context.get(2).content());
        assertEquals("fourth", context.get(3).content());
    }

    @Test
    void evictsOldestMessagesWhenTokenBudgetExceeded() {
        SessionMemory memory = new SessionMemory("Sys", 40, 20);

        memory.add(ChatMessage.of(Role.USER, "a".repeat(60)));
        memory.add(ChatMessage.of(Role.ASSISTANT, "b".repeat(60)));
        memory.add(ChatMessage.of(Role.USER, "c".repeat(60)));

        assertTrue(memory.evictedCount() >= 1);
        assertTrue(memory.estimatedTokens() <= 40 || memory.messageCount() == 1);
        List<ChatMessage> active = memory.getConversationMessages();
        assertEquals("c".repeat(60), active.get(active.size() - 1).content());
    }

    @Test
    void alwaysRetainsLatestMessageEvenIfSingleMessageExceedsBudget() {
        SessionMemory memory = new SessionMemory("Sys", 10, 5);
        String hugeMessage = "x".repeat(400);

        memory.add(ChatMessage.of(Role.USER, hugeMessage));

        assertEquals(1, memory.messageCount());
        assertEquals(hugeMessage, memory.getConversationMessages().get(0).content());
    }

    @Test
    void clearResetsMessagesAndEvictionCount() {
        SessionMemory memory = new SessionMemory("Sys", 4096, 2);
        memory.add(ChatMessage.of(Role.USER, "one"));
        memory.add(ChatMessage.of(Role.ASSISTANT, "two"));
        memory.add(ChatMessage.of(Role.USER, "three"));
        assertEquals(1, memory.evictedCount());

        memory.clear();

        assertEquals(0, memory.messageCount());
        assertEquals(0, memory.evictedCount());
        assertEquals(1, memory.getContextMessages().size());
        assertEquals(Role.SYSTEM, memory.getContextMessages().get(0).role());
    }

    @Test
    void updatesAndClearsSystemPromptAtRuntime() {
        SessionMemory memory = new SessionMemory("Initial prompt", 4096, 10);
        memory.add(ChatMessage.of(Role.USER, "hello"));

        memory.setSystemPrompt("Updated prompt");
        assertEquals("Updated prompt", memory.systemPrompt());
        assertEquals("Updated prompt", memory.getContextMessages().get(0).content());

        memory.setSystemPrompt("");
        assertEquals("", memory.systemPrompt());
        assertEquals(1, memory.getContextMessages().size());
        assertEquals(Role.USER, memory.getContextMessages().get(0).role());
    }

    @Test
    void reportsRemainingTokensAndPercentageAccurately() {
        SessionMemory memory = new SessionMemory("", 100, 10);
        assertEquals(100, memory.remainingTokens());
        assertEquals(100, memory.remainingPercent());

        // 200 chars -> 50 + 4 = 54 tokens -> 46 remaining (46%)
        memory.add(ChatMessage.of(Role.USER, "a".repeat(200)));
        assertEquals(46, memory.remainingTokens());
        assertEquals(46, memory.remainingPercent());

        // Single huge message clamps remaining to 0% rather than going negative
        memory.clear();
        memory.add(ChatMessage.of(Role.USER, "b".repeat(800)));
        assertEquals(0, memory.remainingTokens());
        assertEquals(0, memory.remainingPercent());
    }
}
