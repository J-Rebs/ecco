package com.ecco.ui;

import java.util.ArrayList;
import java.util.List;
import java.util.Set;
import java.util.regex.Matcher;
import java.util.regex.Pattern;

/**
 * Renders model replies with rich, calm multicolor terminal styling for both
 * Markdown and inline/block HTML.
 *
 * <p>Supports:
 * <ul>
 *   <li>Multicolor Markdown headings ({@code #}, {@code ##}, {@code ###}),
 *       {@code **bold**}, {@code *italic*}, {@code ~~strike~~}, {@code `code`},
 *       clickable OSC-8 {@code [label](url)} links, {@code >} blockquotes,
 *       Unicode box-drawn Markdown tables, and syntax-highlighted fenced code blocks.</li>
 *   <li>Native HTML block &amp; inline tags ({@code <h1>..<h3>}, {@code <p>},
 *       {@code <b>/<strong>}, {@code <i>/<em>}, {@code <code>/<pre>},
 *       {@code <ul>/<ol>/<li>}, {@code <blockquote>}, {@code <a href>},
 *       {@code <hr>}, {@code <br>}, and {@code <span style="color:...">})
 *       outside fenced code blocks, with entity decoding.</li>
 * </ul>
 *
 * <p>When {@code ansiEnabled} is {@code false} (unit tests or piped stdout),
 * emits clean plain text with zero ANSI escape codes.
 */
public final class ReplyRenderer {

    private static final String RESET = "\033[0m";
    private static final String BOLD = "\033[1m";
    private static final String DIM = "\033[2m";
    private static final String ITALIC = "\033[3m";
    private static final String UNDERLINE = "\033[4m";
    private static final String STRIKE = "\033[9m";

    private static final String RED = "\033[31m";
    private static final String GREEN = "\033[32m";
    private static final String YELLOW = "\033[33m";
    private static final String BLUE = "\033[34m";
    private static final String MAGENTA = "\033[35m";
    private static final String CYAN = "\033[36m";
    private static final String BRIGHT_CYAN = "\033[96m";
    private static final String BRIGHT_MAGENTA = "\033[95m";
    private static final String BRIGHT_BLUE = "\033[94m";
    private static final String BRIGHT_GREEN = "\033[92m";
    private static final String BRIGHT_YELLOW = "\033[93m";

    private static final int RULE_WIDTH = 60;
    private static final int WRAP_WIDTH = 86;

    private static final Pattern LINK_PATTERN = Pattern.compile("\\[([^\\]]+)\\]\\((https?://[^)\\s]+)\\)");
    private static final Pattern INLINE_CODE_PATTERN = Pattern.compile("`([^`]+)`");
    private static final Pattern BOLD_PATTERN = Pattern.compile("\\*\\*(.+?)\\*\\*");
    private static final Pattern STRIKE_PATTERN = Pattern.compile("~~(.+?)~~");
    private static final Pattern ITALIC_PATTERN = Pattern.compile("(?<!\\*)\\*([^*\\n]+?)\\*(?!\\*)");
    private static final Pattern NUMBERED_LIST_PATTERN = Pattern.compile("^(\\d+\\.)\\s+(.*)$");
    private static final Pattern HTML_TAG_DETECT = Pattern.compile(
            "(?i)<\\s*/?(?:h[1-6]|p|div|br|hr|ul|ol|li|strong|b|em|i|code|pre|blockquote|a|span|table|tr|th|td)\\b[^>]*>");
    private static final Pattern HTML_ANCHOR = Pattern.compile(
            "(?is)<a\\s+[^>]*href=[\"']([^\"']+)[\"'][^>]*>(.*?)</a>");
    private static final Pattern HTML_COLOR_SPAN = Pattern.compile(
            "(?is)<span\\s+[^>]*style=[\"'][^\"']*color\\s*:\\s*([a-zA-Z]+)[^\"']*[\"'][^>]*>(.*?)</span>");
    private static final Pattern COLOR_TAG_PLACEHOLDER = Pattern.compile("\\{\\{COLOR:([a-z]+)\\}\\}(.*?)\\{\\{/COLOR\\}\\}");

