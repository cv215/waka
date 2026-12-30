package com.waka.identity.admin;

import com.waka.identity.profile.PersistentProfileService;
import com.waka.mobility.incident.EmergencyAlerts;
import java.math.BigDecimal;
import java.time.Instant;
import java.time.LocalDateTime;
import java.time.ZoneOffset;
import java.util.ArrayList;
import java.util.List;
import java.util.Map;
import java.util.Objects;
import java.util.Set;
import java.util.UUID;
import java.util.stream.Stream;
import org.springframework.jdbc.core.JdbcTemplate;

/**
 * K82 (audit of 21 December 2026): a serious report did not say whose account to suspend. For one report, the assistance
 * sees the trip, the account of its client and of its driver, and for an « Urgence » the time and the position of the phone.
 * <ul>
 *   <li>ASSISTANCE only, never a report where the agent is the client or the driver, nor one closed by a final decision
 *   (the rules of the queue and of the ride messages): the same 404.</li>
 *   <li>Names and identifiers only: the sheet opens by its own route ({@link PeopleDirectory}, 60 a day) and the suspension
 *   is decided there ({@link AccountSuspensions}), with their rights, limits, reasons and journal. A closed account, or one of
 *   the team for an agent of the assistance, is not named here either.</li>
 *   <li>Each reading is written to the audit journal, a refused one too; one that shows a position has its own reason.</li>
 * </ul>
 */
public final class IncidentContexts {
    public static final String READ = "INCIDENT_CONTEXT_READ";
    private static final int OTHERS = 30;
    /** The window of {@link #arrivalAnswers}. */
    public static final int ANSWER_DAYS = 30;
    private static final Set<String> UNDER_WAY = Set.of("confirmed", "driver_arrived", "boarded");

    /** {@code state}: active, suspended, or restricted, and then neither {@code accountId} nor {@code name}. */
    public record Party(UUID accountId, String name, String state) {
        @Override public String toString() { return "Party[REDACTED]"; }
    }
    /** {@code from}, {@code to}, {@code plannedAt}: a voyage only. {@code startedAt}: the client on board, or the voyage gone. */
    public record Trip(String state, boolean underWay, int seats, String from, String to, Instant plannedAt, Instant startedAt, Instant endedAt) {
        @Override public String toString() { return "Trip[REDACTED]"; }
    }
    /** Somebody else in the same car at the time of the alert. */
    public record Passenger(Party person, String state, int seats) { }
    /** {@code positionErased}: a position was received, and is gone after its delay. */
    public record Alert(Instant firstAt, Instant lastAt, int presses, String called, BigDecimal latitude, BigDecimal longitude, Instant positionAt, boolean positionErased) {
        @Override public String toString() { return "Alert[REDACTED]"; }
    }
    /** {@code reportedBy}: client or driver. {@code alert}: null for an ordinary report, and then {@code others} is empty. */
    public record Context(UUID incidentId, UUID reservationId, String reservationKind, String reportedBy, Trip trip, Party client, Party driver,
            List<Passenger> others, Alert alert) {
        @Override public String toString() { return "Context[REDACTED]"; }
    }
    /** One line per alert of the queue, without anything personal: the page marks these reports. */
    public record AlertLine(UUID incidentId, Instant firstAt, Instant lastAt, int presses) { }
    /**
     * How often the client of a report answered « Non » to « Es-tu bien arrivé ? » in the last {@link #ANSWER_DAYS} days, and
     * how many of these the assistance closed without action. Both null when this account is out of the agent's reach.
     */
    public record ArrivalAnswers(UUID incidentId, int days, Integer denied, Integer dismissed) {
        @Override public String toString() { return "ArrivalAnswers[REDACTED]"; }
    }
    private record Report(String kind, String reservation, String client, String driver, String reporter) { }
    private record Seen(Trip trip, String voyage) { }
    private record Other(UUID account, String state, int seats) { }
    private record Outcome<T>(T value, AdminException.Code refusal) { }

