package com.ecco.ui;

import java.util.ArrayList;
import java.util.List;
import java.util.regex.Matcher;
import java.util.regex.Pattern;

/**
 * Renders model replies as a clean, calm, readable terminal block instead of a
 * raw stuttering markdown ticker.
 *
 * <p>When {@code ansiEnabled} is {@code true} (interactive TTY), applies subtle
 * ANSI styling for headings, bold text, inline code, fenced code blocks, and
 * bullets. When {@code false} (tests or piped stdout), emits clean plain text
 * with no ANSI escape codes.
 */
public final class ReplyRenderer {

    private static final String RESET = "\033[0m";
    private static final String BOLD = "\033[1m";
    private static final String DIM = "\033[2m";
    private static final String CYAN = "\033[36m";
    private static final String YELLOW = "\033[33m";
    private static final String GREEN = "\033[32m";

    private static final int RULE_WIDTH = 56;
    private static final int WRAP_WIDTH = 86;

    private static final Pattern BOLD_PATTERN = Pattern.compile("\\*\\*(.+?)\\*\\*");
    private static final Pattern INLINE_CODE_PATTERN = Pattern.compile("`([^`]+)`");

    private final boolean ansiEnabled;

    public ReplyRenderer(boolean ansiEnabled) {
        this.ansiEnabled = ansiEnabled;
    }

    public static ReplyRenderer auto() {
        return new ReplyRenderer(System.console() != null);
    }

    public String renderReply(String headerLabel, String rawMarkdown, String footerSummary) {
        StringBuilder sb = new StringBuilder();
        sb.append("\n");
        sb.append(renderRule(headerLabel, true)).append("\n");

        String body = formatBody(rawMarkdown == null ? "" : rawMarkdown.strip());
        sb.append(body);
        if (!body.endsWith("\n")) {
            sb.append("\n");
        }

        if (footerSummary != null && !footerSummary.isBlank()) {
            sb.append(renderRule(footerSummary, false)).append("\n");
        }
        return sb.toString();
    }

    public String formatBody(String markdown) {
        if (markdown == null || markdown.isBlank()) {
            return "";
        }
        String[] lines = markdown.replace("\r\n", "\n").split("\n", -1);
        StringBuilder out = new StringBuilder();
        boolean inCodeBlock = false;

        for (String line : lines) {
            String trimmed = line.trim();

            if (trimmed.startsWith("```")) {
                if (!inCodeBlock) {
                    inCodeBlock = true;
                    String lang = trimmed.substring(3).trim();
                    String tag = lang.isEmpty() ? "code" : lang;
                    out.append(style("  ┌─ " + tag + " ", DIM)).append("\n");
                } else {
                    inCodeBlock = false;
                    out.append(style("  └──────────", DIM)).append("\n");
                }
                continue;
            }

            if (inCodeBlock) {
                out.append(style("  │ ", DIM)).append(style(line, YELLOW)).append("\n");
                continue;
            }

            if (trimmed.isEmpty()) {
                out.append("\n");
                continue;
            }

            // Horizontal rules (--- or ***)
            if (trimmed.matches("^[-*_]{3,}$")) {
                out.append(style("  " + "─".repeat(40), DIM)).append("\n");
                continue;
            }

            // Markdown headings (#, ##, ###)
            if (trimmed.startsWith("#")) {
                String heading = trimmed.replaceFirst("^#+\\s*", "");
                out.append("  ").append(style(stripBoldMarkers(heading), BOLD + CYAN)).append("\n");
                continue;
            }

            // Unordered bullet list (- item or * item)
            if (trimmed.startsWith("- ") || trimmed.startsWith("* ")) {
                int indentSpaces = countLeadingSpaces(line);
                String indent = "  " + " ".repeat(Math.min(indentSpaces, 6));
                String content = trimmed.substring(2).trim();
                appendWrapped(out, content, indent + "• ", indent + "  ");
                continue;
            }

            // Normal paragraph or numbered list item
            appendWrapped(out, trimmed, "  ", "  ");
        }

        if (inCodeBlock) {
            out.append(style("  └──────────", DIM)).append("\n");
        }
        return out.toString().stripTrailing();
    }

    private void appendWrapped(StringBuilder out, String text, String firstPrefix, String contPrefix) {
        List<String> wrapped = wrapPlainText(text, WRAP_WIDTH - firstPrefix.length());
        for (int i = 0; i < wrapped.size(); i++) {
            String prefix = (i == 0) ? firstPrefix : contPrefix;
            out.append(prefix).append(styleInline(wrapped.get(i))).append("\n");
        }
    }

    private String styleInline(String text) {
        if (!ansiEnabled) {
            return text;
        }
        // Style `inline code` first, then **bold**.
        Matcher codeMatcher = INLINE_CODE_PATTERN.matcher(text);
        StringBuilder afterCode = new StringBuilder();
        while (codeMatcher.find()) {
            String replacement = Matcher.quoteReplacement(YELLOW + codeMatcher.group(1) + RESET);
            codeMatcher.appendReplacement(afterCode, replacement);
        }
        codeMatcher.appendTail(afterCode);

        Matcher boldMatcher = BOLD_PATTERN.matcher(afterCode.toString());
        StringBuilder afterBold = new StringBuilder();
        while (boldMatcher.find()) {
            String replacement = Matcher.quoteReplacement(BOLD + boldMatcher.group(1) + RESET);
            boldMatcher.appendReplacement(afterBold, replacement);
        }
        boldMatcher.appendTail(afterBold);
        return afterBold.toString();
    }

    private String renderRule(String label, boolean accent) {
        String cleanLabel = label == null ? "" : label.trim();
        int pad = Math.max(4, RULE_WIDTH - cleanLabel.length() - 4);
        String line = "── " + cleanLabel + " " + "─".repeat(pad);
        return style(line, accent ? BOLD + GREEN : DIM);
    }

    private String style(String text, String ansiCode) {
        return ansiEnabled ? ansiCode + text + RESET : text;
    }

    private static String stripBoldMarkers(String text) {
        return BOLD_PATTERN.matcher(text).replaceAll("$1");
    }

    private static int countLeadingSpaces(String s) {
        int count = 0;
        while (count < s.length() && s.charAt(count) == ' ') {
            count++;
        }
        return count;
    }

    static List<String> wrapPlainText(String text, int maxWidth) {
        if (text.length() <= maxWidth || maxWidth < 20) {
            return List.of(text);
        }
        List<String> lines = new ArrayList<>();
        String[] words = text.split("\\s+");
        StringBuilder current = new StringBuilder();
        for (String word : words) {
            if (current.isEmpty()) {
                current.append(word);
            } else if (current.length() + 1 + word.length() <= maxWidth) {
                current.append(' ').append(word);
            } else {
                lines.add(current.toString());
                current.setLength(0);
                current.append(word);
            }
        }
        if (!current.isEmpty()) {
            lines.add(current.toString());
        }
        return lines;
    }
}
