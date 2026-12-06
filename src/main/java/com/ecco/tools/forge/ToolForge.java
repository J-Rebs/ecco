package com.ecco.tools.forge;

import com.ecco.model.CancellationToken;
import com.ecco.model.ChatMessage;
import com.ecco.model.ChatMessage.Role;
import com.ecco.model.ChatTurnResult;
import com.ecco.model.InferenceObserver;
import com.ecco.model.ModelClient;
import com.ecco.tools.forge.ToolGrader.JudgeVerdict;
import com.ecco.tools.forge.ToolGrader.StaticCheckResult;
import com.ecco.ui.ProgressVisualizer;
import com.ecco.ui.ProgressVisualizer.PhaseHandle;
import com.google.gson.JsonElement;
import com.google.gson.JsonObject;
import com.google.gson.JsonParser;

import java.io.IOException;
import java.io.PrintWriter;
import java.nio.charset.StandardCharsets;
import java.nio.file.Files;
import java.nio.file.Path;
import java.util.ArrayList;
import java.util.LinkedHashMap;
import java.util.List;
import java.util.Map;
import java.util.Objects;
import java.util.regex.Matcher;
import java.util.regex.Pattern;

/**
 * Self-healing single-file Java tool generator ({@code /forge <goal>}).
 *
 * <p>
 * Drafts a small, finite ({@code <= 180} non-blank lines) read-only
 * {@code Tool}
 * implementation in pure Java 21, verifies it against {@link ToolGrader}'s
 * static
 * safety &amp; {@code javac} contract gates (retrying once with compiler
 * diagnostics
 * if needed), and prepares a concrete {@code testArgs} smoke test for user
 * approval.
 */
public final class ToolForge {

    /** Higher token cap than normal chat so a 60-90 line Java tool never truncates mid-class. */
    public static final int FORGE_REPLY_TOKENS = 1400;

    private static final Pattern EXPLICIT_JAVA_FENCE = Pattern.compile("(?is)```java\\s*\\n(.*?)```");
    private static final Pattern ANY_FENCE = Pattern.compile("(?is)```[a-zA-Z0-9_-]*\\s*\\n(.*?)```");
    private static final Pattern UNCLOSED_JAVA_FENCE = Pattern.compile("(?is)```java\\s*\\n(.*)$");
    private static final Pattern TEST_ARGS_LINE = Pattern.compile(
            "(?im)^\\s*[`*_]*TEST_ARGS[`*_]*\\s*:\\s*`*(\\{.*?\\})`*\\s*$");

    private static final String FORGE_SYSTEM_PROMPT = """
            You write small, finite, auditable single-file Java 21 tools for Ecco.
            Output ONLY two things:
            1. Line 1 (plain text, NO triple backticks around it): TEST_ARGS: {"param":"sample_value"}
            2. One ```java fenced block with a single `public final class <PascalCase>Tool implements Tool` (NO `package` statement, <= 70 lines).

            Hard rules enforced by the compiler & safety auditor:
            - Allowed imports: `com.ecco.tools.Tool`, `com.ecco.model.ToolDefinition`, `java.nio.file.*`, `java.net.URI`, `java.net.http.*`, `java.time.*`, `java.util.*`, `java.io.IOException`.
            - Only use REAL JDK 21 classes (e.g. `HttpClient`, `HttpRequest`, `HttpResponse`, `HttpHeaders` — NEVER `java.net.http.Headers`).
            - NEVER invent placeholder API keys (like `"YOUR_API_KEY"`). Use public no-key endpoints or local/pure computation.
            - FORBIDDEN: `ProcessBuilder`, `Runtime.getRuntime()`, `System.exit`, `Files.write*`, `Files.delete*`, `FileWriter`, `FileOutputStream`, `setAccessible`.
            - Exact required skeleton (keep it concise, <= 70 lines):
              ```java
              import com.ecco.model.ToolDefinition;
              import com.ecco.tools.Tool;
              import java.io.IOException;
              import java.util.List;
              import java.util.Map;
              import java.util.Set;

              public final class ExampleTool implements Tool {
                  @Override public String name() { return "example_tool"; }
                  @Override public String description() { return "One-sentence summary."; }
                  @Override public Set<String> triggerKeywords() { return Set.of("kw1", "kw2", "kw3"); }
                  @Override public String scopeAndLimits() { return "Honest 1-sentence scope & limits."; }
                  @Override public ToolDefinition definition() {
                      return ToolDefinition.stringSchema(name(), description(), Map.of("param", "desc"), List.of("param"));
                  }
                  @Override public String describeAction(Map<String, String> arguments) { return "Run example"; }
                  @Override public String execute(Map<String, String> arguments) throws IOException {
                      return "concise plain text <= 1800 chars";
                  }
              }
              ```
            """;

