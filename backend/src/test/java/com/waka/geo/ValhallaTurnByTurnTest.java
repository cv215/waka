package com.waka.geo;

import static org.junit.jupiter.api.Assertions.assertEquals;
import static org.junit.jupiter.api.Assertions.assertNull;
import static org.junit.jupiter.api.Assertions.assertThrows;
import static org.junit.jupiter.api.Assertions.assertTrue;

import com.sun.net.httpserver.HttpServer;
import java.io.IOException;
import java.math.BigDecimal;
import java.net.InetAddress;
import java.net.InetSocketAddress;
import java.nio.charset.StandardCharsets;
import java.time.Duration;
import java.util.ArrayList;
import java.util.List;
import java.util.concurrent.CountDownLatch;
import java.util.concurrent.TimeUnit;
import java.util.concurrent.atomic.AtomicInteger;
import org.junit.jupiter.api.AfterEach;
import org.junit.jupiter.api.BeforeEach;
import org.junit.jupiter.api.Test;
import tools.jackson.databind.json.JsonMapper;

/** K69: the voice guide's engine, Valhalla on the same machine, read into our own words (no sentence of its own is kept). */
class ValhallaTurnByTurnTest {
    private static final JsonMapper JSON = JsonMapper.builder().build();
    private static final GeoPoint CAR = at("3.866700", "11.516700"), CLIENT = at("3.870000", "11.516700"), ARRIVAL = at("3.889000", "11.506000");

    private static GeoPoint at(String lat, String lon) { return new GeoPoint(new BigDecimal(lat), new BigDecimal(lon)); }

    private HttpServer server;
    private final List<String> bodies = new ArrayList<>();
    private volatile int status = 200;
    private volatile String answer = "{}";
    private volatile CountDownLatch hold;

    @BeforeEach void start() throws IOException {
        server = HttpServer.create(new InetSocketAddress(InetAddress.getByName("127.0.0.1"), 0), 0);
        server.setExecutor(java.util.concurrent.Executors.newFixedThreadPool(4));
        server.createContext("/", exchange -> {
            synchronized (bodies) { bodies.add(exchange.getRequestMethod() + " " + exchange.getRequestURI() + " " + new String(exchange.getRequestBody().readAllBytes(), StandardCharsets.UTF_8)); }
            CountDownLatch wait = hold;
            if (wait != null) try { wait.await(5, TimeUnit.SECONDS); } catch (InterruptedException ignored) { Thread.currentThread().interrupt(); }
            byte[] bytes = answer.getBytes(StandardCharsets.UTF_8);
            exchange.sendResponseHeaders(status, bytes.length);
            exchange.getResponseBody().write(bytes);
            exchange.close();
        });
        server.start();
    }

    @AfterEach void stop() { server.stop(0); }

    private ValhallaTurnByTurn engine() { return new ValhallaTurnByTurn("http://127.0.0.1:" + server.getAddress().getPort(), Duration.ofSeconds(2)); }

    /** An encoded polyline with six decimals, as Valhalla gives its shape. */
    private static String encode6(GeoPoint... points) {
        StringBuilder out = new StringBuilder();
        long lastLat = 0, lastLon = 0;
        for (GeoPoint p : points) {
            long lat = p.latitude().movePointRight(6).longValueExact(), lon = p.longitude().movePointRight(6).longValueExact();
            for (long delta : new long[] { lat - lastLat, lon - lastLon }) {
                long v = delta < 0 ? ~(delta << 1) : delta << 1;
                while (v >= 0x20) { out.append((char) ((0x20 | (v & 0x1f)) + 63)); v >>= 5; }
                out.append((char) (v + 63));
            }
            lastLat = lat;
            lastLon = lon;
        }
        return out.toString();
    }

    private static String maneuver(int type, int begin, String street, String extra) {
        return "{\"type\":" + type + ",\"begin_shape_index\":" + begin + (street == null ? "" : ",\"street_names\":[" + JSON.writeValueAsString(street) + "]")
                + extra + ",\"instruction\":\"Tournez à droite.\",\"length\":0.2,\"time\":20}";
    }

