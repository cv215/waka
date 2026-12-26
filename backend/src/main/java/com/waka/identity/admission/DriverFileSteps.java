package com.waka.identity.admission;

import com.waka.identity.admin.AdminException;
import com.waka.identity.admin.AdminFunction;
import com.waka.identity.admin.AdminTeam;
import com.waka.identity.admin.PersistentAdminService;
import com.waka.identity.session.PersistentSessionService;
import java.time.Instant;
import java.time.LocalDateTime;
import java.time.ZoneOffset;
import java.time.temporal.ChronoUnit;
import java.util.Collection;
import java.util.HashSet;
import java.util.List;
import java.util.Objects;
import java.util.Set;
import java.util.UUID;
import java.util.stream.Stream;
import org.springframework.jdbc.core.JdbcTemplate;

/**
 * K94 (founder, 25 December 2026: « diminue la longueur des document à remplir pour le chauffeur ou donnes moi juste la main
 * mise dessus »): what a driver gives before sending his file. Everything else is asked after the sending, while the team
 * examines or once he is approved. Since 26 December 2026 (K97) it is also what an ordinary examiner needs to approve
 * ({@link AdmissionReviewService}): one list for both. Every examiner reads the setting; the founder
 * alone changes it, each change kept with its author and written to the journal. It applies at once to every file in progress.
 */
public final class DriverFileSteps {
    /** Everything that can be placed, in the order of the path: the car, its photos, the documents in force, the identity video. */
    public static final List<String> KNOWN = Stream.of(VehicleFields.NAMES.stream(), AdmissionReviewService.VIEWS.stream(),
            DocumentCatalog.CURRENT.stream().map(DocumentCatalog.Requirement::code),
            Stream.of(PersistentDriverApplicationService.IDENTITY_VIDEO)).flatMap(s -> s).toList();
    /** Founder's own answer: identity and licence are always asked before, nobody can move them. */
    public static final List<String> LOCKED = List.of("IDENTITY", "DRIVING_LICENCE");
    /** The essentials he chose: eight things, the first photo being the front of the car with its plate. */
    public static final List<String> DEFAULT = List.of("brand", "model", "color", "registration", "offeredPassengerSeats", "PH01",
            "IDENTITY", "DRIVING_LICENCE");

    /**
     * @param before what is asked before the sending, in the order of {@code known}
     * @param locked what cannot be moved
     * @param updatedBy a post (« Fondateur »...), never an address; null with {@code updatedAt} until a change
     */
    public record View(List<String> before, List<String> known, List<String> locked, boolean mayChange, Instant updatedAt, String updatedBy) { }
    /** What the driver's app reads: the same list, nothing about the team. */
    public record Steps(List<String> beforeSending) { }
    private record Out<T>(T value, AdmissionException.Code refusal) { }

    private final PersistentSessionService sessions;
    private final PersistentAdminService admin;
    private final AdminTeam team;
    private final JdbcTemplate jdbc;
    private final AdmissionCrypto crypto;
    private final String gate;

    public DriverFileSteps(PersistentSessionService sessions, PersistentAdminService admin, AdminTeam team, JdbcTemplate jdbc, AdmissionCrypto crypto) {
        this.sessions = Objects.requireNonNull(sessions);
        this.admin = Objects.requireNonNull(admin);
        this.team = Objects.requireNonNull(team);
        this.jdbc = Objects.requireNonNull(jdbc);
        this.crypto = Objects.requireNonNull(crypto);
        this.gate = sessions.identityGateHash();
    }

    /** For any signed-in person: the same list for everyone, nothing about anybody's file. */
    public Steps steps(char[] token, String client) {
        return sessions.withAuthenticatedSession(token, client, session -> new Steps(before(jdbc, gate)));
    }

    public View settings(char[] token, String client, char[] adminToken) {
        return unwrap(admin.withAdmin(token, client, adminToken, AdminFunction.ADMISSION,
                (session, context) -> new Out<>(view(mayChange(context)), null), DriverFileSteps::refused));
    }

