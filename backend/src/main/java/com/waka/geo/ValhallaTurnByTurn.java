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
import java.util.concurrent.Semaphore;
import java.util.concurrent.TimeUnit;
import java.util.concurrent.TimeoutException;
import tools.jackson.core.JacksonException;
import tools.jackson.databind.JsonNode;
import tools.jackson.databind.json.JsonMapper;
import tools.jackson.databind.node.ArrayNode;
import tools.jackson.databind.node.ObjectNode;

/**
 * {@link TurnByTurn} by Valhalla (MIT licence), running on the same machine as the server with tiles built from
 * OpenStreetMap (ODbL): free, no account, no allowance. Only an engine on this machine is accepted ({@code 127.0.0.1} or
 * {@code localhost}); the points go nowhere else. Never logged: neither the points nor what the engine answers.
 * At most {@link #AT_ONCE} questions at a time, so that a burst of drivers never takes the machine from the rest.
 * Since 19 December 2026 it also draws every line of the driver's map (founder: « Notre moteur »), which is no longer
 * Google's: Google's roads may only be shown on a Google map (its terms, 3.2.3).
 */
public final class ValhallaTurnByTurn implements TurnByTurn, RoutePathProvider {
    /** What one machine of the size of ouimoon.com's gives without slowing the rest (measured on 18 December 2026). */
    static final int AT_ONCE = 2;
    private static final int MAX_RESPONSE = 4 * 1024 * 1024, MAX_STREET = 60, MAX_POINTS = 3_000;
    /** A drawn line: the driver's map asks for at most 12 stops (DriverRoads); 1 500 points stay well under 20 000 characters. */
    private static final int MAX_PATH_STOPS = 12, MAX_PATH_POINTS = 1_500;
    /** No road joins the points: locations far from any road (171), in pieces of map not joined (170), no path (442). */
    private static final Set<Integer> NO_ROAD = Set.of(170, 171, 442);
    private static final JsonMapper JSON = JsonMapper.builder().build();

    private final HttpClient http;
    private final URI route;
    private final Duration wait;
    private final Semaphore turns = new Semaphore(AT_ONCE, true);
    /** Reads the engine's answers, never more at a time than the turns given to the engine. */
    private static final java.util.concurrent.ExecutorService READERS = java.util.concurrent.Executors.newFixedThreadPool(AT_ONCE,
            Thread.ofPlatform().daemon().name("guide-reader-", 0).factory());

    /** {@code base}: the engine's address, such as {@code http://127.0.0.1:8002}. */
    public ValhallaTurnByTurn(String base) { this(base, Duration.ofSeconds(8)); }

    ValhallaTurnByTurn(String base, Duration wait) {
        URI uri;
        try { uri = base == null ? null : URI.create(base.strip()); } catch (IllegalArgumentException bad) { uri = null; }
        if (uri == null || !"http".equals(uri.getScheme()) || !Set.of("127.0.0.1", "localhost").contains(uri.getHost())
                || uri.getPort() < 1 || uri.getUserInfo() != null || uri.getQuery() != null || uri.getFragment() != null
                || !(uri.getPath() == null || uri.getPath().isEmpty() || uri.getPath().equals("/"))) {
            throw new IllegalArgumentException("GUIDE_CONFIGURATION");
        }
        this.route = URI.create("http://" + uri.getHost() + ":" + uri.getPort() + "/route");
        this.wait = Objects.requireNonNull(wait);
        this.http = HttpClient.newBuilder().connectTimeout(Duration.ofSeconds(2)).followRedirects(HttpClient.Redirect.NEVER)
                .version(HttpClient.Version.HTTP_1_1).build();
    }

    @Override
    public Guide guide(List<GeoPoint> stops) throws RouteDistanceProvider.RouteUnavailableException {
        if (stops == null || stops.size() < 2 || stops.size() > 5 || stops.stream().anyMatch(Objects::isNull)) {
            throw new IllegalArgumentException("INVALID_POINT");
        }
        boolean mine;
        try { mine = turns.tryAcquire(3, TimeUnit.SECONDS); }
        catch (InterruptedException stop) { Thread.currentThread().interrupt(); throw new RouteDistanceProvider.RouteUnavailableException(); }
        if (!mine) throw new RouteDistanceProvider.RouteUnavailableException();
        try {
            return read(ask(stops));
        } finally {
            turns.release();
        }
    }

