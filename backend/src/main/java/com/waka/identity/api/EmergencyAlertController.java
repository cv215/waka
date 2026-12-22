package com.waka.identity.api;

import com.waka.geo.GeoPoint;
import com.waka.identity.session.SessionException;
import com.waka.mobility.incident.EmergencyAlerts;
import com.waka.mobility.incident.IncidentException;
import com.waka.mobility.incident.PersistentIncidentService;
import jakarta.servlet.http.HttpServletRequest;
import java.io.ByteArrayInputStream;
import java.io.IOException;
import java.io.InputStreamReader;
import java.math.BigDecimal;
import java.nio.charset.CodingErrorAction;
import java.nio.charset.StandardCharsets;
import java.util.Arrays;
import java.util.HashMap;
import java.util.Map;
import java.util.Set;
import java.util.UUID;
import java.util.function.Supplier;
import org.springframework.beans.factory.ObjectProvider;
import org.springframework.http.CacheControl;
import org.springframework.http.HttpStatus;
import org.springframework.http.MediaType;
import org.springframework.http.ResponseEntity;
import org.springframework.web.bind.annotation.PathVariable;
import org.springframework.web.bind.annotation.PostMapping;
import org.springframework.web.bind.annotation.PutMapping;
import org.springframework.web.bind.annotation.RestController;
import org.springframework.web.server.ResponseStatusException;
import tools.jackson.core.JacksonException;
import tools.jackson.core.JsonParser;
import tools.jackson.core.JsonToken;
import tools.jackson.core.json.JsonFactory;

/**
 * K82 (audit of 21 December 2026): the « Urgence » button also tells the team ({@link EmergencyAlerts}). The app shows
 * « l'équipe est prévenue » only for a 200 or a 201 of these routes. The answer never names the other party.
 */
@RestController
public final class EmergencyAlertController {
    private static final JsonFactory JSON = new JsonFactory();
    private static final int MAX_JSON = 512;
    /** Plain decimal degrees, at most six decimals, as for the driver's presence. */
    private static final String DEGREES = "-?(0|[1-9][0-9]{0,2})(\\.[0-9]{1,6})?";
    private final ObjectProvider<EmergencyAlerts> services;
    public EmergencyAlertController(ObjectProvider<EmergencyAlerts> services) { this.services = services; }

    /**
     * Body {reservationKind: voyage|ride, reservationId, called?: "117"|"113"|"118", latitude?, longitude?}, the two degrees
     * together. 201 for the first touch of this trip, 200 for the next ones and for the same key sent again. 404 for a trip
     * that is not the caller's, as for an unknown one.
     */
    @PostMapping(path = "/api/v1/emergency-alerts", consumes = MediaType.APPLICATION_JSON_VALUE, produces = MediaType.APPLICATION_JSON_VALUE)
    public ResponseEntity<EmergencyAlerts.Receipt> alert(HttpServletRequest request) throws IOException {
        UUID key = LoginRequestReader.key(request);
        Map<String, Object> body = read(request, Set.of("reservationKind", "reservationId"), Set.of("called", "latitude", "longitude"));
        String kind = (String) body.get("reservationKind"), called = (String) body.get("called");
        UUID reservation = LoginRequestReader.uuid((String) body.get("reservationId"));
        if (!PersistentIncidentService.RESERVATION_KINDS.contains(kind) || called != null && !EmergencyAlerts.NUMBERS.contains(called)) {
            throw LoginRequestReader.invalid();
        }
        GeoPoint position = body.get("latitude") == null && body.get("longitude") == null ? null : point(body);
        char[] token = MeRequestReader.bearer(request);
        try {
            String client = MeRequestReader.client(request);
            var receipt = invoke(() -> service().alert(token, client, key, kind, reservation, called, position));
            return ResponseEntity.status(receipt.idempotentReplay() || receipt.presses() > 1 ? HttpStatus.OK : HttpStatus.CREATED)
                    .cacheControl(CacheControl.noStore()).body(receipt);
        } finally { Arrays.fill(token, '\0'); }
    }

