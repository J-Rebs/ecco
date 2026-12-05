package com.ecco.context;

import com.ecco.context.LocalMemoryIndex.SearchHit;
import com.ecco.model.ChatMessage;
import com.ecco.model.ChatMessage.Role;
import com.ecco.storage.PlainTextSessionStore;
import org.junit.jupiter.api.Test;
import org.junit.jupiter.api.io.TempDir;

import java.io.IOException;
import java.nio.file.Path;
import java.time.Instant;
import java.time.ZoneOffset;
import java.util.List;

import static org.junit.jupiter.api.Assertions.assertEquals;
import static org.junit.jupiter.api.Assertions.assertFalse;
import static org.junit.jupiter.api.Assertions.assertTrue;

class ScrollingAndRecallTest {

    @TempDir
    Path tempDir;

    @Test
    void scrollingContextFoldsEvictedTurnsWithinBudgetAndSupportsCompaction() {
        ScrollingContextManager manager = new ScrollingContextManager(160);
        assertTrue(manager.isEmpty());

        manager.foldEvicted(List.of(
                ChatMessage.of(Role.USER, "First topic about Java virtual memory"),
                ChatMessage.of(Role.ASSISTANT, "Explained mmap and page cache"),
                ChatMessage.of(Role.USER, "Second topic about BM25 ranking"),
                ChatMessage.of(Role.ASSISTANT, "Explained TF-IDF length normalization")));

        String rendered = manager.renderSection();
        assertTrue(rendered.contains("Scrolling Summary"));
        assertTrue(rendered.contains("BM25") || rendered.contains("TF-IDF"));
        assertTrue(rendered.length() <= 230);

        manager.replaceWithCompactedSummary("- Discussed mmap and BM25 local recall.");
        assertEquals(0, manager.bulletCount());
        assertTrue(manager.renderSection().contains("Discussed mmap and BM25"));
    }

    @Test
    void localMemoryIndexRanksRelevantPastSessionsAndContextViaBm25() throws IOException {
        PlainTextSessionStore sessionStore = new PlainTextSessionStore(tempDir);
        ContextFileStore contextStore = new ContextFileStore(tempDir);

        contextStore.save("mac-specs", "# Hardware\nApple M2 with 8GB unified memory and 4 performance cores.");

        Path pastSession = sessionStore.createSession("mistral");
        sessionStore.appendMessage(pastSession, ChatMessage.of(Role.USER, "How does mmap prevent freezes?"));
        sessionStore.appendMessage(pastSession, ChatMessage.of(Role.ASSISTANT,
                "CPU mmap keeps weights in pageable file cache so macOS can drop clean pages instead of freezing."));

        // Active session should be excluded so working memory isn't duplicated.
        Path activeSession = tempDir.resolve("session-active.txt");
        sessionStore.appendMessage(activeSession, ChatMessage.of(Role.USER, "mmap active turn"));

        LocalMemoryIndex index = new LocalMemoryIndex(sessionStore, contextStore);

        List<SearchHit> mmapHits = index.search("why does mmap stop macOS freezes", activeSession, 2, 800);
        assertFalse(mmapHits.isEmpty());
        assertTrue(mmapHits.get(0).snippet().contains("pageable file cache"));

        List<SearchHit> hwHits = index.search("how many performance cores on Apple M2", activeSession, 2, 800);
        assertFalse(hwHits.isEmpty());
        assertTrue(hwHits.get(0).source().contains("mac-specs.md"));
        assertTrue(hwHits.get(0).snippet().contains("performance cores"));
    }

    @Test
    void temporalCuesBoostMatchingDayAndAutoRecallRejectsGenericNoise() throws IOException {
        PlainTextSessionStore sessionStore = new PlainTextSessionStore(tempDir);
        ContextFileStore contextStore = new ContextFileStore(tempDir);

        Instant now = Instant.parse("2026-12-05T16:00:00Z");
        Instant yesterday = Instant.parse("2026-12-04T14:00:00Z");
        Instant todayMorning = Instant.parse("2026-12-05T14:00:00Z");

        Path oldSession = tempDir.resolve("session-2026-12-04_08-00-00.txt");
        sessionStore.appendMessage(oldSession, new ChatMessage(
                Role.USER, "Talk about kubernetes pods", yesterday));
        sessionStore.appendMessage(oldSession, new ChatMessage(
                Role.ASSISTANT, "Yesterday kubernetes deployment used replicas.", yesterday));

        Path todaySession = tempDir.resolve("session-2026-12-05_08-00-00.txt");
        sessionStore.appendMessage(todaySession, new ChatMessage(
                Role.USER, "Talk about kubernetes pods", todayMorning));
        sessionStore.appendMessage(todaySession, new ChatMessage(
                Role.ASSISTANT, "Today kubernetes deployment uses helm charts.", todayMorning));

        LocalMemoryIndex index = new LocalMemoryIndex(sessionStore, contextStore, ZoneOffset.UTC);

        // Explicit "yesterday" cue must rank yesterday's matching chat above today's identical keywords.
        List<SearchHit> yesterdayHits = index.searchAt(
                "what did we say about kubernetes yesterday?", null, 2, 800, now, false);
        assertEquals(2, yesterdayHits.size());
        assertTrue(yesterdayHits.get(0).snippet().contains("Yesterday kubernetes"));
        assertTrue(yesterdayHits.get(0).timeLabel().startsWith("yesterday"));

        // Explicit "today" cue must rank today's chat first.
        List<SearchHit> todayHits = index.searchAt(
                "what did we say about kubernetes today?", null, 2, 800, now, false);
        assertTrue(todayHits.get(0).snippet().contains("Today kubernetes"));
        assertTrue(todayHits.get(0).timeLabel().startsWith("today"));

        // Generic conversational follow-up must NOT trigger distracting auto-recall!
        List<SearchHit> noisyAuto = index.searchAt(
                "you got cutoff? do you need a larger reply window?", null, 2, 800, now, true);
        assertTrue(noisyAuto.isEmpty());
    }
}
