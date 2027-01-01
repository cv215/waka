package com.waka.identity.api;

import com.waka.geo.GeoPoint;
import com.waka.identity.session.SessionException;
import com.waka.mobility.ride.PersistentRideService;
import com.waka.mobility.ride.RideException;
import jakarta.servlet.http.HttpServletRequest;
import java.io.ByteArrayInputStream;
import java.io.IOException;
import java.io.InputStreamReader;
import java.math.BigDecimal;
import java.nio.charset.CodingErrorAction;
import java.nio.charset.StandardCharsets;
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
import org.springframework.web.bind.annotation.PutMapping;
import org.springframework.web.bind.annotation.RestController;
import org.springframework.web.server.ResponseStatusException;
import tools.jackson.core.JacksonException;
import tools.jackson.core.JsonParser;
import tools.jackson.core.JsonToken;
import tools.jackson.core.json.JsonFactory;

/** R13 city rides (K31): presence, search, proposals, the ride itself. No price or position time from the phone. */
@RestController
public final class RideController {
    private static final JsonFactory JSON = new JsonFactory();
    private final ObjectProvider<PersistentRideService> services;
    public RideController(ObjectProvider<PersistentRideService> services) { this.services = services; }

    /** Body {online, latitude?, longitude?, destinationLatitude?, destinationLongitude?}: the position time is the server's (R15 direction). */
    @PutMapping(path = "/api/v1/driver/presence", consumes = MediaType.APPLICATION_JSON_VALUE, produces = MediaType.APPLICATION_JSON_VALUE)
    public ResponseEntity<PersistentRideService.PresenceView> presence(HttpServletRequest request) throws IOException {
        Map<String, Object> body = read(request, Set.of("online"), Set.of("latitude", "longitude", "destinationLatitude", "destinationLongitude"));
        boolean online = (Boolean) body.get("online");
        GeoPoint where = point(body, "latitude", "longitude"), towards = point(body, "destinationLatitude", "destinationLongitude");
        if (towards != null && where == null) throw LoginRequestReader.invalid();
        return call(request, (token, client) -> service().presence(token, client, online, where, towards), HttpStatus.OK);
    }

    /** The route shapes of one of the driver's proposals (display only), computed once. */
    @GetMapping(path = "/api/v1/proposals/{proposalId}/paths", produces = MediaType.APPLICATION_JSON_VALUE)
    public ResponseEntity<PersistentRideService.ProposalPaths> proposalPaths(@PathVariable String proposalId, HttpServletRequest request) throws IOException {
        UUID id = LoginRequestReader.uuid(proposalId);
        MeRequestReader.emptyGet(request);
        return call(request, (token, client) -> service().proposalPaths(token, client, id), HttpStatus.OK);
    }

    /** R15: the rides the driver carries now. */
    /** The client's latest ended city rides, newest first (history). */
    @GetMapping(path = "/api/v1/me/rides", produces = MediaType.APPLICATION_JSON_VALUE)
    public ResponseEntity<List<PersistentRideService.PastRide>> pastRides(HttpServletRequest request) throws IOException {
        MeRequestReader.emptyGet(request);
        return call(request, (token, client) -> service().pastRides(token, client), HttpStatus.OK);
    }

    @GetMapping(path = "/api/v1/driver/rides", produces = MediaType.APPLICATION_JSON_VALUE)
    public ResponseEntity<List<PersistentRideService.RideView>> driverRides(HttpServletRequest request) throws IOException {
        // {@code ?identite=1} asks which clients have a verified identity (K84); an app from before reads the list unchanged.
        boolean identity = MeRequestReader.asked(request, "identite=1");
        return call(request, (token, client) -> service().driverRides(token, client, identity), HttpStatus.OK);
    }

    /** Founder, 22 December 2026 (K84): the rides the caller drove, for « Activité » in the driver app. */
    @GetMapping(path = "/api/v1/driver/past-rides", produces = MediaType.APPLICATION_JSON_VALUE)
    public ResponseEntity<List<PersistentRideService.DrivenRide>> drivenRides(HttpServletRequest request) throws IOException {
        MeRequestReader.emptyGet(request);
        return call(request, (token, client) -> service().drivenRides(token, client), HttpStatus.OK);
    }

    private static GeoPoint point(Map<String, Object> body, String latitude, String longitude) {
        if (!body.containsKey(latitude) && !body.containsKey(longitude)) return null;
        if (!(body.get(latitude) instanceof BigDecimal lat) || !(body.get(longitude) instanceof BigDecimal lon)) throw LoginRequestReader.invalid();
        try { return new GeoPoint(lat, lon); } catch (IllegalArgumentException hidden) { throw LoginRequestReader.invalid(); }
    }