    private final PersistentAdminService admin;
    private final AccountSuspensions suspensions;
    private final PersistentProfileService profiles;
    private final EmergencyAlerts alerts;
    private final JdbcTemplate jdbc;
    private final String gate;

    public IncidentContexts(PersistentAdminService admin, AccountSuspensions suspensions, PersistentProfileService profiles, EmergencyAlerts alerts) {
        this.admin = Objects.requireNonNull(admin);
        this.suspensions = Objects.requireNonNull(suspensions);
        this.profiles = Objects.requireNonNull(profiles);
        this.alerts = Objects.requireNonNull(alerts);
        jdbc = admin.jdbc();
        gate = admin.gate();
    }

    /** The « Urgence » alerts not closed for good, the latest first; never those where the agent is a party. */
    public List<AlertLine> alerts(char[] token, String client, char[] adminToken) {
        return unwrap(admin.withAdmin(token, client, adminToken, AdminFunction.ASSISTANCE, (session, context) -> {
            String agent = context.accountId().toString();
            return new Outcome<>(jdbc.query("SELECT i.id,a.first_at,a.last_at,a.presses FROM incident i JOIN emergency_alert a ON a.gate_hash=i.gate_hash AND a.incident_id=i.id "
                    + "WHERE i.gate_hash=? AND i.emergency=1 AND i.decision_final=0 AND i.client_account_id<>? AND i.driver_account_id<>? ORDER BY a.last_at DESC,i.id LIMIT 100",
                    (rs, n) -> new AlertLine(UUID.fromString(rs.getString(1)), instant(rs.getObject(2, LocalDateTime.class)), instant(rs.getObject(3, LocalDateTime.class)),
                            rs.getInt(4)), gate, agent, agent), null);
        }, code -> new Outcome<List<AlertLine>>(null, code)));
    }

    /** Whom one report is about, and where; NOT_FOUND for a report out of the agent's reach. */
    public Context context(char[] token, String client, char[] adminToken, UUID incidentId) {
        if (incidentId == null) throw new AdminException(AdminException.Code.INVALID_REQUEST);
        return unwrap(admin.withAdmin(token, client, adminToken, AdminFunction.ASSISTANCE, (session, context) -> {
            String agent = context.accountId().toString();
            Instant now = session.serverTime();
            var found = jdbc.query("SELECT reservation_kind,COALESCE(ride_reservation_id,voyage_reservation_id),client_account_id,driver_account_id,reporter_account_id "
                    + "FROM incident WHERE gate_hash=? AND id=? AND decision_final=0 AND client_account_id<>? AND driver_account_id<>?",
                    (rs, n) -> new Report(rs.getString(1), rs.getString(2), rs.getString(3), rs.getString(4), rs.getString(5)), gate, incidentId.toString(), agent, agent);
            Seen seen = found.isEmpty() ? null : trip(found.getFirst(), now);
            if (seen == null) {
                audit(now, context, incidentId, "INCIDENT_REVIEW", "DENIED");
                return new Outcome<Context>(null, AdminException.Code.NOT_FOUND);
            }
            Report report = found.getFirst();
            EmergencyAlerts.Detail alert = alerts.detail(incidentId);
            audit(now, context, incidentId, alert != null && alert.position() != null ? "EMERGENCY_POSITION" : "INCIDENT_REVIEW", "READ");
            List<Other> others = alert == null ? List.of() : others(report, seen, alert);
            UUID passenger = UUID.fromString(report.client), driver = UUID.fromString(report.driver);
            Map<UUID, String> names = profiles.namesForReading(Stream.concat(Stream.of(passenger, driver), others.stream().map(Other::account)).distinct().toList());
            List<Passenger> beside = new ArrayList<>();
            for (Other other : others) beside.add(new Passenger(party(context, other.account, names), other.state, other.seats));
            return new Outcome<>(new Context(incidentId, UUID.fromString(report.reservation), report.kind, report.reporter.equals(report.client) ? "client" : "driver",
                    seen.trip, party(context, passenger, names), party(context, driver, names), List.copyOf(beside), alert == null ? null
                    : new Alert(alert.firstAt(), alert.lastAt(), alert.presses(), alert.called(), alert.position() == null ? null : alert.position().latitude(),
                            alert.position() == null ? null : alert.position().longitude(), alert.position() == null ? null : alert.positionAt(),
                            alert.position() == null && alert.positionErasedAt() != null)), null);
        }, code -> new Outcome<Context>(null, code)));
    }

