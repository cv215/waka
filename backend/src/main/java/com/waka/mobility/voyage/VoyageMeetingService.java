package com.waka.mobility.voyage;

import com.waka.identity.files.ContactFilter;
import com.waka.identity.profile.ProfileCrypto;
import com.waka.identity.session.PersistentSessionService;
import com.waka.notifications.DriverAlerts;
import java.nio.charset.StandardCharsets;
import java.text.Normalizer;
import java.time.Duration;
import java.time.Instant;
import java.time.LocalDateTime;
import java.time.ZoneOffset;
import java.time.temporal.ChronoUnit;
import java.util.ArrayList;
import java.util.List;
import java.util.Objects;
import java.util.UUID;
import java.util.function.Consumer;
import org.springframework.jdbc.core.JdbcTemplate;

/**
 * Founder, 22 December 2026 (« prendre un point de rendez-vous pour le ralliement de tous les passagers ou bien convenir avec
 * le passager qu'on vient le chercher à domicile »): the driver says exactly where he waits at a stop, and may change it until
 * he leaves; a passenger who paid may ask to be picked up at home, and the driver accepts, with his time, or refuses. Either
 * way the passenger gives his code when he boards, and no price changes.
 *
 * <p>A home is encrypted, read only by the driver of that voyage and by the passenger himself, and erased once the passenger
 * is on board, the request is over or the voyage is past. No phone number, link or e-mail address in these words. The phones
 * are told that something changed, never where.</p>
 */
public final class VoyageMeetingService {
    public static final int MIN_TEXT = 3, MAX_TEXT = 160, MAX_CHANGES = 10, MAX_ASKS = 5;
    /** A pick-up is asked this long before the planned time at the latest; the car passes this long before it at the earliest. */
    public static final Duration ASK_BEFORE = Duration.ofMinutes(30), PASS_WITHIN = VoyageRules.BOARDS_WITHIN;
    /** How long after the planned time an address nobody erased is erased. */
    public static final Duration KEPT = Duration.ofDays(3);

    /** {@code place}: null when the driver said nothing more than the stop. */
    public record Meeting(int stopIndex, String place) {
        @Override public String toString() { return "Meeting[REDACTED]"; }
    }
    /** {@code state}: asked, accepted, refused or withdrawn; {@code place}: null once erased. */
    public record Pickup(UUID reservationId, String state, String place, Instant askedAt, Instant pickupAt) {
        @Override public String toString() { return "Pickup[REDACTED]"; }
    }
    public record DriverView(List<Meeting> meetings, List<Pickup> pickups) {
        @Override public String toString() { return "DriverView[REDACTED]"; }
    }
    /** {@code askable}: whether the passenger may ask (again) to be picked up. */
    public record PassengerView(String place, Pickup pickup, boolean askable) {
        @Override public String toString() { return "PassengerView[REDACTED]"; }
    }
    private record Out<T>(T value, VoyageException.Code refusal) { }
    private record Seat(String id, UUID voyage, int from, String client, String driver, Instant boardingAt) { }
    private record Request(String state, String keyId, byte[] place, int asks, Instant askedAt, Instant pickupAt) { }

    private final PersistentSessionService sessions;
    private final JdbcTemplate jdbc;
    private final ProfileCrypto crypto;
    private final String gate;
    private volatile DriverAlerts alerts;
    public void useAlerts(DriverAlerts alerts) { this.alerts = alerts; }

    public VoyageMeetingService(PersistentSessionService sessions, JdbcTemplate jdbc, ProfileCrypto crypto) {
        this.sessions = Objects.requireNonNull(sessions);
        this.jdbc = Objects.requireNonNull(jdbc);
        this.crypto = Objects.requireNonNull(crypto);
        if (!sessions.usesDataSource(jdbc.getDataSource())) throw new IllegalArgumentException("VOYAGE_DEPENDENCIES_MISMATCH");
        if (crypto.reusesSessionKey(sessions)) throw new IllegalArgumentException("VOYAGE_SESSION_KEY_REUSE");
        gate = sessions.identityGateHash();
    }

    // ---- The driver ----

    /** His own voyage only: where he waits at each stop, and the pick-ups of his paid passengers. */
    public DriverView mine(char[] token, String client, UUID voyageId) {
        if (voyageId == null) throw invalid();
        return unwrap(sessions.withAuthenticatedRead(token, client, session -> owns(session.accountId().toString(), voyageId, false)
                ? new Out<>(driverView(voyageId), null) : new Out<DriverView>(null, VoyageException.Code.NOT_FOUND)));
    }

