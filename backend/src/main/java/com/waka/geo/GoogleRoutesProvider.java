package com.waka.geo;

import java.io.IOException;
import java.math.BigDecimal;
import java.net.URI;
import java.net.http.HttpClient;
import java.net.http.HttpRequest;
import java.net.http.HttpResponse;
import java.time.Clock;
import java.time.Duration;
import java.time.LocalDate;
import java.util.LinkedHashMap;
import java.util.List;
import java.util.Map;
import tools.jackson.core.JacksonException;
import tools.jackson.databind.JsonNode;
import tools.jackson.databind.json.JsonMapper;

/**
 * Road distance (R04) and road time to the pickup (R13) from the Google Routes API, {@code POST
 * /directions/v2:computeRoutes}, driving, without live traffic so the call stays in the Essentials tier.
 * Only {@code routes.distanceMeters} and {@code routes.duration} are asked (field mask), plus the overview polyline
 * for a quote, which stays in the same tier and the same call. An answer without
 * any route means no road exists; anything else unreadable is "unavailable", never a guess from the points.
 * The key comes from the environment, never from Git; points are never logged.
 */
public final class GoogleRoutesProvider implements RouteDistanceProvider, PickupTimeProvider, RoutePathProvider {
    public static final URI GOOGLE = URI.create("https://routes.googleapis.com");
    private static final int MAX_RESPONSE = 65536;
    /** A route with its manoeuvres is longer: about 400 bytes each, {@link #MAX_STEPS} kept at most. */
    private static final int MAX_GUIDED_RESPONSE = 524_288, MAX_STEPS = 150;
    /** Google's manoeuvres that are worth a sentence; the others (straight on, new name of the road) are silent. */
    private static final Map<String, String> SPOKEN = Map.ofEntries(Map.entry("TURN_LEFT", "left"), Map.entry("TURN_RIGHT", "right"),
            Map.entry("TURN_SLIGHT_LEFT", "slight_left"), Map.entry("TURN_SLIGHT_RIGHT", "slight_right"),
            Map.entry("TURN_SHARP_LEFT", "sharp_left"), Map.entry("TURN_SHARP_RIGHT", "sharp_right"),
            Map.entry("FORK_LEFT", "slight_left"), Map.entry("FORK_RIGHT", "slight_right"),
            Map.entry("RAMP_LEFT", "slight_left"), Map.entry("RAMP_RIGHT", "slight_right"),
            Map.entry("UTURN_LEFT", "uturn"), Map.entry("UTURN_RIGHT", "uturn"),
            Map.entry("ROUNDABOUT_LEFT", "roundabout"), Map.entry("ROUNDABOUT_RIGHT", "roundabout"));
    /** The exit of a roundabout, read in Google's French sentence (« prenez la 2e sortie »). */
    private static final java.util.regex.Pattern EXIT = java.util.regex.Pattern.compile("\\b([1-9])(?:re|ère|er|e|ème|nde|nd)\\s+sortie");
    private static final JsonMapper JSON = JsonMapper.builder().build();

    /** Calls allowed per UTC day; beyond it the provider answers "unavailable" (Google's free tier is 10 000 a month). */
    public static final int DAILY_LIMIT = 300;
    /** Start, end and at most 10 intermediates: beyond, Google bills the call in a dearer tier. */
    public static final int MAX_STOPS = 12;

    private final HttpClient http;
    private final URI base;
    private final String key;
    private final Clock clock;
    private final int dailyLimit;
    private LocalDate day;
    private int used;
    private volatile MapsUsage usage = MapsUsage.NONE;

    public GoogleRoutesProvider(String key) { this(GOOGLE, key, Clock.systemUTC(), DAILY_LIMIT); }

    // Bounded test seam: only Google or a local http server on 127.0.0.1.
    GoogleRoutesProvider(URI base, String key) { this(base, key, Clock.systemUTC(), DAILY_LIMIT); }

    GoogleRoutesProvider(URI base, String key, Clock clock, int dailyLimit) {
        if (clock == null || dailyLimit < 1) throw new IllegalArgumentException("ROUTES_CONFIGURATION");
        this.clock = clock;
        this.dailyLimit = dailyLimit;
        boolean local = base != null && "http".equals(base.getScheme()) && "127.0.0.1".equals(base.getHost()) && base.getPort() > 0;
        if (base == null || !(GOOGLE.equals(base) || local) || key == null || !key.matches("[A-Za-z0-9_-]{20,100}")) {
            throw new IllegalArgumentException("ROUTES_CONFIGURATION");
        }
        this.base = base;
        this.key = key;
        this.http = HttpClient.newBuilder().connectTimeout(Duration.ofSeconds(5)).followRedirects(HttpClient.Redirect.NEVER).build();
    }

    private record Route(long metres, long seconds, String path) {}

    /** Where each call (and each call refused for the day's allowance) is counted; by default nowhere. */
    public void countInto(MapsUsage usage) { this.usage = usage == null ? MapsUsage.NONE : usage; }

