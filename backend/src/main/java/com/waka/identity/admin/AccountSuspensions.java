package com.waka.identity.admin;

import java.nio.charset.StandardCharsets;
import java.text.Normalizer;
import java.time.Duration;
import java.time.Instant;
import java.time.LocalDateTime;
import java.time.ZoneOffset;
import java.time.temporal.ChronoUnit;
import java.util.ArrayList;
import java.util.Arrays;
import java.util.HashSet;
import java.util.List;
import java.util.Objects;
import java.util.Set;
import java.util.UUID;
import org.springframework.jdbc.core.JdbcTemplate;

/**
 * Founder, 19 December 2026 (« Les 4 corrections »): suspending an account, and lifting the suspension (T40 of
 * ouimoon_etats_et_transitions.md). ASSISTANCE decides, with a short reason written by the agent (encrypted, never in a
 * log nor in the audit journal, which keeps opaque codes only). A02 gives the assistance the engagements and the incidents
 * « avec motif », and T40 names « agent compétent et assistance »: ADMISSION only judges driver files, PRIVACY data
 * requests, and HABILITATIONS would leave the founder alone in front of every case.
 * <p>Nobody suspends their own account nor the founder; a member of the team is suspended by the founder only (for anybody
 * else, a team account does not exist: 404, like any identifier out of reach). A suspension the founder decided is lifted
 * by the founder only. The same Idempotency-Key with the same request is the same decision; with another request,
 * IDEMPOTENCY_KEY_REUSED.
 * <p>What a suspension does, in the agent's own transaction: the account turns DISABLED (sign-in refused, with a clear
 * message, and every module already refuses a session of an account that is not ACTIVE), every session, administrative
 * session, trusted administration device and phone registered for notifications ends at once, the driver goes offline and
 * his last position is forgotten, the client's search for a car and open voyage requests are cancelled, and his voyages
 * leave the search. Money is never touched: no ledger line, grant, post nor refund is written. A ride or a voyage already
 * under way is not stopped nor cancelled (T40: « traiter en sécurité les engagements existants », « aucune confiscation
 * automatique », « aucun arrêt automatique dangereux »): the sheet counts them, and the assistance follows them to their
 * end with the tools it already has. Lifting the suspension makes the account ACTIVE again; the sessions ended stay ended.
 */
public final class AccountSuspensions {
    /** The reason: 1 to 300 characters, written by the agent, shown to the team only. */
    public static final int REASON_MAX = 300;
    /** Per agent and per action, over the last 24 hours; the founder has no limit. */
    public static final int DAILY_DECISIONS = 30;
    static final int HISTORY = 10;
    private static final String FOUNDER = "FOUNDER", ASSISTANCE = "ASSISTANCE";

    /** What is still under way on the account: rides, voyages (seats or published trips), payments and withdrawals. */
    public record Engagements(int rides, int voyages, int payments) { }
    /** {@code action}: suspend or lift; {@code by}: a post label (« Fondateur », « Service client »...), never an address. */
    public record Decision(String action, Instant at, String by, String reason) {
        @Override public String toString() { return "Decision[REDACTED]"; }
    }
    /**
     * {@code state}: active, suspended or closing. {@code suspension}: the decision in force while suspended, else null.
     * {@code blockedBy}: why this agent may neither suspend nor lift now (SELF, FOUNDER, FOUNDER_DECISION, CLOSING), null
     * when he may. {@code history}: the latest decisions, newest first.
     */
    public record AccountSheet(UUID accountId, String state, boolean driver, boolean team, Decision suspension,
            Engagements engagements, String blockedBy, List<Decision> history) { }
    private record Target(String id, String status, boolean founder, boolean team, boolean driver) { }
    private record Result<T>(T value, AdminException.Code refusal) { }

    private final PersistentAdminService admin;
    private final AdminTeam team;
    private final JdbcTemplate jdbc;
    private final String gate;

    public AccountSuspensions(PersistentAdminService admin, AdminTeam team) {
        this.admin = Objects.requireNonNull(admin);
        this.team = Objects.requireNonNull(team);
        this.jdbc = admin.jdbc();
        this.gate = admin.gate();
    }

