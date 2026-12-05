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
                      </body>
                    </html>
                    """;
            send(exchange, 200, "text/html; charset=utf-8", html);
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
            String json = """
                    {
                      "results": [
                        {
                          "name": "Flagstaff",
                          "admin1": "Arizona",
                          "country_code": "US",
                          "latitude": 35.1983,
                          "longitude": -111.6513,
                          "elevation": 2106.0
                        }
                      ]
                    }
                    """;
            send(exchange, 200, "application/json", json);
        });

        server.createContext("/forecast", exchange -> {
            String json = """
                    {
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
    void fetchUrlToolStripsHtmlAndScriptsAndRejectsNonHttpSchemes() throws IOException {
        FetchUrlTool tool = new FetchUrlTool(httpClient, 500);
        assertEquals(ToolCategory.WEB, tool.category());
        assertTrue(tool.requiresApproval());

        String text = tool.execute(Map.of("url", baseUrl + "/page"));
        assertTrue(text.contains("Interstate 40 Guide"));
        assertTrue(text.contains("Connects Albuquerque & Barstow safely in winter."));
        assertFalse(text.contains("alert('noisy')"));
        assertFalse(text.contains("color: red"));

        String blocked = tool.execute(Map.of("url", "file:///etc/passwd"));
        assertTrue(blocked.contains("[error] Only http:// and https://"));
    }

    @Test
    void webSearchToolQueriesWikipediaAndIncludesLeadSummary() throws IOException {
        WebSearchTool tool = new WebSearchTool(
                httpClient,
                baseUrl + "/wiki-api",
                baseUrl + "/wiki-summary/",
                baseUrl + "/hn",
                null);
        assertEquals(ToolCategory.WEB, tool.category());
        assertTrue(tool.requiresApproval());

        String out = tool.execute(Map.of("query", "Interstate 40 Albuquerque"));
        assertTrue(out.contains("Interstate 40 runs west through Flagstaff"));
        assertTrue(out.contains("Lead summary for 'Interstate 40'"));
        assertTrue(out.contains("connecting New Mexico, Arizona, and California"));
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
