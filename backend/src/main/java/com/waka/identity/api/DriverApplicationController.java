package com.waka.identity.api;

import com.waka.identity.admission.AdmissionException;
import com.waka.identity.admission.AdmissionReviewService;
import java.util.List;
import com.waka.identity.admission.PersistentDriverApplicationService;
import com.waka.identity.session.SessionException;
import jakarta.servlet.http.HttpServletRequest;
import java.io.IOException;
import java.util.Arrays;
import java.util.Set;
import java.util.UUID;
import java.util.function.Supplier;
import org.springframework.beans.factory.ObjectProvider;
import org.springframework.http.CacheControl;
import org.springframework.http.HttpStatus;
import org.springframework.http.MediaType;
import org.springframework.http.ResponseEntity;
import org.springframework.web.bind.annotation.GetMapping;
import org.springframework.web.bind.annotation.PatchMapping;
import org.springframework.web.bind.annotation.PathVariable;
import org.springframework.web.bind.annotation.PostMapping;
import org.springframework.web.bind.annotation.RestController;
import org.springframework.web.server.ResponseStatusException;

/** A26-A28 (vehicle fields only). A draft is never an admission, a driver role or a commercial access. */
@RestController
public final class DriverApplicationController {
    private final ObjectProvider<PersistentDriverApplicationService> services;
    private final ObjectProvider<AdmissionReviewService> reviews;
    public DriverApplicationController(ObjectProvider<PersistentDriverApplicationService> services,
            ObjectProvider<AdmissionReviewService> reviews) {
        this.services = services;
        this.reviews = reviews;
    }

    @PostMapping(path = "/api/v1/driver-applications", consumes = MediaType.APPLICATION_JSON_VALUE,
            produces = MediaType.APPLICATION_JSON_VALUE)
    public ResponseEntity<PersistentDriverApplicationService.ApplicationView> create(HttpServletRequest request) throws IOException {
        UUID key = LoginRequestReader.key(request);
        String category = LoginRequestReader.body(request, Set.of("requestedCategory")).get("requestedCategory");
        char[] token = MeRequestReader.bearer(request);
        try {
            String client = MeRequestReader.client(request);
            var view = invoke(() -> service().create(token, client, key, category));
            return ResponseEntity.status(HttpStatus.CREATED).cacheControl(CacheControl.noStore()).body(view);
        } finally { Arrays.fill(token, '\0'); }
    }

    @GetMapping(path = "/api/v1/me/driver-application", produces = MediaType.APPLICATION_JSON_VALUE)
    public ResponseEntity<PersistentDriverApplicationService.ApplicationView> current(HttpServletRequest request) throws IOException {
        MeRequestReader.emptyGet(request);
        char[] token = MeRequestReader.bearer(request);
        try {
            String client = MeRequestReader.client(request);
            return ok(invoke(() -> service().readCurrent(token, client)));
        } finally { Arrays.fill(token, '\0'); }
    }

    @GetMapping(path = "/api/v1/driver-applications/{applicationId}", produces = MediaType.APPLICATION_JSON_VALUE)
    public ResponseEntity<PersistentDriverApplicationService.ApplicationView> read(@PathVariable String applicationId,
            HttpServletRequest request) throws IOException {
        UUID id = LoginRequestReader.uuid(applicationId);
        MeRequestReader.emptyGet(request);
        char[] token = MeRequestReader.bearer(request);
        try {
            String client = MeRequestReader.client(request);
            return ok(invoke(() -> service().read(token, client, id)));
        } finally { Arrays.fill(token, '\0'); }
    }

    @PatchMapping(path = "/api/v1/driver-applications/{applicationId}", consumes = MediaType.APPLICATION_JSON_VALUE,
            produces = MediaType.APPLICATION_JSON_VALUE)
    public ResponseEntity<PersistentDriverApplicationService.ApplicationView> updateVehicle(@PathVariable String applicationId,
            HttpServletRequest request) throws IOException {
        UUID id = LoginRequestReader.uuid(applicationId);
        UUID key = LoginRequestReader.key(request);
        var input = DriverApplicationRequestReader.vehicle(request);
        char[] token = MeRequestReader.bearer(request);
        try {
            String client = MeRequestReader.client(request);
            return ok(invoke(() -> service().updateVehicle(token, client, id, key, input.expectedVersion(), input.fields())));
        } finally { Arrays.fill(token, '\0'); }
    }