    /** Where every passenger of stop {@code index} waits for him; the same words again change nothing and tell nobody. */
    public DriverView meet(char[] token, String client, UUID voyageId, int index, String text) {
        if (voyageId == null || index < 0) throw invalid();
        String place = words(text);
        List<Consumer<DriverAlerts>> news = new ArrayList<>();
        DriverView view = unwrap(sessions.withAuthenticatedSession(token, client, session -> {
            news.clear();
            if (!owns(session.accountId().toString(), voyageId, true)) return new Out<DriverView>(null, VoyageException.Code.NOT_FOUND);
            Instant now = session.serverTime();
            Integer last = jdbc.queryForObject("SELECT MAX(stop_index) FROM voyage_stop WHERE gate_hash=? AND voyage_id=?", Integer.class, gate, voyageId.toString());
            // Nobody boards at the arrival.
            if (last == null || index >= last) return new Out<DriverView>(null, VoyageException.Code.INVALID_REQUEST);
            if (VoyageLiveService.gone(jdbc, gate, voyageId.toString(), index, now)) return new Out<DriverView>(null, VoyageException.Code.DEPARTED);
            String before = meetings(voyageId).stream().filter(m -> m.stopIndex() == index).map(Meeting::place).findFirst().orElse(null);
            if (!place.equals(before)) {
                byte[] cipher = crypto.encrypt(place.getBytes(StandardCharsets.UTF_8), meetingAad(voyageId, index, crypto.keyId()));
                if (before == null) {
                    jdbc.update("INSERT INTO voyage_meeting (gate_hash,voyage_id,stop_index,key_id,place_cipher,set_at) VALUES (?,?,?,?,?,?)",
                            gate, voyageId.toString(), index, crypto.keyId(), cipher, sql(now));
                } else if (jdbc.update("UPDATE voyage_meeting SET key_id=?,place_cipher=?,set_at=?,changes=changes+1 WHERE gate_hash=? AND voyage_id=? "
                        + "AND stop_index=? AND changes<?", crypto.keyId(), cipher, sql(now), gate, voyageId.toString(), index, MAX_CHANGES) != 1) {
                    return new Out<DriverView>(null, VoyageException.Code.RATE_LIMITED);
                }
                for (String passenger : jdbc.queryForList("SELECT DISTINCT client_account_id FROM voyage_reservation WHERE gate_hash=? AND voyage_id=? "
                        + "AND from_index=? AND state='confirmed'", String.class, gate, voyageId.toString(), index)) {
                    news.add(a -> a.voyageMeetingSet(UUID.fromString(passenger)));
                }
            }
            return new Out<>(driverView(voyageId), null);
        }));
        tell(news);
        return view;
    }

    /**
     * The driver answers a pick-up. Accepted, {@code pickupAt} is when he passes: from now on, within {@link #PASS_WITHIN} of
     * the planned time and never after it (the others wait for the car). The same answer again changes nothing.
     */
    public DriverView answer(char[] token, String client, UUID voyageId, UUID reservationId, boolean accept, Instant pickupAt) {
        if (voyageId == null || reservationId == null || accept == (pickupAt == null)) throw invalid();
        List<Consumer<DriverAlerts>> news = new ArrayList<>();
        DriverView view = unwrap(sessions.withAuthenticatedSession(token, client, session -> {
            news.clear();
            if (!owns(session.accountId().toString(), voyageId, true)) return new Out<DriverView>(null, VoyageException.Code.NOT_FOUND);
            Seat seat = seat(reservationId);
            Request asked = seat == null || !seat.voyage().equals(voyageId) ? null : request(seat.id());
            if (asked == null) return new Out<DriverView>(null, VoyageException.Code.NOT_FOUND);
            Instant now = session.serverTime(), at = accept ? pickupAt.truncatedTo(ChronoUnit.MINUTES) : null;
            if (asked.state().equals(accept ? "accepted" : "refused") && Objects.equals(at, asked.pickupAt())) return new Out<>(driverView(voyageId), null);
            if (!"asked".equals(asked.state())) return new Out<DriverView>(null, VoyageException.Code.NOT_FOUND);
            if (accept && (at.isBefore(now.truncatedTo(ChronoUnit.MINUTES)) || at.isAfter(seat.boardingAt())
                    || at.isBefore(seat.boardingAt().minus(PASS_WITHIN)))) return new Out<DriverView>(null, VoyageException.Code.INVALID_REQUEST);
            jdbc.update("UPDATE voyage_pickup SET state=?,answered_at=?,pickup_at=?,place_cipher=IF(?,place_cipher,NULL) WHERE gate_hash=? AND reservation_id=?",
                    accept ? "accepted" : "refused", sql(now), at == null ? null : sql(at), accept, gate, seat.id());
            news.add(a -> a.voyagePickupAnswered(UUID.fromString(seat.client()), at));
            return new Out<>(driverView(voyageId), null);
        }));
        tell(news);
        return view;
    }

