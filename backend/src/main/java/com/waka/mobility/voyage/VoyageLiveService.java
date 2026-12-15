package com.waka.mobility.voyage;

import com.waka.geo.CircleServiceArea;
import com.waka.geo.GeoPoint;
import com.waka.identity.admin.CameroonCities;
import com.waka.identity.profile.ProfileCrypto;
import com.waka.identity.session.PersistentSessionService;
import java.math.BigDecimal;
import java.nio.charset.StandardCharsets;
import java.time.Clock;
import java.time.Duration;
import java.time.Instant;
import java.time.LocalDateTime;
import java.time.ZoneOffset;
import java.time.temporal.ChronoUnit;
import java.util.ArrayList;
import java.util.List;
import java.util.Objects;
import java.util.UUID;
import org.springframework.jdbc.core.JdbcTemplate;

/**
 * The road of a voyage and the voyage on the road (founder, 15 December 2026: « une possibilité de visualisation et
 * estimation du temps de route […] tout au long du trajet le calcul du temps d'arrivé en temps réelle »).
 *
 * <p>The driver says he leaves, his phone sends where the car is, and only the passengers who paid see it (founder:
 * « Les passagers payés »), from the departure until they get off. The arrival time itself is worked out on the phones,
 * along the road already drawn: no maps call follows a car. The position is encrypted, only the last one is kept, and it
 * is erased at the end.</p>
 */
public final class VoyageLiveService {
    /** A section of the road between two stops whose towns are known. */
    public record Leg(int fromIndex, int toIndex, long metres, int seconds, String path) { }
    /** {@code legs} follow one another; empty when the towns are not known or the road cannot be read. */
    public record RoadView(UUID voyageId, int shortBreaks, int mealBreaks, List<Leg> legs) { }
    /** The road between two towns, for a search without any voyage yet. */
    public record TownRoadView(String fromCity, String toCity, long metres, int seconds, String path) { }
    /**
     * {@code fromIndex} and {@code toIndex}: the reader's own section (the whole voyage for its driver). {@code position}:
     * the car, null when it may not be seen now. {@code stillSince}: the car has not moved since then (three minutes at
     * least). {@code reachedIndex}: the last stop whose town the car entered.
     */
    public record LiveView(UUID voyageId, int fromIndex, int toIndex, List<PersistentVoyageService.Stop> stops, Instant departedAt,
            Instant endedAt, Integer reachedIndex, GeoPoint position, Instant positionAt, Instant stillSince, int pausedSeconds,
            Instant serverTime) {
        @Override public String toString() { return "LiveView[REDACTED]"; }
    }

    /** The driver may leave this long before the time he announced: his passengers count on it. */
    static final Duration EARLY = Duration.ofMinutes(30);
    /** After the announced end, a voyage nobody closed is over. */
    static final Duration LATE = Duration.ofHours(12);
    /** The car cannot be noticed at a stop outside the list of towns: who gets off there sees it this long after the time planned. */
    static final Duration UNLISTED_LATE = Duration.ofHours(3);
    /** The car is seen this long in the passenger's town (time to reach the station), and no longer. */
    static final Duration IN_TOWN = Duration.ofMinutes(45);
    /** An older position says nothing useful any more. */
    static final Duration SEEN = Duration.ofMinutes(30);
    /** Without any position for this long, the last one is erased. */
    static final Duration FORGET = Duration.ofHours(2);
    /** Within this distance the car has not moved; from this duration on, it is a stop. */
    static final double STILL_METRES = 200;
    static final Duration STOP = Duration.ofMinutes(3);
    private static final Duration PACE = Duration.ofSeconds(3);

    private record Out<T>(T value, VoyageException.Code refusal) { }
    private record Live(Instant startedAt, Instant endedAt, GeoPoint position, Instant positionAt, GeoPoint still, Instant stillSince,
            int paused, Integer reached, Instant reachedAt) { }

    private final PersistentSessionService sessions;
    private final JdbcTemplate jdbc;
    private final VoyageRoads roads;
    private final ProfileCrypto crypto;
    private final Clock clock;
    private final String gate;

