package com.waka.identity.api;

import com.waka.identity.session.SessionException;
import com.waka.mobility.voyage.PersistentVoyageService;
import com.waka.mobility.voyage.VoyageException;
import com.waka.mobility.voyage.VoyageRules;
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
import java.util.UUID;
import java.util.function.Supplier;
import org.springframework.beans.factory.ObjectProvider;
import org.springframework.http.CacheControl;
import org.springframework.http.HttpStatus;
import org.springframework.http.MediaType;
import org.springframework.http.ResponseEntity;
import org.springframework.web.bind.annotation.GetMapping;
import org.springframework.web.bind.annotation.PathVariable;
import org.springframework.web.bind.annotation.PostMapping;
import org.springframework.web.bind.annotation.RestController;
import org.springframework.web.server.ResponseStatusException;
import tools.jackson.core.JacksonException;
import tools.jackson.core.JsonParser;
import tools.jackson.core.JsonToken;
import tools.jackson.core.json.JsonFactory;

/** R11 intercity listings (K25). No driver identity, reservation or payment is exposed here. */
@RestController
public final class VoyageController {
    /** {@code departure} and {@code planned} for the calculated times (K78), {@code stops} for the typed ones; never both. */
    record PublishInput(List<PersistentVoyageService.Stop> stops, int seats, Map<String, Integer> prices, int shortBreaks, int mealBreaks,
            Instant departure, List<com.waka.mobility.voyage.VoyageSchedule.StopInput> planned) {
        @Override public String toString() { return "VoyageInput[REDACTED]"; }
    }
    private static final JsonFactory JSON = new JsonFactory();
    private static final int MAX_BODY = 4096;
    private final ObjectProvider<PersistentVoyageService> services;
    public VoyageController(ObjectProvider<PersistentVoyageService> services) { this.services = services; }

    @PostMapping(path = "/api/v1/voyages", consumes = MediaType.APPLICATION_JSON_VALUE, produces = MediaType.APPLICATION_JSON_VALUE)
    public ResponseEntity<PersistentVoyageService.VoyageView> publish(HttpServletRequest request) throws IOException {
        UUID key = LoginRequestReader.key(request);
        PublishInput input = read(request);
        char[] token = MeRequestReader.bearer(request);
        try {
            String client = MeRequestReader.client(request);
            // Founder, 22 December 2026: an app that sends the places and the stopovers reads the times calculated; an app from
            // before sends its own times and reads the voyage as it always did.
            var voyage = input.departure() != null
                    ? invoke(() -> service().publishPlanned(token, client, key, input.departure(), input.planned(), input.seats(), input.prices(),
                            input.shortBreaks(), input.mealBreaks()))
                    : invoke(() -> service().publish(token, client, key, input.stops(), input.seats(), input.prices(),
                            input.shortBreaks(), input.mealBreaks())).withoutTimes();
            return ResponseEntity.status(voyage.idempotentReplay() ? HttpStatus.OK : HttpStatus.CREATED)
                    .cacheControl(CacheControl.noStore()).body(voyage);
        } finally { Arrays.fill(token, '\0'); }
    }

    @GetMapping(path = "/api/v1/voyages", produces = MediaType.APPLICATION_JSON_VALUE)
    public ResponseEntity<List<PersistentVoyageService.VoyageView>> upcoming(HttpServletRequest request) throws IOException {
        boolean times = timesAsked(request);
        char[] token = MeRequestReader.bearer(request);
        try {
            String client = MeRequestReader.client(request);
            return ResponseEntity.ok().cacheControl(CacheControl.noStore()).body(shown(invoke(() -> service().upcoming(token, client)), times));
        } finally { Arrays.fill(token, '\0'); }
    }

    @GetMapping(path = "/api/v1/driver/voyages", produces = MediaType.APPLICATION_JSON_VALUE)
    public ResponseEntity<List<PersistentVoyageService.VoyageView>> mine(HttpServletRequest request) throws IOException {
        boolean times = timesAsked(request);
        char[] token = MeRequestReader.bearer(request);
        try {
            String client = MeRequestReader.client(request);
            return ResponseEntity.ok().cacheControl(CacheControl.noStore()).body(shown(invoke(() -> service().mine(token, client)), times));
        } finally { Arrays.fill(token, '\0'); }
    }