    /** Two legs: the car to the client (depart, turn right, roundabout, its exit, the client), then to the arrival. */
    private static String twoLegs() {
        GeoPoint bend = at("3.868000", "11.516700"), ring = at("3.869000", "11.516700");
        String first = encode6(CAR, bend, ring, CLIENT), second = encode6(CLIENT, at("3.880000", "11.510000"), ARRIVAL);
        return "{\"trip\":{\"status\":0,\"summary\":{\"length\":3.1,\"time\":412.3},\"legs\":["
                + "{\"shape\":\"" + first.replace("\\", "\\\\") + "\",\"maneuvers\":["
                + maneuver(3, 0, "Avenue Ahidjo", "") + "," + maneuver(10, 1, "Rue Foch" + (char) 7 + "<b>", "") + ","
                + maneuver(26, 2, "Rue 1.874", ",\"roundabout_exit_count\":2") + "," + maneuver(27, 2, "Rue 1.874", "") + ","
                + maneuver(5, 3, null, "") + "]},"
                + "{\"shape\":\"" + second.replace("\\", "\\\\") + "\",\"maneuvers\":["
                + maneuver(1, 0, "Rue 1.874", "") + "," + maneuver(16, 1, "Boulevard du 20 Mai " + "x".repeat(80), "") + ","
                + maneuver(6, 2, null, "") + "]}]}}";
    }

    @Test void theRoadAndItsManoeuvresInOurOwnWords() throws Exception {
        answer = twoLegs();
        TurnByTurn.Guide guide = engine().guide(List.of(CAR, CLIENT, ARRIVAL));
        assertEquals(3100, guide.metres());
        assertEquals(413, guide.seconds());
        var kinds = guide.steps().stream().map(s -> s.kind() + (s.side() == null ? "" : "/" + s.side()) + (s.exit() == null ? "" : "#" + s.exit())).toList();
        assertEquals(List.of("depart/left", "turn/right", "roundabout#2", "stop/right", "slight/left", "arrive/left"), kinds,
                "the roundabout's exit and the second leg's start are not told again");
        assertEquals("Rue Fochb", guide.steps().get(1).street(), "no control character nor markup from the map");
        assertTrue(guide.steps().get(4).street().length() <= 60);
        assertEquals(CLIENT, guide.steps().get(3).at());
        assertEquals(ARRIVAL, guide.steps().get(5).at());
        // Metres along the road grow from one manoeuvre to the next: the phone reads how far each one is.
        long previous = -1;
        for (var s : guide.steps()) { assertTrue(s.along() >= previous, kinds.toString()); previous = s.along(); }
        assertEquals(0, guide.steps().getFirst().along());
        assertTrue(Math.abs(guide.steps().get(3).along() - CircleServiceArea.metres(CAR, CLIENT)) < 5, "the client is 367 m along: " + guide.steps().get(3).along());
        // The shape, in Google's five-decimal format the app already reads, passes by every stop.
        for (GeoPoint p : List.of(CAR, CLIENT, ARRIVAL)) assertTrue(Polylines.metresTo(guide.path(), p) < 2);
        String sent = bodies.getFirst();
        assertTrue(sent.startsWith("POST /route {"), sent);
        assertTrue(sent.contains("\"costing\":\"auto\"") && sent.contains("\"lat\":3.8667") && sent.contains("\"type\":\"break\""), sent);
        assertTrue(guide.toString().equals("Guide[REDACTED]") && guide.steps().getFirst().toString().equals("Step[REDACTED]"), "never a point in a log");
    }

