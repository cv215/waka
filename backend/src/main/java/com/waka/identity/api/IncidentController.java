package com.waka.identity.api;

import com.waka.identity.session.SessionException;
import com.waka.mobility.incident.IncidentException;
import com.waka.mobility.incident.PersistentIncidentService;
import jakarta.servlet.http.HttpServletRequest;
import java.io.ByteArrayInputStream;
import java.io.IOException;
import java.io.InputStreamReader;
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
 * A23-A25 for the two parties, A39 for ASSISTANCE (K30), and since E1 and E5 (5 December 2026) city rides, payment
 * disputes and the refunds FINANCE credits or refuses (K47). Identities are never returned, only roles.
 */
@RestController
public final class IncidentController {
    private static final JsonFactory JSON = new JsonFactory();
    private final ObjectProvider<PersistentIncidentService> services;
    public IncidentController(ObjectProvider<PersistentIncidentService> services) { this.services = services; }

    /**
     * Body {reservationId, category, description, reservationKind?: voyage|ride, acknowledged?: boolean, object?: with lost_item
     * only, what was left in the car in one word (K116)}. 409
     * PAYMENT_DECISION_FINAL for a payment dispute once a payment dispute of the reservation is closed by a final decision
     * (founder, 6 December 2026); a report of any other category stays possible.
     */
    @PostMapping(path = "/api/v1/incidents", consumes = MediaType.APPLICATION_JSON_VALUE, produces = MediaType.APPLICATION_JSON_VALUE)
    public ResponseEntity<PersistentIncidentService.IncidentView> report(HttpServletRequest request) throws IOException {
        UUID key = LoginRequestReader.key(request);
        Map<String, Object> body = read(request, Set.of("reservationId", "category", "description"), Set.of("reservationKind", "acknowledged", "object"));
        UUID reservation = LoginRequestReader.uuid((String) body.get("reservationId"));
        // An app from before E1 sends no kind: its reports are about voyage seats.
        String kind = body.get("reservationKind") == null ? "voyage" : (String) body.get("reservationKind");
        String object = (String) body.get("object");
        if (!PersistentIncidentService.CATEGORIES.contains(body.get("category")) || !PersistentIncidentService.RESERVATION_KINDS.contains(kind)
                || object != null && !("lost_item".equals(body.get("category")) && PersistentIncidentService.LOST_OBJECTS.contains(object))) {
            throw LoginRequestReader.invalid();
        }
        char[] token = MeRequestReader.bearer(request);
        try {
            String client = MeRequestReader.client(request);
            var view = invoke(() -> service().report(token, client, key, kind, reservation, (String) body.get("category"),
                    (String) body.get("description"), (Boolean) body.get("acknowledged"), object));
            return ResponseEntity.status(view.idempotentReplay() ? HttpStatus.OK : HttpStatus.CREATED).cacheControl(CacheControl.noStore()).body(view);
        } finally { Arrays.fill(token, '\0'); }
    }

    @GetMapping(path = "/api/v1/me/incidents", produces = MediaType.APPLICATION_JSON_VALUE)
    public ResponseEntity<List<PersistentIncidentService.IncidentView>> mine(HttpServletRequest request) throws IOException {
        MeRequestReader.emptyGet(request);
        char[] token = MeRequestReader.bearer(request);
        try {
            String client = MeRequestReader.client(request);
            return ok(invoke(() -> service().mine(token, client)));
        } finally { Arrays.fill(token, '\0'); }
    }