    @PostMapping(path = "/api/v1/voyages/{voyageId}/cancellations", consumes = MediaType.APPLICATION_JSON_VALUE,
            produces = MediaType.APPLICATION_JSON_VALUE)
    public ResponseEntity<PersistentVoyageService.VoyageView> cancel(@PathVariable String voyageId, HttpServletRequest request)
            throws IOException {
        UUID id = LoginRequestReader.uuid(voyageId);
        String reason = LoginRequestReader.body(request, Set.of("reasonCode")).get("reasonCode");
        char[] token = MeRequestReader.bearer(request);
        try {
            String client = MeRequestReader.client(request);
            // Never the times (final review, 22 December 2026): an app of before reads this answer strictly, the new one
            // reads its list again.
            return ResponseEntity.ok().cacheControl(CacheControl.noStore())
                    .body(invoke(() -> service().cancel(token, client, id, reason)).withoutTimes());
        } finally { Arrays.fill(token, '\0'); }
    }

    /** The driver's own voyage only; no passenger identity or code is ever returned. */
    @GetMapping(path = "/api/v1/voyages/{voyageId}/passengers", produces = MediaType.APPLICATION_JSON_VALUE)
    public ResponseEntity<List<PersistentVoyageService.PassengerView>> passengers(@PathVariable String voyageId, HttpServletRequest request)
            throws IOException {
        UUID id = LoginRequestReader.uuid(voyageId);
        boolean arrival = asked(request, "arrivee=1");
        char[] token = MeRequestReader.bearer(request);
        try {
            String client = MeRequestReader.client(request);
            var passengers = invoke(() -> service().passengers(token, client, id));
            return ResponseEntity.ok().cacheControl(CacheControl.noStore()).body(arrival ? passengers
                    : passengers.stream().map(PersistentVoyageService.PassengerView::withoutArrival).toList());
        } finally { Arrays.fill(token, '\0'); }
    }

    /** Body {boardingCode}: six digits given by the passenger. Naturally idempotent for the same code. */
    @PostMapping(path = "/api/v1/voyages/{voyageId}/boardings", consumes = MediaType.APPLICATION_JSON_VALUE,
            produces = MediaType.APPLICATION_JSON_VALUE)
    public ResponseEntity<PersistentVoyageService.PassengerView> board(@PathVariable String voyageId, HttpServletRequest request)
            throws IOException {
        UUID id = LoginRequestReader.uuid(voyageId);
        String code = LoginRequestReader.body(request, Set.of("boardingCode")).get("boardingCode");
        if (!code.matches("[0-9]{6}")) throw LoginRequestReader.invalid();
        char[] token = MeRequestReader.bearer(request);
        try {
            String client = MeRequestReader.client(request);
            return ResponseEntity.ok().cacheControl(CacheControl.noStore()).body(invoke(() -> service().board(token, client, id, code)).withoutArrival());
        } finally { Arrays.fill(token, '\0'); }
    }
    /** R12: body {reservationId}; the driver declares a paid passenger absent after the boarding time. */
    @PostMapping(path = "/api/v1/voyages/{voyageId}/no-shows", consumes = MediaType.APPLICATION_JSON_VALUE,
            produces = MediaType.APPLICATION_JSON_VALUE)
    public ResponseEntity<PersistentVoyageService.PassengerView> noShow(@PathVariable String voyageId, HttpServletRequest request)
            throws IOException {
        UUID id = LoginRequestReader.uuid(voyageId);
        UUID reservation = LoginRequestReader.uuid(LoginRequestReader.body(request, Set.of("reservationId")).get("reservationId"));
        char[] token = MeRequestReader.bearer(request);
        try {
            String client = MeRequestReader.client(request);
            return ResponseEntity.ok().cacheControl(CacheControl.noStore()).body(invoke(() -> service().markNoShow(token, client, id, reservation)).withoutArrival());
        } finally { Arrays.fill(token, '\0'); }
    }

