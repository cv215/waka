package com.waka.identity.files;

import com.waka.identity.session.PersistentSessionService;
import com.waka.notifications.ScreenSignals;
import java.sql.ResultSet;
import java.sql.SQLException;
import java.time.Clock;
import java.time.Duration;
import java.time.Instant;
import java.time.LocalDateTime;
import java.time.ZoneOffset;
import java.time.temporal.ChronoUnit;
import java.util.ArrayList;
import java.util.HashMap;
import java.util.List;
import java.util.Map;
import java.util.Objects;
import java.util.Set;
import java.util.UUID;
import java.util.concurrent.atomic.AtomicReference;
import org.springframework.jdbc.core.JdbcTemplate;

/**
 * Founder, 30 December 2026 (« est-ce qu'on peut mettre l'appel dans le chat […] sans avoir à payer quoi que ce soit? », « Elle
 * pourra aussi appeler le chauffeur pour lui donner sa position exacte »): the client of a city ride and its driver call each
 * other over the internet, without any number shown. From the payment to {@link RideChatService#AFTER_RIDE} after the ride. A danger
 * reported on it ends the call under way ({@link #watch}) and no other one reaches the two; the report itself stays secret
 * ({@link Live#hushed}). Not before the payment: a voice cannot be read over, and two people who have not paid yet
 * would settle outside Ouimoon.
 * <p>This server only puts the two phones in touch: the call lives in its memory ({@link Live}) and is forgotten a minute after
 * its end. The database keeps who called, when, how it ended and how long it lasted, for {@link #KEPT}; the voice goes through
 * {@link CallRelay}, encrypted from one phone to the other, and nobody records it.
 */
public final class RideCallService {
    static final Set<String> CALL_STATES = Set.of("confirmed", "driver_arrived", "boarded");
    /** Each of the two, for one ride. */
    public static final int MAX_CALLS = 6;
    /** {@code AGAIN_AFTER}: after a call that was not answered. {@code SILENT_FOR}: a phone in a call that no longer asks is gone. */
    public static final Duration RINGS_FOR = Duration.ofSeconds(45), JOINS_WITHIN = Duration.ofSeconds(30), TALKS_FOR = Duration.ofMinutes(5),
            AGAIN_AFTER = Duration.ofMinutes(1), RINGS_EVERY = Duration.ofSeconds(12), SILENT_FOR = Duration.ofSeconds(25), REMEMBERED_FOR = Duration.ofMinutes(1), KEPT = Duration.ofDays(90);

    /**
     * A call as one of the two sees it. {@code mine}: this person called. {@code state}: ringing, joining (answered, the two
     * phones look for each other), talking or over; {@code reason}: why it is over. {@code until}: the end of the ringing, of the
     * search or of the call. {@code description}: what the other phone says to connect, once it may be known. {@code relay}: this
     * phone's access, only in the answer to « call » and to « answer ».
     */
    public record CallView(UUID callId, UUID reservationId, boolean mine, String otherRole, String otherFirstName, String state, String reason,
            Instant until, String description, CallRelay.Access relay) {
        @Override public String toString() { return "CallView[REDACTED]"; }
    }
    /** {@code ready}: voice calls exist on this server. {@code call}: the one that rings or goes on for this phone, or null. */
    public record CallNow(boolean ready, CallView call) { }
    /** A call of the ride that is over; {@code seconds}: how long the two talked, 0 when nobody answered. */
    public record PastCall(Instant at, String by, String outcome, int seconds) { }
    /** Told once the call is kept, or over without an answer, outside any transaction. */
    public interface CallAlerts {
        void calls(UUID to, boolean toDriver);
        /** Still ringing, {@code left} before it stops: Android plays the sound of a notification only once. */
        default void again(UUID to, boolean toDriver, Duration left) { }
        void missed(UUID to, boolean toDriver);
    }