    /**
     * Body {kind: reply|contest, text}. 422 TEXT_TOO_LONG past 1 000 code points or 2 000 UTF-8 bytes; 422
     * MESSAGE_LIMIT_REACHED past 20 messages of the caller in this incident, or past 32 000 bytes of text in it (a
     * contest is never refused for either). 409 DECISION_FINAL once the incident is closed by a final decision.
     */
    @PostMapping(path = "/api/v1/incidents/{incidentId}/messages", consumes = MediaType.APPLICATION_JSON_VALUE,
            produces = MediaType.APPLICATION_JSON_VALUE)
    public ResponseEntity<PersistentIncidentService.IncidentView> message(@PathVariable String incidentId, HttpServletRequest request)
            throws IOException {
        UUID id = LoginRequestReader.uuid(incidentId);
        UUID key = LoginRequestReader.key(request);
        Map<String, Object> body = read(request, Set.of("kind", "text"), Set.of());
        if (!Set.of("reply", "contest").contains(body.get("kind"))) throw LoginRequestReader.invalid();
        char[] token = MeRequestReader.bearer(request);
        try {
            String client = MeRequestReader.client(request);
            var view = invoke(() -> service().message(token, client, key, id, (String) body.get("kind"), (String) body.get("text")));
            return ResponseEntity.status(view.idempotentReplay() ? HttpStatus.OK : HttpStatus.CREATED).cacheControl(CacheControl.noStore()).body(view);
        } finally { Arrays.fill(token, '\0'); }
    }

    @GetMapping(path = "/api/v1/admin/incidents", produces = MediaType.APPLICATION_JSON_VALUE)
    public ResponseEntity<List<PersistentIncidentService.IncidentView>> queue(HttpServletRequest request) throws IOException {
        MeRequestReader.emptyGet(request);
        char[] token = MeRequestReader.bearer(request), adminToken = AdminAccessController.adminToken(request);
        try {
            String client = MeRequestReader.client(request);
            return ok(invoke(() -> service().queue(token, client, adminToken)));
        } finally { Arrays.fill(token, '\0'); Arrays.fill(adminToken, '\0'); }
    }

    /**
     * Body {expectedVersion, decision, reasonCode, text?, refundXaf?, fault?, final?}; refundXaf and fault with
     * refund_review only. {@code final} (review 8, M-1): true closes the incident with this decision; absent, null or
     * false, it is closed only by the twentieth. 409 DECISION_FINAL once it is closed.
     */
    @PostMapping(path = "/api/v1/admin/incidents/{incidentId}/decisions", consumes = MediaType.APPLICATION_JSON_VALUE,
            produces = MediaType.APPLICATION_JSON_VALUE)
    public ResponseEntity<PersistentIncidentService.IncidentView> decide(@PathVariable String incidentId, HttpServletRequest request)
            throws IOException {
        UUID id = LoginRequestReader.uuid(incidentId);
        UUID key = LoginRequestReader.key(request);
        Map<String, Object> body = read(request, Set.of("expectedVersion", "decision", "reasonCode"), Set.of("text", "refundXaf", "fault", "final"));
        if (!PersistentIncidentService.DECISIONS.contains(body.get("decision"))) throw LoginRequestReader.invalid();
        char[] token = MeRequestReader.bearer(request), adminToken = AdminAccessController.adminToken(request);
        try {
            String client = MeRequestReader.client(request);
            var view = invoke(() -> service().decide(token, client, adminToken, key, id, (Long) body.get("expectedVersion"),
                    (String) body.get("decision"), (String) body.get("reasonCode"), (String) body.get("text"),
                    (Long) body.get("refundXaf"), (String) body.get("fault"), Boolean.TRUE.equals(body.get("final"))));
            return ResponseEntity.status(view.idempotentReplay() ? HttpStatus.OK : HttpStatus.CREATED).cacheControl(CacheControl.noStore()).body(view);
        } finally { Arrays.fill(token, '\0'); Arrays.fill(adminToken, '\0'); }
    }