    public VoyageLiveService(PersistentSessionService sessions, JdbcTemplate jdbc, VoyageRoads roads, ProfileCrypto crypto, Clock clock) {
        this.sessions = Objects.requireNonNull(sessions);
        this.jdbc = Objects.requireNonNull(jdbc);
        this.roads = Objects.requireNonNull(roads);
        this.crypto = Objects.requireNonNull(crypto);
        this.clock = Objects.requireNonNull(clock);
        if (!sessions.usesDataSource(jdbc.getDataSource()) || !sessions.usesClock(clock)) {
            throw new IllegalArgumentException("VOYAGE_DEPENDENCIES_MISMATCH");
        }
        if (crypto.reusesSessionKey(sessions)) throw new IllegalArgumentException("VOYAGE_SESSION_KEY_REUSE");
        gate = sessions.identityGateHash();
    }

    // ---- The road, before the departure ----

    /** The road of a published voyage, from town to town, and the breaks its driver announced. */
    public RoadView road(char[] token, String client, UUID voyageId) {
        if (voyageId == null) throw invalid();
        record Listed(String account, int shortBreaks, int mealBreaks, List<PersistentVoyageService.Stop> stops) { }
        Listed listed = unwrap(sessions.withAuthenticatedSession(token, client, session -> {
            var rows = jdbc.query("SELECT short_breaks,meal_breaks FROM voyage WHERE gate_hash=? AND id=? AND state='published'",
                    (rs, n) -> new int[] { rs.getInt(1), rs.getInt(2) }, gate, voyageId.toString());
            if (rows.isEmpty()) return new Out<Listed>(null, VoyageException.Code.NOT_FOUND);
            return new Out<>(new Listed(session.accountId().toString(), rows.getFirst()[0], rows.getFirst()[1], stops(voyageId)), null);
        }));
        // Outside the transaction, as every maps call.
        return new RoadView(voyageId, listed.shortBreaks(), listed.mealBreaks(),
                legs(listed.account(), listed.stops().stream().map(PersistentVoyageService.Stop::place).toList()));
    }

    /** The legs between the stops whose town is known, in order; none at all when one of them has no road to show. */
    List<Leg> legs(String account, List<String> places) {
        List<Leg> legs = new ArrayList<>();
        int from = -1;
        String town = null;
        for (int i = 0; i < places.size(); i++) {
            String code = CameroonCities.code(places.get(i));
            if (CameroonCities.city(code) == null) continue; // a stop outside the list is simply passed on the way
            if (town != null && !town.equals(code)) {
                var road = roads.between(account, town, code);
                if (road.isEmpty()) return List.of();
                legs.add(new Leg(from, i, road.get().metres(), road.get().seconds(), road.get().path()));
            }
            if (town == null || !town.equals(code)) {
                town = code;
                from = i;
            }
        }
        return List.copyOf(legs);
    }

    /** The road between two towns of the list. */
    public TownRoadView townRoad(char[] token, String client, String fromCity, String toCity) {
        if (CameroonCities.city(fromCity) == null || CameroonCities.city(toCity) == null || fromCity.equals(toCity)) throw invalid();
        String account = sessions.withAuthenticatedSession(token, client, session -> session.accountId().toString());
        var road = roads.between(account, fromCity, toCity).orElseThrow(() -> new VoyageException(VoyageException.Code.NOT_FOUND));
        return new TownRoadView(fromCity, toCity, road.metres(), road.seconds(), road.path());
    }

    // ---- The voyage on the road ----

    /** The driver leaves; repeating it changes nothing, and an arrival touched by mistake is taken back. */
    public LiveView depart(char[] token, String client, UUID voyageId) {
        return owned(token, client, voyageId, (stops, now) -> {
            if (now.isBefore(stops.getFirst().plannedAt().minus(EARLY))) return VoyageException.Code.TOO_EARLY;
            if (now.isAfter(stops.getLast().plannedAt().plus(LATE))) return VoyageException.Code.DEPARTED;
            jdbc.update("INSERT INTO voyage_live (gate_hash,voyage_id,started_at) VALUES (?,?,?) ON DUPLICATE KEY UPDATE ended_at=NULL",
                    gate, voyageId.toString(), sql(now));
            return null;
        });
    }