    /** The sheet of one account, read by ASSISTANCE; each reading is in the audit journal. */
    public AccountSheet sheet(char[] token, String client, char[] adminToken, UUID accountId) {
        if (accountId == null) throw invalid();
        return unwrap(admin.withAdmin(token, client, adminToken, AdminFunction.ASSISTANCE, (session, context) -> {
            boolean founder = context.allows(AdminFunction.HABILITATIONS);
            String actor = context.accountId().toString();
            Target target = target(accountId.toString(), false);
            Instant now = session.serverTime().truncatedTo(ChronoUnit.MICROS);
            if (!visible(target, actor, founder)) {
                return denied(now, context, founder, target, "ACCOUNT_SHEET_DENIED", AdminException.Code.NOT_FOUND);
            }
            admin.auditEvent(now, "ACCOUNT_SHEET_READ", actor, scope(founder), "identity_account", target.id, "ASSISTANCE",
                    context.adminSessionId().toString());
            return new Result<>(view(target, actor, founder, now), null);
        }, code -> new Result<AccountSheet>(null, code)));
    }

    /**
     * For the full sheet of a person ({@link PeopleDirectory}), inside the agent's administrative transaction: whether this
     * account exists for him. Never a closed account; an attempt on the team leaves its DENIED line, as here.
     */
    boolean reaches(Instant now, PersistentAdminService.AdminContext context, UUID accountId, String deniedEvent) {
        boolean founder = context.allows(AdminFunction.HABILITATIONS);
        Target target = target(accountId.toString(), false);
        if (target == null || "CLOSING".equals(target.status)) return false;
        if (visible(target, context.accountId().toString(), founder)) return true;
        denied(now, context, founder, target, deniedEvent, AdminException.Code.NOT_FOUND);
        return false;
    }

    /**
     * For {@link IncidentContexts}: « active » or « suspended » when this agent may open the sheet of the account, null for a
     * closed account or a member of the team. Nothing is written: the agent did not ask for this account, a report shows it.
     */
    String openable(PersistentAdminService.AdminContext context, UUID accountId) {
        Target target = target(accountId.toString(), false);
        if (target == null || "CLOSING".equals(target.status)
                || !visible(target, context.accountId().toString(), context.allows(AdminFunction.HABILITATIONS))) return null;
        return "DISABLED".equals(target.status) ? "suspended" : "active";
    }

    /** The same sheet as {@link #sheet}, for {@link PeopleDirectory}, inside its read-only transaction; null once out of reach. */
    AccountSheet shown(UUID accountId, String actor, boolean founder, Instant now) {
        Target target = target(accountId.toString(), false);
        return !visible(target, actor, founder) || "CLOSING".equals(target.status) ? null : view(target, actor, founder, now);
    }

    /** Suspends the account: see the class. */
    public AccountSheet suspend(char[] token, String client, char[] adminToken, UUID accountId, UUID key, String reason) {
        return decide("suspend", token, client, adminToken, accountId, key, reason);
    }

    /** Lifts the suspension: the account is ACTIVE again; its old sessions stay ended. */
    public AccountSheet lift(char[] token, String client, char[] adminToken, UUID accountId, UUID key, String reason) {
        return decide("lift", token, client, adminToken, accountId, key, reason);
    }