    /** The whole list of what comes before the sending. The right is checked before the list itself. */
    public View change(char[] token, String client, char[] adminToken, UUID key, List<String> before) {
        if (key == null || before == null) throw new AdmissionException(AdmissionException.Code.INVALID_REQUEST);
        List<String> asked = List.copyOf(before);
        return unwrap(admin.withAdmin(token, client, adminToken, AdminFunction.ADMISSION, (session, context) -> {
            if (!mayChange(context)) return new Out<View>(null, AdmissionException.Code.NOT_AUTHORIZED);
            if (!KNOWN.containsAll(asked) || new HashSet<>(asked).size() != asked.size() || !asked.containsAll(LOCKED)) {
                return new Out<View>(null, AdmissionException.Code.INVALID_REQUEST);
            }
            List<String> wanted = ordered(asked);
            String actor = context.accountId().toString(), list = String.join(",", wanted);
            String request = crypto.mac("driver-file-steps-request-v1", actor, key.toString());
            String payload = crypto.mac("driver-file-steps-payload-v1", actor, list);
            var previous = jdbc.query("SELECT payload_mac FROM driver_file_step_setting_change WHERE gate_hash=? AND request_mac=? FOR UPDATE",
                    (rs, n) -> rs.getString(1), gate, request);
            if (!previous.isEmpty()) {
                return AdmissionCrypto.equal(previous.getFirst(), payload) ? new Out<>(view(true), null)
                        : new Out<View>(null, AdmissionException.Code.IDEMPOTENCY_KEY_REUSED);
            }
            LocalDateTime now = LocalDateTime.ofInstant(session.serverTime().truncatedTo(ChronoUnit.MICROS), ZoneOffset.UTC);
            String change = UUID.randomUUID().toString();
            jdbc.update("INSERT INTO driver_file_step_setting (gate_hash,before_items,updated_at,updated_by) VALUES (?,?,?,?) "
                    + "ON DUPLICATE KEY UPDATE before_items=VALUES(before_items),updated_at=VALUES(updated_at),updated_by=VALUES(updated_by)", gate, list, now, actor);
            jdbc.update("INSERT INTO driver_file_step_setting_change (gate_hash,id,before_items,changed_at,changed_by,request_mac,payload_mac) VALUES (?,?,?,?,?,?,?)",
                    gate, change, list, now, actor, request, payload);
            // The journal keeps who and when, and points to the change, which carries the list itself.
            jdbc.update("INSERT INTO audit_event (occurred_at,event_type,actor_ref,actor_scope,object_type,object_ref,reason_code,outcome,correlation_ref) "
                    + "VALUES (?,?,?,?,?,?,?,?,?)", now, "DRIVER_FILE_STEPS_CHANGED", actor, "HABILITATIONS",
                    "driver_file_step_setting", change, "BEFORE_" + wanted.size(), "APPLIED", context.adminSessionId().toString());
            return new Out<>(view(true), null);
        }, DriverFileSteps::refused));
    }

    /** What is asked before the sending now; read inside the caller's transaction when it has one. */
    static List<String> before(JdbcTemplate jdbc, String gate) {
        var rows = jdbc.query("SELECT before_items FROM driver_file_step_setting WHERE gate_hash=?", (rs, n) -> list(rs.getString(1)), gate);
        return rows.isEmpty() ? DEFAULT : rows.getFirst();
    }
    /** An item no longer known disappears by itself; whatever the row says, identity and licence stay. */
    private static List<String> list(String stored) { return ordered(List.of(stored.split(","))); }

    /**
     * In the order of the path, with what cannot be moved and what another item needs: a paper of the car is kept under its
     * plate, and the owner's authorisation is only asked once the driver has said whose car it is.
     */
    static List<String> ordered(Collection<String> items) {
        Set<String> all = new HashSet<>(items);
        all.addAll(LOCKED);
        if (DocumentCatalog.CURRENT.stream().anyMatch(r -> r.scope() == DocumentCatalog.Scope.VEHICLE && all.contains(r.code()))) all.add("registration");
        if (DocumentCatalog.CURRENT.stream().anyMatch(r -> r.onlyForAuthorizedUse() && all.contains(r.code()))) all.add("usageRight");
        return KNOWN.stream().filter(all::contains).toList();
    }

    private boolean mayChange(PersistentAdminService.AdminContext context) {
        return ExaminerLevel.of(jdbc, gate, context) == ExaminerLevel.FOUNDER;
    }
    private View view(boolean mayChange) {
        record Row(List<String> before, Instant at, String by) { }
        var rows = jdbc.query("SELECT before_items,updated_at,updated_by FROM driver_file_step_setting WHERE gate_hash=?", (rs, n) -> new Row(list(rs.getString(1)),
                rs.getObject(2, LocalDateTime.class).toInstant(ZoneOffset.UTC), rs.getString(3)), gate);
        if (rows.isEmpty()) return new View(DEFAULT, KNOWN, LOCKED, mayChange, null, null);
        Row row = rows.getFirst();
        return new View(row.before, KNOWN, LOCKED, mayChange, row.at, team.postLabels(List.of(row.by)).getOrDefault(row.by, "Ancien membre"));
    }

    private static Out<View> refused(AdminException.Code code) {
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
    @Override public String toString() { return "DriverFileSteps[REDACTED]"; }
}
