package com.waka.notifications;

import com.waka.identity.admin.CameroonCities;
import java.io.IOException;
import java.io.InputStream;
import java.net.URI;
import java.net.http.HttpClient;
import java.net.http.HttpRequest;
import java.net.http.HttpResponse;
import java.time.Duration;
import java.time.Instant;
import java.time.ZonedDateTime;
import java.time.format.DateTimeFormatter;
import java.util.ArrayList;
import java.util.List;
import java.util.Locale;
import java.util.Map;
import java.util.Objects;
import java.util.concurrent.ConcurrentHashMap;
import tools.jackson.databind.JsonNode;
import tools.jackson.databind.json.JsonMapper;

/**
 * The rain forecast of the Norwegian Meteorological Institute (MET Norway, Locationforecast 2.0 « compact »), free and
 * open to commercial use under the Norwegian licence for open government data (NLOD 2.0) and Creative Commons 4.0 BY,
 * with the credit « Données météo : MET Norway » shown in the app's legal page. Checked on 13 December 2026, when the
 * founder chose the « Moments de la ville » notifications.
 *
 * <p>Their terms are kept: the app is named in the User-Agent with its website, a town is asked again only once its
 * answer has expired and never more often than every three hours, coordinates have four decimals at most, and only the
 * towns of Ouimoon's own list are asked (at most 28 requests every three hours). Nothing about a person is sent: only
 * the public centre of a town. Any failure means « no rain »: no rain message is ever sent on a guess.
 */
public final class MetNorwayRain implements RainForecast {
    static final String BASE = "https://api.met.no/weatherapi/locationforecast/2.0/compact";
    /** Their rule: the same request no more often than this, whatever the Expires header says. */
    static final Duration MIN_SPACING = Duration.ofHours(3);
    static final Duration FAILURE_PAUSE = Duration.ofHours(1), TOO_MANY_PAUSE = Duration.ofHours(6), LOOK_AHEAD = Duration.ofHours(3);
    /** Rain worth a message: half a millimetre in one hour, or two millimetres over six hours where hourly data ends. */
    static final double RAIN_MM_PER_HOUR = 0.5, RAIN_MM_PER_SIX_HOURS = 2.0;
    static final int MAX_BODY = 2_000_000, MAX_HOURS = 96;
    private static final JsonMapper JSON = JsonMapper.builder().build();

    /** One answer of the service, as this class needs it. */
    record Answer(int status, byte[] body, String lastModified, String expires) { }
    /** How a town's forecast is fetched: the real service, or a stand-in in the checks. */
    interface Fetch { Answer get(URI address, String ifModifiedSince) throws IOException; }
    /** A forecast span (one hour, or six where hourly data ends) and its precipitation in millimetres. */
    record Span(Instant from, Instant to, double millimetres) { }
    private record Entry(Instant nextTry, String lastModified, List<Span> spans) { }

    private final Fetch fetch;
    private final Map<String, Entry> cache = new ConcurrentHashMap<>();

    /** The real service; {@code userAgent} names the app and its website, as their terms require. */
    public MetNorwayRain(String userAgent) {
        this(http(Objects.requireNonNull(userAgent), Duration.ofSeconds(8)));
    }
    MetNorwayRain(Fetch fetch) { this.fetch = Objects.requireNonNull(fetch); }

    @Override
    public boolean rainSoon(String cityCode, Instant now) {
        try {
            CameroonCities.City city = CameroonCities.city(cityCode);
            if (city == null || now == null) return false;
            Entry entry = cache.get(city.code());
            if (entry == null || !now.isBefore(entry.nextTry)) entry = refresh(city, now);
            return rainy(entry.spans, now);
        } catch (RuntimeException e) {
            return false;
        }
    }

    /** One town at a time: two rounds never ask the same town twice. */
    private synchronized Entry refresh(CameroonCities.City city, Instant now) {
        Entry old = cache.get(city.code());
        if (old != null && now.isBefore(old.nextTry)) return old;
        Entry next;
        try {
            Answer answer = fetch.get(address(city), old == null ? null : old.lastModified);
            int status = answer == null ? 0 : answer.status;
            if (status == 304 && old != null) {
                next = new Entry(nextTry(answer.expires, now), old.lastModified, old.spans);
            } else if ((status == 200 || status == 203) && answer.body != null && answer.body.length <= MAX_BODY) {
                next = new Entry(nextTry(answer.expires, now), answer.lastModified, parse(answer.body));
            } else if (status == 429) {
                next = new Entry(now.plus(TOO_MANY_PAUSE), old == null ? null : old.lastModified, old == null ? List.of() : old.spans);
            } else {
                next = failure(old, now);
            }
        } catch (IOException | RuntimeException e) {
            next = failure(old, now);
        }
        cache.put(city.code(), next);
        return next;
    }
    private static Entry failure(Entry old, Instant now) {
        return new Entry(now.plus(FAILURE_PAUSE), old == null ? null : old.lastModified, old == null ? List.of() : old.spans);
    }

