package com.waka.drivers;

import com.waka.identity.admin.AdminException;
import com.waka.identity.admin.AdminFunction;
import com.waka.identity.admin.FounderShield;
import com.waka.identity.admin.PersistentAdminService;
import com.waka.identity.admission.PersistentDriverApplicationService;
import com.waka.identity.admission.VehicleFields;
import com.waka.identity.profile.PersistentProfileService;
import com.waka.identity.session.PersistentSessionService;
import java.time.Duration;
import java.time.Instant;
import java.time.LocalDateTime;
import java.time.ZoneOffset;
import java.time.temporal.ChronoUnit;
import java.util.ArrayList;
import java.util.List;
import java.util.Locale;
import java.util.Objects;
import java.util.Set;
import java.util.UUID;
import org.springframework.jdbc.core.JdbcTemplate;

/**
 * Founder, 11 December 2026: « ajoute un onglet qui fasse classer le véhicule par le chauffeur lui-même, un système à 3
 * niveaux simple et efficace, et nous le validons ou pas dans l'administration selon sa véracité ». The condition of the
 * car (bodywork, cleanliness, tyres, interior): 1 Correct, 2 Bon, 3 Excellent.
 * <ul>
 *   <li>An approved driver declares a level; it waits for an examiner. A new declaration replaces the one waiting; the
 *   same level again, or the level already validated with nothing waiting, changes nothing. Five declarations in 24 hours
 *   at most.</li>
 *   <li>Examiners (ADMISSION, the people who examine the drivers' files) see the declarations waiting, never their own,
 *   with the car and the photos of the approved file (read through the existing audited photo route), and validate or
 *   refuse with a reason from a fixed list. Each decision is written to the audit journal.</li>
 *   <li>Only the validated level of the driver's current car is shown, to the client of a ride. It changes nothing in
 *   prices, commissions, assignment or access: no other service reads it.</li>
 * </ul>
 * Every operation runs inside the authenticated session's transaction, refusals as values; the time is the server's.
 */
public final class VehicleConditionService {
    public static final int MIN_LEVEL = 1, MAX_LEVEL = 3;
    /** Declarations per driver over a rolling day (a replaced one counts; a declaration that changes nothing does not). */
    public static final int DECLARATIONS_PER_DAY = 5;
    static final Duration WINDOW = Duration.ofHours(24);
    /** The reasons of a refusal; the app writes the sentence the driver reads. */
    public static final Set<String> REASONS = Set.of("LEVEL_TOO_HIGH", "PHOTOS_UNCLEAR", "VEHICLE_MISMATCH");
    static final int LISTED = 50;

    /**
     * What the driver reads of his own car. {@code validatedLevel}: the level the clients see (null: none, or another car);
     * {@code pendingLevel}: the one waiting for an examiner; {@code refusedLevel} and {@code refusalReasonCode}: the latest
     * decision when it was a refusal and nothing waits.
     */
    public record Status(Integer validatedLevel, Instant validatedAt, Integer pendingLevel, Instant pendingSince, Integer refusedLevel,
            String refusalReasonCode, Instant refusedAt, int declarationsLeft) { }
    public record Photo(String view, UUID fileId) { }
    /** One declaration waiting, with what the examiner needs to judge it, and nothing more (no plate, no account). */
    public record QueueItem(UUID declarationId, int level, Instant declaredAt, String firstName, String brand, String model, String color,
            Integer year, Integer validatedLevel, UUID applicationId, List<Photo> photos) {
        @Override public String toString() { return "QueueItem[REDACTED]"; }
    }
    public record Decision(UUID declarationId, String state, int level, String reasonCode, Instant decidedAt, boolean idempotentReplay) { }
    private record Out<T>(T value, VehicleConditionException.Code refusal, long retryAfterSeconds) {
        Out(T value) { this(value, null, 0); }
        Out(VehicleConditionException.Code refusal) { this(null, refusal, 0); }
    }
    /** The approved driver's current car: the file it comes from and its opaque key. */
    private record Car(UUID applicationId, VehicleFields fields, String key) {
        @Override public String toString() { return "Car[REDACTED]"; }
    }
    private record Row(String id, int level, Instant at) { }

    private final PersistentSessionService sessions;
    private final JdbcTemplate jdbc;
    private final PersistentDriverApplicationService applications;
    private final PersistentAdminService admin;
    private final PersistentProfileService profiles;
    private final String gate;

