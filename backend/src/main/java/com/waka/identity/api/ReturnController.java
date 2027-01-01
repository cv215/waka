package com.waka.identity.api;

import com.waka.geo.GeoPoint;
import com.waka.identity.session.SessionException;
import com.waka.mobility.incident.LostItemReturns;
import com.waka.mobility.incident.ReturnException;
import com.waka.mobility.quote.QuoteException;
import com.waka.mobility.ride.PersistentRideService;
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
import org.springframework.web.bind.annotation.RestController;
import org.springframework.web.server.ResponseStatusException;
import tools.jackson.core.JacksonException;
import tools.jackson.core.JsonParser;
import tools.jackson.core.JsonToken;
import tools.jackson.core.json.JsonFactory;

/**
 * K116 (founder, 31 December 2026): the paid return of something forgotten, for the client and the driver of the trip. It opens with
 * the client's « lost_item » report ({@link IncidentController}) and is paid as a ride is ({@link PaymentController}, purpose
 * « return »). A price sent by a phone is not a field of these routes: it is refused.
 */
@RestController
public final class ReturnController {
    private static final JsonFactory JSON = new JsonFactory();
    private final ObjectProvider<LostItemReturns> services;
    public ReturnController(ObjectProvider<LostItemReturns> services) { this.services = services; }

    @GetMapping(path = "/api/v1/me/returns", produces = MediaType.APPLICATION_JSON_VALUE)
    public ResponseEntity<List<LostItemReturns.ReturnView>> mine(HttpServletRequest request) throws IOException {
        MeRequestReader.emptyGet(request);
        return call(request, (token, phone) -> service().mine(token, phone));
    }

    @GetMapping(path = "/api/v1/returns/{returnId}", produces = MediaType.APPLICATION_JSON_VALUE)
    public ResponseEntity<LostItemReturns.ReturnView> look(@PathVariable String returnId, HttpServletRequest request) throws IOException {
        UUID id = LoginRequestReader.uuid(returnId);
        MeRequestReader.emptyGet(request);
        return call(request, (token, phone) -> service().look(token, phone, id));
    }

    /** The road from the car to the client while it comes to him: {path} (encoded polyline) or null. */
    @GetMapping(path = "/api/v1/returns/{returnId}/driver-way", produces = MediaType.APPLICATION_JSON_VALUE)
    public ResponseEntity<PersistentRideService.DriverWay> driverWay(@PathVariable String returnId, HttpServletRequest request) throws IOException {
        UUID id = LoginRequestReader.uuid(returnId);
        MeRequestReader.emptyGet(request);
        return call(request, (token, phone) -> service().driverWay(token, phone, id));
    }

    /** Body {found, latitude?, longitude?}: the position of the driver's phone, only when he found it. */
    @PostMapping(path = "/api/v1/returns/{returnId}/driver-answers", consumes = MediaType.APPLICATION_JSON_VALUE, produces = MediaType.APPLICATION_JSON_VALUE)
    public ResponseEntity<LostItemReturns.ReturnView> answer(@PathVariable String returnId, HttpServletRequest request) throws IOException {
        UUID id = LoginRequestReader.uuid(returnId);
        Map<String, Object> body = read(request, Set.of("found"), Set.of("latitude", "longitude"));
        boolean found = (Boolean) body.get("found");
        GeoPoint here = place(body, false);
        if (here != null && !found) throw LoginRequestReader.invalid();
        return call(request, (token, phone) -> service().answer(token, phone, id, found, here));
    }

    /** Body {latitude, longitude}: where the client wants his object. The answer holds the price, frozen ten minutes. */
    @PostMapping(path = "/api/v1/returns/{returnId}/prices", consumes = MediaType.APPLICATION_JSON_VALUE, produces = MediaType.APPLICATION_JSON_VALUE)
    public ResponseEntity<LostItemReturns.ReturnView> price(@PathVariable String returnId, HttpServletRequest request) throws IOException {
        UUID id = LoginRequestReader.uuid(returnId);
        GeoPoint place = place(read(request, Set.of("latitude", "longitude"), Set.of()), true);
        return call(request, (token, phone) -> service().price(token, phone, id, place));
    }

    /** Body {action: leave|arrive|hand_over|give_up|client_absent|problem, code?: the client's six digits, for hand_over only}. */
    @PostMapping(path = "/api/v1/returns/{returnId}/driver-actions", consumes = MediaType.APPLICATION_JSON_VALUE, produces = MediaType.APPLICATION_JSON_VALUE)
    public ResponseEntity<LostItemReturns.ReturnView> driver(@PathVariable String returnId, HttpServletRequest request) throws IOException {
        UUID id = LoginRequestReader.uuid(returnId);
        Map<String, Object> body = read(request, Set.of("action"), Set.of("code"));
        return call(request, (token, phone) -> service().driverAction(token, phone, id, (String) body.get("action"), (String) body.get("code")));
    }