    private AccountSheet decide(String action, char[] token, String client, char[] adminToken, UUID accountId, UUID key, String input) {
        if (accountId == null || key == null) throw invalid();
        String reason = reason(input);
        return unwrap(admin.withAdmin(token, client, adminToken, AdminFunction.ASSISTANCE, (session, context) -> {
            boolean founder = context.allows(AdminFunction.HABILITATIONS);
            String actor = context.accountId().toString(), account = accountId.toString();
            Instant now = session.serverTime().truncatedTo(ChronoUnit.MICROS);
            String request = admin.crypto().requestHash("waka-account-suspension-v1", gate, actor, key.toString());
            String payload = admin.crypto().requestHash("waka-account-suspension-payload-v1", gate, actor, action, account, reason);
            var previous = jdbc.query("SELECT account_id,payload_mac FROM account_suspension WHERE gate_hash=? AND request_mac=? FOR UPDATE",
                    (rs, n) -> new String[] { rs.getString(1), rs.getString(2) }, gate, request);
            if (!previous.isEmpty()) {
                if (!AdminCrypto.equal(previous.getFirst()[1], payload)) return new Result<AccountSheet>(null, AdminException.Code.IDEMPOTENCY_KEY_REUSED);
                // The same decision sent again: nothing more happens, the sheet is read as it is now.
                // Read as now: an account that joined the team since is out of reach again (second review, 19 December).
                Target again = target(account, false);
                if (!visible(again, actor, founder)) {
                    return denied(now, context, founder, again, "ACCOUNT_SUSPENSION_DENIED", AdminException.Code.NOT_FOUND);
                }
                return new Result<>(view(again, actor, founder, now), null);
            }
            Target target = target(account, true);
            if (target == null) return new Result<AccountSheet>(null, AdminException.Code.NOT_FOUND);
            String event = "ACCOUNT_SUSPENSION_DENIED";
            if (target.id.equals(actor)) return denied(now, context, founder, target, event, AdminException.Code.SELF_SUSPENSION_FORBIDDEN);
            if (!visible(target, actor, founder)) return denied(now, context, founder, target, event, AdminException.Code.NOT_FOUND);
            AdminException.Code refusal = "suspend".equals(action) ? suspendRefusal(target) : liftRefusal(target, founder);
            if (refusal == AdminException.Code.FOUNDER_PROTECTED || refusal == AdminException.Code.FOUNDER_ONLY) {
                return denied(now, context, founder, target, event, refusal);
            }
            if (refusal != null) return new Result<AccountSheet>(null, refusal);
            if (!founder && jdbc.queryForObject("SELECT COUNT(*) FROM account_suspension WHERE gate_hash=? AND decided_by=? AND action=? AND decided_at>?",
                    Integer.class, gate, actor, action, sql(now.minus(Duration.ofDays(1)))) >= DAILY_DECISIONS) {
                return new Result<AccountSheet>(null, AdminException.Code.TOO_MANY_REQUESTS);
            }
            if ("suspend".equals(action)) applySuspension(account, now); else applyLift(account);
            String id = UUID.randomUUID().toString(), decidedAs = founder ? FOUNDER : ASSISTANCE;
            byte[] plain = reason.getBytes(StandardCharsets.UTF_8), cipher;
            try { cipher = admin.crypto().encrypt(plain, aad(id, account, action, admin.crypto().keyId())); }
            finally { Arrays.fill(plain, (byte) 0); }
            jdbc.update("INSERT INTO account_suspension (gate_hash,id,account_id,action,decided_as,decided_by,decided_at,key_id,reason_cipher,request_mac,payload_mac) "
                    + "VALUES (?,?,?,?,?,?,?,?,?,?,?)", gate, id, account, action, decidedAs, actor, sql(now), admin.crypto().keyId(), cipher,
                    request, payload);
            admin.auditEvent(now, "suspend".equals(action) ? "ACCOUNT_SUSPENDED" : "ACCOUNT_SUSPENSION_LIFTED", actor, scope(founder),
                    "identity_account", account, ("suspend".equals(action) ? "SUSPENDED_BY_" : "LIFTED_BY_") + decidedAs,
                    context.adminSessionId().toString());
            return new Result<>(view(target(account, false), actor, founder, now), null);
        }, code -> new Result<AccountSheet>(null, code)));
    }

    private static AdminException.Code suspendRefusal(Target target) {
        if (target.founder) return AdminException.Code.FOUNDER_PROTECTED;
        if ("DISABLED".equals(target.status)) return AdminException.Code.ALREADY_SUSPENDED;
        // Closed, waiting for its deletion: it opens nothing until the person signs in again (and is then suspendable).
        if (!"ACTIVE".equals(target.status)) return AdminException.Code.ACCOUNT_NOT_ACTIVE;
        return null;
    }

