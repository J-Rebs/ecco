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
import java.util.Locale;
import java.util.Map;
import java.util.Objects;

/**
 * Open-source search tool ({@code web_search}) designed to work <b>out-of-the-box
 * with zero API keys</b> while automatically upgrading when self-hosted or API
 * search backends are configured:
 * <ul>
 *   <li>If {@code $ECCO_SEARXNG_URL} is set: queries that SearXNG JSON meta-search instance.</li>
 *   <li>If {@code $ECCO_BRAVE_API_KEY} is set: queries Brave Search's general web JSON API.</li>
 *   <li>Zero-key default backends (no CAPTCHAs, no brittle HTML scraping):
 *     <ul>
 *       <li>{@code source="general"}: <b>Wikipedia MediaWiki Search + REST Summary</b>
 *           plus <b>Google News RSS</b> when live/current/news facts help.</li>
 *       <li>{@code source="news"}: <b>Google News RSS XML</b> (live headlines, publishers,
 *           advisories, road/weather news, current events).</li>
 *       <li>{@code source="tech"}: <b>Hacker News Algolia API</b> (software/AI/engineering links).</li>
 *     </ul>
 *   </li>
 * </ul>
 */
public final class WebSearchTool implements Tool {

    public static final String NAME = "web_search";
    private static final String USER_AGENT = "Ecco-CLI/0.1 (local open-source CLI chatbot)";
    private static final Duration TIMEOUT = Duration.ofSeconds(10);

    private final HttpClient httpClient;
    private final String wikiApiBase;
    private final String wikiRestBase;
    private final String newsRssBase;
    private final String hnApiBase;
    private final String searxngBase;
    private final String braveApiKey;

    public WebSearchTool() {
        this(
                HttpClient.newBuilder().followRedirects(HttpClient.Redirect.NORMAL)
                        .connectTimeout(Duration.ofSeconds(5)).build(),
                "https://en.wikipedia.org/w/api.php",
                "https://en.wikipedia.org/api/rest_v1/page/summary/",
                "https://news.google.com/rss/search",
                "https://hn.algolia.com/api/v1/search",
                System.getenv("ECCO_SEARXNG_URL"),
                System.getenv("ECCO_BRAVE_API_KEY"));
    }

    public WebSearchTool(
            HttpClient httpClient,
            String wikiApiBase,
            String wikiRestBase,
            String hnApiBase,
            String searxngBase) {
        this(httpClient, wikiApiBase, wikiRestBase, "https://news.google.com/rss/search", hnApiBase, searxngBase, null);
    }

    public WebSearchTool(
            HttpClient httpClient,
            String wikiApiBase,
            String wikiRestBase,
            String newsRssBase,
            String hnApiBase,
            String searxngBase,
            String braveApiKey) {
        this.httpClient = Objects.requireNonNull(httpClient, "httpClient must not be null");
        this.wikiApiBase = Objects.requireNonNull(wikiApiBase, "wikiApiBase must not be null");
        this.wikiRestBase = Objects.requireNonNull(wikiRestBase, "wikiRestBase must not be null");
        this.newsRssBase = Objects.requireNonNull(newsRssBase, "newsRssBase must not be null");
        this.hnApiBase = Objects.requireNonNull(hnApiBase, "hnApiBase must not be null");
        this.searxngBase = (searxngBase == null || searxngBase.isBlank()) ? null : searxngBase.trim();
        this.braveApiKey = (braveApiKey == null || braveApiKey.isBlank()) ? null : braveApiKey.trim();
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
        return "Search factual knowledge, live news/advisories, or tech links (`source`: 'general', 'news', or 'tech'). "
                + "Uses SearXNG/Brave if configured, or zero-key Wikipedia + Live News RSS + Hacker News.";
    }

