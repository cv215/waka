package com.waka.mobility.incident;

import com.waka.geo.GeoPoint;
import com.waka.identity.profile.ProfileCrypto;
import com.waka.identity.session.PersistentSessionService;
import com.waka.identity.session.RateWindows;
import java.math.BigDecimal;
import java.nio.charset.StandardCharsets;
import java.security.MessageDigest;
import java.time.Clock;
import java.time.Duration;
import java.time.Instant;
import java.time.LocalDateTime;
import java.time.ZoneOffset;
import java.time.temporal.ChronoUnit;
import java.util.List;
import java.util.Objects;
import java.util.Set;
import java.util.UUID;
import org.springframework.jdbc.core.JdbcTemplate;

/**
 * K82 (audit of 21 December 2026): the « Urgence » button also tells the team. Until then it only prepared a call to 117,
 * 113 or 118, and Ouimoon knew nothing of it.
 * <ul>
 *   <li>An alert is a danger report ({@link PersistentIncidentService}, « safety ») with a fixed sentence: the queue, the
 *   decisions, the rights and the bell of the team (DANGER, day and night) apply as they are, and the other party of the
 *   trip never sees nor receives anything.</li>
 *   <li>One alert per trip and person, however often the button is touched: the touches are counted. A driver has one for
 *   his whole voyage, whichever passenger his app names. Answered already, a new touch opens it and rings again.</li>
 *   <li>Only the client and the driver of a paid trip, from the payment to {@link #AFTER} after its end: the driver could
 *   end the ride while the client is still in danger.</li>
 *   <li>The position of the phone comes only if the person allowed it, with the alert or a moment later: encrypted, read by
 *   the assistance alone, erased {@link #POSITION_KEPT} after it came, or at once when the account is closed.</li>
 * </ul>
 */
public final class EmergencyAlerts {
    /** 117 the police, 113 the gendarmerie, 118 the fire brigade. */
    public static final Set<String> NUMBERS = Set.of("117", "113", "118");
    /** Until when after the end of the trip. */
    static final Duration AFTER = Duration.ofHours(24);
    /** As long as a problem may be reported: the time to answer it, and to help the forces of order. */
    public static final Duration POSITION_KEPT = Duration.ofDays(30);
    /** A position that comes after the touch belongs to it for an hour. */
    static final Duration POSITION_LATER = Duration.ofHours(1);
    /** The trips one person may alert about in 24 hours: each one wakes the team. */
    static final int TRIPS_A_DAY = 5;
    private static final Set<String> RIDE_UNDER_WAY = Set.of("confirmed", "driver_arrived", "boarded"), RIDE_OVER = Set.of("finished", "client_absent");
    private static final Set<String> VOYAGE_UNDER_WAY = Set.of("confirmed", "boarded");

    /**
     * What the person's app needs to say « l'équipe est prévenue »: never what the other party did, nor what the team answers.
     * {@code presses}: the touches, this one included.
     */
    public record Receipt(UUID alertId, Instant firstAt, Instant lastAt, int presses, boolean positionKept, boolean idempotentReplay) { }

    private record Out<T>(T value, IncidentException.Code refusal, long retryAfter) {
        Out(T value, IncidentException.Code refusal) { this(value, refusal, 0); }
    }
    /** {@code over}: when it ended, null while it goes on. {@code paid}: false for a trip never paid. */
    private record Trip(String client, String driver, String voyage, boolean paid, Instant over) { }

    private final PersistentSessionService sessions;
    private final PersistentIncidentService incidents;
    private final JdbcTemplate jdbc;
    private final ProfileCrypto crypto;
    private final String gate;
    /** A finger pressing again and again is counted, a program is not. */
    private final RateWindows touches, positions;

    public EmergencyAlerts(PersistentSessionService sessions, PersistentIncidentService incidents, JdbcTemplate jdbc, ProfileCrypto crypto, Clock clock) {
        this.sessions = Objects.requireNonNull(sessions);
        this.incidents = Objects.requireNonNull(incidents);
        this.jdbc = Objects.requireNonNull(jdbc);
        this.crypto = Objects.requireNonNull(crypto);
        if (!sessions.usesDataSource(jdbc.getDataSource()) || !sessions.usesClock(Objects.requireNonNull(clock))) throw new IllegalArgumentException("ALERT_DEPENDENCIES_MISMATCH");
        if (crypto.reusesSessionKey(sessions)) throw new IllegalArgumentException("ALERT_SESSION_KEY_REUSE");
        gate = sessions.identityGateHash();
        touches = new RateWindows(clock::millis, new RateWindows.Window(30, Duration.ofMinutes(10)));
        positions = new RateWindows(clock::millis, new RateWindows.Window(60, Duration.ofMinutes(10)));
    }