    /** {@code danger}: who reported a danger on it (« client », « driver » or both), or null. */
    private record Ride(String client, String driver, String state, Instant endedAt, String danger) {
        String role(String actor) { return actor.equals(client) ? "client" : "driver"; }
        boolean open(Instant now) { return danger == null && callable(now); }
        private boolean callable(Instant now) {
            return CALL_STATES.contains(state)
                    || "finished".equals(state) && endedAt != null && now.isBefore(endedAt.plus(RideChatService.AFTER_RIDE));
        }
        /** As the messages ({@link RideChatService}): gone once the thirty minutes are over, and at once for whoever reported a danger. */
        boolean readable(Instant now, String role) {
            return RideChatService.OPEN_STATES.contains(state) || endedAt != null && now.isBefore(endedAt.plus(RideChatService.AFTER_RIDE))
                    && (danger == null || !danger.contains(role));
        }
        /** The other one reported a danger: this person, in the same car or just out of it, must not learn it from a refusal. */
        boolean hushed(String role, Instant now) { return danger != null && !danger.contains(role) && callable(now); }
        /** A call begun in time may finish; not after a danger, nor on a ride that was cancelled. */
        boolean goesOn() { return danger == null && begun(); }
        /** The same, for a call that rings already: past the thirty minutes too, it rings to its end. */
        boolean hushedMeanwhile(String role) { return danger != null && !danger.contains(role) && begun(); }
        private boolean begun() { return CALL_STATES.contains(state) || "finished".equals(state); }
    }
    private static final String RIDE = "SELECT r.client_account_id,r.driver_account_id,r.state,r.ended_at,(SELECT GROUP_CONCAT(DISTINCT i.reporter_role) FROM incident i "
            + "WHERE i.gate_hash=r.gate_hash AND i.ride_reservation_id=r.id AND (i.emergency=1 OR i.category='safety')) FROM ride_reservation r WHERE r.gate_hash=? AND r.id=?";
    private record Outcome<T>(T value, CallException.Code refusal) { }

    /** One call, in this server's memory only; read and changed under {@link #calls}. */
    private static final class Live {
        private final UUID id, ride, caller, callee;
        private final String callerRole, callerPhone, callerName, calleeName;
        /** It rings for the caller alone, then nobody answered: the person called reported a danger on this ride, before or meanwhile. */
        private boolean hushed;
        /** The caller's network fell while it rang: calling again does not wait. */
        private boolean dropped;
        /** Made at once after a call that the network cut: that favour is not given twice in a row. */
        private boolean spared;
        /** The phone that answered, among those of the person called. */
        private String calleePhone;
        private String state = "ringing", reason, offer, answer;
        private Instant until, rangAt, answeredAt, talkingAt, endedAt, callerSeen, calleeSeen;
        private Live(UUID id, UUID ride, UUID caller, UUID callee, String callerRole, String callerPhone, String callerName, String calleeName, boolean hushed, Instant now) {
            this.id = id; this.ride = ride; this.caller = caller; this.callee = callee; this.callerRole = callerRole;
            this.callerPhone = callerPhone; this.callerName = callerName; this.calleeName = calleeName; this.hushed = hushed;
            this.until = now.plus(RINGS_FOR); this.rangAt = this.callerSeen = now;
        }
        private boolean over() { return endedAt != null; }
        private String role(boolean mine) { return mine ? callerRole : "client".equals(callerRole) ? "driver" : "client"; }
        private CallView view(boolean mine, CallRelay.Access relay) {
            return new CallView(id, ride, mine, role(!mine), mine ? calleeName : callerName, state, reason, until,
                    over() ? null : mine ? answer : calleePhone == null ? null : offer, relay);
        }
        /** Which side this phone is on: true the caller, false the person called, null neither (another phone of theirs included). */
        private Boolean side(UUID account, String phone) {
            if (account.equals(caller) && phone.equals(callerPhone)) return true;
            return !hushed && account.equals(callee) && (calleePhone == null ? !over() : phone.equals(calleePhone)) ? Boolean.FALSE : null;
        }
    }

