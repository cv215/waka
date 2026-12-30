package com.waka.identity.files;

import com.waka.identity.admin.AdminFunction;
import com.waka.identity.admin.FounderShield;
import com.waka.identity.admin.PersistentAdminService;
import com.waka.identity.admission.DocumentCatalog;
import com.waka.identity.admission.PersistentDriverApplicationService;
import com.waka.identity.admission.PieceReviews;
import com.waka.identity.session.PersistentSessionService;
import java.time.Instant;
import java.time.LocalDate;
import java.time.LocalDateTime;
import java.time.ZoneId;
import java.time.ZoneOffset;
import java.util.Arrays;
import java.util.Objects;
import java.util.UUID;
import org.springframework.jdbc.core.JdbcTemplate;

/**
 * Catalogue documents of the owner's file (image of the paper document, cleaned and encrypted like
 * the photos). Only documents that apply to the declared category and use right are accepted. A
 * person document is reused across files; a vehicle document follows the registration. Received is
 * never accepted: examination decides. An approved driver sends what is missing, to correct or expired
 * (founder, 16 December 2026); it then waits for an examiner. Not assembled by default.
 */
public final class DriverDocumentService {
    public record DocumentView(UUID documentId, String documentType, String reviewState, LocalDate validUntil,
            int byteSize, Instant createdAt, boolean idempotentReplay) { }
    public record Content(byte[] jpeg) {
        @Override public String toString() { return "Content[REDACTED]"; }
    }
    private record Outcome<T>(T value, FileException.Code refusal) { }
    private final PersistentSessionService sessions;
    private final PersistentDriverApplicationService applications;
    private final JdbcTemplate jdbc;
    private final PrivateFileStore store;
    private final PersistentAdminService admin;
    private final String gate;

    public DriverDocumentService(PersistentSessionService sessions, PersistentDriverApplicationService applications,
            JdbcTemplate jdbc, PrivateFileStore store, PersistentAdminService admin) {
        this.sessions = Objects.requireNonNull(sessions);
        this.applications = Objects.requireNonNull(applications);
        this.jdbc = Objects.requireNonNull(jdbc);
        this.store = Objects.requireNonNull(store);
        this.admin = admin;
        if (!sessions.usesDataSource(jdbc.getDataSource())) throw new IllegalArgumentException("FILES_DEPENDENCIES_MISMATCH");
        if (store.reusesSessionKey(sessions)) throw new IllegalArgumentException("FILES_SESSION_KEY_REUSE");
        this.gate = sessions.identityGateHash();
    }