    /** Exactly {fromIndex, toIndex, seats}: the price comes from the driver's list, never from the client. */
    @PostMapping(path = "/api/v1/voyages/{voyageId}/reservations", consumes = MediaType.APPLICATION_JSON_VALUE,
            produces = MediaType.APPLICATION_JSON_VALUE)
    public ResponseEntity<PersistentVoyageService.ReservationView> reserve(@PathVariable String voyageId, HttpServletRequest request)
            throws IOException {
        UUID id = LoginRequestReader.uuid(voyageId);
        UUID key = LoginRequestReader.key(request);
        int[] input = reservation(request);
        char[] token = MeRequestReader.bearer(request);
        try {
            String client = MeRequestReader.client(request);
            var reservation = invoke(() -> service().reserve(token, client, key, id, input[0], input[1], input[2]));
            return ResponseEntity.status(reservation.idempotentReplay() ? HttpStatus.OK : HttpStatus.CREATED)
                    .cacheControl(CacheControl.noStore()).body(reservation.withoutArrival());
        } finally { Arrays.fill(token, '\0'); }
    }

    @GetMapping(path = "/api/v1/me/voyage-reservations", produces = MediaType.APPLICATION_JSON_VALUE)
    public ResponseEntity<List<PersistentVoyageService.ReservationView>> myReservations(HttpServletRequest request) throws IOException {
        boolean arrival = asked(request, "arrivee=1");
        char[] token = MeRequestReader.bearer(request);
        try {
            String client = MeRequestReader.client(request);
            var seats = invoke(() -> service().myReservations(token, client));
            return ResponseEntity.ok().cacheControl(CacheControl.noStore()).body(arrival ? seats
                    : seats.stream().map(PersistentVoyageService.ReservationView::withoutArrival).toList());
        } finally { Arrays.fill(token, '\0'); }
    }

    /**
     * Founder, 22 December 2026 (« Le passager doit aussi confirmer l'arrivée »): no body; his own seat only. Naturally
     * idempotent: the driver is paid the rest once. TOO_EARLY (422) before the arrival.
     */
    @PostMapping(path = "/api/v1/voyage-reservations/{reservationId}/arrival", produces = MediaType.APPLICATION_JSON_VALUE)
    public ResponseEntity<PersistentVoyageService.ReservationView> confirmArrival(@PathVariable String reservationId, HttpServletRequest request)
            throws IOException {
        UUID id = LoginRequestReader.uuid(reservationId);
        LoginRequestReader.emptyBody(request);
        char[] token = MeRequestReader.bearer(request);
        try {
            String client = MeRequestReader.client(request);
            return ResponseEntity.ok().cacheControl(CacheControl.noStore()).body(invoke(() -> service().confirmArrival(token, client, id)));
        } finally { Arrays.fill(token, '\0'); }
    }

    /** The driver's money that waits for the arrival of his passengers on board: {totalXaf, seats}. */
    @GetMapping(path = "/api/v1/driver/voyage-money", produces = MediaType.APPLICATION_JSON_VALUE)
    public ResponseEntity<PersistentVoyageService.Waiting> waiting(HttpServletRequest request) throws IOException {
        MeRequestReader.emptyGet(request);
        char[] token = MeRequestReader.bearer(request);
        try {
            String client = MeRequestReader.client(request);
            return ResponseEntity.ok().cacheControl(CacheControl.noStore()).body(invoke(() -> service().waiting(token, client)));
        } finally { Arrays.fill(token, '\0'); }
    }

