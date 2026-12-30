package com.waka.identity.api;

import com.waka.drivers.VoyageSeatsException;
import com.waka.drivers.VoyageSeatsService;
import com.waka.identity.session.SessionException;
import jakarta.servlet.http.HttpServletRequest;
import java.io.IOException;
import java.util.Arrays;
import java.util.List;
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

/**
 * Founder, 11 December 2026: examiners set the passenger seats of a car for voyages only (up to 30). POST, not PUT: the
 * app's other origins may POST on /api/v1/** (see AdminWebCorsConfiguration). The driver's own maximum comes from the
 * session alone.
 */
@RestController
public final class VoyageSeatsController {
    private final ObjectProvider<VoyageSeatsService> services;
    public VoyageSeatsController(ObjectProvider<VoyageSeatsService> services) { this.services = services; }

    @GetMapping(path = "/api/v1/driver/voyage-seats", produces = MediaType.APPLICATION_JSON_VALUE)
    public ResponseEntity<VoyageSeatsService.DriverSeats> driverSeats(HttpServletRequest request) throws IOException {
        IdentityVideoController.noQuery(request);
        MeRequestReader.emptyGet(request);
        char[] token = MeRequestReader.bearer(request);
        try {
            String client = MeRequestReader.client(request);
            return ok(invoke(() -> service().driverSeats(token, client)));
        } finally { Arrays.fill(token, '\0'); }
    }

    @GetMapping(path = "/api/v1/admin/voyage-seats", produces = MediaType.APPLICATION_JSON_VALUE)
    public ResponseEntity<List<VoyageSeatsService.Item>> list(HttpServletRequest request) throws IOException {
        IdentityVideoController.noQuery(request);
        MeRequestReader.emptyGet(request);
        char[] token = MeRequestReader.bearer(request);
        char[] adminToken = AdminAccessController.adminToken(request);
        try {
            String client = MeRequestReader.client(request);
            return ok(invoke(() -> service().list(token, client, adminToken)));
        } finally { Arrays.fill(token, '\0'); Arrays.fill(adminToken, '\0'); }
    }

    /** Exactly {"seats": "6".."30"} to set, or {"seats": ""} to come back to the seats of the approved file. */
    @PostMapping(path = "/api/v1/admin/voyage-seats/{applicationId}", consumes = MediaType.APPLICATION_JSON_VALUE,
            produces = MediaType.APPLICATION_JSON_VALUE)
    public ResponseEntity<VoyageSeatsService.Item> set(@PathVariable String applicationId, HttpServletRequest request) throws IOException {
        UUID id = LoginRequestReader.uuid(applicationId);
        String text = LoginRequestReader.body(request, Set.of("seats")).get("seats");
        if (!text.isEmpty() && !text.matches("[6-9]|[12][0-9]|30")) throw LoginRequestReader.invalid();
        Integer seats = text.isEmpty() ? null : Integer.valueOf(text);
        char[] token = MeRequestReader.bearer(request);
        char[] adminToken = AdminAccessController.adminToken(request);
        try {
            String client = MeRequestReader.client(request);
            return ok(invoke(() -> service().set(token, client, adminToken, id, seats)));
        } finally { Arrays.fill(token, '\0'); Arrays.fill(adminToken, '\0'); }
    }

    private static <T> ResponseEntity<T> ok(T body) { return ResponseEntity.ok().cacheControl(CacheControl.noStore()).body(body); }

    private VoyageSeatsService service() {
        var service = services.getIfAvailable();
        if (service == null) throw new ResponseStatusException(HttpStatus.SERVICE_UNAVAILABLE);
        return service;
    }

    private static <T> T invoke(Supplier<T> operation) {
        try { return operation.get(); }
        catch (SessionException error) {
            throw new ResponseStatusException(error.code() == SessionException.Code.SERVICE_UNAVAILABLE
                    ? HttpStatus.SERVICE_UNAVAILABLE : HttpStatus.UNAUTHORIZED);
        } catch (VoyageSeatsException error) {
            HttpStatus status = switch (error.code()) {
                case INVALID_REQUEST -> HttpStatus.BAD_REQUEST;
                case DRIVER_NOT_ALLOWED, NOT_AUTHORIZED -> HttpStatus.FORBIDDEN;
                case TOO_MANY_SEATS -> HttpStatus.UNPROCESSABLE_CONTENT;
                case NOT_FOUND -> HttpStatus.NOT_FOUND;
                case INVALID_ADMIN_SESSION -> HttpStatus.UNAUTHORIZED;
                case SERVICE_UNAVAILABLE -> HttpStatus.SERVICE_UNAVAILABLE;
            };
            String code = switch (error.code()) {
                case NOT_FOUND -> "RESOURCE_NOT_FOUND";
                case NOT_AUTHORIZED -> "ACTION_NOT_ALLOWED";
                default -> error.code().name();
            };
            throw new ProfileHttpException(status, code, 0);
        }
    }
}