    /** Founder, 10 December 2026: {"requestedCategory": "taxi"|"private", "expectedVersion": n}; a draft never sent only. */
    @PostMapping(path = "/api/v1/driver-applications/{applicationId}/category", consumes = MediaType.APPLICATION_JSON_VALUE,
            produces = MediaType.APPLICATION_JSON_VALUE)
    public ResponseEntity<PersistentDriverApplicationService.ApplicationView> changeCategory(@PathVariable String applicationId,
            HttpServletRequest request) throws IOException {
        UUID id = LoginRequestReader.uuid(applicationId);
        UUID key = LoginRequestReader.key(request);
        var input = DriverApplicationRequestReader.categoryChange(request);
        char[] token = MeRequestReader.bearer(request);
        try {
            String client = MeRequestReader.client(request);
            return ok(invoke(() -> service().changeCategory(token, client, id, key, input.expectedVersion(), input.requestedCategory())));
        } finally { Arrays.fill(token, '\0'); }
    }

    /** A29: {"expectedVersion": n} and, optionally, the candidate's answers about missing pieces; 409 INCOMPLETE
     * when something asked before the sending (K94) is neither given nor answered. */
    @PostMapping(path = "/api/v1/driver-applications/{applicationId}/submissions", consumes = MediaType.APPLICATION_JSON_VALUE,
            produces = MediaType.APPLICATION_JSON_VALUE)
    public ResponseEntity<PersistentDriverApplicationService.ApplicationView> submit(@PathVariable String applicationId,
            HttpServletRequest request) throws IOException {
        UUID id = LoginRequestReader.uuid(applicationId);
        UUID key = LoginRequestReader.key(request);
        var input = DriverApplicationRequestReader.submission(request);
        char[] token = MeRequestReader.bearer(request);
        try {
            String client = MeRequestReader.client(request);
            return ok(invoke(() -> service().submit(token, client, id, key, input.expectedVersion(), input.declarations())));
        } finally { Arrays.fill(token, '\0'); }
    }

    /** Only the documents of the declared situation, each with its plain explanation and status. */
    @GetMapping(path = "/api/v1/driver-applications/{applicationId}/requirements", produces = MediaType.APPLICATION_JSON_VALUE)
    public ResponseEntity<List<PersistentDriverApplicationService.RequirementStatus>> requirements(@PathVariable String applicationId,
            HttpServletRequest request) throws IOException {
        UUID id = LoginRequestReader.uuid(applicationId);
        MeRequestReader.emptyGet(request);
        char[] token = MeRequestReader.bearer(request);
        try {
            String client = MeRequestReader.client(request);
            return ok(invoke(() -> service().requirements(token, client, id)));
        } finally { Arrays.fill(token, '\0'); }
    }

    /**
     * The ten fields every installed app knows. It refuses a whole answer for one field more: since the waivers came with
     * the decisions (29 October 2026), no candidate could read any of them (K82).
     */
    public record CandidateDecision(UUID decisionId, UUID applicationId, long examinedVersion, String action, String reasonCode, String details,
            List<AdmissionReviewService.PhotoReview> photoReviews, List<AdmissionReviewService.DocumentReview> documentReviews,
            java.time.Instant decidedAt, boolean idempotentReplay) {
        static CandidateDecision of(AdmissionReviewService.Decision d) {
            return new CandidateDecision(d.decisionId(), d.applicationId(), d.examinedVersion(), d.action(), d.reasonCode(), d.details(),
                    d.photoReviews(), d.documentReviews(), d.decidedAt(), d.idempotentReplay());
        }
        @Override public String toString() { return "CandidateDecision[REDACTED]"; }
    }
    /** {@code refusal}: null when there is nothing to tell. */
    public record RefusalAnswer(AdmissionReviewService.Refusal refusal) { }

