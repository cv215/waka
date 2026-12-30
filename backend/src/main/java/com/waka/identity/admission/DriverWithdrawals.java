package com.waka.identity.admission;

import com.waka.identity.admin.AdminException;
import com.waka.identity.admin.AdminFunction;
import com.waka.identity.admin.FounderShield;
import com.waka.identity.admin.PersistentAdminService;
import java.nio.charset.StandardCharsets;
import java.time.Instant;
import java.time.LocalDateTime;
import java.time.ZoneOffset;
import java.time.temporal.ChronoUnit;
import java.util.ArrayList;
import java.util.Arrays;
import java.util.List;
import java.util.Objects;
import java.util.UUID;
import org.springframework.jdbc.core.JdbcTemplate;

/**
 * Founder, 13 December 2026 (« un examinateur ne peux pas supprimé les candidats deja validé uniquement sur demande et
 * avec un motif de suppression et cette demande remonte à son chef et à l'admin »).
 *
 * <ul>
 *   <li>Any holder of ADMISSION asks to withdraw an approved driver, with a reason from a closed list and a text.</li>
 *   <li>The chief examiner, the deputy or the super administrator accepts or refuses it; never the one who asked, nor the
 *   driver himself. One request waits per driver at a time.</li>
 *   <li>Accepted, the driver's files are closed as {@code withdrawn}: nothing is deleted (pieces, photos, decisions,
 *   rides, payments). He receives no more rides; a ride under way ends normally; his voyages to come leave the search and
 *   take no more booking, and those already booked are counted for the assistance (founder's choice). His paid
 *   subscription period stays as it is, with no automatic refund. He may send a new file, examined again.</li>
 *   <li>The queue stays shared. Every request and decision is written to the journal.</li>
 * </ul>
 */
public final class DriverWithdrawals {
    public static final List<String> REASONS = List.of("FAUX_DOCUMENTS", "CONDUITE_DANGEREUSE", "PLAINTES_REPETEES",
            "COMPORTEMENT_INACCEPTABLE", "VEHICULE_NON_CONFORME", "PAIEMENT_HORS_APPLI", "DEMANDE_DU_CHAUFFEUR", "AUTRE");
    public static final List<String> REFUSALS = List.of("MOTIF_INSUFFISANT", "AVERTISSEMENT_SUFFIT", "ERREUR_DE_CHAUFFEUR", "AUTRE");
    /** A page of the queue or of the approved drivers; more than a million files are read page by page. */
    public static final int PAGE = 50;

    /**
     * One request. {@code mine}: asked by the reader; {@code mayDecide}: the reader may accept or refuse it now.
     * {@code upcomingVoyages}/{@code upcomingPassengers}: the driver's voyages to come that already carry passengers.
     */
    public record Withdrawal(UUID withdrawalId, UUID applicationId, UUID driverAccountId, String category,
            String reasonCode, String details, Instant requestedAt, boolean mine, String state, Instant decidedAt,
            String decisionReason, boolean mayDecide, int upcomingVoyages, int upcomingPassengers, boolean replay) {
        @Override public String toString() { return "Withdrawal[REDACTED]"; }
    }
    /** An approved driver of the list, with whether a withdrawal waits for him. */
    public record ApprovedDriver(UUID applicationId, UUID accountId, String category, Instant submittedAt,
            boolean withdrawalPending) { }
    /** A page; {@code next} is the cursor of the following one, or null at the end. */
    public record Page<T>(List<T> items, String next) { }

    private record Out<T>(T value, AdmissionException.Code refusal) { }
    private record Request(String id, String driver, String application, String requester, String reason, String keyId,
            byte[] cipher, Instant requestedAt, String state, String decidedBy, Instant decidedAt, String decisionReason) { }

    static final int MAX_PENDING_PER_REQUESTER = 20;
    private final PersistentAdminService admin;
    private final JdbcTemplate jdbc;
    private final AdmissionCrypto crypto;
    private final String gate;

    public DriverWithdrawals(PersistentAdminService admin, JdbcTemplate jdbc, AdmissionCrypto crypto, String gate) {
        this.admin = Objects.requireNonNull(admin);
        this.jdbc = Objects.requireNonNull(jdbc);
        this.crypto = Objects.requireNonNull(crypto);
        this.gate = Objects.requireNonNull(gate);
    }