    /** FINANCE: the refunds of one state, exactly {@code ?state=pending|approved|rejected}. */
    @GetMapping(path = "/api/v1/admin/refunds", produces = MediaType.APPLICATION_JSON_VALUE)
    public ResponseEntity<List<PersistentIncidentService.RefundItem>> refunds(HttpServletRequest request) throws IOException {
        String query = request.getQueryString();
        String state = query != null && query.startsWith("state=") ? query.substring(6) : null;
        if (state == null || !PersistentIncidentService.REFUND_STATES.contains(state)) throw LoginRequestReader.invalid();
        // The query is this route's only input (emptyGet would refuse it): no body, no other encoding.
        if (request.getHeader("Content-Encoding") != null || request.getInputStream().read() != -1) throw LoginRequestReader.invalid();
        char[] token = MeRequestReader.bearer(request), adminToken = AdminAccessController.adminToken(request);
        try {
            String client = MeRequestReader.client(request);
            return ok(invoke(() -> service().refunds(token, client, adminToken, state)));
        } finally { Arrays.fill(token, '\0'); Arrays.fill(adminToken, '\0'); }
    }

    /** FINANCE credits the client. Body {expectedVersion}; 201, or 200 when the same key is sent again. */
    @PostMapping(path = "/api/v1/admin/refunds/{refundId}/approvals", consumes = MediaType.APPLICATION_JSON_VALUE,
            produces = MediaType.APPLICATION_JSON_VALUE)
    public ResponseEntity<PersistentIncidentService.RefundOutcome> approve(@PathVariable String refundId, HttpServletRequest request)
            throws IOException {
        UUID id = LoginRequestReader.uuid(refundId);
        UUID key = LoginRequestReader.key(request);
        Map<String, Object> body = read(request, Set.of("expectedVersion"), Set.of());
        char[] token = MeRequestReader.bearer(request), adminToken = AdminAccessController.adminToken(request);
        try {
            String client = MeRequestReader.client(request);
            var outcome = invoke(() -> service().approve(token, client, adminToken, key, id, (Long) body.get("expectedVersion")));
            return ResponseEntity.status(outcome.idempotentReplay() ? HttpStatus.OK : HttpStatus.CREATED).cacheControl(CacheControl.noStore()).body(outcome);
        } finally { Arrays.fill(token, '\0'); Arrays.fill(adminToken, '\0'); }
    }

    /** FINANCE refuses. Body {expectedVersion, reasonCode, text?}; 201, or 200 when the same key is sent again. */
    @PostMapping(path = "/api/v1/admin/refunds/{refundId}/rejections", consumes = MediaType.APPLICATION_JSON_VALUE,
            produces = MediaType.APPLICATION_JSON_VALUE)
    public ResponseEntity<PersistentIncidentService.RefundOutcome> reject(@PathVariable String refundId, HttpServletRequest request)
            throws IOException {
        UUID id = LoginRequestReader.uuid(refundId);
        UUID key = LoginRequestReader.key(request);
        Map<String, Object> body = read(request, Set.of("expectedVersion", "reasonCode"), Set.of("text"));
        char[] token = MeRequestReader.bearer(request), adminToken = AdminAccessController.adminToken(request);
        try {
            String client = MeRequestReader.client(request);
            var outcome = invoke(() -> service().reject(token, client, adminToken, key, id, (Long) body.get("expectedVersion"),
                    (String) body.get("reasonCode"), (String) body.get("text")));
            return ResponseEntity.status(outcome.idempotentReplay() ? HttpStatus.OK : HttpStatus.CREATED).cacheControl(CacheControl.noStore()).body(outcome);
        } finally { Arrays.fill(token, '\0'); Arrays.fill(adminToken, '\0'); }
    }

