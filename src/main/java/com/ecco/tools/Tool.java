package com.ecco.tools;

import com.ecco.model.ToolDefinition;

import java.io.IOException;
import java.util.Map;

/**
 * A local capability exposed to the model (e.g., reading a file, listing a
 * directory, or running a permissioned terminal command).
 *
 * <p>All filesystem and shell tools default to {@link #requiresApproval()} =
 * {@code true} so Ecco always asks the user {@code [y/N]} before executing.
 */
public interface Tool {

    String name();

    String description();

    default ToolCategory category() {
        return ToolCategory.SYSTEM;
    }

    /**
     * Optional lowercase trigger keywords for {@link ToolRouter} so individual
     * plugins can be routed onto a turn without exposing unrelated tools.
     */
    default java.util.Set<String> triggerKeywords() {
        return java.util.Set.of();
    }

    /**
     * Explicit statement of what this tool CAN and CANNOT see/do, plus its hard
     * safety bounds. Shown in {@code /tools} so users and developers always know
     * Ecco's current tool boundaries.
     */
    String scopeAndLimits();

    ToolDefinition definition();

    default boolean requiresApproval() {
        return true;
    }

    /**
     * Optional high-visibility warning returned when a proposed invocation looks
     * destructive or risky (for example, shell commands containing {@code rm} or {@code sudo}).
     */
    default String safetyWarning(Map<String, String> arguments) {
        return "";
    }

    /**
     * Concise, human-readable description shown when asking the user for approval.
     */
    String describeAction(Map<String, String> arguments);

    /**
     * Runs the tool and returns bounded plain-text output suitable for returning
     * inside a local model's {@code num_ctx} window.
     */
    String execute(Map<String, String> arguments) throws IOException;
}
