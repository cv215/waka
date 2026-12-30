package com.waka.identity.admission;

import com.waka.identity.admin.AdminException;
import com.waka.identity.admin.AdminFunction;
import com.waka.identity.admin.FounderShield;
import com.waka.identity.admin.PersistentAdminService;
import com.waka.identity.profile.PersistentProfileService;
import com.waka.identity.session.PersistentSessionService;
import java.time.Instant;
import java.time.LocalDate;
import java.time.LocalDateTime;
import java.time.ZoneOffset;
import java.time.temporal.ChronoUnit;
import java.util.ArrayList;
import java.util.HashMap;
import java.util.List;
import java.util.Map;
import java.util.Objects;
import java.util.Set;
import java.util.UUID;
import org.springframework.jdbc.core.JdbcTemplate;

/**
 * Founder, 16 December 2026 (« Oui, juste après »): the pieces of a driver already approved. He reads what is missing, to
 * correct or expired and sends it with the ordinary document and photo routes ({@link PieceReviews} says what may be
 * sent); an examiner (ADMISSION) accepts it or asks for a correction, piece by piece. He keeps driving meanwhile: nothing
 * here changes the state of his file nor the decision that approved it. Nobody decides his own pieces, except the founder.
 */
public final class DriverPieces {
    /**
     * One piece of the driver's file. {@code kind}: document or photo; {@code state}: missing, received, to_correct,
     * expired, accepted; {@code waiting}: an examiner has it; {@code sendable}: he may send one now; {@code blocking}: new
     * rides are blocked until one is accepted; {@code needsRegistration}: the number plate must be declared first.
     */
    public record Piece(String kind, String code, String document, String explanation, String state, String reasonCode,
            LocalDate validUntil, Instant sentAt, boolean waiting, boolean sendable, boolean blocking, boolean needsRegistration) { }
    public record Pieces(UUID applicationId, String category, List<Piece> pieces, Instant serverTime) { }
    /** One piece waiting, with what the examiner needs to judge it: no account, no plate, no telephone. */
    public record QueueItem(UUID pieceId, String kind, String code, String document, UUID fileId, LocalDate validUntil, boolean expired,
            Instant sentAt, UUID applicationId, String category, String firstName, String brand, String model, String color, Integer year,
            boolean own) {
        @Override public String toString() { return "QueueItem[REDACTED]"; }
    }
    public record Decision(UUID pieceId, String state, String reasonCode, Instant decidedAt, boolean idempotentReplay) { }

    /** The reasons of apps/admin/lib/src/review_reasons.dart for one element; no free text. */
    public static final Set<String> PHOTO_REASONS = Set.of("PLATE_UNREADABLE", "PHOTO_UNUSABLE", "PHOTO_FRAMING", "PHOTO_VEHICLE_MISMATCH",
            "VEHICLE_NOT_ELIGIBLE");
    public static final Set<String> PERSON_REASONS = Set.of("DOCUMENT_UNREADABLE", "DOCUMENT_INCOMPLETE", "DOCUMENT_EXPIRED",
            "DOCUMENT_WRONG_TYPE", "NAME_MISMATCH", "LICENCE_CATEGORY_WRONG", "DOCUMENT_FALSIFIED");
    public static final Set<String> VEHICLE_REASONS = Set.of("DOCUMENT_UNREADABLE", "DOCUMENT_INCOMPLETE", "DOCUMENT_EXPIRED",
            "DOCUMENT_WRONG_TYPE", "VEHICLE_MISMATCH", "INSURANCE_NOT_COVERING", "VEHICLE_NOT_ELIGIBLE", "DOCUMENT_FALSIFIED");

    private record Out<T>(T value, AdmissionException.Code refusal) { }
    private record Row(UUID account, UUID application, String code, UUID document, UUID photo, String state) { }

    private final PersistentSessionService sessions;
    private final PersistentAdminService admin;
    private final PersistentDriverApplicationService applications;
    private final JdbcTemplate jdbc;
    private final PersistentProfileService profiles;
    private final String gate;
    private volatile java.util.function.Consumer<UUID> corrections = driver -> { };

