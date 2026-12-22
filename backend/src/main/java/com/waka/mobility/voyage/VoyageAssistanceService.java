package com.waka.mobility.voyage;

import com.waka.identity.admin.AdminException;
import com.waka.identity.admin.AdminFunction;
import com.waka.identity.admin.PersistentAdminService;
import com.waka.identity.session.PersistentSessionService;
import java.time.Instant;
import java.time.LocalDateTime;
import java.time.ZoneOffset;
import java.util.List;
import java.util.Map;
import java.util.Objects;
import java.util.UUID;
import org.springframework.jdbc.core.JdbcTemplate;

/**
 * ASSISTANCE for intercity voyages: voyages whose boarding is locked after too many wrong codes, and
 * their unlocking with a reason code, written to the audit journal. The agent never sees passengers'
 * identities or codes, and never unlocks a voyage they drive themselves.
 * Founder, 15 December 2026 (« L'assistance décide »): also the paid seats nobody settled a day after the arrival, when the
 * driver never started his voyage (or started it too late), or when the passenger reported a problem: the agent pays the
 * driver, gives everything back to the passenger, or applies the rule of an absent passenger, once, with a reason written to the journal.
 */
public final class VoyageAssistanceService {
    public record LockedVoyage(UUID voyageId, Instant departureAt, int failures) { }
    /** K86: who drives a blocked voyage; the agent is asked to check with them before unblocking it. */
    public record LockedDriver(UUID voyageId, UUID accountId) { }
    private record Out<T>(T value, AdminException.Code refusal) { }

    private final PersistentAdminService admin;
    private final JdbcTemplate jdbc;
    private final String gate;
    private final PersistentVoyageService voyages;
    private static final Map<String, String> OUTCOMES = Map.of("driver", "TO_DRIVER", "client", "TO_CLIENT", "absent", "ABSENT");

    public VoyageAssistanceService(PersistentSessionService sessions, PersistentAdminService admin, JdbcTemplate jdbc,
            PersistentVoyageService voyages) {
        this.voyages = Objects.requireNonNull(voyages);
        this.admin = Objects.requireNonNull(admin);
        this.jdbc = Objects.requireNonNull(jdbc);
        if (!Objects.requireNonNull(sessions).usesDataSource(jdbc.getDataSource())) throw new IllegalArgumentException("VOYAGE_ASSISTANCE_MISMATCH");
        gate = sessions.identityGateHash();
    }

    public List<LockedVoyage> locked(char[] token, String client, char[] adminToken) {
        return unwrap(admin.withAdmin(token, client, adminToken, AdminFunction.ASSISTANCE, (session, context) -> new Out<>(
                jdbc.query("SELECT id,departure_at,boarding_failures FROM voyage WHERE gate_hash=? AND state='published' AND boarding_failures>=? "
                        + "AND driver_account_id<>? ORDER BY departure_at,id LIMIT 100",
                        (rs, n) -> new LockedVoyage(UUID.fromString(rs.getString(1)),
                                rs.getObject(2, LocalDateTime.class).toInstant(ZoneOffset.UTC), rs.getInt(3)),
                        gate, PersistentVoyageService.MAX_BOARDING_FAILURES, context.accountId().toString()), null),
                code -> new Out<List<LockedVoyage>>(null, code)));
    }

    /** Only while the voyage is blocked, never the agent's own; each reading is in the journal. */
    public LockedDriver lockedDriver(char[] token, String client, char[] adminToken, UUID voyageId) {
        if (voyageId == null) throw new AdminException(AdminException.Code.INVALID_REQUEST);
        return unwrap(admin.withAdmin(token, client, adminToken, AdminFunction.ASSISTANCE, (session, context) -> {
            var drivers = jdbc.queryForList("SELECT driver_account_id FROM voyage WHERE gate_hash=? AND id=? AND state='published' "
                    + "AND boarding_failures>=? AND driver_account_id<>?", String.class, gate, voyageId.toString(),
                    PersistentVoyageService.MAX_BOARDING_FAILURES, context.accountId().toString());
            if (drivers.isEmpty()) return new Out<LockedDriver>(null, AdminException.Code.NOT_FOUND);
            jdbc.update("INSERT INTO audit_event (occurred_at,event_type,actor_ref,actor_scope,object_type,object_ref,reason_code,outcome,correlation_ref) VALUES (?,?,?,?,?,?,?,?,?)",
                    LocalDateTime.ofInstant(session.serverTime(), ZoneOffset.UTC), "LOCKED_VOYAGE_DRIVER_READ", context.accountId().toString(),
                    "ASSISTANCE", "voyage", voyageId.toString(), "HANDLING", "GRANTED", context.adminSessionId().toString());
            return new Out<>(new LockedDriver(voyageId, UUID.fromString(drivers.getFirst())), null);
        }, code -> new Out<LockedDriver>(null, code)));
    }

