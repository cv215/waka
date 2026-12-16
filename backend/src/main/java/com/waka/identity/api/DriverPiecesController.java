package com.waka.identity.api;

import com.waka.identity.admission.AdmissionException;
import com.waka.identity.admission.DriverPieces;
import com.waka.identity.admission.DriverWithdrawals;
import com.waka.identity.admission.EndDate;
import com.waka.identity.session.SessionException;
import jakarta.servlet.http.HttpServletRequest;
import java.io.IOException;
import java.util.Arrays;
import java.util.HashSet;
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
 * K58 (founder, 16 December 2026): the pieces sent after the approval. The driver reads his own file only; the examiners
 * (ADMISSION) read the queue and decide one piece at a time. The files themselves keep their existing routes.
 */
@RestController
public final class DriverPiecesController {
    private static final Set<String> REASONS = reasons();
    private final ObjectProvider<DriverPieces> services;
    public DriverPiecesController(ObjectProvider<DriverPieces> services) { this.services = services; }

    @GetMapping(path = "/api/v1/driver-applications/{applicationId}/pieces", produces = MediaType.APPLICATION_JSON_VALUE)
    public ResponseEntity<DriverPieces.Pieces> pieces(@PathVariable String applicationId, HttpServletRequest request) throws IOException {
        UUID id = LoginRequestReader.uuid(applicationId);
        IdentityVideoController.noQuery(request);
        MeRequestReader.emptyGet(request);
        char[] token = MeRequestReader.bearer(request);
        try {
            String client = MeRequestReader.client(request);
            return ok(invoke(() -> service().pieces(token, client, id)));
        } finally { Arrays.fill(token, '\0'); }
    }

    /** The first page, or the following one with the cursor the previous page gave; nothing else in the address. */
    @GetMapping(path = "/api/v1/admin/driver-pieces", produces = MediaType.APPLICATION_JSON_VALUE)
    public ResponseEntity<DriverWithdrawals.Page<DriverPieces.QueueItem>> queue(HttpServletRequest request) throws IOException {
        String query = request.getQueryString();
        if (query != null && !query.matches("after=[0-9]{1,17}_[0-9a-f-]{36}")) throw LoginRequestReader.invalid();
        String cursor = query == null ? null : query.substring("after=".length());
        LoginRequestReader.singleHeader(request, "Authorization");
        if (request.getInputStream().read() != -1) throw LoginRequestReader.invalid();
        char[] token = MeRequestReader.bearer(request);
        char[] adminToken = AdminAccessController.adminToken(request);
        try {
            String client = MeRequestReader.client(request);
            return ok(invoke(() -> service().queue(token, client, adminToken, cursor)));
        } finally { Arrays.fill(token, '\0'); Arrays.fill(adminToken, '\0'); }
    }

    /**
     * With an Idempotency-Key, exactly {"action": "accept"|"request_correction", "reasonCode": ""|code} and, to accept an
     * identity document or a licence, "endDate": the last day read on it, or "none" ({@link EndDate}).
     */
    @PostMapping(path = "/api/v1/admin/driver-pieces/{pieceId}/decisions", consumes = MediaType.APPLICATION_JSON_VALUE,
            produces = MediaType.APPLICATION_JSON_VALUE)
    public ResponseEntity<DriverPieces.Decision> decide(@PathVariable String pieceId, HttpServletRequest request) throws IOException {
        UUID id = LoginRequestReader.uuid(pieceId);
        IdentityVideoController.noQuery(request);
        UUID key = LoginRequestReader.key(request);
        var fields = LoginRequestReader.body(request, Set.of("action", "reasonCode"), Set.of("endDate"));
        String action = fields.get("action"), reason = fields.get("reasonCode").isEmpty() ? null : fields.get("reasonCode");
        if (!("accept".equals(action) || "request_correction".equals(action)) || "accept".equals(action) != (reason == null)
                || (reason != null && !REASONS.contains(reason))) throw LoginRequestReader.invalid();
        EndDate read;
        try { read = fields.containsKey("endDate") ? EndDate.parse(fields.get("endDate")) : null; }
        catch (IllegalArgumentException hidden) { throw LoginRequestReader.invalid(); }
        char[] token = MeRequestReader.bearer(request);
        char[] adminToken = AdminAccessController.adminToken(request);
        try {
            String client = MeRequestReader.client(request);
            return ok(invoke(() -> service().decide(token, client, adminToken, id, key, action, reason, read)));
        } finally { Arrays.fill(token, '\0'); Arrays.fill(adminToken, '\0'); }
    }

    /** Which reason goes with which kind of piece is checked again by the service, with the piece. */
    private static Set<String> reasons() {
        Set<String> all = new HashSet<>(DriverPieces.PHOTO_REASONS);
        all.addAll(DriverPieces.PERSON_REASONS);
        all.addAll(DriverPieces.VEHICLE_REASONS);
        return Set.copyOf(all);
    }
    private static <T> ResponseEntity<T> ok(T body) { return ResponseEntity.ok().cacheControl(CacheControl.noStore()).body(body); }
    private DriverPieces service() {
        var service = services.getIfAvailable();
        if (service == null) throw new ResponseStatusException(HttpStatus.SERVICE_UNAVAILABLE);
        return service;
    }
    private static <T> T invoke(Supplier<T> operation) {
        try { return operation.get(); }
        catch (SessionException error) {
            throw new ResponseStatusException(error.code() == SessionException.Code.SERVICE_UNAVAILABLE
                    ? HttpStatus.SERVICE_UNAVAILABLE : HttpStatus.UNAUTHORIZED);
        } catch (AdmissionException error) {
            throw DriverApplicationController.admissionError(error);
        }
    }
}