    /** {@code profiles} may be null: the examiner then sees no first name rather than a guess. */
    public VehicleConditionService(PersistentSessionService sessions, JdbcTemplate jdbc, PersistentDriverApplicationService applications,
            PersistentAdminService admin, PersistentProfileService profiles) {
        this.sessions = Objects.requireNonNull(sessions);
        this.jdbc = Objects.requireNonNull(jdbc);
        this.applications = Objects.requireNonNull(applications);
        this.admin = Objects.requireNonNull(admin);
        this.profiles = profiles;
        if (!sessions.usesDataSource(jdbc.getDataSource())) throw new IllegalArgumentException("VEHICLE_CONDITION_DEPENDENCIES_MISMATCH");
        this.gate = sessions.identityGateHash();
    }

    /** The driver's own state. */
    public Status status(char[] token, String client) {
        return unwrap(sessions.withAuthenticatedSession(token, client, session -> {
            Instant now = micros(session.serverTime());
            Car car = car(session.accountId(), now);
            if (car == null) return new Out<Status>(VehicleConditionException.Code.DRIVER_NOT_ALLOWED);
            return new Out<>(status(session.accountId(), car, now));
        }));
    }

    /** The driver declares {@code level} (1 to 3) for his current car; the answer is his state afterwards. */
    public Status declare(char[] token, String client, int level) {
        if (level < MIN_LEVEL || level > MAX_LEVEL) throw invalid();
        return unwrap(sessions.withAuthenticatedSession(token, client, session -> {
            Instant now = micros(session.serverTime());
            UUID account = session.accountId();
            String actor = account.toString();
            // The account row first: two declarations of one driver are counted one after the other, and an examiner's
            // decision takes the same locks in the same order (account, file, declaration).
            jdbc.query("SELECT id FROM identity_account WHERE gate_hash=? AND id=? FOR UPDATE", (rs, n) -> rs.getString(1), gate, actor);
            Car car = car(account, now);
            if (car == null) return new Out<Status>(VehicleConditionException.Code.DRIVER_NOT_ALLOWED);
            Row pending = pendingLocked(actor);
            Integer validated = validatedLevel(jdbc, gate, account, car.key());
            // The same level again (a lost answer sent again), or the level already validated with nothing waiting: nothing
            // changes, nothing is counted.
            if (pending != null && pending.level() == level) return new Out<>(status(account, car, now));
            if (pending == null && validated != null && validated == level) return new Out<>(status(account, car, now));
            if (pending != null && validated != null && validated == level) {
                // Back to the level already validated: the declaration waiting is withdrawn.
                replace(pending, now);
                return new Out<>(status(account, car, now));
            }
            long wait = waitBeforeNext(actor, now);
            if (wait > 0) return new Out<Status>(null, VehicleConditionException.Code.TOO_MANY_DECLARATIONS, wait);
            if (pending != null) replace(pending, now);
            jdbc.update("INSERT INTO vehicle_condition (gate_hash,id,account_id,level,state,pending_marker,declared_at) VALUES (?,?,?,?,'pending',1,?)",
                    gate, UUID.randomUUID().toString(), actor, level, sql(now));
            return new Out<>(status(account, car, now));
        }));
    }