    /**
     * K80, exactly {from?, to?, day?, cursor?}, all texts: the upcoming voyages that go from one place to another on a day
     * (« 2026-12-23 », in Cameroon), twenty at a time with the calculated times; {@code next} asks for the following ones.
     */
    @PostMapping(path = "/api/v1/voyages/search", consumes = MediaType.APPLICATION_JSON_VALUE, produces = MediaType.APPLICATION_JSON_VALUE)
    public ResponseEntity<PersistentVoyageService.SearchPage> search(HttpServletRequest request) throws IOException {
        Map<String, String> asked = PlaceController.read(request, Set.of(), Set.of("from", "to", "day", "cursor"));
        java.time.LocalDate day = day(asked.get("day"));
        char[] token = MeRequestReader.bearer(request);
        try {
            String client = MeRequestReader.client(request);
            return ResponseEntity.ok().cacheControl(CacheControl.noStore())
                    .body(invoke(() -> service().search(token, client, asked.get("from"), asked.get("to"), day, asked.get("cursor"))));
        } finally { Arrays.fill(token, '\0'); }
    }
    private static java.time.LocalDate day(String text) {
        if (text == null) return null;
        if (!text.matches("[0-9]{4}-[0-9]{2}-[0-9]{2}")) throw LoginRequestReader.invalid();
        try { return java.time.LocalDate.parse(text); } catch (DateTimeParseException wrong) { throw LoginRequestReader.invalid(); }
    }

    /** K80: the car, its plate, its driver's first name and the meeting place, for the passenger of a paid seat only. */
    @GetMapping(path = "/api/v1/voyage-reservations/{reservationId}/car", produces = MediaType.APPLICATION_JSON_VALUE)
    public ResponseEntity<PersistentVoyageService.CarView> car(@PathVariable String reservationId, HttpServletRequest request) throws IOException {
        UUID id = LoginRequestReader.uuid(reservationId);
        MeRequestReader.emptyGet(request);
        char[] token = MeRequestReader.bearer(request);
        try {
            String client = MeRequestReader.client(request);
            return ResponseEntity.ok().cacheControl(CacheControl.noStore()).body(invoke(() -> service().car(token, client, id)));
        } finally { Arrays.fill(token, '\0'); }
    }

    /** Naturally idempotent: a second cancellation returns the reservation unchanged. */
    @PostMapping(path = "/api/v1/voyage-reservations/{reservationId}/cancellations", produces = MediaType.APPLICATION_JSON_VALUE)
    public ResponseEntity<PersistentVoyageService.ReservationView> cancelReservation(@PathVariable String reservationId,
            HttpServletRequest request) throws IOException {
        UUID id = LoginRequestReader.uuid(reservationId);
        LoginRequestReader.emptyBody(request);
        char[] token = MeRequestReader.bearer(request);
        try {
            String client = MeRequestReader.client(request);
            return ResponseEntity.ok().cacheControl(CacheControl.noStore()).body(invoke(() -> service().cancelReservation(token, client, id)).withoutArrival());
        } finally { Arrays.fill(token, '\0'); }
    }

    /**
     * Founder, 22 December 2026: {@code ?heures=1} asks for the calculated times (K78); an app from before 22 December asks
     * nothing and reads the voyages exactly as before. Any other query is refused, as before.
     */
    private static boolean timesAsked(HttpServletRequest request) throws IOException { return asked(request, "heures=1"); }
    /** The same for {@code ?arrivee=1}, where the money of a seat on board is (22 December 2026). */
    private static boolean asked(HttpServletRequest request, String only) throws IOException {
        String query = request.getQueryString();
        if (query != null && !query.equals(only)) throw LoginRequestReader.invalid();
        MeRequestReader.emptyGet(new jakarta.servlet.http.HttpServletRequestWrapper(request) {
            @Override public String getQueryString() { return null; }
        });
        return query != null;
    }

    private static List<PersistentVoyageService.VoyageView> shown(List<PersistentVoyageService.VoyageView> voyages, boolean times) {
        return times ? voyages : voyages.stream().map(PersistentVoyageService.VoyageView::withoutTimes).toList();
    }

