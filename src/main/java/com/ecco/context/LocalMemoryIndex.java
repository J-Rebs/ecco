package com.ecco.context;

import com.ecco.model.ChatMessage;
import com.ecco.storage.PlainTextSessionStore;

import java.io.IOException;
import java.nio.charset.StandardCharsets;
import java.nio.file.Files;
import java.nio.file.Path;
import java.util.ArrayList;
import java.util.Comparator;
import java.util.HashMap;
import java.util.HashSet;
import java.util.List;
import java.util.Map;
import java.util.Objects;
import java.util.Set;

/**
 * Tier-3 local long-term memory retrieval using pure-Java BM25 keyword scoring.
 *
 * <p>Searches saved context files ({@code <storageDir>/context/*.md}) and past
 * plain-text session logs ({@code <storageDir>/session-*.txt}) with zero extra
 * model RAM or external vector database. Pulls only the top relevant snippets
 * for the current user question so the local model stays inside {@code num_ctx}.
 */
public class LocalMemoryIndex {

    private static final double BM25_K1 = 1.5;
    private static final double BM25_B = 0.75;
    private static final int MAX_SNIPPET_CHARS = 380;

    private static final Set<String> STOPWORDS = Set.of(
            "a", "an", "and", "are", "as", "at", "be", "but", "by", "can", "could",
            "did", "do", "does", "for", "from", "had", "has", "have", "he", "her",
            "here", "him", "his", "how", "if", "in", "into", "is", "it", "its",
            "just", "like", "me", "my", "no", "not", "of", "ok", "on", "or", "our",
            "out", "please", "she", "should", "so", "some", "tell", "that", "the",
            "their", "them", "then", "there", "these", "they", "this", "to", "too",
            "up", "us", "was", "we", "were", "what", "when", "where", "which",
            "who", "why", "will", "with", "would", "you", "your");

    public record SearchHit(String source, String snippet, double score) {
    }

    private record DocumentChunk(String source, String text, List<String> terms, long modifiedMillis) {
    }

    private final PlainTextSessionStore sessionStore;
    private final ContextFileStore contextStore;

    public LocalMemoryIndex(PlainTextSessionStore sessionStore, ContextFileStore contextStore) {
        this.sessionStore = Objects.requireNonNull(sessionStore, "sessionStore must not be null");
        this.contextStore = Objects.requireNonNull(contextStore, "contextStore must not be null");
    }

    /**
     * Searches saved context files and past sessions (excluding {@code activeSessionFile})
     * and returns the highest-scoring BM25 snippets within {@code maxTotalChars}.
     */
    public List<SearchHit> search(String query, Path activeSessionFile, int maxHits, int maxTotalChars)
            throws IOException {
        List<String> queryTerms = tokenize(query);
        if (queryTerms.isEmpty() || maxHits <= 0 || maxTotalChars <= 0) {
            return List.of();
        }

        List<DocumentChunk> chunks = collectChunks(activeSessionFile);
        if (chunks.isEmpty()) {
            return List.of();
        }

        int totalDocs = chunks.size();
        double avgDocLen = chunks.stream().mapToInt(c -> c.terms().size()).average().orElse(1.0);

        // Compute document frequency per query term.
        Set<String> uniqueQueryTerms = new HashSet<>(queryTerms);
        Map<String, Integer> docFreq = new HashMap<>();
        for (DocumentChunk chunk : chunks) {
            Set<String> seen = new HashSet<>(chunk.terms());
            for (String qt : uniqueQueryTerms) {
                if (seen.contains(qt)) {
                    docFreq.merge(qt, 1, Integer::sum);
                }
            }
        }

        long newestMod = chunks.stream().mapToLong(DocumentChunk::modifiedMillis).max().orElse(0L);
        List<SearchHit> scored = new ArrayList<>();

        for (DocumentChunk chunk : chunks) {
            Map<String, Integer> termFreq = new HashMap<>();
            for (String term : chunk.terms()) {
                if (uniqueQueryTerms.contains(term)) {
                    termFreq.merge(term, 1, Integer::sum);
                }
            }
            if (termFreq.isEmpty()) {
                continue;
            }

            double score = 0.0;
            int docLen = Math.max(1, chunk.terms().size());
            for (String qt : uniqueQueryTerms) {
                int tf = termFreq.getOrDefault(qt, 0);
                if (tf == 0) {
                    continue;
                }
                int df = docFreq.getOrDefault(qt, 0);
                double idf = Math.log(1.0 + (totalDocs - df + 0.5) / (df + 0.5));
                double denom = tf + BM25_K1 * (1.0 - BM25_B + BM25_B * (docLen / avgDocLen));
                score += idf * ((tf * (BM25_K1 + 1.0)) / denom);
            }

            // Mild recency boost (up to +10%) so newer notes win tie-breakers.
            if (newestMod > 0 && chunk.modifiedMillis() > 0) {
                long ageDays = Math.max(0L, (newestMod - chunk.modifiedMillis()) / 86_400_000L);
                score *= 1.0 + (0.10 / (1.0 + ageDays));
            }

            if (score > 0.0) {
                scored.add(new SearchHit(chunk.source(), clip(chunk.text(), MAX_SNIPPET_CHARS), score));
            }
        }

        scored.sort(Comparator.comparingDouble(SearchHit::score).reversed());

        List<SearchHit> selected = new ArrayList<>();
        int usedChars = 0;
        for (SearchHit hit : scored) {
            if (selected.size() >= maxHits) {
                break;
            }
            if (usedChars + hit.snippet().length() > maxTotalChars && !selected.isEmpty()) {
                break;
            }
            selected.add(hit);
            usedChars += hit.snippet().length();
        }
        return selected;
    }

