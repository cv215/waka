package com.waka.identity.api;

import com.waka.geo.GeoPoint;
import com.waka.geo.MapProvider;
import com.waka.geo.MapScreen;
import com.waka.geo.MapsChoice;
import com.waka.geo.PlacesProvider;
import com.waka.mobility.quote.PersistentQuoteService;
import com.waka.mobility.quote.QuoteException;
import jakarta.servlet.http.HttpServletRequest;
import java.io.ByteArrayInputStream;
import java.io.IOException;
import java.io.InputStreamReader;
import java.nio.charset.CodingErrorAction;
import java.nio.charset.StandardCharsets;
import java.time.Clock;
import java.time.Duration;
import java.util.Arrays;
import java.util.HashMap;
import java.util.List;
import java.util.Map;
import java.util.Set;
import org.springframework.beans.factory.annotation.Autowired;
import org.springframework.beans.factory.ObjectProvider;
import org.springframework.http.CacheControl;
import org.springframework.http.HttpStatus;
import org.springframework.http.MediaType;
import org.springframework.http.ResponseEntity;
import org.springframework.web.bind.annotation.PostMapping;
import org.springframework.web.bind.annotation.RestController;
import org.springframework.web.server.ResponseStatusException;
import tools.jackson.core.JacksonException;
import tools.jackson.core.JsonParser;
import tools.jackson.core.JsonToken;
import tools.jackson.core.json.JsonFactory;

/**
 * K44, « Voir, puis compte rapide » (founder, 4 December 2026): someone without an account searches an address and sees the
 * two prices of a trip; ordering still needs an account and a real quote. Nothing is stored. Every address has its own
 * ceiling and the whole service a ceiling per hour and per day: past it the answer is 429 and the person is invited to
 * create an account (signed-in searches are not counted here). Narrow on Google's map, where each call costs a maps
 * request; wide on ours, which costs nothing (K75, audit of 21 December 2026).
 */
@RestController
public final class PublicPreviewController {
    private static final JsonFactory JSON = new JsonFactory();
    private final ObjectProvider<PlacesProvider> places;
    private final ObjectProvider<PersistentQuoteService> quotes;
    private final ObjectProvider<MapsChoice> choices;
    private final Limits google, ours;

    /** One visitor's suggestions and choices (a place, the prices), then those of the whole site. */
    record Limits(AddressLimiter typing, AddressLimiter choosing, Ceiling suggestions, Ceiling choices) {
        /** Each call is paid to Google. */
        static Limits google(Clock clock) {
            return new Limits(new AddressLimiter(40, Duration.ofMinutes(15), 200, Duration.ofDays(1), clock),
                    new AddressLimiter(20, Duration.ofMinutes(15), 100, Duration.ofDays(1), clock),
                    new Ceiling(600, 3_000, clock), new Ceiling(100, 500, clock));
        }
        /** Our own engine and places answer for nothing: only the server itself is protected. */
        static Limits ours(Clock clock) {
            return new Limits(new AddressLimiter(600, Duration.ofMinutes(15), 10_000, Duration.ofDays(1), clock),
                    new AddressLimiter(200, Duration.ofMinutes(15), 3_000, Duration.ofDays(1), clock),
                    new Ceiling(20_000, 200_000, clock), new Ceiling(6_000, 60_000, clock));
        }
    }

    @Autowired
    public PublicPreviewController(ObjectProvider<PlacesProvider> places, ObjectProvider<PersistentQuoteService> quotes,
            ObjectProvider<MapsChoice> choices) {
        this(places, quotes, choices, Limits.google(Clock.systemUTC()), Limits.ours(Clock.systemUTC()));
    }

    PublicPreviewController(ObjectProvider<PlacesProvider> places, ObjectProvider<PersistentQuoteService> quotes,
            ObjectProvider<MapsChoice> choices, Limits google, Limits ours) {
        this.places = places;
        this.quotes = quotes;
        this.choices = choices;
        this.google = google;
        this.ours = ours;
    }

    /**
     * Whose numbers a search follows, chosen again at each request: ours while the passengers' map is Ouimoon. A screen
     * that shows Google's map (believed while the drivers are on it) is answered by Google's places, hence by its numbers.
     */
    private Limits searching() {
        MapsChoice choice = choices.getIfAvailable();
        return choice != null && choice.of(MapsChoice.Audience.PASSENGERS) == MapProvider.OUIMOON
                && MapScreen.current() == MapProvider.OUIMOON ? ours : google;
    }