    /**
     * The shape alone of the road through these stops (no manoeuvre), in Google's five-decimal format the map reads;
     * {@code null} when no road joins them. For the lines of the driver's map: the way to his own direction, the possible
     * clients, the ride.
     */
    @Override
    public String encodedPath(List<GeoPoint> stops) throws RouteDistanceProvider.RouteUnavailableException {
        if (stops == null || stops.size() < 2 || stops.size() > MAX_PATH_STOPS || stops.stream().anyMatch(Objects::isNull)) {
            throw new IllegalArgumentException("INVALID_POINT");
        }
        boolean mine;
        try { mine = turns.tryAcquire(3, TimeUnit.SECONDS); }
        catch (InterruptedException stop) { Thread.currentThread().interrupt(); throw new RouteDistanceProvider.RouteUnavailableException(); }
        if (!mine) throw new RouteDistanceProvider.RouteUnavailableException();
        try {
            return shape(ask(stops, false));
        } finally {
            turns.release();
        }
    }

    /** The engine is ours and free: drawing again for a driver who took another road never takes from the prices. */
    @Override public boolean spare() { return true; }

    /** The legs' shapes joined end to end, lighter past {@link #MAX_PATH_POINTS}; anything unusual is "unavailable". */
    static String shape(JsonNode json) throws RouteDistanceProvider.RouteUnavailableException {
        if (json == null) return null;
        JsonNode trip = json.path("trip"), legs = trip.path("legs");
        if (trip.path("status").asInt(-1) != 0 || !legs.isArray() || legs.isEmpty() || legs.size() >= MAX_PATH_STOPS) {
            throw new RouteDistanceProvider.RouteUnavailableException();
        }
        List<GeoPoint> shape = new ArrayList<>();
        for (JsonNode leg : legs) {
            if (!leg.path("shape").isString()) throw new RouteDistanceProvider.RouteUnavailableException();
            List<GeoPoint> points = decode6(leg.path("shape").asString());
            shape.addAll(shape.isEmpty() ? points : points.subList(1, points.size()));
        }
        if (shape.size() > MAX_PATH_POINTS) {
            int every = (shape.size() + MAX_PATH_POINTS - 1) / MAX_PATH_POINTS;
            List<GeoPoint> kept = new ArrayList<>();
            for (int i = 0; i < shape.size(); i++) if (i % every == 0 || i == shape.size() - 1) kept.add(shape.get(i));
            shape = kept;
        }
        return Polylines.encode(shape);
    }

    private JsonNode ask(List<GeoPoint> stops) throws RouteDistanceProvider.RouteUnavailableException { return ask(stops, true); }

    private JsonNode ask(List<GeoPoint> stops, boolean manoeuvres) throws RouteDistanceProvider.RouteUnavailableException {
        ObjectNode body = JSON.createObjectNode();
        ArrayNode locations = body.putArray("locations");
        for (GeoPoint p : stops) locations.addObject().put("lat", p.latitude()).put("lon", p.longitude()).put("type", "break");
        body.put("costing", "auto");
        // The words are the app's: only the manoeuvres are read. Kilometres for the lengths. A drawn line needs none.
        if (manoeuvres) body.putObject("directions_options").put("units", "kilometers").put("language", "fr-FR");
        else body.putObject("directions_options").put("directions_type", "none");
        HttpRequest request = HttpRequest.newBuilder(route).timeout(wait).header("Content-Type", "application/json")
                .POST(HttpRequest.BodyPublishers.ofString(body.toString(), StandardCharsets.UTF_8)).build();
        long deadline = System.nanoTime() + wait.toNanos();
        try {
            HttpResponse<InputStream> response = http.send(request, HttpResponse.BodyHandlers.ofInputStream());
            byte[] bytes;
            // The request's timeout ends with the headers: an engine that stalls after them is cut at the same deadline,
            // or it would hold one of the two turns for ever (security review, 18 December 2026).
            try (InputStream in = response.body()) {
                CompletableFuture<byte[]> reading = CompletableFuture.supplyAsync(() -> {
                    try { return in.readNBytes(MAX_RESPONSE + 1); } catch (IOException broken) { throw new UncheckedIOException(broken); }
                }, READERS);
                try {
                    bytes = reading.get(Math.max(1, deadline - System.nanoTime()), TimeUnit.NANOSECONDS);
                } catch (TimeoutException | ExecutionException late) {
                    reading.cancel(true);
                    throw new RouteDistanceProvider.RouteUnavailableException();
                }
            }
            if (bytes.length > MAX_RESPONSE) throw new RouteDistanceProvider.RouteUnavailableException();
            JsonNode json = JSON.readTree(bytes);
            if (response.statusCode() == 200) return json;
            if (response.statusCode() == 400 && json.path("error_code").isInt() && NO_ROAD.contains(json.path("error_code").asInt())) return null;
            throw new RouteDistanceProvider.RouteUnavailableException();
        } catch (IOException | JacksonException unreachable) {
            throw new RouteDistanceProvider.RouteUnavailableException();
        } catch (InterruptedException stop) {
            Thread.currentThread().interrupt();
            throw new RouteDistanceProvider.RouteUnavailableException();
        }
    }