    private List<DocumentChunk> collectChunks(Path activeSessionFile) throws IOException {
        List<DocumentChunk> chunks = new ArrayList<>();
        Path normalizedActive = activeSessionFile == null ? null : activeSessionFile.toAbsolutePath().normalize();

        // 1. Saved Markdown context files (skip default empty template boilerplate)
        for (Path ctxFile : contextStore.list()) {
            long modified = Files.getLastModifiedTime(ctxFile).toMillis();
            String source = "context/" + ctxFile.getFileName();
            String content = Files.readString(ctxFile, StandardCharsets.UTF_8);
            for (String para : content.split("\\R\\s*\\R")) {
                String trimmed = para.trim();
                if (trimmed.length() < 12 || isDefaultTemplateBoilerplate(trimmed)) {
                    continue;
                }
                List<String> terms = tokenize(trimmed);
                if (!terms.isEmpty()) {
                    chunks.add(new DocumentChunk(source, trimmed, terms, modified));
                }
            }
        }

        // 2. Past session transcripts grouped into USER+ASSISTANT exchange pairs
        //    (skip the active session already in working memory)
        for (Path sessionFile : sessionStore.listSessions()) {
            Path norm = sessionFile.toAbsolutePath().normalize();
            if (norm.equals(normalizedActive)) {
                continue;
            }
            long modified = Files.getLastModifiedTime(norm).toMillis();
            String source = PlainTextSessionStore.stripExtension(norm.getFileName().toString());
            List<ChatMessage> messages = sessionStore.loadMessages(norm);
            for (int i = 0; i < messages.size(); i++) {
                ChatMessage msg = messages.get(i);
                String text;
                if (msg.role() == ChatMessage.Role.USER
                        && i + 1 < messages.size()
                        && messages.get(i + 1).role() == ChatMessage.Role.ASSISTANT) {
                    ChatMessage reply = messages.get(++i);
                    text = "Q: " + msg.content().trim() + " | A: " + reply.content().trim();
                } else {
                    text = msg.role().name() + ": " + msg.content().trim();
                }
                List<String> terms = tokenize(text);
                if (terms.size() >= 3) {
                    chunks.add(new DocumentChunk(source, text, terms, modified));
                }
            }
        }
        return chunks;
    }

    private static boolean isDefaultTemplateBoilerplate(String paragraph) {
        String lower = paragraph.toLowerCase();
        return lower.equals("# ecco context")
                || lower.startsWith("durable notes and summaries created by ecco");
    }

    static List<String> tokenize(String text) {
        if (text == null || text.isBlank()) {
            return List.of();
        }
        String[] raw = text.toLowerCase().split("[^a-z0-9]+");
        List<String> terms = new ArrayList<>();
        for (String token : raw) {
            if (token.length() >= 2 && !STOPWORDS.contains(token)) {
                terms.add(token);
            }
        }
        return terms;
    }

    private static String clip(String text, int maxChars) {
        String compact = text.replaceAll("\\s+", " ").trim();
        if (compact.length() <= maxChars) {
            return compact;
        }
        return compact.substring(0, maxChars - 3).stripTrailing() + "...";
    }
}