    private static final Pattern CODE_TOKEN_PATTERN = Pattern.compile(
            "(//.*$|#[^!].*$)|(\"(?:\\\\.|[^\"\\\\])*\"|'(?:\\\\.|[^'\\\\])*')|\\b(\\d+(?:\\.\\d+)?)\\b|\\b([A-Za-z_][A-Za-z0-9_]*)\\b");

    private static final Set<String> CODE_KEYWORDS = Set.of(
            "public", "private", "protected", "class", "interface", "record", "enum", "extends", "implements",
            "static", "final", "void", "return", "new", "if", "else", "for", "while", "switch", "case",
            "try", "catch", "finally", "throw", "throws", "import", "package", "true", "false", "null",
            "def", "lambda", "async", "await", "yield", "from", "as", "with", "in", "not", "and", "or",
            "const", "let", "var", "function", "export", "default", "select", "where", "join", "group",
            "order", "limit", "int", "long", "double", "boolean", "string", "varargs", "self", "this");

    private final boolean ansiEnabled;

    public ReplyRenderer(boolean ansiEnabled) {
        this.ansiEnabled = ansiEnabled;
    }

    public static ReplyRenderer auto() {
        return new ReplyRenderer(System.console() != null);
    }

    public boolean isAnsiEnabled() {
        return ansiEnabled;
    }

    /** Formats the interactive {@code you [ctx X% left] > } prompt with health color coding. */
    public String formatPrompt(int remainingPercent) {
        String pctText = "ctx " + remainingPercent + "% left";
        if (!ansiEnabled) {
            return "\nyou [" + pctText + "] > ";
        }
        String pctColor = remainingPercent >= 50 ? GREEN : (remainingPercent >= 20 ? YELLOW : RED);
        return "\n" + BOLD + BRIGHT_CYAN + "you" + RESET
                + " " + DIM + "[" + RESET + pctColor + pctText + RESET + DIM + "]" + RESET
                + " " + BOLD + ">" + RESET + " ";
    }

    public String renderReply(String headerLabel, String rawContent, String footerSummary) {
        StringBuilder sb = new StringBuilder();
        sb.append("\n");
        sb.append(renderRule(headerLabel, true)).append("\n");

        String body = formatBody(rawContent == null ? "" : rawContent.strip());
        sb.append(body);
        if (!body.endsWith("\n")) {
            sb.append("\n");
        }

        if (footerSummary != null && !footerSummary.isBlank()) {
            sb.append(renderRule(footerSummary, false)).append("\n");
        }
        return sb.toString();
    }

