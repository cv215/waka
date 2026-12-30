package com.waka.geo;

import static org.junit.jupiter.api.Assertions.assertEquals;
import static org.junit.jupiter.api.Assertions.assertFalse;
import static org.junit.jupiter.api.Assertions.assertNull;
import static org.junit.jupiter.api.Assertions.assertThrows;
import static org.junit.jupiter.api.Assertions.assertTrue;

import com.sun.net.httpserver.HttpServer;
import java.math.BigDecimal;
import java.net.InetAddress;
import java.net.InetSocketAddress;
import java.nio.charset.StandardCharsets;
import java.time.Duration;
import java.util.List;
import java.util.concurrent.atomic.AtomicReference;
import org.junit.jupiter.api.AfterEach;
import org.junit.jupiter.api.BeforeEach;
import org.junit.jupiter.api.Test;

/** Founder, 20 December 2026 (« Notre moteur »): our engine measures the roads for the prices, the pickups and the lines. */
class ValhallaRoadsTest {
    private static final GeoPoint AKWA = point("4.050000", "9.700000"), MIDDLE = point("4.040000", "9.698000"), BONAPRISO = point("4.030000", "9.695000");
    private HttpServer server;
    private final AtomicReference<Integer> status = new AtomicReference<>(200);
    private final AtomicReference<String> answer = new AtomicReference<>();
    private final AtomicReference<String> asked = new AtomicReference<>();
    private final AtomicReference<Long> pause = new AtomicReference<>(0L);
    private String base;

    @BeforeEach void start() throws Exception {
        answer.set(trip(3.215, 267.487));
        server = HttpServer.create(new InetSocketAddress(InetAddress.getByName("127.0.0.1"), 0), 0);
        server.createContext("/", exchange -> {
            asked.set(exchange.getRequestMethod() + " " + exchange.getRequestURI().getPath() + " "
                    + new String(exchange.getRequestBody().readAllBytes(), StandardCharsets.UTF_8));
            try { Thread.sleep(pause.get()); } catch (InterruptedException stop) { Thread.currentThread().interrupt(); }
            byte[] out = answer.get().getBytes(StandardCharsets.UTF_8);
            exchange.getResponseHeaders().add("Content-Type", "application/json");
            exchange.sendResponseHeaders(status.get(), out.length);
            exchange.getResponseBody().write(out);
            exchange.close();
        });
        server.start();
        base = "http://127.0.0.1:" + server.getAddress().getPort();
    }

    @AfterEach void stop() { server.stop(0); }

    @Test void measuresARoad() throws Exception {
        var roads = new ValhallaRoads(base);
        String path = Polylines.encode(List.of(AKWA, MIDDLE, BONAPRISO));
        var route = roads.roadRoute(AKWA, BONAPRISO);
        assertEquals(new BigDecimal("3215"), route.metres());
        assertEquals(path, route.path());
        assertEquals(535, route.seconds(), "the engine's 267.487 s, doubled");
        assertEquals(new BigDecimal("3215"), roads.roadDistanceMetres(AKWA, BONAPRISO));
        assertEquals(535, roads.pickupSeconds(AKWA, BONAPRISO));
        assertEquals(new RoutePathProvider.Road(3215, 535, path), roads.road(AKWA, BONAPRISO));
        assertEquals(path, roads.encodedPath(List.of(AKWA, BONAPRISO)));
        assertTrue(roads.spare(), "ours and free");
    }

    /**
     * Founder, 20 December 2026 (« Corriger puis mettre en ligne »): on 100 trips in Douala and Yaoundé the engine counted
     * 40 to 47 km/h in town and Google 21 to 23 (our times: median x0.505). Its times are doubled, never its lengths.
     */
    @Test void cityTimesAsMeasuredAgainstGoogle() throws Exception {
        answer.set(trip(4.5, 300));
        var road = new ValhallaRoads(base).road(AKWA, BONAPRISO);
        assertEquals(4500, road.metres());
        assertEquals(600, road.seconds());
        assertEquals(2.0, ValhallaRoads.CITY_TIME_FACTOR);
    }

    @Test void asksOnlyForTheRoad() throws Exception {
        new ValhallaRoads(base).roadRoute(AKWA, BONAPRISO);
        String request = asked.get();
        assertTrue(request.startsWith("POST /route "), request);
        assertTrue(request.contains("\"costing\":\"auto\""), request);
        assertTrue(request.contains("\"directions_type\":\"none\""), request);
        assertTrue(request.contains("\"lat\":4.05") && request.contains("\"lon\":9.695"), request);
        assertTrue(request.contains("\"type\":\"break\""), request);
    }

