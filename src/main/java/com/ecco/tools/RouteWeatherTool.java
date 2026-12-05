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
import java.time.LocalDate;
import java.time.YearMonth;
import java.util.ArrayList;
import java.util.List;
import java.util.Locale;
import java.util.Map;
import java.util.Objects;
import java.util.concurrent.CompletableFuture;

/**
 * Zero-API-key driving route, highway geometry, elevation, &amp; corridor weather/climate
 * tool ({@code route_weather}).
 *
 * <p>Combines two open-source public APIs so small local models never hallucinate
 * cardinal directions, highway junctions, or winter mountain passes:
 * <ul>
 *   <li><b>OpenStreetMap OSRM</b> ({@code router.project-osrm.org}): real driving distance,
 *       hours, true compass bearings, and ordered highway shields ({@code I-40 W}, {@code CA-58 W}, etc.).</li>
 *   <li><b>Open-Meteo Forecast + ERA5 Climate Archive</b>: samples 5 checkpoints along the
 *       actual route polyline for road elevation (ft), live weather, and optional historical
 *       monthly freeze/snowfall risk ({@code month="January"} or {@code 1..12}).</li>
 * </ul>
 */
public final class RouteWeatherTool implements Tool {

    public static final String NAME = "route_weather";
    private static final String USER_AGENT = "Ecco-CLI/0.1 (local open-source CLI chatbot)";
    private static final Duration TIMEOUT = Duration.ofSeconds(14);
    private static final double METERS_PER_MILE = 1609.344;
    private static final double FEET_PER_METER = 3.28084;

    private final HttpClient httpClient;
    private final String geocodingBase;
    private final String osrmBase;
    private final String forecastBase;
    private final String archiveBase;

    public RouteWeatherTool() {
        this(
                HttpClient.newBuilder()
                        .followRedirects(HttpClient.Redirect.NORMAL)
                        .connectTimeout(Duration.ofSeconds(6))
                        .build(),
                "https://geocoding-api.open-meteo.com/v1/search",
                "https://router.project-osrm.org/route/v1/driving",
                "https://api.open-meteo.com/v1/forecast",
                "https://archive-api.open-meteo.com/v1/archive");
    }

    public RouteWeatherTool(
            HttpClient httpClient,
            String geocodingBase,
            String osrmBase,
            String forecastBase,
            String archiveBase) {
        this.httpClient = Objects.requireNonNull(httpClient, "httpClient must not be null");
        this.geocodingBase = Objects.requireNonNull(geocodingBase, "geocodingBase must not be null");
        this.osrmBase = Objects.requireNonNull(osrmBase, "osrmBase must not be null");
        this.forecastBase = Objects.requireNonNull(forecastBase, "forecastBase must not be null");
        this.archiveBase = Objects.requireNonNull(archiveBase, "archiveBase must not be null");
    }

    @Override
    public String name() {
        return NAME;
    }

    @Override
    public ToolCategory category() {
        return ToolCategory.NAVIGATION;
    }

    @Override
    public String description() {
        return "Compute real driving route, highway sequence, compass directions, mileage, road elevations, "
                + "and live/seasonal corridor weather & snowfall between cities (OpenStreetMap OSRM + Open-Meteo, zero API key). "
                + "ALWAYS call this before suggesting driving routes or road trips.";
    }

    @Override
    public String scopeAndLimits() {
        return "Read-only OpenStreetMap OSRM driving router + Open-Meteo checkpoint elevation/forecast/ERA5 climate "
                + "(requires [y/N] approval, 14s timeout; gives real highways, miles, bearings, elevation & weather/snowfall, "
                + "but does NOT include live DOT road closures, chain-control gates, live traffic jams, or commercial hotel/gas listings).";
    }