    /** {@code profiles} may be null: the examiner then sees no first name rather than a guess. */
    public DriverPieces(PersistentSessionService sessions, PersistentAdminService admin, PersistentDriverApplicationService applications,
            JdbcTemplate jdbc, PersistentProfileService profiles) {
        this.sessions = Objects.requireNonNull(sessions);
        this.admin = Objects.requireNonNull(admin);
        this.applications = Objects.requireNonNull(applications);
        this.jdbc = Objects.requireNonNull(jdbc);
        this.profiles = profiles;
        if (!sessions.usesDataSource(jdbc.getDataSource())) throw new IllegalArgumentException("PIECES_DEPENDENCIES_MISMATCH");
        this.gate = sessions.identityGateHash();
    }

    /** K82: who tells the driver that a piece is to send again, once the decision is kept. */
    public void useCorrectionAlerts(java.util.function.Consumer<UUID> alerts) { corrections = Objects.requireNonNull(alerts); }

    /** The driver's own approved file, piece by piece; another driver's file is indistinguishable from an unknown one. */
    public Pieces pieces(char[] token, String client, UUID applicationId) {
        if (applicationId == null) throw invalid();
        return unwrap(sessions.withAuthenticatedRead(token, client, session -> {
            UUID account = session.accountId();
            Instant now = session.serverTime();
            var context = applications.requirementContextLocked(account, applicationId, now);
            if (context == null) return new Out<Pieces>(null, AdmissionException.Code.NOT_FOUND);
            if (!"approved".equals(context.state())) return new Out<Pieces>(null, AdmissionException.Code.NOT_APPROVED);
            Map<String, Instant> waiting = PieceReviews.waitingOf(jdbc, gate, account);
            List<Piece> result = new ArrayList<>(documents(account, applicationId, context, waiting, now));
            Map<String, String> photos = new HashMap<>();
            jdbc.query("SELECT photo_view,id FROM vehicle_photo WHERE gate_hash=? AND application_id=? AND account_id=? AND current_marker=1",
                    (rs, n) -> photos.put(rs.getString(1), rs.getString(2)), gate, applicationId.toString(), account.toString());
            var judged = PieceReviews.photoJudgements(jdbc, gate, applicationId);
            for (String view : AdmissionReviewService.VIEWS) {
                String id = photos.get(view);
                boolean examined = id != null && waiting.containsKey(id);
                var last = id == null || examined ? null : judged.get(id);
                String state = id == null ? "missing" : last == null ? "received" : last.result();
                result.add(new Piece("photo", view, null, null, state, "to_correct".equals(state) ? last.reasonCode() : null, null,
                        examined ? waiting.get(id) : null, examined, !examined && !"accepted".equals(state), false, false));
            }
            return new Out<>(new Pieces(applicationId, context.category(), List.copyOf(result), now), null);
        }));
    }

    private List<Piece> documents(UUID account, UUID applicationId, PersistentDriverApplicationService.RequirementContext context,
            Map<String, Instant> waiting, Instant now) {
        var basis = applications.accessBasisLocked(account, now);
        boolean serving = basis != null && applicationId.equals(basis.applicationId());
        var judged = PieceReviews.documentJudgements(jdbc, gate, account);
        List<Piece> result = new ArrayList<>();
        for (var r : applications.requirementsLocked(account, applicationId, now)) {
            String id = r.documentId() == null ? null : r.documentId().toString();
            String state = id == null ? "missing" : r.expired() ? "expired" : r.reviewState();
            boolean examined = id != null && waiting.containsKey(id);
            boolean plate = context.vehicleKey() == null && applications.requirement(r.code()).scope() == DocumentCatalog.Scope.VEHICLE;
            var last = "to_correct".equals(state) ? judged.get(id) : null;
            boolean sendable = !plate && !"accepted".equals(state) && !("received".equals(state) && examined);
            result.add(new Piece("document", r.code(), r.document(), r.explanation(), state, last == null ? null : last.reasonCode(),
                    r.validUntil(), examined ? waiting.get(id) : null, examined, sendable,
                    serving && basis.blockedBy(r), plate));
        }
        return result;
    }

