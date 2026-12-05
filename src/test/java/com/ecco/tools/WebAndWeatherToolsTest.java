package com.ecco.tools;

import com.sun.net.httpserver.HttpServer;
import org.junit.jupiter.api.AfterEach;
import org.junit.jupiter.api.BeforeEach;
import org.junit.jupiter.api.Test;

import java.io.IOException;
import java.io.OutputStream;
import java.net.InetSocketAddress;
import java.net.http.HttpClient;
import java.nio.charset.StandardCharsets;
import java.util.Map;

import static org.junit.jupiter.api.Assertions.assertEquals;
import static org.junit.jupiter.api.Assertions.assertFalse;
import static org.junit.jupiter.api.Assertions.assertTrue;

class WebAndWeatherToolsTest {

    private HttpServer server;
    private String baseUrl;
    private final HttpClient httpClient = HttpClient.newHttpClient();

    @BeforeEach
    void setUp() throws IOException {
        server = HttpServer.create(new InetSocketAddress("127.0.0.1", 0), 0);

        server.createContext("/page", exchange -> {
            String html = """
                    <html>
                      <head><style>body { color: red; }</style><script>alert('noisy');</script></head>
                      <body>
                        <h1>Interstate 40 Guide</h1>
                        <p>Connects <b>Albuquerque</b> &amp; Barstow safely in winter.</p>
                        <p>Filler intro paragraph one with general background details.</p>
                        <p>Filler intro paragraph two with historical Route 66 notes.</p>
                        <p>January Advisory: Expect snow and icy bridges near Flagstaff at 7000 ft.</p>
                        <a href="/chains">Arizona Chain Rules</a>
                      </body>
                    </html>
                    """;
            send(exchange, 200, "text/html; charset=utf-8", html);
        });

        server.createContext("/rss", exchange -> {
            String rss = """
                    <?xml version="1.0" encoding="UTF-8"?>
                    <rss version="2.0"><channel>
                      <title>Road Advisories</title>
                      <item>
                        <title>I-40 reopens in northern Arizona after winter storm</title>
                        <pubDate>Fri, 20 Feb 2026 08:00:00 GMT</pubDate>
                        <source url="https://www.azfamily.com">AZ Family</source>
                        <description>Crews cleared snow near Flagstaff.</description>
                      </item>
                    </channel></rss>
                    """;
            send(exchange, 200, "application/rss+xml; charset=utf-8", rss);
        });

        server.createContext("/wiki-api", exchange -> {
            String json = """
                    {
                      "query": {
                        "search": [
                          {
                            "title": "Interstate 40",
                            "snippet": "<span class=\\"searchmatch\\">Interstate</span> 40 runs west through Flagstaff to Barstow."
                          }
                        ]
                      }
                    }
                    """;
            send(exchange, 200, "application/json", json);
        });

        server.createContext("/wiki-summary/", exchange -> {
            String json = """
                    {
                      "title": "Interstate 40",
                      "extract": "Interstate 40 is a major east-west Interstate Highway connecting New Mexico, Arizona, and California."
                    }
                    """;
            send(exchange, 200, "application/json", json);
        });

        server.createContext("/geo", exchange -> {
            String query = exchange.getRequestURI().getQuery() == null ? "" : exchange.getRequestURI().getQuery();
            String json;
            if (query.contains("Albuquerque")) {
                json = """
                        {"results":[{"name":"Albuquerque","admin1":"New Mexico","country_code":"US","latitude":35.0845,"longitude":-106.6511,"elevation":1511.0}]}
                        """;
            } else if (query.contains("Francisco")) {
                json = """
                        {"results":[{"name":"San Francisco","admin1":"California","country_code":"US","latitude":37.7749,"longitude":-122.4194,"elevation":16.0}]}
                        """;
            } else {
                json = """
                        {"results":[{"name":"Flagstaff","admin1":"Arizona","country_code":"US","latitude":35.1983,"longitude":-111.6513,"elevation":2106.0}]}
                        """;
            }
            send(exchange, 200, "application/json", json);
        });

        server.createContext("/osrm/", exchange -> {
            String json = """
                    {
                      "code": "Ok",
                      "routes": [
                        {
                          "distance": 1746600.0,
                          "duration": 69480.0,
                          "geometry": {
                            "type": "LineString",
                            "coordinates": [
                              [-106.6511, 35.0845],
                              [-111.6513, 35.1983],
                              [-117.0228, 34.8958],
                              [-119.0187, 35.3733],
                              [-122.4194, 37.7749]
                            ]
                          },
                          "legs": [
                            {
                              "steps": [
                                {
                                  "distance": 1078000.0,
                                  "ref": "I 40; US 66",
                                  "name": "Coronado Freeway",
                                  "maneuver": {"location": [-106.6511, 35.0845]}
                                },
                                {
                                  "distance": 188000.0,
                                  "ref": "CA 58",
                                  "name": "Barstow-Bakersfield Highway",
                                  "maneuver": {"location": [-117.0228, 34.8958]}
                                },
                                {
                                  "distance": 310000.0,
                                  "ref": "I 5",
                                  "name": "Westside Freeway",
                                  "maneuver": {"location": [-119.0187, 35.3733]}
                                },
                                {
                                  "distance": 100.0,
                                  "ref": "",
                                  "name": "Market Street",
                                  "maneuver": {"location": [-122.4194, 37.7749]}
                                }
                              ]
                            }
                          ]
                        }
                      ]
                    }
                    """;
            send(exchange, 200, "application/json", json);
        });

        server.createContext("/forecast", exchange -> {
            String json = """
                    {
                      "elevation": 2106.0,
                      "current": {"temperature_2m": 34.5, "wind_speed_10m": 9.2, "weather_code": 71},
                      "daily": {
                        "time": ["2026-12-05", "2026-12-06"],
                        "temperature_2m_max": [41.0, 44.0],
                        "temperature_2m_min": [18.0, 21.0],
                        "precipitation_sum": [0.25, 0.0],
                        "snowfall_sum": [2.4, 0.0]
                      }
                    }
                    """;
            send(exchange, 200, "application/json", json);
        });

        server.createContext("/archive", exchange -> {
            String json = """
                    {
                      "daily": {
                        "time": ["2025-01-01", "2025-01-02", "2025-01-03"],
                        "temperature_2m_max": [42.0, 38.0, 45.0],
                        "temperature_2m_min": [15.0, 12.0, 34.0],
                        "precipitation_sum": [0.10, 0.40, 0.0],
                        "snowfall_sum": [1.5, 4.0, 0.0]
                      }
                    }
                    """;
            send(exchange, 200, "application/json", json);
        });

        server.start();
        baseUrl = "http://127.0.0.1:" + server.getAddress().getPort();
    }