    /** Body {quoteId}; Idempotency-Key. */
    @PostMapping(path = "/api/v1/searches", consumes = MediaType.APPLICATION_JSON_VALUE, produces = MediaType.APPLICATION_JSON_VALUE)
    public ResponseEntity<PersistentRideService.SearchView> search(HttpServletRequest request) throws IOException {
        UUID key = LoginRequestReader.key(request);
        UUID quote = LoginRequestReader.uuid((String) read(request, Set.of("quoteId"), Set.of()).get("quoteId"));
        char[] token = MeRequestReader.bearer(request);
        try {
            String client = MeRequestReader.client(request);
            var view = invoke(() -> service().search(token, client, key, quote));
            return ResponseEntity.status(view.idempotentReplay() ? HttpStatus.OK : HttpStatus.CREATED).cacheControl(CacheControl.noStore()).body(view);
        } finally { Arrays.fill(token, '\0'); }
    }

    /** Passenger map only. The server already has the pickup, so this never accepts a viewer-supplied map centre. */
    @GetMapping(path = "/api/v1/quotes/{quoteId}/nearby-cars", produces = MediaType.APPLICATION_JSON_VALUE)
    public ResponseEntity<List<GeoPoint>> nearQuote(@PathVariable String quoteId, HttpServletRequest request) throws IOException {
        UUID id = LoginRequestReader.uuid(quoteId);
        MeRequestReader.emptyGet(request);
        return call(request, (token, client) -> service().nearbyCars(token, client, id, false), HttpStatus.OK);
    }

    @GetMapping(path = "/api/v1/searches/{searchId}/nearby-cars", produces = MediaType.APPLICATION_JSON_VALUE)
    public ResponseEntity<List<GeoPoint>> nearSearch(@PathVariable String searchId, HttpServletRequest request) throws IOException {
        UUID id = LoginRequestReader.uuid(searchId);
        MeRequestReader.emptyGet(request);
        return call(request, (token, client) -> service().nearbyCars(token, client, id, true), HttpStatus.OK);
    }

    @GetMapping(path = "/api/v1/searches/{searchId}", produces = MediaType.APPLICATION_JSON_VALUE)
    public ResponseEntity<PersistentRideService.SearchView> readSearch(@PathVariable String searchId, HttpServletRequest request) throws IOException {
        UUID id = LoginRequestReader.uuid(searchId);
        MeRequestReader.emptyGet(request);
        return call(request, (token, client) -> service().readSearch(token, client, id), HttpStatus.OK);
    }

    /**
     * The caller's own search still looking for a car, with the same body as GET /searches/{id} (reading it advances it
     * the same way); 204 when there is none (after a driver's acceptance, the ride is in /me/active-ride).
     */
    @GetMapping(path = "/api/v1/me/current-search", produces = MediaType.APPLICATION_JSON_VALUE)
    public ResponseEntity<PersistentRideService.SearchView> currentSearch(HttpServletRequest request) throws IOException {
        MeRequestReader.emptyGet(request);
        var response = call(request, (token, client) -> service().currentSearch(token, client), HttpStatus.OK);
        if (response.getBody() == null) return ResponseEntity.noContent().cacheControl(CacheControl.noStore()).build();
        return response;
    }

    @PostMapping(path = "/api/v1/searches/{searchId}/cancellations", produces = MediaType.APPLICATION_JSON_VALUE)
    public ResponseEntity<PersistentRideService.SearchView> cancelSearch(@PathVariable String searchId, HttpServletRequest request) throws IOException {
        UUID id = LoginRequestReader.uuid(searchId);
        LoginRequestReader.emptyBody(request);
        return call(request, (token, client) -> service().cancelSearch(token, client, id), HttpStatus.OK);
    }

    @GetMapping(path = "/api/v1/driver/proposals", produces = MediaType.APPLICATION_JSON_VALUE)
    public ResponseEntity<List<PersistentRideService.ProposalView>> proposals(HttpServletRequest request) throws IOException {
        MeRequestReader.emptyGet(request);
        return call(request, (token, client) -> service().proposals(token, client), HttpStatus.OK);
    }

    /** R15: nearby clients off the driver's way, approximate points (red, faint on his map). */
    @GetMapping(path = "/api/v1/driver/nearby", produces = MediaType.APPLICATION_JSON_VALUE)
    public ResponseEntity<List<PersistentRideService.NearbyView>> nearby(HttpServletRequest request) throws IOException {
        MeRequestReader.emptyGet(request);
        return call(request, (token, client) -> service().nearby(token, client), HttpStatus.OK);
    }

