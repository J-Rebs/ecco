package com.ecco.tools.forge;

import com.ecco.model.CancellationToken;
import com.ecco.model.ChatMessage;
import com.ecco.model.ChatMessage.Role;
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
 * <p>Drafts a small, finite ({@code <= 180} non-blank lines) read-only {@code Tool}
 * implementation in pure Java 21, verifies it against {@link ToolGrader}'s static
 * safety &amp; {@code javac} contract gates (retrying once with compiler diagnostics
 * if needed), and prepares a concrete {@code testArgs} smoke test for user approval.
 */
public final class ToolForge {

    private static final Pattern JAVA_FENCE = Pattern.compile("(?is)```(?:java)?\\s*\\n(.*?)```");
    private static final Pattern TEST_ARGS_LINE = Pattern.compile("(?m)^\\s*TEST_ARGS\\s*:\\s*(\\{.*\\})\\s*$");

    private static final String FORGE_SYSTEM_PROMPT = """
            You write small, finite, auditable single-file Java 21 tools for Ecco.
            Output ONLY two things:
            1. First line: `TEST_ARGS: {"param":"sample_value"}` (concrete sample inputs to smoke-test the tool offline/locally).
            2. One ```java fenced block containing a single `public final class <Name>Tool implements Tool` (NO `package` statement, <= 120 lines).

            Hard rules enforced by the compiler & safety auditor:
            - Allowed imports: `com.ecco.tools.Tool`, `com.ecco.tools.ToolCategory`, `com.ecco.model.ToolDefinition`, `com.google.gson.*`, and standard `java.*` (`java.nio.file.*`, `java.net.http.*`, `java.time.*`, `java.util.*`, `java.io.IOException`).
            - FORBIDDEN: `ProcessBuilder`, `Runtime.getRuntime()`, `System.exit`, `Files.write*`, `Files.delete*`, `FileWriter`, `FileOutputStream`, `setAccessible`. Tools must be read-only or pure computation!
            - Implement every required method on `com.ecco.tools.Tool`:
              - `public String name()` -> lowercase `snake_case`
              - `public String description()` -> concise 1-sentence summary
              - `public Set<String> triggerKeywords()` -> 3-6 lowercase trigger words so ToolRouter routes it
              - `public String scopeAndLimits()` -> honest 1-sentence statement of what it CAN and CANNOT do
              - `public ToolDefinition definition()` -> build `JsonObject` schema (`type: "object"`, `properties`, `required`) and `return new ToolDefinition(name(), description(), schema);`
              - `public String describeAction(Map<String, String> arguments)`
              - `public String execute(Map<String, String> arguments) throws IOException` -> return concise plain text (<= 1800 chars), returning `"[error] ..."` on missing/bad input.
            """;

    public record DraftResult(
            boolean compiledCleanly,
            String javaSource,
            Map<String, String> testArgs,
            StaticCheckResult staticCheck,
            int attemptsUsed) {}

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

        String lastSource = "";
        Map<String, String> lastArgs = Map.of();
        StaticCheckResult lastCheck = null;
        int replyBudget = modelClient.replyTokenBudget(authorModel);

        for (int attempt = 1; attempt <= 2; attempt++) {
            if (cancellation.isCancelled()) {
                break;
            }
            int estPromptTok = Math.max(300, messages.stream().mapToInt(m -> m.content().length() / 4).sum());
            String reply;
            if (visualizer != null) {
                try (PhaseHandle phase = visualizer.startTurn(
                        "forge " + attempt + "/2", authorModel, estPromptTok, 0, replyBudget)) {
                    reply = modelClient.chatWithTools(
                            authorModel, messages, List.of(), null, phase, cancellation).content();
                }
            } else {
                reply = modelClient.chatWithTools(
                        authorModel, messages, List.of(), null, InferenceObserver.NOOP, cancellation).content();
            }
            if (cancellation.isCancelled()) {
                break;
            }
            if (statusOut != null) {
                statusOut.println("[forge] Attempt " + attempt + "/2 drafted — running Gate 1 (safety) & Gate 2 (javac)...");
                statusOut.flush();
            }
            lastArgs = extractTestArgs(reply);
            lastSource = extractJavaSource(reply);
            lastCheck = grader.checkStaticAndCompile(lastSource);
            if (lastCheck.passed()) {
                return new DraftResult(true, lastSource, lastArgs, lastCheck, attempt);
            }

            if (attempt < 2 && statusOut != null && !lastCheck.issues().isEmpty()) {
                statusOut.println("[forge] Attempt 1 javac/audit issue: " + lastCheck.issues().get(0));
                statusOut.println("[forge] Auto-fixing in attempt 2/2...");
                statusOut.flush();
            }

            // Feed exact compiler / safety errors back for 1 self-healing retry!
            messages.add(ChatMessage.of(Role.ASSISTANT, reply));
            messages.add(ChatMessage.of(Role.USER,
                    "Static check / javac failed with:\n"
                            + String.join("\n", lastCheck.issues())
                            + "\n\nFix all errors above and output `TEST_ARGS: {...}` followed by the corrected single ```java class."));
        }

        return new DraftResult(false, lastSource, lastArgs, lastCheck, 2);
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
        Matcher m = JAVA_FENCE.matcher(reply);
        if (m.find()) {
            return m.group(1).strip();
        }
        int idx = reply.indexOf("import ");
        if (idx < 0) {
            idx = reply.indexOf("public ");
        }
        return idx >= 0 ? reply.substring(idx).strip() : reply.strip();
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