    @Override
    public ToolDefinition definition() {
        JsonObject originProp = new JsonObject();
        originProp.addProperty("type", "string");
        originProp.addProperty("description", "Starting city/place (e.g. 'Albuquerque, NM').");

        JsonObject destProp = new JsonObject();
        destProp.addProperty("type", "string");
        destProp.addProperty("description", "Destination city/place (e.g. 'San Francisco, CA').");

        JsonObject viaProp = new JsonObject();
        viaProp.addProperty("type", "string");
        viaProp.addProperty("description",
                "Optional intermediate waypoint city to test an alternate corridor (e.g. 'Phoenix, AZ' to avoid northern snow).");

        JsonObject monthProp = new JsonObject();
        monthProp.addProperty("type", "string");
        monthProp.addProperty("description",
                "Optional travel month ('January' or '1'..'12') to include historical monthly temperatures, freezing nights, and snowfall along the corridor.");

        JsonObject props = new JsonObject();
        props.add("origin", originProp);
        props.add("destination", destProp);
        props.add("via", viaProp);
        props.add("month", monthProp);

        JsonArray required = new JsonArray();
        required.add("origin");
        required.add("destination");

        JsonObject schema = new JsonObject();
        schema.addProperty("type", "object");
        schema.add("properties", props);
        schema.add("required", required);
        return new ToolDefinition(name(), description(), schema);
    }

    @Override
    public String describeAction(Map<String, String> arguments) {
        String origin = arguments.getOrDefault("origin", "").trim();
        String dest = arguments.getOrDefault("destination", "").trim();
        String via = arguments.getOrDefault("via", "").trim();
        String month = arguments.getOrDefault("month", "").trim();
        StringBuilder sb = new StringBuilder("Calculate OSRM driving route & corridor weather: ")
                .append(origin).append(" -> ");
        if (!via.isEmpty()) {
            sb.append(via).append(" -> ");
        }
        sb.append(dest);
        if (!month.isEmpty()) {
            sb.append(" (including ").append(month).append(" historical snow/freeze profile)");
        }
        return sb.toString();
    }

    @Override
    public String execute(Map<String, String> arguments) throws IOException {
        String originRaw = arguments.getOrDefault("origin", "").trim();
        String destRaw = arguments.getOrDefault("destination", "").trim();
        String viaRaw = arguments.getOrDefault("via", "").trim();
        String monthRaw = arguments.getOrDefault("month", "").trim();

        if (originRaw.isEmpty() || destRaw.isEmpty()) {
            return "[error] Both 'origin' and 'destination' arguments are required.";
        }

        try {
            GeoPoint origin = geocode(originRaw);
            if (origin == null) {
                return "Could not geocode origin: " + originRaw;
            }
            GeoPoint dest = geocode(destRaw);
            if (dest == null) {
                return "Could not geocode destination: " + destRaw;
            }
            GeoPoint via = null;
            if (!viaRaw.isEmpty()) {
                via = geocode(viaRaw);
                if (via == null) {
                    return "Could not geocode via waypoint: " + viaRaw;
                }
            }

            String coordsPath = via == null
                    ? String.format(Locale.US, "%.5f,%.5f;%.5f,%.5f", origin.lon, origin.lat, dest.lon, dest.lat)
                    : String.format(Locale.US, "%.5f,%.5f;%.5f,%.5f;%.5f,%.5f",
                            origin.lon, origin.lat, via.lon, via.lat, dest.lon, dest.lat);

            String base = osrmBase.endsWith("/") ? osrmBase.substring(0, osrmBase.length() - 1) : osrmBase;
            String routeUrl = base + "/" + coordsPath + "?steps=true&overview=simplified&geometries=geojson";
            String routeJson = httpGet(routeUrl);
            if (routeJson == null) {
                return "[error] Routing service unavailable for " + origin.label() + " -> " + dest.label();
            }

            JsonObject root = JsonParser.parseString(routeJson).getAsJsonObject();
            if (!"Ok".equalsIgnoreCase(getStr(root, "code"))
                    || !root.has("routes")
                    || root.getAsJsonArray("routes").isEmpty()) {
                return "No driving route found between " + origin.label() + " and " + dest.label();
            }

            JsonObject primary = root.getAsJsonArray("routes").get(0).getAsJsonObject();
            double totalMiles = primary.get("distance").getAsDouble() / METERS_PER_MILE;
            double totalHours = primary.get("duration").getAsDouble() / 3600.0;
            String overallCompass = compassDirection(origin.lat, origin.lon, dest.lat, dest.lon);
            String ewRelation = (dest.lon < origin.lon - 0.5)
                    ? "WEST"
                    : (dest.lon > origin.lon + 0.5 ? "EAST" : "NORTH/SOUTH");

            StringBuilder out = new StringBuilder();
            out.append("=== Driving Route & Corridor Weather: ").append(origin.label());
            if (via != null) {
                out.append(" -> ").append(via.label());
            }
            out.append(" -> ").append(dest.label()).append(" ===\n");
            int minDays = Math.max(2, (int) Math.ceil(totalHours / 9.5));
            int maxDays = Math.max(minDays, (int) Math.ceil(totalHours / 7.0));
            String daysHint = totalHours >= 11.0
                    ? (minDays == maxDays
                            ? String.format(Locale.US, "; realistically ~%d days with rest stops", minDays)
                            : String.format(Locale.US, "; realistically %d-%d days with rest stops", minDays, maxDays))
                    : "";
            out.append(String.format(Locale.US,
                    "Total Distance : %,.0f miles (~%.1f hrs pure driving%s)\n",
                    totalMiles,
                    totalHours,
                    daysHint));
            out.append(String.format(Locale.US,
                    "True Direction : %s (%s is %s of %s)\n",
                    overallCompass, dest.name, ewRelation, origin.name));

            List<HighwaySegment> segments = extractMajorSegments(primary.getAsJsonArray("legs"));
            if (!segments.isEmpty()) {
                out.append("\nMajor Highways (in exact driving order):\n");
                int idx = 1;
                for (HighwaySegment seg : segments) {
                    out.append(String.format(Locale.US,
                            "%d. %s %s — %.0f mi%s\n",
                            idx++,
                            seg.shield,
                            seg.compass,
                            seg.miles,
                            seg.roadName.isEmpty() ? "" : " (" + seg.roadName + ")"));
                }
            }

            Integer month = WeatherClimateTool.parseMonth(monthRaw);
            List<Checkpoint> checkpoints = sampleCheckpoints(primary, origin, via, dest, totalMiles);
            List<CompletableFuture<String>> futures = new ArrayList<>();
            for (Checkpoint cp : checkpoints) {
                futures.add(CompletableFuture.supplyAsync(() -> describeCheckpointWeather(cp, month)));
            }

            out.append("\nCorridor Elevation & Weather Checkpoints");
            if (month != null) {
                out.append(" (live + ").append(YearMonth.of(2025, month).getMonth().name()).append(" historical climate)");
            }
            out.append(":\n");
            for (CompletableFuture<String> f : futures) {
                out.append(f.join()).append("\n");
            }

            out.append("\nNote: Verify live DOT road/chain advisories on travel day; mileage & highways above are exact OpenStreetMap OSRM geometry.");
            return out.toString().stripTrailing();
        } catch (InterruptedException e) {
            Thread.currentThread().interrupt();
            return "[interrupted] Route calculation cancelled.";
        }
    }