    /** Where the car is now, by the server's clock. */
    public LiveView moved(char[] token, String client, UUID voyageId, GeoPoint at) {
        if (at == null) throw invalid();
        return owned(token, client, voyageId, (stops, now) -> {
            Live live = live(voyageId);
            if (live == null || live.endedAt() != null) return VoyageException.Code.NOT_ON_ROAD;
            if (live.positionAt() != null && now.isBefore(live.positionAt().plus(PACE))) return null;
            if (over(live, stops, now)) {
                end(voyageId, now);
                return VoyageException.Code.NOT_ON_ROAD;
            }
            boolean still = live.still() != null && CircleServiceArea.metres(live.still(), at) <= STILL_METRES;
            // A stop lasts until the last position received there: a phone without network is not a car that stands still.
            int paused = live.paused() + (still ? 0 : stopSeconds(live));
            Integer reached = reached(stops, live.reached(), at);
            Instant reachedAt = Objects.equals(reached, live.reached()) ? live.reachedAt() : now;
            jdbc.update("UPDATE voyage_live SET key_id=?,position_cipher=?,position_at=?,still_cipher=?,still_since=?,paused_seconds=?,"
                    + "reached_index=?,reached_at=? WHERE gate_hash=? AND voyage_id=?", crypto.keyId(), cipher(voyageId, at), sql(now),
                    cipher(voyageId, still ? live.still() : at), sql(still ? live.stillSince() : now), paused, reached,
                    reachedAt == null ? null : sql(reachedAt), gate, voyageId.toString());
            return null;
        });
    }

    /** The driver has arrived: the position is erased at once. Repeating it changes nothing. */
    public LiveView arrive(char[] token, String client, UUID voyageId) {
        return owned(token, client, voyageId, (stops, now) -> {
            Live live = live(voyageId);
            if (live == null) return VoyageException.Code.NOT_ON_ROAD;
            if (live.endedAt() == null) end(voyageId, now);
            return null;
        });
    }

    /** The driver reads his own voyage again (his page was closed, his phone restarted). */
    public LiveView mine(char[] token, String client, UUID voyageId) { return owned(token, client, voyageId, (stops, now) -> null); }

    /**
     * A passenger follows the voyage of his own paid seat, or of the seat he sits in. Any other reservation (someone
     * else's, unpaid, cancelled, absent) is answered as if it did not exist.
     */
    public LiveView follow(char[] token, String client, UUID reservationId) {
        if (reservationId == null) throw invalid();
        return unwrap(sessions.withAuthenticatedSession(token, client, session -> {
            record Seat(UUID voyage, int from, int to) { }
            var rows = jdbc.query("SELECT r.voyage_id,r.from_index,r.to_index FROM voyage_reservation r JOIN voyage v ON v.gate_hash=r.gate_hash "
                    + "AND v.id=r.voyage_id WHERE r.gate_hash=? AND r.id=? AND r.client_account_id=? AND r.state IN ('confirmed','boarded') "
                    + "AND v.state='published'", (rs, n) -> new Seat(UUID.fromString(rs.getString(1)), rs.getInt(2), rs.getInt(3)),
                    gate, reservationId.toString(), session.accountId().toString());
            if (rows.isEmpty()) return new Out<LiveView>(null, VoyageException.Code.NOT_FOUND);
            Seat seat = rows.getFirst();
            Instant now = session.serverTime();
            List<PersistentVoyageService.Stop> stops = stops(seat.voyage());
            Live live = live(seat.voyage());
            boolean seen = live != null && !over(live, stops, now) && !gotOff(live, stops, seat.to(), now);
            return new Out<>(view(seat.voyage(), seat.from(), seat.to(), stops, live, seen, now), null);
        }));
    }

    /** {@code disputeUntil}: the last moment to contest the payment of a seat, null when it cannot be contested. */
    public record DisputeDeadline(Instant disputeUntil) { }