    /** Valhalla's answer into ours; anything out of its usual shape is "unavailable", never half a road. */
    static Guide read(JsonNode json) throws RouteDistanceProvider.RouteUnavailableException {
        if (json == null) return null;
        JsonNode trip = json.path("trip"), legs = trip.path("legs"), summary = trip.path("summary");
        if (trip.path("status").asInt(-1) != 0 || !legs.isArray() || legs.isEmpty() || legs.size() > 4
                || !summary.path("length").isNumber() || !summary.path("time").isNumber()) {
            throw new RouteDistanceProvider.RouteUnavailableException();
        }
        double km = summary.path("length").asDouble(), seconds = summary.path("time").asDouble();
        if (!(km >= 0 && km <= 2_000 && seconds >= 0 && seconds <= 200_000)) throw new RouteDistanceProvider.RouteUnavailableException();
        List<GeoPoint> shape = new ArrayList<>();
        List<Double> along = new ArrayList<>();
        List<Step> steps = new ArrayList<>();
        for (int l = 0; l < legs.size(); l++) {
            JsonNode leg = legs.get(l), maneuvers = leg.path("maneuvers");
            if (!leg.path("shape").isString() || !maneuvers.isArray() || maneuvers.isEmpty()) throw new RouteDistanceProvider.RouteUnavailableException();
            List<GeoPoint> points = decode6(leg.path("shape").asString());
            // Each leg starts where the previous one ended: that point is kept once.
            int offset = shape.isEmpty() ? 0 : shape.size() - 1;
            for (int i = shape.isEmpty() ? 0 : 1; i < points.size(); i++) {
                double before = along.isEmpty() ? 0 : along.getLast() + CircleServiceArea.metres(shape.getLast(), points.get(i));
                shape.add(points.get(i));
                along.add(before);
            }
            boolean last = l == legs.size() - 1;
            for (JsonNode m : maneuvers) {
                int begin = m.path("begin_shape_index").asInt(-1);
                if (begin < 0 || begin >= points.size() || !m.path("type").isInt()) throw new RouteDistanceProvider.RouteUnavailableException();
                // The next leg starts where this one ended: its own start is no manoeuvre to tell.
                if (l > 0 && isStart(m.path("type").asInt())) continue;
                Step step = step(m, shape.get(offset + begin), Math.round(along.get(offset + begin)), last);
                if (step != null) steps.add(step);
            }
        }
        if (shape.size() < 2 || steps.isEmpty()) throw new RouteDistanceProvider.RouteUnavailableException();
        return new Guide(Math.round(km * 1000), (int) Math.ceil(seconds), Polylines.encode(lighter(shape, steps)), steps);
    }

    private static boolean isStart(int type) { return type >= 1 && type <= 3; }