    private List<HighwaySegment> extractMajorSegments(JsonArray legs) {
        List<HighwaySegment> raw = new ArrayList<>();
        if (legs == null) {
            return raw;
        }
        for (JsonElement legEl : legs) {
            JsonObject leg = legEl.getAsJsonObject();
            if (!leg.has("steps") || !leg.get("steps").isJsonArray()) {
                continue;
            }
            JsonArray steps = leg.getAsJsonArray("steps");
            for (int i = 0; i < steps.size(); i++) {
                JsonObject step = steps.get(i).getAsJsonObject();
                double distMeters = step.has("distance") ? step.get("distance").getAsDouble() : 0.0;
                if (distMeters < 400) {
                    continue;
                }
                String shield = normalizeShield(getStr(step, "ref"), getStr(step, "name"));
                if (shield.isEmpty()) {
                    continue;
                }
                String roadName = getStr(step, "name");
                double[] startLoc = extractManeuverLonLat(step);
                double[] endLoc = (i + 1 < steps.size())
                        ? extractManeuverLonLat(steps.get(i + 1).getAsJsonObject())
                        : startLoc;

                if (!raw.isEmpty() && raw.get(raw.size() - 1).shield.equals(shield)) {
                    HighwaySegment prev = raw.get(raw.size() - 1);
                    prev.miles += distMeters / METERS_PER_MILE;
                    prev.endLon = endLoc[0];
                    prev.endLat = endLoc[1];
                    if (prev.roadName.isEmpty() && !roadName.isEmpty() && !roadName.equalsIgnoreCase(shield)) {
                        prev.roadName = roadName;
                    }
                } else {
                    HighwaySegment seg = new HighwaySegment();
                    seg.shield = shield;
                    seg.roadName = roadName.equalsIgnoreCase(shield) ? "" : roadName;
                    seg.miles = distMeters / METERS_PER_MILE;
                    seg.startLon = startLoc[0];
                    seg.startLat = startLoc[1];
                    seg.endLon = endLoc[0];
                    seg.endLat = endLoc[1];
                    raw.add(seg);
                }
            }
        }

        List<HighwaySegment> filtered = new ArrayList<>();
        for (HighwaySegment seg : raw) {
            if (seg.miles < 8.0) {
                continue;
            }
            if (!filtered.isEmpty() && filtered.get(filtered.size() - 1).shield.equals(seg.shield)) {
                HighwaySegment prev = filtered.get(filtered.size() - 1);
                prev.miles += seg.miles;
                prev.endLon = seg.endLon;
                prev.endLat = seg.endLat;
                prev.compass = compassDirection(prev.startLat, prev.startLon, prev.endLat, prev.endLon);
            } else {
                seg.compass = compassDirection(seg.startLat, seg.startLon, seg.endLat, seg.endLon);
                filtered.add(seg);
            }
        }
        return filtered;
    }