    /**
     * Somebody asks the team for help. {@code called}: the number whose call the phone prepared at the same moment, null for
     * « Prévenir l'équipe Ouimoon ». {@code position}: null when the phone gave none; it may follow ({@link #locate}).
     */
    public Receipt alert(char[] token, String client, UUID key, String kind, UUID reservationId, String called, GeoPoint position) {
        if (key == null || reservationId == null || !PersistentIncidentService.RESERVATION_KINDS.contains(kind)
                || called != null && !NUMBERS.contains(called)) throw invalid();
        return unwrap(sessions.withAuthenticatedSession(token, client, session -> {
            String actor = session.accountId().toString();
            // His touches one after the other: two at the same moment make one alert.
            jdbc.query("SELECT id FROM identity_account WHERE gate_hash=? AND id=? FOR UPDATE", (rs, n) -> rs.getString(1), gate, actor);
            String request = crypto.requestMac(actor, "emergency-alert-v1", key.toString());
            String payload = crypto.requestMac(actor, "emergency-alert-payload-v1", kind + "|" + reservationId + "|" + (called == null ? "" : called));
            var before = jdbc.query("SELECT incident_id,last_payload_mac FROM emergency_alert WHERE gate_hash=? AND last_request_mac=? "
                    + "UNION ALL SELECT i.id,i.payload_mac FROM incident i WHERE i.gate_hash=? AND i.request_mac=? AND i.emergency=1",
                    (rs, n) -> new String[] { rs.getString(1), rs.getString(2) }, gate, request, gate, request);
            if (!before.isEmpty()) {
                if (!same(before.getFirst()[1], payload)) return new Out<Receipt>(null, IncidentException.Code.IDEMPOTENCY_KEY_REUSED);
                return new Out<>(receipt(before.getFirst()[0], true), null);
            }
            long wait = touches.acquire(actor);
            if (wait > 0) return new Out<Receipt>(null, IncidentException.Code.TOO_MANY_REPORTS, wait);
            Instant now = session.serverTime().truncatedTo(ChronoUnit.MICROS);
            Trip trip = trip(kind, reservationId.toString());
            boolean asClient = trip != null && actor.equals(trip.client);
            if (trip == null || !asClient && !actor.equals(trip.driver)) return new Out<Receipt>(null, IncidentException.Code.NOT_FOUND);
            if (!trip.paid) return new Out<Receipt>(null, IncidentException.Code.NOT_REPORTABLE);
            if (trip.over != null && now.isAfter(trip.over.plus(AFTER))) return new Out<Receipt>(null, IncidentException.Code.REPORT_WINDOW_CLOSED);
            String sentence = called == null ? "Alerte d’urgence envoyée à l’équipe Ouimoon pendant le trajet."
                    : "Alerte d’urgence envoyée à l’équipe Ouimoon pendant le trajet. Numéro choisi au même moment : " + called + ".";
            String id = mine(kind, reservationId.toString(), actor, asClient, trip);
            if (id == null) {
                wait = tripsToday(actor, now);
                if (wait > 0) return new Out<Receipt>(null, IncidentException.Code.TOO_MANY_REPORTS, wait);
                id = incidents.alertLocked(kind, reservationId.toString(), actor, asClient ? "client" : "driver", trip.client, trip.driver, sentence,
                        request, payload, now);
                jdbc.update("INSERT INTO emergency_alert (gate_hash,incident_id,first_at,last_at,presses,called,last_request_mac,last_payload_mac) VALUES (?,?,?,?,1,?,?,?)",
                        gate, id, sql(now), sql(now), called, request, payload);
            } else {
                if (!incidents.alertAgainLocked(UUID.fromString(id), actor, sentence, now)) {
                    return new Out<Receipt>(null, IncidentException.Code.DECISION_FINAL);
                }
                jdbc.update("UPDATE emergency_alert SET last_at=GREATEST(last_at,?),presses=presses+1,called=COALESCE(?,called),last_request_mac=?,last_payload_mac=? "
                        + "WHERE gate_hash=? AND incident_id=?", sql(now), called, request, payload, gate, id);
            }
            if (position != null) keep(id, position, now);
            return new Out<>(receipt(id, false), null);
        }));
    }