    /**
     * Founder, 15 December 2026: a seat nobody settled counts as travelled a day after the arrival, and its passenger has 48
     * hours from then. The app knows only the planned boarding time: it asks here. Someone else's seat is not found.
     */
    public DisputeDeadline disputeDeadline(char[] token, String client, UUID reservationId) {
        if (reservationId == null) throw invalid();
        return unwrap(sessions.withAuthenticatedSession(token, client, session -> {
            var rows = jdbc.query("SELECT state,boarded_at FROM voyage_reservation WHERE gate_hash=? AND id=? AND client_account_id=?",
                    (rs, n) -> new DisputeDeadline("boarded".equals(rs.getString(1))
                            ? instant(rs.getObject(2, LocalDateTime.class)).plus(com.waka.mobility.incident.DisputeWindow.VOYAGE) : null),
                    gate, reservationId.toString(), session.accountId().toString());
            return rows.isEmpty() ? new Out<DisputeDeadline>(null, VoyageException.Code.NOT_FOUND) : new Out<>(rows.getFirst(), null);
        }));
    }

    /** Erases the positions nobody needs any more; returns how many. Run every few minutes. */
    public int sweep() {
        Instant now = clock.instant();
        LocalDateTime old = sql(now.minus(FORGET));
        // Read without any lock, then one row at a time by its key: a driver's phone locks the voyage, then its position,
        // and an update joining both tables would take them the other way round.
        int erased = 0;
        for (String id : jdbc.queryForList("SELECT voyage_id FROM voyage_live WHERE gate_hash=? AND position_at<?", String.class, gate, old)) {
            erased += jdbc.update("UPDATE voyage_live SET position_cipher=NULL,position_at=NULL,still_cipher=NULL,still_since=NULL "
                    + "WHERE gate_hash=? AND voyage_id=? AND position_at<?", gate, id, old);
        }
        for (String id : jdbc.queryForList("SELECT l.voyage_id FROM voyage_live l JOIN voyage v ON v.gate_hash=l.gate_hash AND v.id=l.voyage_id "
                + "WHERE l.gate_hash=? AND l.ended_at IS NULL AND (v.state<>'published' OR NOT EXISTS (SELECT 1 FROM voyage_stop s "
                + "WHERE s.gate_hash=l.gate_hash AND s.voyage_id=l.voyage_id AND s.planned_at>?))", String.class, gate, sql(now.minus(LATE)))) {
            end(UUID.fromString(id), now);
            erased++;
        }
        return erased;
    }

    // ---- Rules, without database ----

    private static int stopSeconds(Live live) {
        if (live.stillSince() == null || live.positionAt() == null) return 0;
        Duration stood = Duration.between(live.stillSince(), live.positionAt());
        return stood.compareTo(STOP) < 0 ? 0 : Math.toIntExact(Math.min(stood.toSeconds(), 86_400));
    }

    /** The farthest stop whose town the car has entered; it never goes back. */
    static Integer reached(List<PersistentVoyageService.Stop> stops, Integer before, GeoPoint at) {
        String town = CameroonCities.nearest(at.latitude().doubleValue(), at.longitude().doubleValue());
        if (town == null || CameroonCities.city(town) == null) return before;
        // Still in the town of the last stop: a return trip ends there too, but not yet.
        boolean waiting = before != null && town.equals(CameroonCities.code(stops.get(before).place()));
        for (int i = before == null ? 0 : before + 1; i < stops.size(); i++) {
            if (town.equals(CameroonCities.code(stops.get(i).place()))) return i;
            if (waiting) return before;
        }
        return before;
    }

    /**
     * The car has left this boarding stop: a paid seat there is no longer cancelled. The first stop is left at the departure.
     * A later one is left at its planned time (sooner by as much as the car left early, {@link #EARLY} at most), or before it
     * once the car has entered its town; but never more than 3 hours before, while cancelling still costs less than an
     * absence: neither a false position nor a voyage ended too soon takes that from a passenger. The planned time counts
     * alone for a town the car's phone did not tell (location off, place outside the list, town passed twice).
     */
    static boolean gone(Integer reached, int from, Instant plannedAt, Duration early, Instant now) {
        return from == 0 || !now.isBefore(early.isNegative() ? plannedAt : plannedAt.minus(early))
                || reached != null && reached >= from && now.isAfter(plannedAt.minus(VoyageRules.REDUCED_FEE));
    }

