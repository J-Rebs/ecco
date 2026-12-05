package com.ecco.tools;

import com.ecco.model.ToolDefinition;
import com.google.gson.JsonArray;
import com.google.gson.JsonObject;

import java.io.IOException;
import java.net.URI;
import java.net.http.HttpClient;
import java.net.http.HttpRequest;
import java.net.http.HttpResponse;
import java.nio.charset.StandardCharsets;
import java.time.Duration;
import java.util.Map;
import java.util.Objects;

/**
 * Permissioned "smarter curler" tool ({@code fetch_url}) that fetches an
 * {@code http/https} web page and extracts clean, readable plain text (stripping
 * scripts, styles, and HTML markup) bounded to fit a 3B model's context window.
 */
public final class FetchUrlTool implements Tool {

    public static final String NAME = "fetch_url";
    public static final int DEFAULT_MAX_CHARS = 2000;
    private static final String USER_AGENT = "Ecco-CLI/0.1 (local learning assistant)";
    private static final Duration TIMEOUT = Duration.ofSeconds(12);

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
        return "Fetch an http/https URL and extract clean readable text (smarter than raw curl: "
                + "strips HTML/scripts/CSS and truncates safely).";
    }

    @Override
    public String scopeAndLimits() {
        return "Read-only HTTP GET (requires [y/N] approval, http/https only, 12s timeout, "
                + maxChars + "-char extracted text cap; does not execute JavaScript or bypass paywalls/CAPTCHAs).";
    }

    @Override
    public ToolDefinition definition() {
        JsonObject urlProp = new JsonObject();
        urlProp.addProperty("type", "string");
        urlProp.addProperty("description", "Full http:// or https:// URL to fetch and read.");

        JsonObject props = new JsonObject();
        props.add("url", urlProp);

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
        return "Fetch & extract readable text from URL:\n  " + arguments.getOrDefault("url", "").trim();
    }

    @Override
    public String execute(Map<String, String> arguments) throws IOException {
        String rawUrl = arguments.getOrDefault("url", "").trim();
        if (rawUrl.isEmpty()) {
            return "[error] Missing required argument: url";
        }
        URI uri;
        try {
            uri = URI.create(rawUrl);
        } catch (IllegalArgumentException e) {
            return "[error] Invalid URL: " + rawUrl;
        }
        String scheme = uri.getScheme() == null ? "" : uri.getScheme().toLowerCase();
        if (!scheme.equals("http") && !scheme.equals("https")) {
            return "[error] Only http:// and https:// URLs are supported.";
        }

        HttpRequest req = HttpRequest.newBuilder()
                .uri(uri)
                .timeout(TIMEOUT)
                .header("User-Agent", USER_AGENT)
                .header("Accept", "text/html,application/xhtml+xml,text/plain,application/json;q=0.9,*/*;q=0.5")
                .GET()
                .build();

        try {
            HttpResponse<String> resp = httpClient.send(req, HttpResponse.BodyHandlers.ofString(StandardCharsets.UTF_8));
            if (resp.statusCode() < 200 || resp.statusCode() >= 300) {
                return "[error] HTTP " + resp.statusCode() + " from " + rawUrl;
            }
            String contentType = resp.headers().firstValue("content-type").orElse("").toLowerCase();
            String body = resp.body() == null ? "" : resp.body();
            String cleaned = contentType.contains("json") || contentType.contains("plain")
                    ? body.strip()
                    : htmlToCleanText(body);
            if (cleaned.isEmpty()) {
                return "(fetched " + rawUrl + " — no readable text content found; page may require JavaScript)";
            }
            if (cleaned.length() > maxChars) {
                cleaned = cleaned.substring(0, maxChars).stripTrailing()
                        + "\n... (truncated to " + maxChars + " chars)";
            }
            return "--- URL: " + rawUrl + " ---\n" + cleaned;
        } catch (InterruptedException e) {
            Thread.currentThread().interrupt();
            return "[interrupted] URL fetch cancelled.";
        }
    }

    public static String htmlToCleanText(String html) {
        if (html == null || html.isBlank()) {
            return "";
        }
        String s = html;
        // Strip non-content blocks first
        s = s.replaceAll("(?is)<!--.*?-->", " ");
        s = s.replaceAll("(?is)<(?:script|style|noscript|svg|nav|footer|iframe)[^>]*>.*?</(?:script|style|noscript|svg|nav|footer|iframe)>", " ");
        // Turn block boundaries into line breaks
        s = s.replaceAll("(?i)<br\\s*/?>", "\n");
        s = s.replaceAll("(?i)</(?:p|div|li|tr|h[1-6]|section|article|blockquote)>", "\n");
        // Strip remaining tags
        s = s.replaceAll("(?s)<[^>]+>", " ");
        // Decode common HTML entities
        s = s.replace("&nbsp;", " ")
                .replace("&amp;", "&")
                .replace("&lt;", "<")
                .replace("&gt;", ">")
                .replace("&quot;", "\"")
                .replace("&#39;", "'")
                .replace("&ndash;", "-")
                .replace("&mdash;", "--");
        // Normalize whitespace while preserving paragraph breaks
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
}