    private final PersistentSessionService sessions;
    private final JdbcTemplate jdbc;
    private final PrivateFileStore store;
    private final CallRelay relay;
    private final Clock clock;
    private final String gate;
    private final Map<UUID, Live> calls = new HashMap<>();
    /** The call each person is in, as caller or as called: one at a time. */
    private final Map<UUID, Live> busy = new HashMap<>();
    private volatile ScreenSignals signals = new ScreenSignals();
    public void useSignals(ScreenSignals signals) { this.signals = Objects.requireNonNull(signals); }
    private volatile CallAlerts alerts;
    public void useAlerts(CallAlerts alerts) { this.alerts = Objects.requireNonNull(alerts); }
    private volatile RideChatService.Names names;
    public void useNames(RideChatService.Names names) { this.names = Objects.requireNonNull(names); }

    /** {@code relay}: null when this server has none; then nobody can call, and the apps show no button. */
    public RideCallService(PersistentSessionService sessions, JdbcTemplate jdbc, PrivateFileStore store, CallRelay relay, Clock clock) {
        this.sessions = Objects.requireNonNull(sessions);
        this.jdbc = Objects.requireNonNull(jdbc);
        this.store = Objects.requireNonNull(store);
        this.clock = Objects.requireNonNull(clock);
        this.relay = relay;
        if (!sessions.usesDataSource(jdbc.getDataSource())) throw new IllegalArgumentException("FILES_DEPENDENCIES_MISMATCH");
        this.gate = sessions.identityGateHash();
    }

    /** The other phone rings; the same key gives the same call again. */
    public CallView place(char[] token, String phone, UUID rideId, UUID key) {
        if (rideId == null || key == null) throw new CallException(CallException.Code.INVALID_REQUEST);
        if (relay == null) throw new CallException(CallException.Code.CALLS_OFF);
        settle();
        String id = rideId.toString();
        var placed = new AtomicReference<Live>();
        CallView view;
        try {
            view = unwrap(sessions.withAuthenticatedSession(token, phone, session -> {
                String actor = session.accountId().toString();
                Instant now = session.serverTime().truncatedTo(ChronoUnit.MICROS);
                Ride ride = ride(id, actor);
                if (ride == null) return refusal(CallException.Code.NOT_FOUND);
                String role = ride.role(actor), request = store.mac("ride-call-request-v1", actor, id, key.toString());
                var again = jdbc.queryForList("SELECT id FROM ride_call WHERE gate_hash=? AND request_mac=?", String.class, gate, request);
                if (!again.isEmpty()) {
                    synchronized (calls) {
                        Live same = calls.get(UUID.fromString(again.getFirst()));
                        return same == null || same.over() || !phone.equals(same.callerPhone) ? refusal(CallException.Code.CALL_CLOSED)
                                : new Outcome<>(same.view(true, relay.access(same.id, role, now)), null);
                    }
                }
                boolean hushed = ride.hushed(role, now);
                if (!hushed && !ride.open(now)) return refusal(CallException.Code.CALL_CLOSED);
                Integer made = jdbc.queryForObject("SELECT COUNT(*) FROM ride_call WHERE gate_hash=? AND reservation_id=? AND caller_role=?",
                        Integer.class, gate, id, role);
                if (made != null && made >= MAX_CALLS) return refusal(CallException.Code.CALLS_USED_UP);
                var justRefused = jdbc.queryForList("SELECT id FROM ride_call WHERE gate_hash=? AND reservation_id=? AND caller_role=? "
                        + "AND outcome IN ('cancelled','declined','missed') AND ended_at>?", String.class, gate, id, role, sql(now.minus(AGAIN_AFTER)));
                synchronized (calls) {
                    for (String one : justRefused) {
                        Live last = calls.get(UUID.fromString(one));
                        if (last == null || !last.dropped) return refusal(CallException.Code.CALL_TOO_SOON);
                    }
                }
                boolean byClient = "client".equals(role);
                UUID other = UUID.fromString(byClient ? ride.driver : ride.client), callId = UUID.randomUUID();
                Live live = new Live(callId, rideId, session.accountId(), other, role, phone, named(session.accountId(), byClient), named(other, !byClient), hushed, now);
                live.spared = !justRefused.isEmpty();
                synchronized (calls) {
                    if (busy.containsKey(live.caller) || !hushed && busy.containsKey(live.callee)) return refusal(CallException.Code.CALL_BUSY);
                    calls.put(callId, live);
                    busy.put(live.caller, live);
                    if (!hushed) busy.put(live.callee, live);
                    placed.set(live);
                }
                jdbc.update("INSERT INTO ride_call (gate_hash,id,reservation_id,caller_role,request_mac,created_at,erase_after) VALUES (?,?,?,?,?,?,?)",
                        gate, callId.toString(), id, role, request, sql(now), sql(now.plus(KEPT)));
                return new Outcome<>(live.view(true, relay.access(callId, role, now)), null);
            }));
        } catch (RuntimeException notKept) {
            Live live = placed.get();
            if (live != null) synchronized (calls) { forget(live); }
            throw notKept;
        }
        Live live = placed.get();
        if (live != null && !live.hushed) {
            signals.changed(live.callee, ScreenSignals.Part.CALLS);
            var told = alerts;
            if (told != null) {
                try { told.calls(live.callee, "client".equals(live.callerRole)); } catch (RuntimeException unheard) { /* it still rings inside Ouimoon */ }
            }
        }
        return view;
    }