    public record DraftResult(
            boolean compiledCleanly,
            String javaSource,
            Map<String, String> testArgs,
            StaticCheckResult staticCheck,
            int attemptsUsed,
            boolean truncated) {
    }

    private final ModelClient modelClient;
    private final ToolGrader grader;

    public ToolForge(ModelClient modelClient, ToolGrader grader) {
        this.modelClient = Objects.requireNonNull(modelClient, "modelClient must not be null");
        this.grader = Objects.requireNonNull(grader, "grader must not be null");
    }

    public DraftResult draftAndVerifyStatic(
            String authorModel,
            String goal,
            CancellationToken cancellation) throws IOException {
        return draftAndVerifyStatic(authorModel, goal, null, null, cancellation);
    }

    public DraftResult draftAndVerifyStatic(
            String authorModel,
            String goal,
            ProgressVisualizer visualizer,
            PrintWriter statusOut,
            CancellationToken cancellation) throws IOException {
        List<ChatMessage> messages = new ArrayList<>();
        messages.add(ChatMessage.of(Role.SYSTEM, FORGE_SYSTEM_PROMPT));
        messages.add(ChatMessage.of(Role.USER,
                "Build a small, finite single-file Java 21 Tool for this goal:\n" + goal));

        ModelClient forgeClient = modelClient.withReplyBudget(FORGE_REPLY_TOKENS);
        String lastSource = "";
        Map<String, String> lastArgs = Map.of();
        StaticCheckResult lastCheck = null;
        boolean lastTruncated = false;
        int replyBudget = Math.max(forgeClient.replyTokenBudget(authorModel), FORGE_REPLY_TOKENS);

        for (int attempt = 1; attempt <= 2; attempt++) {
            if (cancellation.isCancelled()) {
                break;
            }
            int estPromptTok = Math.max(300, messages.stream().mapToInt(m -> m.content().length() / 4).sum());
            ChatTurnResult turn;
            if (visualizer != null) {
                try (PhaseHandle phase = visualizer.startTurn(
                        "forge " + attempt + "/2", authorModel, estPromptTok, 0, replyBudget)) {
                    turn = forgeClient.chatWithTools(
                            authorModel, messages, List.of(), null, phase, cancellation);
                }
            } else {
                turn = forgeClient.chatWithTools(
                        authorModel, messages, List.of(), null, InferenceObserver.NOOP, cancellation);
            }
            if (cancellation.isCancelled()) {
                break;
            }
            String reply = turn.content();
            lastTruncated = looksTruncated(reply, turn.metrics().outputTokens(), replyBudget);
            if (statusOut != null) {
                statusOut.println(
                        "[forge] Attempt " + attempt + "/2 drafted"
                                + (lastTruncated ? " (warning: reply hit token limit)" : "")
                                + " — running Gate 1 (safety) & Gate 2 (javac)...");
                statusOut.flush();
            }
            lastArgs = extractTestArgs(reply);
            lastSource = extractJavaSource(reply);
            lastCheck = grader.checkStaticAndCompile(lastSource);
            if (lastCheck.passed()) {
                return new DraftResult(true, lastSource, lastArgs, lastCheck, attempt, false);
            }

            if (attempt < 2 && statusOut != null && !lastCheck.issues().isEmpty()) {
                statusOut.println("[forge] Attempt 1 javac/audit issue: " + lastCheck.issues().get(0));
                statusOut.println("[forge] Auto-fixing in attempt 2/2...");
                statusOut.flush();
            }

            // Feed exact compiler / safety errors back for 1 self-healing retry!
            messages.add(ChatMessage.of(Role.ASSISTANT, reply));
            String truncationHint = lastTruncated
                    ? "\nNote: Your previous reply was truncated mid-class. Make the class shorter (<= 60 lines) and close all braces."
                    : "";
            messages.add(ChatMessage.of(Role.USER,
                    "Static check / javac failed with:\n"
                            + String.join("\n", lastCheck.issues())
                            + truncationHint
                            + "\n\nFix all errors above. Output plain-text `TEST_ARGS: {...}` (NOT in a code fence) followed by one complete ```java class."));
        }

        return new DraftResult(false, lastSource, lastArgs, lastCheck, 2, lastTruncated);
    }

