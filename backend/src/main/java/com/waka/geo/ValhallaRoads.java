package com.waka.geo;

import java.io.IOException;
import java.io.InputStream;
import java.io.UncheckedIOException;
import java.math.BigDecimal;
import java.net.URI;
import java.net.http.HttpClient;
import java.net.http.HttpRequest;
import java.net.http.HttpResponse;
import java.nio.charset.StandardCharsets;
import java.time.Duration;
import java.util.ArrayList;
import java.util.List;
import java.util.Objects;
import java.util.Set;
import java.util.concurrent.CompletableFuture;
import java.util.concurrent.ExecutionException;
import java.util.concurrent.ExecutorService;
import java.util.concurrent.Executors;
import java.util.concurrent.Semaphore;
import java.util.concurrent.TimeUnit;
import java.util.concurrent.TimeoutException;
import tools.jackson.core.JacksonException;
import tools.jackson.databind.JsonNode;
import tools.jackson.databind.json.JsonMapper;
import tools.jackson.databind.node.ArrayNode;
import tools.jackson.databind.node.ObjectNode;

/**
 * Founder, 20 December 2026 (« Notre moteur »): the roads of the Ouimoon map, measured by our own engine (Valhalla, MIT
 * licence, tiles built from OpenStreetMap, ODbL) on the same machine as the server: the length for the prices, the time
 * for the pickups, the shape for the lines. Free, no account, no allowance, and no call leaves the machine: only an
 * engine at {@code 127.0.0.1} or {@code localhost} is accepted. Never logged: neither the points nor the answers.
 * At most {@link #AT_ONCE} questions at a time, so that a burst never takes the machine from the rest; a question that
 * waits more than 3 seconds for its turn is "unavailable", never guessed.
 */
public final class ValhallaRoads implements RoadProvider {
    /** Lengths without manoeuvres are light: eight at a time stay well inside the engine's two threads' queue. */
    static final int AT_ONCE = 8;
    private static final int MAX_RESPONSE = 4 * 1024 * 1024, MAX_STOPS = 12, MAX_PATH_POINTS = 1_500;
    /** No road joins the points: far from any road (171), pieces of map not joined (170), no path (442). */
    private static final Set<Integer> NO_ROAD = Set.of(170, 171, 442);
    /** The witness trip, Akwa to Bonapriso in Douala: our engine answers when it measures it. */
    private static final GeoPoint AKWA = new GeoPoint(new BigDecimal("4.050000"), new BigDecimal("9.700000")),
            BONAPRISO = new GeoPoint(new BigDecimal("4.030000"), new BigDecimal("9.695000"));
    private static final Duration WITNESS_WAIT = Duration.ofSeconds(3);
    private static final JsonMapper JSON = JsonMapper.builder().build();
    /** Reads the engine's answers, never more at a time than the turns given to the engine. */
    private static final ExecutorService READERS = Executors.newFixedThreadPool(AT_ONCE,
            Thread.ofPlatform().daemon().name("roads-reader-", 0).factory());

    private final HttpClient http;
    private final URI route;
    private final Duration wait;
    private final Semaphore turns = new Semaphore(AT_ONCE, true);

    /**
     * Founder, 20 December 2026 (« Corriger puis mettre en ligne »): on 100 trips in Douala and Yaoundé the engine counted
     * 40 to 47 km/h in town where Google counts 21 to 23 (our times: median x0.505), and on 12 voyages between towns x0.545.
     * Its times are doubled, never its lengths: the waits shown and the drivers' reach follow Google's.
     */
    public static final double CITY_TIME_FACTOR = 2.0;

    /** {@code base}: the engine's address, such as {@code http://127.0.0.1:8002}. */
    public ValhallaRoads(String base) { this(base, Duration.ofSeconds(6)); }

    ValhallaRoads(String base, Duration wait) {
        URI uri;
        try { uri = base == null ? null : URI.create(base.strip()); } catch (IllegalArgumentException bad) { uri = null; }
        if (uri == null || !"http".equals(uri.getScheme()) || !Set.of("127.0.0.1", "localhost").contains(uri.getHost())
                || uri.getPort() < 1 || uri.getUserInfo() != null || uri.getQuery() != null || uri.getFragment() != null
                || !(uri.getPath() == null || uri.getPath().isEmpty() || uri.getPath().equals("/"))) {
            throw new IllegalArgumentException("ROUTE_ENGINE_CONFIGURATION");
        }
        this.route = URI.create("http://" + uri.getHost() + ":" + uri.getPort() + "/route");
        this.wait = Objects.requireNonNull(wait);
        this.http = HttpClient.newBuilder().connectTimeout(Duration.ofSeconds(2)).followRedirects(HttpClient.Redirect.NEVER)
                .version(HttpClient.Version.HTTP_1_1).build();
    }