    /** What rings or goes on for this phone. */
    public CallNow now(char[] token, String phone) {
        UUID account = account(token, phone);
        if (relay == null) return new CallNow(false, null);
        settle();
        synchronized (calls) {
            Live live = busy.get(account);
            Boolean mine = live == null ? null : live.side(account, phone);
            // Reading this is not being in the call: a page loaded again, or another tab, must not keep alive a call that no phone holds.
            if (mine == null) return new CallNow(true, null);
            return new CallNow(true, live.view(mine, null));
        }
    }

    /** The call this phone is in, asked every few seconds: that is also how the server knows that the phone is still there. */
    public CallView look(char[] token, String phone, UUID callId) {
        return step(token, phone, callId, (live, mine, now) -> null);
    }

    /** « Répondre »: the first phone of the person called that answers takes the call. */
    public CallView answer(char[] token, String phone, UUID callId) {
        watch();
        CallView view = step(token, phone, callId, (live, mine, now) -> {
            if (mine || live.over()) return CallException.Code.CALL_CLOSED;
            if (live.calleePhone != null) return null;
            live.calleePhone = phone;
            live.answeredAt = now;
            live.state = "joining";
            live.until = now.plus(JOINS_WITHIN);
            return null;
        });
        return new CallView(view.callId(), view.reservationId(), false, view.otherRole(), view.otherFirstName(), view.state(), view.reason(), view.until(),
                view.description(), relay.access(callId, "client".equals(view.otherRole()) ? "driver" : "client", now()));
    }

    /** What this phone says to connect: the caller's first, then the other's, once each. The two talk as soon as both are there. */
    public CallView describe(char[] token, String phone, UUID callId, String description) {
        String clean = relay == null ? null : relay.clean(description);
        if (clean == null) throw new CallException(relay == null ? CallException.Code.CALLS_OFF : CallException.Code.INVALID_REQUEST);
        watch();
        return step(token, phone, callId, (live, mine, now) -> {
            String before = mine ? live.offer : live.answer;
            if (clean.equals(before)) return null;
            if (live.over() || before != null || !mine && (live.offer == null || live.calleePhone == null)) return CallException.Code.CALL_CLOSED;
            if (mine) { live.offer = clean; return null; }
            live.answer = clean;
            live.state = "talking";
            live.talkingAt = now;
            live.until = now.plus(TALKS_FOR);
            return null;
        });
    }

