package com.waka.geo;

import java.io.IOException;
import java.math.BigDecimal;
import java.math.RoundingMode;
import java.net.URI;
import java.net.http.HttpClient;
import java.net.http.HttpRequest;
import java.net.http.HttpResponse;
import java.time.Clock;
import java.time.Duration;
import java.time.LocalDate;
import java.util.List;
import java.util.Objects;
import java.util.stream.Collectors;
import tools.jackson.core.JacksonException;
import tools.jackson.databind.JsonNode;
import tools.jackson.databind.json.JsonMapper;

/**
 * The roads given by Mapbox ({@code GET /directions/v5/mapbox/driving}), for a server whose clients look at a Mapbox map:
 * Google's terms forbid drawing its roads on another map. Same rules as {@link GoogleRoutesProvider}: no road is {@code
 * null}, anything unreadable is "unavailable", never a guess. No manoeuvre is asked. Mapbox wants its token in the address
 * of the call, so that address is never logged nor put in an error; neither are the points.
 */
public final class MapboxRoutesProvider implements RoadProvider {
    public static final URI MAPBOX = URI.create("https://api.mapbox.com");
    /** Calls allowed per UTC day. Mapbox gives 100 000 a month for nothing (read on 16 December 2026): 31 days of 3 000 stay under it. */
    public static final int DAILY_LIMIT = 3_000;
    /** As for Google; Mapbox itself takes up to 25. */
    public static final int MAX_STOPS = GoogleRoutesProvider.MAX_STOPS;
    private static final int MAX_RESPONSE = 65536;
    private static final JsonMapper JSON = JsonMapper.builder().build();

    private final HttpClient http;
    private final URI base;
    private final String token;
    private final Clock clock;
    private final int dailyLimit;
    private LocalDate day;
    private int used;
    /** The day whose earlier count was read from the database; a failed reading is tried again at the next call. */
    private volatile LocalDate counted;
    private volatile MapsUsage usage = MapsUsage.NONE;

    public MapboxRoutesProvider(String token) { this(MAPBOX, token, Clock.systemUTC(), DAILY_LIMIT); }
    /** With the allowance set on the server (founder, 19 December 2026): beyond 3 000 a day, Mapbox bills the calls. */
    public MapboxRoutesProvider(String token, int dailyLimit) { this(MAPBOX, token, Clock.systemUTC(), dailyLimit); }

    // Bounded test seam: only Mapbox or a local http server on 127.0.0.1.
    MapboxRoutesProvider(URI base, String token, Clock clock, int dailyLimit) {
        boolean local = base != null && "http".equals(base.getScheme()) && "127.0.0.1".equals(base.getHost()) && base.getPort() > 0;
        // Only a public token (pk.): a secret one could change the account and has no use here.
        if (clock == null || dailyLimit < 1 || base == null || !(MAPBOX.equals(base) || local) || token == null
                || !token.matches("pk\\.[A-Za-z0-9_-]{20,400}\\.[A-Za-z0-9_-]{10,200}")) {
            throw new IllegalArgumentException("ROUTES_CONFIGURATION");
        }
        this.base = base;
        this.token = token;
        this.clock = clock;
        this.dailyLimit = dailyLimit;
        this.http = HttpClient.newBuilder().connectTimeout(Duration.ofSeconds(5)).followRedirects(HttpClient.Redirect.NEVER).build();
    }

    /** What an earlier run already spent today, read outside the lock; null when the database does not answer. */
    private Integer alreadySpent(LocalDate today) {
        try { return Math.max(0, usage.usedToday(MapsUsage.Service.MAPBOX_ROUTES, today)); } catch (RuntimeException unread) { return null; }
    }

    /** Where each call (and each call refused for the day's allowance) is counted; by default nowhere. */
    public void countInto(MapsUsage usage) { this.usage = usage == null ? MapsUsage.NONE : usage; }

    @Override
    public BigDecimal roadDistanceMetres(GeoPoint origin, GeoPoint destination) throws RouteUnavailableException {
        Road road = road(List.of(origin, destination), false, MapsUsage.Kind.ROUTE_QUOTE);
        return road == null ? null : BigDecimal.valueOf(road.metres());
    }

    @Override
    public RoadRoute roadRoute(GeoPoint origin, GeoPoint destination) throws RouteUnavailableException {
        Road road = road(List.of(origin, destination), true, MapsUsage.Kind.ROUTE_QUOTE);
        return road == null ? null : new RoadRoute(BigDecimal.valueOf(road.metres()), road.path());
    }

    @Override
    public Integer pickupSeconds(GeoPoint driver, GeoPoint pickup) throws RouteUnavailableException {
        Road road = road(List.of(driver, pickup), false, MapsUsage.Kind.ROUTE_TIME);
        return road == null ? null : road.seconds();
    }

    @Override
    public Road road(GeoPoint from, GeoPoint to) throws RouteUnavailableException {
        return road(List.of(from, to), true, MapsUsage.Kind.ROUTE_PATH);
    }

    @Override
    public String encodedPath(List<GeoPoint> stops) throws RouteUnavailableException {
        if (stops == null || stops.size() < 2 || stops.size() > MAX_STOPS || stops.stream().anyMatch(Objects::isNull)) {
            throw new IllegalArgumentException("INVALID_POINT");
        }
        Road road = road(stops, true, MapsUsage.Kind.ROUTE_PATH);
        if (road == null) return null;
        if (road.path() == null) throw new RouteUnavailableException();
        return road.path();
    }