    private AdminException.Code liftRefusal(Target target, boolean founder) {
        if (!"DISABLED".equals(target.status)) return AdminException.Code.NOT_SUSPENDED;
        // A suspension the founder decided, or one put by hand before 19 December 2026, is lifted by the founder only.
        if (!founder && !ASSISTANCE.equals(current(target.id))) return AdminException.Code.FOUNDER_ONLY;
        return null;
    }

    /** Inside the agent's transaction, the account row locked and found ACTIVE. */
    private void applySuspension(String account, Instant now) {
        if (jdbc.update("UPDATE identity_account SET status='DISABLED' WHERE gate_hash=? AND id=? AND status='ACTIVE'", gate, account) != 1) {
            throw new IllegalStateException("ACCOUNT_NOT_ACTIVE");
        }
        // Administration first, with its own reason, then every sign-in session, the trusted devices and the team's phones.
        jdbc.update("UPDATE admin_session SET ended_at=?,end_reason='ACCOUNT_SUSPENDED' WHERE gate_hash=? AND account_id=? AND ended_at IS NULL",
                sql(now), gate, account);
        jdbc.update("UPDATE admin_trusted_device SET ended_at=?,end_reason='ACCOUNT_SUSPENDED' WHERE gate_hash=? AND account_id=? AND ended_at IS NULL",
                sql(now), gate, account);
        admin.sessions().endAllSessionsOfSuspended(UUID.fromString(account), now);
        // The app's notifications: the phone is told nothing more until the account is active and signed in again.
        jdbc.update("DELETE FROM push_device WHERE gate_hash=? AND account_id=?", gate, account);
        // Nobody sees the driver any more, and his last position is forgotten (his alert areas are kept for a lift).
        jdbc.update("UPDATE driver_presence SET online=0,position_cipher=NULL,position_at=NULL,updated_at=? WHERE gate_hash=? AND account_id=?",
                sql(now), gate, account);
        // A proposal he has not answered ends now, unanswered: the client's search goes on to another driver at once.
        jdbc.update("UPDATE ride_proposal SET expires_at=? WHERE gate_hash=? AND driver_account_id=? AND state='sent' AND expires_at>?",
                sql(now), gate, account, sql(now));
        // What the client was still looking for, never a ride already accepted: no driver can accept it any more.
        jdbc.update("UPDATE ride_search SET state='cancelled' WHERE gate_hash=? AND client_account_id=? AND state='searching'", gate, account);
        jdbc.update("UPDATE voyage_request SET state='cancelled',updated_at=? WHERE gate_hash=? AND client_account_id=? AND state='open'",
                sql(now), gate, account);
    }

    private void applyLift(String account) {
        if (jdbc.update("UPDATE identity_account SET status='ACTIVE' WHERE gate_hash=? AND id=? AND status='DISABLED'", gate, account) != 1) {
            throw new IllegalStateException("ACCOUNT_NOT_SUSPENDED");
        }
    }

    /** Null for an unknown or erased account. Founder: holds HABILITATIONS; team: any access or post, even forged. */
    private Target target(String account, boolean lock) {
        var status = jdbc.query("SELECT status FROM identity_account WHERE gate_hash=? AND id=?" + (lock ? " FOR UPDATE" : ""),
                (rs, n) -> rs.getString(1), gate, account);
        if (status.isEmpty() || "DELETED".equals(status.getFirst())) return null;
        // Any row counts, sealed or not: a forged access only makes the account harder to suspend, never easier.
        boolean founder = count("SELECT COUNT(*) FROM admin_grant WHERE gate_hash=? AND account_id=? AND admin_function='HABILITATIONS' AND revoked_at IS NULL", account) > 0;
        boolean staff = founder || count("SELECT COUNT(*) FROM admin_grant WHERE gate_hash=? AND account_id=? AND revoked_at IS NULL", account) > 0
                || count("SELECT COUNT(*) FROM admin_staff_post WHERE gate_hash=? AND account_id=?", account) > 0;
        boolean driver = count("SELECT COUNT(*) FROM driver_application WHERE gate_hash=? AND account_id=? AND state='approved' "
                + "AND (open_marker=1 OR serving_marker=1)", account) > 0;
        return new Target(account, status.getFirst(), founder, staff, driver);
    }

