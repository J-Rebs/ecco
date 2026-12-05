package com.ecco.tools;

import com.ecco.model.ToolDefinition;
import com.google.gson.Gson;
import com.google.gson.GsonBuilder;
import com.google.gson.JsonArray;
import com.google.gson.JsonElement;
import com.google.gson.JsonObject;
import com.google.gson.JsonParser;

import java.io.IOException;
import java.net.URI;
import java.net.http.HttpClient;
import java.net.http.HttpRequest;
import java.net.http.HttpResponse;
import java.nio.charset.StandardCharsets;
import java.time.Duration;
import java.util.ArrayList;
import java.util.LinkedHashSet;
import java.util.List;
import java.util.Locale;
import java.util.Map;
import java.util.Objects;
import java.util.Set;
import java.util.regex.Matcher;
import java.util.regex.Pattern;

/**
 * Permissioned "smarter curler" tool ({@code fetch_url}) tailored for small local models:
 * <ul>
 *   <li>Strips scripts/styles/HTML into clean readable paragraphs.</li>
 *   <li>Parses <b>RSS 2.0 &amp; Atom XML feeds</b> natively into crisp item bullets.</li>
 *   <li>Pretty-compacts JSON responses safely within a bounded character budget.</li>
 *   <li>Supports optional {@code focus} keyword windowing ("grep for web pages") so
 *       long pages return the relevant middle paragraphs instead of just the top header.</li>
 *   <li>Supports optional {@code include_links="true"} to list real discovered links
 *       instead of guessing deep URLs.</li>
 * </ul>
 */
public final class FetchUrlTool implements Tool {

    public static final String NAME = "fetch_url";
    public static final int DEFAULT_MAX_CHARS = 2200;
    private static final String USER_AGENT = "Ecco-CLI/0.1 (local open-source CLI assistant)";
    private static final Duration TIMEOUT = Duration.ofSeconds(12);
    private static final Gson PRETTY_GSON = new GsonBuilder().setPrettyPrinting().disableHtmlEscaping().create();

    private static final Pattern RSS_ITEM_PATTERN = Pattern.compile("(?is)<(item|entry)\\b[^>]*>(.*?)</\\1>");
    private static final Pattern ANCHOR_HREF_PATTERN = Pattern.compile(
            "(?is)<a\\s+[^>]*href=[\"']([^\"'#\\s]+)[\"'][^>]*>(.*?)</a>");

    private final HttpClient httpClient;
    private final int maxChars;

    public FetchUrlTool() {
        this(HttpClient.newBuilder()
                .followRedirects(HttpClient.Redirect.NORMAL)
                .connectTimeout(Duration.ofSeconds(6))
                .build(), DEFAULT_MAX_CHARS);
    }

    public FetchUrlTool(HttpClient httpClient, int maxChars) {
        this.httpClient = Objects.requireNonNull(httpClient, "httpClient must not be null");
        this.maxChars = maxChars;
    }

    @Override
    public String name() {
        return NAME;
    }

    @Override
    public ToolCategory category() {
        return ToolCategory.WEB;
    }

    @Override
    public String description() {
        return "Fetch an http/https URL, RSS/Atom feed, or JSON endpoint and extract clean readable text "
                + "(supports optional `focus` keyword filtering and `include_links`). "
                + "Always use this instead of shell `curl`, and NEVER invent/guess deep encoded URLs.";
    }

    @Override
    public String scopeAndLimits() {
        return "Read-only HTTP GET (requires [y/N] approval, http/https only, 12s timeout, "
                + maxChars + "-char output cap; parses HTML, RSS/Atom XML, and JSON, "
                + "but does not run JavaScript or bypass paywalls/CAPTCHAs).";
    }

    @Override
    public ToolDefinition definition() {
        JsonObject urlProp = new JsonObject();
        urlProp.addProperty("type", "string");
        urlProp.addProperty("description",
                "Known http:// or https:// URL (from user, web_search, or a known root/RSS/JSON endpoint—never guess opaque query strings).");

        JsonObject focusProp = new JsonObject();
        focusProp.addProperty("type", "string");
        focusProp.addProperty("description",
                "Optional keyword/phrase (e.g. 'January', 'winter', 'pricing') to extract matching paragraphs from long pages.");

        JsonObject linksProp = new JsonObject();
        linksProp.addProperty("type", "string");
        linksProp.addProperty("description",
                "Optional: set to 'true' to append up to 10 discovered http/https links from the page.");

        JsonObject props = new JsonObject();
        props.add("url", urlProp);
        props.add("focus", focusProp);
        props.add("include_links", linksProp);

        JsonArray required = new JsonArray();
        required.add("url");

        JsonObject schema = new JsonObject();
        schema.addProperty("type", "object");
        schema.add("properties", props);
        schema.add("required", required);
        return new ToolDefinition(name(), description(), schema);
    }