    @Override
    public String scopeAndLimits() {
        String backend;
        if (searxngBase != null) {
            backend = "SearXNG (" + searxngBase + ") + Wikipedia/News RSS";
        } else if (braveApiKey != null) {
            backend = "Brave Web Search API + Wikipedia/News RSS";
        } else {
            backend = "Wikipedia API + Google News RSS (`source=news`) + HN Algolia (`source=tech`) — "
                    + "zero API key; covers reference facts & live news headlines, not Yelp/commercial business directories";
        }
        return "Read-only search via " + backend + " (requires [y/N] approval, 10s timeout, top results capped).";
    }

    @Override
    public ToolDefinition definition() {
        JsonObject queryProp = new JsonObject();
        queryProp.addProperty("type", "string");
        queryProp.addProperty("description",
                "Concise keyword search query (e.g. 'Interstate 40 winter road conditions Arizona' or 'Donner Pass snow').");

        JsonObject sourceProp = new JsonObject();
        sourceProp.addProperty("type", "string");
        sourceProp.addProperty("description",
                "Optional search domain: 'general' (default: Wikipedia + live news fallback), "
                        + "'news' (live Google News RSS headlines & advisories), or 'tech' (Hacker News dev/AI links).");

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
        return "Web search (" + (src.isEmpty() ? "general" : src) + "): \"" + q + "\"";
    }

    @Override
    public String execute(Map<String, String> arguments) throws IOException {
        String query = arguments.getOrDefault("query", "").trim();
        String source = arguments.getOrDefault("source", "general").trim().toLowerCase(Locale.ROOT);
        if (query.isEmpty()) {
            return "[error] Missing required argument: query";
        }

        try {
            if ("news".equals(source)) {
                String news = searchNewsRss(query, 5);
                return news.isEmpty() ? "No live news RSS results found for: " + query : news;
            }
            if ("tech".equals(source)) {
                return searchHackerNews(query);
            }
            if (searxngBase != null) {
                String sx = searchSearxng(query);
                if (!sx.isEmpty()) {
                    return sx;
                }
            }
            if (braveApiKey != null) {
                String brave = searchBrave(query);
                if (!brave.isEmpty()) {
                    return brave;
                }
            }

            String wiki = searchWikipedia(query);
            boolean wantsCurrentNews = looksLikeLiveOrNewsQuery(query);
            if (wiki.isEmpty() || wantsCurrentNews) {
                String news = searchNewsRss(query, wiki.isEmpty() ? 5 : 3);
                if (!wiki.isEmpty() && !news.isEmpty()) {
                    return wiki + "\n\n" + news;
                }
                if (!news.isEmpty()) {
                    return news;
                }
            }
            return wiki.isEmpty()
                    ? "No search results found for: " + query
                    : wiki;
        } catch (InterruptedException e) {
            Thread.currentThread().interrupt();
            return "[interrupted] Search cancelled.";
        }
    }

    private static boolean looksLikeLiveOrNewsQuery(String query) {
        String q = query.toLowerCase(Locale.ROOT);
        return q.contains("news") || q.contains("latest") || q.contains("current")
                || q.contains("today") || q.contains("advisory") || q.contains("closure")
                || q.contains("closures") || q.contains("conditions") || q.contains("2025") || q.contains("2026");
    }

    private String searchSearxng(String query) throws IOException, InterruptedException {
        String base = searxngBase.endsWith("/") ? searxngBase.substring(0, searxngBase.length() - 1) : searxngBase;
        String url = base + "/search?q=" + encode(query) + "&format=json";
        String body = httpGet(url, null);
        if (body == null) {
            return "";
        }
        JsonObject root = JsonParser.parseString(body).getAsJsonObject();
        if (!root.has("results") || !root.get("results").isJsonArray()) {
            return "";
        }
        JsonArray results = root.getAsJsonArray("results");
        StringBuilder sb = new StringBuilder("--- SearXNG Web Results for \"" + query + "\" ---\n");
        int count = 0;
        for (JsonElement el : results) {
            if (count >= 5 || !el.isJsonObject()) {
                break;
            }
            JsonObject r = el.getAsJsonObject();
            String title = getStr(r, "title");
            String link = getStr(r, "url");
            String content = stripHtmlTags(getStr(r, "content"));
            sb.append(count + 1).append(". ").append(title).append("\n")
                    .append("   URL: ").append(link).append("\n");
            if (!content.isEmpty()) {
                sb.append("   ").append(clip(content, 240)).append("\n");
            }
            count++;
        }
        return count == 0 ? "" : sb.toString().stripTrailing();
    }