    /** Asks to withdraw the approved driver of {@code applicationId}; {@code key} makes a repeated click harmless. */
    public Withdrawal request(char[] token, String client, char[] adminToken, UUID applicationId, UUID key,
            String reasonCode, String details) {
        if (applicationId == null || key == null || reasonCode == null || !REASONS.contains(reasonCode)) throw invalid();
        String text = AdmissionReviewService.details(details);
        if (text == null) throw invalid();
        return unwrap(admin.withAdmin(token, client, adminToken, AdminFunction.ADMISSION, (session, context) -> {
            String agent = context.accountId().toString();
            String requestMac = crypto.mac("driver-withdrawal-request-v1", agent, key.toString());
            String payload = crypto.mac("driver-withdrawal-payload-v1", agent, applicationId.toString(), reasonCode, text);
            var previous = jdbc.query("SELECT id,payload_mac FROM driver_withdrawal WHERE gate_hash=? AND request_mac=? FOR UPDATE",
                    (rs, n) -> new String[] { rs.getString(1), rs.getString(2) }, gate, requestMac);
            if (!previous.isEmpty()) {
                if (!AdmissionCrypto.equal(previous.getFirst()[1], payload)) return new Out<Withdrawal>(null, AdmissionException.Code.IDEMPOTENCY_KEY_REUSED);
                return new Out<>(view(load(previous.getFirst()[0]), agent, decider(context), session.serverTime(), true), null);
            }
            var files = jdbc.query("SELECT account_id,state,open_marker,serving_marker FROM driver_application WHERE gate_hash=? AND id=? FOR UPDATE",
                    (rs, n) -> new Object[] { rs.getString(1), rs.getString(2), rs.getObject(3), rs.getObject(4) }, gate, applicationId.toString());
            if (files.isEmpty()) return new Out<Withdrawal>(null, AdmissionException.Code.NOT_FOUND);
            String driver = (String) files.getFirst()[0];
            if (driver.equals(agent)) return new Out<Withdrawal>(null, AdmissionException.Code.CONFLICT_OF_INTEREST);
            if (FounderShield.covers(jdbc, gate, driver, context)) return new Out<Withdrawal>(null, AdmissionException.Code.NOT_FOUND);
            if (!"approved".equals(files.getFirst()[1]) || (files.getFirst()[2] == null && files.getFirst()[3] == null)) {
                return new Out<Withdrawal>(null, AdmissionException.Code.NOT_APPROVED);
            }
            if (!jdbc.query("SELECT id FROM driver_withdrawal WHERE gate_hash=? AND driver_account_id=? AND pending_marker=1 FOR UPDATE",
                    (rs, n) -> rs.getString(1), gate, driver).isEmpty()) {
                return new Out<Withdrawal>(null, AdmissionException.Code.WITHDRAWAL_PENDING);
            }
            // Security review, 13 December 2026: one examiner cannot fill the shared list (and hide the others' requests).
            if (jdbc.queryForObject("SELECT COUNT(*) FROM driver_withdrawal WHERE gate_hash=? AND requested_by=? AND pending_marker=1",
                    Integer.class, gate, agent) >= MAX_PENDING_PER_REQUESTER) {
                return new Out<Withdrawal>(null, AdmissionException.Code.TOO_MANY_PENDING);
            }
            Instant now = session.serverTime().truncatedTo(ChronoUnit.MICROS);
            UUID id = UUID.randomUUID();
            byte[] plain = text.getBytes(StandardCharsets.UTF_8), cipher;
            try { cipher = crypto.encrypt(plain, aad(id.toString(), applicationId.toString())); }
            finally { Arrays.fill(plain, (byte) 0); }
            jdbc.update("INSERT INTO driver_withdrawal (gate_hash,id,driver_account_id,application_id,requested_by,reason_code,key_id,details_cipher,request_mac,payload_mac,requested_at,state,pending_marker) VALUES (?,?,?,?,?,?,?,?,?,?,?,'pending',1)",
                    gate, id.toString(), driver, applicationId.toString(), agent, reasonCode, crypto.keyId(), cipher, requestMac,
                    payload, sql(now));
            audit(now, context, "DRIVER_WITHDRAWAL_REQUESTED", id.toString(), reasonCode);
            return new Out<>(view(load(id.toString()), agent, decider(context), now, false), null);
        }, DriverWithdrawals::refusedByAdmin));
    }