    public String formatBody(String rawText) {
        if (rawText == null || rawText.isBlank()) {
            return "";
        }
        String normalized = normalizeHtmlOutsideCodeFences(rawText.replace("\r\n", "\n"));
        String[] lines = normalized.split("\n", -1);
        StringBuilder out = new StringBuilder();
        boolean inCodeBlock = false;
        String codeLang = "";

        for (int i = 0; i < lines.length; i++) {
            String line = lines[i];
            String trimmed = line.trim();

            if (trimmed.startsWith("```")) {
                if (!inCodeBlock) {
                    inCodeBlock = true;
                    codeLang = trimmed.substring(3).trim();
                    String tag = codeLang.isEmpty() ? "code" : codeLang;
                    out.append(style("  ┌─ ", DIM))
                            .append(style(tag, BOLD + BRIGHT_YELLOW))
                            .append(style(" " + "─".repeat(Math.max(8, 34 - tag.length())), DIM))
                            .append("\n");
                } else {
                    inCodeBlock = false;
                    codeLang = "";
                    out.append(style("  └" + "─".repeat(38), DIM)).append("\n");
                }
                continue;
            }

            if (inCodeBlock) {
                out.append(style("  │ ", DIM)).append(highlightCodeLine(line)).append("\n");
                continue;
            }

            if (trimmed.isEmpty()) {
                out.append("\n");
                continue;
            }

            // Markdown table block detection: header row + separator row (|---|---|)
            if (isTableRow(trimmed) && i + 1 < lines.length && isTableSeparator(lines[i + 1].trim())) {
                List<String> tableLines = new ArrayList<>();
                while (i < lines.length && isTableRow(lines[i].trim())) {
                    tableLines.add(lines[i].trim());
                    i++;
                }
                i--; // Compensate for loop increment
                renderTable(out, tableLines);
                continue;
            }

            // Horizontal rules (--- or ***)
            if (trimmed.matches("^[-*_]{3,}$")) {
                out.append(style("  " + "─".repeat(44), DIM)).append("\n");
                continue;
            }

            // Multicolor heading hierarchy (# H1, ## H2, ### H3+)
            if (trimmed.startsWith("#")) {
                int level = countHeadingLevel(trimmed);
                String heading = stripBoldMarkers(trimmed.replaceFirst("^#+\\s*", ""));
                if (level == 1) {
                    out.append("  ").append(style(heading, BOLD + BRIGHT_MAGENTA)).append("\n");
                    out.append("  ").append(style("═".repeat(Math.min(heading.length(), 48)), MAGENTA)).append("\n");
                } else if (level == 2) {
                    out.append("  ").append(style(heading, BOLD + BRIGHT_CYAN)).append("\n");
                } else {
                    out.append("  ").append(style(heading, BOLD + BRIGHT_BLUE)).append("\n");
                }
                continue;
            }

            // Blockquote (> ...)
            if (trimmed.startsWith(">")) {
                String quoteText = trimmed.replaceFirst("^>+\\s*", "");
                String prefix = "  " + style("┃ ", MAGENTA);
                List<String> wrapped = wrapPlainText(quoteText, WRAP_WIDTH - 4);
                for (String w : wrapped) {
                    out.append(prefix).append(style(styleInline(w), ITALIC)).append("\n");
                }
                continue;
            }

            // Unordered bullet list (- item or * item)
            if (trimmed.startsWith("- ") || trimmed.startsWith("* ")) {
                int indentSpaces = countLeadingSpaces(line);
                String indent = "  " + " ".repeat(Math.min(indentSpaces, 6));
                String content = trimmed.substring(2).trim();
                String bullet = style("• ", BRIGHT_CYAN);
                appendWrappedWithStyledPrefix(out, content, indent + bullet, indent + "  ", indent.length() + 2);
                continue;
            }

            // Numbered list (1. item)
            Matcher numMatcher = NUMBERED_LIST_PATTERN.matcher(trimmed);
            if (numMatcher.matches()) {
                int indentSpaces = countLeadingSpaces(line);
                String indent = "  " + " ".repeat(Math.min(indentSpaces, 6));
                String num = numMatcher.group(1) + " ";
                String content = numMatcher.group(2).trim();
                appendWrappedWithStyledPrefix(
                        out,
                        content,
                        indent + style(num, BOLD + CYAN),
                        indent + " ".repeat(num.length()),
                        indent.length() + num.length());
                continue;
            }

            // Standard paragraph
            appendWrappedWithStyledPrefix(out, trimmed, "  ", "  ", 2);
        }

        if (inCodeBlock) {
            out.append(style("  └" + "─".repeat(38), DIM)).append("\n");
        }
        return out.toString().stripTrailing();
    }

    /**
     * Converts native HTML fragments outside fenced code blocks into normalized
     * Markdown + color placeholders so both HTML and Markdown render richly.
     */
    static String normalizeHtmlOutsideCodeFences(String text) {
        if (!HTML_TAG_DETECT.matcher(text).find()) {
            return text;
        }
        // Walk line by line so fenced ```html code blocks stay untouched!
        String[] lines = text.split("\n", -1);
        StringBuilder result = new StringBuilder();
        StringBuilder htmlChunk = new StringBuilder();
        boolean inFence = false;

        for (int i = 0; i < lines.length; i++) {
            String line = lines[i];
            if (line.trim().startsWith("```")) {
                if (!inFence && !htmlChunk.isEmpty()) {
                    result.append(convertHtmlFragment(htmlChunk.toString()));
                    htmlChunk.setLength(0);
                }
                inFence = !inFence;
                result.append(line).append(i + 1 < lines.length ? "\n" : "");
            } else if (inFence) {
                result.append(line).append(i + 1 < lines.length ? "\n" : "");
            } else {
                htmlChunk.append(line).append(i + 1 < lines.length ? "\n" : "");
            }
        }
        if (!htmlChunk.isEmpty()) {
            result.append(convertHtmlFragment(htmlChunk.toString()));
        }
        return result.toString();
    }