    @AfterEach
    void tearDown() {
        server.stop(0);
    }

    @Test
    void fetchUrlToolStripsHtmlSupportsFocusGrepLinksAndRssFeeds() throws IOException {
        FetchUrlTool tool = new FetchUrlTool(httpClient, 700);
        assertEquals(ToolCategory.WEB, tool.category());
        assertTrue(tool.requiresApproval());

        String text = tool.execute(Map.of("url", baseUrl + "/page", "include_links", "true"));
        assertTrue(text.contains("Interstate 40 Guide"));
        assertTrue(text.contains("Connects Albuquerque & Barstow safely in winter."));
        assertTrue(text.contains("Arizona Chain Rules -> " + baseUrl + "/chains"));
        assertFalse(text.contains("alert('noisy')"));
        assertFalse(text.contains("color: red"));

        // Focus windowing on a tight char budget still extracts the matching Flagstaff paragraph!
        FetchUrlTool tightTool = new FetchUrlTool(httpClient, 180);
        String focused = tightTool.execute(Map.of("url", baseUrl + "/page", "focus", "Flagstaff"));
        assertTrue(focused.contains("Flagstaff"));

        // Native RSS XML feed parsing
        String rssOut = tool.execute(Map.of("url", baseUrl + "/rss"));
        assertTrue(rssOut.contains("I-40 reopens in northern Arizona after winter storm"));
        assertTrue(rssOut.contains("[AZ Family]"));
        assertTrue(rssOut.contains("https://www.azfamily.com"));

        String blocked = tool.execute(Map.of("url", "file:///etc/passwd"));
        assertTrue(blocked.contains("[error] Only http:// and https://"));
    }