    /** The requests waiting (oldest first), then the twenty latest decided; shared by every examiner. */
    public List<Withdrawal> list(char[] token, String client, char[] adminToken) {
        return unwrap(admin.withAdmin(token, client, adminToken, AdminFunction.ADMISSION, (session, context) -> {
            String agent = context.accountId().toString();
            boolean decider = decider(context);
            List<Withdrawal> all = new ArrayList<>();
            // K105: a request about the founder is for him alone, also when it was asked before he held that right.
            String others = context.allows(AdminFunction.HABILITATIONS) ? "" : FounderShield.outside("driver_withdrawal.gate_hash", "driver_withdrawal.driver_account_id");
            for (String id : jdbc.query("SELECT id FROM driver_withdrawal WHERE gate_hash=? AND state='pending'" + others + " ORDER BY requested_at,id LIMIT 200",
                    (rs, n) -> rs.getString(1), gate)) all.add(view(load(id), agent, decider, session.serverTime(), false));
            for (String id : jdbc.query("SELECT id FROM driver_withdrawal WHERE gate_hash=? AND state<>'pending'" + others + " ORDER BY decided_at DESC,id LIMIT 20",
                    (rs, n) -> rs.getString(1), gate)) all.add(view(load(id), agent, decider, session.serverTime(), false));
            return new Out<>(List.copyOf(all), null);
        }, DriverWithdrawals::refusedByAdmin));
    }

    /**
     * Accepts ({@code refusalReason} null) or refuses the request. Repeated by the same person with the same answer, the
     * decision is given back unchanged.
     */
    public Withdrawal decide(char[] token, String client, char[] adminToken, UUID withdrawalId, boolean accept,
            String refusalReason) {
        if (withdrawalId == null || (accept ? refusalReason != null : refusalReason == null || !REFUSALS.contains(refusalReason))) throw invalid();
        // ADMISSION is checked here rather than by withAdmin, so that a staff member without it is journaled too.
        return unwrap(admin.withAdmin(token, client, adminToken, null, (session, context) -> {
            // Security review, 13 December 2026: an attempt by someone who may not decide stays in the journal (the
            // transaction commits the refusal; only the identifier asked for, never a text).
            if (!context.allows(AdminFunction.ADMISSION)) {
                denied(session.serverTime(), context, withdrawalId.toString(), "NO_ADMISSION");
                return new Out<Withdrawal>(null, AdmissionException.Code.NOT_AUTHORIZED);
            }
            if (!decider(context)) {
                denied(session.serverTime(), context, withdrawalId.toString(), "NOT_A_DECIDER");
                return new Out<Withdrawal>(null, AdmissionException.Code.NOT_AUTHORIZED);
            }
            String agent = context.accountId().toString();
            Request request = lockedRequest(withdrawalId.toString());
            if (request == null) return new Out<Withdrawal>(null, AdmissionException.Code.NOT_FOUND);
            if (FounderShield.covers(jdbc, gate, request.driver, context)) {
                denied(session.serverTime(), context, request.id, "FOUNDER_PROTECTED");
                return new Out<Withdrawal>(null, AdmissionException.Code.NOT_FOUND);
            }
            if (agent.equals(request.requester) || agent.equals(request.driver)) {
                denied(session.serverTime(), context, request.id, "CONFLICT_OF_INTEREST");
                return new Out<Withdrawal>(null, AdmissionException.Code.CONFLICT_OF_INTEREST);
            }
            Instant now = session.serverTime().truncatedTo(ChronoUnit.MICROS);
            String target = accept ? "accepted" : "refused";
            if (!"pending".equals(request.state)) {
                boolean same = agent.equals(request.decidedBy) && target.equals(request.state)
                        && Objects.equals(refusalReason, request.decisionReason);
                if (!same) return new Out<Withdrawal>(null, AdmissionException.Code.ALREADY_DECIDED);
                return new Out<>(view(request, agent, true, now, true), null);
            }
            if (accept) {
                // Every file the driver works with or prepares closes with him: the approved one (open or still serving
                // during a change of situation) and a change of situation not yet decided.
                var open = jdbc.query("SELECT id,state FROM driver_application WHERE gate_hash=? AND account_id=? AND (open_marker=1 OR serving_marker=1) FOR UPDATE",
                        (rs, n) -> new String[] { rs.getString(1), rs.getString(2) }, gate, request.driver);
                // Security review, 13 December 2026: the file asked about must still be the approved one; a newer file
                // approved since was never examined under this request, so it is not withdrawn by it.
                if (open.stream().noneMatch(f -> f[0].equals(request.application) && "approved".equals(f[1]))) {
                    return new Out<Withdrawal>(null, AdmissionException.Code.NOT_APPROVED);
                }
                for (String[] file : open) {
                    jdbc.update("UPDATE driver_application SET state='withdrawn',open_marker=NULL,serving_marker=NULL WHERE gate_hash=? AND id=?",
                            gate, file[0]);
                }
            }
            jdbc.update("UPDATE driver_withdrawal SET state=?,pending_marker=NULL,decided_by=?,decided_at=?,decision_reason=? WHERE gate_hash=? AND id=? AND state='pending'",
                    target, agent, sql(now), refusalReason, gate, request.id);
            audit(now, context, accept ? "DRIVER_WITHDRAWAL_ACCEPTED" : "DRIVER_WITHDRAWAL_REFUSED", request.id,
                    accept ? request.reason : refusalReason);
            return new Out<>(view(load(request.id), agent, true, now, false), null);
        }, DriverWithdrawals::refusedByAdmin));
    }