    /**
     * Founder, 29 and 30 December 2026 (« Montrer le compte »): the driver is paid only when both say so, so a client who
     * always answers « Non » must be seen. A number for the agent who reads the report; nothing is blocked by itself.
     */
    public ArrivalAnswers arrivalAnswers(char[] token, String client, char[] adminToken, UUID incidentId) {
        if (incidentId == null) throw new AdminException(AdminException.Code.INVALID_REQUEST);
        return unwrap(admin.withAdmin(token, client, adminToken, AdminFunction.ASSISTANCE, (session, context) -> {
            String agent = context.accountId().toString();
            Instant now = session.serverTime();
            var found = jdbc.queryForList("SELECT client_account_id FROM incident WHERE gate_hash=? AND id=? AND decision_final=0 AND client_account_id<>? "
                    + "AND driver_account_id<>?", String.class, gate, incidentId.toString(), agent, agent);
            audit(now, context, incidentId, "ARRIVAL_ANSWERS", found.isEmpty() ? "DENIED" : "READ");
            if (found.isEmpty()) return new Outcome<ArrivalAnswers>(null, AdminException.Code.NOT_FOUND);
            String passenger = found.getFirst();
            if (suspensions.openable(context, UUID.fromString(passenger)) == null) return new Outcome<>(new ArrivalAnswers(incidentId, ANSWER_DAYS, null, null), null);
            // Without action: the last decision of the report this « Non » opened. One still open is counted, not judged.
            return new Outcome<>(jdbc.queryForObject("SELECT COUNT(*),COUNT(CASE WHEN (SELECT m.decision FROM incident i JOIN incident_message m "
                    + "ON m.gate_hash=i.gate_hash AND m.incident_id=i.id AND m.kind='decision' WHERE i.gate_hash=r.gate_hash AND i.ride_reservation_id=r.id "
                    + "AND i.category='payment' AND i.reporter_account_id=r.client_account_id AND i.state='decided' ORDER BY m.position DESC LIMIT 1)='no_action' THEN 1 END) "
                    + "FROM ride_reservation r WHERE r.gate_hash=? AND r.client_account_id=? AND r.arrival_answer='no' AND r.arrival_answered_at>?",
                    (rs, n) -> new ArrivalAnswers(incidentId, ANSWER_DAYS, rs.getInt(1), rs.getInt(2)), gate, passenger,
                    sql(now.minus(java.time.Duration.ofDays(ANSWER_DAYS)))), null);
        }, code -> new Outcome<ArrivalAnswers>(null, code)));
    }

    private Party party(PersistentAdminService.AdminContext context, UUID account, Map<UUID, String> names) {
        String state = suspensions.openable(context, account);
        return state == null ? new Party(null, null, "restricted") : new Party(account, names.get(account), state);
    }