    /**
     * The position the phone found after the touch (a GPS takes a few seconds, and an alert never waits for it). Of his own
     * alert only, within {@link #POSITION_LATER} of his last touch; it replaces the one before and rings nothing.
     */
    public Receipt locate(char[] token, String client, UUID alertId, GeoPoint position) {
        if (alertId == null || position == null) throw invalid();
        return unwrap(sessions.withAuthenticatedSession(token, client, session -> {
            String actor = session.accountId().toString();
            long wait = positions.acquire(actor);
            if (wait > 0) return new Out<Receipt>(null, IncidentException.Code.TOO_MANY_REPORTS, wait);
            Instant now = session.serverTime().truncatedTo(ChronoUnit.MICROS);
            var found = jdbc.query("SELECT a.last_at FROM emergency_alert a JOIN incident i ON i.gate_hash=a.gate_hash AND i.id=a.incident_id "
                    + "WHERE a.gate_hash=? AND a.incident_id=? AND i.reporter_account_id=? FOR UPDATE", (rs, n) -> instant(rs.getObject(1, LocalDateTime.class)),
                    gate, alertId.toString(), actor);
            if (found.isEmpty()) return new Out<Receipt>(null, IncidentException.Code.NOT_FOUND);
            if (now.isAfter(found.getFirst().plus(POSITION_LATER))) return new Out<Receipt>(null, IncidentException.Code.REPORT_WINDOW_CLOSED);
            keep(alertId.toString(), position, now);
            return new Out<>(receipt(alertId.toString(), false), null);
        }));
    }

    /** Every hour: the positions received more than {@link #POSITION_KEPT} ago are gone, whatever became of the alert. */
    public int erasePositions(Instant now) {
        return jdbc.update("UPDATE emergency_alert SET position_cipher=NULL,key_id=NULL,position_at=NULL,position_erased_at=? WHERE gate_hash=? AND position_at<=?",
                sql(now.truncatedTo(ChronoUnit.MICROS)), gate, sql(now.minus(POSITION_KEPT)));
    }

    // ---- The trip ----

    private Trip trip(String kind, String reservation) {
        if ("ride".equals(kind)) {
            var rides = jdbc.query("SELECT client_account_id,driver_account_id,state,ended_at,refund_xaf FROM ride_reservation WHERE gate_hash=? AND id=?", (rs, n) -> {
                String state = rs.getString(3);
                boolean underWay = RIDE_UNDER_WAY.contains(state), paid = underWay || RIDE_OVER.contains(state) || state.startsWith("cancelled") && rs.getObject(5) != null;
                return new Trip(rs.getString(1), rs.getString(2), null, paid, underWay ? null : end(rs.getObject(4, LocalDateTime.class)));
            }, gate, reservation);
            return rides.isEmpty() ? null : rides.getFirst();
        }
        // A seat is « over » for the money once its passenger is on board: the voyage goes on until its last town.
        var seats = jdbc.query("SELECT r.client_account_id,v.driver_account_id,r.voyage_id,r.state,r.ended_at,r.refund_xaf,l.started_at,l.ended_at,"
                + "(SELECT MAX(s.planned_at) FROM voyage_stop s WHERE s.gate_hash=v.gate_hash AND s.voyage_id=v.id) FROM voyage_reservation r "
                + "JOIN voyage v ON v.gate_hash=r.gate_hash AND v.id=r.voyage_id LEFT JOIN voyage_live l ON l.gate_hash=r.gate_hash AND l.voyage_id=r.voyage_id "
                + "WHERE r.gate_hash=? AND r.id=?", (rs, n) -> {
            String state = rs.getString(4);
            boolean underWay = VOYAGE_UNDER_WAY.contains(state), paid = underWay || "no_show".equals(state) || state.startsWith("cancelled") && rs.getObject(6) != null;
            Instant over = end(rs.getObject(5, LocalDateTime.class));
            if (underWay) {
                Instant planned = instant(rs.getObject(9, LocalDateTime.class)), arrived = instant(rs.getObject(8, LocalDateTime.class));
                boolean onTheRoad = rs.getObject(7) != null && arrived == null;
                over = onTheRoad ? null : planned == null || arrived != null && arrived.isAfter(planned) ? arrived : planned;
            }
            return new Trip(rs.getString(1), rs.getString(2), rs.getString(3), paid, over);
        }, gate, reservation);
        return seats.isEmpty() ? null : seats.getFirst();
    }
    /** A trip marked over without its time: as if it were over for long. */
    private static Instant end(LocalDateTime value) { return value == null ? Instant.EPOCH : instant(value); }

    /** The alert of this person on this trip: a driver has one for all the seats of his voyage. */
    private String mine(String kind, String reservation, String actor, boolean asClient, Trip trip) {
        List<String> found;
        if ("ride".equals(kind)) {
            found = jdbc.queryForList("SELECT id FROM incident WHERE gate_hash=? AND ride_reservation_id=? AND reporter_account_id=? AND report_class='alert'",
                    String.class, gate, reservation, actor);
        } else if (asClient) {
            found = jdbc.queryForList("SELECT id FROM incident WHERE gate_hash=? AND voyage_reservation_id=? AND reporter_account_id=? AND report_class='alert'",
                    String.class, gate, reservation, actor);
        } else {
            found = jdbc.queryForList("SELECT i.id FROM voyage_reservation r JOIN incident i ON i.gate_hash=r.gate_hash AND i.voyage_reservation_id=r.id "
                    + "WHERE r.gate_hash=? AND r.voyage_id=? AND i.reporter_account_id=? AND i.report_class='alert' ORDER BY i.created_at,i.id",
                    String.class, gate, trip.voyage, actor);
        }
        return found.isEmpty() ? null : found.getFirst();
    }