    /** Body {query, sessionToken, near?}: the same five suggestions as for a signed-in account. */
    @PostMapping(path = "/api/v1/public/places/suggestions", consumes = MediaType.APPLICATION_JSON_VALUE,
            produces = MediaType.APPLICATION_JSON_VALUE)
    public ResponseEntity<List<PlaceController.SuggestionView>> suggestions(HttpServletRequest request) throws IOException {
        Map<String, String> body = PlaceController.read(request, Set.of("query", "sessionToken"), Set.of("near"));
        var near = PlaceController.near(body.get("near"));
        PlacesProvider provider = provider();
        Limits limits = searching();
        allow(limits.typing(), limits.suggestions(), request);
        try {
            var list = provider.suggestions(body.get("query"), body.get("sessionToken"), near);
            return ResponseEntity.ok().cacheControl(CacheControl.noStore())
                    .body(list.stream().map(s -> new PlaceController.SuggestionView(s.placeId(), s.mainText(), s.secondaryText())).toList());
        } catch (IllegalArgumentException invalid) {
            throw LoginRequestReader.invalid();
        } catch (PlacesProvider.PlacesUnavailableException unavailable) {
            throw new ProfileHttpException(HttpStatus.SERVICE_UNAVAILABLE, "SERVICE_UNAVAILABLE");
        }
    }

    /** Body {placeId, sessionToken}: the chosen place's point. */
    @PostMapping(path = "/api/v1/public/places/locations", consumes = MediaType.APPLICATION_JSON_VALUE,
            produces = MediaType.APPLICATION_JSON_VALUE)
    public ResponseEntity<PlaceController.LocationView> location(HttpServletRequest request) throws IOException {
        Map<String, String> body = PlaceController.read(request, Set.of("placeId", "sessionToken"));
        PlacesProvider provider = provider();
        Limits limits = searching();
        allow(limits.choosing(), limits.choices(), request);
        try {
            var point = provider.location(body.get("placeId"), body.get("sessionToken"));
            if (point == null) throw new ProfileHttpException(HttpStatus.NOT_FOUND, "RESOURCE_NOT_FOUND");
            return ResponseEntity.ok().cacheControl(CacheControl.noStore())
                    .body(new PlaceController.LocationView(body.get("placeId"), point.latitude(), point.longitude()));
        } catch (IllegalArgumentException invalid) {
            throw LoginRequestReader.invalid();
        } catch (PlacesProvider.PlacesUnavailableException unavailable) {
            throw new ProfileHttpException(HttpStatus.SERVICE_UNAVAILABLE, "SERVICE_UNAVAILABLE");
        }
    }

    /** Body exactly {passengerCount, origin:{latitude, longitude}, destination:{latitude, longitude}}: both prices, no quote. */
    @PostMapping(path = "/api/v1/public/quote-previews", consumes = MediaType.APPLICATION_JSON_VALUE,
            produces = MediaType.APPLICATION_JSON_VALUE)
    public ResponseEntity<PersistentQuoteService.Preview> preview(HttpServletRequest request) throws IOException {
        Object[] input = readTrip(request);
        var service = quotes.getIfAvailable();
        if (service == null) throw new ResponseStatusException(HttpStatus.SERVICE_UNAVAILABLE);
        // Measured for the passengers' map whatever the screen shows; by Google when our engine is not there.
        Limits limits = service.measuredBy() == MapProvider.OUIMOON ? ours : google;
        allow(limits.choosing(), limits.choices(), request);
        try {
            return ResponseEntity.ok().cacheControl(CacheControl.noStore())
                    .body(service.preview((Integer) input[0], (GeoPoint) input[1], (GeoPoint) input[2]));
        } catch (QuoteException error) {
            throw switch (error.code()) {
                case INVALID_REQUEST -> LoginRequestReader.invalid();
                case OUTSIDE_SERVICE_AREA -> new ProfileHttpException(HttpStatus.UNPROCESSABLE_CONTENT, "OUTSIDE_SERVICE_AREA");
                case NO_ROUTE -> new ProfileHttpException(HttpStatus.UNPROCESSABLE_CONTENT, "NO_ROUTE");
                // A trip beyond the fare grid is not a missing road: the app says so distinctly (6 December 2026).
                case DISTANCE_OUT_OF_RANGE -> new ProfileHttpException(HttpStatus.UNPROCESSABLE_CONTENT, "DISTANCE_OUT_OF_RANGE");
                default -> new ProfileHttpException(HttpStatus.SERVICE_UNAVAILABLE, "SERVICE_UNAVAILABLE");
            };
        }
    }