    /** The driver takes one of them: 201 with the ride, as an accepted proposal. */
    @PostMapping(path = "/api/v1/driver/nearby/{searchId}/takes", produces = MediaType.APPLICATION_JSON_VALUE)
    public ResponseEntity<PersistentRideService.RideView> take(@PathVariable String searchId, HttpServletRequest request) throws IOException {
        UUID id = LoginRequestReader.uuid(searchId);
        LoginRequestReader.emptyBody(request);
        return call(request, (token, client) -> service().take(token, client, id), HttpStatus.CREATED);
    }

    /** Body {action: accept|refuse}; 201 with the ride on acceptance, 204 on refusal. */
    @PostMapping(path = "/api/v1/proposals/{proposalId}/responses", consumes = MediaType.APPLICATION_JSON_VALUE,
            produces = MediaType.APPLICATION_JSON_VALUE)
    public ResponseEntity<PersistentRideService.RideView> respond(@PathVariable String proposalId, HttpServletRequest request) throws IOException {
        UUID id = LoginRequestReader.uuid(proposalId);
        String action = (String) read(request, Set.of("action"), Set.of()).get("action");
        if (!"accept".equals(action) && !"refuse".equals(action)) throw LoginRequestReader.invalid();
        char[] token = MeRequestReader.bearer(request);
        try {
            String client = MeRequestReader.client(request);
            var ride = invoke(() -> service().respond(token, client, id, "accept".equals(action)));
            return ride == null ? ResponseEntity.noContent().cacheControl(CacheControl.noStore()).build()
                    : ResponseEntity.status(HttpStatus.CREATED).cacheControl(CacheControl.noStore()).body(ride);
        } finally { Arrays.fill(token, '\0'); }
    }

    /** The account's ride in progress (as client or driver); 404 when there is none. */
    @GetMapping(path = "/api/v1/me/active-ride", produces = MediaType.APPLICATION_JSON_VALUE)
    public ResponseEntity<PersistentRideService.RideView> activeRide(HttpServletRequest request) throws IOException {
        MeRequestReader.emptyGet(request);
        var response = call(request, (token, client) -> service().activeRide(token, client), HttpStatus.OK);
        if (response.getBody() == null) throw new ProfileHttpException(HttpStatus.NOT_FOUND, "RESOURCE_NOT_FOUND");
        return response;
    }

    @GetMapping(path = "/api/v1/rides/{rideId}", produces = MediaType.APPLICATION_JSON_VALUE)
    public ResponseEntity<PersistentRideService.RideView> ride(@PathVariable String rideId, HttpServletRequest request) throws IOException {
        UUID id = LoginRequestReader.uuid(rideId);
        MeRequestReader.emptyGet(request);
        return call(request, (token, client) -> service().ride(token, client, id), HttpStatus.OK);
    }

    /** The road from the car to the meeting point, for the client of a paid ride only: {path}, null when there is none. */
    @GetMapping(path = "/api/v1/rides/{rideId}/driver-way", produces = MediaType.APPLICATION_JSON_VALUE)
    public ResponseEntity<PersistentRideService.DriverWay> driverWay(@PathVariable String rideId, HttpServletRequest request) throws IOException {
        UUID id = LoginRequestReader.uuid(rideId);
        MeRequestReader.emptyGet(request);
        return call(request, (token, client) -> service().driverWay(token, client, id), HttpStatus.OK);
    }

    /** Body {action: arrive|board|finish|client_absent|cancel, boardingCode?}. */
    @PostMapping(path = "/api/v1/rides/{rideId}/driver-actions", consumes = MediaType.APPLICATION_JSON_VALUE,
            produces = MediaType.APPLICATION_JSON_VALUE)
    public ResponseEntity<PersistentRideService.RideView> driverAction(@PathVariable String rideId, HttpServletRequest request) throws IOException {
        UUID id = LoginRequestReader.uuid(rideId);
        Map<String, Object> body = read(request, Set.of("action"), Set.of("boardingCode"));
        if (!Set.of("arrive", "board", "finish", "client_absent", "cancel").contains(body.get("action"))) throw LoginRequestReader.invalid();
        return call(request, (token, client) -> service().driverAction(token, client, id, (String) body.get("action"),
                (String) body.get("boardingCode")), HttpStatus.OK);
    }