    /**
     * ADMISSION: the pieces waiting, oldest first, a page at a time. Only of open accounts still approved; never the
     * examiner's own, except the founder's.
     */
    public DriverWithdrawals.Page<QueueItem> queue(char[] token, String client, char[] adminToken, String cursor) {
        Object[] after = DriverWithdrawals.cursor(cursor);
        return unwrap(admin.withAdmin(token, client, adminToken, AdminFunction.ADMISSION, (session, context) -> {
            Instant now = session.serverTime();
            LocalDate today = LocalDate.ofInstant(now, PersistentDriverApplicationService.CAMEROON);
            String reader = context.accountId().toString(), from = "";
            List<Object> args = new ArrayList<>(List.of(gate));
            if (ExaminerLevel.of(jdbc, gate, context) != ExaminerLevel.FOUNDER) {
                from = " AND r.account_id<>?" + FounderShield.outside("r.gate_hash", "r.account_id"); // the founder's are his alone
                args.add(reader);
            }
            if (after != null) { from += " AND (r.sent_at>? OR (r.sent_at=? AND r.id>?))"; args.add(after[0]); args.add(after[0]); args.add(after[1]); }
            record Waiting(UUID id, UUID account, UUID application, String category, String code, UUID document, UUID photo, LocalDate validUntil, Instant at) { }
            var rows = jdbc.query("SELECT r.id,r.account_id,r.application_id,a.requested_category,r.piece_code,r.document_id,r.photo_id,d.valid_until,r.sent_at "
                    + "FROM " + PieceReviews.WAITING + from + " ORDER BY r.sent_at,r.id LIMIT " + (DriverWithdrawals.PAGE + 1),
                    (rs, n) -> new Waiting(uuid(rs.getString(1)), uuid(rs.getString(2)), uuid(rs.getString(3)), rs.getString(4), rs.getString(5),
                            uuid(rs.getString(6)), uuid(rs.getString(7)), rs.getObject(8, LocalDate.class),
                            rs.getObject(9, LocalDateTime.class).toInstant(ZoneOffset.UTC)), args.toArray());
            var page = DriverWithdrawals.page(rows, Waiting::at, Waiting::id);
            List<QueueItem> items = new ArrayList<>();
            for (Waiting w : page.items()) {
                var car = applications.approvedCarForReading(w.account, now);
                VehicleFields f = car == null ? VehicleFields.EMPTY : car.fields();
                var requirement = w.document == null ? null : applications.requirement(w.code);
                items.add(new QueueItem(w.id, w.document == null ? "photo" : "document", w.code,
                        requirement == null ? null : requirement.documentFor(w.category), w.document == null ? w.photo : w.document,
                        w.validUntil, w.validUntil != null && w.validUntil.isBefore(today), w.at, w.application, w.category,
                        firstName(w.account), f.brand(), f.model(), f.color(), f.year(), w.account.toString().equals(reader)));
            }
            return new Out<>(new DriverWithdrawals.Page<>(List.copyOf(items), page.next()), null);
        }, DriverPieces::refusedByAdmin));
    }

