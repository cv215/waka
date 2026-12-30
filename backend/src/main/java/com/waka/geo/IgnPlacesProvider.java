package com.waka.geo;

import java.io.IOException;
import java.math.BigDecimal;
import java.math.RoundingMode;
import java.net.URI;
import java.net.URLEncoder;
import java.net.http.HttpClient;
import java.net.http.HttpRequest;
import java.net.http.HttpResponse;
import java.nio.charset.StandardCharsets;
import java.time.Clock;
import java.time.Duration;
import java.time.LocalDate;
import java.util.ArrayList;
import java.util.List;
import java.util.regex.Matcher;
import java.util.regex.Pattern;
import tools.jackson.core.JacksonException;
import tools.jackson.databind.JsonNode;
import tools.jackson.databind.json.JsonMapper;

/**
 * Address search in the Nord of France with the French State's open address and place base (IGN Géoplateforme,
 * {@code GET https://data.geopf.fr/geocodage/search}, Base Adresse Nationale and named places of the BD TOPO, open licence).
 * Founder, 18 December 2026: « Adresses de l'État ». Free, and its results may be kept in a ride, unlike Mapbox's temporary
 * search (« cannot be stored or cached ») and Google's places, which may not be shown on the clients' Mapbox map.
 *
 * <p>The service is stateless: a suggestion's id carries its own point ({@code fr_<lat×10⁶>_<lon×10⁶>}), checked again to be in
 * the served Nord when chosen. Only suggestions inside {@link #area} are kept. No key; at most {@link #DAILY_LIMIT} calls a day
 * from this server (the service allows 50 a second per address); queries and points are never logged.
 */
public final class IgnPlacesProvider implements PlacesProvider {
    public static final URI IGN = URI.create("https://data.geopf.fr");
    public static final int DAILY_LIMIT = 20_000;
    private static final int MAX_RESPONSE = 131072;
    private static final Pattern ID = Pattern.compile("fr_(\\d{7,8})_(\\d{5,7})");
    private static final JsonMapper JSON = JsonMapper.builder().build();

    private final HttpClient http;
    private final URI base;
    private final ServiceArea area;
    private final Clock clock;
    private final int dailyLimit;
    private LocalDate day;
    private int used;

    public IgnPlacesProvider(ServiceArea area) { this(IGN, area, Clock.systemUTC(), DAILY_LIMIT); }

    // Bounded test seam: only the Géoplateforme or a local http server on 127.0.0.1.
    IgnPlacesProvider(URI base, ServiceArea area, Clock clock, int dailyLimit) {
        boolean local = base != null && "http".equals(base.getScheme()) && "127.0.0.1".equals(base.getHost()) && base.getPort() > 0;
        if (base == null || !(IGN.equals(base) || local) || area == null || clock == null || dailyLimit < 1) {
            throw new IllegalArgumentException("PLACES_CONFIGURATION");
        }
        this.base = base;
        this.area = area;
        this.clock = clock;
        this.dailyLimit = dailyLimit;
        this.http = HttpClient.newBuilder().connectTimeout(Duration.ofSeconds(5)).followRedirects(HttpClient.Redirect.NEVER).build();
    }

