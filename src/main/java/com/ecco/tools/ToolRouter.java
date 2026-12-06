package com.ecco.tools;

import java.util.EnumSet;
import java.util.HashSet;
import java.util.List;
import java.util.Set;
import java.util.regex.Pattern;

/**
 * Fast, deterministic ({@code <1 ms}) intent router that selects which
 * {@link ToolCategory} schemas to send to the local model on a given turn.
 *
 * <p>Why this matters on a 3B local model:
 * <ul>
 *   <li><b>Prevents off-topic tool misfires:</b> Non-code questions (e.g., planning a
 *       road trip) never receive {@link ToolCategory#WORKSPACE} schemas, so the model
 *       cannot accidentally index the local repository.</li>
 *   <li><b>Saves prompt tokens &amp; latency:</b> Casual chat turns send {@code 0}
 *       tool JSON schemas, avoiding ~500+ tokens of prompt-eval overhead.</li>
 * </ul>
 */
public final class ToolRouter {

    public enum Mode {
        SMART, ALL, OFF
    }

    public record RouteDecision(
            Set<ToolCategory> categories,
            Set<String> matchedPluginNames,
            boolean includeThinkRelay) {

        public RouteDecision(Set<ToolCategory> categories, boolean includeThinkRelay) {
            this(categories, Set.of(), includeThinkRelay);
        }

        public boolean isEmpty() {
            return categories.isEmpty() && matchedPluginNames.isEmpty() && !includeThinkRelay;
        }
    }

    private static final Pattern FILE_PATH_HINT = Pattern.compile(
            "(?i)(?:^|\\s)(?:\\./|~/|/users/|src/|docs/|plugins/|piazza/|pom\\.xml|readme\\.md"
                    + "|[a-z0-9_-]+\\.(?:java|py|js|ts|go|rs|md|json|yaml|yml|xml|txt|sh))(?:\\s|$|[?:,.)])");

    private static final Pattern URL_HINT = Pattern.compile("(?i)https?://\\S+|\\bwww\\.\\S+");

    private static final Set<String> WORKSPACE_WORDS = Set.of(
            "file", "files", "folder", "folders", "directory", "directories", "dir",
            "repo", "repository", "project", "codebase", "code", "class", "classes",
            "interface", "record", "method", "methods", "package", "packages", "index",
            "pom", "source", "sources", "inspect", "grep", "find", "symbol");

    private static final Set<String> NAVIGATION_WORDS = Set.of(
            "route", "routes", "routing", "highway", "highways", "interstate", "freeway",
            "mileage", "miles", "drive", "driving", "road", "roadtrip", "trip", "travel",
            "moving", "directions", "detour", "pass", "passes", "waypoint", "waypoints",
            "commute", "navigate", "navigation");

    private static final Set<String> WEATHER_WORDS = Set.of(
            "weather", "forecast", "forecasts", "climate", "temperature", "temperatures",
            "temp", "temps", "snow", "snowfall", "snowy", "blizzard", "ice", "icy",
            "rain", "rainfall", "precipitation", "storm", "storms", "wind", "windy",
            "freeze", "freezing", "humidity", "winter", "summer", "spring", "autumn",
            "january", "february", "march", "april", "june", "july", "august",
            "september", "october", "november", "december", "jan", "feb", "nov", "dec");

    private static final Set<String> WEB_WORDS = Set.of(
            "search", "searches", "web", "online", "internet", "wikipedia", "wiki",
            "article", "url", "link", "links", "fetch", "curl", "curls", "rss", "feed",
            "lookup", "news", "headline", "headlines", "latest", "current", "city",
            "distance", "population");

    private static final Set<String> SYSTEM_WORDS = Set.of(
            "command", "commands", "terminal", "shell", "bash", "zsh", "execute",
            "git", "commit", "commits", "branch", "status", "mvn", "maven", "gradle",
            "npm", "brew", "process", "port", "disk", "script");

    private static final Set<String> DEEP_THINK_WORDS = Set.of(
            "prove", "proof", "algorithm", "algorithms", "leetcode", "complexity",
            "deadlock", "concurrency", "theorem", "derive", "derivation", "optimize",
            "optimization", "tradeoff", "tradeoffs", "architecture", "design");

    public RouteDecision route(
            Mode mode,
            String userInput,
            boolean hasAttachedFiles,
            boolean canUseThinkRelay,
            List<ToolRegistry.RegisteredTool> registeredEntries) {
        if (mode == Mode.OFF) {
            return new RouteDecision(Set.of(), Set.of(), false);
        }
        if (mode == Mode.ALL) {
            Set<String> allPlugins = new HashSet<>();
            if (registeredEntries != null) {
                for (ToolRegistry.RegisteredTool e : registeredEntries) {
                    if (e.enabled() && e.isPlugin()) {
                        allPlugins.add(e.tool().name());
                    }
                }
            }
            return new RouteDecision(EnumSet.allOf(ToolCategory.class), Set.copyOf(allPlugins), canUseThinkRelay);
        }

        String text = userInput == null ? "" : userInput;
        Set<String> words = tokenizeWords(text);
        EnumSet<ToolCategory> selected = EnumSet.noneOf(ToolCategory.class);

        if (hasAttachedFiles || FILE_PATH_HINT.matcher(text).find() || intersects(words, WORKSPACE_WORDS)) {
            selected.add(ToolCategory.WORKSPACE);
        }
        if (intersects(words, NAVIGATION_WORDS)) {
            selected.add(ToolCategory.NAVIGATION);
        }
        if (intersects(words, WEATHER_WORDS)) {
            selected.add(ToolCategory.WEATHER);
        }
        if (URL_HINT.matcher(text).find() || intersects(words, WEB_WORDS)) {
            selected.add(ToolCategory.WEB);
        }
        if (intersects(words, SYSTEM_WORDS)) {
            selected.add(ToolCategory.SYSTEM);
        }

        Set<String> matchedPlugins = matchPluginNames(words, registeredEntries);
        boolean deepThink = canUseThinkRelay && intersects(words, DEEP_THINK_WORDS);
        return new RouteDecision(Set.copyOf(selected), matchedPlugins, deepThink);
    }

    private static Set<String> matchPluginNames(
            Set<String> queryWords,
            List<ToolRegistry.RegisteredTool> entries) {
        if (entries == null || entries.isEmpty()) {
            return Set.of();
        }
        Set<String> matched = new HashSet<>();
        for (ToolRegistry.RegisteredTool entry : entries) {
            if (!entry.enabled() || !entry.isPlugin()) {
                continue;
            }
            Set<String> kws = entry.tool().triggerKeywords();
            if (!kws.isEmpty() && intersects(queryWords, kws)) {
                matched.add(entry.tool().name());
                continue;
            }
            for (String part : entry.tool().name().toLowerCase().split("_")) {
                if (part.length() >= 3 && queryWords.contains(part)) {
                    matched.add(entry.tool().name());
                    break;
                }
            }
        }
        return Set.copyOf(matched);
    }

    private static Set<String> tokenizeWords(String text) {
        String[] parts = text.toLowerCase().split("[^a-z0-9]+");
        Set<String> set = new HashSet<>(parts.length);
        for (String p : parts) {
            if (!p.isEmpty()) {
                set.add(p);
            }
        }
        return set;
    }

    private static boolean intersects(Set<String> a, Set<String> b) {
        for (String item : a) {
            if (b.contains(item)) {
                return true;
            }
        }
        return false;
    }
}