    private Seen trip(Report report, Instant now) {
        if ("ride".equals(report.kind)) {
            var rides = jdbc.query("SELECT state,seats,boarded_at,ended_at FROM ride_reservation WHERE gate_hash=? AND id=?", (rs, n) -> new Seen(new Trip(rs.getString(1),
                    UNDER_WAY.contains(rs.getString(1)), rs.getInt(2), null, null, null, instant(rs.getObject(3, LocalDateTime.class)),
                    instant(rs.getObject(4, LocalDateTime.class))), null), gate, report.reservation);
            return rides.isEmpty() ? null : rides.getFirst();
        }
        var seats = jdbc.query("SELECT r.state,r.seats,r.voyage_id,f.place,f.planned_at,t.place,l.started_at,l.ended_at,"
                + "(SELECT MAX(s.planned_at) FROM voyage_stop s WHERE s.gate_hash=r.gate_hash AND s.voyage_id=r.voyage_id) FROM voyage_reservation r "
                + "JOIN voyage_stop f ON f.gate_hash=r.gate_hash AND f.voyage_id=r.voyage_id AND f.stop_index=r.from_index "
                + "JOIN voyage_stop t ON t.gate_hash=r.gate_hash AND t.voyage_id=r.voyage_id AND t.stop_index=r.to_index "
                + "LEFT JOIN voyage_live l ON l.gate_hash=r.gate_hash AND l.voyage_id=r.voyage_id WHERE r.gate_hash=? AND r.id=?", (rs, n) -> {
            Instant started = instant(rs.getObject(7, LocalDateTime.class)), ended = instant(rs.getObject(8, LocalDateTime.class)), planned = instant(rs.getObject(5, LocalDateTime.class));
            // On the road as the driver said it; without his word, between the two times he announced.
            boolean going = ended == null && (started != null || !now.isBefore(planned) && now.isBefore(instant(rs.getObject(9, LocalDateTime.class))));
            return new Seen(new Trip(rs.getString(1), UNDER_WAY.contains(rs.getString(1)) && going, rs.getInt(2), rs.getString(4), rs.getString(6), planned, started, ended), rs.getString(3));
        }, gate, report.reservation);
        return seats.isEmpty() ? null : seats.getFirst();
    }

    /** The other paid passengers of the car while the person was asking for help: the wrong name must never be the only one shown. */
    private List<Other> others(Report report, Seen seen, EmergencyAlerts.Detail alert) {
        if (seen.voyage != null) {
            return jdbc.query("SELECT client_account_id,state,seats FROM voyage_reservation WHERE gate_hash=? AND voyage_id=? AND id<>? AND state IN ('confirmed','boarded') "
                    + "ORDER BY state,created_at,id LIMIT " + OTHERS, IncidentContexts::other, gate, seen.voyage, report.reservation);
        }
        return jdbc.query("SELECT client_account_id,state,seats FROM ride_reservation WHERE gate_hash=? AND driver_account_id=? AND id<>? AND created_at<=? "
                + "AND created_at>? AND (ended_at IS NULL OR ended_at>=?) AND state IN ('confirmed','driver_arrived','boarded','finished') ORDER BY created_at,id LIMIT " + OTHERS,
                IncidentContexts::other, gate, report.driver, report.reservation, sql(alert.lastAt()), sql(alert.firstAt().minus(java.time.Duration.ofDays(1))), sql(alert.firstAt()));
    }
    private static Other other(java.sql.ResultSet rs, int n) throws java.sql.SQLException {
        return new Other(UUID.fromString(rs.getString(1)), rs.getString(2), rs.getInt(3));
    }

    private void audit(Instant now, PersistentAdminService.AdminContext context, UUID incident, String reason, String outcome) {
        jdbc.update("INSERT INTO audit_event (occurred_at,event_type,actor_ref,actor_scope,object_type,object_ref,reason_code,outcome,correlation_ref) VALUES (?,?,?,?,?,?,?,?,?)",
                sql(now), READ, context.accountId().toString(), "ASSISTANCE", "incident", incident.toString(), reason, outcome, context.adminSessionId().toString());
    }
    private static <T> T unwrap(Outcome<T> outcome) {
        if (outcome.refusal != null) throw new AdminException(outcome.refusal);
        return outcome.value;
    }
    private static Instant instant(LocalDateTime value) { return value == null ? null : value.toInstant(ZoneOffset.UTC); }
    private static LocalDateTime sql(Instant value) { return LocalDateTime.ofInstant(value, ZoneOffset.UTC); }
    @Override public String toString() { return "IncidentContexts[REDACTED]"; }
}
