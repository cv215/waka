package com.waka.identity.api;

import com.waka.drivers.VehicleConditionException;
import com.waka.drivers.VehicleConditionService;
import com.waka.identity.session.SessionException;
import jakarta.servlet.http.HttpServletRequest;
import java.io.ByteArrayInputStream;
import java.io.IOException;
import java.io.InputStreamReader;
import java.nio.charset.CodingErrorAction;
import java.nio.charset.StandardCharsets;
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
import tools.jackson.core.JacksonException;
import tools.jackson.core.JsonParser;
import tools.jackson.core.JsonToken;
import tools.jackson.core.json.JsonFactory;

/**
 * Founder, 11 December 2026: the driver classes the condition of his car on three levels (1 Correct, 2 Bon, 3
 * Excellent); examiners validate it or not. POST, not PUT: the app's other origins may POST on /api/v1/** (see
 * AdminWebCorsConfiguration). Whose car it is comes from the session alone: no parameter in the address.
 */
@RestController
public final class VehicleConditionController {
    private static final JsonFactory JSON = new JsonFactory();
    private static final int MAX_JSON = 64;
    private final ObjectProvider<VehicleConditionService> services;
    public VehicleConditionController(ObjectProvider<VehicleConditionService> services) { this.services = services; }

    @GetMapping(path = "/api/v1/driver/vehicle-condition", produces = MediaType.APPLICATION_JSON_VALUE)
    public ResponseEntity<VehicleConditionService.Status> status(HttpServletRequest request) throws IOException {
        IdentityVideoController.noQuery(request);
        MeRequestReader.emptyGet(request);
        char[] token = MeRequestReader.bearer(request);
        try {
            String client = MeRequestReader.client(request);
            return ok(invoke(() -> service().status(token, client)));
        } finally { Arrays.fill(token, '\0'); }
    }

    /** Exactly {"level": 1|2|3}; any other field, type, value or repetition is 400 before the session is read. */
    @PostMapping(path = "/api/v1/driver/vehicle-condition", consumes = MediaType.APPLICATION_JSON_VALUE, produces = MediaType.APPLICATION_JSON_VALUE)
    public ResponseEntity<VehicleConditionService.Status> declare(HttpServletRequest request) throws IOException {
        int level = level(request);
        char[] token = MeRequestReader.bearer(request);
        try {
            String client = MeRequestReader.client(request);
            return ok(invoke(() -> service().declare(token, client, level)));
        } finally { Arrays.fill(token, '\0'); }
    }

    @GetMapping(path = "/api/v1/admin/vehicle-conditions", produces = MediaType.APPLICATION_JSON_VALUE)
    public ResponseEntity<List<VehicleConditionService.QueueItem>> queue(HttpServletRequest request) throws IOException {
        IdentityVideoController.noQuery(request);
        MeRequestReader.emptyGet(request);
        char[] token = MeRequestReader.bearer(request);
        char[] adminToken = AdminAccessController.adminToken(request);
        try {
            String client = MeRequestReader.client(request);
            return ok(invoke(() -> service().queue(token, client, adminToken)));
        } finally { Arrays.fill(token, '\0'); Arrays.fill(adminToken, '\0'); }
    }

    /** With an Idempotency-Key, exactly {"action": "validate"|"refuse", "reasonCode": ""|code}. */
    @PostMapping(path = "/api/v1/admin/vehicle-conditions/{declarationId}/decisions", consumes = MediaType.APPLICATION_JSON_VALUE,
            produces = MediaType.APPLICATION_JSON_VALUE)
    public ResponseEntity<VehicleConditionService.Decision> decide(@PathVariable String declarationId, HttpServletRequest request) throws IOException {
        UUID id = LoginRequestReader.uuid(declarationId);
        IdentityVideoController.noQuery(request);
        UUID key = LoginRequestReader.key(request);
        var fields = LoginRequestReader.body(request, Set.of("action", "reasonCode"));
        String action = fields.get("action"), reason = fields.get("reasonCode").isEmpty() ? null : fields.get("reasonCode");
        if (!("validate".equals(action) || "refuse".equals(action)) || ("validate".equals(action) != (reason == null))
                || (reason != null && !VehicleConditionService.REASONS.contains(reason))) {
            throw LoginRequestReader.invalid();
        }
        char[] token = MeRequestReader.bearer(request);
        char[] adminToken = AdminAccessController.adminToken(request);
        try {
            String client = MeRequestReader.client(request);
            return ok(invoke(() -> service().decide(token, client, adminToken, id, key, action, reason)));
        } finally { Arrays.fill(token, '\0'); Arrays.fill(adminToken, '\0'); }
    }

