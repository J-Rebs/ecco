package com.ecco.context;

import org.junit.jupiter.api.Test;
import org.junit.jupiter.api.io.TempDir;

import java.io.IOException;
import java.nio.file.Files;
import java.nio.file.Path;
import java.util.List;

import static org.junit.jupiter.api.Assertions.assertEquals;
import static org.junit.jupiter.api.Assertions.assertThrows;
import static org.junit.jupiter.api.Assertions.assertTrue;

class ContextFileStoreTest {

    @TempDir
    Path tempDir;

    @Test
    void createsDefaultContextSavesNotesAndTruncatesOnLoad() throws IOException {
        ContextFileStore store = new ContextFileStore(tempDir);

        Path defaultFile = store.ensureDefaultContextFile();
        assertTrue(Files.exists(defaultFile));
        assertEquals("ecco-context.md", defaultFile.getFileName().toString());

        store.appendNote("ecco-context", "Project uses Java 21 and Maven.");
        String loaded = store.load("ecco-context", 1000);
        assertTrue(loaded.contains("Project uses Java 21 and Maven."));

        store.save("architecture-notes", "# Notes\n" + "detail ".repeat(100));
        String truncated = store.load("architecture-notes", 60);
        assertTrue(truncated.contains("(truncated to fit context budget)"));

        List<Path> files = store.list();
        assertEquals(2, files.size());
    }

    @Test
    void rejectsPathTraversalInContextNames() throws IOException {
        ContextFileStore store = new ContextFileStore(tempDir);
        assertThrows(IllegalArgumentException.class, () -> store.resolve("../escape"));
        assertThrows(IllegalArgumentException.class, () -> store.resolve("sub/file"));
        assertThrows(IllegalArgumentException.class, () -> store.resolve("   "));
    }
}