    /**
     * Replaces the current document of this type (and vehicle) with a new received one. {@code validUntil}
     * is the end date printed on the document, declared by the candidate and checked by the agent.
     */
    public DocumentView upload(char[] token, String client, UUID applicationId, String documentType, UUID key,
            String declaredType, byte[] received, LocalDate validUntil) {
        DocumentCatalog.Requirement requirement = documentType == null ? null : applications.requirement(documentType);
        if (applicationId == null || key == null || requirement == null) throw new FileException(FileException.Code.INVALID_REQUEST);
        // Session, ownership and rules first: an unknown or foreign caller, or a piece that may not be sent, never makes
        // the server decode an image or write a file. A request already received goes on, to find its first answer again.
        Outcome<Boolean> allowed = sessions.withAuthenticatedSession(token, client, session -> {
            boolean known = !jdbc.queryForList("SELECT id FROM driver_document WHERE gate_hash=? AND request_mac=?", String.class, gate,
                    request(session.accountId(), key)).isEmpty();
            var refusal = known ? null : target(session.accountId(), applicationId, requirement, session.serverTime()).refusal;
            return new Outcome<>(Boolean.TRUE, refusal);
        });
        if (allowed.refusal != null) throw new FileException(allowed.refusal);
        PhotoSanitizer.Sanitized clean = PhotoSanitizer.sanitize(received, declaredType);
        UUID fileId = UUID.randomUUID();
        store.write(fileId, gate, clean.jpeg());
        boolean kept = false;
        try {
            Outcome<DocumentView> outcome = sessions.withAuthenticatedSession(token, client, session -> {
                String actor = session.accountId().toString();
                Instant now = session.serverTime();
                String request = request(session.accountId(), key);
                String payload = store.mac("driver-document-payload-v1", actor, applicationId.toString(), documentType,
                        validUntil == null ? "" : validUntil.toString(), store.contentMac("driver-document-received-v1", received));
                var previous = jdbc.query("SELECT id,document_type,review_state,valid_until,byte_size,created_at,payload_mac FROM driver_document WHERE gate_hash=? AND request_mac=? FOR UPDATE",
                        (rs, n) -> new Object[] { view(rs, true), rs.getString("payload_mac") }, gate, request);
                if (!previous.isEmpty()) {
                    if (!payload.equals(previous.getFirst()[1])) return new Outcome<DocumentView>(null, FileException.Code.IDEMPOTENCY_KEY_REUSED);
                    return new Outcome<>((DocumentView) previous.getFirst()[0], null);
                }
                // Checked again in the transaction that writes: two sendings at once, or a decision meanwhile.
                Outcome<Target> target = target(session.accountId(), applicationId, requirement, now);
                if (target.refusal != null) return new Outcome<DocumentView>(null, target.refusal);
                String vehicleKey = target.value.vehicleKey;
                if (validUntil != null && validUntil.isBefore(today(now))) return new Outcome<DocumentView>(null, FileException.Code.EXPIRED);
                PieceReviews.documentReplaced(jdbc, gate, session.accountId(), documentType, vehicleKey, now);
                jdbc.update("UPDATE driver_document SET current_marker=NULL,superseded_at=? WHERE gate_hash=? AND account_id=? AND document_type=? AND vehicle_key=? AND current_marker=1",
                        sql(now), gate, actor, documentType, vehicleKey);
                jdbc.update("INSERT INTO driver_document (gate_hash,id,account_id,document_type,vehicle_key,current_marker,review_state,valid_until,byte_size,key_id,request_mac,payload_mac,created_at) VALUES (?,?,?,?,?,1,'received',?,?,?,?,?,?)",
                        gate, fileId.toString(), actor, documentType, vehicleKey, validUntil, clean.jpeg().length,
                        store.keyId(), request, payload, sql(now));
                if (target.value.approved) PieceReviews.documentSent(jdbc, gate, session.accountId(), applicationId, documentType, fileId, now);
                return new Outcome<>(new DocumentView(fileId, documentType, "received", validUntil, clean.jpeg().length, now, false), null);
            });
            if (outcome.refusal != null) throw new FileException(outcome.refusal);
            kept = !outcome.value.idempotentReplay();
            return outcome.value;
        } finally {
            Arrays.fill(clean.jpeg(), (byte) 0);
            if (!kept) store.deleteQuietly(fileId);
        }
    }

    private record Target(String vehicleKey, boolean approved) { }
    /**
     * Whether this document may be sent in this file now, and for which vehicle. Founder, 16 December 2026: an approved
     * driver sends what is absent, to correct or expired; an accepted piece still valid is never replaced, since his
     * access would stop until the new one is examined. The same holds while his approved file serves and he fills in
     * another one (change of situation): both files share the same documents.
     */
    private Outcome<Target> target(UUID account, UUID applicationId, DocumentCatalog.Requirement requirement, Instant now) {
        var context = applications.requirementContextLocked(account, applicationId, now);
        if (context == null) return new Outcome<>(null, FileException.Code.NOT_FOUND);
        // K94: while the team examines the file, what is absent, expired or sent back is added; it waits with the whole file.
        boolean approved = "approved".equals(context.state()), examined = "submitted".equals(context.state());
        if (!approved && !examined && !PersistentDriverApplicationService.EDITABLE.contains(context.state())) {
            return new Outcome<>(null, FileException.Code.NOT_EDITABLE);
        }
        // Only what applies to this situation: no taxi title for a personal car, no use
        // authorization when the driver declared holding the vehicle.
        if (!requirement.appliesTo(context.category(), context.usageRight())) return new Outcome<>(null, FileException.Code.NOT_APPLICABLE);
        String vehicleKey = requirement.scope() == DocumentCatalog.Scope.PERSON
                ? PersistentDriverApplicationService.PERSON_KEY : context.vehicleKey();
        if (vehicleKey == null) return new Outcome<>(null, FileException.Code.VEHICLE_REQUIRED);
        if (approved || examined || PieceReviews.servingFile(jdbc, gate, account)) {
            var standing = examined ? PieceReviews.documentWhileExamined(jdbc, gate, account, requirement.code(), vehicleKey, today(now))
                    : PieceReviews.document(jdbc, gate, account, requirement.code(), vehicleKey, today(now));
            if (standing == PieceReviews.Standing.STILL_VALID) return new Outcome<>(null, FileException.Code.PIECE_STILL_VALID);
            if (standing == PieceReviews.Standing.UNDER_REVIEW) return new Outcome<>(null, FileException.Code.PIECE_UNDER_REVIEW);
        }
        return new Outcome<>(new Target(vehicleKey, approved), null);
    }
    private String request(UUID account, UUID key) { return store.mac("driver-document-request-v1", account.toString(), key.toString()); }
    private static LocalDate today(Instant now) { return LocalDate.ofInstant(now, ZoneId.of("Africa/Douala")); }