    /** Comfort calls stop at 60 % of the day's allowance: the rest is kept for the prices and the pickup times. */
    @Override
    public synchronized boolean spare() { return !LocalDate.now(clock).equals(day) || used < dailyLimit * 6L / 10; }

    /**
     * New prices stop at 90 % of the day's allowance: the last tenth is kept for the rides already ordered (pickup
     * times, the driver's road), so many accounts asking prices can never stop a ride under way (review, 19 December 2026).
     */
    static final int QUOTE_TENTHS = 9;

    private void spend(MapsUsage.Kind kind) throws RouteUnavailableException {
        boolean allowed;
        LocalDate today;
        int spent;
        today = LocalDate.now(clock);
        // A restart never gives a new allowance: what an earlier run spent today counts (founder, 19 December 2026). The
        // database is read outside the lock, so a slow answer never holds the other calls; until it answers, each call asks.
        Integer earlier = today.equals(counted) ? null : alreadySpent(today);
        synchronized (this) {
            if (!today.equals(day)) { day = today; used = 0; }
            if (earlier != null && !today.equals(counted)) { used = Math.max(used, earlier); counted = today; }
            allowed = used < (kind == MapsUsage.Kind.ROUTE_QUOTE ? dailyLimit * (long) QUOTE_TENTHS / 10 : dailyLimit);
            if (allowed) used++;
            spent = used;
        }
        try { usage.spent(MapsUsage.Service.MAPBOX_ROUTES, today, spent, dailyLimit); } catch (RuntimeException ignored) { /* never stops the call */ }
        try { usage.counted(allowed ? kind : MapsUsage.Kind.ROUTE_REFUSED); } catch (RuntimeException ignored) { /* a lost count never stops the call */ }
        if (!allowed) throw new RouteUnavailableException();
    }

    private Road road(List<GeoPoint> stops, boolean withPath, MapsUsage.Kind kind) throws RouteUnavailableException {
        String points = stops.stream().map(p -> p.longitude().toPlainString() + "," + p.latitude().toPlainString())
                .collect(Collectors.joining(";"));
        JsonNode json = ask("/directions/v5/mapbox/driving/" + points + "?alternatives=false&steps=false&geometries=polyline&overview="
                + (!withPath ? "false" : inTown(stops) ? "full" : "simplified") + "&access_token=" + token, kind);
        String code = json.path("code").isString() ? json.path("code").asString() : "";
        // No road joins the points, or none passes near one of them.
        if (code.equals("NoRoute") || code.equals("NoSegment")) return null;
        JsonNode routes = json.get("routes");
        if (!code.equals("Ok") || routes == null || !routes.isArray() || routes.isEmpty()) throw new RouteUnavailableException();
        JsonNode first = routes.get(0), metres = first.get("distance"), seconds = first.get("duration"), line = first.get("geometry");
        if (!within(metres, 5_000_000) || !within(seconds, 9_999_999)) throw new RouteUnavailableException();
        // The shape is only drawn: a missing or unreadable one leaves the distance (and the price) untouched.
        String path = withPath && line != null && line.isString() && Polylines.valid(line.asString()) ? line.asString() : null;
        return new Road(metres.decimalValue().setScale(0, RoundingMode.HALF_UP).longValueExact(),
                seconds.decimalValue().setScale(0, RoundingMode.CEILING).intValueExact(), path);
    }

    /**
     * In town the line follows every bend of the street. Between two towns the exact line would be too long to send for
     * a map that shows the whole country: a few points are enough there.
     */
    private static boolean inTown(List<GeoPoint> stops) {
        double degrees = 0;
        for (int i = 1; i < stops.size(); i++) {
            degrees += Math.hypot(stops.get(i).latitude().doubleValue() - stops.get(i - 1).latitude().doubleValue(),
                    stops.get(i).longitude().doubleValue() - stops.get(i - 1).longitude().doubleValue());
        }
        return degrees <= 0.4; // about 45 km
    }

    private static boolean within(JsonNode number, double most) {
        return number != null && number.isNumber() && number.asDouble() >= 0 && number.asDouble() <= most;
    }

    private JsonNode ask(String address, MapsUsage.Kind kind) throws RouteUnavailableException {
        spend(kind);
        try {
            HttpRequest request = HttpRequest.newBuilder(base.resolve(address)).timeout(Duration.ofSeconds(10))
                    .header("Accept", "application/json").GET().build();
            HttpResponse<java.io.InputStream> response = http.send(request, HttpResponse.BodyHandlers.ofInputStream());
            byte[] raw;
            try (var in = response.body()) { raw = in.readNBytes(MAX_RESPONSE + 1); }
            if (response.statusCode() != 200 || raw.length > MAX_RESPONSE) throw new RouteUnavailableException();
            JsonNode json = JSON.readTree(raw);
            if (json == null || !json.isObject()) throw new RouteUnavailableException();
            return json;
        } catch (IOException | JacksonException error) {
            throw new RouteUnavailableException();
        } catch (InterruptedException interrupted) {
            Thread.currentThread().interrupt();
            throw new RouteUnavailableException();
        }
    }

    @Override public String toString() { return "MapboxRoutesProvider[REDACTED]"; }
}