    @Override
    public BigDecimal roadDistanceMetres(GeoPoint origin, GeoPoint destination) throws RouteUnavailableException {
        RoadRoute route = roadRoute(origin, destination);
        return route == null ? null : route.metres();
    }

    @Override
    public RoadRoute roadRoute(GeoPoint origin, GeoPoint destination) throws RouteUnavailableException {
        Road road = road(origin, destination);
        return road == null ? null : new RoadRoute(BigDecimal.valueOf(road.metres()), road.path(), road.seconds());
    }

    @Override
    public Integer pickupSeconds(GeoPoint driver, GeoPoint pickup) throws RouteUnavailableException {
        Road road = road(driver, pickup);
        return road == null ? null : road.seconds();
    }

    @Override
    public Road road(GeoPoint from, GeoPoint to) throws RouteUnavailableException {
        return measure(List.of(Objects.requireNonNull(from), Objects.requireNonNull(to)), wait);
    }

    /** The shape of the road through these stops, in the five-decimal format the maps read; {@code null} without a road. */
    @Override
    public String encodedPath(List<GeoPoint> stops) throws RouteUnavailableException {
        Road road = measure(stops, wait);
        return road == null ? null : road.path();
    }

    @Override public Tour tour(List<GeoPoint> stops) throws RouteUnavailableException {
        List<List<GeoPoint>> legs = new ArrayList<>();
        Road road = measure(stops, wait, legs);
        if (road == null) return Tour.EMPTY;
        return new Tour(road.path(), legs.size() == stops.size() - 1 ? legs : List.of());
    }

    /** Ours and free: drawing again never takes from the prices. */
    @Override public boolean spare() { return true; }

    /** Whether the engine measures the witness trip within 3 seconds: before a switch to the Ouimoon map, and for monitoring. */
    public boolean answers() {
        try {
            Road road = measure(List.of(AKWA, BONAPRISO), WITNESS_WAIT.compareTo(wait) < 0 ? WITNESS_WAIT : wait);
            return road != null && road.metres() > 0;
        } catch (RouteUnavailableException down) {
            return false;
        }
    }

    private Road measure(List<GeoPoint> stops, Duration within) throws RouteUnavailableException {
        return measure(stops, within, null);
    }

    private Road measure(List<GeoPoint> stops, Duration within, List<List<GeoPoint>> sections) throws RouteUnavailableException {
        if (stops == null || stops.size() < 2 || stops.size() > MAX_STOPS || stops.stream().anyMatch(Objects::isNull)) {
            throw new IllegalArgumentException("INVALID_POINT");
        }
        boolean mine;
        try { mine = turns.tryAcquire(3, TimeUnit.SECONDS); }
        catch (InterruptedException stop) { Thread.currentThread().interrupt(); throw new RouteUnavailableException(); }
        if (!mine) throw new RouteUnavailableException();
        try {
            return read(ask(stops, within), sections);
        } finally {
            turns.release();
        }
    }

    private JsonNode ask(List<GeoPoint> stops, Duration within) throws RouteUnavailableException {
        ObjectNode body = JSON.createObjectNode();
        ArrayNode locations = body.putArray("locations");
        for (GeoPoint p : stops) locations.addObject().put("lat", p.latitude()).put("lon", p.longitude()).put("type", "break");
        body.put("costing", "auto");
        body.putObject("directions_options").put("directions_type", "none");
        HttpRequest request = HttpRequest.newBuilder(route).timeout(within).header("Content-Type", "application/json")
                .POST(HttpRequest.BodyPublishers.ofString(body.toString(), StandardCharsets.UTF_8)).build();
        long deadline = System.nanoTime() + within.toNanos();
        try {
            HttpResponse<InputStream> response = http.send(request, HttpResponse.BodyHandlers.ofInputStream());
            byte[] bytes;
            // The request's timeout ends with the headers: an engine that stalls after them is cut at the same deadline.
            try (InputStream in = response.body()) {
                CompletableFuture<byte[]> reading = CompletableFuture.supplyAsync(() -> {
                    try { return in.readNBytes(MAX_RESPONSE + 1); } catch (IOException broken) { throw new UncheckedIOException(broken); }
                }, READERS);
                try {
                    bytes = reading.get(Math.max(1, deadline - System.nanoTime()), TimeUnit.NANOSECONDS);
                } catch (TimeoutException | ExecutionException late) {
                    reading.cancel(true);
                    throw new RouteUnavailableException();
                }
            }
            if (bytes.length > MAX_RESPONSE) throw new RouteUnavailableException();
            JsonNode json = JSON.readTree(bytes);
            if (response.statusCode() == 200) return json;
            if (response.statusCode() == 400 && json.path("error_code").isInt() && NO_ROAD.contains(json.path("error_code").asInt())) return null;
            throw new RouteUnavailableException();
        } catch (IOException | JacksonException unreachable) {
            throw new RouteUnavailableException();
        } catch (InterruptedException stop) {
            Thread.currentThread().interrupt();
            throw new RouteUnavailableException();
        }
    }

