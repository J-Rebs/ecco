package com.ecco.tools.forge;

import com.ecco.model.ToolDefinition;
import com.ecco.tools.forge.JavaSourceToolCompiler.CompileResult;

import java.time.Duration;
import java.util.ArrayList;
import java.util.List;
import java.util.Locale;
import java.util.Map;
import java.util.concurrent.CompletableFuture;
import java.util.concurrent.ExecutionException;
import java.util.concurrent.TimeUnit;
import java.util.concurrent.TimeoutException;
import java.util.regex.Pattern;

/**
 * Objective 4-gate grader for newly forged single-file Java {@code Tool}s:
 * <ol>
 *   <li><b>Gate 1 — Finite &amp; Safe Source Audit (2 pts):</b> Enforces the "One-Screen
 *       Finite Tool Rule" ({@code <= 180} non-blank lines) and forbids shell spawning,
 *       file deletion/mutation, {@code System.exit}, or reflection jailbreaks.</li>
 *   <li><b>Gate 2 — {@code javac} &amp; Contract Check (3 pts):</b> Compiles with JDK 21
 *       {@code javac} and verifies {@code name()}, {@code description()},
 *       {@code scopeAndLimits()}, {@code triggerKeywords()}, and {@code ToolDefinition}.</li>
 *   <li><b>Gate 3 — Sandboxed Smoke Test (3 pts):</b> Runs {@code execute(testArgs)}
 *       under a hard timeout and checks for clean, non-empty, non-error output.</li>
 *   <li><b>Gate 4 — Grounded Output Rubric (0–2 pts):</b> Scores whether the captured
 *       smoke-test output actually satisfies the user's goal cleanly.</li>
 * </ol>
 */
public final class ToolGrader {

    public static final int MAX_NON_BLANK_LINES = 180;
    public static final int PASSING_SCORE = 7;
    private static final Duration SMOKE_TIMEOUT = Duration.ofSeconds(10);
    private static final Pattern VALID_TOOL_NAME = Pattern.compile("^[a-z][a-z0-9_]{1,40}$");

    private static final List<BannedPattern> BANNED_PATTERNS = List.of(
            new BannedPattern(Pattern.compile("\\bProcessBuilder\\b|Runtime\\.getRuntime\\s*\\("),
                    "Shell/process spawning (`ProcessBuilder` / `Runtime.getRuntime()`) is disallowed in forged Java tools"),
            new BannedPattern(Pattern.compile("\\bSystem\\.exit\\s*\\(|Runtime\\.getRuntime\\(\\)\\.halt"),
                    "`System.exit` / `halt` is disallowed"),
            new BannedPattern(Pattern.compile("\\bFiles\\.(?:delete|deleteIfExists|write|writeString|move|copy|newOutputStream|newBufferedWriter)\\b|\\bnew\\s+(?:FileWriter|FileOutputStream|RandomAccessFile|PrintWriter)\\s*\\("),
                    "File write/delete APIs are disallowed — forged Java tools must be read-only / pure-compute"),
            new BannedPattern(Pattern.compile("\\.setAccessible\\s*\\(|sun\\.misc\\.Unsafe"),
                    "Reflection `setAccessible` / `Unsafe` is disallowed"));

    private record BannedPattern(Pattern pattern, String reason) {}

    @FunctionalInterface
    public interface OutputJudge {
        JudgeVerdict evaluate(String goal, Map<String, String> testArgs, String smokeOutput);
    }

    public record JudgeVerdict(int pointsZeroToTwo, String note) {}

    public record StaticCheckResult(boolean passed, int nonBlankLines, List<String> issues, CompileResult compileResult) {}

    public record GradeReport(
            boolean passed,
            int scoreOutOfTen,
            int nonBlankLines,
            List<String> gateNotes,
            String smokeOutput) {

        public String formatScorecard() {
            StringBuilder sb = new StringBuilder();
            sb.append("Tool Grade: ").append(scoreOutOfTen).append("/10 — ")
                    .append(passed ? "PASS" : "FAIL")
                    .append(" (").append(nonBlankLines).append(" non-blank lines, max ")
                    .append(MAX_NON_BLANK_LINES).append(")\n");
            for (String note : gateNotes) {
                sb.append("  ").append(note).append("\n");
            }
            return sb.toString().stripTrailing();
        }
    }

    private final JavaSourceToolCompiler compiler;

    public ToolGrader() {
        this(new JavaSourceToolCompiler());
    }

    public ToolGrader(JavaSourceToolCompiler compiler) {
        this.compiler = compiler;
    }