    /**
     * Valhalla's manoeuvre types (valhalla/proto/directions.proto) in our words; null for what is not told (leaving a
     * roundabout, which entering it already said; elevators, stairs and transit, which a car never takes).
     */
    static Step step(JsonNode m, GeoPoint at, long along, boolean lastLeg) {
        int type = m.path("type").asInt();
        String kind, side = null;
        Integer exit = null;
        switch (type) {
            case 1 -> kind = "depart";
            case 2 -> { kind = "depart"; side = "right"; }
            case 3 -> { kind = "depart"; side = "left"; }
            case 4, 5, 6 -> { kind = lastLeg ? "arrive" : "stop"; side = type == 5 ? "right" : type == 6 ? "left" : null; }
            case 7, 8 -> kind = "continue";
            case 9, 16 -> { kind = "slight"; side = type == 9 ? "right" : "left"; }
            case 10, 15 -> { kind = "turn"; side = type == 10 ? "right" : "left"; }
            case 11, 14 -> { kind = "sharp"; side = type == 11 ? "right" : "left"; }
            case 12, 13 -> { kind = "uturn"; side = type == 12 ? "right" : "left"; }
            case 17, 18, 19 -> { kind = "ramp"; side = type == 18 ? "right" : type == 19 ? "left" : "straight"; }
            case 20, 21 -> { kind = "exit"; side = type == 20 ? "right" : "left"; }
            case 22, 23, 24 -> { kind = "keep"; side = type == 23 ? "right" : type == 24 ? "left" : "straight"; }
            case 25, 37, 38 -> { kind = "merge"; side = type == 37 ? "right" : type == 38 ? "left" : null; }
            case 26 -> {
                kind = "roundabout";
                int count = m.path("roundabout_exit_count").asInt(0);
                exit = count >= 1 && count <= 12 ? count : null;
            }
            case 28 -> kind = "ferry";
            default -> { return null; }
        }
        return new Step(kind, side, exit, street(m), at, along);
    }

    /** The first name of the road taken, printable and short; the map's own spelling. */
    private static String street(JsonNode m) {
        JsonNode names = m.path("street_names");
        if (!names.isArray() || names.isEmpty() || !names.get(0).isString()) return null;
        String name = names.get(0).asString().replaceAll("[\\p{Cntrl}\\p{Cf}<>]", "").strip();
        if (name.isEmpty()) return null;
        return name.length() <= MAX_STREET ? name : name.substring(0, MAX_STREET).strip();
    }

    /** A very long road keeps every manoeuvre point and one point in n of the rest: the path stays light to send. */
    private static List<GeoPoint> lighter(List<GeoPoint> shape, List<Step> steps) {
        if (shape.size() <= MAX_POINTS) return shape;
        int every = (shape.size() + MAX_POINTS - 1) / MAX_POINTS;
        Set<GeoPoint> kept = new java.util.HashSet<>();
        for (Step s : steps) kept.add(s.at());
        List<GeoPoint> out = new ArrayList<>();
        for (int i = 0; i < shape.size(); i++) {
            if (i % every == 0 || i == shape.size() - 1 || kept.contains(shape.get(i))) out.add(shape.get(i));
        }
        return out;
    }

    /** Valhalla's shape: an encoded polyline with six decimals. */
    static List<GeoPoint> decode6(String encoded) throws RouteDistanceProvider.RouteUnavailableException {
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
                        if (b < 0 || b > 63 || shift > 35) throw new RouteDistanceProvider.RouteUnavailableException();
                        result |= (long) (b & 0x1f) << shift;
                        shift += 5;
                    } while (b >= 0x20);
                    next[k] = (result & 1) != 0 ? ~(result >> 1) : result >> 1;
                }
                lat += next[0];
                lon += next[1];
                points.add(new GeoPoint(BigDecimal.valueOf(lat, 6), BigDecimal.valueOf(lon, 6)));
                if (points.size() > 200_000) throw new RouteDistanceProvider.RouteUnavailableException();
            }
        } catch (StringIndexOutOfBoundsException | IllegalArgumentException broken) {
            throw new RouteDistanceProvider.RouteUnavailableException();
        }
        if (points.size() < 2) throw new RouteDistanceProvider.RouteUnavailableException();
        return points;
    }
}