    private static String normalizeShield(String ref, String fallbackName) {
        if (ref != null && !ref.isBlank()) {
            String primary = ref.split(";")[0].trim();
            // Turn "I 40" -> "I-40", "US 101" -> "US-101", "CA 58" -> "CA-58"
            primary = primary.replaceAll("^([A-Z]{1,3})\\s+(\\d+)", "$1-$2");
            return primary;
        }
        if (fallbackName != null && !fallbackName.isBlank() && fallbackName.length() <= 28) {
            return fallbackName.trim();
        }
        return "";
    }

    private static double[] extractManeuverLonLat(JsonObject step) {
        if (step.has("maneuver") && step.get("maneuver").isJsonObject()) {
            JsonObject m = step.getAsJsonObject("maneuver");
            if (m.has("location") && m.get("location").isJsonArray()) {
                JsonArray loc = m.getAsJsonArray("location");
                if (loc.size() >= 2) {
                    return new double[]{loc.get(0).getAsDouble(), loc.get(1).getAsDouble()};
                }
            }
        }
        return new double[]{0.0, 0.0};
    }

    private List<Checkpoint> sampleCheckpoints(
            JsonObject primaryRoute,
            GeoPoint origin,
            GeoPoint via,
            GeoPoint dest,
            double totalMiles) {
        List<double[]> coords = new ArrayList<>();
        if (primaryRoute.has("geometry") && primaryRoute.get("geometry").isJsonObject()) {
            JsonObject geom = primaryRoute.getAsJsonObject("geometry");
            if (geom.has("coordinates") && geom.get("coordinates").isJsonArray()) {
                for (JsonElement el : geom.getAsJsonArray("coordinates")) {
                    JsonArray pt = el.getAsJsonArray();
                    coords.add(new double[]{pt.get(0).getAsDouble(), pt.get(1).getAsDouble()});
                }
            }
        }

        List<Checkpoint> list = new ArrayList<>();
        list.add(new Checkpoint("Start (" + origin.name + ")", origin.lat, origin.lon, 0));

        if (coords.size() >= 5) {
            int idx25 = coords.size() / 4;
            int idx50 = coords.size() / 2;
            int idx75 = (coords.size() * 3) / 4;
            list.add(new Checkpoint(
                    String.format(Locale.US, "~25%% (~%.0f mi)", totalMiles * 0.25),
                    coords.get(idx25)[1], coords.get(idx25)[0], totalMiles * 0.25));
            if (via != null) {
                list.add(new Checkpoint("Via (" + via.name + ")", via.lat, via.lon, totalMiles * 0.50));
            } else {
                list.add(new Checkpoint(
                        String.format(Locale.US, "~50%% (~%.0f mi)", totalMiles * 0.50),
                        coords.get(idx50)[1], coords.get(idx50)[0], totalMiles * 0.50));
            }
            list.add(new Checkpoint(
                    String.format(Locale.US, "~75%% (~%.0f mi)", totalMiles * 0.75),
                    coords.get(idx75)[1], coords.get(idx75)[0], totalMiles * 0.75));
        } else if (via != null) {
            list.add(new Checkpoint("Via (" + via.name + ")", via.lat, via.lon, totalMiles * 0.50));
        }

        list.add(new Checkpoint("Finish (" + dest.name + ")", dest.lat, dest.lon, totalMiles));
        return list;
    }