    /** K82: the caller's latest file when it was refused; a closed file is no longer « my file ». */
    @GetMapping(path = "/api/v1/me/driver-application/refusal", produces = MediaType.APPLICATION_JSON_VALUE)
    public ResponseEntity<RefusalAnswer> refusal(HttpServletRequest request) throws IOException {
        MeRequestReader.emptyGet(request);
        char[] token = MeRequestReader.bearer(request);
        try {
            String client = MeRequestReader.client(request);
            var reviews = this.reviews.getIfAvailable();
            if (reviews == null) throw new ResponseStatusException(HttpStatus.SERVICE_UNAVAILABLE);
            return ok(new RefusalAnswer(invoke(() -> reviews.candidateRefusal(token, client))));
        } finally { Arrays.fill(token, '\0'); }
    }

    /** The decisions and reasons about the caller's own file; the agent is never named. */
    @GetMapping(path = "/api/v1/driver-applications/{applicationId}/decisions", produces = MediaType.APPLICATION_JSON_VALUE)
    public ResponseEntity<List<CandidateDecision>> decisions(@PathVariable String applicationId,
            HttpServletRequest request) throws IOException {
        UUID id = LoginRequestReader.uuid(applicationId);
        MeRequestReader.emptyGet(request);
        char[] token = MeRequestReader.bearer(request);
        try {
            String client = MeRequestReader.client(request);
            var reviews = this.reviews.getIfAvailable();
            if (reviews == null) throw new ResponseStatusException(HttpStatus.SERVICE_UNAVAILABLE);
            return ok(invoke(() -> reviews.candidateDecisions(token, client, id)).stream().map(CandidateDecision::of).toList());
        } finally { Arrays.fill(token, '\0'); }
    }

    private static <T> ResponseEntity<T> ok(T body) {
        return ResponseEntity.ok().cacheControl(CacheControl.noStore()).body(body);
    }
    private PersistentDriverApplicationService service() {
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
            throw admissionError(error);
        }
    }

    /** Shared with the examination routes so both sides speak the same safe codes. */
    static ProfileHttpException admissionError(AdmissionException error) {
        HttpStatus status = switch (error.code()) {
            case INVALID_REQUEST -> HttpStatus.BAD_REQUEST;
            case NOT_FOUND -> HttpStatus.NOT_FOUND;
            case APPLICATION_ALREADY_OPEN, VERSION_CONFLICT, IDEMPOTENCY_KEY_REUSED, NOT_EDITABLE, INCOMPLETE,
                 REQUIREMENTS_NOT_QUALIFIED, APPROVAL_NOT_AVAILABLE, IDENTITY_VIDEO_REQUIRED, NOT_APPROVED,
                 WITHDRAWAL_PENDING, ALREADY_DECIDED, TOO_MANY_PENDING, PIECE_EXPIRED,
                 END_DATE_REQUIRED, CONTACT_NUMBER_REQUIRED -> HttpStatus.CONFLICT;
            case TOO_MANY_REQUESTS -> HttpStatus.TOO_MANY_REQUESTS;
            case REPLAY_EXPIRED -> HttpStatus.GONE;
            // E4: an all-empty vehicle never erases a declared one; nothing changed, the app reads the file again.
            // Nor does a vehicle without its registration erase the declared plate (review of 6 December 2026).
            case VEHICLE_EMPTY, REGISTRATION_CLEARED -> HttpStatus.UNPROCESSABLE_CONTENT;
            case NOT_AUTHORIZED, CONFLICT_OF_INTEREST -> HttpStatus.FORBIDDEN;
            case INVALID_ADMIN_SESSION -> HttpStatus.UNAUTHORIZED;
            case SERVICE_UNAVAILABLE -> HttpStatus.SERVICE_UNAVAILABLE;
        };
        // The 404 keeps the generic code: it must not reveal whether another candidate's file exists.
        String code = switch (error.code()) {
            case NOT_FOUND -> "RESOURCE_NOT_FOUND";
            case NOT_AUTHORIZED -> "ACTION_NOT_ALLOWED";
            default -> error.code().name();
        };
        return new ProfileHttpException(status, code);
    }
}