    /** « Raccrocher », « Refuser » or « Annuler », according to who asks and when; asked twice, it changes nothing more. */
    public CallView end(char[] token, String phone, UUID callId) {
        return step(token, phone, callId, (live, mine, now) -> {
            if (live.over()) return null;
            boolean rings = "ringing".equals(live.state);
            // Left before this phone could say how to reach it: the network failed, not the person.
            live.dropped = rings && mine && live.offer == null && !live.spared;
            over(live, rings ? mine ? "cancelled" : "declined" : "hung_up", now);
            return null;
        });
    }

    /**
     * The calls of a ride that are over, oldest first, for its two parties. One that a danger kept silent does not exist for the
     * person who reported it, and is a call without an answer for the one who made it.
     */
    public List<PastCall> past(char[] token, String phone, UUID rideId) {
        if (rideId == null) throw new CallException(CallException.Code.INVALID_REQUEST);
        return unwrap(sessions.withAuthenticatedRead(token, phone, session -> {
            String actor = session.accountId().toString();
            Ride ride = ride(rideId.toString(), actor);
            if (ride == null) return new Outcome<List<PastCall>>(null, CallException.Code.NOT_FOUND);
            if (!ride.readable(now(), ride.role(actor))) return new Outcome<List<PastCall>>(List.of(), null);
            return new Outcome<>(kept(rideId.toString()).stream().filter(k -> !k.unheard() || k.call().by().equals(ride.role(actor))).map(Kept::call).toList(), null);
        }));
    }
    /** For the assistance only: nobody answered, and the person called had reported a danger. */
    static final String UNHEARD = "unheard";
    /** The same for the assistance, inside its own administrative transaction. */
    List<PastCall> reviewCalls(String rideId) {
        return kept(rideId).stream().map(k -> k.unheard() ? new PastCall(k.call().at(), k.call().by(), UNHEARD, 0) : k.call()).toList();
    }
    private record Kept(PastCall call, boolean unheard) { }
    private List<Kept> kept(String rideId) {
        return jdbc.query("SELECT c.created_at,c.caller_role,c.outcome,c.answered_at,c.ended_at,c.outcome IN ('missed','cancelled','lost') AND c.answered_at IS NULL AND EXISTS (SELECT 1 FROM incident i "
                + "WHERE i.gate_hash=c.gate_hash AND i.ride_reservation_id=c.reservation_id AND i.reporter_role<>c.caller_role AND (i.emergency=1 OR i.category='safety') "
                + "AND i.created_at<c.ended_at) FROM ride_call c WHERE c.gate_hash=? AND c.reservation_id=? AND c.ended_at IS NOT NULL ORDER BY c.created_at,c.id",
                (rs, n) -> {
                    LocalDateTime answered = rs.getObject(4, LocalDateTime.class);
                    long seconds = answered == null ? 0 : Math.max(0, Duration.between(answered, rs.getObject(5, LocalDateTime.class)).toSeconds());
                    return new Kept(new PastCall(rs.getObject(1, LocalDateTime.class).toInstant(ZoneOffset.UTC), rs.getString(2), rs.getString(3), (int) Math.min(seconds, 3600)), rs.getBoolean(6));
                }, gate, rideId);
    }

