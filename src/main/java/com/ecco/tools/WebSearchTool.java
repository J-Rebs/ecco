package com.ecco.tools;

import com.ecco.model.ToolDefinition;
import com.google.gson.JsonArray;
import com.google.gson.JsonElement;
import com.google.gson.JsonObject;
import com.google.gson.JsonParser;

import java.io.IOException;
import java.net.URI;
import java.net.URLEncoder;
import java.net.http.HttpClient;
import java.net.http.HttpRequest;
import java.net.http.HttpResponse;
import java.nio.charset.StandardCharsets;
import java.time.Duration;
import java.util.Map;
import java.util.Objects;

/**
 * Zero-API-key open-source search tool ({@code web_search}).
 *
 * <p>Uses official public JSON APIs (no fragile HTML scraping or CAPTCHA gates):
 * <ul>
 *   <li>If {@code $ECCO_SEARXNG_URL} is set, queries that SearXNG JSON instance.</li>
 *   <li>Otherwise queries <b>Wikipedia's official MediaWiki Search + REST Summary API</b>
 *       (great for geography, highways/routes, cities, science, law, history, and concepts),
 *       plus <b>Hacker News Algolia API</b> when {@code source="tech"}.</li>
 * </ul>
 */
public final class WebSearchTool implements Tool {

    public static final String NAME = "web_search";
    private static final String USER_AGENT = "Ecco-CLI/0.1 (local open-source CLI chatbot)";
    private static final Duration TIMEOUT = Duration.ofSeconds(10);

    private final HttpClient httpClient;
    private final String wikiApiBase;
    private final String wikiRestBase;
    private final String hnApiBase;
    private final String searxngBase;

    public WebSearchTool() {
        this(
                HttpClient.newBuilder().followRedirects(HttpClient.Redirect.NORMAL)
                        .connectTimeout(Duration.ofSeconds(5)).build(),
                "https://en.wikipedia.org/w/api.php",
                "https://en.wikipedia.org/api/rest_v1/page/summary/",
                "https://hn.algolia.com/api/v1/search",
                System.getenv("ECCO_SEARXNG_URL"));
    }

    public WebSearchTool(
            HttpClient httpClient,
            String wikiApiBase,
            String wikiRestBase,
            String hnApiBase,
            String searxngBase) {
        this.httpClient = Objects.requireNonNull(httpClient, "httpClient must not be null");
        this.wikiApiBase = Objects.requireNonNull(wikiApiBase, "wikiApiBase must not be null");
        this.wikiRestBase = Objects.requireNonNull(wikiRestBase, "wikiRestBase must not be null");
        this.hnApiBase = Objects.requireNonNull(hnApiBase, "hnApiBase must not be null");
        this.searxngBase = (searxngBase == null || searxngBase.isBlank()) ? null : searxngBase.trim();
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
        return "Search open knowledge & web APIs (Wikipedia articles/geography/routes + Hacker News tech, "
                + "or local SearXNG if $ECCO_SEARXNG_URL is configured). Use instead of raw curl for factual lookups.";
    }

    @Override
    public String scopeAndLimits() {
        String backend = searxngBase != null
                ? "SearXNG (" + searxngBase + ") + Wikipedia"
                : "Wikipedia official API + Hacker News Algolia (zero API key; encyclopedic & tech knowledge, "
                + "not live commercial business listings or flight prices)";
        return "Read-only search via " + backend + " (requires [y/N] approval, 10s timeout, top 4 results).";
    }

    @Override
    public ToolDefinition definition() {
        JsonObject queryProp = new JsonObject();
        queryProp.addProperty("type", "string");
        queryProp.addProperty("description", "Concise keyword search query (e.g. 'Interstate 40 Albuquerque California').");

        JsonObject sourceProp = new JsonObject();
        sourceProp.addProperty("type", "string");
        sourceProp.addProperty("description", "Optional source hint: 'general' (default Wikipedia/SearXNG) or 'tech' (adds Hacker News).");

        JsonObject props = new JsonObject();
        props.add("query", queryProp);
        props.add("source", sourceProp);

        JsonArray required = new JsonArray();
        required.add("query");

        JsonObject schema = new JsonObject();
        schema.addProperty("type", "object");
        schema.add("properties", props);
        schema.add("required", required);
        return new ToolDefinition(name(), description(), schema);
    }

    @Override
    public String describeAction(Map<String, String> arguments) {
        String q = arguments.getOrDefault("query", "").trim();
        String src = arguments.getOrDefault("source", "general").trim();
        return "Web/knowledge search (`" + (src.isEmpty() ? "general" : src) + "`): \"" + q + "\"";
    }

    @Override
    public String execute(Map<String, String> arguments) throws IOException {
        String query = arguments.getOrDefault("query", "").trim();
        if (query.isEmpty()) {
            return "[error] Missing required argument: query";
        }
        String source = arguments.getOrDefault("source", "general").trim().toLowerCase();

        try {
            if (searxngBase != null) {
                return querySearxng(query);
            }
            StringBuilder out = new StringBuilder();
            out.append(queryWikipedia(query));
            if ("tech".equals(source)) {
                String hn = queryHackerNews(query);
                if (!hn.isEmpty()) {
                    out.append("\n\n").append(hn);
                }
            }
            return out.toString().stripTrailing();
        } catch (InterruptedException e) {
            Thread.currentThread().interrupt();
            return "[interrupted] Search cancelled.";
        }
    }