    /** Resets the wrong-code counter; repeating it on an unlocked voyage changes nothing. */
    public LockedVoyage unlock(char[] token, String client, char[] adminToken, UUID voyageId, String reasonCode) {
        if (voyageId == null || reasonCode == null || !reasonCode.matches("[A-Z][A-Z0-9_]{2,47}")) {
            throw new AdminException(AdminException.Code.INVALID_REQUEST);
        }
        return unwrap(admin.withAdmin(token, client, adminToken, AdminFunction.ASSISTANCE, (session, context) -> {
            var rows = jdbc.query("SELECT driver_account_id,departure_at,boarding_failures FROM voyage WHERE gate_hash=? AND id=? FOR UPDATE",
                    (rs, n) -> new Object[] { rs.getString(1), rs.getObject(2, LocalDateTime.class), rs.getInt(3) }, gate, voyageId.toString());
            if (rows.isEmpty() || rows.getFirst()[0].equals(context.accountId().toString())) return new Out<LockedVoyage>(null, AdminException.Code.NOT_FOUND);
            if ((Integer) rows.getFirst()[2] > 0) {
                jdbc.update("UPDATE voyage SET boarding_failures=0 WHERE gate_hash=? AND id=?", gate, voyageId.toString());
                jdbc.update("INSERT INTO audit_event (occurred_at,event_type,actor_ref,actor_scope,object_type,object_ref,reason_code,outcome,correlation_ref) VALUES (?,?,?,?,?,?,?,?,?)",
                        LocalDateTime.ofInstant(session.serverTime(), ZoneOffset.UTC), "VOYAGE_BOARDING_UNLOCKED", context.accountId().toString(),
                        "ASSISTANCE", "voyage", voyageId.toString(), reasonCode, "APPLIED", context.adminSessionId().toString());
            }
            return new Out<>(new LockedVoyage(voyageId, ((LocalDateTime) rows.getFirst()[1]).toInstant(ZoneOffset.UTC), 0), null);
        }, code -> new Out<LockedVoyage>(null, code)));
    }

    public List<PersistentVoyageService.UnsettledSeat> unsettled(char[] token, String client, char[] adminToken) {
        return unwrap(admin.withAdmin(token, client, adminToken, AdminFunction.ASSISTANCE, (session, context) -> new Out<>(
                voyages.waitingForAssistance(session.serverTime(), context.accountId().toString()), null),
                code -> new Out<List<PersistentVoyageService.UnsettledSeat>>(null, code)));
    }

    /**
     * {@code outcome}: « driver » (90 % to him, the rest to Ouimoon; the passenger is told and may contest for 48 hours),
     * « client » (everything back to his credit) or « absent » (30 % kept, as when the driver declares it: told and contested the
     * same way). A seat settled
     * meanwhile, or the agent's own, is not found: nothing moves twice.
     */
    public PersistentVoyageService.UnsettledSeat settle(char[] token, String client, char[] adminToken, UUID reservationId, String outcome,
            String reasonCode) {
        if (reservationId == null || outcome == null || !OUTCOMES.containsKey(outcome) || reasonCode == null
                || !reasonCode.matches("[A-Z][A-Z0-9_]{2,47}")) throw new AdminException(AdminException.Code.INVALID_REQUEST);
        boolean toDriver = "driver".equals(outcome);
        record Done(PersistentVoyageService.UnsettledSeat seat, String client, int refunded, String driver, int taken) { }
        Done done = unwrap(admin.withAdmin(token, client, adminToken, AdminFunction.ASSISTANCE, (session, context) -> {
            String agent = context.accountId().toString();
            var parties = voyages.lockParties(reservationId, agent);
            if (parties == null) return new Out<Done>(null, AdminException.Code.NOT_FOUND);
            // Never a credit to a closed or suspended account: the money stays held.
            if (!toDriver && !parties.clientActive()) return new Out<Done>(null, AdminException.Code.ACCOUNT_NOT_ACTIVE);
            var seat = voyages.settleForAssistance(reservationId, parties, outcome, session.serverTime());
            if (seat == null) return new Out<Done>(null, AdminException.Code.NOT_FOUND);
            jdbc.update("INSERT INTO audit_event (occurred_at,event_type,actor_ref,actor_scope,object_type,object_ref,reason_code,outcome,correlation_ref) VALUES (?,?,?,?,?,?,?,?,?)",
                    LocalDateTime.ofInstant(session.serverTime(), ZoneOffset.UTC), "VOYAGE_SEAT_SETTLED", agent, "ASSISTANCE", "voyage_reservation",
                    reservationId.toString(), reasonCode, OUTCOMES.get(outcome), context.adminSessionId().toString());
            Integer refunded = jdbc.queryForObject("SELECT refund_xaf FROM voyage_reservation WHERE gate_hash=? AND id=?", Integer.class,
                    gate, reservationId.toString());
            Integer advance = "client".equals(outcome) ? jdbc.queryForObject("SELECT advance_xaf FROM voyage_reservation WHERE gate_hash=? AND id=?",
                    Integer.class, gate, reservationId.toString()) : null;
            return new Out<>(new Done(seat, parties.client(), refunded == null ? 0 : refunded, parties.driver(), advance == null ? 0 : advance), null);
        }, code -> new Out<Done>(null, code)));
        if (toDriver) voyages.tellCounted(UUID.fromString(done.client()));
        else if ("absent".equals(outcome)) voyages.tellAbsent(UUID.fromString(done.client()), done.refunded());
        else voyages.tellRefunded(UUID.fromString(done.client()), done.refunded());
        if (done.taken() > 0) voyages.tellTakenBack(UUID.fromString(done.driver()), done.taken());
        return done.seat();
    }

    private static <T> T unwrap(Out<T> out) {
        if (out.refusal != null) throw new AdminException(out.refusal);
        return out.value;
    }
    @Override public String toString() { return "VoyageAssistanceService[REDACTED]"; }
}