    /** {@link #gone} from the database, false before the departure. */
    public static boolean gone(JdbcTemplate jdbc, String gate, String voyageId, int from, Instant now) {
        return onRoad(jdbc, gate, voyageId, from, now).stream().anyMatch(Road::gone);
    }

    /** No seat is sold any more from this stop: the car has left it, or the driver has ended his voyage. */
    public static boolean closed(JdbcTemplate jdbc, String gate, String voyageId, int from, Instant now) {
        return onRoad(jdbc, gate, voyageId, from, now).stream().anyMatch(r -> r.gone() || r.ended());
    }

    /** The driver has started this voyage, whenever: a locking read too, behind the lock of the voyage row. */
    static boolean started(JdbcTemplate jdbc, String gate, String voyageId) {
        return !jdbc.query("SELECT voyage_id FROM voyage_live WHERE gate_hash=? AND voyage_id=? FOR SHARE", (rs, n) -> rs.getString(1),
                gate, voyageId).isEmpty();
    }

    private record Road(boolean gone, boolean ended) { }
    /** A locking read: behind the lock of the voyage row it sees a departure committed just now, whatever the caller's isolation. */
    private static List<Road> onRoad(JdbcTemplate jdbc, String gate, String voyageId, int from, Instant now) {
        return jdbc.query("SELECT l.reached_index,s.planned_at,f.planned_at,l.started_at,l.ended_at FROM voyage_live l JOIN voyage_stop s "
                + "ON s.gate_hash=l.gate_hash AND s.voyage_id=l.voyage_id AND s.stop_index=? JOIN voyage_stop f ON f.gate_hash=l.gate_hash "
                + "AND f.voyage_id=l.voyage_id AND f.stop_index=0 WHERE l.gate_hash=? AND l.voyage_id=? FOR SHARE OF l",
                (rs, n) -> new Road(gone((Integer) rs.getObject(1), from, instant(rs.getObject(2, LocalDateTime.class)),
                        Duration.between(instant(rs.getObject(4, LocalDateTime.class)), instant(rs.getObject(3, LocalDateTime.class))), now),
                        rs.getObject(5) != null), from, gate, voyageId);
    }

    /** Over for everyone: closed, at the last stop for a while, or long after the announced end. */
    private static boolean over(Live live, List<PersistentVoyageService.Stop> stops, Instant now) {
        return live.endedAt() != null || gotOff(live, stops, stops.size() - 1, now);
    }

    /** This passenger is no longer on board: the car went past his stop, or has been in his town for a while. */
    private static boolean gotOff(Live live, List<PersistentVoyageService.Stop> stops, int to, Instant now) {
        // The last stop keeps the long delay: the driver himself ends the voyage there.
        boolean noticed = to == stops.size() - 1 || CameroonCities.city(CameroonCities.code(stops.get(to).place())) != null;
        if (now.isAfter(stops.get(to).plannedAt().plus(noticed ? LATE : UNLISTED_LATE))) return true;
        if (live.reached() == null || live.reached() < to) return false;
        return live.reached() > to || now.isAfter(live.reachedAt().plus(IN_TOWN));
    }

    // ---- Reading and writing ----

    private interface Step { VoyageException.Code run(List<PersistentVoyageService.Stop> stops, Instant now); }

    /** The caller's own published voyage, locked; another driver's is indistinguishable from an unknown one. */
    private LiveView owned(char[] token, String client, UUID voyageId, Step step) {
        if (voyageId == null) throw invalid();
        return unwrap(sessions.withAuthenticatedSession(token, client, session -> {
            if (jdbc.query("SELECT id FROM voyage WHERE gate_hash=? AND id=? AND driver_account_id=? AND state='published' FOR UPDATE",
                    (rs, n) -> rs.getString(1), gate, voyageId.toString(), session.accountId().toString()).isEmpty()) {
                return new Out<LiveView>(null, VoyageException.Code.NOT_FOUND);
            }
            Instant now = session.serverTime().truncatedTo(ChronoUnit.MICROS);
            List<PersistentVoyageService.Stop> stops = stops(voyageId);
            VoyageException.Code refusal = step.run(stops, now);
            if (refusal != null) return new Out<LiveView>(null, refusal);
            return new Out<>(view(voyageId, 0, stops.size() - 1, stops, live(voyageId), true, now), null);
        }));
    }

