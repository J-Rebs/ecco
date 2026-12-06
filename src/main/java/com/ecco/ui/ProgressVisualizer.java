package com.ecco.ui;

import com.ecco.model.ChatMetrics;
import com.ecco.model.InferenceObserver;

import java.io.PrintWriter;
import java.util.Locale;
import java.util.Map;
import java.util.concurrent.ConcurrentHashMap;
import java.util.concurrent.atomic.AtomicBoolean;
import java.util.concurrent.atomic.AtomicInteger;
import java.util.concurrent.atomic.AtomicLong;
import java.util.concurrent.atomic.AtomicReference;

/**
 * Explicit mode-and-percentage terminal visualizer for local LLM inference.
 *
 * <p>Always displays the current operational mode in plain English with percentage
 * progress so the user never wonders whether Ecco is loading weights, processing
 * prompt tokens, writing a reply, or executing a tool:
 * <ul>
 *   <li>{@code [MODE: SENDING]} — Dispatching prompt &amp; routed tool schemas.</li>
 *   <li>{@code [MODE: LOADING MODEL]} — Warming cold GGUF weights into RAM/GPU
 *       ({@code ~X%} complete; transitions automatically as soon as Ollama {@code /api/ps}
 *       confirms residency).</li>
 *   <li>{@code [MODE: PROCESSING]} — Reading/prefilling input prompt tokens into KV cache ({@code ~X%}).</li>
 *   <li>{@code [MODE: WRITING]} — Generating reply tokens ({@code X%} of reply cap, live {@code tok/s}).</li>
 *   <li>{@code [MODE: TOOL CALL]} / {@code [MODE: RUNNING TOOL]} — Requesting or executing a tool.</li>
 * </ul>
 */
public class ProgressVisualizer {

    public enum Stage {
        SEND,
        LOAD,
        PROCESS,
        WRITE,
        TOOL
    }

    public record TurnSnapshot(
            Stage stage,
            String actorLabel,
            int estimatedPromptTokens,
            int toolCount,
            int payloadBytes,
            boolean coldModelLoad,
            double elapsedSeconds,
            double stageElapsedSeconds,
            double prepSeconds,
            double writeSeconds,
            double estimatedLoadSeconds,
            double estimatedProcessSeconds,
            int estimatedOutputTokens,
            int replyBudgetTokens,
            String requestedToolName,
            int tickStep) {

        /** Convenience constructor matching earlier 15-field callers. */
        public TurnSnapshot(
                Stage stage,
                String actorLabel,
                int estimatedPromptTokens,
                int toolCount,
                int payloadBytes,
                boolean coldModelLoad,
                double elapsedSeconds,
                double prepSeconds,
                double writeSeconds,
                double estimatedLoadSeconds,
                double estimatedProcessSeconds,
                int estimatedOutputTokens,
                int replyBudgetTokens,
                String requestedToolName,
                int tickStep) {
            this(stage, actorLabel, estimatedPromptTokens, toolCount, payloadBytes, coldModelLoad,
                    elapsedSeconds, elapsedSeconds, prepSeconds, writeSeconds,
                    estimatedLoadSeconds, estimatedProcessSeconds, estimatedOutputTokens,
                    replyBudgetTokens, requestedToolName, tickStep);
        }
    }

    private static final String[] SPINNER = {"⠋", "⠙", "⠹", "⠸", "⠼", "⠴", "⠦", "⠧", "⠇", "⠏"};
    private static final int BAR_WIDTH = 8;
    private static final long TICK_MS = 200L;
    private static final long MIN_SEND_VISIBLE_NANOS = 180_000_000L;
    private static final long MAX_UNWIRED_SEND_NANOS = 450_000_000L;
    private static final String CLEAR_LINE = "\r\033[1G\033[2K";

    private static final String RESET = "\033[0m";
    private static final String BOLD = "\033[1m";
    private static final String DIM = "\033[2m";
    private static final String BRIGHT_CYAN = "\033[1;96m";
    private static final String BRIGHT_MAGENTA = "\033[1;95m";
    private static final String BRIGHT_YELLOW = "\033[1;93m";
    private static final String BRIGHT_GREEN = "\033[1;92m";