    @Override
    public BigDecimal roadDistanceMetres(GeoPoint origin, GeoPoint destination) throws RouteUnavailableException {
        Route route = route(origin, destination, false, MapsUsage.Kind.ROUTE_QUOTE);
        return route == null ? null : BigDecimal.valueOf(route.metres());
    }

    /** One call: the distance and the overview shape of the same route. */
    @Override
    public RoadRoute roadRoute(GeoPoint origin, GeoPoint destination) throws RouteUnavailableException {
        Route route = route(origin, destination, true, MapsUsage.Kind.ROUTE_QUOTE);
        return route == null ? null : new RoadRoute(BigDecimal.valueOf(route.metres()), route.path());
    }

    @Override
    public Integer pickupSeconds(GeoPoint driver, GeoPoint pickup) throws RouteUnavailableException {
        Route route = route(driver, pickup, false, MapsUsage.Kind.ROUTE_TIME);
        return route == null ? null : Math.toIntExact(route.seconds());
    }

    /** One call: the length, the time without traffic and the overview shape, between two towns (still the Essentials tier). */
    @Override
    public Road road(GeoPoint from, GeoPoint to) throws RouteUnavailableException {
        Route route = route(from, to, true, MapsUsage.Kind.ROUTE_PATH);
        return route == null ? null : new Road(route.metres(), Math.toIntExact(route.seconds()), route.path());
    }

    /** Counts the call against today's allowance; no call leaves once it is spent. */
    /** Comfort calls stop at 60 % of the day's allowance: the rest is kept for the prices and the pickup times. */
    @Override
    public synchronized boolean spare() { return !LocalDate.now(clock).equals(day) || used < dailyLimit * 6L / 10; }

    private void spend(MapsUsage.Kind kind) throws RouteUnavailableException {
        boolean allowed;
        synchronized (this) {
            LocalDate today = LocalDate.now(clock);
            if (!today.equals(day)) {
                day = today;
                used = 0;
            }
            allowed = used < dailyLimit;
            if (allowed) used++;
        }
        count(allowed ? kind : MapsUsage.Kind.ROUTE_REFUSED);
        if (!allowed) throw new RouteUnavailableException();
    }

    private void count(MapsUsage.Kind kind) {
        try { usage.counted(kind); } catch (RuntimeException ignored) { /* a lost count never stops the call */ }
    }

    /**
     * The overview shape (few points) of the driving route through the stops, in order: one call whatever the
     * number of stops (at most 12, i.e. 10 intermediates, the limit of the Essentials tier), counted against the same
     * daily allowance. Field mask: the polyline only.
     */
    @Override
    public String encodedPath(List<GeoPoint> stops) throws RouteUnavailableException {
        Guided drawn = path(stops, false);
        return drawn == null ? null : drawn.path();
    }

    /**
     * Founder, 15 December 2026 (« Guidage dans Ouimoon »): the same call with the manoeuvres, still in the Essentials tier
     * (no traffic, no toll, ten intermediates at most), so the guidance adds no call to the drawn route.
     */
    @Override
    public Guided guidedPath(List<GeoPoint> stops) throws RouteUnavailableException { return path(stops, true); }

    private Guided path(List<GeoPoint> stops, boolean guided) throws RouteUnavailableException {
        if (stops == null || stops.size() < 2 || stops.size() > MAX_STOPS || stops.stream().anyMatch(java.util.Objects::isNull)) {
            throw new IllegalArgumentException("INVALID_POINT");
        }
        Map<String, Object> body = new LinkedHashMap<>();
        body.put("origin", waypoint(stops.getFirst()));
        body.put("destination", waypoint(stops.getLast()));
        if (stops.size() > 2) body.put("intermediates", stops.subList(1, stops.size() - 1).stream().map(GoogleRoutesProvider::waypoint).toList());
        body.put("travelMode", "DRIVE");
        body.put("routingPreference", "TRAFFIC_UNAWARE");
        body.put("polylineQuality", "OVERVIEW");
        body.put("polylineEncoding", "ENCODED_POLYLINE");
        if (guided) body.put("languageCode", "fr");
        JsonNode first = firstRoute(body, guided ? "routes.polyline.encodedPolyline,routes.legs.steps.startLocation,routes.legs.steps.navigationInstruction"
                : "routes.polyline.encodedPolyline", MapsUsage.Kind.ROUTE_PATH, guided ? MAX_GUIDED_RESPONSE : MAX_RESPONSE);
        if (first == null) return null;
        JsonNode line = first.path("polyline").get("encodedPolyline");
        if (line == null || !line.isString() || !Polylines.valid(line.asString())) throw new RouteUnavailableException();
        return new Guided(line.asString(), guided ? steps(first) : List.of());
    }