    /** Body {latitude, longitude}: the client or the driver proposes another meeting point (founder, 9 December 2026). */
    @PostMapping(path = "/api/v1/rides/{rideId}/meeting-point", consumes = MediaType.APPLICATION_JSON_VALUE,
            produces = MediaType.APPLICATION_JSON_VALUE)
    public ResponseEntity<PersistentRideService.RideView> proposeMeetingPoint(@PathVariable String rideId, HttpServletRequest request) throws IOException {
        UUID id = LoginRequestReader.uuid(rideId);
        GeoPoint where = point(read(request, Set.of("latitude", "longitude"), Set.of()), "latitude", "longitude");
        return call(request, (token, client) -> service().proposeMeetingPoint(token, client, id, where), HttpStatus.OK);
    }

    /** Body {accept, latitude, longitude}: the other party answers the proposal it saw (the same point, or 409). */
    @PostMapping(path = "/api/v1/rides/{rideId}/meeting-point/answer", consumes = MediaType.APPLICATION_JSON_VALUE,
            produces = MediaType.APPLICATION_JSON_VALUE)
    public ResponseEntity<PersistentRideService.RideView> answerMeetingPoint(@PathVariable String rideId, HttpServletRequest request) throws IOException {
        UUID id = LoginRequestReader.uuid(rideId);
        Map<String, Object> body = read(request, Set.of("accept", "latitude", "longitude"), Set.of());
        if (!(body.get("accept") instanceof Boolean accept)) throw LoginRequestReader.invalid();
        GeoPoint where = point(body, "latitude", "longitude");
        return call(request, (token, client) -> service().answerMeetingPoint(token, client, id, accept, where), HttpStatus.OK);
    }

    @PostMapping(path = "/api/v1/rides/{rideId}/cancellations", produces = MediaType.APPLICATION_JSON_VALUE)
    public ResponseEntity<PersistentRideService.RideView> cancelByClient(@PathVariable String rideId, HttpServletRequest request) throws IOException {
        UUID id = LoginRequestReader.uuid(rideId);
        LoginRequestReader.emptyBody(request);
        return call(request, (token, client) -> service().cancelByClient(token, client, id), HttpStatus.OK);
    }

    /** The account's finished rides whose money waits for « Es-tu bien arrivé ? » (founder, 16 December 2026). */
    @GetMapping(path = "/api/v1/me/arrivals", produces = MediaType.APPLICATION_JSON_VALUE)
    public ResponseEntity<java.util.List<PersistentRideService.ArrivalView>> arrivals(HttpServletRequest request) throws IOException {
        MeRequestReader.emptyGet(request);
        return call(request, (token, client) -> service().arrivals(token, client), HttpStatus.OK);
    }

    /** Body {arrived}: the client of the ride answers, once. */
    @PostMapping(path = "/api/v1/rides/{rideId}/arrival-answer", consumes = MediaType.APPLICATION_JSON_VALUE,
            produces = MediaType.APPLICATION_JSON_VALUE)
    public ResponseEntity<PersistentRideService.ArrivalView> answerArrival(@PathVariable String rideId, HttpServletRequest request) throws IOException {
        UUID id = LoginRequestReader.uuid(rideId);
        if (!(read(request, Set.of("arrived"), Set.of()).get("arrived") instanceof Boolean arrived)) throw LoginRequestReader.invalid();
        return call(request, (token, client) -> service().answerArrival(token, client, id, arrived), HttpStatus.OK);
    }

    /**
     * Body {latitude, longitude}: where the phone of the ride's client is, near the arrival or just after the end (founder,
     * 31 December 2026: « GPS du client s'il est au bon endroit »). 204, whether it counts or not.
     */
    @PostMapping(path = "/api/v1/rides/{rideId}/arrival-position", consumes = MediaType.APPLICATION_JSON_VALUE)
    public ResponseEntity<Void> arrivalPosition(@PathVariable String rideId, HttpServletRequest request) throws IOException {
        UUID id = LoginRequestReader.uuid(rideId);
        GeoPoint where = point(read(request, Set.of("latitude", "longitude"), Set.of()), "latitude", "longitude");
        return call(request, (token, client) -> { service().clientAtArrival(token, client, id, where); return null; }, HttpStatus.NO_CONTENT);
    }

    private interface Call<T> { T apply(char[] token, String client); }
    private <T> ResponseEntity<T> call(HttpServletRequest request, Call<T> call, HttpStatus status) {
        char[] token = MeRequestReader.bearer(request);
        try {
            String client = MeRequestReader.client(request);
            return ResponseEntity.status(status).cacheControl(CacheControl.noStore()).body(invoke(() -> call.apply(token, client)));
        } finally { Arrays.fill(token, '\0'); }
    }