    /** Ends what nobody holds any more, and writes how it ended; every few seconds, and before each request. */
    public void settle() {
        Instant now = now();
        List<Live> ended = new ArrayList<>(2), again = new ArrayList<>(2);
        synchronized (calls) {
            for (Live live : List.copyOf(calls.values())) {
                if (live.over()) {
                    if (!now.isBefore(live.endedAt.plus(REMEMBERED_FOR))) calls.remove(live.id);
                    continue;
                }
                boolean late = !now.isBefore(live.until), callerGone = gone(live.callerSeen, now), calleeGone = live.calleePhone != null && gone(live.calleeSeen, now);
                String reason = switch (live.state) {
                    case "ringing" -> callerGone ? "cancelled" : late ? "missed" : null;
                    case "joining" -> late || callerGone || calleeGone ? "lost" : null;
                    default -> late ? "time_over" : callerGone || calleeGone ? "lost" : null;
                };
                if (reason != null) { live.dropped = "ringing".equals(live.state) && callerGone && !live.spared; over(live, reason, now); ended.add(live); }
                else if ("ringing".equals(live.state) && !live.hushed && !now.isBefore(live.rangAt.plus(RINGS_EVERY))) { live.rangAt = now; again.add(live); }
            }
        }
        for (Live live : ended) told(live);
        var told = alerts;
        if (told != null) for (Live live : again) {
            try { told.again(live.callee, "client".equals(live.callerRole), Duration.between(now, live.until)); } catch (RuntimeException unheard) { /* it still rings inside Ouimoon */ }
        }
    }

    /**
     * Ends a call whose ride no longer allows it: a danger reported by one of the two, or the ride cancelled. Every few seconds,
     * and before the two are put in touch. What the two phones read is the end of any call: nobody learns of the report here. While
     * it rings, the phone of the person who reported falls silent at once, and the caller hears it ring to the end: a shorter
     * ringing would tell him.
     */
    public void watch() {
        List<Live> held = new ArrayList<>(2), ended = new ArrayList<>(2), hushed = new ArrayList<>(2);
        synchronized (calls) { for (Live live : calls.values()) if (!live.over() && !live.hushed) held.add(live); }
        for (Live live : held) {
            var ride = jdbc.query(RIDE, RideCallService::ride, gate, live.ride.toString());
            if (!ride.isEmpty() && ride.getFirst().goesOn()) continue;
            synchronized (calls) {
                if (live.over() || live.hushed) continue;
                if ("ringing".equals(live.state) && !ride.isEmpty() && ride.getFirst().hushedMeanwhile(live.callerRole)) {
                    live.hushed = true;
                    busy.remove(live.callee, live);
                    hushed.add(live);
                    continue;
                }
                over(live, "ringing".equals(live.state) ? "missed" : "hung_up", now());
                ended.add(live);
            }
        }
        for (Live live : hushed) signals.changed(live.callee, ScreenSignals.Part.CALLS);
        for (Live live : ended) told(live);
    }

    /** At the start: the calls that this server held when it stopped are over. */
    public void restarted() {
        jdbc.update("UPDATE ride_call SET ended_at=created_at,outcome='lost' WHERE gate_hash=? AND ended_at IS NULL", gate);
    }

    /** Calls older than {@link #KEPT} are erased; those a restart of this server cut are closed. */
    public int sweep(Instant now, int limit) {
        jdbc.update("UPDATE ride_call SET ended_at=created_at,outcome='lost' WHERE gate_hash=? AND ended_at IS NULL AND created_at<?", gate, sql(now.minus(Duration.ofMinutes(15))));
        return jdbc.update("DELETE FROM ride_call WHERE gate_hash=? AND erase_after<=? LIMIT " + Math.max(1, limit), gate, sql(now));
    }

    // ---- Internals ----

    private interface Step { CallException.Code apply(Live live, boolean mine, Instant now); }

