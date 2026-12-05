package com.ecco.tools;

import com.ecco.model.ToolDefinition;
import com.google.gson.JsonArray;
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
import java.time.LocalDate;
import java.time.YearMonth;
import java.util.Locale;
import java.util.Map;
import java.util.Objects;

/**
 * Zero-API-key live weather forecast &amp; historical monthly climate tool
 * ({@code weather_climate}) powered by open-source <a href="https://open-meteo.com">Open-Meteo</a>.
 *
 * <p>Supports:
 * <ul>
 *   <li>Current conditions + 5-day forecast (high/low °F, rain, snowfall, wind).</li>
 *   <li>Optional {@code month} ({@code 1..12} or month name like {@code "January"}):
 *       queries Open-Meteo's ERA5 reanalysis archive to compute historical monthly
 *       average high/low °F, coldest night, freezing days, precipitation, and snowfall.</li>
 * </ul>
 */
public final class WeatherClimateTool implements Tool {

    public static final String NAME = "weather_climate";
    private static final String USER_AGENT = "Ecco-CLI/0.1 (local open-source CLI chatbot)";
    private static final Duration TIMEOUT = Duration.ofSeconds(10);

    private final HttpClient httpClient;
    private final String geocodingBase;
    private final String forecastBase;
    private final String archiveBase;

    public WeatherClimateTool() {
        this(
                HttpClient.newBuilder().connectTimeout(Duration.ofSeconds(5)).build(),
                "https://geocoding-api.open-meteo.com/v1/search",
                "https://api.open-meteo.com/v1/forecast",
                "https://archive-api.open-meteo.com/v1/archive");
    }

    public WeatherClimateTool(
            HttpClient httpClient,
            String geocodingBase,
            String forecastBase,
            String archiveBase) {
        this.httpClient = Objects.requireNonNull(httpClient, "httpClient must not be null");
        this.geocodingBase = Objects.requireNonNull(geocodingBase, "geocodingBase must not be null");
        this.forecastBase = Objects.requireNonNull(forecastBase, "forecastBase must not be null");
        this.archiveBase = Objects.requireNonNull(archiveBase, "archiveBase must not be null");
    }

    @Override
    public String name() {
        return NAME;
    }

    @Override
    public ToolCategory category() {
        return ToolCategory.WEATHER;
    }

    @Override
    public String description() {
        return "Get live 5-day weather forecast AND/OR historical monthly climate stats (temperatures, "
                + "freezing days, rain, snowfall) for any city or place via Open-Meteo (no API key).";
    }

    @Override
    public String scopeAndLimits() {
        return "Read-only Open-Meteo weather & ERA5 climate archive (requires [y/N] approval, 10s timeout; "
                + "covers 5-day forecast + historical monthly averages—not live highway chain-control alerts).";
    }

    @Override
    public ToolDefinition definition() {
        JsonObject locProp = new JsonObject();
        locProp.addProperty("type", "string");
        locProp.addProperty("description", "City or place name (e.g. 'Flagstaff', 'Albuquerque', 'Reno', 'San Francisco').");

        JsonObject monthProp = new JsonObject();
        monthProp.addProperty("type", "string");
        monthProp.addProperty("description",
                "Optional month number (1-12) or name (e.g. 'January') to include historical monthly climate/snowfall stats.");

        JsonObject props = new JsonObject();
        props.add("location", locProp);
        props.add("month", monthProp);

        JsonArray required = new JsonArray();
        required.add("location");

        JsonObject schema = new JsonObject();
        schema.addProperty("type", "object");
        schema.add("properties", props);
        schema.add("required", required);
        return new ToolDefinition(name(), description(), schema);
    }

    @Override
    public String describeAction(Map<String, String> arguments) {
        String loc = arguments.getOrDefault("location", "").trim();
        String month = arguments.getOrDefault("month", "").trim();
        return month.isEmpty()
                ? "Query Open-Meteo 5-day weather forecast for `" + loc + "`"
                : "Query Open-Meteo weather + `" + month + "` historical climate for `" + loc + "`";
    }