    private String describeCheckpointWeather(Checkpoint cp, Integer month) {
        try {
            String fUrl = String.format(Locale.US,
                    "%s?latitude=%.4f&longitude=%.4f"
                            + "&current=temperature_2m,wind_speed_10m,weather_code"
                            + "&daily=snowfall_sum"
                            + "&temperature_unit=fahrenheit&wind_speed_unit=mph&precipitation_unit=inch"
                            + "&forecast_days=3&timezone=auto",
                    forecastBase, cp.lat, cp.lon);
            String fBody = httpGet(fUrl);
            if (fBody == null) {
                return String.format(Locale.US, "- %s [%.2f, %.2f]: weather unavailable", cp.label, cp.lat, cp.lon);
            }
            JsonObject fRoot = JsonParser.parseString(fBody).getAsJsonObject();
            double elevMeters = fRoot.has("elevation") && !fRoot.get("elevation").isJsonNull()
                    ? fRoot.get("elevation").getAsDouble()
                    : 0.0;
            long elevFeet = Math.round(elevMeters * FEET_PER_METER);

            String livePart = "";
            if (fRoot.has("current") && fRoot.get("current").isJsonObject()) {
                JsonObject cur = fRoot.getAsJsonObject("current");
                double tempF = cur.get("temperature_2m").getAsDouble();
                double windMph = cur.get("wind_speed_10m").getAsDouble();
                int code = cur.get("weather_code").getAsInt();
                livePart = String.format(Locale.US, "now %.0f°F (%s, wind %.0f mph)",
                        tempF, WeatherClimateTool.wmoDescription(code), windMph);
            }

            double next3dSnow = 0.0;
            if (fRoot.has("daily") && fRoot.get("daily").isJsonObject()) {
                JsonObject d = fRoot.getAsJsonObject("daily");
                if (d.has("snowfall_sum") && d.get("snowfall_sum").isJsonArray()) {
                    for (JsonElement s : d.getAsJsonArray("snowfall_sum")) {
                        if (!s.isJsonNull()) {
                            next3dSnow += s.getAsDouble();
                        }
                    }
                }
            }

            String climatePart = "";
            double histSnowIn = 0.0;
            int freezeDays = 0;
            if (month != null) {
                int archiveYear = Math.max(2024, LocalDate.now().getYear() - 1);
                YearMonth ym = YearMonth.of(archiveYear, month);
                String aUrl = String.format(Locale.US,
                        "%s?latitude=%.4f&longitude=%.4f&start_date=%s&end_date=%s"
                                + "&daily=temperature_2m_max,temperature_2m_min,snowfall_sum"
                                + "&temperature_unit=fahrenheit&precipitation_unit=inch&timezone=auto",
                        archiveBase, cp.lat, cp.lon, ym.atDay(1), ym.atEndOfMonth());
                String aBody = httpGet(aUrl);
                if (aBody != null) {
                    JsonObject aRoot = JsonParser.parseString(aBody).getAsJsonObject();
                    if (aRoot.has("daily") && aRoot.get("daily").isJsonObject()) {
                        JsonObject d = aRoot.getAsJsonObject("daily");
                        JsonArray highs = d.getAsJsonArray("temperature_2m_max");
                        JsonArray lows = d.getAsJsonArray("temperature_2m_min");
                        JsonArray snow = d.getAsJsonArray("snowfall_sum");
                        int n = highs.size();
                        if (n > 0) {
                            double sumHi = 0;
                            double sumLo = 0;
                            for (int i = 0; i < n; i++) {
                                double hi = highs.get(i).isJsonNull() ? 0 : highs.get(i).getAsDouble();
                                double lo = lows.get(i).isJsonNull() ? 0 : lows.get(i).getAsDouble();
                                double sn = snow.get(i).isJsonNull() ? 0 : snow.get(i).getAsDouble();
                                sumHi += hi;
                                sumLo += lo;
                                if (lo <= 32.0) {
                                    freezeDays++;
                                }
                                histSnowIn += sn;
                            }
                            String monthShort = ym.getMonth().name().substring(0, 3);
                            climatePart = String.format(Locale.US,
                                    " | %s avg %.0f°/%.0f°F, %d freeze nights, %.1f in snow",
                                    monthShort, sumHi / n, sumLo / n, freezeDays, histSnowIn);
                        }
                    }
                }
            }

            boolean highPass = elevFeet >= 4500 || histSnowIn >= 1.5 || next3dSnow >= 0.2;
            String alert = highPass ? " [HIGH ELEVATION / SNOW-ICE WATCH]" : "";
            return String.format(Locale.US, "- %s (elev %,d ft): %s%s%s",
                    cp.label, elevFeet, livePart, climatePart, alert);
        } catch (Exception e) {
            return String.format(Locale.US, "- %s: weather lookup skipped (%s)", cp.label, e.getMessage());
        }
    }