    /** Body exactly {latitude, longitude}: the position found after the touch. 404 for an alert that is not the caller's. */
    @PutMapping(path = "/api/v1/emergency-alerts/{alertId}/position", consumes = MediaType.APPLICATION_JSON_VALUE, produces = MediaType.APPLICATION_JSON_VALUE)
    public ResponseEntity<EmergencyAlerts.Receipt> position(@PathVariable String alertId, HttpServletRequest request) throws IOException {
        UUID id = LoginRequestReader.uuid(alertId);
        GeoPoint position = point(read(request, Set.of("latitude", "longitude"), Set.of()));
        char[] token = MeRequestReader.bearer(request);
        try {
            String client = MeRequestReader.client(request);
            return ResponseEntity.ok().cacheControl(CacheControl.noStore()).body(invoke(() -> service().locate(token, client, id, position)));
        } finally { Arrays.fill(token, '\0'); }
    }

    private static GeoPoint point(Map<String, Object> body) {
        try { return new GeoPoint((BigDecimal) body.get("latitude"), (BigDecimal) body.get("longitude")); }
        catch (IllegalArgumentException | NullPointerException hidden) { throw LoginRequestReader.invalid(); }
    }

    /** Exact fields, each once: strings, except the two degrees (plain numbers); an optional field may be null. */
    private static Map<String, Object> read(HttpServletRequest request, Set<String> required, Set<String> optional) throws IOException {
        if (request.getQueryString() != null) throw LoginRequestReader.invalid();
        byte[] bytes = request.getInputStream().readNBytes(MAX_JSON + 1);
        try {
            if (bytes.length > MAX_JSON) throw new ResponseStatusException(HttpStatus.CONTENT_TOO_LARGE);
            try (JsonParser parser = JSON.createParser(new InputStreamReader(new ByteArrayInputStream(bytes),
                    StandardCharsets.UTF_8.newDecoder().onMalformedInput(CodingErrorAction.REPORT).onUnmappableCharacter(CodingErrorAction.REPORT)))) {
                if (parser.nextToken() != JsonToken.START_OBJECT) throw LoginRequestReader.invalid();
                Map<String, Object> fields = new HashMap<>();
                while (parser.nextToken() != JsonToken.END_OBJECT) {
                    if (parser.currentToken() != JsonToken.PROPERTY_NAME) throw LoginRequestReader.invalid();
                    String name = parser.getString();
                    JsonToken value = parser.nextToken();
                    if (!(required.contains(name) || optional.contains(name)) || fields.containsKey(name)) throw LoginRequestReader.invalid();
                    if (value == JsonToken.VALUE_NULL && optional.contains(name)) {
                        fields.put(name, null);
                    } else if ("latitude".equals(name) || "longitude".equals(name)) {
                        if ((value != JsonToken.VALUE_NUMBER_FLOAT && value != JsonToken.VALUE_NUMBER_INT) || !parser.getText().matches(DEGREES)) {
                            throw LoginRequestReader.invalid();
                        }
                        fields.put(name, new BigDecimal(parser.getText()));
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

    private EmergencyAlerts service() {
        var service = services.getIfAvailable();
        if (service == null) throw new ResponseStatusException(HttpStatus.SERVICE_UNAVAILABLE);
        return service;
    }
    private static <T> T invoke(Supplier<T> operation) {
        try { return operation.get(); }
        catch (SessionException error) {
            throw new ResponseStatusException(error.code() == SessionException.Code.SERVICE_UNAVAILABLE
                    ? HttpStatus.SERVICE_UNAVAILABLE : HttpStatus.UNAUTHORIZED);
        } catch (IncidentException error) {
            HttpStatus status = switch (error.code()) {
                case INVALID_REQUEST -> HttpStatus.BAD_REQUEST;
                case NOT_FOUND -> HttpStatus.NOT_FOUND;
                case IDEMPOTENCY_KEY_REUSED, DECISION_FINAL -> HttpStatus.CONFLICT;
                case NOT_REPORTABLE, REPORT_WINDOW_CLOSED -> HttpStatus.UNPROCESSABLE_CONTENT;
                case TOO_MANY_REPORTS -> HttpStatus.TOO_MANY_REQUESTS;
                default -> HttpStatus.SERVICE_UNAVAILABLE;
            };
            throw new ProfileHttpException(status, error.code() == IncidentException.Code.NOT_FOUND ? "RESOURCE_NOT_FOUND" : error.code().name(),
                    error.retryAfterSeconds());
        }
    }
}