    /** ADMISSION: the declarations waiting, oldest first, never the examiner's own, only of open accounts of approved drivers. */
    public List<QueueItem> queue(char[] token, String client, char[] adminToken) {
        return unwrap(admin.withAdmin(token, client, adminToken, AdminFunction.ADMISSION, (session, context) -> {
            Instant now = micros(session.serverTime());
            boolean founder = context.allows(AdminFunction.HABILITATIONS);
            record Waiting(UUID id, UUID account, int level, Instant at) { }
            var waiting = jdbc.query("SELECT c.id,c.account_id,c.level,c.declared_at FROM vehicle_condition c WHERE c.gate_hash=? AND c.state='pending'"
                    + (founder ? "" : " AND c.account_id<>?" + FounderShield.outside("c.gate_hash", "c.account_id"))
                    + " AND EXISTS (SELECT 1 FROM identity_account acc WHERE acc.gate_hash=c.gate_hash AND acc.id=c.account_id "
                    + "AND acc.status='ACTIVE') "
                    // Only drivers still approved, in SQL: declarations of drivers no longer approved must not fill the page.
                    + "AND EXISTS (SELECT 1 FROM driver_application a WHERE a.gate_hash=c.gate_hash AND a.account_id=c.account_id "
                    + "AND a.state='approved' AND (a.serving_marker=1 OR a.open_marker=1)) ORDER BY c.declared_at,c.id LIMIT " + LISTED,
                    (rs, n) -> new Waiting(UUID.fromString(rs.getString(1)), UUID.fromString(rs.getString(2)), rs.getInt(3),
                            instant(rs.getObject(4, LocalDateTime.class))), founder ? new Object[] { gate } : new Object[] { gate, context.accountId().toString() });
            List<QueueItem> items = new ArrayList<>();
            for (Waiting w : waiting) {
                // A read without locks: refreshing the queue never blocks the drivers it lists (the decision locks and checks again).
                Car car = carForReading(w.account(), now);
                if (car == null) continue;
                List<Photo> photos = jdbc.query("SELECT photo_view,id FROM vehicle_photo WHERE gate_hash=? AND application_id=? AND account_id=? "
                        + "AND current_marker=1 ORDER BY photo_view", (rs, n) -> new Photo(rs.getString(1), UUID.fromString(rs.getString(2))),
                        gate, car.applicationId().toString(), w.account().toString());
                VehicleFields f = car.fields();
                items.add(new QueueItem(w.id(), w.level(), w.at(), firstName(w.account()), f.brand(), f.model(), f.color(), f.year(),
                        validatedLevel(jdbc, gate, w.account(), car.key()), car.applicationId(), List.copyOf(photos)));
            }
            return new Out<>(List.copyOf(items));
        }, code -> new Out<List<QueueItem>>(adminRefusal(code))));
    }

    /**
     * ADMISSION: {@code action} validate (no reason) or refuse (one of {@link #REASONS}). {@code key} identifies the
     * request: the same agent sending the same decision again gets the same answer; the key used for anything else is
     * refused. Two examiners never decide the same declaration twice (row locked, then checked still waiting).
     */
    public Decision decide(char[] token, String client, char[] adminToken, UUID declarationId, UUID key, String action, String reasonCode) {
        if (declarationId == null || key == null || !("validate".equals(action) || "refuse".equals(action))) throw invalid();
        if ("validate".equals(action) ? reasonCode != null : reasonCode == null || !REASONS.contains(reasonCode)) throw invalid();
        String target = "validate".equals(action) ? "validated" : "refused";
        return unwrap(admin.withAdmin(token, client, adminToken, AdminFunction.ADMISSION, (session, context) -> {
            Instant now = micros(session.serverTime());
            String agent = context.accountId().toString(), id = declarationId.toString();
            Out<Decision> replay = replay(key, id, agent, target, reasonCode);
            if (replay != null) return replay;
            var owner = jdbc.queryForList("SELECT account_id FROM vehicle_condition WHERE gate_hash=? AND id=?", String.class, gate, id);
            // The founder alone decides his own, as his own file (16 and 30 December 2026).
            if (owner.isEmpty() || (owner.getFirst().equals(agent) && !context.allows(AdminFunction.HABILITATIONS))
                    || FounderShield.covers(jdbc, gate, owner.getFirst(), context)) return new Out<Decision>(VehicleConditionException.Code.NOT_FOUND);
            UUID account = UUID.fromString(owner.getFirst());
            // The same order as the driver's declaration: his account, his file, then the declaration.
            if (jdbc.query("SELECT id FROM identity_account WHERE gate_hash=? AND id=? AND status='ACTIVE' FOR UPDATE",
                    (rs, n) -> rs.getString(1), gate, account.toString()).isEmpty()) {
                return new Out<Decision>(VehicleConditionException.Code.NOT_FOUND);
            }
            Car car = car(account, now);
            var rows = jdbc.query("SELECT level,state FROM vehicle_condition WHERE gate_hash=? AND id=? FOR UPDATE",
                    (rs, n) -> new Object[] { rs.getInt(1), rs.getString(2) }, gate, id);
            if (rows.isEmpty()) return new Out<Decision>(VehicleConditionException.Code.NOT_FOUND);
            if (!"pending".equals(rows.getFirst()[1])) {
                // A second sending that waited for the first one's lock: the same answer.
                replay = replay(key, id, agent, target, reasonCode);
                return replay != null ? replay : new Out<Decision>(VehicleConditionException.Code.ALREADY_DECIDED);
            }
            if (car == null) return new Out<Decision>(VehicleConditionException.Code.NOT_FOUND);
            int changed = jdbc.update("UPDATE vehicle_condition SET state=?,pending_marker=NULL,decided_at=?,decided_by=?,reason_code=?,decision_key=?,vehicle_key=? "
                    + "WHERE gate_hash=? AND id=? AND state='pending'", target, sql(now), agent, reasonCode, key.toString(),
                    "validated".equals(target) ? car.key() : null, gate, id);
            if (changed != 1) return new Out<Decision>(VehicleConditionException.Code.ALREADY_DECIDED);
            jdbc.update("INSERT INTO audit_event (occurred_at,event_type,actor_ref,actor_scope,object_type,object_ref,reason_code,outcome,correlation_ref) VALUES (?,?,?,?,?,?,?,?,?)",
                    sql(now), "VEHICLE_CONDITION_DECISION", agent, "ADMISSION", "vehicle_condition", id,
                    reasonCode == null ? "VALIDATED" : reasonCode, target.toUpperCase(Locale.ROOT), context.adminSessionId().toString());
            return new Out<>(new Decision(declarationId, target, (Integer) rows.getFirst()[0], reasonCode, now, false));
        }, code -> new Out<Decision>(adminRefusal(code))));
    }