    @Test void noRoadIsNullAndAnythingElseIsUnavailable() throws Exception {
        status = 400;
        for (int code : new int[] { 170, 171, 442 }) {
            answer = "{\"error_code\":" + code + ",\"error\":\"No suitable edges near location\",\"status_code\":400}";
            assertNull(engine().guide(List.of(CAR, ARRIVAL)), "code " + code);
        }
        for (String broken : List.of("{\"error_code\":154,\"status_code\":400}", "not json", "{}")) {
            answer = broken;
            assertThrows(RouteDistanceProvider.RouteUnavailableException.class, () -> engine().guide(List.of(CAR, ARRIVAL)), broken);
        }
        status = 500;
        answer = "{}";
        assertThrows(RouteDistanceProvider.RouteUnavailableException.class, () -> engine().guide(List.of(CAR, ARRIVAL)));
        status = 200;
        for (String odd : List.of("{\"trip\":{\"status\":0,\"summary\":{\"length\":1,\"time\":1},\"legs\":[]}}",
                "{\"trip\":{\"status\":0,\"summary\":{\"length\":-1,\"time\":1},\"legs\":[{\"shape\":\"??\",\"maneuvers\":[]}]}}",
                "{\"trip\":{\"status\":0,\"summary\":{\"length\":1,\"time\":1},\"legs\":[{\"shape\":\"" + encode6(CAR, ARRIVAL).replace("\\", "\\\\") + "\",\"maneuvers\":[" + maneuver(10, 9, null, "") + "]}]}}",
                "{\"trip\":{\"status\":0,\"summary\":{\"length\":1,\"time\":1},\"legs\":[{\"shape\":\"_\",\"maneuvers\":[" + maneuver(1, 0, null, "") + "]}]}}")) {
            answer = odd;
            assertThrows(RouteDistanceProvider.RouteUnavailableException.class, () -> engine().guide(List.of(CAR, ARRIVAL)), odd);
        }
        answer = "{\"x\":\"" + "y".repeat(4 * 1024 * 1024) + "\"}";
        assertThrows(RouteDistanceProvider.RouteUnavailableException.class, () -> engine().guide(List.of(CAR, ARRIVAL)), "too big to be a road");
    }

    @Test void anEngineThatIsDownOrSlowIsUnavailableNeverAWait() throws Exception {
        int port = server.getAddress().getPort();
        server.stop(0);
        assertThrows(RouteDistanceProvider.RouteUnavailableException.class,
                () -> new ValhallaTurnByTurn("http://127.0.0.1:" + port, Duration.ofSeconds(1)).guide(List.of(CAR, ARRIVAL)));
        start();
        hold = new CountDownLatch(1);
        long began = System.nanoTime();
        assertThrows(RouteDistanceProvider.RouteUnavailableException.class,
                () -> new ValhallaTurnByTurn("http://127.0.0.1:" + server.getAddress().getPort(), Duration.ofMillis(300)).guide(List.of(CAR, ARRIVAL)));
        assertTrue(System.nanoTime() - began < 3_000_000_000L);
        hold.countDown();
    }

    // Security review, 18 December 2026: the request's own timeout ends with the headers.
    @Test void anEngineThatStallsAfterItsHeadersIsCutAtTheSameDeadline() throws Exception {
        CountDownLatch never = new CountDownLatch(1);
        server.createContext("/route", exchange -> {
            exchange.getRequestBody().readAllBytes();
            exchange.sendResponseHeaders(200, 0);
            exchange.getResponseBody().write("{\"trip\":".getBytes(StandardCharsets.UTF_8));
            exchange.getResponseBody().flush();
            try { never.await(10, TimeUnit.SECONDS); } catch (InterruptedException ignored) { Thread.currentThread().interrupt(); }
            exchange.close();
        });
        var engine = new ValhallaTurnByTurn("http://127.0.0.1:" + server.getAddress().getPort(), Duration.ofMillis(500));
        for (int i = 0; i <= ValhallaTurnByTurn.AT_ONCE; i++) {
            long began = System.nanoTime();
            assertThrows(RouteDistanceProvider.RouteUnavailableException.class, () -> engine.guide(List.of(CAR, ARRIVAL)));
            assertTrue(System.nanoTime() - began < 2_000_000_000L, "cut at the deadline, and its turn given back");
        }
        never.countDown();
    }

    @Test void twoQuestionsAtATimeTheThirdWaitsThenGivesUp() throws Exception {
        answer = twoLegs();
        hold = new CountDownLatch(1);
        var engine = new ValhallaTurnByTurn("http://127.0.0.1:" + server.getAddress().getPort(), Duration.ofSeconds(8));
        AtomicInteger done = new AtomicInteger();
        List<Thread> busy = new ArrayList<>();
        for (int i = 0; i < ValhallaTurnByTurn.AT_ONCE; i++) {
            Thread t = new Thread(() -> { try { engine.guide(List.of(CAR, CLIENT, ARRIVAL)); done.incrementAndGet(); } catch (Exception ignored) { } });
            t.start();
            busy.add(t);
        }
        Thread.sleep(300);
        long began = System.nanoTime();
        assertThrows(RouteDistanceProvider.RouteUnavailableException.class, () -> engine.guide(List.of(CAR, CLIENT, ARRIVAL)));
        assertTrue(System.nanoTime() - began >= 2_500_000_000L, "it waited for a free turn first");
        hold.countDown();
        for (Thread t : busy) t.join(5_000);
        assertEquals(ValhallaTurnByTurn.AT_ONCE, done.get());
        assertEquals(ValhallaTurnByTurn.AT_ONCE, bodies.size(), "the third never reached the engine");
    }