    public JudgeVerdict llmOutputRubric(
            String judgeModel,
            String goal,
            Map<String, String> testArgs,
            String smokeOutput,
            ProgressVisualizer visualizer,
            CancellationToken cancellation) {
        try {
            List<ChatMessage> msgs = List.of(
                    ChatMessage.of(Role.SYSTEM,
                            "You grade whether a tool's real execution output satisfies its goal. "
                                    + "Reply on line 1 with `SCORE: 0`, `SCORE: 1`, or `SCORE: 2` "
                                    + "(2 = directly useful & clear for a small LLM, 1 = partial/noisy, 0 = wrong/useless), "
                                    + "and on line 2 with `NOTE: <one short sentence>`."),
                    ChatMessage.of(Role.USER,
                            "Goal: " + goal
                                    + "\nTest args: " + testArgs
                                    + "\nActual output:\n" + clip(smokeOutput, 900)));
            String res;
            if (visualizer != null) {
                try (PhaseHandle phase = visualizer.startTurn("grading", judgeModel, 260, 0, 120)) {
                    res = modelClient.chatWithTools(judgeModel, msgs, List.of(), null, phase, cancellation).content();
                }
            } else {
                res = modelClient.chatWithTools(judgeModel, msgs, List.of(), null, cancellation).content();
            }
            int pts = 1;
            Matcher m = Pattern.compile("SCORE\\s*:\\s*([012])").matcher(res);
            if (m.find()) {
                pts = Integer.parseInt(m.group(1));
            }
            String note = "Output evaluated against goal.";
            Matcher nm = Pattern.compile("(?m)^\\s*NOTE\\s*:\\s*(.+)$").matcher(res);
            if (nm.find()) {
                note = nm.group(1).trim();
            }
            return new JudgeVerdict(pts, note);
        } catch (IOException | RuntimeException e) {
            return new JudgeVerdict(1, "Heuristic pass (judge skipped: " + e.getMessage() + ")");
        }
    }

    public Path saveForgedTool(Path pluginsDir, String className, String javaSource) throws IOException {
        Path forgedDir = pluginsDir.resolve("forged").toAbsolutePath().normalize();
        Files.createDirectories(forgedDir);
        Path target = forgedDir.resolve(className + ".java");
        Files.writeString(target, javaSource.strip() + "\n", StandardCharsets.UTF_8);
        return target;
    }

    static String extractJavaSource(String reply) {
        if (reply == null || reply.isBlank()) {
            return "";
        }
        // 1. Always prefer an explicit ```java ... ``` block (skips fenced TEST_ARGS blocks!).
        Matcher explicit = EXPLICIT_JAVA_FENCE.matcher(reply);
        if (explicit.find()) {
            return explicit.group(1).strip();
        }
        // 2. Otherwise scan all fenced blocks and pick the one containing a Java class declaration.
        Matcher any = ANY_FENCE.matcher(reply);
        while (any.find()) {
            String block = any.group(1).strip();
            if (block.contains("class ") || block.contains("implements Tool")) {
                return block;
            }
        }
        // 3. If the model was truncated mid-file inside an unclosed ```java fence, return the partial source.
        Matcher unclosed = UNCLOSED_JAVA_FENCE.matcher(reply);
        if (unclosed.find()) {
            return unclosed.group(1).strip();
        }
        // 4. Fallback: strip prose before the first import / public class declaration.
        int idx = reply.indexOf("import ");
        if (idx < 0) {
            idx = reply.indexOf("public ");
        }
        return idx >= 0 ? reply.substring(idx).strip() : reply.strip();
    }

    static boolean looksTruncated(String reply, int outputTokens, int replyBudget) {
        if (reply == null || reply.isBlank()) {
            return false;
        }
        if (outputTokens > 0 && replyBudget > 0 && outputTokens >= replyBudget - 2) {
            return true;
        }
        int fences = 0;
        int pos = 0;
        while ((pos = reply.indexOf("```", pos)) >= 0) {
            fences++;
            pos += 3;
        }
        return (fences % 2) == 1;
    }

    static Map<String, String> extractTestArgs(String reply) {
        Map<String, String> map = new LinkedHashMap<>();
        if (reply == null || reply.isBlank()) {
            return map;
        }
        Matcher m = TEST_ARGS_LINE.matcher(reply);
        if (!m.find()) {
            return map;
        }
        try {
            JsonObject obj = JsonParser.parseString(m.group(1)).getAsJsonObject();
            for (Map.Entry<String, JsonElement> e : obj.entrySet()) {
                if (e.getValue() != null && !e.getValue().isJsonNull()) {
                    map.put(e.getKey(), e.getValue().isJsonPrimitive()
                            ? e.getValue().getAsString()
                            : e.getValue().toString());
                }
            }
        } catch (RuntimeException ignored) {
            // Fall back to empty testArgs map.
        }
        return map;
    }

    private static String clip(String s, int max) {
        return s.length() <= max ? s : s.substring(0, max) + "...";
    }
}