    /**
     * The approved drivers, by date of their file then identifier, never the reader's own; {@code account} narrows to
     * one driver (the identifier he reads in his app). Read along the index, a page at a time.
     */
    public Page<ApprovedDriver> approvedDrivers(char[] token, String client, char[] adminToken, String cursor, UUID account) {
        Object[] after = cursor(cursor);
        return unwrap(admin.withAdmin(token, client, adminToken, AdminFunction.ADMISSION, (session, context) -> {
            List<Object> args = new ArrayList<>(List.of(gate, context.accountId().toString()));
            StringBuilder sql = new StringBuilder("SELECT a.id,a.account_id,a.requested_category,a.submitted_at,"
                    + "EXISTS (SELECT 1 FROM driver_withdrawal w WHERE w.gate_hash=a.gate_hash AND w.driver_account_id=a.account_id AND w.pending_marker=1) "
                    + "FROM driver_application a WHERE a.gate_hash=? AND a.state='approved' AND (a.open_marker=1 OR a.serving_marker=1) AND a.account_id<>?"
                    + (context.allows(AdminFunction.HABILITATIONS) ? "" : FounderShield.outside("a.gate_hash", "a.account_id")));
            if (account != null) { sql.append(" AND a.account_id=?"); args.add(account.toString()); }
            if (after != null) { sql.append(" AND (a.submitted_at>? OR (a.submitted_at=? AND a.id>?))"); args.add(after[0]); args.add(after[0]); args.add(after[1]); }
            sql.append(" ORDER BY a.submitted_at,a.id LIMIT ").append(PAGE + 1);
            var rows = jdbc.query(sql.toString(), (rs, n) -> new ApprovedDriver(UUID.fromString(rs.getString(1)),
                    UUID.fromString(rs.getString(2)), rs.getString(3), instant(rs.getObject(4, LocalDateTime.class)), rs.getBoolean(5)),
                    args.toArray());
            return new Out<>(page(rows, d -> d.submittedAt(), d -> d.applicationId()), null);
        }, DriverWithdrawals::refusedByAdmin));
    }

    /** The cursor of the page after {@code last}: its moment in microseconds and its identifier. */
    public static String cursorOf(Instant at, UUID id) {
        long micros = ChronoUnit.MICROS.between(Instant.EPOCH, at);
        return micros + "_" + id;
    }

    /** A cursor given back by a page, or null; anything else is refused. */
    public static Object[] cursor(String value) {
        if (value == null) return null;
        if (!value.matches("[0-9]{1,17}_[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}")) throw invalid();
        String[] parts = value.split("_");
        Instant at = Instant.EPOCH.plus(Long.parseLong(parts[0]), ChronoUnit.MICROS);
        return new Object[] { sql(at), UUID.fromString(parts[1]).toString() };
    }

    static <T> Page<T> page(List<T> rows, java.util.function.Function<T, Instant> at, java.util.function.Function<T, UUID> id) {
        if (rows.size() <= PAGE) return new Page<>(List.copyOf(rows), null);
        List<T> shown = List.copyOf(rows.subList(0, PAGE));
        T last = shown.getLast();
        return new Page<>(shown, cursorOf(at.apply(last), id.apply(last)));
    }

    /** The chief examiner, the deputy and the super administrator decide; their post is read on every call. */
    private boolean decider(PersistentAdminService.AdminContext context) {
        return ExaminerLevel.of(jdbc, gate, context) != ExaminerLevel.EXAMINER;
    }