    /**
     * ADMISSION: {@code action} accept (no reason) or request_correction (one of the reasons of this kind of piece).
     * {@code key} identifies the request: the same agent sending the same decision again gets the same answer. The file
     * and the piece are locked and checked again: a piece replaced or decided meanwhile is never judged. An identity
     * document or a licence is accepted only with {@code read}, the end date read on it, which replaces the driver's.
     */
    public Decision decide(char[] token, String client, char[] adminToken, UUID pieceId, UUID key, String action, String reasonCode,
            EndDate read) {
        boolean accept = "accept".equals(action);
        if (pieceId == null || key == null || !(accept || "request_correction".equals(action)) || accept != (reasonCode == null)) throw invalid();
        String target = accept ? "accepted" : "to_correct";
        var driver = new java.util.concurrent.atomic.AtomicReference<UUID>();
        Decision made = unwrap(admin.withAdmin(token, client, adminToken, AdminFunction.ADMISSION, (session, context) -> {
            Instant now = session.serverTime().truncatedTo(ChronoUnit.MICROS);
            String agent = context.accountId().toString(), id = pieceId.toString();
            Out<Decision> replay = replay(key, id, agent, target, reasonCode, read);
            if (replay != null) return replay;
            Row found = piece(id, "");
            if (found == null) return refused(AdmissionException.Code.NOT_FOUND);
            if (FounderShield.covers(jdbc, gate, found.account.toString(), context)) return refused(AdmissionException.Code.NOT_FOUND);
            boolean own = found.account.equals(context.accountId());
            if (own && ExaminerLevel.of(jdbc, gate, context) != ExaminerLevel.FOUNDER) {
                denied(now, context, id);
                return refused(AdmissionException.Code.CONFLICT_OF_INTEREST);
            }
            // The same order everywhere: the account, the file, then the piece.
            if (jdbc.query("SELECT id FROM identity_account WHERE gate_hash=? AND id=? AND status='ACTIVE' FOR UPDATE",
                    (rs, n) -> rs.getString(1), gate, found.account.toString()).isEmpty()) return refused(AdmissionException.Code.NOT_FOUND);
            var file = applications.requirementContextLocked(found.account, found.application, now);
            Row piece = piece(id, " FOR UPDATE");
            if (piece == null || !"waiting".equals(piece.state)) return refused(AdmissionException.Code.ALREADY_DECIDED);
            if (file == null || !"approved".equals(file.state())) return refused(AdmissionException.Code.NOT_APPROVED);
            if (!accept && !reasons(piece).contains(reasonCode)) return refused(AdmissionException.Code.INVALID_REQUEST);
            if (piece.document != null) {
                LocalDate validUntil = jdbc.queryForObject("SELECT valid_until FROM driver_document WHERE gate_hash=? AND id=?",
                        LocalDate.class, gate, piece.document.toString());
                LocalDate today = LocalDate.ofInstant(now, PersistentDriverApplicationService.CAMEROON);
                var refusal = EndDate.refusal(applications.requirement(piece.code), accept, read, today);
                if (refusal != null) return refused(refusal);
                if (accept && read == null && validUntil != null && validUntil.isBefore(today)) return refused(AdmissionException.Code.PIECE_EXPIRED);
                if (jdbc.update("UPDATE driver_document SET review_state=?,reviewed_at=? WHERE gate_hash=? AND id=? AND account_id=? AND current_marker=1 AND review_state='received'",
                        target, sql(now), gate, piece.document.toString(), piece.account.toString()) != 1) {
                    return refused(AdmissionException.Code.VERSION_CONFLICT);
                }
                if (read != null) read.record(jdbc, gate, piece.document, context, now);
            } else if (read != null) {
                return refused(AdmissionException.Code.INVALID_REQUEST);
            } else if (jdbc.queryForList("SELECT id FROM vehicle_photo WHERE gate_hash=? AND id=? AND account_id=? AND current_marker=1", String.class,
                    gate, piece.photo.toString(), piece.account.toString()).isEmpty()) {
                return refused(AdmissionException.Code.VERSION_CONFLICT);
            }
            // The piece is locked and was read waiting: this always changes it, or the whole decision is undone.
            if (jdbc.update("UPDATE driver_piece_review SET state=?,waiting_marker=NULL,decided_at=?,decided_by=?,reason_code=?,decision_key=? WHERE gate_hash=? AND id=? AND waiting_marker=1",
                    target, sql(now), agent, reasonCode, key.toString(), gate, id) != 1) throw new IllegalStateException("PIECE_NOT_WAITING");
            jdbc.update("INSERT INTO audit_event (occurred_at,event_type,actor_ref,actor_scope,object_type,object_ref,reason_code,outcome,correlation_ref) VALUES (?,?,?,?,?,?,?,?,?)",
                    sql(now), own ? "DRIVER_OWN_PIECE_DECIDED" : "DRIVER_PIECE_DECIDED", agent, "ADMISSION", "driver_piece_review", id,
                    accept ? "ACCEPTED" : reasonCode, "APPLIED", context.adminSessionId().toString());
            driver.set(found.account);
            return new Out<>(new Decision(pieceId, target, reasonCode, now, false), null);
        }, DriverPieces::refusedByAdmin));
        if (!accept && !made.idempotentReplay() && driver.get() != null) {
            try { corrections.accept(driver.get()); }
            catch (RuntimeException untold) { /* « Mes pièces » says it too */ }
        }
        return made;
    }