    /** 0, or the seconds until one more trip may be alerted about. */
    private long tripsToday(String actor, Instant now) {
        var times = jdbc.query("SELECT created_at FROM incident WHERE gate_hash=? AND reporter_account_id=? AND emergency=1 AND created_at>? ORDER BY created_at",
                (rs, n) -> instant(rs.getObject(1, LocalDateTime.class)), gate, actor, sql(now.minus(Duration.ofDays(1))));
        if (times.size() < TRIPS_A_DAY) return 0;
        return Math.max(1, Duration.between(now, times.get(times.size() - TRIPS_A_DAY).plus(Duration.ofDays(1))).toSeconds() + 1);
    }

    // ---- The position ----

    private void keep(String alert, GeoPoint position, Instant now) {
        byte[] cipher = crypto.encrypt(position.canonical().getBytes(StandardCharsets.US_ASCII), aad(alert, crypto.keyId()));
        jdbc.update("UPDATE emergency_alert SET key_id=?,position_cipher=?,position_at=?,position_erased_at=NULL WHERE gate_hash=? AND incident_id=?",
                crypto.keyId(), cipher, sql(now), gate, alert);
    }

    /** {@code position}: null when the phone gave none, or once erased ({@code positionErasedAt}). */
    public record Detail(UUID alertId, Instant firstAt, Instant lastAt, int presses, String called, GeoPoint position, Instant positionAt, Instant positionErasedAt) {
        @Override public String toString() { return "Detail[REDACTED]"; }
    }
    /** For the assistance alone, inside its own checked and audited transaction; null for an ordinary report. */
    public Detail detail(UUID incidentId) {
        var found = jdbc.query("SELECT first_at,last_at,presses,called,key_id,position_cipher,position_at,position_erased_at FROM emergency_alert WHERE gate_hash=? AND incident_id=?",
                (rs, n) -> new Detail(incidentId, instant(rs.getObject(1, LocalDateTime.class)), instant(rs.getObject(2, LocalDateTime.class)), rs.getInt(3), rs.getString(4),
                        read(incidentId.toString(), rs.getString(5), rs.getBytes(6)), instant(rs.getObject(7, LocalDateTime.class)), instant(rs.getObject(8, LocalDateTime.class))),
                gate, incidentId.toString());
        return found.isEmpty() ? null : found.getFirst();
    }

    /** Null when it cannot be read any more. */
    private GeoPoint read(String alert, String keyId, byte[] cipher) {
        if (cipher == null || !crypto.keyId().equals(keyId)) return null;
        try {
            String[] parts = new String(crypto.decrypt(cipher, aad(alert, keyId)), StandardCharsets.US_ASCII).split(",", 2);
            return new GeoPoint(new BigDecimal(parts[0]), new BigDecimal(parts[1]));
        } catch (RuntimeException unreadable) { return null; }
    }
    private byte[] aad(String alert, String keyId) { return ProfileCrypto.aad("waka-emergency-position-v1", gate, alert, keyId); }

    // ---- Helpers ----

    private Receipt receipt(String alert, boolean replay) {
        return jdbc.queryForObject("SELECT first_at,last_at,presses,position_cipher IS NOT NULL FROM emergency_alert WHERE gate_hash=? AND incident_id=?",
                (rs, n) -> new Receipt(UUID.fromString(alert), instant(rs.getObject(1, LocalDateTime.class)), instant(rs.getObject(2, LocalDateTime.class)),
                        rs.getInt(3), rs.getBoolean(4), replay), gate, alert);
    }
    private static boolean same(String a, String b) {
        return MessageDigest.isEqual(a.getBytes(StandardCharsets.US_ASCII), b.getBytes(StandardCharsets.US_ASCII));
    }
    private static IncidentException invalid() { return new IncidentException(IncidentException.Code.INVALID_REQUEST); }
    private static <T> T unwrap(Out<T> out) {
        if (out.refusal != null) throw new IncidentException(out.refusal, out.retryAfter);
        return out.value;
    }
    private static Instant instant(LocalDateTime value) { return value == null ? null : value.toInstant(ZoneOffset.UTC); }
    private static LocalDateTime sql(Instant value) { return LocalDateTime.ofInstant(value, ZoneOffset.UTC); }
    @Override public String toString() { return "EmergencyAlerts[REDACTED]"; }
}