    private LiveView view(UUID voyage, int from, int to, List<PersistentVoyageService.Stop> stops, Live live, boolean seen, Instant now) {
        if (live == null) return new LiveView(voyage, from, to, stops, null, null, null, null, null, null, 0, now);
        boolean fresh = seen && live.position() != null && live.positionAt().plus(SEEN).isAfter(now);
        boolean stopped = fresh && live.stillSince() != null && !live.stillSince().plus(STOP).isAfter(live.positionAt());
        // Past the passenger's own stop, where the car goes next is nobody's business but the driver's.
        Integer reached = live.reached() == null ? null : Integer.valueOf(Math.min(live.reached(), to));
        return new LiveView(voyage, from, to, stops, live.startedAt(), live.endedAt(), reached, fresh ? live.position() : null,
                fresh ? live.positionAt() : null, stopped ? live.stillSince() : null, live.paused(), now);
    }

    private void end(UUID voyageId, Instant now) {
        jdbc.update("UPDATE voyage_live SET ended_at=?,position_cipher=NULL,position_at=NULL,still_cipher=NULL,still_since=NULL "
                + "WHERE gate_hash=? AND voyage_id=?", sql(now), gate, voyageId.toString());
    }

    private Live live(UUID voyageId) {
        return jdbc.query("SELECT started_at,ended_at,key_id,position_cipher,position_at,still_cipher,still_since,paused_seconds,"
                + "reached_index,reached_at FROM voyage_live WHERE gate_hash=? AND voyage_id=?", (rs, n) -> new Live(
                        instant(rs.getObject(1, LocalDateTime.class)), instant(rs.getObject(2, LocalDateTime.class)),
                        point(voyageId, rs.getString(3), rs.getBytes(4)), instant(rs.getObject(5, LocalDateTime.class)),
                        point(voyageId, rs.getString(3), rs.getBytes(6)), instant(rs.getObject(7, LocalDateTime.class)),
                        rs.getInt(8), (Integer) rs.getObject(9), instant(rs.getObject(10, LocalDateTime.class))),
                gate, voyageId.toString()).stream().findFirst().orElse(null);
    }

    private List<PersistentVoyageService.Stop> stops(UUID voyageId) {
        return List.copyOf(jdbc.query("SELECT place,planned_at FROM voyage_stop WHERE gate_hash=? AND voyage_id=? ORDER BY stop_index",
                (rs, n) -> new PersistentVoyageService.Stop(rs.getString(1), instant(rs.getObject(2, LocalDateTime.class))), gate, voyageId.toString()));
    }

    private byte[] cipher(UUID voyageId, GeoPoint at) {
        return crypto.encrypt(at.canonical().getBytes(StandardCharsets.US_ASCII), aad(voyageId, crypto.keyId()));
    }
    private GeoPoint point(UUID voyageId, String keyId, byte[] cipher) {
        if (cipher == null) return null;
        if (!crypto.keyId().equals(keyId)) throw new VoyageException(VoyageException.Code.SERVICE_UNAVAILABLE);
        String[] parts = new String(crypto.decrypt(cipher, aad(voyageId, keyId)), StandardCharsets.US_ASCII).split(",");
        return new GeoPoint(new BigDecimal(parts[0]), new BigDecimal(parts[1]));
    }
    private byte[] aad(UUID voyageId, String keyId) { return ProfileCrypto.aad("waka-voyage-position-v1", gate, voyageId.toString(), keyId); }

    private static VoyageException invalid() { return new VoyageException(VoyageException.Code.INVALID_REQUEST); }
    private static <T> T unwrap(Out<T> out) {
        if (out.refusal != null) throw new VoyageException(out.refusal);
        return out.value;
    }
    private static LocalDateTime sql(Instant value) { return LocalDateTime.ofInstant(value, ZoneOffset.UTC); }
    private static Instant instant(LocalDateTime value) { return value == null ? null : value.toInstant(ZoneOffset.UTC); }
    @Override public String toString() { return "VoyageLiveService[REDACTED]"; }
}