    /** The engine's answer into a road; anything out of its usual shape is "unavailable", never half a road. */
    static Road read(JsonNode json) throws RouteUnavailableException {
        return read(json, null);
    }

    static Road read(JsonNode json, List<List<GeoPoint>> sections) throws RouteUnavailableException {
        if (json == null) return null;
        JsonNode trip = json.path("trip"), legs = trip.path("legs"), summary = trip.path("summary");
        if (trip.path("status").asInt(-1) != 0 || !legs.isArray() || legs.isEmpty() || legs.size() >= MAX_STOPS
                || !summary.path("length").isNumber() || !summary.path("time").isNumber()) {
            throw new RouteUnavailableException();
        }
        double km = summary.path("length").asDouble(), seconds = summary.path("time").asDouble();
        if (!(km >= 0 && km <= 2_000 && seconds >= 0 && seconds <= 200_000)) throw new RouteUnavailableException();
        List<GeoPoint> shape = new ArrayList<>();
        List<Integer> ends = new ArrayList<>();
        for (JsonNode leg : legs) {
            if (!leg.path("shape").isString()) throw new RouteUnavailableException();
            List<GeoPoint> points = decode6(leg.path("shape").asString());
            if (points.isEmpty()) throw new RouteUnavailableException();
            // Each leg starts where the previous one ended: that point is kept once.
            shape.addAll(shape.isEmpty() ? points : points.subList(1, points.size()));
            if (sections != null) ends.add(shape.size() - 1);
        }
        if (shape.size() < 2) throw new RouteUnavailableException();
        if (shape.size() > MAX_PATH_POINTS) {
            // Preserve each break in the driver's overview, even on a long route.
            int budget = MAX_PATH_POINTS - ends.size();
            int every = (shape.size() + budget - 1) / budget;
            List<GeoPoint> kept = new ArrayList<>();
            int next = 0;
            for (int i = 0; i < shape.size(); i++) {
                if (i % every == 0 || i == shape.size() - 1 || (next < ends.size() && ends.get(next) == i)) kept.add(shape.get(i));
                while (next < ends.size() && ends.get(next) == i) ends.set(next++, kept.size() - 1);
            }
            shape = kept;
        }
        int start = 0;
        for (int end : ends) {
            sections.add(List.copyOf(shape.subList(start, end + 1)));
            start = end;
        }
        return new Road(Math.round(km * 1000), (int) Math.round(seconds * CITY_TIME_FACTOR), Polylines.encode(shape));
    }

    /** Valhalla's six-decimal polyline into points; a broken one is "unavailable". */
    static List<GeoPoint> decode6(String encoded) throws RouteUnavailableException {
        List<GeoPoint> points = new ArrayList<>();
        int i = 0;
        long lat = 0, lon = 0;
        try {
            while (i < encoded.length()) {
                long[] next = new long[2];
                for (int k = 0; k < 2; k++) {
                    long result = 0;
                    int shift = 0, b;
                    do {
                        b = encoded.charAt(i++) - 63;
                        if (b < 0 || b > 63 || shift > 35) throw new RouteUnavailableException();
                        result |= (long) (b & 0x1f) << shift;
                        shift += 5;
                    } while (b >= 0x20);
                    next[k] = (result & 1) != 0 ? ~(result >> 1) : result >> 1;
                }
                lat += next[0];
                lon += next[1];
                points.add(new GeoPoint(BigDecimal.valueOf(lat, 6), BigDecimal.valueOf(lon, 6)));
                if (points.size() > 200_000) throw new RouteUnavailableException();
            }
        } catch (StringIndexOutOfBoundsException | IllegalArgumentException broken) {
            throw new RouteUnavailableException();
        }
        return points;
    }

    @Override public String toString() { return "ValhallaRoads[REDACTED]"; }
}