    private static String convertHtmlFragment(String html) {
        if (!HTML_TAG_DETECT.matcher(html).find()) {
            return html;
        }
        String s = html;
        // Preserve <pre><code>...</code></pre> as fenced blocks
        s = s.replaceAll("(?is)<pre[^>]*>\\s*<code[^>]*>(.*?)</code>\\s*</pre>", "\n```\n$1\n```\n");
        s = s.replaceAll("(?is)<pre[^>]*>(.*?)</pre>", "\n```\n$1\n```\n");
        // HTML tables -> Markdown tables
        s = convertHtmlTables(s);
        // Color spans -> internal color placeholders
        s = HTML_COLOR_SPAN.matcher(s).replaceAll(mr ->
                "{{COLOR:" + mr.group(1).toLowerCase() + "}}" + mr.group(2) + "{{/COLOR}}");
        // Links -> Markdown links
        s = HTML_ANCHOR.matcher(s).replaceAll("[$2]($1)");
        // Headings
        s = s.replaceAll("(?is)<h1[^>]*>(.*?)</h1>", "\n# $1\n");
        s = s.replaceAll("(?is)<h2[^>]*>(.*?)</h2>", "\n## $1\n");
        s = s.replaceAll("(?is)<h[3-6][^>]*>(.*?)</h[3-6]>", "\n### $1\n");
        // Blockquotes & lists
        s = s.replaceAll("(?is)<blockquote[^>]*>(.*?)</blockquote>", "\n> $1\n");
        s = s.replaceAll("(?is)<li[^>]*>(.*?)</li>", "\n- $1");
        s = s.replaceAll("(?is)</?(?:ul|ol)[^>]*>", "\n");
        // Inline emphasis & code
        s = s.replaceAll("(?is)<(?:strong|b)[^>]*>(.*?)</(?:strong|b)>", "**$1**");
        s = s.replaceAll("(?is)<(?:em|i)[^>]*>(.*?)</(?:em|i)>", "*$1*");
        s = s.replaceAll("(?is)<(?:s|del|strike)[^>]*>(.*?)</(?:s|del|strike)>", "~~$1~~");
        s = s.replaceAll("(?is)<code[^>]*>(.*?)</code>", "`$1`");
        // Paragraphs, line breaks, rules
        s = s.replaceAll("(?is)<hr\\s*/?>", "\n---\n");
        s = s.replaceAll("(?is)<br\\s*/?>", "\n");
        s = s.replaceAll("(?is)<p[^>]*>(.*?)</p>", "\n$1\n");
        s = s.replaceAll("(?is)</?(?:div|section|article|main|header|footer|html|head|body|span)[^>]*>", "");
        return decodeHtmlEntities(s);
    }

    private static String convertHtmlTables(String html) {
        Pattern tablePattern = Pattern.compile("(?is)<table[^>]*>(.*?)</table>");
        Matcher m = tablePattern.matcher(html);
        StringBuilder sb = new StringBuilder();
        while (m.find()) {
            String inner = m.group(1);
            List<List<String>> rows = new ArrayList<>();
            Matcher trMatcher = Pattern.compile("(?is)<tr[^>]*>(.*?)</tr>").matcher(inner);
            while (trMatcher.find()) {
                List<String> cells = new ArrayList<>();
                Matcher cellMatcher = Pattern.compile("(?is)<t[hd][^>]*>(.*?)</t[hd]>").matcher(trMatcher.group(1));
                while (cellMatcher.find()) {
                    cells.add(cellMatcher.group(1).replaceAll("\\s+", " ").trim());
                }
                if (!cells.isEmpty()) {
                    rows.add(cells);
                }
            }
            StringBuilder mdTable = new StringBuilder("\n");
            for (int r = 0; r < rows.size(); r++) {
                mdTable.append("| ").append(String.join(" | ", rows.get(r))).append(" |\n");
                if (r == 0) {
                    mdTable.append("|");
                    for (int c = 0; c < rows.get(0).size(); c++) {
                        mdTable.append(" --- |");
                    }
                    mdTable.append("\n");
                }
            }
            m.appendReplacement(sb, Matcher.quoteReplacement(mdTable.toString()));
        }
        m.appendTail(sb);
        return sb.toString();
    }