    @Override
    public String describeAction(Map<String, String> arguments) {
        String url = arguments.getOrDefault("url", "").trim();
        String focus = arguments.getOrDefault("focus", "").trim();
        return "Fetch & extract readable content from URL:\n  " + url
                + (focus.isEmpty() ? "" : " (focus: \"" + focus + "\")");
    }

    @Override
    public String execute(Map<String, String> arguments) throws IOException {
        String rawUrl = arguments.getOrDefault("url", "").trim();
        String focus = arguments.getOrDefault("focus", "").trim();
        boolean includeLinks = "true".equalsIgnoreCase(arguments.getOrDefault("include_links", "").trim());

        if (rawUrl.isEmpty()) {
            return "[error] Missing required argument: url";
        }
        URI uri;
        try {
            uri = URI.create(rawUrl);
        } catch (IllegalArgumentException e) {
            return "[error] Invalid URL: " + rawUrl;
        }
        String scheme = uri.getScheme() == null ? "" : uri.getScheme().toLowerCase(Locale.ROOT);
        if (!scheme.equals("http") && !scheme.equals("https")) {
            return "[error] Only http:// and https:// URLs are supported.";
        }

        HttpRequest req = HttpRequest.newBuilder()
                .uri(uri)
                .timeout(TIMEOUT)
                .header("User-Agent", USER_AGENT)
                .header("Accept", "application/rss+xml,application/atom+xml,application/json,text/html,text/plain;q=0.9,*/*;q=0.5")
                .GET()
                .build();

        try {
            HttpResponse<String> resp = httpClient.send(req, HttpResponse.BodyHandlers.ofString(StandardCharsets.UTF_8));
            if (resp.statusCode() < 200 || resp.statusCode() >= 300) {
                return "[error] HTTP " + resp.statusCode() + " from " + rawUrl;
            }
            String contentType = resp.headers().firstValue("content-type").orElse("").toLowerCase(Locale.ROOT);
            String body = resp.body() == null ? "" : resp.body();

            String extracted;
            if (looksLikeFeedXml(contentType, body)) {
                extracted = parseRssOrAtomFeed(body, focus, 8);
            } else if (contentType.contains("json") || looksLikeJson(body)) {
                extracted = formatJsonCleanly(body, focus);
            } else if (contentType.contains("plain")) {
                extracted = applyFocusWindow(body.strip(), focus, maxChars);
            } else {
                String cleanText = htmlToCleanText(body);
                extracted = applyFocusWindow(cleanText, focus, includeLinks ? (maxChars - 450) : maxChars);
                if (includeLinks) {
                    String linksBlock = extractLinks(body, uri, 10);
                    if (!linksBlock.isEmpty()) {
                        extracted = extracted + "\n\nDiscovered links:\n" + linksBlock;
                    }
                }
            }

            if (extracted.isBlank()) {
                return "(fetched " + rawUrl + " — no readable text content found; page may require JavaScript)";
            }
            if (extracted.length() > maxChars) {
                extracted = extracted.substring(0, maxChars).stripTrailing()
                        + "\n... (truncated to " + maxChars + " chars)";
            }
            return "--- URL: " + rawUrl + " ---\n" + extracted;
        } catch (InterruptedException e) {
            Thread.currentThread().interrupt();
            return "[interrupted] URL fetch cancelled.";
        }
    }

    public static boolean looksLikeFeedXml(String contentType, String body) {
        if (contentType.contains("rss") || contentType.contains("atom")) {
            return true;
        }
        String head = body.length() > 800 ? body.substring(0, 800).toLowerCase(Locale.ROOT) : body.toLowerCase(Locale.ROOT);
        return head.contains("<rss") || head.contains("<feed") && (head.contains("xmlns") || body.contains("<entry"));
    }

    private static boolean looksLikeJson(String body) {
        String trimmed = body.stripLeading();
        return trimmed.startsWith("{") || trimmed.startsWith("[");
    }