    /** One move of a call by one of its two phones; anyone else, or another phone of theirs, learns nothing. */
    private CallView step(char[] token, String phone, UUID callId, Step step) {
        if (callId == null) throw new CallException(CallException.Code.INVALID_REQUEST);
        UUID account = account(token, phone);
        settle();
        Instant now = now();
        Live live;
        CallView view;
        CallException.Code refusal;
        boolean changed, ended;
        synchronized (calls) {
            live = calls.get(callId);
            Boolean mine = live == null ? null : live.side(account, phone);
            // The person called who refused, or came too late, still learns how it ended.
            if (mine == null && live != null && live.over() && live.calleePhone == null && !live.hushed && account.equals(live.callee)) mine = false;
            if (mine == null) throw new CallException(CallException.Code.NOT_FOUND);
            seen(live, mine);
            boolean before = live.over();
            String was = live.state + (live.offer != null) + (live.answer != null);
            refusal = step.apply(live, mine, now);
            if (!mine && live.calleePhone != null && live.calleeSeen == null) live.calleeSeen = now;
            ended = !before && live.over();
            changed = !was.equals(live.state + (live.offer != null) + (live.answer != null));
            view = live.view(mine, null);
        }
        if (ended) told(live);
        else if (changed) { signals.changed(live.caller, ScreenSignals.Part.CALLS); signals.changed(live.callee, ScreenSignals.Part.CALLS); }
        if (refusal != null) throw new CallException(refusal);
        return view;
    }

    private void seen(Live live, boolean mine) {
        if (mine) live.callerSeen = now(); else if (live.calleePhone != null) live.calleeSeen = now();
    }
    private static boolean gone(Instant seen, Instant now) { return seen != null && now.isAfter(seen.plus(SILENT_FOR)); }
    /** Under {@link #calls}. */
    private void over(Live live, String reason, Instant now) {
        live.state = "over";
        live.reason = reason;
        live.endedAt = now;
        live.offer = live.answer = null;
        busy.remove(live.caller, live);
        busy.remove(live.callee, live);
    }
    private void forget(Live live) {
        calls.remove(live.id);
        busy.remove(live.caller, live);
        busy.remove(live.callee, live);
    }
    /** Written and told outside {@link #calls}: the database never makes another call wait. */
    private void told(Live live) {
        try {
            jdbc.update("UPDATE ride_call SET answered_at=?,ended_at=?,outcome=? WHERE gate_hash=? AND id=? AND ended_at IS NULL",
                    live.talkingAt == null ? null : sql(live.talkingAt), sql(live.endedAt), live.reason, gate, live.id.toString());
        } catch (RuntimeException unwritten) { /* closed by the next sweep */ }
        signals.changed(live.caller, ScreenSignals.Part.CALLS);
        if (live.hushed) return;
        signals.changed(live.callee, ScreenSignals.Part.CALLS);
        var told = alerts;
        if (told == null || !"cancelled".equals(live.reason) && !"missed".equals(live.reason)) return;
        // It takes the place of the ringing notification: the phone of the person called falls silent.
        try { told.missed(live.callee, "client".equals(live.callerRole)); } catch (RuntimeException unheard) { /* written in the messages of the ride */ }
    }

    private UUID account(char[] token, String phone) { return sessions.withAuthenticatedGlance(token, phone, session -> session.accountId()); }
    private String named(UUID account, boolean client) {
        var known = names;
        return known == null ? null : client ? known.ofClient(account) : known.ofDriver(account);
    }
    private Ride ride(String id, String actor) {
        var rows = jdbc.query(RIDE + " AND (r.client_account_id=? OR r.driver_account_id=?)", RideCallService::ride, gate, id, actor, actor);
        return rows.isEmpty() ? null : rows.getFirst();
    }
    private static Ride ride(ResultSet rs, int n) throws SQLException {
        return new Ride(rs.getString(1), rs.getString(2), rs.getString(3), rs.getObject(4) == null ? null
                : rs.getObject(4, LocalDateTime.class).toInstant(ZoneOffset.UTC), rs.getString(5));
    }
    private Instant now() { return clock.instant().truncatedTo(ChronoUnit.MICROS); }
    private static LocalDateTime sql(Instant value) { return LocalDateTime.ofInstant(value, ZoneOffset.UTC); }
    private static <T> Outcome<T> refusal(CallException.Code code) { return new Outcome<>(null, code); }
    private static <T> T unwrap(Outcome<T> outcome) {
        if (outcome.refusal != null) throw new CallException(outcome.refusal);
        return outcome.value;
    }
    @Override public String toString() { return "RideCallService[REDACTED]"; }
}