    /**
     * The validated level of {@code driver}'s car with this key, or null: what the client of a ride sees. Called inside
     * the caller's transaction (the ride service), with the key of the driver's current car; never a waiting level.
     */
    public static Integer validatedLevel(JdbcTemplate jdbc, String gate, UUID driver, String vehicleKey) {
        if (driver == null || vehicleKey == null) return null;
        var rows = jdbc.query("SELECT level FROM vehicle_condition WHERE gate_hash=? AND account_id=? AND state='validated' AND vehicle_key=? "
                + "ORDER BY decided_at DESC,id DESC LIMIT 1", (rs, n) -> rs.getInt(1), gate, driver.toString(), vehicleKey);
        return rows.isEmpty() ? null : rows.getFirst();
    }

    // ---- Internals ----

    /** Null, or the answer of a decision already made with this key (or the refusal of a key used for something else). */
    private Out<Decision> replay(UUID key, String id, String agent, String target, String reasonCode) {
        var used = jdbc.query("SELECT id,decided_by,state,reason_code,level,decided_at FROM vehicle_condition WHERE gate_hash=? AND decision_key=?",
                (rs, n) -> new Object[] { rs.getString(1), rs.getString(2), rs.getString(3), rs.getString(4), rs.getInt(5),
                        instant(rs.getObject(6, LocalDateTime.class)) }, gate, key.toString());
        if (used.isEmpty()) return null;
        Object[] row = used.getFirst();
        if (!id.equals(row[0]) || !agent.equals(row[1]) || !target.equals(row[2]) || !Objects.equals(reasonCode, row[3])) {
            return new Out<Decision>(VehicleConditionException.Code.IDEMPOTENCY_KEY_REUSED);
        }
        return new Out<>(new Decision(UUID.fromString(id), target, (Integer) row[4], reasonCode, (Instant) row[5], true));
    }

    /** The approved driver's current car, inside the caller's transaction; null without an approved profile or a declared car. */
    private Car car(UUID account, Instant now) {
        var basis = applications.accessBasisLocked(account, now);
        if (basis == null || !"approved".equals(basis.state())) return null;
        VehicleFields fields = applications.vehicleLocked(account, now);
        String key = applications.vehicleKeyOf(account, fields);
        return key == null ? null : new Car(basis.applicationId(), fields, key);
    }

    /** The same car as {@link #car}, read without locking the driver's file: for the queue only. */
    private Car carForReading(UUID account, Instant now) {
        var approved = applications.approvedCarForReading(account, now);
        if (approved == null) return null;
        String key = applications.vehicleKeyOf(account, approved.fields());
        return key == null ? null : new Car(approved.applicationId(), approved.fields(), key);
    }

    private Row pendingLocked(String actor) {
        var rows = jdbc.query("SELECT id,level,declared_at FROM vehicle_condition WHERE gate_hash=? AND account_id=? AND state='pending' FOR UPDATE",
                (rs, n) -> new Row(rs.getString(1), rs.getInt(2), instant(rs.getObject(3, LocalDateTime.class))), gate, actor);
        return rows.isEmpty() ? null : rows.getFirst();
    }

    private void replace(Row pending, Instant now) {
        jdbc.update("UPDATE vehicle_condition SET state='replaced',pending_marker=NULL,replaced_at=? WHERE gate_hash=? AND id=? AND state='pending'",
                sql(now), gate, pending.id());
    }