    @Test void theDriverAndPassengersUseTheSameBreaksFromOneResponse() throws Exception {
        var roads = new ValhallaRoads(base);
        var first = List.of(AKWA, MIDDLE);
        var second = List.of(MIDDLE, BONAPRISO);
        answer.set("{\"trip\":{\"status\":0,\"summary\":{\"length\":3.2,\"time\":200},\"legs\":[{\"shape\":\""
                + encode6(first) + "\"},{\"shape\":\"" + encode6(second) + "\"}]}}");
        var drawing = roads.tour(List.of(AKWA, MIDDLE, BONAPRISO));
        assertEquals(Polylines.encode(List.of(AKWA, MIDDLE, BONAPRISO)), drawing.path());
        assertEquals(List.of(first, second), drawing.legs());
        assertTrue(roads.tour(List.of(AKWA, BONAPRISO)).legs().isEmpty(), "inconsistent breaks are never shared");
    }

    @Test void noRoadIsNull() throws Exception {
        status.set(400); answer.set("{\"error_code\":171,\"error\":\"No suitable edges near location\"}");
        var roads = new ValhallaRoads(base);
        assertNull(roads.roadRoute(AKWA, BONAPRISO));
        assertNull(roads.roadDistanceMetres(AKWA, BONAPRISO));
        assertNull(roads.pickupSeconds(AKWA, BONAPRISO));
        assertNull(roads.road(AKWA, BONAPRISO));
        assertNull(roads.encodedPath(List.of(AKWA, BONAPRISO)));
    }

    @Test void aBrokenEngineIsUnavailable() {
        status.set(500); answer.set("{\"error_code\":442}");
        var roads = new ValhallaRoads(base);
        assertThrows(RouteDistanceProvider.RouteUnavailableException.class, () -> roads.roadRoute(AKWA, BONAPRISO));
        status.set(200); answer.set("{\"trip\":{\"status\":0,\"summary\":{\"length\":-1,\"time\":2},\"legs\":[]}}");
        assertThrows(RouteDistanceProvider.RouteUnavailableException.class, () -> roads.roadRoute(AKWA, BONAPRISO));
        answer.set("not json");
        assertThrows(RouteDistanceProvider.RouteUnavailableException.class, () -> roads.pickupSeconds(AKWA, BONAPRISO));
    }

    @Test void aSlowEngineIsUnavailable() {
        pause.set(1_500L);
        var roads = new ValhallaRoads(base, Duration.ofMillis(300));
        assertThrows(RouteDistanceProvider.RouteUnavailableException.class, () -> roads.roadRoute(AKWA, BONAPRISO));
    }

    @Test void onlyThisMachine() {
        for (String elsewhere : new String[] { "http://10.0.0.1:8002", "http://127.0.0.1:8002/x", "https://127.0.0.1:8002",
                "http://user@127.0.0.1:8002", "http://127.0.0.1", "", null }) {
            assertEquals("ROUTE_ENGINE_CONFIGURATION", assertThrows(IllegalArgumentException.class, () -> new ValhallaRoads(elsewhere)).getMessage(),
                    String.valueOf(elsewhere));
        }
        new ValhallaRoads("http://localhost:8002");
        new ValhallaRoads("http://127.0.0.1:8002/");
    }

    @Test void answersWhenTheWitnessTripWorks() {
        assertTrue(new ValhallaRoads(base).answers());
        status.set(500);
        assertFalse(new ValhallaRoads(base).answers());
        status.set(400); answer.set("{\"error_code\":171}");
        assertFalse(new ValhallaRoads(base).answers(), "no road between Akwa and Bonapriso: the tiles are wrong");
    }

    @Test void neverTellsItsAddress() { assertEquals("ValhallaRoads[REDACTED]", new ValhallaRoads(base).toString()); }

    private static String trip(double km, double seconds) {
        return "{\"trip\":{\"status\":0,\"summary\":{\"length\":" + km + ",\"time\":" + seconds + "},\"legs\":[{\"shape\":\""
                + encode6(List.of(AKWA, MIDDLE, BONAPRISO)) + "\"}]}}";
    }

    /** Valhalla's six-decimal polyline. */
    private static String encode6(List<GeoPoint> points) {
        StringBuilder out = new StringBuilder();
        long lastLat = 0, lastLon = 0;
        for (GeoPoint p : points) {
            long lat = p.latitude().movePointRight(6).longValueExact(), lon = p.longitude().movePointRight(6).longValueExact();
            value(out, lat - lastLat); value(out, lon - lastLon);
            lastLat = lat; lastLon = lon;
        }
        return out.toString().replace("\\", "\\\\");
    }

    private static void value(StringBuilder out, long v) {
        long s = v < 0 ? ~(v << 1) : v << 1;
        while (s >= 0x20) { out.append((char) ((0x20 | (s & 0x1f)) + 63)); s >>= 5; }
        out.append((char) (s + 63));
    }

    private static GeoPoint point(String lat, String lon) { return new GeoPoint(new BigDecimal(lat), new BigDecimal(lon)); }
}