    // ---- The passenger ----

    /** His own paid seat, before he boards. Any other is answered as if it did not exist. */
    public PassengerView of(char[] token, String client, UUID reservationId) {
        if (reservationId == null) throw invalid();
        return unwrap(sessions.withAuthenticatedRead(token, client, session -> {
            Seat seat = seat(reservationId);
            return seat == null || !seat.client().equals(session.accountId().toString()) ? new Out<PassengerView>(null, VoyageException.Code.NOT_FOUND)
                    : new Out<>(passengerView(seat, session.serverTime()), null);
        }));
    }

    /** « Viens me chercher chez moi »: {@code text} says where. Before an answer, or after a refusal, he may ask otherwise. */
    public PassengerView ask(char[] token, String client, UUID reservationId, String text) {
        String place = words(text);
        return changed(token, client, reservationId, (seat, now, news) -> {
            Request before = request(seat.id());
            if (before != null && "asked".equals(before.state()) && place.equals(read(seat.id(), before))) return null;
            if (before != null && "accepted".equals(before.state())) return VoyageException.Code.ALREADY_BOARDED;
            if (now.isAfter(seat.boardingAt().minus(ASK_BEFORE))) return VoyageException.Code.DEPARTED;
            if (before != null && before.asks() >= MAX_ASKS) return VoyageException.Code.RATE_LIMITED;
            byte[] cipher = crypto.encrypt(place.getBytes(StandardCharsets.UTF_8), pickupAad(seat.id(), crypto.keyId()));
            jdbc.update("INSERT INTO voyage_pickup (gate_hash,reservation_id,state,key_id,place_cipher,asked_at) VALUES (?,?,'asked',?,?,?) "
                    + "ON DUPLICATE KEY UPDATE state='asked',key_id=VALUES(key_id),place_cipher=VALUES(place_cipher),asked_at=VALUES(asked_at),"
                    + "answered_at=NULL,pickup_at=NULL,asks=asks+1", gate, seat.id(), crypto.keyId(), cipher, sql(now));
            news.add(a -> a.voyagePickupAsked(UUID.fromString(seat.driver())));
            return null;
        });
    }

    /** He comes to the meeting point after all; the address is erased at once. */
    public PassengerView withdraw(char[] token, String client, UUID reservationId) {
        return changed(token, client, reservationId, (seat, now, news) -> {
            Request before = request(seat.id());
            if (before == null || !List.of("asked", "accepted").contains(before.state())) return null;
            jdbc.update("UPDATE voyage_pickup SET state='withdrawn',place_cipher=NULL,answered_at=NULL,pickup_at=NULL WHERE gate_hash=? AND reservation_id=?",
                    gate, seat.id());
            news.add(a -> a.voyagePickupWithdrawn(UUID.fromString(seat.driver())));
            return null;
        });
    }

    private interface Change { VoyageException.Code apply(Seat seat, Instant now, List<Consumer<DriverAlerts>> news); }
    private PassengerView changed(char[] token, String client, UUID reservationId, Change change) {
        if (reservationId == null) throw invalid();
        List<Consumer<DriverAlerts>> news = new ArrayList<>();
        PassengerView view = unwrap(sessions.withAuthenticatedSession(token, client, session -> {
            news.clear();
            Seat seen = seat(reservationId);
            if (seen == null || !seen.client().equals(session.accountId().toString())) return new Out<PassengerView>(null, VoyageException.Code.NOT_FOUND);
            // The voyage first, as a boarding or an answer of the driver does; then the seat again, as it now is.
            jdbc.query("SELECT id FROM voyage WHERE gate_hash=? AND id=? FOR UPDATE", (rs, n) -> rs.getString(1), gate, seen.voyage().toString());
            Seat seat = seat(reservationId);
            if (seat == null) return new Out<PassengerView>(null, VoyageException.Code.NOT_FOUND);
            Instant now = session.serverTime();
            VoyageException.Code refusal = change.apply(seat, now, news);
            return refusal != null ? new Out<PassengerView>(null, refusal) : new Out<>(passengerView(seat, now), null);
        }));
        tell(news);
        return view;
    }