    private static String decodeHtmlEntities(String text) {
        return text
                .replace("&amp;", "&")
                .replace("&lt;", "<")
                .replace("&gt;", ">")
                .replace("&quot;", "\"")
                .replace("&#39;", "'")
                .replace("&apos;", "'")
                .replace("&nbsp;", " ");
    }

    private void renderTable(StringBuilder out, List<String> tableLines) {
        List<List<String>> rows = new ArrayList<>();
        for (int idx = 0; idx < tableLines.size(); idx++) {
            if (idx == 1 && isTableSeparator(tableLines.get(idx))) {
                continue;
            }
            rows.add(splitTableCells(tableLines.get(idx)));
        }
        if (rows.isEmpty()) {
            return;
        }
        int cols = rows.stream().mapToInt(List::size).max().orElse(0);
        int[] widths = new int[cols];
        for (List<String> row : rows) {
            for (int c = 0; c < row.size(); c++) {
                widths[c] = Math.max(widths[c], Math.min(34, visibleLength(row.get(c))));
            }
        }

        out.append("  ").append(style(tableBorder('┌', '┬', '┐', widths), DIM)).append("\n");
        for (int r = 0; r < rows.size(); r++) {
            List<String> row = rows.get(r);
            out.append("  ").append(style("│", DIM));
            for (int c = 0; c < cols; c++) {
                String cell = c < row.size() ? row.get(c) : "";
                String padded = padVisible(cell, widths[c]);
                String rendered = (r == 0) ? style(stripBoldMarkers(padded), BOLD + BRIGHT_CYAN) : styleInline(padded);
                out.append(" ").append(rendered).append(" ").append(style("│", DIM));
            }
            out.append("\n");
            if (r == 0 && rows.size() > 1) {
                out.append("  ").append(style(tableBorder('├', '┼', '┤', widths), DIM)).append("\n");
            }
        }
        out.append("  ").append(style(tableBorder('└', '┴', '┘', widths), DIM)).append("\n");
    }

    private static String tableBorder(char left, char mid, char right, int[] widths) {
        StringBuilder sb = new StringBuilder();
        sb.append(left);
        for (int i = 0; i < widths.length; i++) {
            sb.append("─".repeat(widths[i] + 2));
            sb.append(i + 1 < widths.length ? mid : right);
        }
        return sb.toString();
    }

    private static List<String> splitTableCells(String line) {
        String inner = line;
        if (inner.startsWith("|")) {
            inner = inner.substring(1);
        }
        if (inner.endsWith("|")) {
            inner = inner.substring(0, inner.length() - 1);
        }
        String[] parts = inner.split("\\|", -1);
        List<String> cells = new ArrayList<>(parts.length);
        for (String p : parts) {
            cells.add(p.trim());
        }
        return cells;
    }

    private static boolean isTableRow(String trimmed) {
        return trimmed.startsWith("|") && trimmed.endsWith("|") && trimmed.length() >= 3;
    }

    private static boolean isTableSeparator(String trimmed) {
        if (!isTableRow(trimmed)) {
            return false;
        }
        String inner = trimmed.replace("|", "").replace(":", "").replace("-", "").trim();
        return inner.isEmpty() && trimmed.contains("-");
    }

    private String highlightCodeLine(String line) {
        if (!ansiEnabled) {
            return line;
        }
        Matcher m = CODE_TOKEN_PATTERN.matcher(line);
        StringBuilder sb = new StringBuilder();
        while (m.find()) {
            String replacement;
            if (m.group(1) != null) {
                replacement = DIM + m.group(1) + RESET;
            } else if (m.group(2) != null) {
                replacement = GREEN + m.group(2) + RESET;
            } else if (m.group(3) != null) {
                replacement = BRIGHT_CYAN + m.group(3) + RESET;
            } else {
                String word = m.group(4);
                replacement = CODE_KEYWORDS.contains(word) ? (BRIGHT_MAGENTA + word + RESET) : word;
            }
            m.appendReplacement(sb, Matcher.quoteReplacement(replacement));
        }
        m.appendTail(sb);
        return sb.toString();
    }