    private final PrintWriter out;
    private final boolean interactive;
    private final Map<String, Double> promptSpeedByModel = new ConcurrentHashMap<>();
    private final Map<String, Double> loadSecondsByModel = new ConcurrentHashMap<>();

    public ProgressVisualizer(PrintWriter out, boolean interactive) {
        this.out = out;
        this.interactive = interactive;
    }

    public static ProgressVisualizer auto(PrintWriter out) {
        return new ProgressVisualizer(out, System.console() != null);
    }

    public PhaseHandle startThinking(String phaseLabel, String modelName, int estimatedPromptTokens) {
        return startTurn(phaseLabel, modelName, estimatedPromptTokens, 0, 600);
    }

    public PhaseHandle startTurn(
            String phaseLabel,
            String modelName,
            int estimatedPromptTokens,
            int toolCount,
            int replyBudgetTokens) {
        String shortName = shortModelName(modelName);
        String actor = formatActorLabel(phaseLabel, shortName);
        double estPromptSpeed = promptSpeedByModel.getOrDefault(shortName, defaultPromptSpeed(modelName));
        double estProcessSec = Math.max(0.8, Math.max(24, estimatedPromptTokens) / estPromptSpeed);
        double estLoadSec = loadSecondsByModel.getOrDefault(shortName, defaultLoadSeconds(modelName));
        return new PhaseHandle(
                actor,
                Math.max(1, estimatedPromptTokens),
                Math.max(0, toolCount),
                Math.max(64, replyBudgetTokens),
                estLoadSec,
                estProcessSec);
    }