    private Withdrawal view(Request r, String reader, boolean decider, Instant now, boolean replay) {
        String category = jdbc.queryForObject("SELECT requested_category FROM driver_application WHERE gate_hash=? AND id=?",
                String.class, gate, r.application);
        String details;
        if (!crypto.keyId().equals(r.keyId)) throw new AdmissionException(AdmissionException.Code.SERVICE_UNAVAILABLE);
        byte[] plain = crypto.decrypt(r.cipher, aad(r.id, r.application));
        try { details = new String(plain, StandardCharsets.UTF_8); }
        finally { Arrays.fill(plain, (byte) 0); }
        int voyages = 0, passengers = 0;
        if (!"refused".equals(r.state)) {
            var booked = jdbc.queryForObject("SELECT COUNT(DISTINCT v.id),COALESCE(SUM(b.seats),0) FROM voyage v JOIN voyage_reservation b "
                    + "ON b.gate_hash=v.gate_hash AND b.voyage_id=v.id AND b.state IN ('awaiting_payment','confirmed') "
                    + "WHERE v.gate_hash=? AND v.driver_account_id=? AND v.state='published' AND v.departure_at>?",
                    (rs, n) -> new int[] { rs.getInt(1), rs.getInt(2) }, gate, r.driver, sql(now));
            voyages = booked[0]; passengers = booked[1];
        }
        boolean mine = reader.equals(r.requester);
        boolean mayDecide = decider && "pending".equals(r.state) && !mine && !reader.equals(r.driver);
        return new Withdrawal(UUID.fromString(r.id), UUID.fromString(r.application), UUID.fromString(r.driver), category,
                r.reason, details, r.requestedAt, mine, r.state, r.decidedAt, r.decisionReason, mayDecide, voyages, passengers, replay);
    }

    private Request load(String id) { return request(id, ""); }
    private Request lockedRequest(String id) { return request(id, " FOR UPDATE"); }
    private Request request(String id, String lock) {
        var rows = jdbc.query("SELECT id,driver_account_id,application_id,requested_by,reason_code,key_id,details_cipher,requested_at,state,decided_by,decided_at,decision_reason FROM driver_withdrawal WHERE gate_hash=? AND id=?" + lock,
                (rs, n) -> new Request(rs.getString(1), rs.getString(2), rs.getString(3), rs.getString(4), rs.getString(5),
                        rs.getString(6), rs.getBytes(7), instant(rs.getObject(8, LocalDateTime.class)), rs.getString(9),
                        rs.getString(10), rs.getObject(11, LocalDateTime.class) == null ? null : instant(rs.getObject(11, LocalDateTime.class)),
                        rs.getString(12)), gate, id);
        return rows.isEmpty() ? null : rows.getFirst();
    }

    private void audit(Instant now, PersistentAdminService.AdminContext context, String event, String id, String reason) {
        jdbc.update("INSERT INTO audit_event (occurred_at,event_type,actor_ref,actor_scope,object_type,object_ref,reason_code,outcome,correlation_ref) VALUES (?,?,?,?,?,?,?,?,?)",
                sql(now), event, context.accountId().toString(),
                context.allows(AdminFunction.HABILITATIONS) ? "HABILITATIONS" : "ADMISSION", "driver_withdrawal", id, reason, "APPLIED",
                context.adminSessionId().toString());
    }

    /**
     * At most one line per person and reason each minute (security review, 13 December 2026): repeated clicks or a
     * loop by a signed-in staff member cannot fill the journal, and the first attempt is always kept.
     */
    private void denied(Instant at, PersistentAdminService.AdminContext context, String id, String reason) {
        Integer recent = jdbc.queryForObject("SELECT COUNT(*) FROM audit_event WHERE event_type='DRIVER_WITHDRAWAL_DECISION_DENIED' "
                + "AND actor_ref=? AND reason_code=? AND occurred_at>?", Integer.class, context.accountId().toString(), reason,
                sql(at.minusSeconds(60).truncatedTo(ChronoUnit.MICROS)));
        if (recent != null && recent > 0) return;
        jdbc.update("INSERT INTO audit_event (occurred_at,event_type,actor_ref,actor_scope,object_type,object_ref,reason_code,outcome,correlation_ref) VALUES (?,?,?,?,?,?,?,?,?)",
                sql(at.truncatedTo(ChronoUnit.MICROS)), "DRIVER_WITHDRAWAL_DECISION_DENIED", context.accountId().toString(),
                context.allows(AdminFunction.HABILITATIONS) ? "HABILITATIONS" : context.allows(AdminFunction.ADMISSION) ? "ADMISSION" : "STAFF",
                "driver_withdrawal", id, reason, "DENIED",
                context.adminSessionId().toString());
    }

    private byte[] aad(String withdrawal, String application) {
        return AdmissionCrypto.aad("waka-driver-withdrawal-v1", gate, withdrawal, application, crypto.keyId());
    }
    private static <T> Out<T> refusedByAdmin(AdminException.Code code) {
        return new Out<>(null, switch (code) {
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
    private static Instant instant(LocalDateTime value) { return value.toInstant(ZoneOffset.UTC); }
    private static AdmissionException invalid() { return new AdmissionException(AdmissionException.Code.INVALID_REQUEST); }
    @Override public String toString() { return "DriverWithdrawals[REDACTED]"; }
}