    private static int[] reservation(HttpServletRequest request) throws IOException {
        if (request.getQueryString() != null) throw LoginRequestReader.invalid();
        byte[] body = request.getInputStream().readNBytes(257);
        try {
            if (body.length > 256) throw new ResponseStatusException(HttpStatus.CONTENT_TOO_LARGE);
            try (JsonParser parser = JSON.createParser(new InputStreamReader(new ByteArrayInputStream(body),
                    StandardCharsets.UTF_8.newDecoder().onMalformedInput(CodingErrorAction.REPORT)))) {
                if (parser.nextToken() != JsonToken.START_OBJECT) throw LoginRequestReader.invalid();
                Map<String, Integer> fields = new HashMap<>();
                while (parser.nextToken() != JsonToken.END_OBJECT) {
                    String name = parser.getString();
                    if (!Set.of("fromIndex", "toIndex", "seats").contains(name) || fields.containsKey(name)
                            || parser.nextToken() != JsonToken.VALUE_NUMBER_INT || !parser.getText().matches("[0-5]")) {
                        throw LoginRequestReader.invalid();
                    }
                    fields.put(name, Integer.parseInt(parser.getText()));
                }
                if (fields.size() != 3 || parser.nextToken() != null) throw LoginRequestReader.invalid();
                return new int[] { fields.get("fromIndex"), fields.get("toIndex"), fields.get("seats") };
            } catch (JacksonException hidden) {
                throw LoginRequestReader.invalid();
            }
        } finally { Arrays.fill(body, (byte) 0); }
    }