    /** Computes 8-wind compass direction from (lat1, lon1) to (lat2, lon2). */
    public static String compassDirection(double lat1, double lon1, double lat2, double lon2) {
        double dLon = Math.toRadians(lon2 - lon1);
        double rLat1 = Math.toRadians(lat1);
        double rLat2 = Math.toRadians(lat2);
        double y = Math.sin(dLon) * Math.cos(rLat2);
        double x = Math.cos(rLat1) * Math.sin(rLat2)
                - Math.sin(rLat1) * Math.cos(rLat2) * Math.cos(dLon);
        double bearing = (Math.toDegrees(Math.atan2(y, x)) + 360.0) % 360.0;
        String[] dirs = {"N", "NE", "E", "SE", "S", "SW", "W", "NW"};
        int idx = (int) Math.round(bearing / 45.0) % 8;
        return dirs[idx];
    }

    private GeoPoint geocode(String rawLocation) throws IOException, InterruptedException {
        GeoPoint direct = geocodeOnce(rawLocation);
        if (direct != null) {
            return direct;
        }
        int comma = rawLocation.indexOf(',');
        if (comma > 0) {
            return geocodeOnce(rawLocation.substring(0, comma).trim());
        }
        return null;
    }

    private GeoPoint geocodeOnce(String query) throws IOException, InterruptedException {
        String url = geocodingBase + "?name=" + URLEncoder.encode(query, StandardCharsets.UTF_8)
                + "&count=1&language=en&format=json";
        String body = httpGet(url);
        if (body == null) {
            return null;
        }
        JsonObject root = JsonParser.parseString(body).getAsJsonObject();
        if (!root.has("results") || !root.get("results").isJsonArray() || root.getAsJsonArray("results").isEmpty()) {
            return null;
        }
        JsonObject r = root.getAsJsonArray("results").get(0).getAsJsonObject();
        return new GeoPoint(
                getStr(r, "name"),
                getStr(r, "admin1"),
                r.get("latitude").getAsDouble(),
                r.get("longitude").getAsDouble());
    }

    private String httpGet(String url) throws IOException, InterruptedException {
        HttpRequest req = HttpRequest.newBuilder()
                .uri(URI.create(url))
                .timeout(TIMEOUT)
                .header("User-Agent", USER_AGENT)
                .header("Accept", "application/json")
                .GET()
                .build();
        HttpResponse<String> resp = httpClient.send(req, HttpResponse.BodyHandlers.ofString(StandardCharsets.UTF_8));
        if (resp.statusCode() < 200 || resp.statusCode() >= 300) {
            return null;
        }
        return resp.body();
    }

    private static String getStr(JsonObject obj, String key) {
        return obj.has(key) && !obj.get(key).isJsonNull() && obj.get(key).isJsonPrimitive()
                ? obj.get(key).getAsString().trim()
                : "";
    }

    private record GeoPoint(String name, String admin1, double lat, double lon) {
        String label() {
            return admin1.isEmpty() ? name : (name + ", " + admin1);
        }
    }

    private record Checkpoint(String label, double lat, double lon, double mileMarker) {}

    private static final class HighwaySegment {
        String shield = "";
        String roadName = "";
        String compass = "";
        double miles;
        double startLon;
        double startLat;
        double endLon;
        double endLat;
    }
}