    @Override
    public String execute(Map<String, String> arguments) throws IOException {
        String rawLocation = arguments.getOrDefault("location", "").trim();
        if (rawLocation.isEmpty()) {
            return "[error] Missing required argument: location";
        }
        Integer targetMonth = parseMonth(arguments.get("month"));

        try {
            GeoPlace place = geocode(rawLocation);
            if (place == null) {
                return "Could not geocode location '" + rawLocation + "' (try city name only, e.g. 'Flagstaff').";
            }

            StringBuilder sb = new StringBuilder();
            long elevFeet = Math.round(place.elevationMeters * 3.28084);
            sb.append(String.format(Locale.US, "Location: %s%s (lat %.2f, lon %.2f, elev %d ft)\n",
                    place.name,
                    place.region.isEmpty() ? "" : ", " + place.region,
                    place.lat, place.lon, elevFeet));

            sb.append("\n").append(fetchLiveForecast(place));

            if (targetMonth != null) {
                sb.append("\n\n").append(fetchMonthlyClimate(place, targetMonth));
            }
            return sb.toString().stripTrailing();
        } catch (InterruptedException e) {
            Thread.currentThread().interrupt();
            return "[interrupted] Weather lookup cancelled.";
        }
    }

    private record GeoPlace(String name, String region, double lat, double lon, double elevationMeters) {
    }

    private GeoPlace geocode(String rawLocation) throws IOException, InterruptedException {
        // Open-Meteo geocoding works best on the city portion before any state comma (e.g. "Flagstaff, AZ" -> "Flagstaff").
        String searchName = rawLocation.contains(",")
                ? rawLocation.substring(0, rawLocation.indexOf(',')).trim()
                : rawLocation;
        String encoded = URLEncoder.encode(searchName, StandardCharsets.UTF_8);
        String body = getJson(geocodingBase + "?name=" + encoded + "&count=1&language=en&format=json");
        JsonObject root = JsonParser.parseString(body).getAsJsonObject();
        if (!root.has("results") || !root.get("results").isJsonArray()) {
            return null;
        }
        JsonArray results = root.getAsJsonArray("results");
        if (results.isEmpty()) {
            return null;
        }
        JsonObject r = results.get(0).getAsJsonObject();
        String name = r.has("name") ? r.get("name").getAsString() : searchName;
        String admin1 = r.has("admin1") && !r.get("admin1").isJsonNull() ? r.get("admin1").getAsString() : "";
        String country = r.has("country_code") && !r.get("country_code").isJsonNull() ? r.get("country_code").getAsString() : "";
        String region = admin1.isEmpty() ? country : (country.isEmpty() ? admin1 : admin1 + ", " + country);
        double lat = r.get("latitude").getAsDouble();
        double lon = r.get("longitude").getAsDouble();
        double elev = r.has("elevation") && !r.get("elevation").isJsonNull() ? r.get("elevation").getAsDouble() : 0.0;
        return new GeoPlace(name, region, lat, lon, elev);
    }

    private String fetchLiveForecast(GeoPlace p) throws IOException, InterruptedException {
        String url = String.format(Locale.US,
                "%s?latitude=%.4f&longitude=%.4f&current=temperature_2m,wind_speed_10m,weather_code"
                        + "&daily=temperature_2m_max,temperature_2m_min,precipitation_sum,snowfall_sum"
                        + "&temperature_unit=fahrenheit&wind_speed_unit=mph&precipitation_unit=inch&forecast_days=5&timezone=auto",
                forecastBase, p.lat, p.lon);
        JsonObject root = JsonParser.parseString(getJson(url)).getAsJsonObject();
        StringBuilder sb = new StringBuilder("Current & 5-Day Forecast:\n");

        if (root.has("current") && root.get("current").isJsonObject()) {
            JsonObject cur = root.getAsJsonObject("current");
            double temp = cur.get("temperature_2m").getAsDouble();
            double wind = cur.get("wind_speed_10m").getAsDouble();
            int code = cur.get("weather_code").getAsInt();
            sb.append(String.format(Locale.US, "- Now: %.1f°F, wind %.1f mph (%s)\n",
                    temp, wind, describeWmoCode(code)));
        }

        if (root.has("daily") && root.get("daily").isJsonObject()) {
            JsonObject d = root.getAsJsonObject("daily");
            JsonArray dates = d.getAsJsonArray("time");
            JsonArray highs = d.getAsJsonArray("temperature_2m_max");
            JsonArray lows = d.getAsJsonArray("temperature_2m_min");
            JsonArray precip = d.getAsJsonArray("precipitation_sum");
            JsonArray snow = d.getAsJsonArray("snowfall_sum");
            for (int i = 0; i < dates.size(); i++) {
                sb.append(String.format(Locale.US, "- %s: High %.0f°F / Low %.0f°F, precip %.2f in, snow %.2f in\n",
                        dates.get(i).getAsString(),
                        highs.get(i).getAsDouble(),
                        lows.get(i).getAsDouble(),
                        precip.get(i).getAsDouble(),
                        snow.get(i).getAsDouble()));
            }
        }
        return sb.toString().stripTrailing();
    }