    /** Exactly one field {@code level}, a JSON integer written 1, 2 or 3 (not 2.0, 02, 2e0 nor "2"). */
    static int level(HttpServletRequest request) throws IOException {
        IdentityVideoController.noQuery(request);
        String encoding = request.getHeader("Content-Encoding");
        if (encoding != null && !"identity".equalsIgnoreCase(encoding)) throw LoginRequestReader.invalid();
        String charset = request.getCharacterEncoding();
        if (charset != null && !"UTF-8".equalsIgnoreCase(charset)) throw LoginRequestReader.invalid();
        byte[] bytes = request.getInputStream().readNBytes(MAX_JSON + 1);
        try {
            if (bytes.length > MAX_JSON) throw new ResponseStatusException(HttpStatus.CONTENT_TOO_LARGE);
            try (JsonParser parser = JSON.createParser(new InputStreamReader(new ByteArrayInputStream(bytes),
                    StandardCharsets.UTF_8.newDecoder().onMalformedInput(CodingErrorAction.REPORT).onUnmappableCharacter(CodingErrorAction.REPORT)))) {
                if (parser.nextToken() != JsonToken.START_OBJECT) throw LoginRequestReader.invalid();
                Integer level = null;
                while (parser.nextToken() != JsonToken.END_OBJECT) {
                    if (parser.currentToken() != JsonToken.PROPERTY_NAME || !"level".equals(parser.getString()) || level != null) {
                        throw LoginRequestReader.invalid();
                    }
                    if (parser.nextToken() != JsonToken.VALUE_NUMBER_INT || !parser.getText().matches("[1-3]")) throw LoginRequestReader.invalid();
                    level = Integer.parseInt(parser.getText());
                }
                if (level == null || parser.nextToken() != null) throw LoginRequestReader.invalid();
                return level;
            } catch (JacksonException hidden) {
                throw LoginRequestReader.invalid();
            }
        } finally { Arrays.fill(bytes, (byte) 0); }
    }

    private static <T> ResponseEntity<T> ok(T body) { return ResponseEntity.ok().cacheControl(CacheControl.noStore()).body(body); }

    private VehicleConditionService service() {
        var service = services.getIfAvailable();
        if (service == null) throw new ResponseStatusException(HttpStatus.SERVICE_UNAVAILABLE);
        return service;
    }

    private static <T> T invoke(Supplier<T> operation) {
        try { return operation.get(); }
        catch (SessionException error) {
            throw new ResponseStatusException(error.code() == SessionException.Code.SERVICE_UNAVAILABLE
                    ? HttpStatus.SERVICE_UNAVAILABLE : HttpStatus.UNAUTHORIZED);
        } catch (VehicleConditionException error) {
            HttpStatus status = switch (error.code()) {
                case INVALID_REQUEST -> HttpStatus.BAD_REQUEST;
                case DRIVER_NOT_ALLOWED, NOT_AUTHORIZED -> HttpStatus.FORBIDDEN;
                case TOO_MANY_DECLARATIONS -> HttpStatus.TOO_MANY_REQUESTS;
                case NOT_FOUND -> HttpStatus.NOT_FOUND;
                case ALREADY_DECIDED, IDEMPOTENCY_KEY_REUSED -> HttpStatus.CONFLICT;
                case INVALID_ADMIN_SESSION -> HttpStatus.UNAUTHORIZED;
                case SERVICE_UNAVAILABLE -> HttpStatus.SERVICE_UNAVAILABLE;
            };
            String code = switch (error.code()) {
                case NOT_FOUND -> "RESOURCE_NOT_FOUND";
                case NOT_AUTHORIZED -> "ACTION_NOT_ALLOWED";
                default -> error.code().name();
            };
            throw new ProfileHttpException(status, code, error.retryAfterSeconds());
        }
    }
}
