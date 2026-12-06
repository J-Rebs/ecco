package com.ecco.tools;

import com.ecco.model.ToolCall;
import com.ecco.tools.ToolRouter.RouteDecision;

import java.util.ArrayList;
import java.util.EnumSet;
import java.util.LinkedHashSet;
import java.util.List;
import java.util.Map;
import java.util.Set;
import java.util.TreeMap;
import java.util.regex.Pattern;

/**
 * Coordinates multi-step composition of small, finite {@link Tool}s within a
 * single turn:
 * <ul>
 *   <li><b>Duplicate-Call Circuit Breaker:</b> Prevents a small 3B model from
 *       calling the exact same {@code (tool, args)} twice in one turn.</li>
 *   <li><b>Step-Ledger Breadcrumb:</b> Appends a concise 1-line progress note
 *       after each tool output so the model chains Step 1 → Step 2 → Synthesis
 *       cleanly without losing track of completed steps.</li>
 *   <li><b>Dynamic Follow-Up Expansion:</b> If a tool output surfaces {@code http/https}
 *       URLs not present in the initial prompt, unlocks {@link ToolCategory#WEB}
 *       ({@code fetch_url}) for subsequent steps in {@code SMART} mode.</li>
 * </ul>
 */
public final class ToolComposer {

    private static final Pattern HTTP_URL = Pattern.compile("(?i)https?://\\S+");

    private final int maxSteps;
    private final Set<String> executedSignatures = new LinkedHashSet<>();
    private final List<String> stepSummaries = new ArrayList<>();

    public ToolComposer(int maxSteps) {
        this.maxSteps = Math.max(1, maxSteps);
    }

    /**
     * Returns {@code true} if {@code call} was already executed with identical
     * arguments earlier in this turn; otherwise records it and returns {@code false}.
     */
    public boolean isDuplicateAndRecord(ToolCall call) {
        String sig = canonicalSignature(call);
        return !executedSignatures.add(sig);
    }

    public String duplicateNotice(ToolCall call) {
        return "[composer] Already ran `" + call.name()
                + "` with identical arguments earlier in this turn. Use its output above, "
                + "call a distinct next tool if another lookup is needed, or write your final answer.";
    }

    public String formatToolResultWithChainHint(ToolCall call, String rawOutput) {
        stepSummaries.add(call.name());
        int done = stepSummaries.size();
        if (done >= maxSteps) {
            return rawOutput;
        }
        return rawOutput + "\n\n[chain step " + done + "/" + maxSteps + " done: "
                + String.join(" -> ", stepSummaries)
                + " | call the next distinct tool if more facts are needed, otherwise answer the user now]";
    }

    /**
     * Expands {@code current} route decision if intermediate tool output introduces
     * follow-up artifacts (e.g. a discovered URL that {@code fetch_url} can read).
     */
    public RouteDecision expandRouteFromOutput(
            RouteDecision current,
            String toolOutput,
            ToolRouter.Mode mode) {
        if (mode != ToolRouter.Mode.SMART || current == null || toolOutput == null) {
            return current;
        }
        if (!current.categories().contains(ToolCategory.WEB) && HTTP_URL.matcher(toolOutput).find()) {
            EnumSet<ToolCategory> updated = current.categories().isEmpty()
                    ? EnumSet.of(ToolCategory.WEB)
                    : EnumSet.copyOf(current.categories());
            updated.add(ToolCategory.WEB);
            return new RouteDecision(Set.copyOf(updated), current.matchedPluginNames(), current.includeThinkRelay());
        }
        return current;
    }

    static String canonicalSignature(ToolCall call) {
        if (call == null) {
            return "";
        }
        Map<String, String> sorted = new TreeMap<>();
        if (call.arguments() != null) {
            for (Map.Entry<String, String> e : call.arguments().entrySet()) {
                if (e.getKey() != null && e.getValue() != null) {
                    sorted.put(e.getKey().trim(), e.getValue().trim());
                }
            }
        }
        return call.name().trim() + ":" + sorted;
    }
}
