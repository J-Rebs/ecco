package com.ecco.context;

import com.ecco.model.ChatMessage;
import com.ecco.storage.PlainTextSessionStore;

import java.io.IOException;
import java.nio.charset.StandardCharsets;
import java.nio.file.Files;
import java.nio.file.Path;
import java.time.Duration;
import java.time.Instant;
import java.time.LocalDate;
import java.time.ZoneId;
import java.time.format.DateTimeFormatter;
import java.util.ArrayList;
import java.util.Comparator;
import java.util.HashMap;
import java.util.HashSet;
import java.util.List;
import java.util.Map;
import java.util.Objects;
import java.util.Set;
import java.util.regex.Matcher;
import java.util.regex.Pattern;

/**
 * Tier-3 local long-term memory retrieval using pure-Java temporal-aware BM25.
 *
 * <p>Searches saved context files ({@code <storageDir>/context/*.md}) and past
 * plain-text session logs ({@code <storageDir>/session-*.txt}) using each
 * message's stored timestamp:
 * <ul>
 *   <li>Detects natural time clues in the query ({@code today}, {@code yesterday},
 *       {@code last night}, {@code last week}, or explicit {@code YYYY-MM-DD} dates)
 *       and boosts memories from the matching time window.</li>
 *   <li>Stamps each returned snippet with a human-readable relative time label
 *       (e.g., {@code yesterday 07:40}) so the model never confuses an old chat
 *       with the current conversation.</li>
 *   <li>Enforces a strict relevance threshold for {@link #autoRecall} so generic
 *       conversational follow-ups never inject distracting low-relevance snippets.</li>
 * </ul>
 */
public class LocalMemoryIndex {

    private static final double BM25_K1 = 1.5;
    private static final double BM25_B = 0.75;
    private static final int MAX_SNIPPET_CHARS = 380;

    /** Minimum BM25 score required before automatically injecting a snippet into a turn. */
    private static final double AUTO_RECALL_MIN_SCORE = 2.0;

    private static final Pattern ISO_DATE_PATTERN = Pattern.compile("\\b(20\\d{2}-\\d{2}-\\d{2})\\b");
    private static final DateTimeFormatter TIME_FMT = DateTimeFormatter.ofPattern("HH:mm");
    private static final DateTimeFormatter DATE_TIME_FMT = DateTimeFormatter.ofPattern("yyyy-MM-dd HH:mm");

    private static final Set<String> STOPWORDS = Set.of(
            "a", "about", "all", "also", "an", "and", "any", "are", "as", "at", "back", "be",
            "better", "but", "by", "can", "code", "could", "curl", "curls", "cutoff", "did",
            "do", "does", "few", "figure", "file", "files", "for", "from", "get", "going",
            "got", "had", "has", "have", "he", "help", "her", "here", "hey", "him", "his",
            "how", "if", "in", "into", "is", "it", "its", "just", "know", "larger", "let",
            "like", "make", "makes", "me", "more", "most", "my", "need", "no", "not", "now",
            "of", "ok", "on", "or", "our", "out", "please", "reply", "search", "searches",
            "sense", "she", "should", "so", "some", "soom", "tell", "that", "the", "their",
            "them", "then", "there", "these", "they", "this", "to", "too", "tool", "tooling",
            "tools", "up", "us", "use", "using", "want", "was", "we", "web", "were", "what",
            "when", "where", "which", "who", "why", "will", "window", "with", "would", "you", "your");

    public record SearchHit(
            String source,
            String snippet,
            double score,
            Instant timestamp,
            String timeLabel,
            int matchedTerms) {
    }

    enum TemporalHintType {
        NONE, TODAY, YESTERDAY, LAST_NIGHT, LAST_WEEK, EXACT_DATE
    }

    record TemporalHint(TemporalHintType type, LocalDate exactDate) {
        boolean isExplicit() {
            return type != TemporalHintType.NONE;
        }
    }

    private record DocumentChunk(
            String source,
            String text,
            List<String> terms,
            Instant timestamp) {
    }

    private final PlainTextSessionStore sessionStore;
    private final ContextFileStore contextStore;
    private final ZoneId zone;