    /** Body {action: cancel|problem}. */
    @PostMapping(path = "/api/v1/returns/{returnId}/client-actions", consumes = MediaType.APPLICATION_JSON_VALUE, produces = MediaType.APPLICATION_JSON_VALUE)
    public ResponseEntity<LostItemReturns.ReturnView> client(@PathVariable String returnId, HttpServletRequest request) throws IOException {
        UUID id = LoginRequestReader.uuid(returnId);
        Map<String, Object> body = read(request, Set.of("action"), Set.of());
        return call(request, (token, phone) -> service().clientAction(token, phone, id, (String) body.get("action")));
    }

    static GeoPoint place(Map<String, Object> body, boolean required) {
        Object latitude = body.get("latitude"), longitude = body.get("longitude");
        if (latitude == null && longitude == null && !required) return null;
        if (latitude == null || longitude == null) throw LoginRequestReader.invalid();
        try { return new GeoPoint((BigDecimal) latitude, (BigDecimal) longitude); }
        catch (IllegalArgumentException outside) { throw LoginRequestReader.invalid(); }
    }

    /** A strict JSON object: these fields, once each, and no other. */
    static Map<String, Object> read(HttpServletRequest request, Set<String> required, Set<String> optional) throws IOException {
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
                    switch (name) {
                        case "latitude", "longitude" -> {
                            if ((value != JsonToken.VALUE_NUMBER_FLOAT && value != JsonToken.VALUE_NUMBER_INT)
                                    || !parser.getText().matches("-?(0|[1-9][0-9]{0,2})(\\.[0-9]{1,6})?")) throw LoginRequestReader.invalid();
                            fields.put(name, new BigDecimal(parser.getText()));
                        }
                        case "found" -> {
                            if (value != JsonToken.VALUE_TRUE && value != JsonToken.VALUE_FALSE) throw LoginRequestReader.invalid();
                            fields.put(name, value == JsonToken.VALUE_TRUE);
                        }
                        default -> {
                            if (value != JsonToken.VALUE_STRING) throw LoginRequestReader.invalid();
                            fields.put(name, parser.getString());
                        }
                    }
                }
                if (!fields.keySet().containsAll(required) || parser.nextToken() != null) throw LoginRequestReader.invalid();
                return fields;
            } catch (JacksonException hidden) {
                throw LoginRequestReader.invalid();
            }
        } finally { Arrays.fill(bytes, (byte) 0); }
    }

    @FunctionalInterface private interface Asked<T> { T of(char[] token, String phone); }
    private <T> ResponseEntity<T> call(HttpServletRequest request, Asked<T> asked) {
        char[] token = MeRequestReader.bearer(request);
        try {
            String phone = MeRequestReader.client(request);
            return ResponseEntity.ok().cacheControl(CacheControl.noStore()).body(invoke(() -> asked.of(token, phone)));
        } finally { Arrays.fill(token, '\0'); }
    }
    private LostItemReturns service() {
        var service = services.getIfAvailable();
        if (service == null) throw new ResponseStatusException(HttpStatus.SERVICE_UNAVAILABLE);
        return service;
    }

    static <T> T invoke(Supplier<T> operation) {
        try { return operation.get(); }
        catch (SessionException error) {
            throw new ResponseStatusException(error.code() == SessionException.Code.SERVICE_UNAVAILABLE ? HttpStatus.SERVICE_UNAVAILABLE : HttpStatus.UNAUTHORIZED);
        } catch (ReturnException error) {
            throw refused(error);
        } catch (QuoteException error) {
            HttpStatus status = switch (error.code()) {
                case INVALID_REQUEST -> HttpStatus.BAD_REQUEST;
                case OUTSIDE_SERVICE_AREA, NO_ROUTE, DISTANCE_OUT_OF_RANGE -> HttpStatus.UNPROCESSABLE_CONTENT;
                case IDEMPOTENCY_KEY_REUSED -> HttpStatus.CONFLICT;
                case TOO_MANY_REQUESTS -> HttpStatus.TOO_MANY_REQUESTS;
                case ROUTE_UNAVAILABLE, SERVICE_UNAVAILABLE -> HttpStatus.SERVICE_UNAVAILABLE;
            };
            throw new ProfileHttpException(status, error.code().name());
        }
    }
    static ProfileHttpException refused(ReturnException error) {
        HttpStatus status = switch (error.code()) {
            case INVALID_REQUEST -> HttpStatus.BAD_REQUEST;
            case NOT_FOUND -> HttpStatus.NOT_FOUND;
            case WRONG_CODE, POSITION_NEEDED -> HttpStatus.UNPROCESSABLE_CONTENT;
            case TOO_MANY_PLACES, TOO_MANY_PRICES -> HttpStatus.TOO_MANY_REQUESTS;
            case RETURN_CHANGED, DRIVER_UNAVAILABLE, DRIVER_RETURNING, PAYMENT_PENDING, RIDE_IN_PROGRESS, RETURN_IN_PROGRESS, TOO_EARLY, CODE_LOCKED, DANGER_REPORTED, TRIP_NOT_OVER -> HttpStatus.CONFLICT;
        };
        return new ProfileHttpException(status, error.code() == ReturnException.Code.NOT_FOUND ? "RESOURCE_NOT_FOUND" : error.code().name());
    }
}