    /** Parses RSS 2.0 {@code <item>} or Atom {@code <entry>} XML feeds into concise bullet points. */
    public static String parseRssOrAtomFeed(String xml, String focus, int maxItems) {
        if (xml == null || xml.isBlank()) {
            return "";
        }
        Set<String> focusTerms = tokenizeFocus(focus);
        Matcher m = RSS_ITEM_PATTERN.matcher(xml);
        List<String> matched = new ArrayList<>();
        List<String> all = new ArrayList<>();

        while (m.find()) {
            String block = m.group(2);
            String title = cleanXmlText(extractTag(block, "title"));
            if (title.isEmpty()) {
                continue;
            }
            String pubDate = cleanXmlText(firstNonEmpty(extractTag(block, "pubDate"), extractTag(block, "updated"), extractTag(block, "published")));
            String source = cleanXmlText(extractTag(block, "source"));
            String link = extractFeedLink(block);
            String desc = cleanXmlText(firstNonEmpty(extractTag(block, "description"), extractTag(block, "summary")));
            if (desc.equalsIgnoreCase(title) || desc.startsWith(title)) {
                desc = "";
            } else if (desc.length() > 180) {
                desc = desc.substring(0, 180).stripTrailing() + "...";
            }

            StringBuilder item = new StringBuilder("- ").append(title);
            if (!source.isEmpty() && !title.endsWith(source)) {
                item.append(" [").append(source).append("]");
            }
            if (!pubDate.isEmpty()) {
                item.append(" (").append(shortenDate(pubDate)).append(")");
            }
            if (!desc.isEmpty()) {
                item.append("\n  ").append(desc);
            }
            if (!link.isEmpty() && !link.contains("news.google.com/rss/articles/CBM")) {
                item.append("\n  ").append(link);
            } else {
                String sourceUrl = extractAttr(block, "source", "url");
                if (!sourceUrl.isEmpty()) {
                    item.append("\n  ").append(sourceUrl);
                }
            }

            String formatted = item.toString();
            all.add(formatted);
            if (!focusTerms.isEmpty() && matchesAnyTerm(formatted, focusTerms)) {
                matched.add(formatted);
            }
        }

        List<String> chosen = (!focusTerms.isEmpty() && !matched.isEmpty()) ? matched : all;
        StringBuilder sb = new StringBuilder();
        int limit = Math.min(maxItems, chosen.size());
        for (int i = 0; i < limit; i++) {
            sb.append(chosen.get(i)).append("\n");
        }
        return sb.toString().stripTrailing();
    }

    private static String formatJsonCleanly(String rawJson, String focus) {
        try {
            JsonElement parsed = JsonParser.parseString(rawJson);
            String pretty = PRETTY_GSON.toJson(parsed);
            return applyFocusWindow(pretty, focus, DEFAULT_MAX_CHARS);
        } catch (RuntimeException e) {
            return applyFocusWindow(rawJson.strip(), focus, DEFAULT_MAX_CHARS);
        }
    }

    /**
     * Extracts paragraphs matching {@code focus} terms (plus 1 neighbor line for context)
     * when {@code focus} is provided; falls back to the top of {@code text} otherwise.
     */
    public static String applyFocusWindow(String text, String focus, int budgetChars) {
        if (text == null || text.isEmpty()) {
            return "";
        }
        Set<String> terms = tokenizeFocus(focus);
        if (terms.isEmpty() || text.length() <= budgetChars) {
            return text.length() <= budgetChars
                    ? text
                    : text.substring(0, budgetChars).stripTrailing() + "\n... (truncated)";
        }

        String[] lines = text.split("\\n");
        List<Integer> hitIndices = new ArrayList<>();
        for (int i = 0; i < lines.length; i++) {
            if (matchesAnyTerm(lines[i], terms)) {
                hitIndices.add(i);
            }
        }
        if (hitIndices.isEmpty()) {
            String head = text.substring(0, Math.min(text.length(), Math.max(200, budgetChars - 80))).stripTrailing();
            return "(no exact match for focus '" + focus + "'; showing page lead)\n" + head + "\n... (truncated)";
        }

        boolean[] include = new boolean[lines.length];
        for (int idx : hitIndices) {
            if (idx > 0) {
                include[idx - 1] = true;
            }
            include[idx] = true;
            if (idx + 1 < lines.length) {
                include[idx + 1] = true;
            }
        }

        StringBuilder out = new StringBuilder("[Focused excerpts matching \"" + focus + "\"]\n");
        boolean skipping = false;
        for (int i = 0; i < lines.length; i++) {
            if (include[i]) {
                if (skipping) {
                    out.append("...\n");
                    skipping = false;
                }
                if (out.length() + lines[i].length() + 2 > budgetChars) {
                    out.append("... (truncated)");
                    break;
                }
                out.append(lines[i]).append("\n");
            } else if (out.length() > 40) {
                skipping = true;
            }
        }
        return out.toString().stripTrailing();
    }