    private String searchBrave(String query) throws IOException, InterruptedException {
        String url = "https://api.search.brave.com/res/v1/web/search?q=" + encode(query) + "&count=5";
        String body = httpGet(url, Map.of("X-Subscription-Token", braveApiKey));
        if (body == null) {
            return "";
        }
        JsonObject root = JsonParser.parseString(body).getAsJsonObject();
        if (!root.has("web") || !root.get("web").isJsonObject()) {
            return "";
        }
        JsonObject web = root.getAsJsonObject("web");
        if (!web.has("results") || !web.get("results").isJsonArray()) {
            return "";
        }
        StringBuilder sb = new StringBuilder("--- Brave Web Results for \"" + query + "\" ---\n");
        int count = 0;
        for (JsonElement el : web.getAsJsonArray("results")) {
            if (count >= 5 || !el.isJsonObject()) {
                break;
            }
            JsonObject r = el.getAsJsonObject();
            sb.append(count + 1).append(". ").append(getStr(r, "title")).append("\n")
                    .append("   URL: ").append(getStr(r, "url")).append("\n");
            String desc = stripHtmlTags(getStr(r, "description"));
            if (!desc.isEmpty()) {
                sb.append("   ").append(clip(desc, 240)).append("\n");
            }
            count++;
        }
        return count == 0 ? "" : sb.toString().stripTrailing();
    }

    private String searchNewsRss(String query, int maxItems) throws IOException, InterruptedException {
        String sep = newsRssBase.contains("?") ? "&" : "?";
        String url = newsRssBase + sep + "q=" + encode(query) + "&hl=en-US&gl=US&ceid=US:en";
        String xml = httpGet(url, null);
        if (xml == null || xml.isBlank()) {
            return "";
        }
        String parsed = FetchUrlTool.parseRssOrAtomFeed(xml, "", maxItems);
        if (parsed.isEmpty()) {
            return "";
        }
        return "--- Live News RSS Headlines for \"" + query + "\" ---\n" + parsed;
    }

    private String searchWikipedia(String query) throws IOException, InterruptedException {
        String searchUrl = wikiApiBase
                + "?action=query&list=search&srsearch=" + encode(query)
                + "&srlimit=4&utf8=1&format=json";
        String body = httpGet(searchUrl, null);
        if (body == null) {
            return "";
        }
        JsonObject root = JsonParser.parseString(body).getAsJsonObject();
        if (!root.has("query") || !root.get("query").isJsonObject()) {
            return "";
        }
        JsonObject queryObj = root.getAsJsonObject("query");
        if (!queryObj.has("search") || !queryObj.get("search").isJsonArray()) {
            return "";
        }
        JsonArray hits = queryObj.getAsJsonArray("search");
        if (hits.isEmpty()) {
            return "";
        }

        StringBuilder sb = new StringBuilder("--- Wikipedia Reference Results for \"" + query + "\" ---\n");
        String topTitle = null;
        int idx = 0;
        for (JsonElement el : hits) {
            if (!el.isJsonObject()) {
                continue;
            }
            JsonObject hit = el.getAsJsonObject();
            String title = getStr(hit, "title");
            if (idx == 0) {
                topTitle = title;
            }
            String snippet = stripHtmlTags(getStr(hit, "snippet"));
            String wikiUrl = "https://en.wikipedia.org/wiki/" + title.replace(' ', '_');
            sb.append(idx + 1).append(". ").append(title).append(" (").append(wikiUrl).append(")\n");
            if (!snippet.isEmpty()) {
                sb.append("   ").append(clip(snippet, 240)).append("\n");
            }
            idx++;
        }

        if (topTitle != null && !topTitle.isBlank()) {
            String summaryUrl = (wikiRestBase.endsWith("/") ? wikiRestBase : wikiRestBase + "/")
                    + encode(topTitle.replace(' ', '_')).replace("+", "%20");
            String sumBody = httpGet(summaryUrl, null);
            if (sumBody != null) {
                try {
                    JsonObject sumObj = JsonParser.parseString(sumBody).getAsJsonObject();
                    String extract = getStr(sumObj, "extract");
                    if (!extract.isEmpty()) {
                        sb.append("\nLead summary for '").append(topTitle).append("':\n")
                                .append(clip(extract, 700));
                    }
                } catch (RuntimeException ignored) {
                    // Non-fatal summary parse skip.
                }
            }
        }
        return sb.toString().stripTrailing();
    }

