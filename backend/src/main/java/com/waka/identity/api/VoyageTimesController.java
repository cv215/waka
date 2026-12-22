package com.waka.identity.api;

import com.fasterxml.jackson.annotation.JsonInclude;
import com.waka.mobility.voyage.VoyagePlaces;
import com.waka.mobility.voyage.VoyageSchedule;
import com.waka.mobility.voyage.VoyageTimes;
import jakarta.servlet.http.HttpServletRequest;
import java.io.ByteArrayInputStream;
import java.io.IOException;
import java.io.InputStreamReader;
import java.nio.charset.CodingErrorAction;
import java.nio.charset.StandardCharsets;
import java.time.Instant;
import java.time.format.DateTimeParseException;
import java.util.ArrayList;
import java.util.Arrays;
import java.util.HashMap;
import java.util.List;
import java.util.Map;
import java.util.Set;
import java.util.function.BiFunction;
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
 * K78 (founder, 22 December 2026: « l'heure d'arrivée devrait être calculée par l'app directement »): the places a voyage
 * may stop at, and the times the server calculates for it. Signed-in accounts only; POST bodies keep what was typed out of
 * URLs and logs. Nothing is kept.
 */
@RestController
public final class VoyageTimesController {
    @JsonInclude(JsonInclude.Include.NON_NULL)
    public record PlaceView(String id, String name, String region, String near) { }
    public record PlacesView(List<PlaceView> places) { }
    public record StopTimeView(String place, Instant arrivesAt, Instant leavesAt, int waitMinutes) { }
    public record TimesView(List<StopTimeView> stops) { }
    record TimesInput(Instant departure, List<VoyageSchedule.StopInput> stops, int shortBreaks, int mealBreaks) {
        @Override public String toString() { return "TimesInput[REDACTED]"; }
    }

    private static final JsonFactory JSON = new JsonFactory();
    private static final int MAX_BODY = 4096;
    private final ObjectProvider<VoyageSchedule> services;

    public VoyageTimesController(ObjectProvider<VoyageSchedule> services) { this.services = services; }

    /** Body {query}, 2 to 100 characters: at most ten towns and villages, towns first. */
    @PostMapping(path = "/api/v1/voyage-places/search", consumes = MediaType.APPLICATION_JSON_VALUE, produces = MediaType.APPLICATION_JSON_VALUE)
    public ResponseEntity<PlacesView> places(HttpServletRequest request) throws IOException {
        String query = PlaceController.read(request, Set.of("query")).get("query");
        int length = query.strip().length();
        if (length < 2 || length > 100) throw LoginRequestReader.invalid();
        var found = call(request, (token, client) -> service().places(token, client, query));
        return ResponseEntity.ok().cacheControl(CacheControl.noStore())
                .body(new PlacesView(found.stream().map(p -> new PlaceView(p.id(), p.name(), p.region(), p.near())).toList()));
    }

    /**
     * Body {departureAt, stops:[{placeId, detail?, waitMinutes}], shortBreaks?, mealBreaks?}: the times of every stop. 400
     * INVALID_REQUEST or UNKNOWN_PLACE, 422 NO_ROAD, 503 ROUTE_UNAVAILABLE (try again), 429 RATE_LIMITED.
     */
    @PostMapping(path = "/api/v1/voyage-times", consumes = MediaType.APPLICATION_JSON_VALUE, produces = MediaType.APPLICATION_JSON_VALUE)
    public ResponseEntity<TimesView> times(HttpServletRequest request) throws IOException {
        TimesInput input = read(request);
        var planned = call(request, (token, client) -> service().preview(token, client, input.departure(), input.stops(),
                input.shortBreaks(), input.mealBreaks()));
        return ResponseEntity.ok().cacheControl(CacheControl.noStore()).body(new TimesView(planned.stops().stream()
                .map(s -> new StopTimeView(s.text(), s.arrivesAt(), s.leavesAt(), s.waitMinutes())).toList()));
    }

    private static <T> T call(HttpServletRequest request, BiFunction<char[], String, T> operation) {
        char[] token = MeRequestReader.bearer(request);
        try {
            String client = MeRequestReader.client(request);
            return VoyageController.invoke(() -> operation.apply(token, client));
        } finally { Arrays.fill(token, '\0'); }
    }

    private VoyageSchedule service() {
        var service = services.getIfAvailable();
        if (service == null) throw new ResponseStatusException(HttpStatus.SERVICE_UNAVAILABLE);
        return service;
    }

    static TimesInput read(HttpServletRequest request) throws IOException {
        if (request.getQueryString() != null) throw LoginRequestReader.invalid();
        byte[] body = request.getInputStream().readNBytes(MAX_BODY + 1);
        try {
            if (body.length > MAX_BODY) throw new ResponseStatusException(HttpStatus.CONTENT_TOO_LARGE);
            var decoder = StandardCharsets.UTF_8.newDecoder().onMalformedInput(CodingErrorAction.REPORT)
                    .onUnmappableCharacter(CodingErrorAction.REPORT);
            try (var reader = new InputStreamReader(new ByteArrayInputStream(body), decoder); JsonParser parser = JSON.createParser(reader)) {
                if (parser.nextToken() != JsonToken.START_OBJECT) throw LoginRequestReader.invalid();
                Instant departure = null;
                List<VoyageSchedule.StopInput> stops = null;
                Integer shortBreaks = null, mealBreaks = null;
                while (parser.nextToken() != JsonToken.END_OBJECT) {
                    if (parser.currentToken() != JsonToken.PROPERTY_NAME) throw LoginRequestReader.invalid();
                    String name = parser.getString();
                    JsonToken value = parser.nextToken();
                    switch (name) {
                        case "departureAt" -> {
                            if (departure != null || value != JsonToken.VALUE_STRING) throw LoginRequestReader.invalid();
                            departure = instant(parser.getString());
                        }
                        case "stops" -> {
                            if (stops != null || value != JsonToken.START_ARRAY) throw LoginRequestReader.invalid();
                            stops = plannedStops(rawStops(parser));
                        }
                        case "shortBreaks" -> {
                            if (shortBreaks != null || value != JsonToken.VALUE_NUMBER_INT || !parser.getText().matches("[0-6]")) throw LoginRequestReader.invalid();
                            shortBreaks = Integer.parseInt(parser.getText());
                        }
                        case "mealBreaks" -> {
                            if (mealBreaks != null || value != JsonToken.VALUE_NUMBER_INT || !parser.getText().matches("[0-3]")) throw LoginRequestReader.invalid();
                            mealBreaks = Integer.parseInt(parser.getText());
                        }
                        default -> throw LoginRequestReader.invalid();
                    }
                }
                if (departure == null || stops == null || parser.nextToken() != null) throw LoginRequestReader.invalid();
                return new TimesInput(departure, stops, shortBreaks == null ? 0 : shortBreaks, mealBreaks == null ? 0 : mealBreaks);
            } catch (JacksonException | IllegalArgumentException | DateTimeParseException | IOException hidden) {
                throw LoginRequestReader.invalid();
            }
        } finally { Arrays.fill(body, (byte) 0); }
    }

    /** An ISO instant in UTC, to the minute or the second. */
    static Instant instant(String text) {
        if (text == null || !text.matches("\\d{4}-\\d{2}-\\d{2}T\\d{2}:\\d{2}(:\\d{2})?Z")) throw LoginRequestReader.invalid();
        return Instant.parse(text);
    }

    /** One value of a stop as sent: a string, or a whole number. */
    record Raw(String text, boolean number) { }

    /** The stops of a body, 6 at most, each an object of strings and whole numbers, every name once; read before knowing which form. */
    static List<Map<String, Raw>> rawStops(JsonParser parser) {
        List<Map<String, Raw>> stops = new ArrayList<>();
        while (parser.nextToken() != JsonToken.END_ARRAY) {
            if (parser.currentToken() != JsonToken.START_OBJECT || stops.size() >= 6) throw LoginRequestReader.invalid();
            Map<String, Raw> item = new HashMap<>();
            while (parser.nextToken() != JsonToken.END_OBJECT) {
                String name = parser.getString();
                JsonToken value = parser.nextToken();
                if (item.containsKey(name) || item.size() >= 3 || value != JsonToken.VALUE_STRING && value != JsonToken.VALUE_NUMBER_INT) {
                    throw LoginRequestReader.invalid();
                }
                item.put(name, new Raw(parser.getText(), value == JsonToken.VALUE_NUMBER_INT));
            }
            stops.add(item);
        }
        return stops;
    }

    /** Exactly [{placeId, detail?, waitMinutes}], 2 to 6 stops, each wait one the server knows. */
    static List<VoyageSchedule.StopInput> plannedStops(List<Map<String, Raw>> raw) {
        List<VoyageSchedule.StopInput> stops = new ArrayList<>();
        for (var item : raw) {
            for (var field : item.entrySet()) {
                boolean text = Set.of("placeId", "detail").contains(field.getKey()) && !field.getValue().number();
                boolean number = field.getKey().equals("waitMinutes") && field.getValue().number();
                if (!(text || number)) throw LoginRequestReader.invalid();
            }
            String place = text(item.get("placeId")), wait = text(item.get("waitMinutes")), detail = text(item.get("detail"));
            if (place == null || !place.matches("[A-Za-z0-9_-]{1,40}") || wait == null || !wait.matches("0|[1-9][0-9]{1,2}")
                    || detail != null && detail.length() > 200) throw LoginRequestReader.invalid();
            int minutes = Integer.parseInt(wait);
            if (minutes != 0 && !VoyageTimes.STOPOVER_MINUTES.contains(minutes)) throw LoginRequestReader.invalid();
            stops.add(new VoyageSchedule.StopInput(place, detail, minutes));
        }
        if (stops.size() < 2) throw LoginRequestReader.invalid();
        return List.copyOf(stops);
    }

    private static String text(Raw raw) { return raw == null ? null : raw.text(); }
}
