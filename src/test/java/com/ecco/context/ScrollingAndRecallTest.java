package com.ecco.context;

import com.ecco.context.LocalMemoryIndex.SearchHit;
import com.ecco.model.ChatMessage;
import com.ecco.model.ChatMessage.Role;
import com.ecco.storage.PlainTextSessionStore;
import org.junit.jupiter.api.Test;
import org.junit.jupiter.api.io.TempDir;

import java.io.IOException;
import java.nio.file.Path;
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
}