    /** Exact fields: strings, booleans, or plain decimals (at most six decimals) for latitude/longitude. */
    private static Map<String, Object> read(HttpServletRequest request, Set<String> required, Set<String> optional) throws IOException {
        if (request.getQueryString() != null) throw LoginRequestReader.invalid();
        byte[] bytes = request.getInputStream().readNBytes(1025);
        try {
            if (bytes.length > 1024) throw new ResponseStatusException(HttpStatus.CONTENT_TOO_LARGE);
            try (JsonParser parser = JSON.createParser(new InputStreamReader(new ByteArrayInputStream(bytes),
                    StandardCharsets.UTF_8.newDecoder().onMalformedInput(CodingErrorAction.REPORT)))) {
                if (parser.nextToken() != JsonToken.START_OBJECT) throw LoginRequestReader.invalid();
                Map<String, Object> fields = new HashMap<>();
                while (parser.nextToken() != JsonToken.END_OBJECT) {
                    String name = parser.getString();
                    JsonToken value = parser.nextToken();
                    if (!(required.contains(name) || optional.contains(name)) || fields.containsKey(name)) throw LoginRequestReader.invalid();
                    if (name.endsWith("atitude") || name.endsWith("ongitude")) {
                        if ((value != JsonToken.VALUE_NUMBER_FLOAT && value != JsonToken.VALUE_NUMBER_INT)
                                || !parser.getText().matches("-?(0|[1-9][0-9]{0,2})(\\.[0-9]{1,6})?")) throw LoginRequestReader.invalid();
                        fields.put(name, new BigDecimal(parser.getText()));
                    } else if ("online".equals(name) || "accept".equals(name) || "arrived".equals(name)) {
                        if (value != JsonToken.VALUE_TRUE && value != JsonToken.VALUE_FALSE) throw LoginRequestReader.invalid();
                        fields.put(name, value == JsonToken.VALUE_TRUE);
                    } else if (value == JsonToken.VALUE_STRING) {
                        fields.put(name, parser.getString());
                    } else {
                        throw LoginRequestReader.invalid();
                    }
                }
                if (!fields.keySet().containsAll(required) || parser.nextToken() != null) throw LoginRequestReader.invalid();
                return fields;
            } catch (JacksonException hidden) {
                throw LoginRequestReader.invalid();
            }
        } finally { Arrays.fill(bytes, (byte) 0); }
    }

    private PersistentRideService service() {
        var service = services.getIfAvailable();
        if (service == null) throw new ResponseStatusException(HttpStatus.SERVICE_UNAVAILABLE);
        return service;
    }
    private static <T> T invoke(Supplier<T> operation) {
        try { return operation.get(); }
        catch (SessionException error) {
            throw new ResponseStatusException(error.code() == SessionException.Code.SERVICE_UNAVAILABLE
                    ? HttpStatus.SERVICE_UNAVAILABLE : HttpStatus.UNAUTHORIZED);
        } catch (RideException error) {
            HttpStatus status = switch (error.code()) {
                case INVALID_REQUEST -> HttpStatus.BAD_REQUEST;
                case NOT_FOUND -> HttpStatus.NOT_FOUND;
                case DRIVER_NOT_ALLOWED -> HttpStatus.FORBIDDEN;
                case QUOTE_EXPIRED, PROPOSAL_EXPIRED, CAR_BUSY, NOT_PAID, NOT_BOARDED, NOT_ARRIVED, ALREADY_BOARDED, TOO_FAR -> HttpStatus.CONFLICT;
                case MEETING_CLOSED, NO_PROPOSAL, PROPOSAL_CHANGED, ARRIVAL_NOT_ASKED, ALREADY_ANSWERED, ANSWER_CLOSED -> HttpStatus.CONFLICT;
                case WRONG_CODE, TOO_EARLY, MEETING_TOO_FAR -> HttpStatus.UNPROCESSABLE_CONTENT;
                case BOARDING_LOCKED, TOO_MANY_CHANGES -> HttpStatus.TOO_MANY_REQUESTS;
                case SERVICE_UNAVAILABLE -> HttpStatus.SERVICE_UNAVAILABLE;
            };
            throw new ProfileHttpException(status, error.code() == RideException.Code.NOT_FOUND ? "RESOURCE_NOT_FOUND" : error.code().name());
        }
    }
}