    /** Trying to decide one's own piece is written down, at most one line a minute for each person. */
    private void denied(Instant at, PersistentAdminService.AdminContext context, String id) {
        Integer recent = jdbc.queryForObject("SELECT COUNT(*) FROM audit_event WHERE event_type='DRIVER_PIECE_DECISION_DENIED' AND actor_ref=? AND occurred_at>?",
                Integer.class, context.accountId().toString(), sql(at.minusSeconds(60)));
        if (recent != null && recent > 0) return;
        jdbc.update("INSERT INTO audit_event (occurred_at,event_type,actor_ref,actor_scope,object_type,object_ref,reason_code,outcome,correlation_ref) VALUES (?,?,?,?,?,?,?,?,?)",
                sql(at), "DRIVER_PIECE_DECISION_DENIED", context.accountId().toString(), "ADMISSION", "driver_piece_review", id, "CONFLICT_OF_INTEREST",
                "DENIED", context.adminSessionId().toString());
    }

    private Row piece(String id, String lock) {
        var rows = jdbc.query("SELECT account_id,application_id,piece_code,document_id,photo_id,state FROM driver_piece_review WHERE gate_hash=? AND id=?" + lock,
                (rs, n) -> new Row(uuid(rs.getString(1)), uuid(rs.getString(2)), rs.getString(3), uuid(rs.getString(4)), uuid(rs.getString(5)),
                        rs.getString(6)), gate, id);
        return rows.isEmpty() ? null : rows.getFirst();
    }

    private Set<String> reasons(Row piece) {
        if (piece.photo != null) return PHOTO_REASONS;
        var requirement = applications.requirement(piece.code);
        return requirement != null && requirement.scope() == DocumentCatalog.Scope.PERSON ? PERSON_REASONS : VEHICLE_REASONS;
    }

    /** Null, or the answer of a decision already made with this key (or the refusal of a key used for something else). */
    private Out<Decision> replay(UUID key, String id, String agent, String target, String reasonCode, EndDate read) {
        record Used(String id, String agent, String state, String reason, Instant at, LocalDate until, String code) { }
        var used = jdbc.query("SELECT r.id,r.decided_by,r.state,r.reason_code,r.decided_at,d.valid_until,r.piece_code FROM driver_piece_review r "
                + "LEFT JOIN driver_document d ON d.gate_hash=r.gate_hash AND d.id=r.document_id WHERE r.gate_hash=? AND r.decision_key=?",
                (rs, n) -> new Used(rs.getString(1), rs.getString(2), rs.getString(3), rs.getString(4),
                        rs.getObject(5, LocalDateTime.class).toInstant(ZoneOffset.UTC), rs.getObject(6, LocalDate.class), rs.getString(7)), gate, key.toString());
        if (used.isEmpty()) return null;
        Used u = used.getFirst();
        return id.equals(u.id) && agent.equals(u.agent) && target.equals(u.state) && Objects.equals(reasonCode, u.reason)
                && (read != null) == ("accepted".equals(u.state) && EndDate.asked(applications.requirement(u.code)))
                && (read == null || Objects.equals(read.day(), u.until))
                ? new Out<>(new Decision(UUID.fromString(id), target, reasonCode, u.at, true), null)
                : refused(AdmissionException.Code.IDEMPOTENCY_KEY_REUSED);
    }

    private String firstName(UUID account) { return firstName(profiles, account); }
    static String firstName(PersistentProfileService profiles, UUID account) {
        String name = profiles == null ? null : profiles.displayNameLocked(account);
        return name == null || name.isBlank() ? null : name.trim().split("\\s+")[0];
    }
    private static UUID uuid(String value) { return value == null ? null : UUID.fromString(value); }
    private static <T> Out<T> refused(AdmissionException.Code code) { return new Out<>(null, code); }
    private static <T> Out<T> refusedByAdmin(AdminException.Code code) {
        return refused(switch (code) {
            case NOT_AUTHORIZED -> AdmissionException.Code.NOT_AUTHORIZED;
            case INVALID_ADMIN_SESSION -> AdmissionException.Code.INVALID_ADMIN_SESSION;
            default -> AdmissionException.Code.SERVICE_UNAVAILABLE;
        });
    }
    private static <T> T unwrap(Out<T> out) {
        if (out.refusal != null) throw new AdmissionException(out.refusal);
        return out.value;
    }
    private static LocalDateTime sql(Instant value) { return LocalDateTime.ofInstant(value, ZoneOffset.UTC); }
    private static AdmissionException invalid() { return new AdmissionException(AdmissionException.Code.INVALID_REQUEST); }
    @Override public String toString() { return "DriverPieces[REDACTED]"; }
}