    @Test
    void webSearchToolQueriesWikipediaAndLiveNewsRss() throws IOException {
        WebSearchTool tool = new WebSearchTool(
                httpClient,
                baseUrl + "/wiki-api",
                baseUrl + "/wiki-summary/",
                baseUrl + "/rss",
                baseUrl + "/hn",
                null,
                null);
        assertEquals(ToolCategory.WEB, tool.category());
        assertTrue(tool.requiresApproval());

        String out = tool.execute(Map.of("query", "Interstate 40 Albuquerque"));
        assertTrue(out.contains("Interstate 40 runs west through Flagstaff"));
        assertTrue(out.contains("Lead summary for 'Interstate 40'"));
        assertTrue(out.contains("connecting New Mexico, Arizona, and California"));

        String newsOut = tool.execute(Map.of("query", "I-40 snow", "source", "news"));
        assertTrue(newsOut.contains("Live News RSS Headlines"));
        assertTrue(newsOut.contains("I-40 reopens in northern Arizona"));
    }

    @Test
    void weatherClimateToolReturnsLiveForecastAndHistoricalMonthlySnowfall() throws IOException {
        WeatherClimateTool tool = new WeatherClimateTool(
                httpClient,
                baseUrl + "/geo",
                baseUrl + "/forecast",
                baseUrl + "/archive");
        assertEquals(ToolCategory.WEATHER, tool.category());
        assertTrue(tool.requiresApproval());

        String out = tool.execute(Map.of("location", "Flagstaff, AZ", "month", "January"));
        assertTrue(out.contains("Flagstaff, Arizona, US"));
        assertTrue(out.contains("elev 6909 ft"));
        assertTrue(out.contains("Now: 34.5°F"));
        assertTrue(out.contains("snow 2.40 in"));
        assertTrue(out.contains("Historical Climate (JANUARY"));
        assertTrue(out.contains("Freezing nights (<=32°F): 2 of 3 days"));
        assertTrue(out.contains("Monthly snowfall: 5.50 in"));
    }

    @Test
    void routeWeatherToolComputesTrueWestboundHighwaysMileageAndCorridorSnowAlerts() throws IOException {
        RouteWeatherTool tool = new RouteWeatherTool(
                httpClient,
                baseUrl + "/geo",
                baseUrl + "/osrm",
                baseUrl + "/forecast",
                baseUrl + "/archive");
        assertEquals(ToolCategory.NAVIGATION, tool.category());
        assertTrue(tool.requiresApproval());

        String out = tool.execute(Map.of(
                "origin", "Albuquerque, NM",
                "destination", "San Francisco, CA",
                "month", "January"));

        assertTrue(out.contains("Albuquerque, New Mexico -> San Francisco, California"));
        assertTrue(out.contains("1,085 miles"));
        assertTrue(out.contains("San Francisco is WEST of Albuquerque"));
        assertTrue(out.contains("I-40 W — 670 mi"), out);
        assertTrue(out.contains("CA-58 W — 117 mi"), out);
        assertTrue(out.contains("I-5 NW — 193 mi"), out);
        assertTrue(out.contains("[HIGH ELEVATION / SNOW-ICE WATCH]"));
        assertTrue(out.contains("JAN avg"));
    }

    private static void send(
            com.sun.net.httpserver.HttpExchange exchange,
            int status,
            String contentType,
            String body) throws IOException {
        byte[] bytes = body.getBytes(StandardCharsets.UTF_8);
        exchange.getResponseHeaders().add("Content-Type", contentType);
        exchange.sendResponseHeaders(status, bytes.length);
        try (OutputStream os = exchange.getResponseBody()) {
            os.write(bytes);
        }
    }
}
