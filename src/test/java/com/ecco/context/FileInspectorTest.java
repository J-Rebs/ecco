package com.ecco.context;

import com.ecco.context.FileInspector.FileSnapshot;
import org.junit.jupiter.api.Test;
import org.junit.jupiter.api.io.TempDir;

import java.io.IOException;
import java.nio.file.Files;
import java.nio.file.Path;

import static org.junit.jupiter.api.Assertions.assertEquals;
import static org.junit.jupiter.api.Assertions.assertFalse;
import static org.junit.jupiter.api.Assertions.assertThrows;
import static org.junit.jupiter.api.Assertions.assertTrue;

class FileInspectorTest {

    @TempDir
    Path tempDir;

    private final FileInspector inspector = new FileInspector();

    @Test
    void readsTextFileWithLineNumbersAndLineRangeSlicing() throws IOException {
        Path sample = tempDir.resolve("Sample.java");
        Files.writeString(sample, "line one\nline two\nline three\nline four\n");

        FileSnapshot full = inspector.inspect(sample);
        assertFalse(full.directory());
        assertFalse(full.truncated());
        assertEquals(4, full.totalLines());
        assertTrue(full.content().contains("1: line one"));
        assertTrue(full.content().contains("4: line four"));

        FileSnapshot slice = inspector.inspect(sample, 2, 3, 1000);
        assertEquals(2, slice.startLine());
        assertEquals(3, slice.endLine());
        assertTrue(slice.truncated());
        assertTrue(slice.content().contains("2: line two"));
        assertTrue(slice.content().contains("3: line three"));
        assertFalse(slice.content().contains("1: line one"));
    }

    @Test
    void truncatesLargeFilesToContextBudgetAndRejectsBinaries() throws IOException {
        Path big = tempDir.resolve("big.txt");
        Files.writeString(big, "hello world from ecco\n".repeat(200));

        FileSnapshot snap = inspector.inspect(big, null, null, 200);
        assertTrue(snap.truncated());
        assertTrue(snap.content().length() <= 200);
        assertTrue(snap.endLine() < snap.totalLines());

        Path binary = tempDir.resolve("blob.bin");
        Files.write(binary, new byte[]{0x7f, 0x45, 0x4c, 0x46, 0x00, 0x01});
        assertThrows(IOException.class, () -> inspector.inspect(binary));
    }

    @Test
    void listsDirectoryTreeWhileIgnoringBuildAndGitFolders() throws IOException {
        Files.createDirectories(tempDir.resolve(".git"));
        Files.writeString(tempDir.resolve(".git/HEAD"), "ref: refs/heads/main\n");
        Files.createDirectories(tempDir.resolve("target"));
        Files.writeString(tempDir.resolve("target/app.jar"), "x");
        Files.createDirectories(tempDir.resolve("src"));
        Files.writeString(tempDir.resolve("src/Main.java"), "class Main {}");

        FileSnapshot dirSnap = inspector.inspect(tempDir);
        assertTrue(dirSnap.directory());
        assertTrue(dirSnap.content().contains("src/"));
        assertTrue(dirSnap.content().contains("src/Main.java"));
        assertFalse(dirSnap.content().contains(".git"));
        assertFalse(dirSnap.content().contains("target"));
    }
}