    /** The town's centre, four decimals at most (their rule). */
    static URI address(CameroonCities.City city) {
        return URI.create(String.format(Locale.ROOT, "%s?lat=%.4f&lon=%.4f", BASE, city.lat(), city.lng()));
    }

    /** Not before three hours, nor before the answer expires; never more than twelve hours later. */
    static Instant nextTry(String expires, Instant now) {
        Instant next = now.plus(MIN_SPACING);
        if (expires != null) {
            try {
                Instant at = ZonedDateTime.parse(expires.strip(), DateTimeFormatter.RFC_1123_DATE_TIME).toInstant();
                if (at.isAfter(next)) next = at;
            } catch (RuntimeException ignored) { /* a malformed date keeps the three hours */ }
        }
        Instant latest = now.plus(Duration.ofHours(12));
        return next.isAfter(latest) ? latest : next;
    }

    /** The spans of a compact answer: hourly where given, six-hourly beyond. Unreadable parts are left out. */
    static List<Span> parse(byte[] body) {
        List<Span> spans = new ArrayList<>();
        JsonNode series = JSON.readTree(body).path("properties").path("timeseries");
        if (!series.isArray()) return List.of();
        for (JsonNode entry : series) {
            if (spans.size() >= MAX_HOURS) break;
            Instant time;
            try { time = Instant.parse(entry.path("time").asString()); }
            catch (RuntimeException e) { continue; }
            JsonNode data = entry.path("data");
            JsonNode hour = data.path("next_1_hours").path("details").path("precipitation_amount");
            JsonNode six = data.path("next_6_hours").path("details").path("precipitation_amount");
            if (hour.isNumber() && Double.isFinite(hour.asDouble()) && hour.asDouble() >= 0) {
                spans.add(new Span(time, time.plus(Duration.ofHours(1)), hour.asDouble()));
            } else if (six.isNumber() && Double.isFinite(six.asDouble()) && six.asDouble() >= 0) {
                spans.add(new Span(time, time.plus(Duration.ofHours(6)), six.asDouble()));
            }
        }
        return List.copyOf(spans);
    }

    /** Rain within the next three hours, as the spans say. */
    static boolean rainy(List<Span> spans, Instant now) {
        Instant until = now.plus(LOOK_AHEAD);
        for (Span span : spans) {
            if (!span.to.isAfter(now) || !span.from.isBefore(until)) continue;
            boolean hourly = Duration.between(span.from, span.to).compareTo(Duration.ofHours(1)) <= 0;
            if (span.millimetres >= (hourly ? RAIN_MM_PER_HOUR : RAIN_MM_PER_SIX_HOURS)) return true;
        }
        return false;
    }

    private static Fetch http(String userAgent, Duration deadline) {
        HttpClient http = HttpClient.newBuilder().connectTimeout(Duration.ofSeconds(5)).followRedirects(HttpClient.Redirect.NEVER).build();
        return (address, ifModifiedSince) -> {
            HttpRequest.Builder request = HttpRequest.newBuilder(address).timeout(deadline).header("User-Agent", userAgent)
                    .header("Accept", "application/json").GET();
            if (ifModifiedSince != null) request.header("If-Modified-Since", ifModifiedSince);
            try {
                HttpResponse<InputStream> response = http.send(request.build(), HttpResponse.BodyHandlers.ofInputStream());
                try (InputStream in = response.body()) {
                    byte[] body = in.readNBytes(MAX_BODY + 1);
                    return new Answer(response.statusCode(), body, response.headers().firstValue("Last-Modified").orElse(null),
                            response.headers().firstValue("Expires").orElse(null));
                }
            } catch (InterruptedException e) {
                Thread.currentThread().interrupt();
                throw new IOException("WEATHER_INTERRUPTED");
            }
        };
    }

    @Override public String toString() { return "MetNorwayRain[REDACTED]"; }
}