    private String searchHackerNews(String query) throws IOException, InterruptedException {
        String url = hnApiBase + "?query=" + encode(query) + "&hitsPerPage=4";
        String body = httpGet(url, null);
        if (body == null) {
            return "No Hacker News results found for: " + query;
        }
        JsonObject root = JsonParser.parseString(body).getAsJsonObject();
        if (!root.has("hits") || !root.get("hits").isJsonArray() || root.getAsJsonArray("hits").isEmpty()) {
            return "No Hacker News results found for: " + query;
        }
        StringBuilder sb = new StringBuilder("--- Tech / HN Search Results for \"" + query + "\" ---\n");
        int idx = 0;
        for (JsonElement el : root.getAsJsonArray("hits")) {
            if (idx >= 4 || !el.isJsonObject()) {
                break;
            }
            JsonObject h = el.getAsJsonObject();
            String title = getStr(h, "title");
            if (title.isEmpty()) {
                title = getStr(h, "story_title");
            }
            String link = getStr(h, "url");
            int points = h.has("points") && !h.get("points").isJsonNull() ? h.get("points").getAsInt() : 0;
            sb.append(idx + 1).append(". ").append(title).append(" (").append(points).append(" pts)\n");
            if (!link.isEmpty()) {
                sb.append("   URL: ").append(link).append("\n");
            }
            idx++;
        }
        return sb.toString().stripTrailing();
    }

    private String httpGet(String url, Map<String, String> extraHeaders) throws IOException, InterruptedException {
        HttpRequest.Builder builder = HttpRequest.newBuilder()
                .uri(URI.create(url))
                .timeout(TIMEOUT)
                .header("User-Agent", USER_AGENT)
                .header("Accept", "application/json,application/rss+xml,application/xml,text/xml;q=0.9,*/*;q=0.5")
                .GET();
        if (extraHeaders != null) {
            for (Map.Entry<String, String> entry : extraHeaders.entrySet()) {
                builder.header(entry.getKey(), entry.getValue());
            }
        }
        HttpResponse<String> resp = httpClient.send(builder.build(), HttpResponse.BodyHandlers.ofString(StandardCharsets.UTF_8));
        if (resp.statusCode() < 200 || resp.statusCode() >= 300) {
            return null;
        }
        return resp.body();
    }

    private static String encode(String s) {
        return URLEncoder.encode(s, StandardCharsets.UTF_8);
    }

    private static String getStr(JsonObject obj, String key) {
        return obj.has(key) && !obj.get(key).isJsonNull() && obj.get(key).isJsonPrimitive()
                ? obj.get(key).getAsString().trim()
                : "";
    }

    private static String stripHtmlTags(String s) {
        return s.replaceAll("(?s)<[^>]+>", "")
                .replace("&quot;", "\"")
                .replace("&amp;", "&")
                .replace("&#039;", "'")
                .replace("&lt;", "<")
                .replace("&gt;", ">")
                .replaceAll("\\s+", " ")
                .trim();
    }

    private static String clip(String s, int max) {
        return s.length() <= max ? s : s.substring(0, max).stripTrailing() + "...";
    }
}