    public static String extractLinks(String html, URI baseUri, int maxLinks) {
        if (html == null || html.isBlank()) {
            return "";
        }
        Matcher m = ANCHOR_HREF_PATTERN.matcher(html);
        Set<String> seenUrls = new LinkedHashSet<>();
        StringBuilder out = new StringBuilder();
        while (m.find() && seenUrls.size() < maxLinks) {
            String rawHref = decodeEntities(m.group(1).trim());
            if (rawHref.startsWith("javascript:") || rawHref.startsWith("mailto:")) {
                continue;
            }
            URI resolved;
            try {
                resolved = baseUri.resolve(rawHref);
            } catch (IllegalArgumentException e) {
                continue;
            }
            String scheme = resolved.getScheme() == null ? "" : resolved.getScheme().toLowerCase(Locale.ROOT);
            if (!scheme.equals("http") && !scheme.equals("https")) {
                continue;
            }
            String urlStr = resolved.toString();
            if (!seenUrls.add(urlStr)) {
                continue;
            }
            String label = htmlToCleanText(m.group(2)).replace("\n", " ").trim();
            if (label.length() > 60) {
                label = label.substring(0, 60) + "...";
            }
            out.append("- ").append(label.isEmpty() ? urlStr : (label + " -> " + urlStr)).append("\n");
        }
        return out.toString().stripTrailing();
    }

    public static String htmlToCleanText(String html) {
        if (html == null || html.isBlank()) {
            return "";
        }
        String s = html;
        s = s.replaceAll("(?is)<!--.*?-->", " ");
        s = s.replaceAll("(?is)<(?:script|style|noscript|svg|nav|footer|iframe)[^>]*>.*?</(?:script|style|noscript|svg|nav|footer|iframe)>", " ");
        s = s.replaceAll("(?i)<br\\s*/?>", "\n");
        s = s.replaceAll("(?i)</(?:p|div|li|tr|h[1-6]|section|article|blockquote)>", "\n");
        s = s.replaceAll("(?s)<[^>]+>", " ");
        s = decodeEntities(s);
        String[] lines = s.split("\\R");
        StringBuilder out = new StringBuilder();
        for (String line : lines) {
            String compact = line.replaceAll("[ \\t\\x0B\\f]+", " ").trim();
            if (!compact.isEmpty()) {
                out.append(compact).append("\n");
            }
        }
        return out.toString().stripTrailing();
    }

    private static String extractTag(String xml, String tag) {
        Pattern p = Pattern.compile("(?is)<" + tag + "(?:\\s[^>]*)?>(.*?)</" + tag + ">");
        Matcher m = p.matcher(xml);
        return m.find() ? m.group(1) : "";
    }

    private static String extractAttr(String xml, String tag, String attr) {
        Pattern p = Pattern.compile("(?is)<" + tag + "\\s+[^>]*?" + attr + "=[\"']([^\"']+)[\"'][^>]*>");
        Matcher m = p.matcher(xml);
        return m.find() ? decodeEntities(m.group(1).trim()) : "";
    }

    private static String extractFeedLink(String block) {
        String textLink = cleanXmlText(extractTag(block, "link"));
        if (!textLink.isEmpty()) {
            return textLink;
        }
        return extractAttr(block, "link", "href");
    }

    private static String cleanXmlText(String raw) {
        if (raw == null || raw.isEmpty()) {
            return "";
        }
        String s = raw.replaceAll("(?is)<!\\[CDATA\\[(.*?)\\]\\]>", "$1");
        s = decodeEntities(s);
        s = s.replaceAll("(?s)<[^>]+>", " ");
        return s.replaceAll("\\s+", " ").trim();
    }

    private static String decodeEntities(String s) {
        return s.replace("&nbsp;", " ")
                .replace("&amp;", "&")
                .replace("&lt;", "<")
                .replace("&gt;", ">")
                .replace("&quot;", "\"")
                .replace("&#39;", "'")
                .replace("&apos;", "'")
                .replace("&ndash;", "-")
                .replace("&mdash;", "--");
    }

    private static String shortenDate(String pubDate) {
        // Trim trailing "00:00:00 GMT" or "+0000" noise from RSS dates when present.
        return pubDate.replaceAll("\\s+\\d{2}:\\d{2}:\\d{2}\\s+(?:GMT|UTC|[+-]\\d{4})$", "").trim();
    }

    private static String firstNonEmpty(String... vals) {
        for (String v : vals) {
            if (v != null && !v.isBlank()) {
                return v;
            }
        }
        return "";
    }

    private static Set<String> tokenizeFocus(String focus) {
        Set<String> terms = new LinkedHashSet<>();
        if (focus == null || focus.isBlank()) {
            return terms;
        }
        for (String w : focus.toLowerCase(Locale.ROOT).split("[^a-z0-9]+")) {
            if (w.length() >= 2) {
                terms.add(w);
            }
        }
        return terms;
    }

    private static boolean matchesAnyTerm(String text, Set<String> terms) {
        String lower = text.toLowerCase(Locale.ROOT);
        for (String term : terms) {
            if (lower.contains(term)) {
                return true;
            }
        }
        return false;
    }
}