    /** 0 within the limit; otherwise the seconds until the oldest declaration of the day leaves the 24 hours. */
    private long waitBeforeNext(String actor, Instant now) {
        LocalDateTime since = sql(now.minus(WINDOW));
        Integer count = jdbc.queryForObject("SELECT COUNT(*) FROM vehicle_condition WHERE gate_hash=? AND account_id=? AND declared_at>?",
                Integer.class, gate, actor, since);
        if (count == null || count < DECLARATIONS_PER_DAY) return 0;
        LocalDateTime oldest = jdbc.queryForObject("SELECT MIN(declared_at) FROM vehicle_condition WHERE gate_hash=? AND account_id=? AND declared_at>?",
                LocalDateTime.class, gate, actor, since);
        if (oldest == null) return WINDOW.toSeconds();
        long millis = Duration.between(now, instant(oldest).plus(WINDOW)).toMillis();
        return Math.max(1, (millis + 999) / 1000);
    }

    private int declarationsLeft(String actor, Instant now) {
        Integer count = jdbc.queryForObject("SELECT COUNT(*) FROM vehicle_condition WHERE gate_hash=? AND account_id=? AND declared_at>?",
                Integer.class, gate, actor, sql(now.minus(WINDOW)));
        return Math.max(0, DECLARATIONS_PER_DAY - (count == null ? 0 : count));
    }

    private Status status(UUID account, Car car, Instant now) {
        String actor = account.toString();
        var validated = jdbc.query("SELECT level,decided_at FROM vehicle_condition WHERE gate_hash=? AND account_id=? AND state='validated' AND vehicle_key=? "
                + "ORDER BY decided_at DESC,id DESC LIMIT 1", (rs, n) -> new Row(null, rs.getInt(1), instant(rs.getObject(2, LocalDateTime.class))),
                gate, actor, car.key());
        var pending = jdbc.query("SELECT level,declared_at FROM vehicle_condition WHERE gate_hash=? AND account_id=? AND state='pending'",
                (rs, n) -> new Row(null, rs.getInt(1), instant(rs.getObject(2, LocalDateTime.class))), gate, actor);
        record Refusal(int level, String reason, Instant at) { }
        var refused = jdbc.query("SELECT level,reason_code,decided_at FROM vehicle_condition WHERE gate_hash=? AND account_id=? AND state='refused' "
                + "ORDER BY decided_at DESC,id DESC LIMIT 1", (rs, n) -> new Refusal(rs.getInt(1), rs.getString(2),
                        instant(rs.getObject(3, LocalDateTime.class))), gate, actor);
        Row v = validated.isEmpty() ? null : validated.getFirst(), p = pending.isEmpty() ? null : pending.getFirst();
        // A refusal is told while it is the latest decision and nothing new waits.
        Refusal r = refused.isEmpty() || p != null || (v != null && !refused.getFirst().at().isAfter(v.at())) ? null : refused.getFirst();
        return new Status(v == null ? null : v.level(), v == null ? null : v.at(), p == null ? null : p.level(), p == null ? null : p.at(),
                r == null ? null : r.level(), r == null ? null : r.reason(), r == null ? null : r.at(), declarationsLeft(actor, now));
    }

    /** The first word of the driver's name, or null (no name, or no profile service assembled). */
    private String firstName(UUID account) {
        String name = profiles == null ? null : profiles.displayNameLocked(account);
        return name == null || name.isBlank() ? null : name.trim().split("\\s+")[0];
    }

    private static VehicleConditionException.Code adminRefusal(AdminException.Code code) {
        return switch (code) {
            case NOT_AUTHORIZED -> VehicleConditionException.Code.NOT_AUTHORIZED;
            case INVALID_ADMIN_SESSION -> VehicleConditionException.Code.INVALID_ADMIN_SESSION;
            default -> VehicleConditionException.Code.SERVICE_UNAVAILABLE;
        };
    }
    private static VehicleConditionException invalid() { return new VehicleConditionException(VehicleConditionException.Code.INVALID_REQUEST); }
    private static Instant micros(Instant instant) { return instant.truncatedTo(ChronoUnit.MICROS); }
    private static Instant instant(LocalDateTime value) { return value.toInstant(ZoneOffset.UTC); }
    private static LocalDateTime sql(Instant value) { return LocalDateTime.ofInstant(value, ZoneOffset.UTC); }
    private static <T> T unwrap(Out<T> outcome) {
        if (outcome.refusal() != null) throw new VehicleConditionException(outcome.refusal(), outcome.retryAfterSeconds());
        return outcome.value();
    }
    @Override public String toString() { return "VehicleConditionService[REDACTED]"; }
}
