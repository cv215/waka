package com.waka.mobility.voyage;

import com.waka.geo.CircleServiceArea;
import com.waka.geo.GeoPoint;
import com.waka.identity.admin.CameroonCities;
import com.waka.identity.profile.ProfileCrypto;
import com.waka.identity.session.PersistentSessionService;
import com.waka.notifications.ClientAlerts;
import java.math.BigDecimal;
import java.nio.charset.StandardCharsets;
import java.time.Clock;
import java.time.Duration;
import java.time.Instant;
import java.time.LocalDateTime;
import java.time.ZoneOffset;
import java.time.temporal.ChronoUnit;
import java.util.ArrayList;
import java.util.LinkedHashMap;
import java.util.List;
import java.util.Objects;
import java.util.UUID;
import java.util.function.Consumer;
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
     * least). {@code reachedIndex}: the last stop whose town the car entered. {@code timings}: one per stop, in order.
     */
    public record LiveView(UUID voyageId, int fromIndex, int toIndex, List<PersistentVoyageService.Stop> stops, Instant departedAt,
            Instant endedAt, Integer reachedIndex, GeoPoint position, Instant positionAt, Instant stillSince, int pausedSeconds,
            Instant serverTime, List<StopTiming> timings) {
        @Override public String toString() { return "LiveView[REDACTED]"; }
    }
    /**
     * Founder, 22 December 2026 (« un système qui fait dire au chauffeur quand il quitte et quand il arrive effectivement à une
     * escale »): when the car should reach a stop and leave it ({@code arrivesAt}, {@code leavesAt}, the stopover between
     * them), when its driver said it did ({@code arrivedAt}, {@code leftAt}: the departure for the first stop), and the times
     * expected now. A voyage published before has no stopover: its typed time, twice.
     */
    public record StopTiming(Instant arrivesAt, Instant leavesAt, int waitMinutes, Instant arrivedAt, Instant leftAt,
            Instant expectedArrival, Instant expectedLeave) { }
    /** A stop as kept: {@code point} null for a place the driver typed, {@code radius} the metres around it that count as there. */
    record Row(PersistentVoyageService.Stop stop, String placeId, GeoPoint point, double radius, Instant arrives, int waitMinutes,
            Instant arrivedAt, Instant leftAt) {
        Instant leaves() { return stop.plannedAt(); }
    }

    /** Within these metres of a stop of the list, the car is there: a town, a village (decision of 22 December 2026). */
    static final double TOWN_METRES = 3_000, VILLAGE_METRES = 1_500;
    /** From this delay on, leaving a stopover tells the passengers still to arrive (once per stopover). */
    static final Duration TOLD_LATE = Duration.ofMinutes(15);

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
    private volatile VoyagePlaces places;
    private volatile ClientAlerts alerts;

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

    /** Founder, 22 December 2026: the list of places, for the size of a stop and the name its passengers are told. */
    public void usePlaces(VoyagePlaces places) { this.places = places; }
    /** Founder, 22 December 2026: the passengers told of a stopover and of a delay; none when not assembled. */
    public void useAlerts(ClientAlerts alerts) { this.alerts = alerts; }

    // ---- The road, before the departure ----

    /** The road of a published voyage, from town to town, and the breaks its driver announced. */
    public RoadView road(char[] token, String client, UUID voyageId) {
        if (voyageId == null) throw invalid();
        record Listed(String account, int shortBreaks, int mealBreaks, List<PersistentVoyageService.Stop> stops) { }
        Listed listed = unwrap(sessions.withAuthenticatedRead(token, client, session -> {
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
        String account = sessions.withAuthenticatedRead(token, client, session -> session.accountId().toString());
        var road = roads.between(account, fromCity, toCity).orElseThrow(() -> new VoyageException(VoyageException.Code.NOT_FOUND));
        return new TownRoadView(fromCity, toCity, road.metres(), road.seconds(), road.path());
    }

    // ---- The voyage on the road ----

    /** The driver leaves; repeating it changes nothing, and an arrival touched by mistake is taken back. */
    public LiveView depart(char[] token, String client, UUID voyageId) {
        return owned(token, client, voyageId, (rows, now) -> {
            if (now.isBefore(rows.getFirst().leaves().minus(EARLY))) return VoyageException.Code.TOO_EARLY;
            if (now.isAfter(rows.getLast().leaves().plus(LATE))) return VoyageException.Code.DEPARTED;
            Live before = live(voyageId);
            jdbc.update("INSERT INTO voyage_live (gate_hash,voyage_id,started_at) VALUES (?,?,?) ON DUPLICATE KEY UPDATE ended_at=NULL",
                    gate, voyageId.toString(), sql(now));
            // The arrival taken back: the money of those still on board waits again (a stopover really reached stays reached).
            if (before != null && before.endedAt() != null) {
                jdbc.update("UPDATE voyage_reservation r JOIN voyage_stop t ON t.gate_hash=r.gate_hash AND t.voyage_id=r.voyage_id "
                        + "AND t.stop_index=r.to_index SET r.arrival_declared_at=NULL,r.arrival_due_at=NULL,r.arrival_asked_at=NULL WHERE r.gate_hash=? AND r.voyage_id=? "
                        + "AND r.state='boarded' AND r.ended_at IS NULL AND t.arrived_at IS NULL", gate, voyageId.toString());
            }
            return null;
        });
    }

    /** Where the car is now, by the server's clock. */
    public LiveView moved(char[] token, String client, UUID voyageId, GeoPoint at) {
        if (at == null) throw invalid();
        List<Consumer<ClientAlerts>> news = new ArrayList<>();
        try {
            return moved(token, client, voyageId, at, news);
        } finally { tell(news); }
    }
    private LiveView moved(char[] token, String client, UUID voyageId, GeoPoint at, List<Consumer<ClientAlerts>> news) {
        return owned(token, client, voyageId, (rows, now) -> {
            news.clear(); // a transaction tried again starts afresh
            Live live = live(voyageId);
            if (live == null || live.endedAt() != null) return VoyageException.Code.NOT_ON_ROAD;
            if (live.positionAt() != null && now.isBefore(live.positionAt().plus(PACE))) return null;
            if (over(live, rows, now)) {
                end(voyageId, now);
                // The driver forgot « Je suis arrivé », but his car was seen: his passengers are asked all the same.
                if (live.reached() != null) declared(voyageId, rows, live, live.reached(), now, news);
                return VoyageException.Code.NOT_ON_ROAD;
            }
            boolean still = live.still() != null && CircleServiceArea.metres(live.still(), at) <= STILL_METRES;
            // A stop lasts until the last position received there: a phone without network is not a car that stands still.
            int paused = live.paused() + (still ? 0 : stopSeconds(live));
            Integer reached = reached(rows, live.reached(), at);
            Instant reachedAt = Objects.equals(reached, live.reached()) ? live.reachedAt() : now;
            jdbc.update("UPDATE voyage_live SET key_id=?,position_cipher=?,position_at=?,still_cipher=?,still_since=?,paused_seconds=?,"
                    + "reached_index=?,reached_at=? WHERE gate_hash=? AND voyage_id=?", crypto.keyId(), cipher(voyageId, at), sql(now),
                    cipher(voyageId, still ? live.still() : at), sql(still ? live.stillSince() : now), paused, reached,
                    reachedAt == null ? null : sql(reachedAt), gate, voyageId.toString());
            waited(voyageId, rows, at, now);
            return null;
        });
    }

    /** After this long, a stop's proof is made or never will be ({@link VoyagePresence}). */
    private static final Duration PRESENCE_WATCHED = Duration.ofHours(2);
    /**
     * Audit of 21 December 2026: where the car waits for its passengers, stop by stop (never the last one: nobody boards
     * there). Only from when to when is kept, never the position: it proves an absence once the positions are erased.
     */
    private void waited(UUID voyageId, List<Row> rows, GeoPoint at, Instant now) {
        record Seen(int index, Instant planned, VoyagePresence presence) { }
        for (Seen stop : jdbc.query("SELECT stop_index,planned_at,waited_from,waited_until FROM voyage_stop WHERE gate_hash=? AND voyage_id=? "
                + "AND stop_index<? AND planned_at BETWEEN ? AND ?", (rs, n) -> new Seen(rs.getInt(1), instant(rs.getObject(2, LocalDateTime.class)),
                        new VoyagePresence(instant(rs.getObject(3, LocalDateTime.class)), instant(rs.getObject(4, LocalDateTime.class)))),
                gate, voyageId.toString(), rows.size() - 1, sql(now.minus(PRESENCE_WATCHED)), sql(now.plus(VoyagePresence.SOONEST)))) {
            VoyagePresence after = stop.presence().seen(zone(rows, at).test(stop.index()), stop.planned(), now);
            if (after.equals(stop.presence())) continue;
            jdbc.update("UPDATE voyage_stop SET waited_from=?,waited_until=? WHERE gate_hash=? AND voyage_id=? AND stop_index=?",
                    after.from() == null ? null : sql(after.from()), after.until() == null ? null : sql(after.until()), gate, voyageId.toString(),
                    stop.index());
        }
    }

    /**
     * The driver has arrived: the position is erased at once, and every passenger still on board is asked whether he has
     * arrived ({@link #declared}). Repeating it changes nothing.
     */
    public LiveView arrive(char[] token, String client, UUID voyageId) {
        List<Consumer<ClientAlerts>> news = new ArrayList<>();
        LiveView view = owned(token, client, voyageId, (rows, now) -> {
            news.clear();
            Live live = live(voyageId);
            if (live == null) return VoyageException.Code.NOT_ON_ROAD;
            if (live.endedAt() == null) end(voyageId, now);
            // Ended by itself, or a code typed after the arrival: those not asked yet are.
            declared(voyageId, rows, live, rows.size() - 1, now, news);
            return null;
        });
        tell(news);
        return view;
    }

    /**
     * Founder, 22 December 2026 (« Après 4 heures »): the driver says the car is at stop {@code index}. The passengers on board
     * who get off there or before have {@link VoyageRules#SILENCE} to answer; then the driver is paid by himself. Those hours
     * never start before the planned time, unless the car was seen at that stop after half of the planned journey at least: an
     * arrival declared as the car leaves, or a false position, pays nobody sooner. The phone rings then too: asked before, it is
     * {@link #ask} that does. A voyage started after the planned arrival is never paid by itself (« L'assistance décide »): no
     * hours, only the question.
     */
    private void declared(UUID voyageId, List<Row> rows, Live live, int index, Instant now, List<Consumer<ClientAlerts>> news) {
        record Seat(String id, String client, int to) { }
        for (Seat seat : jdbc.query("SELECT id,client_account_id,to_index FROM voyage_reservation WHERE gate_hash=? AND voyage_id=? AND to_index<=? "
                + "AND state='boarded' AND ended_at IS NULL AND arrival_declared_at IS NULL ORDER BY id",
                (rs, n) -> new Seat(rs.getString(1), rs.getString(2), rs.getInt(3)), gate, voyageId.toString(), index)) {
            Instant planned = rows.get(seat.to()).arrives();
            if (!live.startedAt().isBefore(rows.get(seat.to()).leaves())) continue;
            Duration journey = Duration.between(rows.getFirst().leaves(), planned), driven = Duration.between(live.startedAt(), now);
            boolean seen = live.reached() != null && live.reached() >= seat.to() && driven.multipliedBy(2).compareTo(journey) >= 0;
            boolean there = seen || !now.isBefore(planned);
            Instant due = (there ? now : planned).plus(VoyageRules.SILENCE);
            if (jdbc.update("UPDATE voyage_reservation SET arrival_declared_at=?,arrival_due_at=?,arrival_asked_at=? WHERE gate_hash=? AND id=? "
                    + "AND state='boarded' AND ended_at IS NULL AND arrival_declared_at IS NULL", sql(now), sql(due), there ? sql(now) : null,
                    gate, seat.id()) != 1 || !there) continue;
            UUID who = UUID.fromString(seat.client());
            news.add(phones -> phones.voyageArrived(who, due));
        }
    }

    /**
     * « Es-tu bien arrivé ? » on the phone of each passenger on board not asked yet, once: his arrival was declared too soon and
     * its planned time has come, or his voyage is over and nobody said where the car was. Run every few minutes.
     */
    private int ask(Instant now) {
        record Seat(String id, String client, Instant due) { }
        int asked = 0;
        for (Seat seat : jdbc.query("SELECT r.id,r.client_account_id,r.arrival_due_at FROM voyage_reservation r JOIN voyage v ON v.gate_hash=r.gate_hash "
                + "AND v.id=r.voyage_id JOIN voyage_stop t ON t.gate_hash=r.gate_hash AND t.voyage_id=r.voyage_id AND t.stop_index=r.to_index "
                + "JOIN voyage_live l ON l.gate_hash=r.gate_hash AND l.voyage_id=r.voyage_id WHERE r.gate_hash=? AND r.state='boarded' AND r.ended_at IS NULL "
                + "AND r.arrival_asked_at IS NULL AND v.state='published' AND (r.arrival_declared_at IS NOT NULL OR l.ended_at IS NOT NULL) "
                + "AND COALESCE(t.arrives_at,t.planned_at)<=? ORDER BY r.id LIMIT 500",
                (rs, n) -> new Seat(rs.getString(1), rs.getString(2), instant(rs.getObject(3, LocalDateTime.class))), gate, sql(now))) {
            if (jdbc.update("UPDATE voyage_reservation SET arrival_asked_at=? WHERE gate_hash=? AND id=? AND state='boarded' AND ended_at IS NULL "
                    + "AND arrival_asked_at IS NULL", sql(now), gate, seat.id()) != 1) continue;
            tell(List.of(phones -> phones.voyageArrived(UUID.fromString(seat.client()), seat.due())));
            asked++;
        }
        return asked;
    }

    /**
     * Founder, 22 December 2026: the driver says he has reached a stopover (neither the departure nor the arrival). Only on
     * the road; the first tap is kept. The paid passengers who board there are told when the car leaves again; those on board
     * who get off there are asked whether they have arrived ({@link #declared}). Every other money rule keeps the planned
     * times (decision of 22 December 2026).
     */
    public LiveView stopArrived(char[] token, String client, UUID voyageId, int index) { return stopover(token, client, voyageId, index, false); }

    /**
     * The driver says he leaves a stopover (and so that he had reached it, if he did not say so). The first tap is kept.
     * Left 15 minutes late or more, the passengers still to arrive are told when, once per stopover.
     */
    public LiveView stopLeft(char[] token, String client, UUID voyageId, int index) { return stopover(token, client, voyageId, index, true); }

    private LiveView stopover(char[] token, String client, UUID voyageId, int index, boolean leaving) {
        List<Consumer<ClientAlerts>> news = new ArrayList<>();
        LiveView view = owned(token, client, voyageId, (rows, now) -> {
            news.clear(); // a transaction tried again starts afresh
            if (index <= 0 || index >= rows.size() - 1) return VoyageException.Code.INVALID_REQUEST;
            Live live = live(voyageId);
            if (live == null || live.endedAt() != null) return VoyageException.Code.NOT_ON_ROAD;
            // A stopover the car has gone past (it entered a stop further on, or the driver spoke at a later stopover) is
            // over: said now, it would only tell the passengers something untrue (final review, 22 December 2026).
            if (live.reached() != null && live.reached() > index) return null;
            for (int later = index + 1; later < rows.size() - 1; later++) if (rows.get(later).arrivedAt() != null) return null;
            String id = voyageId.toString();
            if (!leaving) {
                if (jdbc.update("UPDATE voyage_stop SET arrived_at=? WHERE gate_hash=? AND voyage_id=? AND stop_index=? AND arrived_at IS NULL",
                        sql(now), gate, id, index) != 1) return null;
                declared(voyageId, rows, live, index, now, news);
                Instant leaves = timings(rows(voyageId), live.startedAt(), rows.size() - 1).get(index).expectedLeave();
                String place = name(rows.get(index));
                for (String passenger : jdbc.queryForList("SELECT DISTINCT client_account_id FROM voyage_reservation WHERE gate_hash=? "
                        + "AND voyage_id=? AND from_index=? AND state='confirmed'", String.class, gate, id, index)) {
                    UUID who = UUID.fromString(passenger);
                    news.add(phones -> phones.voyageAtStop(who, place, leaves));
                }
                return null;
            }
            if (jdbc.update("UPDATE voyage_stop SET arrived_at=COALESCE(arrived_at,?),left_at=? WHERE gate_hash=? AND voyage_id=? "
                    + "AND stop_index=? AND left_at IS NULL", sql(now), sql(now), gate, id, index) != 1) return null;
            declared(voyageId, rows, live, index, now, news);
            long late = Duration.between(rows.get(index).leaves(), now).toSeconds();
            if (late < TOLD_LATE.toSeconds() || jdbc.update("INSERT INTO voyage_late_notice (gate_hash,voyage_id,stop_index,sent_at) "
                    + "VALUES (?,?,?,?) ON DUPLICATE KEY UPDATE stop_index=stop_index", gate, id, index, sql(now)) != 1) return null;
            List<StopTiming> timings = timings(rows(voyageId), live.startedAt(), rows.size() - 1);
            int minutes = Math.toIntExact((late + 30) / 60);
            var told = new LinkedHashMap<String, Integer>();
            jdbc.query("SELECT client_account_id,to_index FROM voyage_reservation WHERE gate_hash=? AND voyage_id=? AND to_index>? "
                    + "AND state IN ('confirmed','boarded') ORDER BY to_index", rs -> {
                        told.put(rs.getString(1) + ">" + rs.getInt(2), rs.getInt(2));
                    }, gate, id, index);
            told.forEach((key, to) -> {
                UUID who = UUID.fromString(key.substring(0, key.indexOf('>')));
                String place = name(rows.get(to));
                Instant expected = timings.get(to).expectedArrival();
                news.add(phones -> phones.voyageLate(who, place, minutes, expected));
            });
            return null;
        });
        tell(news);
        return view;
    }

    /** Outside every transaction; an alert never stops the voyage. */
    private void tell(List<Consumer<ClientAlerts>> news) {
        ClientAlerts phones = alerts;
        if (phones == null) return;
        for (var one : news) {
            try { one.accept(phones); } catch (RuntimeException ignored) { /* one phone never stops the others */ }
        }
    }

    /** The name of the list a stop was chosen from, the only words of a stop a lock screen may show; null for a typed place. */
    private String name(Row row) {
        VoyagePlaces list = places;
        if (row.placeId() == null || list == null) return null;
        return list.byId(row.placeId()).map(VoyagePlaces.Place::name).orElse(null);
    }

    /** The driver reads his own voyage again (his page was closed, his phone restarted). */
    public LiveView mine(char[] token, String client, UUID voyageId) { return owned(token, client, voyageId, (rows, now) -> null); }

    /**
     * A passenger follows the voyage of his own paid seat, or of the seat he sits in. Any other reservation (someone
     * else's, unpaid, cancelled, absent) is answered as if it did not exist.
     */
    public LiveView follow(char[] token, String client, UUID reservationId) {
        if (reservationId == null) throw invalid();
        return unwrap(sessions.withAuthenticatedRead(token, client, session -> {
            record Seat(UUID voyage, int from, int to) { }
            var rows = jdbc.query("SELECT r.voyage_id,r.from_index,r.to_index FROM voyage_reservation r JOIN voyage v ON v.gate_hash=r.gate_hash "
                    + "AND v.id=r.voyage_id WHERE r.gate_hash=? AND r.id=? AND r.client_account_id=? AND r.state IN ('confirmed','boarded') "
                    + "AND v.state='published'", (rs, n) -> new Seat(UUID.fromString(rs.getString(1)), rs.getInt(2), rs.getInt(3)),
                    gate, reservationId.toString(), session.accountId().toString());
            if (rows.isEmpty()) return new Out<LiveView>(null, VoyageException.Code.NOT_FOUND);
            Seat seat = rows.getFirst();
            Instant now = session.serverTime();
            List<Row> stops = rows(seat.voyage());
            Live live = live(seat.voyage());
            boolean seen = live != null && !over(live, stops, now) && !gotOff(live, stops, seat.to(), now);
            return new Out<>(view(seat.voyage(), seat.from(), seat.to(), stops, live, seen, now), null);
        }));
    }

    /** {@code disputeUntil}: the last moment to contest the payment of a seat, null when it cannot be contested. */
    public record DisputeDeadline(Instant disputeUntil) { }

    /**
     * Founder, 15 December 2026: a seat nobody settled counts as travelled a day after the arrival, and its passenger has 48
     * hours from then. The app knows only the planned boarding time: it asks here. Someone else's seat is not found. Audit of
     * 21 December 2026: a passenger declared absent has the same 48 hours, from the moment he was. While the money of a seat
     * on board waits (22 December 2026), it can always be contested: 48 hours from now.
     */
    public DisputeDeadline disputeDeadline(char[] token, String client, UUID reservationId) {
        if (reservationId == null) throw invalid();
        return unwrap(sessions.withAuthenticatedRead(token, client, session -> {
            var rows = jdbc.query("SELECT CASE state WHEN 'boarded' THEN COALESCE(ended_at,?) WHEN 'no_show' THEN ended_at END FROM voyage_reservation "
                    + "WHERE gate_hash=? AND id=? AND client_account_id=?", (rs, n) -> {
                        Instant since = instant(rs.getObject(1, LocalDateTime.class));
                        return new DisputeDeadline(since == null ? null : since.plus(com.waka.mobility.incident.DisputeWindow.VOYAGE));
                    },
                    sql(session.serverTime()), gate, reservationId.toString(), session.accountId().toString());
            return rows.isEmpty() ? new Out<DisputeDeadline>(null, VoyageException.Code.NOT_FOUND) : new Out<>(rows.getFirst(), null);
        }));
    }

    /**
     * Erases the positions nobody needs any more; returns how many. The passengers of a voyage that ends so, seen at their
     * stop, are asked whether they have arrived. Run every few minutes.
     */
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
            UUID voyage = UUID.fromString(id);
            Live live = live(voyage);
            end(voyage, now);
            erased++;
            if (live == null || live.reached() == null || !"published".equals(jdbc.queryForObject("SELECT state FROM voyage WHERE gate_hash=? AND id=?",
                    String.class, gate, id))) continue;
            List<Consumer<ClientAlerts>> news = new ArrayList<>();
            declared(voyage, rows(voyage), live, live.reached(), now, news);
            tell(news);
        }
        ask(now);
        return erased;
    }

    // ---- Rules, without database ----

    private static int stopSeconds(Live live) {
        if (live.stillSince() == null || live.positionAt() == null) return 0;
        Duration stood = Duration.between(live.stillSince(), live.positionAt());
        return stood.compareTo(STOP) < 0 ? 0 : Math.toIntExact(Math.min(stood.toSeconds(), 86_400));
    }

    /**
     * The farthest stop the car has entered; it never goes back. A stop chosen in the list is entered within
     * {@link #TOWN_METRES} of a town or {@link #VILLAGE_METRES} of a village, and a town of the list that is one of the 27
     * anywhere in its radius, as a typed one (final review, 22 December 2026: a coach station far from the centre); a typed
     * one by the town of the 27 it names.
     */
    static Integer reached(List<Row> rows, Integer before, GeoPoint at) {
        java.util.function.IntPredicate in = zone(rows, at);
        // Still at the last stop: a return trip ends there too, but not yet.
        boolean waiting = before != null && in.test(before);
        for (int i = before == null ? 0 : before + 1; i < rows.size(); i++) {
            if (in.test(i)) return i;
            if (waiting) return before;
        }
        return before;
    }

    /** Whether the point is in the zone of a stop, by its index: the rule of {@link #reached}. */
    static java.util.function.IntPredicate zone(List<Row> rows, GeoPoint at) {
        String nearest = CameroonCities.nearest(at.latitude().doubleValue(), at.longitude().doubleValue());
        String town = nearest == null || CameroonCities.city(nearest) == null ? null : nearest;
        return i -> {
            Row row = rows.get(i);
            boolean named = town != null && town.equals(CameroonCities.code(row.stop().place()));
            if (row.point() != null) return CircleServiceArea.metres(row.point(), at) <= row.radius() || row.radius() >= TOWN_METRES && named;
            return named;
        };
    }

    /**
     * Founder, 22 December 2026: the times of each stop, planned and expected. The delay is that of the last thing really
     * done (the departure, then a stopover reached or left) against its planned time, never below zero; every time after
     * it moves by as much. What the driver did after the reader's own stop {@code upTo} is neither shown nor counted.
     */
    static List<StopTiming> timings(List<Row> rows, Instant startedAt, int upTo) {
        long delay = 0;
        int last = -1;
        if (startedAt != null) {
            delay = late(startedAt, rows.getFirst().leaves());
            last = 0;
        }
        for (int i = 1; i <= upTo && i < rows.size(); i++) {
            Row row = rows.get(i);
            if (row.leftAt() != null) {
                delay = late(row.leftAt(), row.leaves());
                last = i;
            } else if (row.arrivedAt() != null) {
                delay = late(row.arrivedAt(), row.arrives());
                last = i;
            }
        }
        List<StopTiming> timings = new ArrayList<>();
        for (int i = 0; i < rows.size(); i++) {
            Row row = rows.get(i);
            boolean shown = i <= upTo;
            Instant arrived = shown ? row.arrivedAt() : null, left = i == 0 ? startedAt : shown ? row.leftAt() : null;
            Instant expectedArrival = arrived != null ? arrived : i > last ? row.arrives().plusSeconds(delay) : row.arrives();
            Instant expectedLeave = left != null ? left : i >= last ? row.leaves().plusSeconds(delay) : row.leaves();
            timings.add(new StopTiming(row.arrives(), row.leaves(), row.waitMinutes(), arrived, left, expectedArrival, expectedLeave));
        }
        return List.copyOf(timings);
    }
    private static long late(Instant done, Instant planned) { return Math.max(0, Duration.between(planned, done).toSeconds()); }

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
    private static boolean over(Live live, List<Row> rows, Instant now) {
        return live.endedAt() != null || gotOff(live, rows, rows.size() - 1, now);
    }

    /** This passenger is no longer on board: the car went past his stop, or has been in his town for a while. */
    private static boolean gotOff(Live live, List<Row> rows, int to, Instant now) {
        // The last stop keeps the long delay: the driver himself ends the voyage there.
        Row stop = rows.get(to);
        boolean noticed = to == rows.size() - 1 || stop.point() != null || CameroonCities.city(CameroonCities.code(stop.stop().place())) != null;
        return passedStop(live.reached(), live.reachedAt(), to, stop.leaves(), noticed, now);
    }

    /** The same arrival boundary for the live passenger screen and the read-only fleet counts. */
    public static boolean passedStop(Integer reached, Instant reachedAt, int to, Instant leaves, boolean noticed, Instant now) {
        if (now.isAfter(leaves.plus(noticed ? LATE : UNLISTED_LATE))) return true;
        if (reached == null || reached < to) return false;
        return reached > to || now.isAfter(reachedAt.plus(IN_TOWN));
    }

    // ---- Reading and writing ----

    private interface Step { VoyageException.Code run(List<Row> rows, Instant now); }

    /** The caller's own published voyage, locked; another driver's is indistinguishable from an unknown one. */
    private LiveView owned(char[] token, String client, UUID voyageId, Step step) {
        if (voyageId == null) throw invalid();
        return unwrap(sessions.withAuthenticatedSession(token, client, session -> {
            if (jdbc.query("SELECT id FROM voyage WHERE gate_hash=? AND id=? AND driver_account_id=? AND state='published' FOR UPDATE",
                    (rs, n) -> rs.getString(1), gate, voyageId.toString(), session.accountId().toString()).isEmpty()) {
                return new Out<LiveView>(null, VoyageException.Code.NOT_FOUND);
            }
            Instant now = session.serverTime().truncatedTo(ChronoUnit.MICROS);
            List<Row> rows = rows(voyageId);
            VoyageException.Code refusal = step.run(rows, now);
            if (refusal != null) return new Out<LiveView>(null, refusal);
            List<Row> after = rows(voyageId);
            return new Out<>(view(voyageId, 0, after.size() - 1, after, live(voyageId), true, now), null);
        }));
    }

    private LiveView view(UUID voyage, int from, int to, List<Row> rows, Live live, boolean seen, Instant now) {
        List<PersistentVoyageService.Stop> stops = rows.stream().map(Row::stop).toList();
        List<StopTiming> timings = timings(rows, live == null ? null : live.startedAt(), to);
        if (live == null) return new LiveView(voyage, from, to, stops, null, null, null, null, null, null, 0, now, timings);
        boolean fresh = seen && live.position() != null && live.positionAt().plus(SEEN).isAfter(now);
        boolean stopped = fresh && live.stillSince() != null && !live.stillSince().plus(STOP).isAfter(live.positionAt());
        // Past the passenger's own stop, where the car goes next is nobody's business but the driver's.
        Integer reached = live.reached() == null ? null : Integer.valueOf(Math.min(live.reached(), to));
        return new LiveView(voyage, from, to, stops, live.startedAt(), live.endedAt(), reached, fresh ? live.position() : null,
                fresh ? live.positionAt() : null, stopped ? live.stillSince() : null, live.paused(), now, timings);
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

    private List<Row> rows(UUID voyageId) {
        VoyagePlaces list = places;
        return List.copyOf(jdbc.query("SELECT place,planned_at,place_id,latitude,longitude,arrives_at,wait_minutes,arrived_at,left_at "
                + "FROM voyage_stop WHERE gate_hash=? AND voyage_id=? ORDER BY stop_index", (rs, n) -> {
                    var stop = new PersistentVoyageService.Stop(rs.getString(1), instant(rs.getObject(2, LocalDateTime.class)));
                    String placeId = rs.getString(3);
                    BigDecimal latitude = rs.getBigDecimal(4), longitude = rs.getBigDecimal(5);
                    GeoPoint point = latitude == null || longitude == null ? null : new GeoPoint(latitude, longitude);
                    boolean town = placeId != null && list != null && list.byId(placeId).map(VoyagePlaces.Place::town).orElse(false);
                    Instant arrives = instant(rs.getObject(6, LocalDateTime.class));
                    return new Row(stop, placeId, point, town ? TOWN_METRES : VILLAGE_METRES, arrives == null ? stop.plannedAt() : arrives,
                            rs.getInt(7), instant(rs.getObject(8, LocalDateTime.class)), instant(rs.getObject(9, LocalDateTime.class)));
                }, gate, voyageId.toString()));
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