    /** The owner reads their own documents, current or replaced. */
    public Content content(char[] token, String client, UUID documentId) {
        if (documentId == null) throw new FileException(FileException.Code.INVALID_REQUEST);
        Outcome<UUID> outcome = sessions.withAuthenticatedSession(token, client, session -> {
            var rows = jdbc.query("SELECT id FROM driver_document WHERE gate_hash=? AND id=? AND account_id=?",
                    (rs, n) -> UUID.fromString(rs.getString(1)), gate, documentId.toString(), session.accountId().toString());
            return rows.isEmpty() ? new Outcome<UUID>(null, FileException.Code.NOT_FOUND) : new Outcome<>(rows.getFirst(), null);
        });
        if (outcome.refusal != null) throw new FileException(outcome.refusal);
        return new Content(store.read(outcome.value, gate));
    }

    /**
     * ADMISSION agent: only documents of a candidate who has at least one file already sent to
     * examination (the founder also reads those of a file not sent yet, 24 December 2026), never the agent's own; every read is written to the audit journal.
     */
    public Content examinationContent(char[] token, String client, char[] adminToken, UUID documentId) {
        if (admin == null) throw new FileException(FileException.Code.SERVICE_UNAVAILABLE);
        if (documentId == null) throw new FileException(FileException.Code.INVALID_REQUEST);
        Outcome<UUID> outcome = admin.withAdmin(token, client, adminToken, AdminFunction.ADMISSION, (session, context) -> {
            boolean founder = context.allows(AdminFunction.HABILITATIONS);
            var rows = jdbc.query("SELECT d.account_id FROM driver_document d WHERE d.gate_hash=? AND d.id=? AND EXISTS "
                    + "(SELECT 1 FROM driver_application a WHERE a.gate_hash=d.gate_hash AND a.account_id=d.account_id" + (founder ? ")" : " AND a.state<>'draft')"),
                    (rs, n) -> rs.getString(1), gate, documentId.toString());
            // The founder alone reads his own file as an examiner (16 December 2026); the reading is written like any other.
            if (rows.isEmpty() || (rows.getFirst().equals(context.accountId().toString()) && !founder)
                    || FounderShield.covers(jdbc, gate, rows.getFirst(), context)) {
                return new Outcome<UUID>(null, FileException.Code.NOT_FOUND);
            }
            jdbc.update("INSERT INTO audit_event (occurred_at,event_type,actor_ref,actor_scope,object_type,object_ref,reason_code,outcome,correlation_ref) VALUES (?,?,?,?,?,?,?,?,?)",
                    sql(session.serverTime()), "PRIVATE_FILE_READ", context.accountId().toString(), "ADMISSION", "driver_document",
                    documentId.toString(), "EXAMINATION", "GRANTED", context.adminSessionId().toString());
            return new Outcome<>(documentId, null);
        }, code -> new Outcome<UUID>(null, switch (code) {
            case NOT_AUTHORIZED -> FileException.Code.NOT_AUTHORIZED;
            case INVALID_ADMIN_SESSION -> FileException.Code.INVALID_ADMIN_SESSION;
            default -> FileException.Code.SERVICE_UNAVAILABLE;
        }));
        if (outcome.refusal != null) throw new FileException(outcome.refusal);
        return new Content(store.read(outcome.value, gate));
    }

    private static DocumentView view(java.sql.ResultSet rs, boolean replay) throws java.sql.SQLException {
        return new DocumentView(UUID.fromString(rs.getString("id")), rs.getString("document_type"), rs.getString("review_state"),
                rs.getObject("valid_until", LocalDate.class), rs.getInt("byte_size"),
                rs.getObject("created_at", LocalDateTime.class).toInstant(ZoneOffset.UTC), replay);
    }
    private static LocalDateTime sql(Instant value) { return LocalDateTime.ofInstant(value, ZoneOffset.UTC); }
    @Override public String toString() { return "DriverDocumentService[REDACTED]"; }
}