    /** The manoeuvres worth a sentence; an unreadable one is left out, never the drawn route. */
    private static List<Step> steps(JsonNode route) {
        List<Step> steps = new java.util.ArrayList<>();
        for (JsonNode leg : route.path("legs")) {
            for (JsonNode step : leg.path("steps")) {
                if (steps.size() == MAX_STEPS) return List.copyOf(steps);
                String manoeuvre = SPOKEN.get(step.path("navigationInstruction").path("maneuver").asString(""));
                JsonNode at = step.path("startLocation").path("latLng"), lat = at.get("latitude"), lng = at.get("longitude");
                if (manoeuvre == null || lat == null || lng == null || !lat.isNumber() || !lng.isNumber()) continue;
                Integer exit = null;
                if ("roundabout".equals(manoeuvre)) {
                    var found = EXIT.matcher(step.path("navigationInstruction").path("instructions").asString(""));
                    if (found.find()) exit = Integer.valueOf(found.group(1));
                }
                try {
                    steps.add(new Step(new GeoPoint(lat.decimalValue().setScale(6, java.math.RoundingMode.HALF_UP),
                            lng.decimalValue().setScale(6, java.math.RoundingMode.HALF_UP)), manoeuvre, exit));
                } catch (IllegalArgumentException outside) { /* not a point of the Earth: left out */ }
            }
        }
        return List.copyOf(steps);
    }

    private Route route(GeoPoint from, GeoPoint to, boolean withPath, MapsUsage.Kind kind) throws RouteUnavailableException {
        if (from == null || to == null) throw new IllegalArgumentException("INVALID_POINT");
        Map<String, Object> body = new LinkedHashMap<>();
        body.put("origin", waypoint(from));
        body.put("destination", waypoint(to));
        body.put("travelMode", "DRIVE");
        body.put("routingPreference", "TRAFFIC_UNAWARE");
        body.put("units", "METRIC");
        if (withPath) {
            body.put("polylineQuality", "OVERVIEW");
            body.put("polylineEncoding", "ENCODED_POLYLINE");
        }
        JsonNode first = firstRoute(body, withPath ? "routes.distanceMeters,routes.duration,routes.polyline.encodedPolyline"
                : "routes.distanceMeters,routes.duration", kind, MAX_RESPONSE);
        if (first == null) return null;
        JsonNode metres = first.get("distanceMeters"), duration = first.get("duration");
        // Google leaves out a zero distance (same point); the duration is always present.
        if ((metres != null && (!metres.isIntegralNumber() || metres.asLong() < 0 || metres.asLong() > 5_000_000))
                || duration == null || !duration.isString() || !duration.asString().matches("[0-9]{1,7}(\\.[0-9]{1,9})?s")) {
            throw new RouteUnavailableException();
        }
        String text = duration.asString();
        long seconds = new BigDecimal(text.substring(0, text.length() - 1)).setScale(0, java.math.RoundingMode.CEILING).longValueExact();
        // The shape is only drawn: a missing or unreadable one leaves the distance (and the price) untouched.
        JsonNode line = withPath ? first.path("polyline").get("encodedPolyline") : null;
        String path = line != null && line.isString() && Polylines.valid(line.asString()) ? line.asString() : null;
        return new Route(metres == null ? 0 : metres.asLong(), seconds, path);
    }

    /** One call: the first route of the answer, or null when Google finds none ({} or an empty list). */
    private JsonNode firstRoute(Map<String, Object> body, String fieldMask, MapsUsage.Kind kind, int maxResponse) throws RouteUnavailableException {
        spend(kind);
        JsonNode json;
        try {
            HttpRequest request = HttpRequest.newBuilder(base.resolve("/directions/v2:computeRoutes")).timeout(Duration.ofSeconds(10))
                    .header("Accept", "application/json").header("Content-Type", "application/json")
                    .header("X-Goog-Api-Key", key).header("X-Goog-FieldMask", fieldMask)
                    .POST(HttpRequest.BodyPublishers.ofByteArray(JSON.writeValueAsBytes(body))).build();
            HttpResponse<java.io.InputStream> response = http.send(request, HttpResponse.BodyHandlers.ofInputStream());
            byte[] raw;
            try (var in = response.body()) { raw = in.readNBytes(maxResponse + 1); }
            if (response.statusCode() != 200 || raw.length > maxResponse) throw new RouteUnavailableException();
            json = JSON.readTree(raw);
        } catch (IOException | JacksonException error) {
            throw new RouteUnavailableException();
        } catch (InterruptedException interrupted) {
            Thread.currentThread().interrupt();
            throw new RouteUnavailableException();
        }
        if (json == null || !json.isObject()) throw new RouteUnavailableException();
        JsonNode routes = json.get("routes");
        if (routes == null || (routes.isArray() && routes.isEmpty())) return null; // Google answers {} when no road joins the points
        if (!routes.isArray()) throw new RouteUnavailableException();
        return routes.get(0);
    }

    private static Map<String, Object> waypoint(GeoPoint point) {
        return Map.of("location", Map.of("latLng", Map.of("latitude", point.latitude(), "longitude", point.longitude())));
    }

    @Override public String toString() { return "GoogleRoutesProvider[REDACTED]"; }
}