    /**
     * Exact fields: strings, except expectedVersion (positive integer), refundXaf (positive integer, at most 9 digits),
     * acknowledged and final (true or false); optional fields may be null.
     */
    private static Map<String, Object> read(HttpServletRequest request, Set<String> required, Set<String> optional) throws IOException {
        if (request.getQueryString() != null) throw LoginRequestReader.invalid();
        byte[] bytes = request.getInputStream().readNBytes(8193);
        try {
            if (bytes.length > 8192) throw new ResponseStatusException(HttpStatus.CONTENT_TOO_LARGE);
            try (JsonParser parser = JSON.createParser(new InputStreamReader(new ByteArrayInputStream(bytes),
                    StandardCharsets.UTF_8.newDecoder().onMalformedInput(CodingErrorAction.REPORT)))) {
                if (parser.nextToken() != JsonToken.START_OBJECT) throw LoginRequestReader.invalid();
                Map<String, Object> fields = new HashMap<>();
                while (parser.nextToken() != JsonToken.END_OBJECT) {
                    String name = parser.getString();
                    JsonToken value = parser.nextToken();
                    if (!(required.contains(name) || optional.contains(name)) || fields.containsKey(name)) throw LoginRequestReader.invalid();
                    if (value == JsonToken.VALUE_NULL) {
                        if (!optional.contains(name)) throw LoginRequestReader.invalid();
                        fields.put(name, null);
                    } else if ("expectedVersion".equals(name) || "refundXaf".equals(name)) {
                        String digits = "expectedVersion".equals(name) ? "[1-9][0-9]{0,15}" : "[1-9][0-9]{0,8}";
                        if (value != JsonToken.VALUE_NUMBER_INT || !parser.getText().matches(digits)) throw LoginRequestReader.invalid();
                        fields.put(name, Long.parseLong(parser.getText()));
                    } else if ("acknowledged".equals(name) || "final".equals(name)) {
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

    private PersistentIncidentService service() {
        var service = services.getIfAvailable();
        if (service == null) throw new ResponseStatusException(HttpStatus.SERVICE_UNAVAILABLE);
        return service;
    }
    private static <T> ResponseEntity<T> ok(T body) { return ResponseEntity.ok().cacheControl(CacheControl.noStore()).body(body); }
    private static <T> T invoke(Supplier<T> operation) {
        try { return operation.get(); }
        catch (SessionException error) {
            throw new ResponseStatusException(error.code() == SessionException.Code.SERVICE_UNAVAILABLE
                    ? HttpStatus.SERVICE_UNAVAILABLE : HttpStatus.UNAUTHORIZED);
        } catch (IncidentException error) {
            HttpStatus status = switch (error.code()) {
                case INVALID_REQUEST -> HttpStatus.BAD_REQUEST;
                case NOT_FOUND -> HttpStatus.NOT_FOUND;
                case NOT_DECIDED, IDEMPOTENCY_KEY_REUSED, VERSION_CONFLICT, ALREADY_DECIDED, RESERVATION_NOT_ENDED, ACCOUNT_NOT_ACTIVE,
                        DRIVER_NOT_ACTIVE, DECISION_FINAL, PAYMENT_DECISION_FINAL -> HttpStatus.CONFLICT;
                case CONFLICT_OF_INTEREST, NOT_AUTHORIZED -> HttpStatus.FORBIDDEN;
                case INVALID_ADMIN_SESSION -> HttpStatus.UNAUTHORIZED;
                case SERVICE_UNAVAILABLE -> HttpStatus.SERVICE_UNAVAILABLE;
                case NOT_REPORTABLE, REPORT_WINDOW_CLOSED, NOT_DISPUTABLE, DISPUTE_WINDOW_CLOSED, TEXT_TOO_SHORT, ACKNOWLEDGEMENT_REQUIRED,
                        REFUND_TOO_HIGH, REFUND_NOT_ALLOWED, REASON_RESERVED, MESSAGE_LIMIT_REACHED, TEXT_TOO_LONG -> HttpStatus.UNPROCESSABLE_CONTENT;
                case TOO_MANY_REPORTS, TOO_MANY_DISPUTES -> HttpStatus.TOO_MANY_REQUESTS;
            };
            String code = switch (error.code()) {
                case NOT_FOUND -> "RESOURCE_NOT_FOUND";
                case NOT_AUTHORIZED -> "ACTION_NOT_ALLOWED";
                // SUPERSEDED is written by the server only: typed by an agent, it is an invalid request (6 December 2026).
                case REASON_RESERVED -> "INVALID_REQUEST";
                default -> error.code().name();
            };
            throw new ProfileHttpException(status, code, error.retryAfterSeconds());
        }
    }
}