    private String fetchMonthlyClimate(GeoPlace p, int month) throws IOException, InterruptedException {
        int archiveYear = Math.max(2024, LocalDate.now().getYear() - 1);
        YearMonth ym = YearMonth.of(archiveYear, month);
        String start = ym.atDay(1).toString();
        String end = ym.atEndOfMonth().toString();

        String url = String.format(Locale.US,
                "%s?latitude=%.4f&longitude=%.4f&start_date=%s&end_date=%s"
                        + "&daily=temperature_2m_max,temperature_2m_min,precipitation_sum,snowfall_sum"
                        + "&temperature_unit=fahrenheit&precipitation_unit=inch&timezone=auto",
                archiveBase, p.lat, p.lon, start, end);

        JsonObject root = JsonParser.parseString(getJson(url)).getAsJsonObject();
        if (!root.has("daily") || !root.get("daily").isJsonObject()) {
            return "Historical climate data unavailable for month " + month + ".";
        }
        JsonObject d = root.getAsJsonObject("daily");
        JsonArray highs = d.getAsJsonArray("temperature_2m_max");
        JsonArray lows = d.getAsJsonArray("temperature_2m_min");
        JsonArray precip = d.getAsJsonArray("precipitation_sum");
        JsonArray snow = d.getAsJsonArray("snowfall_sum");

        int days = highs.size();
        if (days == 0) {
            return "Historical climate data unavailable.";
        }
        double sumHigh = 0;
        double sumLow = 0;
        double minLow = Double.POSITIVE_INFINITY;
        int freezingDays = 0;
        double totalPrecip = 0;
        double totalSnow = 0;

        for (int i = 0; i < days; i++) {
            double hi = highs.get(i).isJsonNull() ? 0 : highs.get(i).getAsDouble();
            double lo = lows.get(i).isJsonNull() ? 0 : lows.get(i).getAsDouble();
            double pr = precip.get(i).isJsonNull() ? 0 : precip.get(i).getAsDouble();
            double sn = snow.get(i).isJsonNull() ? 0 : snow.get(i).getAsDouble();
            sumHigh += hi;
            sumLow += lo;
            if (lo < minLow) {
                minLow = lo;
            }
            if (lo <= 32.0) {
                freezingDays++;
            }
            totalPrecip += pr;
            totalSnow += sn;
        }

        return String.format(Locale.US,
                "Historical Climate (%s %d — %d days, Open-Meteo ERA5):\n"
                        + "- Avg daily high: %.1f°F | Avg daily low: %.1f°F (coldest night: %.1f°F)\n"
                        + "- Freezing nights (<=32°F): %d of %d days\n"
                        + "- Monthly precipitation: %.2f in | Monthly snowfall: %.2f in",
                ym.getMonth().name(), archiveYear, days,
                sumHigh / days, sumLow / days, minLow,
                freezingDays, days, totalPrecip, totalSnow);
    }

    static Integer parseMonth(String raw) {
        if (raw == null || raw.isBlank()) {
            return null;
        }
        String s = raw.trim().toLowerCase();
        try {
            int n = Integer.parseInt(s);
            return (n >= 1 && n <= 12) ? n : null;
        } catch (NumberFormatException ignored) {
            // Try month name prefix
        }
        String[] months = {"jan", "feb", "mar", "apr", "may", "jun", "jul", "aug", "sep", "oct", "nov", "dec"};
        for (int i = 0; i < months.length; i++) {
            if (s.startsWith(months[i])) {
                return i + 1;
            }
        }
        return null;
    }

    static String wmoDescription(int code) {
        return describeWmoCode(code);
    }

    private static String describeWmoCode(int code) {
        return switch (code) {
            case 0 -> "clear sky";
            case 1, 2, 3 -> "partly cloudy/overcast";
            case 45, 48 -> "foggy";
            case 51, 53, 55, 61, 63, 65 -> "rain";
            case 71, 73, 75, 77, 85, 86 -> "snow";
            case 95, 96, 99 -> "thunderstorm";
            default -> "code " + code;
        };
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
            throw new IOException("HTTP " + resp.statusCode() + " from Open-Meteo");
        }
        return resp.body();
    }
}