    private String queryWikipedia(String query) throws IOException, InterruptedException {
        String encoded = URLEncoder.encode(query, StandardCharsets.UTF_8);
        String url = wikiApiBase + "?action=query&list=search&srsearch=" + encoded + "&srlimit=4&format=json";
        String body = getJson(url);

        JsonObject root = JsonParser.parseString(body).getAsJsonObject();
        JsonArray results = root.has("query") && root.getAsJsonObject("query").has("search")
                ? root.getAsJsonObject("query").getAsJsonArray("search")
                : new JsonArray();

        if (results.isEmpty()) {
            return "No Wikipedia results found for '" + query + "'.";
        }

        StringBuilder sb = new StringBuilder("Search results for \"" + query + "\" (Wikipedia):\n");
        String topTitle = null;
        int rank = 1;
        for (JsonElement el : results) {
            JsonObject item = el.getAsJsonObject();
            String title = item.get("title").getAsString();
            if (topTitle == null) {
                topTitle = title;
            }
            String rawSnippet = item.has("snippet") ? item.get("snippet").getAsString() : "";
            String cleanSnippet = FetchUrlTool.htmlToCleanText(rawSnippet).replace("\n", " ");
            String pageUrl = "https://en.wikipedia.org/wiki/" + title.replace(' ', '_');
            sb.append(rank++).append(". ").append(title).append(" (").append(pageUrl).append(")\n")
                    .append("   ").append(cleanSnippet).append("\n");
        }

        // Enrich the #1 hit with its full lead summary paragraph so the model gets concrete facts!
        if (topTitle != null) {
            String summary = fetchLeadSummaryQuietly(topTitle);
            if (!summary.isEmpty()) {
                sb.append("\nLead summary for '").append(topTitle).append("':\n").append(summary);
            }
        }
        return sb.toString();
    }

    private String fetchLeadSummaryQuietly(String title) {
        try {
            String encodedTitle = URLEncoder.encode(title.replace(' ', '_'), StandardCharsets.UTF_8)
                    .replace("+", "%20");
            String body = getJson(wikiRestBase + encodedTitle);
            JsonObject obj = JsonParser.parseString(body).getAsJsonObject();
            if (obj.has("extract") && !obj.get("extract").isJsonNull()) {
                String extract = obj.get("extract").getAsString().strip();
                return extract.length() <= 700 ? extract : extract.substring(0, 700).stripTrailing() + "...";
            }
        } catch (IOException | InterruptedException | RuntimeException ignored) {
            if (ignored instanceof InterruptedException) {
                Thread.currentThread().interrupt();
            }
        }
        return "";
    }

    private String queryHackerNews(String query) throws IOException, InterruptedException {
        String encoded = URLEncoder.encode(query, StandardCharsets.UTF_8);
        String body = getJson(hnApiBase + "?query=" + encoded + "&tags=story&hitsPerPage=3");
        JsonObject root = JsonParser.parseString(body).getAsJsonObject();
        JsonArray hits = root.has("hits") ? root.getAsJsonArray("hits") : new JsonArray();
        if (hits.isEmpty()) {
            return "";
        }
        StringBuilder sb = new StringBuilder("Tech discussions (Hacker News):\n");
        for (JsonElement el : hits) {
            JsonObject h = el.getAsJsonObject();
            String title = h.has("title") && !h.get("title").isJsonNull() ? h.get("title").getAsString() : "";
            String url = h.has("url") && !h.get("url").isJsonNull() ? h.get("url").getAsString() : "";
            int points = h.has("points") && !h.get("points").isJsonNull() ? h.get("points").getAsInt() : 0;
            sb.append("- ").append(title).append(" (").append(points).append(" pts)")
                    .append(url.isEmpty() ? "" : " — " + url).append("\n");
        }
        return sb.toString().stripTrailing();
    }

    private String querySearxng(String query) throws IOException, InterruptedException {
        String base = searxngBase.endsWith("/") ? searxngBase.substring(0, searxngBase.length() - 1) : searxngBase;
        String encoded = URLEncoder.encode(query, StandardCharsets.UTF_8);
        String body = getJson(base + "/search?q=" + encoded + "&format=json");
        JsonObject root = JsonParser.parseString(body).getAsJsonObject();
        JsonArray results = root.has("results") ? root.getAsJsonArray("results") : new JsonArray();
        if (results.isEmpty()) {
            return "No SearXNG results found for '" + query + "'.";
        }
        StringBuilder sb = new StringBuilder("Web search results for \"" + query + "\":\n");
        int count = 0;
        for (JsonElement el : results) {
            if (count >= 4) {
                break;
            }
            JsonObject item = el.getAsJsonObject();
            String title = item.has("title") ? item.get("title").getAsString() : "";
            String url = item.has("url") ? item.get("url").getAsString() : "";
            String content = item.has("content") ? item.get("content").getAsString() : "";
            sb.append(++count).append(". ").append(title).append(" (").append(url).append(")\n")
                    .append("   ").append(content).append("\n");
        }
        return sb.toString().stripTrailing();
    }

    private String getJson(String url) throws IOException, InterruptedException {
        HttpRequest req = HttpRequest.newBuilder()
                .uri(URI.create(url))
                .timeout(TIMEOUT)
                .header("User-Agent", USER_AGENT)
                .header("Accept", "application/json")
                .GET()
                .build();
        HttpResponse<String> resp = httpClient.send(req, HttpResponse.BodyHandlers.ofString(StandardCharsets.UTF_8));
        if (resp.statusCode() < 200 || resp.statusCode() >= 300) {
            throw new IOException("HTTP " + resp.statusCode() + " from search endpoint");
        }
        return resp.body();
    }
}