    @Test void onlyAnEngineOnThisMachine() {
        for (String bad : List.of("https://127.0.0.1:8002", "http://valhalla.example.com:8002", "http://10.0.0.5:8002", "http://127.0.0.1",
                "http://127.0.0.1:8002/route", "http://user@127.0.0.1:8002", "http://127.0.0.1:8002?x=1", "", "nonsense")) {
            assertEquals("GUIDE_CONFIGURATION", assertThrows(IllegalArgumentException.class, () -> new ValhallaTurnByTurn(bad)).getMessage(), bad);
        }
        new ValhallaTurnByTurn("http://localhost:8002");
        new ValhallaTurnByTurn("http://127.0.0.1:8002/");
        assertThrows(IllegalArgumentException.class, () -> new ValhallaTurnByTurn("http://127.0.0.1:8002").guide(List.of(CAR)));
    }

    /** Founder, 19 December 2026 (« Notre moteur »): the lines of the driver's map, the shape alone, never a manoeuvre asked. */
    @Test void theLinesOfTheDriversMapAreOurEnginesShapeAlone() throws Exception {
        answer = twoLegs();
        ValhallaTurnByTurn engine = engine();
        String path = engine.encodedPath(List.of(CAR, CLIENT, ARRIVAL));
        assertTrue(Polylines.valid(path), path);
        for (GeoPoint p : List.of(CAR, at("3.868000", "11.516700"), CLIENT, at("3.880000", "11.510000"), ARRIVAL)) {
            assertTrue(Polylines.metresTo(path, p) < 2, "both legs joined, every point kept");
        }
        String sent = bodies.getFirst();
        assertTrue(sent.contains("\"directions_type\":\"none\"") && !sent.contains("language"), sent);
        assertTrue(engine.spare(), "our engine costs nothing: drawing again never takes from the prices");
        status = 400;
        answer = "{\"error_code\":442,\"status_code\":400}";
        assertNull(engine.encodedPath(List.of(CAR, ARRIVAL)), "no road: no line");
        status = 500;
        assertThrows(RouteDistanceProvider.RouteUnavailableException.class, () -> engine.encodedPath(List.of(CAR, ARRIVAL)));
        for (List<GeoPoint> bad : List.of(List.of(CAR), java.util.Collections.nCopies(13, CAR))) {
            assertThrows(IllegalArgumentException.class, () -> engine.encodedPath(bad), "at most the 12 stops the map asks for");
        }
        // A very long road stays light enough to send: one point in n, the start and the end kept.
        GeoPoint[] many = new GeoPoint[4_000];
        for (int i = 0; i < many.length; i++) many[i] = at(new BigDecimal("3.800000").add(BigDecimal.valueOf(i, 5)).toPlainString(), "11.500000");
        status = 200;
        answer = "{\"trip\":{\"status\":0,\"summary\":{\"length\":44,\"time\":3000},\"legs\":[{\"shape\":\"" + encode6(many).replace("\\", "\\\\") + "\"}]}}";
        String light = engine.encodedPath(List.of(many[0], many[many.length - 1]));
        assertTrue(Polylines.valid(light) && light.length() < 20_000, "length " + light.length());
        assertTrue(Polylines.metresTo(light, many[0]) < 1 && Polylines.metresTo(light, many[many.length - 1]) < 1);
    }

    @Test void theShapeOfValhallaIsReadExactly() throws Exception {
        var points = ValhallaTurnByTurn.decode6(encode6(CAR, at("-3.123456", "-11.654321"), ARRIVAL));
        assertEquals(List.of(CAR, at("-3.123456", "-11.654321"), ARRIVAL), points);
        assertThrows(RouteDistanceProvider.RouteUnavailableException.class, () -> ValhallaTurnByTurn.decode6("\u0001\u0002"));
    }
}