    /**
     * Exactly {stops:[{place, plannedAt}], seats, prices:{"0-1": int, ...}}; plannedAt is an ISO instant in UTC. The
     * announced breaks, {shortBreaks, mealBreaks}, may be left out (an app from before 15 December 2026). Or, since 22
     * December 2026 (K78), {departureAt, stops:[{placeId, detail?, waitMinutes}], seats, prices, ...}: no other time at all.
     */
    static PublishInput read(HttpServletRequest request) throws IOException {
        if (request.getQueryString() != null) throw LoginRequestReader.invalid();
        String encoding = request.getHeader("Content-Encoding");
        if (encoding != null && !"identity".equalsIgnoreCase(encoding)) throw new ResponseStatusException(HttpStatus.UNSUPPORTED_MEDIA_TYPE);
        byte[] body = request.getInputStream().readNBytes(MAX_BODY + 1);
        try {
            if (body.length > MAX_BODY) throw new ResponseStatusException(HttpStatus.CONTENT_TOO_LARGE);
            var decoder = StandardCharsets.UTF_8.newDecoder().onMalformedInput(CodingErrorAction.REPORT)
                    .onUnmappableCharacter(CodingErrorAction.REPORT);
            try (var reader = new InputStreamReader(new ByteArrayInputStream(body), decoder);
                    JsonParser parser = JSON.createParser(reader)) {
                if (parser.nextToken() != JsonToken.START_OBJECT) throw LoginRequestReader.invalid();
                List<Map<String, VoyageTimesController.Raw>> stops = null;
                Instant departure = null;
                Integer seats = null, shortBreaks = null, mealBreaks = null;
                Map<String, Integer> prices = null;
                while (parser.nextToken() != JsonToken.END_OBJECT) {
                    if (parser.currentToken() != JsonToken.PROPERTY_NAME) throw LoginRequestReader.invalid();
                    String name = parser.getString();
                    JsonToken value = parser.nextToken();
                    switch (name) {
                        case "stops" -> {
                            if (stops != null || value != JsonToken.START_ARRAY) throw LoginRequestReader.invalid();
                            stops = VoyageTimesController.rawStops(parser);
                        }
                        case "departureAt" -> {
                            if (departure != null || value != JsonToken.VALUE_STRING) throw LoginRequestReader.invalid();
                            departure = VoyageTimesController.instant(parser.getString());
                        }
                        case "seats" -> {
                            if (seats != null || value != JsonToken.VALUE_NUMBER_INT || !parser.getText().matches("[1-9]|[12][0-9]|30")) throw LoginRequestReader.invalid();
                            seats = Integer.parseInt(parser.getText());
                        }
                        case "prices" -> {
                            if (prices != null || value != JsonToken.START_OBJECT) throw LoginRequestReader.invalid();
                            prices = prices(parser);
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
                if (stops == null || seats == null || prices == null || parser.nextToken() != null) throw LoginRequestReader.invalid();
                int breaks = shortBreaks == null ? 0 : shortBreaks, meals = mealBreaks == null ? 0 : mealBreaks;
                return departure != null ? new PublishInput(null, seats, prices, breaks, meals, departure, VoyageTimesController.plannedStops(stops))
                        : new PublishInput(typedStops(stops), seats, prices, breaks, meals, null, null);
            } catch (JacksonException | IllegalArgumentException | DateTimeParseException | IOException hidden) {
                throw LoginRequestReader.invalid();
            }
        } finally { Arrays.fill(body, (byte) 0); }
    }

    /** Each stop exactly {place, plannedAt}, both strings. */
    private static List<PersistentVoyageService.Stop> typedStops(List<Map<String, VoyageTimesController.Raw>> raw) {
        List<PersistentVoyageService.Stop> stops = new ArrayList<>();
        for (var item : raw) {
            var place = item.get("place");
            var at = item.get("plannedAt");
            if (item.size() != 2 || place == null || at == null || place.number() || at.number()
                    || !at.text().matches("\\d{4}-\\d{2}-\\d{2}T\\d{2}:\\d{2}(:\\d{2})?Z")) {
                throw LoginRequestReader.invalid();
            }
            stops.add(new PersistentVoyageService.Stop(place.text(), Instant.parse(at.text())));
        }
        return stops;
    }

    private static Map<String, Integer> prices(JsonParser parser) {
        Map<String, Integer> prices = new HashMap<>();
        while (parser.nextToken() != JsonToken.END_OBJECT) {
            String pair = parser.getString();
            if (!pair.matches("[0-5]-[0-5]") || prices.containsKey(pair) || parser.nextToken() != JsonToken.VALUE_NUMBER_INT
                    || !parser.getText().matches("[1-9][0-9]{0,4}") || prices.size() >= 15) {
                throw LoginRequestReader.invalid();
            }
            int price = Integer.parseInt(parser.getText());
            if (price > VoyageRules.MAX_SEAT_PRICE_XAF) throw LoginRequestReader.invalid();
            prices.put(pair, price);
        }
        return prices;
    }

    private PersistentVoyageService service() {
        var service = services.getIfAvailable();
        if (service == null) throw new ResponseStatusException(HttpStatus.SERVICE_UNAVAILABLE);
        return service;
    }
    static <T> T invoke(Supplier<T> operation) {
        try { return operation.get(); }
        catch (SessionException error) {
            throw new ResponseStatusException(error.code() == SessionException.Code.SERVICE_UNAVAILABLE
                    ? HttpStatus.SERVICE_UNAVAILABLE : HttpStatus.UNAUTHORIZED);
        } catch (VoyageException error) {
            HttpStatus status = switch (error.code()) {
                case INVALID_REQUEST, UNKNOWN_PLACE -> HttpStatus.BAD_REQUEST;
                case DRIVER_NOT_ALLOWED -> HttpStatus.FORBIDDEN;
                case TOO_MANY_SEATS, OWN_VOYAGE, DEPARTED -> HttpStatus.UNPROCESSABLE_CONTENT;
                case NOT_ENOUGH_SEATS, ALREADY_BOARDED, NOT_PAID, NOT_ON_ROAD, ABSENCE_NOT_PROVEN -> HttpStatus.CONFLICT;
                case WRONG_CODE, TOO_EARLY -> HttpStatus.UNPROCESSABLE_CONTENT;
                case BOARDING_LOCKED -> HttpStatus.TOO_MANY_REQUESTS;
                case NOT_FOUND -> HttpStatus.NOT_FOUND;
                case IDEMPOTENCY_KEY_REUSED -> HttpStatus.CONFLICT;
                case SERVICE_UNAVAILABLE, ROUTE_UNAVAILABLE -> HttpStatus.SERVICE_UNAVAILABLE;
                case NO_ROAD, CONTACT_BLOCKED -> HttpStatus.UNPROCESSABLE_CONTENT;
                case RATE_LIMITED, UNPAID_WAITING, UNPAID_PAUSE -> HttpStatus.TOO_MANY_REQUESTS;
            };
            throw new ProfileHttpException(status, error.code() == VoyageException.Code.NOT_FOUND ? "RESOURCE_NOT_FOUND" : error.code().name(),
                    error.retryAfterSeconds());
        }
    }
}