    private void appendWrappedWithStyledPrefix(
            StringBuilder out,
            String text,
            String firstPrefix,
            String contPrefix,
            int prefixWidth) {
        List<String> wrapped = wrapPlainText(text, WRAP_WIDTH - prefixWidth);
        for (int i = 0; i < wrapped.size(); i++) {
            String prefix = (i == 0) ? firstPrefix : contPrefix;
            out.append(prefix).append(styleInline(wrapped.get(i))).append("\n");
        }
    }

    private String styleInline(String text) {
        if (!ansiEnabled) {
            return COLOR_TAG_PLACEHOLDER.matcher(text).replaceAll("$2");
        }
        String s = text;

        // 1. Named HTML <span style="color:..."> placeholders
        s = replacePattern(s, COLOR_TAG_PLACEHOLDER, mr ->
                ansiColorByName(mr.group(1)) + mr.group(2) + RESET);

        // 2. Clickable OSC-8 Markdown links [label](url)
        s = replacePattern(s, LINK_PATTERN, mr -> {
            String label = mr.group(1);
            String url = mr.group(2);
            return "\033]8;;" + url + "\033\\" + UNDERLINE + BRIGHT_BLUE + label + RESET
                    + "\033]8;;\033\\" + DIM + " (" + url + ")" + RESET;
        });

        // 3. Inline `code`
        s = replacePattern(s, INLINE_CODE_PATTERN, mr -> BRIGHT_YELLOW + mr.group(1) + RESET);

        // 4. **bold**, ~~strike~~, *italic*
        s = replacePattern(s, BOLD_PATTERN, mr -> BOLD + mr.group(1) + RESET);
        s = replacePattern(s, STRIKE_PATTERN, mr -> STRIKE + DIM + mr.group(1) + RESET);
        s = replacePattern(s, ITALIC_PATTERN, mr -> ITALIC + mr.group(1) + RESET);
        return s;
    }

    private static String replacePattern(
            String input,
            Pattern pattern,
            java.util.function.Function<Matcher, String> replacer) {
        Matcher m = pattern.matcher(input);
        StringBuilder sb = new StringBuilder();
        while (m.find()) {
            m.appendReplacement(sb, Matcher.quoteReplacement(replacer.apply(m)));
        }
        m.appendTail(sb);
        return sb.toString();
    }

    private static String ansiColorByName(String name) {
        return switch (name.toLowerCase()) {
            case "red", "crimson", "coral" -> RED;
            case "green", "lime", "emerald" -> BRIGHT_GREEN;
            case "yellow", "gold", "amber", "orange" -> BRIGHT_YELLOW;
            case "blue", "navy" -> BRIGHT_BLUE;
            case "magenta", "purple", "pink" -> BRIGHT_MAGENTA;
            case "cyan", "teal", "aqua" -> BRIGHT_CYAN;
            default -> CYAN;
        };
    }

    private String renderRule(String label, boolean accent) {
        String cleanLabel = label == null ? "" : label.trim();
        int pad = Math.max(4, RULE_WIDTH - cleanLabel.length() - 4);
        String line = "── " + cleanLabel + " " + "─".repeat(pad);
        return style(line, accent ? BOLD + BRIGHT_GREEN : DIM);
    }

    private String style(String text, String ansiCode) {
        return ansiEnabled ? ansiCode + text + RESET : text;
    }

    private static int countHeadingLevel(String trimmed) {
        int count = 0;
        while (count < trimmed.length() && trimmed.charAt(count) == '#') {
            count++;
        }
        return count;
    }

    private static String stripBoldMarkers(String text) {
        return BOLD_PATTERN.matcher(text).replaceAll("$1");
    }

    private static int visibleLength(String text) {
        String stripped = COLOR_TAG_PLACEHOLDER.matcher(text).replaceAll("$2");
        stripped = BOLD_PATTERN.matcher(stripped).replaceAll("$1");
        stripped = INLINE_CODE_PATTERN.matcher(stripped).replaceAll("$1");
        return stripped.length();
    }

    private static String padVisible(String text, int width) {
        int len = visibleLength(text);
        if (len >= width) {
            return text;
        }
        return text + " ".repeat(width - len);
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