    /**
     * Second review, 19 December 2026: a refusal that touches the rights (oneself, the founder, the team) is kept in the
     * audit journal, outcome DENIED, at most once a minute for the same person, account and reason, so that a probe leaves
     * a trace without filling the journal. An unknown identifier writes nothing.
     */
    private Result<AccountSheet> denied(Instant now, PersistentAdminService.AdminContext context, boolean founder, Target target,
            String event, AdminException.Code code) {
        if (target != null) {
            String actor = context.accountId().toString();
            String reason = code == AdminException.Code.NOT_FOUND ? "TEAM_MEMBER" : code.name();
            Integer recent = jdbc.queryForObject("SELECT COUNT(*) FROM audit_event WHERE event_type=? AND actor_ref=? AND object_ref=? "
                    + "AND reason_code=? AND occurred_at>?", Integer.class, event, actor, target.id, reason, sql(now.minusSeconds(60)));
            if (recent == null || recent == 0) {
                jdbc.update("INSERT INTO audit_event (occurred_at,event_type,actor_ref,actor_scope,object_type,object_ref,reason_code,outcome,correlation_ref) "
                        + "VALUES (?,?,?,?,?,?,?,?,?)", sql(now), event, actor, scope(founder), "identity_account", target.id, reason, "DENIED",
                        context.adminSessionId().toString());
            }
        }
        return new Result<AccountSheet>(null, code);
    }

    /** A team account is out of reach of anybody but the founder; one's own account is always one's own. */
    private static boolean visible(Target target, String actor, boolean founder) {
        return target != null && (!target.team || founder || target.id.equals(actor));
    }

    private AccountSheet view(Target target, String actor, boolean founder, Instant now) {
        var rows = jdbc.query("SELECT id,action,decided_as,decided_by,decided_at,key_id,reason_cipher FROM account_suspension "
                + "WHERE gate_hash=? AND account_id=? ORDER BY seq DESC LIMIT " + HISTORY, (rs, n) -> new Object[] {
                        rs.getString(1), rs.getString(2), rs.getString(3), rs.getString(4),
                        rs.getObject(5, LocalDateTime.class).toInstant(ZoneOffset.UTC), rs.getString(6), rs.getBytes(7) }, gate, target.id);
        Set<String> deciders = new HashSet<>();
        for (Object[] row : rows) deciders.add((String) row[3]);
        var labels = team.postLabels(deciders);
        List<Decision> history = new ArrayList<>();
        for (Object[] row : rows) {
            history.add(new Decision((String) row[1], (Instant) row[4], labels.getOrDefault((String) row[3], "Ancien membre"),
                    readReason((String) row[0], target.id, (String) row[1], (String) row[5], (byte[]) row[6])));
        }
        String state = switch (target.status) { case "DISABLED" -> "suspended"; case "CLOSING" -> "closing"; default -> "active"; };
        Decision suspension = null;
        if ("suspended".equals(state) && !rows.isEmpty() && "suspend".equals(rows.getFirst()[1])) suspension = history.getFirst();
        String blockedBy = target.id.equals(actor) ? "SELF" : target.founder ? "FOUNDER" : "closing".equals(state) ? "CLOSING"
                : "suspended".equals(state) && !founder && !ASSISTANCE.equals(current(target.id)) ? "FOUNDER_DECISION" : null;
        return new AccountSheet(UUID.fromString(target.id), state, target.driver, target.team, suspension, engagements(target.id, now),
                blockedBy, List.copyOf(history));
    }

    /** As whom the suspension in force was decided (FOUNDER or ASSISTANCE); null when no decision is written. */
    private String current(String account) {
        var rows = jdbc.query("SELECT action,decided_as FROM account_suspension WHERE gate_hash=? AND account_id=? ORDER BY seq DESC LIMIT 1",
                (rs, n) -> new String[] { rs.getString(1), rs.getString(2) }, gate, account);
        return rows.isEmpty() || !"suspend".equals(rows.getFirst()[0]) ? null : rows.getFirst()[1];
    }

