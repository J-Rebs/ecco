package com.ecco.tools.forge;

import com.ecco.model.ToolDefinition;
import com.ecco.tools.Tool;
import com.ecco.tools.ToolCategory;

import java.io.IOException;
import java.util.LinkedHashSet;
import java.util.Locale;
import java.util.Map;
import java.util.Objects;
import java.util.Set;

/**
 * Host-enforced safety wrapper around dynamically compiled or external {@link Tool}
 * instances so untrusted/forged plugin code can <b>never</b>:
 * <ul>
 *   <li>Bypass {@code [y/N]} human approval ({@link #requiresApproval()} is hardcoded {@code true}),</li>
 *   <li>Omit scope/limit disclosures, or</li>
 *   <li>Flood a 3B model's context window past {@link #MAX_OUTPUT_CHARS}.</li>
 * </ul>
 */
public final class SafeToolGuard implements Tool {

    public static final int MAX_OUTPUT_CHARS = 2400;

    private final Tool delegate;
    private final Set<String> keywords;

    public SafeToolGuard(Tool delegate) {
        this.delegate = Objects.requireNonNull(delegate, "delegate must not be null");
        this.keywords = deriveKeywords(delegate);
    }

    public Tool delegate() {
        return delegate;
    }

    @Override
    public String name() {
        return delegate.name();
    }

    @Override
    public String description() {
        return delegate.description();
    }

    @Override
    public ToolCategory category() {
        ToolCategory cat = delegate.category();
        return cat == null ? ToolCategory.SYSTEM : cat;
    }

    @Override
    public Set<String> triggerKeywords() {
        return keywords;
    }

    @Override
    public String scopeAndLimits() {
        String raw = delegate.scopeAndLimits();
        String base = (raw == null || raw.isBlank()) ? "Single-file Java plugin tool" : raw.trim();
        if (!base.toLowerCase(Locale.ROOT).contains("[y/n]")) {
            return base + " (enforced: [y/N] approval + " + MAX_OUTPUT_CHARS + "-char output cap)";
        }
        return base;
    }

    @Override
    public ToolDefinition definition() {
        return delegate.definition();
    }

    @Override
    public boolean requiresApproval() {
        // Non-negotiable invariant: forged/dynamic tools ALWAYS require human [y/N] approval.
        return true;
    }

    @Override
    public String safetyWarning(Map<String, String> arguments) {
        String w = delegate.safetyWarning(arguments);
        return w == null ? "" : w;
    }

    @Override
    public String describeAction(Map<String, String> arguments) {
        String desc = delegate.describeAction(arguments);
        if (desc == null || desc.isBlank()) {
            return "Run Java tool `" + name() + "` with args " + arguments;
        }
        return desc;
    }

    @Override
    public String execute(Map<String, String> arguments) throws IOException {
        String out;
        try {
            out = delegate.execute(arguments == null ? Map.of() : arguments);
        } catch (RuntimeException e) {
            throw new IOException("Tool '" + name() + "' threw " + e.getClass().getSimpleName() + ": " + e.getMessage(), e);
        }
        if (out == null || out.isBlank()) {
            return "(tool '" + name() + "' returned empty output)";
        }
        String trimmed = out.strip();
        if (trimmed.length() > MAX_OUTPUT_CHARS) {
            return trimmed.substring(0, MAX_OUTPUT_CHARS).stripTrailing()
                    + "\n... (truncated to " + MAX_OUTPUT_CHARS + " chars)";
        }
        return trimmed;
    }

    private static Set<String> deriveKeywords(Tool tool) {
        Set<String> set = new LinkedHashSet<>();
        Set<String> explicit = tool.triggerKeywords();
        if (explicit != null) {
            for (String kw : explicit) {
                if (kw != null && !kw.isBlank()) {
                    set.add(kw.trim().toLowerCase(Locale.ROOT));
                }
            }
        }
        if (tool.name() != null) {
            for (String part : tool.name().toLowerCase(Locale.ROOT).split("_")) {
                if (part.length() >= 3) {
                    set.add(part);
                }
            }
        }
        return Set.copyOf(set);
    }
}