    private PlacesProvider provider() {
        var provider = places.getIfAvailable();
        if (provider == null) throw new ResponseStatusException(HttpStatus.SERVICE_UNAVAILABLE);
        return provider;
    }

    /**
     * The address first (one sender cannot use up the service's ceiling), then the service's ceiling. Once that one is
     * reached, addresses are no longer counted: what is kept in memory never exceeds the ceiling of the day.
     */
    private static void allow(AddressLimiter limiter, Ceiling ceiling, HttpServletRequest request) {
        if (ceiling.reached() || !limiter.allow(request) || !ceiling.allow()) throw new ResponseStatusException(HttpStatus.TOO_MANY_REQUESTS);
    }

    /** [passengerCount, origin, destination], plain numbers only (the same reading as a signed-in quote). */
    static Object[] readTrip(HttpServletRequest request) throws IOException {
        if (request.getQueryString() != null) throw LoginRequestReader.invalid();
        String encoding = request.getHeader("Content-Encoding");
        if (encoding != null && !"identity".equalsIgnoreCase(encoding)) throw new ResponseStatusException(HttpStatus.UNSUPPORTED_MEDIA_TYPE);
        byte[] body = request.getInputStream().readNBytes(1025);
        try {
            if (body.length > 1024) throw new ResponseStatusException(HttpStatus.CONTENT_TOO_LARGE);
            var decoder = StandardCharsets.UTF_8.newDecoder().onMalformedInput(CodingErrorAction.REPORT)
                    .onUnmappableCharacter(CodingErrorAction.REPORT);
            try (var reader = new InputStreamReader(new ByteArrayInputStream(body), decoder); JsonParser parser = JSON.createParser(reader)) {
                if (parser.nextToken() != JsonToken.START_OBJECT) throw LoginRequestReader.invalid();
                Map<String, Object> fields = new HashMap<>();
                while (parser.nextToken() != JsonToken.END_OBJECT) {
                    if (parser.currentToken() != JsonToken.PROPERTY_NAME) throw LoginRequestReader.invalid();
                    String name = parser.getString();
                    JsonToken value = parser.nextToken();
                    if (fields.containsKey(name)) throw LoginRequestReader.invalid();
                    switch (name) {
                        case "passengerCount" -> {
                            if (value != JsonToken.VALUE_NUMBER_INT || !parser.getText().matches("[1-5]")) throw LoginRequestReader.invalid();
                            fields.put(name, Integer.parseInt(parser.getText()));
                        }
                        case "origin", "destination" -> {
                            if (value != JsonToken.START_OBJECT) throw LoginRequestReader.invalid();
                            fields.put(name, QuoteController.point(parser));
                        }
                        default -> throw LoginRequestReader.invalid();
                    }
                }
                if (!fields.keySet().equals(Set.of("passengerCount", "origin", "destination")) || parser.nextToken() != null) {
                    throw LoginRequestReader.invalid();
                }
                return new Object[] {fields.get("passengerCount"), fields.get("origin"), fields.get("destination")};
            } catch (JacksonException | IllegalArgumentException | ClassCastException hidden) {
                throw LoginRequestReader.invalid();
            }
        } finally { Arrays.fill(body, (byte) 0); }
    }

    /** A ceiling for the whole service, per hour and per day; a refused call is not counted. Memory only. */
    static final class Ceiling {
        private final int hourly, daily;
        private final Clock clock;
        private long hour = -1, day = -1;
        private int inHour, inDay;

        Ceiling(int hourly, int daily, Clock clock) {
            if (hourly < 1 || daily < hourly) throw new IllegalArgumentException("LIMITS");
            this.hourly = hourly; this.daily = daily; this.clock = clock;
        }

        /** Whether the next call would be refused; counts nothing. */
        synchronized boolean reached() {
            long now = clock.millis(), h = now / 3_600_000L, d = now / 86_400_000L;
            if (h != hour) { hour = h; inHour = 0; }
            if (d != day) { day = d; inDay = 0; }
            return inHour >= hourly || inDay >= daily;
        }

        synchronized boolean allow() {
            if (reached()) return false;
            inHour++;
            inDay++;
            return true;
        }
    }
}