    public LocalMemoryIndex(PlainTextSessionStore sessionStore, ContextFileStore contextStore) {
        this(sessionStore, contextStore, ZoneId.systemDefault());
    }

    LocalMemoryIndex(PlainTextSessionStore sessionStore, ContextFileStore contextStore, ZoneId zone) {
        this.sessionStore = Objects.requireNonNull(sessionStore, "sessionStore must not be null");
        this.contextStore = Objects.requireNonNull(contextStore, "contextStore must not be null");
        this.zone = Objects.requireNonNull(zone, "zone must not be null");
    }

    /**
     * Manual search (used by {@code /recall <keywords>}): returns all positive-scoring
     * matches ranked by temporal-aware BM25.
     */
    public List<SearchHit> search(String query, Path activeSessionFile, int maxHits, int maxTotalChars)
            throws IOException {
        return searchAt(query, activeSessionFile, maxHits, maxTotalChars, Instant.now(), false);
    }

    /**
     * Automatic per-turn recall: applies a strict relevance threshold (minimum score
     * and distinct term overlap) so generic follow-ups do not pull distracting noise.
     */
    public List<SearchHit> autoRecall(String query, Path activeSessionFile, int maxHits, int maxTotalChars)
            throws IOException {
        return searchAt(query, activeSessionFile, maxHits, maxTotalChars, Instant.now(), true);
    }