    /** Whether the driver promised to pick this passenger up: waiting at the stop then proves no absence. */
    static boolean promised(JdbcTemplate jdbc, String gate, String reservation) {
        Integer found = jdbc.queryForObject("SELECT COUNT(*) FROM voyage_pickup WHERE gate_hash=? AND reservation_id=? AND state='accepted'",
                Integer.class, gate, reservation);
        return found != null && found > 0;
    }

    /** Erases the addresses nobody needs any more; returns how many. Run every few minutes. */
    public int sweep(Instant now) {
        int erased = 0;
        for (String id : jdbc.queryForList("SELECT p.reservation_id FROM voyage_pickup p JOIN voyage_reservation r ON r.gate_hash=p.gate_hash "
                + "AND r.id=p.reservation_id JOIN voyage_stop s ON s.gate_hash=r.gate_hash AND s.voyage_id=r.voyage_id AND s.stop_index=r.from_index "
                + "WHERE p.gate_hash=? AND p.place_cipher IS NOT NULL AND (r.state<>'confirmed' OR s.planned_at<?)", String.class,
                gate, sql(now.minus(KEPT)))) {
            erased += jdbc.update("UPDATE voyage_pickup SET place_cipher=NULL WHERE gate_hash=? AND reservation_id=?", gate, id);
        }
        // The driver's words for a stop serve nobody once the car has long gone.
        for (var stop : jdbc.queryForList("SELECT m.voyage_id,m.stop_index FROM voyage_meeting m JOIN voyage_stop s ON s.gate_hash=m.gate_hash "
                + "AND s.voyage_id=m.voyage_id AND s.stop_index=m.stop_index WHERE m.gate_hash=? AND s.planned_at<?", gate, sql(now.minus(KEPT)))) {
            erased += jdbc.update("DELETE FROM voyage_meeting WHERE gate_hash=? AND voyage_id=? AND stop_index=?", gate, stop.get("voyage_id"), stop.get("stop_index"));
        }
        return erased;
    }

    // ---- Internals ----