    /** Runs Gates 1 & 2 (safe to run automatically before asking the user to execute anything). */
    public StaticCheckResult checkStaticAndCompile(String javaSource) {
        List<String> issues = new ArrayList<>();
        int nonBlank = countNonBlankLines(javaSource);
        if (nonBlank == 0) {
            return new StaticCheckResult(false, 0, List.of("Empty Java source."), null);
        }
        if (nonBlank > MAX_NON_BLANK_LINES) {
            issues.add("Exceeds finite tool limit: " + nonBlank + " non-blank lines (max "
                    + MAX_NON_BLANK_LINES + " so a human can audit the whole file).");
        }
        String strippedComments = stripComments(javaSource);
        for (BannedPattern banned : BANNED_PATTERNS) {
            if (banned.pattern().matcher(strippedComments).find()) {
                issues.add(banned.reason());
            }
        }
        if (!issues.isEmpty()) {
            return new StaticCheckResult(false, nonBlank, List.copyOf(issues), null);
        }

        CompileResult compiled = compiler.compileFromSource(javaSource);
        if (!compiled.success()) {
            issues.addAll(compiled.diagnostics());
            return new StaticCheckResult(false, nonBlank, List.copyOf(issues), compiled);
        }

        SafeToolGuard tool = compiled.tool();
        if (tool.name() == null || !VALID_TOOL_NAME.matcher(tool.name()).matches()) {
            issues.add("`name()` must be lowercase snake_case (`[a-z][a-z0-9_]{1,40}`), got: '" + tool.name() + "'");
        }
        if (tool.description() == null || tool.description().trim().length() < 10) {
            issues.add("`description()` must clearly state what the tool does (>= 10 chars).");
        }
        String rawScope = tool.delegate().scopeAndLimits();
        if (rawScope == null || rawScope.trim().length() < 10) {
            issues.add("`scopeAndLimits()` must explicitly state boundaries (>= 10 chars).");
        }
        if (tool.triggerKeywords().isEmpty()) {
            issues.add("`triggerKeywords()` must provide at least one routing keyword.");
        }
        ToolDefinition def = tool.definition();
        if (def == null || def.parametersSchema() == null) {
            issues.add("`definition()` must return a non-null ToolDefinition with JSON schema.");
        }

        return new StaticCheckResult(issues.isEmpty(), nonBlank, List.copyOf(issues), compiled);
    }

    /** Runs Gates 3 & 4 after the user approves running the smoke test on {@code testArgs}. */
    public GradeReport gradeExecution(
            String goal,
            StaticCheckResult staticCheck,
            Map<String, String> testArgs,
            OutputJudge judge) {
        List<String> notes = new ArrayList<>();
        if (staticCheck == null || !staticCheck.passed() || staticCheck.compileResult() == null) {
            notes.add("[FAIL] Gates 1-2 (Static safety / javac): "
                    + (staticCheck == null ? "not run" : String.join("; ", staticCheck.issues())));
            return new GradeReport(false, 0, staticCheck == null ? 0 : staticCheck.nonBlankLines(), notes, "");
        }

        int score = 5; // Gate 1 (2 pts) + Gate 2 (3 pts)
        notes.add("[PASS +2] Gate 1 (Finite & Safe): " + staticCheck.nonBlankLines()
                + " lines, read-only/pure-compute APIs verified.");
        notes.add("[PASS +3] Gate 2 (javac & Contract): compiled `"
                + staticCheck.compileResult().simpleClassName() + "` (`"
                + staticCheck.compileResult().tool().name() + "`).");

        SafeToolGuard tool = staticCheck.compileResult().tool();
        String smokeOut;
        try {
            CompletableFuture<String> fut = CompletableFuture.supplyAsync(() -> {
                try {
                    return tool.execute(testArgs == null ? Map.of() : testArgs);
                } catch (Exception e) {
                    throw new RuntimeException(e.getMessage(), e);
                }
            });
            smokeOut = fut.get(SMOKE_TIMEOUT.toMillis(), TimeUnit.MILLISECONDS);
        } catch (TimeoutException e) {
            notes.add("[FAIL +0] Gate 3 (Smoke Test): timed out after " + SMOKE_TIMEOUT.toSeconds() + "s.");
            return new GradeReport(false, score, staticCheck.nonBlankLines(), notes, "");
        } catch (ExecutionException e) {
            Throwable cause = e.getCause() != null ? e.getCause() : e;
            notes.add("[FAIL +0] Gate 3 (Smoke Test): threw exception — " + cause.getMessage());
            return new GradeReport(false, score, staticCheck.nonBlankLines(), notes, "");
        } catch (InterruptedException e) {
            Thread.currentThread().interrupt();
            notes.add("[FAIL +0] Gate 3 (Smoke Test): interrupted.");
            return new GradeReport(false, score, staticCheck.nonBlankLines(), notes, "");
        }

        String lowerOut = smokeOut.toLowerCase(Locale.ROOT);
        boolean badOutput = smokeOut.isBlank()
                || smokeOut.startsWith("(tool '")
                || lowerOut.startsWith("[error]")
                || lowerOut.contains("challenge-form")
                || lowerOut.contains("cf-browser-verification");
        if (badOutput) {
            notes.add("[FAIL +0] Gate 3 (Smoke Test): returned empty, error, or blocked output.");
            return new GradeReport(false, score, staticCheck.nonBlankLines(), notes, smokeOut);
        }

        score += 3;
        notes.add("[PASS +3] Gate 3 (Smoke Test): returned " + smokeOut.length() + " chars cleanly in <"
                + SMOKE_TIMEOUT.toSeconds() + "s.");

        JudgeVerdict verdict = judge != null
                ? judge.evaluate(goal, testArgs, smokeOut)
                : new JudgeVerdict(2, "Deterministic output sanity check passed.");
        int bonus = Math.max(0, Math.min(2, verdict.pointsZeroToTwo()));
        score += bonus;
        notes.add("[+" + bonus + "/2] Gate 4 (Output Rubric): " + verdict.note());

        boolean passed = score >= PASSING_SCORE;
        return new GradeReport(passed, score, staticCheck.nonBlankLines(), List.copyOf(notes), smokeOut);
    }

    public static int countNonBlankLines(String src) {
        if (src == null || src.isBlank()) {
            return 0;
        }
        int count = 0;
        for (String line : src.split("\\R")) {
            if (!line.trim().isEmpty()) {
                count++;
            }
        }
        return count;
    }

    private static String stripComments(String src) {
        String noBlock = src.replaceAll("(?s)/\\*.*?\\*/", " ");
        return noBlock.replaceAll("(?m)//.*$", "");
    }
}