    private Engagements engagements(String account, Instant now) {
        int rides = count("SELECT COUNT(*) FROM ride_reservation WHERE gate_hash=? AND (client_account_id=? OR driver_account_id=?) "
                + "AND (state IN ('awaiting_payment','confirmed','driver_arrived','boarded') OR arrival_held=1)", account, account)
                + count(com.waka.mobility.incident.LostItemReturns.MONEY_KEPT, account, account);
        int voyages = count("SELECT COUNT(*) FROM voyage_reservation r JOIN voyage v ON v.gate_hash=r.gate_hash AND v.id=r.voyage_id "
                + "WHERE r.gate_hash=? AND (r.client_account_id=? OR v.driver_account_id=?) AND (r.state IN ('awaiting_payment','confirmed') "
                + "OR r.state='boarded' AND r.ended_at IS NULL)", account, account)
                + jdbc.queryForObject("SELECT COUNT(*) FROM voyage WHERE gate_hash=? AND driver_account_id=? AND state='published' AND departure_at>?",
                        Integer.class, gate, account, sql(now));
        int payments = count("SELECT COUNT(*) FROM payment WHERE gate_hash=? AND account_id=? AND state IN ('pending','review')", account)
                + count("SELECT COUNT(*) FROM withdrawal WHERE gate_hash=? AND account_id=? AND state IN ('pending','sent')", account);
        return new Engagements(rides, voyages, payments);
    }

    /** Null when the reason was written under another key (it stays in the database, unread). */
    private String readReason(String id, String account, String action, String keyId, byte[] cipher) {
        if (!admin.crypto().keyId().equals(keyId)) return null;
        byte[] plain;
        // Altered in the database: the reason is unreadable (null), the sheet and the decisions still work (second review).
        try { plain = admin.crypto().decrypt(cipher, aad(id, account, action, keyId)); }
        catch (RuntimeException unreadable) { return null; }
        try { return new String(plain, StandardCharsets.UTF_8); }
        finally { Arrays.fill(plain, (byte) 0); }
    }

    private byte[] aad(String id, String account, String action, String keyId) {
        return AdminCrypto.aad("waka-account-suspension-v1", gate, id, account, action, keyId);
    }

    /** 1 to 300 characters after trimming, line breaks allowed, no control or invisible character. */
    static String reason(String input) {
        if (input == null) throw invalid();
        String text = Normalizer.normalize(input, Normalizer.Form.NFC).strip();
        int count = text.codePointCount(0, text.length());
        if (count < 1 || count > REASON_MAX) throw invalid();
        for (int i = 0; i < text.length();) {
            int point = text.codePointAt(i);
            int type = Character.getType(point);
            if ((type == Character.CONTROL && point != '\n') || type == Character.FORMAT || type == Character.SURROGATE
                    || type == Character.LINE_SEPARATOR || type == Character.PARAGRAPH_SEPARATOR) throw invalid();
            i += Character.charCount(point);
        }
        return text;
    }

    private int count(String sql, String account) { return jdbc.queryForObject(sql, Integer.class, gate, account); }
    private int count(String sql, String first, String second) { return jdbc.queryForObject(sql, Integer.class, gate, first, second); }
    private static String scope(boolean founder) { return founder ? AdminFunction.HABILITATIONS.name() : AdminFunction.ASSISTANCE.name(); }
    private static AdminException invalid() { return new AdminException(AdminException.Code.INVALID_REQUEST); }
    private static <T> T unwrap(Result<T> result) {
        if (result.refusal() != null) throw new AdminException(result.refusal());
        return result.value();
    }
    private static LocalDateTime sql(Instant value) { return LocalDateTime.ofInstant(value, ZoneOffset.UTC); }
    @Override public String toString() { return "AccountSuspensions[REDACTED]"; }
}