    List<SearchHit> searchAt(
            String query,
            Path activeSessionFile,
            int maxHits,
            int maxTotalChars,
            Instant now,
            boolean strictThreshold) throws IOException {
        if (query == null || query.isBlank() || maxHits <= 0 || maxTotalChars <= 0) {
            return List.of();
        }
        TemporalHint timeHint = parseTemporalHint(query, now, zone);
        List<String> queryTerms = tokenize(query);
        if (queryTerms.isEmpty()) {
            return List.of();
        }

        List<DocumentChunk> chunks = collectChunks(activeSessionFile);
        if (chunks.isEmpty()) {
            return List.of();
        }

        int totalDocs = chunks.size();
        double avgDocLen = chunks.stream().mapToInt(c -> c.terms().size()).average().orElse(1.0);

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

            double bm25 = 0.0;
            int docLen = Math.max(1, chunk.terms().size());
            for (String qt : uniqueQueryTerms) {
                int tf = termFreq.getOrDefault(qt, 0);
                if (tf == 0) {
                    continue;
                }
                int df = docFreq.getOrDefault(qt, 0);
                double idf = Math.log(1.0 + (totalDocs - df + 0.5) / (df + 0.5));
                double denom = tf + BM25_K1 * (1.0 - BM25_B + BM25_B * (docLen / avgDocLen));
                bm25 += idf * ((tf * (BM25_K1 + 1.0)) / denom);
            }

            int distinctMatches = termFreq.size();
            double temporalMultiplier = temporalBoost(chunk.timestamp(), timeHint, now, zone);
            double finalScore = bm25 * temporalMultiplier;

            if (strictThreshold) {
                int minTermsRequired = timeHint.isExplicit() ? 1 : 2;
                if (distinctMatches < minTermsRequired || finalScore < AUTO_RECALL_MIN_SCORE) {
                    continue;
                }
            }

            if (finalScore > 0.0) {
                String label = formatRelativeTime(chunk.timestamp(), now, zone);
                scored.add(new SearchHit(
                        chunk.source(),
                        clip(chunk.text(), MAX_SNIPPET_CHARS),
                        finalScore,
                        chunk.timestamp(),
                        label,
                        distinctMatches));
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

    static TemporalHint parseTemporalHint(String query, Instant now, ZoneId zone) {
        String lower = query.toLowerCase();
        Matcher dateMatcher = ISO_DATE_PATTERN.matcher(lower);
        if (dateMatcher.find()) {
            try {
                return new TemporalHint(TemporalHintType.EXACT_DATE, LocalDate.parse(dateMatcher.group(1)));
            } catch (RuntimeException ignored) {
                // Fall through to relative phrases.
            }
        }
        if (lower.contains("yesterday")) {
            return new TemporalHint(TemporalHintType.YESTERDAY, null);
        }
        if (lower.contains("last night")) {
            return new TemporalHint(TemporalHintType.LAST_NIGHT, null);
        }
        if (lower.contains("today") || lower.contains("this morning") || lower.contains("just now")
                || lower.contains("earlier today")) {
            return new TemporalHint(TemporalHintType.TODAY, null);
        }
        if (lower.contains("last week") || lower.contains("few days ago") || lower.contains("earlier this week")) {
            return new TemporalHint(TemporalHintType.LAST_WEEK, null);
        }
        return new TemporalHint(TemporalHintType.NONE, null);
    }

    static double temporalBoost(Instant chunkTime, TemporalHint hint, Instant now, ZoneId zone) {
        if (chunkTime == null) {
            return 1.0;
        }
        LocalDate today = now.atZone(zone).toLocalDate();
        LocalDate chunkDate = chunkTime.atZone(zone).toLocalDate();
        long ageHours = Math.max(0L, Duration.between(chunkTime, now).toHours());

        return switch (hint.type()) {
            case TODAY -> chunkDate.equals(today) ? 1.85 : 0.55;
            case YESTERDAY -> chunkDate.equals(today.minusDays(1)) ? 2.0 : 0.55;
            case LAST_NIGHT -> {
                boolean lastNightWindow = ageHours >= 6 && ageHours <= 36
                        && (chunkDate.equals(today.minusDays(1)) || chunkDate.equals(today));
                yield lastNightWindow ? 1.9 : 0.6;
            }
            case LAST_WEEK -> {
                long daysAgo = Math.max(0L, today.toEpochDay() - chunkDate.toEpochDay());
                yield (daysAgo >= 2 && daysAgo <= 10) ? 1.65 : 0.7;
            }
            case EXACT_DATE -> chunkDate.equals(hint.exactDate()) ? 2.2 : 0.5;
            case NONE -> 1.0 + (0.25 / (1.0 + (ageHours / 12.0)));
        };
    }

    static String formatRelativeTime(Instant chunkTime, Instant now, ZoneId zone) {
        if (chunkTime == null) {
            return "unknown time";
        }
        LocalDate today = now.atZone(zone).toLocalDate();
        var zoned = chunkTime.atZone(zone);
        LocalDate date = zoned.toLocalDate();
        if (date.equals(today)) {
            return "today " + TIME_FMT.format(zoned);
        }
        if (date.equals(today.minusDays(1))) {
            return "yesterday " + TIME_FMT.format(zoned);
        }
        return DATE_TIME_FMT.format(zoned);
    }

    private List<DocumentChunk> collectChunks(Path activeSessionFile) throws IOException {
        List<DocumentChunk> chunks = new ArrayList<>();
        Path normalizedActive = activeSessionFile == null ? null : activeSessionFile.toAbsolutePath().normalize();

        // 1. Saved Markdown context files (skip default empty template boilerplate)
        for (Path ctxFile : contextStore.list()) {
            Instant modified = Files.getLastModifiedTime(ctxFile).toInstant();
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

        // 2. Past session transcripts grouped into timestamped USER+ASSISTANT pairs
        for (Path sessionFile : sessionStore.listSessions()) {
            Path norm = sessionFile.toAbsolutePath().normalize();
            if (norm.equals(normalizedActive)) {
                continue;
            }
            String source = PlainTextSessionStore.stripExtension(norm.getFileName().toString());
            List<ChatMessage> messages = sessionStore.loadMessages(norm);
            for (int i = 0; i < messages.size(); i++) {
                ChatMessage msg = messages.get(i);
                Instant ts = msg.timestamp();
                String text;
                if (msg.role() == ChatMessage.Role.USER
                        && i + 1 < messages.size()
                        && messages.get(i + 1).role() == ChatMessage.Role.ASSISTANT) {
                    ChatMessage reply = messages.get(++i);
                    ts = reply.timestamp();
                    text = "Q: " + msg.content().trim() + " | A: " + reply.content().trim();
                } else {
                    text = msg.role().name() + ": " + msg.content().trim();
                }
                List<String> terms = tokenize(text);
                if (terms.size() >= 3) {
                    chunks.add(new DocumentChunk(source, text, terms, ts));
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
