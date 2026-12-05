package com.ecco.context;

import com.ecco.model.ChatMessage;

import java.util.ArrayDeque;
import java.util.Deque;
import java.util.List;

/**
 * Tier-2 "scrolling summary" memory for Ecco.
 *
 * <p>When older turns age out of {@code SessionMemory}'s hot working window,
 * this manager folds a compact, deterministic gist of those turns into a
 * bounded rolling summary (0 ms latency, zero extra RAM) instead of dropping
 * them completely. Users can also replace the rolling summary with an
 * LLM-distilled recap via {@code /compact}.
 */
public class ScrollingContextManager {

    public static final int DEFAULT_MAX_CHARS = 900;
    private static final int MAX_BULLET_CHARS = 120;

    private final int maxChars;
    private final Deque<String> bullets = new ArrayDeque<>();
    private String compactedSummary = "";
    private int currentChars = 0;

    public ScrollingContextManager() {
        this(DEFAULT_MAX_CHARS);
    }

    public ScrollingContextManager(int maxChars) {
        if (maxChars <= 0) {
            throw new IllegalArgumentException("maxChars must be positive");
        }
        this.maxChars = maxChars;
    }

    /**
     * Folds newly evicted working-memory messages into the rolling summary.
     *
     * @return {@code true} if the summary changed.
     */
    public boolean foldEvicted(List<ChatMessage> evicted) {
        if (evicted == null || evicted.isEmpty()) {
            return false;
        }
        boolean changed = false;
        for (ChatMessage msg : evicted) {
            if (msg.content().isBlank()) {
                continue;
            }
            String snippet = condense(msg.content(), MAX_BULLET_CHARS);
            String line = "- " + msg.role().name() + ": " + snippet;
            bullets.addLast(line);
            currentChars += line.length() + 1;
            changed = true;
        }
        trimToBudget();
        return changed;
    }

    public void replaceWithCompactedSummary(String summary) {
        bullets.clear();
        currentChars = 0;
        if (summary == null || summary.isBlank()) {
            compactedSummary = "";
            return;
        }
        String trimmed = summary.strip();
        compactedSummary = trimmed.length() <= maxChars
                ? trimmed
                : trimmed.substring(0, maxChars).stripTrailing() + "...";
    }

    public void clear() {
        bullets.clear();
        compactedSummary = "";
        currentChars = 0;
    }

    public boolean isEmpty() {
        return compactedSummary.isEmpty() && bullets.isEmpty();
    }

    public int bulletCount() {
        return bullets.size();
    }

    public String renderSection() {
        if (isEmpty()) {
            return "";
        }
        StringBuilder sb = new StringBuilder("## Earlier in This Session (Scrolling Summary)\n");
        if (!compactedSummary.isEmpty()) {
            sb.append(compactedSummary).append("\n");
        }
        for (String bullet : bullets) {
            sb.append(bullet).append("\n");
        }
        return sb.toString().stripTrailing();
    }

    private void trimToBudget() {
        int baseLen = compactedSummary.length();
        while (!bullets.isEmpty() && (baseLen + currentChars) > maxChars) {
            String removed = bullets.removeFirst();
            currentChars = Math.max(0, currentChars - (removed.length() + 1));
        }
    }

    private static String condense(String text, int limit) {
        String oneLine = text.replaceAll("\\s+", " ").trim();
        if (oneLine.length() <= limit) {
            return oneLine;
        }
        return oneLine.substring(0, limit - 3).stripTrailing() + "...";
    }
}
