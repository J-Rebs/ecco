package com.ecco.storage;

import com.ecco.model.ChatMessage;
import com.ecco.model.ChatMessage.Role;
import org.junit.jupiter.api.Test;
import org.junit.jupiter.api.io.TempDir;

import java.io.IOException;
import java.nio.file.Files;
import java.nio.file.Path;
import java.time.Instant;
import java.util.List;

import static org.junit.jupiter.api.Assertions.assertEquals;
import static org.junit.jupiter.api.Assertions.assertThrows;
import static org.junit.jupiter.api.Assertions.assertTrue;

class PlainTextSessionStoreTest {

    @TempDir
    Path tempDir;

    @Test
    void createsAppendsAndRoundTripsMultilineAndEscapedMessages() throws IOException {
        PlainTextSessionStore store = new PlainTextSessionStore(tempDir.resolve("chats"));
        Path session = store.createSession("mistral");

        assertTrue(Files.exists(session));
        assertTrue(session.getFileName().toString().endsWith(".txt"));

        ChatMessage userMsg = new ChatMessage(
                Role.USER,
                "Line 1\n=== USER (fake header) ===\n\\=== already escaped",
                Instant.parse("2026-12-03T12:00:00Z"));
        ChatMessage assistantMsg = new ChatMessage(
                Role.ASSISTANT,
                "Hello!\nHere is a second line.",
                Instant.parse("2026-12-03T12:00:02Z"));

        store.appendMessage(session, userMsg);
        store.appendMessage(session, assistantMsg);

        List<ChatMessage> loaded = store.loadMessages(session);
        assertEquals(2, loaded.size());
        assertEquals(userMsg, loaded.get(0));
        assertEquals(assistantMsg, loaded.get(1));
    }

    @Test
    void listsSessionsAndRejectsPathTraversal() throws IOException {
        PlainTextSessionStore store = new PlainTextSessionStore(tempDir);
        Path first = store.createSession("mistral");
        Path second = store.createSession("mistral");

        List<Path> sessions = store.listSessions();
        assertEquals(2, sessions.size());
        assertTrue(sessions.contains(first));
        assertTrue(sessions.contains(second));

        assertThrows(IllegalArgumentException.class, () -> store.resolveSession("../secret"));
        assertThrows(IllegalArgumentException.class, () -> store.resolveSession("sub/file"));
    }
}