    private boolean owns(String driver, UUID voyageId, boolean lock) {
        return !jdbc.query("SELECT id FROM voyage WHERE gate_hash=? AND id=? AND driver_account_id=? AND state='published'" + (lock ? " FOR UPDATE" : ""),
                (rs, n) -> rs.getString(1), gate, voyageId.toString(), driver).isEmpty();
    }
    private Seat seat(UUID reservation) {
        return jdbc.query("SELECT r.id,r.voyage_id,r.from_index,r.client_account_id,v.driver_account_id,s.planned_at FROM voyage_reservation r "
                + "JOIN voyage v ON v.gate_hash=r.gate_hash AND v.id=r.voyage_id JOIN voyage_stop s ON s.gate_hash=r.gate_hash AND s.voyage_id=r.voyage_id "
                + "AND s.stop_index=r.from_index WHERE r.gate_hash=? AND r.id=? AND r.state='confirmed' AND v.state='published'",
                (rs, n) -> new Seat(rs.getString(1), UUID.fromString(rs.getString(2)), rs.getInt(3), rs.getString(4), rs.getString(5),
                        instant(rs.getObject(6, LocalDateTime.class))), gate, reservation.toString()).stream().findFirst().orElse(null);
    }
    private Request request(String reservation) {
        return jdbc.query("SELECT state,key_id,place_cipher,asks,asked_at,pickup_at FROM voyage_pickup WHERE gate_hash=? AND reservation_id=?",
                (rs, n) -> new Request(rs.getString(1), rs.getString(2), rs.getBytes(3), rs.getInt(4), instant(rs.getObject(5, LocalDateTime.class)),
                        instant(rs.getObject(6, LocalDateTime.class))), gate, reservation).stream().findFirst().orElse(null);
    }
    private String read(String reservation, Request request) {
        return request.place() == null ? null : text(request.place(), request.keyId(), pickupAad(reservation, request.keyId()));
    }
    private Pickup pickup(String reservation, Request request) {
        return new Pickup(UUID.fromString(reservation), request.state(), read(reservation, request), request.askedAt(), request.pickupAt());
    }
    private List<Meeting> meetings(UUID voyageId) {
        return jdbc.query("SELECT stop_index,key_id,place_cipher FROM voyage_meeting WHERE gate_hash=? AND voyage_id=? ORDER BY stop_index",
                (rs, n) -> new Meeting(rs.getInt(1), text(rs.getBytes(3), rs.getString(2), meetingAad(voyageId, rs.getInt(1), rs.getString(2)))),
                gate, voyageId.toString());
    }
    private DriverView driverView(UUID voyageId) {
        List<Pickup> pickups = new ArrayList<>();
        for (String seat : jdbc.queryForList("SELECT p.reservation_id FROM voyage_pickup p JOIN voyage_reservation r ON r.gate_hash=p.gate_hash "
                + "AND r.id=p.reservation_id WHERE p.gate_hash=? AND r.voyage_id=? AND r.state='confirmed' AND p.state IN ('asked','accepted') "
                + "ORDER BY p.asked_at,p.reservation_id", String.class, gate, voyageId.toString())) pickups.add(pickup(seat, request(seat)));
        return new DriverView(meetings(voyageId), List.copyOf(pickups));
    }
    private PassengerView passengerView(Seat seat, Instant now) {
        String place = meetings(seat.voyage()).stream().filter(m -> m.stopIndex() == seat.from()).map(Meeting::place).findFirst().orElse(null);
        Request request = request(seat.id());
        return new PassengerView(place, request == null ? null : pickup(seat.id(), request), !now.isAfter(seat.boardingAt().minus(ASK_BEFORE))
                && (request == null || !"accepted".equals(request.state()) && request.asks() < MAX_ASKS));
    }
    private String text(byte[] cipher, String keyId, byte[] aad) {
        if (!crypto.keyId().equals(keyId)) throw new VoyageException(VoyageException.Code.SERVICE_UNAVAILABLE);
        return new String(crypto.decrypt(cipher, aad), StandardCharsets.UTF_8);
    }
    private byte[] meetingAad(UUID voyage, int index, String keyId) {
        return ProfileCrypto.aad("waka-voyage-meeting-v1", gate, voyage.toString(), Integer.toString(index), keyId);
    }
    private byte[] pickupAad(String reservation, String keyId) { return ProfileCrypto.aad("waka-voyage-pickup-v1", gate, reservation, keyId); }

    /** One line, without any control or invisible character, nor a way to reach somebody outside Ouimoon. */
    static String words(String input) {
        if (input == null || input.length() > 1_000) throw invalid();
        String text = Normalizer.normalize(input, Normalizer.Form.NFC).strip().replaceAll("\\s+", " ");
        int count = text.codePointCount(0, text.length());
        if (count < MIN_TEXT || count > MAX_TEXT || text.codePoints().anyMatch(c -> switch (Character.getType(c)) {
            case Character.CONTROL, Character.FORMAT, Character.SURROGATE, Character.PRIVATE_USE, Character.UNASSIGNED,
                    Character.LINE_SEPARATOR, Character.PARAGRAPH_SEPARATOR -> true;
            default -> false;
        })) throw invalid();
        if (ContactFilter.containsContact(text)) throw new VoyageException(VoyageException.Code.CONTACT_BLOCKED);
        return text;
    }

    /** Outside every transaction; an alert never stops anything. */
    private void tell(List<Consumer<DriverAlerts>> news) {
        DriverAlerts phones = alerts;
        if (phones == null) return;
        for (var one : news) {
            try { one.accept(phones); } catch (RuntimeException ignored) { /* what was agreed stays */ }
        }
    }
    private static VoyageException invalid() { return new VoyageException(VoyageException.Code.INVALID_REQUEST); }
    private static <T> T unwrap(Out<T> out) {
        if (out.refusal != null) throw new VoyageException(out.refusal);
        return out.value;
    }
    private static LocalDateTime sql(Instant value) { return LocalDateTime.ofInstant(value, ZoneOffset.UTC); }
    private static Instant instant(LocalDateTime value) { return value == null ? null : value.toInstant(ZoneOffset.UTC); }
    @Override public String toString() { return "VoyageMeetingService[REDACTED]"; }
}
