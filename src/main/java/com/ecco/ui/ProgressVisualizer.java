package com.ecco.ui;

import com.ecco.model.ChatMetrics;

import java.io.PrintWriter;
import java.util.Locale;
import java.util.Map;
import java.util.concurrent.ConcurrentHashMap;
import java.util.concurrent.atomic.AtomicBoolean;
import java.util.concurrent.atomic.AtomicInteger;

/**
 * Lightweight terminal visualization for local inference progress.
 *
 * <p>Displays a live animated progress bar during model load / prompt evaluation /
 * deep thinking (calibrated from Ollama's real {@code prompt_eval_duration} metrics),
 * clears cleanly on the first streamed token, and prints a concise reply-budget
 * progress bar with measured {@code tok/s} after each turn.
 */
public class ProgressVisualizer {

    private static final String[] SPINNER = {"-", "\\", "|", "/"};
    private static final int BAR_WIDTH = 10;
    private static final long TICK_MS = 400L;
    /** ANSI: move cursor to col 1, clear full line, disable wrap while painting, re-enable wrap. */
    private static final String CLEAR_LINE = "\r\033[1G\033[2K";

    private final PrintWriter out;
    private final boolean interactive;
    private final Map<String, Double> promptSpeedByModel = new ConcurrentHashMap<>();

    public ProgressVisualizer(PrintWriter out, boolean interactive) {
        this.out = out;
        this.interactive = interactive;
    }

    public static ProgressVisualizer auto(PrintWriter out) {
        return new ProgressVisualizer(out, System.console() != null);
    }

    public PhaseHandle startThinking(String phaseLabel, String modelName, int estimatedPromptTokens) {
        double estPromptSpeed = promptSpeedByModel.getOrDefault(
                shortModelName(modelName),
                defaultPromptSpeed(modelName));
        double estimatedSeconds = Math.max(1.5, Math.max(32, estimatedPromptTokens) / estPromptSpeed);
        return new PhaseHandle(phaseLabel, shortModelName(modelName), estimatedPromptTokens, estimatedSeconds);
    }

    public void recordMetrics(String modelName, ChatMetrics metrics) {
        if (metrics == null || !metrics.hasData()) {
            return;
        }
        double pps = metrics.promptTokensPerSecond();
        if (pps > 0.5) {
            String key = shortModelName(modelName);
            promptSpeedByModel.merge(key, pps, (oldVal, newVal) -> (oldVal * 0.6) + (newVal * 0.4));
        }
    }

    public String formatReplyFooter(
            String modelName,
            ChatMetrics metrics,
            int replyBudgetTokens,
            double fallbackElapsedSec) {
        recordMetrics(modelName, metrics);
        String name = shortModelName(modelName);
        if (metrics == null || !metrics.hasData()) {
            return String.format(Locale.US, "[%s · %.1fs]", name, Math.max(0.0, fallbackElapsedSec));
        }
        int budget = Math.max(64, replyBudgetTokens);
        double fillRatio = Math.min(1.0, metrics.outputTokens() / (double) budget);
        String bar = renderBar(fillRatio, BAR_WIDTH);
        double outSpeed = metrics.outputTokensPerSecond();
        double promptSpeed = metrics.promptTokensPerSecond();
        double totalSec = metrics.totalSeconds() > 0 ? metrics.totalSeconds() : fallbackElapsedSec;

        StringBuilder sb = new StringBuilder();
        sb.append("[").append(name).append(" · reply ");
        if (metrics.outputTokens() <= budget) {
            sb.append(metrics.outputTokens()).append("/").append(budget).append(" tok ").append(bar);
        } else {
            sb.append(metrics.outputTokens()).append(" tok ").append(bar);
        }
        if (outSpeed > 0.0) {
            sb.append(String.format(Locale.US, " · %.1f tok/s", outSpeed));
        }
        if (promptSpeed > 0.0) {
            sb.append(String.format(Locale.US, " · prompt %.1f tok/s", promptSpeed));
        }
        sb.append(String.format(Locale.US, " · %.1fs]", Math.max(0.0, totalSec)));
        return sb.toString();
    }

    public static String renderBar(double ratio, int width) {
        double clamped = Math.max(0.0, Math.min(1.0, ratio));
        int filled = (int) Math.round(clamped * width);
        return "[" + "█".repeat(filled) + "░".repeat(Math.max(0, width - filled)) + "]";
    }