    /** At most five addresses or named places of the served Nord for what was typed, the closest to {@code near} first. */
    @Override public List<Suggestion> suggestions(String query, String sessionToken, GeoPoint near) throws PlacesUnavailableException {
        if (query == null || query.strip().length() < 2 || query.length() > 100 || !token(sessionToken)) {
            throw new IllegalArgumentException("INVALID_QUERY");
        }
        StringBuilder url = new StringBuilder("/geocodage/search?index=address,poi&limit=15&q=")
                .append(URLEncoder.encode(query.strip(), StandardCharsets.UTF_8));
        if (near != null) url.append("&lat=").append(near.latitude().toPlainString()).append("&lon=").append(near.longitude().toPlainString());
        JsonNode features = send(url.toString()).get("features");
        List<Suggestion> out = new ArrayList<>();
        if (features == null) return out;
        if (!features.isArray()) throw new PlacesUnavailableException();
        for (JsonNode feature : features) {
            JsonNode coordinates = feature.path("geometry").get("coordinates");
            if (coordinates == null || !coordinates.isArray() || coordinates.size() < 2
                    || !coordinates.get(0).isNumber() || !coordinates.get(1).isNumber()) continue;
            GeoPoint point;
            try {
                point = new GeoPoint(coordinates.get(1).decimalValue().setScale(6, RoundingMode.HALF_UP),
                        coordinates.get(0).decimalValue().setScale(6, RoundingMode.HALF_UP));
            } catch (IllegalArgumentException outOfRange) {
                continue;
            }
            if (!area.covers(point) || point.latitude().signum() < 0 || point.longitude().signum() < 0) continue;
            JsonNode properties = feature.path("properties");
            String main, secondary;
            if ("poi".equals(text(properties.get("_type")))) {
                main = first(properties.get("toponym"), properties.get("name"));
                secondary = join(first(properties.get("city")), first(properties.get("postcode")));
            } else {
                main = first(properties.get("name"), properties.get("label"));
                secondary = join(first(properties.get("postcode")), first(properties.get("city")));
            }
            if (main == null || main.isBlank()) continue;
            String id = "fr_" + point.latitude().movePointRight(6).toBigInteger() + "_" + point.longitude().movePointRight(6).toBigInteger();
            Suggestion suggestion = new Suggestion(id, cut(main), cut(secondary));
            if (out.stream().anyMatch(s -> s.mainText().equals(suggestion.mainText()) && s.secondaryText().equals(suggestion.secondaryText()))) continue;
            out.add(suggestion);
            if (out.size() == 5) break;
        }
        return out;
    }

    /** The point a suggestion carries, when it is one of this search's and lies in the served Nord; else null. No call. */
    @Override public GeoPoint location(String placeId, String sessionToken) {
        if (placeId == null || !placeId.matches("[A-Za-z0-9_-]{10,300}") || !token(sessionToken)) {
            throw new IllegalArgumentException("INVALID_PLACE");
        }
        Matcher m = ID.matcher(placeId);
        if (!m.matches()) return null;
        try {
            GeoPoint point = new GeoPoint(new BigDecimal(m.group(1)).movePointLeft(6), new BigDecimal(m.group(2)).movePointLeft(6));
            return area.covers(point) ? point : null;
        } catch (IllegalArgumentException outOfRange) {
            return null;
        }
    }

    private JsonNode send(String path) throws PlacesUnavailableException {
        synchronized (this) {
            LocalDate today = LocalDate.now(clock);
            if (!today.equals(day)) {
                day = today;
                used = 0;
            }
            if (used >= dailyLimit) throw new PlacesUnavailableException();
            used++;
        }
        try {
            HttpResponse<java.io.InputStream> response = http.send(HttpRequest.newBuilder(base.resolve(path)).timeout(Duration.ofSeconds(8))
                    .header("Accept", "application/json").GET().build(), HttpResponse.BodyHandlers.ofInputStream());
            byte[] raw;
            try (var in = response.body()) { raw = in.readNBytes(MAX_RESPONSE + 1); }
            if (response.statusCode() != 200 || raw.length > MAX_RESPONSE) throw new PlacesUnavailableException();
            JsonNode json = JSON.readTree(raw);
            if (json == null || !json.isObject()) throw new PlacesUnavailableException();
            return json;
        } catch (IOException | JacksonException error) {
            throw new PlacesUnavailableException();
        } catch (InterruptedException interrupted) {
            Thread.currentThread().interrupt();
            throw new PlacesUnavailableException();
        }
    }

    /** The first text of the first node given that has one (a text, or the first text of an array). */
    private static String first(JsonNode... nodes) {
        for (JsonNode node : nodes) {
            if (node == null) continue;
            if (node.isString() && !node.asString().isBlank()) return node.asString();
            if (node.isArray()) for (JsonNode item : node) if (item.isString() && !item.asString().isBlank()) return item.asString();
        }
        return null;
    }

    private static String join(String a, String b) {
        if (a == null) return b == null ? "" : b;
        return b == null ? a : a + " " + b;
    }

    private static boolean token(String value) { return value != null && value.matches("[A-Za-z0-9_-]{16,64}"); }
    private static String text(JsonNode node) { return node != null && node.isString() ? node.asString() : null; }
    private static String cut(String value) { return value == null ? "" : value.length() > 120 ? value.substring(0, 120) : value; }

    @Override public String toString() { return "IgnPlacesProvider[REDACTED]"; }
}
