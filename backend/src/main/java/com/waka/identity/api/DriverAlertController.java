package com.waka.identity.api;

import com.waka.identity.session.SessionException;
import com.waka.notifications.DriverAlerts;
import jakarta.servlet.http.HttpServletRequest;
import java.io.IOException;
import java.time.LocalDate;
import java.time.format.DateTimeParseException;
import java.util.Arrays;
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

/**
 * Founder, 4 and 5 December 2026: the driver's switch for « courses près de moi », and the clients' intercity requests
 * that reach the drivers making that trip. Only the caller's own switch and own requests, never another account's.
 */
@RestController
public final class DriverAlertController {
    private final ObjectProvider<DriverAlerts> services;
    public DriverAlertController(ObjectProvider<DriverAlerts> services) { this.services = services; }

    @GetMapping(path = "/api/v1/driver/alert-settings", produces = MediaType.APPLICATION_JSON_VALUE)
    public ResponseEntity<Map<String, Boolean>> settings(HttpServletRequest request) throws IOException {
        MeRequestReader.emptyGet(request);
        char[] token = MeRequestReader.bearer(request);
        try {
            String client = MeRequestReader.client(request);
            boolean on = invoke(() -> service().nearbyAlerts(token, client));
            return ResponseEntity.ok().cacheControl(CacheControl.noStore()).body(Map.of("nearbyAlerts", on));
        } finally { Arrays.fill(token, '\0'); }
    }

    /** Exactly {nearbyAlerts: "on" | "off"}. */
    @PutMapping(path = "/api/v1/driver/alert-settings", consumes = MediaType.APPLICATION_JSON_VALUE, produces = MediaType.APPLICATION_JSON_VALUE)
    public ResponseEntity<Map<String, Boolean>> change(HttpServletRequest request) throws IOException {
        String value = LoginRequestReader.body(request, Set.of("nearbyAlerts")).get("nearbyAlerts");
        if (!"on".equals(value) && !"off".equals(value)) throw LoginRequestReader.invalid();
        char[] token = MeRequestReader.bearer(request);
        try {
            String client = MeRequestReader.client(request);
            boolean on = invoke(() -> service().changeNearbyAlerts(token, client, "on".equals(value)));
            return ResponseEntity.ok().cacheControl(CacheControl.noStore()).body(Map.of("nearbyAlerts", on));
        } finally { Arrays.fill(token, '\0'); }
    }

    /** Exactly {fromPlace, toPlace, travelDay: "YYYY-MM-DD", seats: "1".."5"}, with an Idempotency-Key. */
    @PostMapping(path = "/api/v1/voyage-requests", consumes = MediaType.APPLICATION_JSON_VALUE, produces = MediaType.APPLICATION_JSON_VALUE)
    public ResponseEntity<DriverAlerts.RequestView> request(HttpServletRequest request) throws IOException {
        UUID key = LoginRequestReader.key(request);
        Map<String, String> body = LoginRequestReader.body(request, Set.of("fromPlace", "toPlace", "travelDay", "seats"));
        if (!body.get("travelDay").matches("\\d{4}-\\d{2}-\\d{2}") || !body.get("seats").matches("[1-5]")) throw LoginRequestReader.invalid();
        LocalDate day;
        try { day = LocalDate.parse(body.get("travelDay")); } catch (DateTimeParseException wrong) { throw LoginRequestReader.invalid(); }
        int seats = Integer.parseInt(body.get("seats"));
        char[] token = MeRequestReader.bearer(request);
        try {
            String client = MeRequestReader.client(request);
            var made = invoke(() -> service().request(token, client, key, body.get("fromPlace"), body.get("toPlace"), day, seats));
            return ResponseEntity.status(made.idempotentReplay() ? HttpStatus.OK : HttpStatus.CREATED).cacheControl(CacheControl.noStore()).body(made);
        } finally { Arrays.fill(token, '\0'); }
    }

    @GetMapping(path = "/api/v1/me/voyage-requests", produces = MediaType.APPLICATION_JSON_VALUE)
    public ResponseEntity<List<DriverAlerts.RequestView>> mine(HttpServletRequest request) throws IOException {
        MeRequestReader.emptyGet(request);
        char[] token = MeRequestReader.bearer(request);
        try {
            String client = MeRequestReader.client(request);
            return ResponseEntity.ok().cacheControl(CacheControl.noStore()).body(invoke(() -> service().myRequests(token, client)));
        } finally { Arrays.fill(token, '\0'); }
    }

    /** Naturally idempotent; another client's request answers « not found ». */
    @PostMapping(path = "/api/v1/voyage-requests/{requestId}/cancellations", produces = MediaType.APPLICATION_JSON_VALUE)
    public ResponseEntity<DriverAlerts.RequestView> cancel(@PathVariable String requestId, HttpServletRequest request) throws IOException {
        UUID id = LoginRequestReader.uuid(requestId);
        LoginRequestReader.emptyBody(request);
        char[] token = MeRequestReader.bearer(request);
        try {
            String client = MeRequestReader.client(request);
            return ResponseEntity.ok().cacheControl(CacheControl.noStore()).body(invoke(() -> service().cancelRequest(token, client, id)));
        } finally { Arrays.fill(token, '\0'); }
    }

    private DriverAlerts service() {
        DriverAlerts service = services.getIfAvailable();
        if (service == null) throw new ResponseStatusException(HttpStatus.SERVICE_UNAVAILABLE);
        return service;
    }

    private static <T> T invoke(Supplier<T> operation) {
        try { return operation.get(); }
        catch (SessionException error) {
            throw new ResponseStatusException(error.code() == SessionException.Code.SERVICE_UNAVAILABLE
                    ? HttpStatus.SERVICE_UNAVAILABLE : HttpStatus.UNAUTHORIZED);
        } catch (DriverAlerts.AlertException error) {
            HttpStatus status = switch (error.code()) {
                case INVALID_REQUEST -> HttpStatus.BAD_REQUEST;
                case NOT_FOUND -> HttpStatus.NOT_FOUND;
                case TOO_MANY_REQUESTS -> HttpStatus.TOO_MANY_REQUESTS;
                case IDEMPOTENCY_KEY_REUSED -> HttpStatus.CONFLICT;
            };
            throw new ProfileHttpException(status, error.code() == DriverAlerts.AlertException.Code.NOT_FOUND ? "RESOURCE_NOT_FOUND" : error.code().name());
        }
    }
}