    /** Displays a clean single-line mode indicator while an approved local/web tool executes. */
    public AutoCloseable startToolExecution(String toolName) {
        if (!interactive) {
            return () -> {};
        }
        AtomicBoolean active = new AtomicBoolean(true);
        AtomicBoolean dirty = new AtomicBoolean(false);
        long startNs = System.nanoTime();
        Thread ticker = new Thread(() -> {
            int step = 0;
            while (active.get()) {
                double elapsed = (System.nanoTime() - startNs) / 1_000_000_000.0;
                String spin = SPINNER[step % SPINNER.length];
                String pulse = renderPulseBar(step, BAR_WIDTH);
                String body = BRIGHT_CYAN + spin + RESET
                        + " [" + BRIGHT_CYAN + "MODE: RUNNING TOOL" + RESET + "] "
                        + BOLD + toolName + RESET + " · executing " + pulse
                        + DIM + String.format(Locale.US, " · %.1fs", elapsed) + RESET;
                String ansiLine = CLEAR_LINE + "\033[?7l" + body + "\033[?7h";
                synchronized (out) {
                    if (active.get()) {
                        out.print(ansiLine);
                        out.flush();
                        dirty.set(true);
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
        }, "ecco-tool-progress");
        ticker.setDaemon(true);
        ticker.start();

        return () -> {
            if (!active.compareAndSet(true, false)) {
                return;
            }
            ticker.interrupt();
            try {
                ticker.join(250);
            } catch (InterruptedException e) {
                Thread.currentThread().interrupt();
            }
            if (dirty.compareAndSet(true, false)) {
                synchronized (out) {
                    out.print(CLEAR_LINE);
                    out.flush();
                }
            }
        };
    }

    public void recordMetrics(String modelName, ChatMetrics metrics) {
        if (metrics == null || !metrics.hasData()) {
            return;
        }
        String key = shortModelName(modelName);
        double pps = metrics.promptTokensPerSecond();
        if (pps > 0.5) {
            promptSpeedByModel.merge(key, pps, (oldVal, newVal) -> (oldVal * 0.6) + (newVal * 0.4));
        }
        double loadSec = metrics.loadSeconds();
        if (loadSec >= 0.4) {
            loadSecondsByModel.merge(key, loadSec, (oldVal, newVal) -> (oldVal * 0.5) + (newVal * 0.5));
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
        double loadSec = metrics.loadSeconds();
        double totalSec = metrics.totalSeconds() > 0 ? metrics.totalSeconds() : fallbackElapsedSec;

        StringBuilder sb = new StringBuilder("[");
        sb.append(name);

        if (loadSec >= 0.25) {
            sb.append(String.format(Locale.US, " · load %.1fs →", loadSec));
        } else {
            sb.append(" ·");
        }

        if (metrics.promptTokens() > 0) {
            sb.append(" proc ").append(metrics.promptTokens()).append(" tok");
            if (promptSpeed > 0.0) {
                sb.append(String.format(Locale.US, " (%.1f tok/s)", promptSpeed));
            }
            sb.append(" →");
        }

        sb.append(" wrote ");
        if (metrics.outputTokens() <= budget) {
            sb.append(metrics.outputTokens()).append("/").append(budget).append(" tok ").append(bar);
        } else {
            sb.append(metrics.outputTokens()).append(" tok ").append(bar);
        }
        if (outSpeed > 0.0) {
            sb.append(String.format(Locale.US, " (%.1f tok/s)", outSpeed));
        }
        sb.append(String.format(Locale.US, " · %.1fs]", Math.max(0.0, totalSec)));
        return sb.toString();
    }

    /**
     * Pure, deterministic formatter for any {@link TurnSnapshot} (used both by the
     * live terminal ticker and by unit tests).
     */
    public static String formatSnapshot(TurnSnapshot snap, boolean ansi) {
        String spin = style(SPINNER[Math.floorMod(snap.tickStep(), SPINNER.length)], BRIGHT_CYAN, ansi);
        String actor = style(snap.actorLabel(), BOLD, ansi);
        String elapsed = style(String.format(Locale.US, " · %.1fs", Math.max(0.0, snap.elapsedSeconds())), DIM, ansi);

        return switch (snap.stage()) {
            case SEND -> {
                String mode = "[" + style("MODE: SENDING", BRIGHT_CYAN, ansi) + "]";
                String toolsInfo = snap.toolCount() > 0
                        ? " (+" + snap.toolCount() + (snap.toolCount() == 1 ? " tool)" : " tools)")
                        : "";
                yield spin + " " + mode + " " + actor
                        + " · passing ~" + snap.estimatedPromptTokens() + " tok" + toolsInfo + elapsed;
            }
            case LOAD -> {
                String mode = "[" + style("MODE: LOADING MODEL", BRIGHT_MAGENTA, ansi) + "]";
                double ratio = asymptoticRatio(snap.stageElapsedSeconds(), snap.estimatedLoadSeconds());
                int pct = Math.max(1, (int) Math.round(ratio * 100.0));
                String bar = renderBar(ratio, BAR_WIDTH);
                yield spin + " " + mode + " " + actor
                        + " · " + bar + " ~" + pct + "% into RAM/GPU" + elapsed;
            }
            case PROCESS -> {
                String mode = "[" + style("MODE: PROCESSING", BRIGHT_YELLOW, ansi) + "]";
                double ratio = asymptoticRatio(snap.stageElapsedSeconds(), snap.estimatedProcessSeconds());
                int pct = Math.max(1, (int) Math.round(ratio * 100.0));
                String bar = renderBar(ratio, BAR_WIDTH);
                yield spin + " " + mode + " " + actor
                        + " · reading ~" + snap.estimatedPromptTokens() + " tok "
                        + bar + " ~" + pct + "%" + elapsed;
            }
            case WRITE -> {
                String mode = "[" + style("MODE: WRITING", BRIGHT_GREEN, ansi) + "]";
                int budget = Math.max(64, snap.replyBudgetTokens());
                double fill = Math.min(1.0, snap.estimatedOutputTokens() / (double) budget);
                int pct = Math.min(100, (int) Math.round(fill * 100.0));
                String bar = renderBar(fill, BAR_WIDTH);
                String speedPart = "";
                if (snap.writeSeconds() >= 0.25 && snap.estimatedOutputTokens() > 0) {
                    double tps = snap.estimatedOutputTokens() / snap.writeSeconds();
                    speedPart = String.format(Locale.US, " @ %.1f tok/s", tps);
                }
                yield spin + " " + mode + " " + actor
                        + " · " + bar + " " + pct + "% (~"
                        + snap.estimatedOutputTokens() + "/" + budget + " tok" + speedPart + ")" + elapsed;
            }
            case TOOL -> {
                String mode = "[" + style("MODE: TOOL CALL", BRIGHT_CYAN, ansi) + "]";
                String toolName = (snap.requestedToolName() == null || snap.requestedToolName().isBlank())
                        ? "tool"
                        : snap.requestedToolName();
                yield spin + " " + mode + " " + actor
                        + " · requesting " + toolName + elapsed;
            }
        };
    }

    /**
     * Smooth percentage curve: rises linearly to 85% over {@code estSeconds}, then
     * approaches 96% asymptotically if the operation takes longer than expected
     * (never hitting a false 100% before completion or jumping backwards).
     */
    static double asymptoticRatio(double elapsedSec, double estSeconds) {
        double est = Math.max(0.4, estSeconds);
        double e = Math.max(0.0, elapsedSec);
        if (e <= est * 0.85) {
            return e / est;
        }
        double overtime = (e - est * 0.85) / est;
        return Math.min(0.96, 0.85 + 0.11 * (1.0 - Math.exp(-overtime)));
    }

    public static String renderBar(double ratio, int width) {
        double clamped = Math.max(0.0, Math.min(1.0, ratio));
        int filled = (int) Math.round(clamped * width);
        return "[" + "█".repeat(filled) + "░".repeat(Math.max(0, width - filled)) + "]";
    }

    public static String renderPulseBar(int step, int width) {
        int cycle = Math.max(1, (width - 1) * 2);
        int mod = Math.floorMod(step, cycle);
        int pos = mod < width ? mod : cycle - mod;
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

    private static String formatActorLabel(String phaseLabel, String shortModel) {
        if (phaseLabel == null || phaseLabel.isBlank() || "ecco".equalsIgnoreCase(phaseLabel.trim())) {
            return shortModel;
        }
        return phaseLabel.trim() + " · " + shortModel;
    }

    private static String style(String text, String code, boolean ansi) {
        return ansi ? code + text + RESET : text;
    }

    private static double defaultPromptSpeed(String modelName) {
        String lower = modelName == null ? "" : modelName.toLowerCase();
        return (lower.contains("ministral") && lower.contains("3b")) ? 140.0 : 18.0;
    }

    private static double defaultLoadSeconds(String modelName) {
        String lower = modelName == null ? "" : modelName.toLowerCase();
        return (lower.contains("ministral") && lower.contains("3b")) ? 4.5 : 11.0;
    }

    public final class PhaseHandle implements InferenceObserver, AutoCloseable {
        private final long startNanos = System.nanoTime();
        private final String actorLabel;
        private final int estPromptTokens;
        private final AtomicInteger toolCount;
        private final AtomicInteger payloadBytes = new AtomicInteger(0);
        private final int replyBudgetTokens;
        private final double estLoadSeconds;
        private final double estProcessSeconds;

        private final AtomicBoolean active = new AtomicBoolean(true);
        private final AtomicBoolean lineDirty = new AtomicBoolean(false);
        private final AtomicBoolean processingStarted = new AtomicBoolean(false);
        private final AtomicBoolean coldModelLoad = new AtomicBoolean(false);
        private final AtomicBoolean modelConfirmedLoaded = new AtomicBoolean(true);
        private final AtomicLong processStageStartNanos = new AtomicLong(0L);
        private final AtomicLong firstOutputNanos = new AtomicLong(0L);
        private final AtomicInteger generatedChunks = new AtomicInteger(0);
        private final AtomicInteger generatedChars = new AtomicInteger(0);
        private final AtomicReference<String> requestedTool = new AtomicReference<>("");
        private final Thread ticker;

        private PhaseHandle(
                String actorLabel,
                int estPromptTokens,
                int initialToolCount,
                int replyBudgetTokens,
                double estLoadSeconds,
                double estProcessSeconds) {
            this.actorLabel = actorLabel;
            this.estPromptTokens = estPromptTokens;
            this.toolCount = new AtomicInteger(initialToolCount);
            this.replyBudgetTokens = replyBudgetTokens;
            this.estLoadSeconds = estLoadSeconds;
            this.estProcessSeconds = estProcessSeconds;

            if (!interactive) {
                this.ticker = null;
                return;
            }
            this.ticker = new Thread(() -> {
                int step = 0;
                String lastRendered = "";
                while (active.get()) {
                    TurnSnapshot snap = snapshot(step);
                    String statusBody = formatSnapshot(snap, true);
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

        @Override
        public void onSendingPayload(int bytes, int messageCount, int routedTools) {
            payloadBytes.set(Math.max(0, bytes));
            toolCount.set(Math.max(0, routedTools));
        }

        @Override
        public void onProcessingPrompt(boolean modelWarmInMemory) {
            coldModelLoad.set(!modelWarmInMemory);
            modelConfirmedLoaded.set(modelWarmInMemory);
            if (modelWarmInMemory) {
                processStageStartNanos.compareAndSet(0L, System.nanoTime());
            }
            processingStarted.set(true);
        }

        @Override
        public void onModelLoaded() {
            modelConfirmedLoaded.set(true);
            processStageStartNanos.compareAndSet(0L, System.nanoTime());
        }

        @Override
        public void onReplyChunk(String piece) {
            modelConfirmedLoaded.set(true);
            firstOutputNanos.compareAndSet(0L, System.nanoTime());
            generatedChunks.incrementAndGet();
            if (piece != null) {
                generatedChars.addAndGet(piece.length());
            }
        }

        @Override
        public void onToolCallRequested(String toolName) {
            modelConfirmedLoaded.set(true);
            firstOutputNanos.compareAndSet(0L, System.nanoTime());
            if (toolName != null && !toolName.isBlank()) {
                requestedTool.set(toolName);
            }
        }

        /** Backwards-compatible chunk hook. */
        public void onTokenChunk() {
            onReplyChunk(" ");
        }

        public TurnSnapshot snapshot(int tickStep) {
            long now = System.nanoTime();
            long elapsedNs = Math.max(0L, now - startNanos);
            double elapsedSec = elapsedNs / 1_000_000_000.0;
            long firstOutNs = firstOutputNanos.get();
            int chunks = generatedChunks.get();
            int chars = generatedChars.get();
            String tool = requestedTool.get();
            boolean cold = coldModelLoad.get();

            Stage stage;
            double stageElapsedSec = elapsedSec;
            double prepSec = 0.0;
            double writeSec = 0.0;

            if (!tool.isEmpty() && chunks == 0) {
                stage = Stage.TOOL;
                prepSec = Math.max(0.05, (firstOutNs - startNanos) / 1_000_000_000.0);
            } else if (chunks > 0) {
                stage = Stage.WRITE;
                prepSec = Math.max(0.05, (firstOutNs - startNanos) / 1_000_000_000.0);
                writeSec = Math.max(0.0, (now - firstOutNs) / 1_000_000_000.0);
                stageElapsedSec = writeSec;
            } else if ((!processingStarted.get() && elapsedNs < MAX_UNWIRED_SEND_NANOS)
                    || (processingStarted.get() && elapsedNs < MIN_SEND_VISIBLE_NANOS)) {
                stage = Stage.SEND;
            } else if (cold && !modelConfirmedLoaded.get()) {
                stage = Stage.LOAD;
                stageElapsedSec = elapsedSec;
            } else {
                stage = Stage.PROCESS;
                long procStart = processStageStartNanos.get();
                stageElapsedSec = procStart > 0L
                        ? Math.max(0.0, (now - procStart) / 1_000_000_000.0)
                        : elapsedSec;
            }

            int estOutTokens = Math.max(chunks, (chars + 3) / 4);
            return new TurnSnapshot(
                    stage,
                    actorLabel,
                    estPromptTokens,
                    toolCount.get(),
                    payloadBytes.get(),
                    cold,
                    elapsedSec,
                    stageElapsedSec,
                    prepSec,
                    writeSec,
                    estLoadSeconds,
                    estProcessSeconds,
                    estOutTokens,
                    replyBudgetTokens,
                    tool,
                    tickStep);
        }

        public double elapsedSeconds() {
            return (System.nanoTime() - startNanos) / 1_000_000_000.0;
        }

        /** Stops the live status bar and clears the current line before printing output. */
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