    public static String renderPulseBar(int step, int width) {
        int pos = step % width;
        StringBuilder sb = new StringBuilder("[");
        for (int i = 0; i < width; i++) {
            int dist = Math.abs(i - pos);
            sb.append(dist == 0 ? "█" : (dist == 1 ? "▓" : "░"));
        }
        sb.append("]");
        return sb.toString();
    }

    public static String shortModelName(String modelName) {
        if (modelName == null || modelName.isBlank()) {
            return "model";
        }
        String trimmed = modelName.trim();
        int slash = trimmed.lastIndexOf('/');
        String leaf = slash >= 0 ? trimmed.substring(slash + 1) : trimmed;
        int colon = leaf.indexOf(':');
        String stem = colon > 0 ? leaf.substring(0, colon) : leaf;
        if (stem.toLowerCase().startsWith("ministral-3-3b")) {
            return "Ministral-3-3B";
        }
        return stem.length() > 22 ? stem.substring(0, 22) : stem;
    }

    private static double defaultPromptSpeed(String modelName) {
        String lower = modelName == null ? "" : modelName.toLowerCase();
        return (lower.contains("ministral") && lower.contains("3b")) ? 26.0 : 14.0;
    }

    public final class PhaseHandle implements AutoCloseable {
        private final long startNanos = System.nanoTime();
        private final AtomicBoolean active = new AtomicBoolean(true);
        private final AtomicBoolean lineDirty = new AtomicBoolean(false);
        private final AtomicInteger generatedChunks = new AtomicInteger(0);
        private final Thread ticker;

        private PhaseHandle(String phaseLabel, String shortName, int estPromptTokens, double estSeconds) {
            if (!interactive) {
                this.ticker = null;
                return;
            }
            this.ticker = new Thread(() -> {
                int step = 0;
                String lastRendered = "";
                while (active.get()) {
                    double elapsed = (System.nanoTime() - startNanos) / 1_000_000_000.0;
                    String spin = SPINNER[step % SPINNER.length];
                    int chunks = generatedChunks.get();
                    String statusBody;
                    if (chunks > 0) {
                        double fill = Math.min(1.0, chunks / 320.0);
                        String bar = renderBar(fill, BAR_WIDTH);
                        statusBody = String.format(
                                Locale.US,
                                "%s [%s · %s] writing %s ~%d tok · %.1fs",
                                spin, phaseLabel, shortName, bar, chunks, elapsed);
                    } else {
                        String barPart;
                        if (elapsed < estSeconds * 0.95) {
                            double ratio = Math.min(0.95, elapsed / estSeconds);
                            int pct = (int) Math.round(ratio * 100.0);
                            barPart = renderBar(ratio, BAR_WIDTH) + " " + pct + "%";
                        } else {
                            barPart = renderPulseBar(step, BAR_WIDTH) + " loading";
                        }
                        statusBody = String.format(
                                Locale.US,
                                "%s [%s · %s] ~%d tok %s · %.1fs",
                                spin, phaseLabel, shortName, estPromptTokens, barPart, elapsed);
                    }
                    if (!statusBody.equals(lastRendered)) {
                        String ansiLine = CLEAR_LINE + "\033[?7l" + statusBody + "\033[?7h";
                        synchronized (out) {
                            if (active.get()) {
                                out.print(ansiLine);
                                out.flush();
                                lineDirty.set(true);
                                lastRendered = statusBody;
                            }
                        }
                    }
                    step++;
                    try {
                        Thread.sleep(TICK_MS);
                    } catch (InterruptedException e) {
                        Thread.currentThread().interrupt();
                        break;
                    }
                }
            }, "ecco-progress");
            this.ticker.setDaemon(true);
            this.ticker.start();
        }

        /** Records an incoming reply chunk so buffered mode transitions smoothly to "writing reply". */
        public void onTokenChunk() {
            generatedChunks.incrementAndGet();
        }

        public double elapsedSeconds() {
            return (System.nanoTime() - startNanos) / 1_000_000_000.0;
        }

        /** Stops the thinking bar and clears the current line before streaming tokens. */
        public void clearForOutput() {
            stop(true);
        }

        @Override
        public void close() {
            stop(true);
        }

        private void stop(boolean clearLine) {
            if (!active.compareAndSet(true, false)) {
                return;
            }
            if (ticker != null) {
                ticker.interrupt();
                try {
                    ticker.join(300);
                } catch (InterruptedException e) {
                    Thread.currentThread().interrupt();
                }
            }
            if (clearLine && lineDirty.compareAndSet(true, false)) {
                synchronized (out) {
                    out.print(CLEAR_LINE);
                    out.flush();
                }
            }
        }
    }
}
