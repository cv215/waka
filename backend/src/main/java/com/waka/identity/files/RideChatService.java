package com.waka.identity.files;

import com.waka.identity.profile.ProfileCrypto;
import com.waka.identity.session.PersistentSessionService;
import com.waka.notifications.ScreenSignals;
import java.nio.charset.StandardCharsets;
import java.time.Duration;
import java.time.Instant;
import java.time.LocalDateTime;
import java.time.ZoneOffset;
import java.time.temporal.ChronoUnit;
import java.util.ArrayList;
import java.util.Arrays;
import java.util.List;
import java.util.Objects;
import java.util.Set;
import java.util.UUID;
import java.util.concurrent.atomic.AtomicReference;
import org.springframework.jdbc.core.JdbcTemplate;

/**
 * Founder, 9 December 2026: messages inside the app between a city ride's client and its driver, so that no phone
 * number has to circulate. Open from the driver's acceptance to the end of the ride; ready-made or free text (no phone
 * number, link or e-mail address) and photos to show where one stands (re-encoded without metadata such as the GPS
 * position, stored encrypted). Only the ride's two parties read them; they are kept {@link #KEPT} for disputes.
 * <p>Founder, 30 December 2026 (« si un client se rend compte qu'il a oublié un truc, il peut contacter le chauffeur depuis le
 * chat ou bien faire sonner le téléphone du chauffeur »): once a ride has taken place, both still write to each other for
 * {@link #AFTER_RIDE}, and its client may make the driver's phone ring, {@link #MAX_RINGS} times, {@link #RING_EVERY} apart.
 * Then nobody reaches the other any more: the assistance takes over. It takes over at once when a danger was reported on that
 * ride: whoever is reported writes no more to the person who asked for help.
 */
public final class RideChatService {
    public static final Set<String> OPEN_STATES = Set.of("awaiting_payment", "confirmed", "driver_arrived", "boarded");
    public static final int MAX_LINES = 10, MAX_TEXT = 300, MAX_TEXTS = 60, MAX_PHOTOS = 6, PER_MINUTE = 12, LISTED = 200;
    public static final Duration KEPT = Duration.ofDays(90);
    public static final Duration AFTER_RIDE = Duration.ofMinutes(30), RING_EVERY = Duration.ofMinutes(2);
    public static final int MAX_RINGS = 3;
    /** After a ride, a sender's messages make one notification a minute at most. */
    private static final Duration ALERT_EVERY = Duration.ofMinutes(1);
    /** {@code by}: client or driver; {@code mine}: sent by the account reading. A photo has no text. */
    public record MessageView(UUID messageId, String by, String kind, String text, Instant at, boolean mine, boolean idempotentReplay) {
        @Override public String toString() { return "MessageView[REDACTED]"; }
    }
    public record Photo(byte[] jpeg) {
        @Override public String toString() { return "Photo[REDACTED]"; }
    }
    /**
     * The driver's phone was made to ring at {@code at}. {@code left}: how many times it still may; {@code next}: from when
     * (null: never again). {@code phoneReady}: a phone or a browser of the driver receives notifications; otherwise he only
     * sees the call inside Ouimoon, and the client is told.
     */
    public record RingView(Instant at, int left, Instant next, boolean phoneReady, boolean idempotentReplay) { }
    /**
     * A ride of the caller that ended less than {@link #AFTER_RIDE} ago. {@code otherFirstName}: as during the ride, or null.
     * {@code waitingMessages}: what the other party wrote since the end, or since the caller's own last message.
     * {@code ringsLeft} and {@code nextRingAt} are the client's (0 and null for the driver); {@code lastRingAt}: null while
     * nobody rang, and for the driver once he wrote back.
     */
    public record AfterRide(UUID reservationId, String viewerRole, String otherFirstName, Instant endedAt, Instant openUntil,
            int waitingMessages, int ringsLeft, Instant nextRingAt, Instant lastRingAt) {
        @Override public String toString() { return "AfterRide[REDACTED]"; }
    }
    /** Told once the message or the ring is kept, outside any transaction; the text itself never leaves. */
    public interface AfterRideAlerts {
        void clientRings(UUID driver);
        void messageAfterRide(UUID to, boolean toDriver);
    }
    /** The first names shown during the ride, never a full name. */
    public interface Names {
        String ofDriver(UUID driver);
        String ofClient(UUID client);
    }
    /** {@code danger}: who reported a danger on it (« client », « driver » or both), or null, as in {@link RideCallService}. */
    private record Ride(String client, String driver, String state, Instant endedAt, String danger) {
        String role(String actor) { return actor.equals(client) ? "client" : "driver"; }
        /** What this person sent now would reach the one who reported them: kept for the assistance, and told to nobody. */
        boolean hushed(String role) { return danger != null && !danger.contains(role); }
        private boolean recent(Instant now) { return endedAt != null && now.isBefore(endedAt.plus(AFTER_RIDE)); }
        private boolean asked(String role) { return danger != null && danger.contains(role); }
        /**
         * Over, with somebody on board: something may have been left in the car. Whoever reported a danger is closed at once; the
         * other one keeps their thirty minutes, or they would know it.
         */
        boolean after(Instant now, String role) { return "finished".equals(state) && recent(now) && !asked(role); }
        boolean open(Instant now, String role) { return OPEN_STATES.contains(state) || after(now, role); }
        /** Founder, 31 December 2026: nothing of the other person stays on the two phones once the contact is over. */
        boolean readable(Instant now, String role) { return OPEN_STATES.contains(state) || recent(now) && !asked(role); }
    }
    /** Who reported a danger on the ride {@code r}, by the button « Urgence » or in words. */
    private static final String DANGER = "(SELECT GROUP_CONCAT(DISTINCT i.reporter_role) FROM incident i WHERE i.gate_hash=r.gate_hash AND i.ride_reservation_id=r.id "
            + "AND (i.emergency=1 OR i.category='safety'))";
    private record Rings(int count, Instant last) {
        int left() { return Math.max(0, MAX_RINGS - count); }
        /** From when the phone may ring again while the contact is open, or null. */
        Instant next(Instant now, Instant openUntil) {
            if (left() == 0) return null;
            Instant from = last == null || !now.isBefore(last.plus(RING_EVERY)) ? now : last.plus(RING_EVERY);
            return from.isBefore(openUntil) ? from : null;
        }
    }
    private record Outcome<T>(T value, FileException.Code refusal) { }

    private final PersistentSessionService sessions;
    private final JdbcTemplate jdbc;
    private final PrivateFileStore store;
    private final ProfileCrypto crypto;
    private final String gate;
    /** Tells the other phone of a new message (founder, 15 December 2026); nobody listens to this one when not assembled. */
    private volatile ScreenSignals signals = new ScreenSignals();
    public void useSignals(ScreenSignals signals) { this.signals = Objects.requireNonNull(signals); }
    private volatile AfterRideAlerts alerts;
    public void useAlerts(AfterRideAlerts alerts) { this.alerts = Objects.requireNonNull(alerts); }
    private volatile Names names;
    public void useNames(Names names) { this.names = Objects.requireNonNull(names); }

    public RideChatService(PersistentSessionService sessions, JdbcTemplate jdbc, PrivateFileStore store, ProfileCrypto crypto) {
        this.sessions = Objects.requireNonNull(sessions);
        this.jdbc = Objects.requireNonNull(jdbc);
        this.store = Objects.requireNonNull(store);
        this.crypto = Objects.requireNonNull(crypto);
        if (!sessions.usesDataSource(jdbc.getDataSource())) throw new IllegalArgumentException("FILES_DEPENDENCIES_MISMATCH");
        if (store.reusesSessionKey(sessions) || crypto.reusesSessionKey(sessions)) throw new IllegalArgumentException("FILES_SESSION_KEY_REUSE");
        this.gate = sessions.identityGateHash();
    }

    /**
     * The ride's messages, oldest first (the last {@link #LISTED}), none any more {@link #AFTER_RIDE} after its end; anyone but
     * its two parties gets NOT_FOUND.
     */
    public List<MessageView> messages(char[] token, String client, UUID rideId) {
        if (rideId == null) throw invalid();
        return unwrap(sessions.withAuthenticatedRead(token, client, session -> {
            String actor = session.accountId().toString();
            Ride ride = ride(rideId.toString(), actor, false);
            if (ride == null) return new Outcome<List<MessageView>>(null, FileException.Code.NOT_FOUND);
            if (!ride.readable(micros(session.serverTime()), ride.role(actor))) return new Outcome<List<MessageView>>(List.of(), null);
            var rows = jdbc.query("SELECT id,sender_role,kind,key_id,text_cipher,created_at FROM ride_message WHERE gate_hash=? "
                    + "AND reservation_id=? ORDER BY seq DESC LIMIT " + LISTED,
                    (rs, n) -> view(rideId.toString(), rs.getString(1), rs.getString(2), rs.getString(3), rs.getString(4),
                            rs.getBytes(5), rs.getObject(6, LocalDateTime.class), ride.role(actor), false),
                    gate, rideId.toString());
            var oldestFirst = new ArrayList<>(rows);
            java.util.Collections.reverse(oldestFirst);
            return new Outcome<List<MessageView>>(List.copyOf(oldestFirst), null);
        }));
    }

    /** A text message; the same key with the same text gives the first answer again, with another text 409. */
    public MessageView send(char[] token, String client, UUID rideId, UUID key, String text) {
        if (rideId == null || key == null || text == null) throw invalid();
        String clean = text.strip();
        if (clean.isEmpty() || clean.length() > MAX_TEXT || clean.codePoints().anyMatch(c -> (Character.isISOControl(c) && c != '\n') || bidiControl(c))
                || clean.chars().filter(c -> c == '\n').count() > MAX_LINES) throw invalid();
        if (ContactFilter.containsContact(clean)) throw new FileException(FileException.Code.CONTACT_BLOCKED);
        var tell = new AtomicReference<Runnable>();
        MessageView sent = unwrap(sessions.withAuthenticatedSession(token, client, session -> {
            String actor = session.accountId().toString(), id = rideId.toString();
            Instant now = micros(session.serverTime());
            String request = store.mac("ride-message-request-v1", actor, id, key.toString());
            String payload = store.mac("ride-message-payload-v1", actor, id, clean);
            Ride ride = ride(id, actor, true);
            if (ride == null) return new Outcome<MessageView>(null, FileException.Code.NOT_FOUND);
            MessageView again = replay(request, payload, id, ride.role(actor));
            if (again != null) return again.messageId() == null ? new Outcome<MessageView>(null, FileException.Code.IDEMPOTENCY_KEY_REUSED)
                    : new Outcome<>(again, null);
            FileException.Code refusal = refusal(ride, id, ride.role(actor), "text", now);
            if (refusal != null) return new Outcome<MessageView>(null, refusal);
            tell.set(toldAfterRide(ride, id, actor, now));
            UUID messageId = UUID.randomUUID();
            byte[] cipher = crypto.encrypt(clean.getBytes(StandardCharsets.UTF_8), textAad(id, messageId.toString(), crypto.keyId()));
            jdbc.update("INSERT INTO ride_message (gate_hash,id,reservation_id,sender_role,kind,key_id,text_cipher,request_mac,payload_mac,"
                    + "created_at,erase_after) VALUES (?,?,?,?,'text',?,?,?,?,?,?)",
                    gate, messageId.toString(), id, ride.role(actor), crypto.keyId(), cipher, request, payload, sql(now), sql(now.plus(KEPT)));
            wake(ride, id, actor);
            return new Outcome<>(new MessageView(messageId, ride.role(actor), "text", clean, now, true, false), null);
        }));
        tell(tell.get());
        return sent;
    }

    /**
     * A photo to show where one stands: the session and the ride are checked before the image is decoded; it is
     * re-encoded as a plain JPEG (no metadata, no GPS position) and stored encrypted.
     */
    public MessageView sendPhoto(char[] token, String client, UUID rideId, UUID key, String declaredType, byte[] received) {
        if (rideId == null || key == null || received == null) throw invalid();
        String id = rideId.toString();
        // Session, ride, replay and limits first: a stranger, a closed ride or a resent key never makes the server decode
        // an image (review of 9 December 2026: a resent key used to be decoded again on every call). Under the ride's
        // lock, so that simultaneous uploads do not all pass the count.
        String receivedMac = store.contentMac("ride-photo-received-v1", received);
        MessageView first = unwrap(sessions.withAuthenticatedSession(token, client, session -> {
            String actor = session.accountId().toString();
            Ride ride = ride(id, actor, true);
            if (ride == null) return new Outcome<MessageView>(null, FileException.Code.NOT_FOUND);
            String request = store.mac("ride-message-request-v1", actor, id, key.toString());
            MessageView again = replay(request, store.mac("ride-message-payload-v1", actor, id, receivedMac), id, ride.role(actor));
            if (again != null) return again.messageId() == null ? new Outcome<MessageView>(null, FileException.Code.IDEMPOTENCY_KEY_REUSED)
                    : new Outcome<>(again, null);
            return new Outcome<MessageView>(null, refusal(ride, id, ride.role(actor), "photo", micros(session.serverTime())));
        }));
        if (first != null) return first;
        PhotoSanitizer.Sanitized photo = PhotoSanitizer.sanitize(received, declaredType);
        UUID fileId = UUID.randomUUID();
        store.write(fileId, gate, photo.jpeg());
        boolean kept = false;
        var tell = new AtomicReference<Runnable>();
        try {
            MessageView sent = unwrap(sessions.withAuthenticatedSession(token, client, session -> {
                String actor = session.accountId().toString();
                Instant now = micros(session.serverTime());
                String request = store.mac("ride-message-request-v1", actor, id, key.toString());
                String payload = store.mac("ride-message-payload-v1", actor, id, receivedMac);
                Ride ride = ride(id, actor, true);
                if (ride == null) return new Outcome<MessageView>(null, FileException.Code.NOT_FOUND);
                MessageView again = replay(request, payload, id, ride.role(actor));
                if (again != null) return again.messageId() == null ? new Outcome<MessageView>(null, FileException.Code.IDEMPOTENCY_KEY_REUSED)
                        : new Outcome<>(again, null);
                FileException.Code refusal = refusal(ride, id, ride.role(actor), "photo", now);
                if (refusal != null) return new Outcome<MessageView>(null, refusal);
                tell.set(toldAfterRide(ride, id, actor, now));
                UUID messageId = UUID.randomUUID();
                jdbc.update("INSERT INTO ride_message (gate_hash,id,reservation_id,sender_role,kind,key_id,photo_file_id,request_mac,payload_mac,"
                        + "created_at,erase_after) VALUES (?,?,?,?,'photo',?,?,?,?,?,?)",
                        gate, messageId.toString(), id, ride.role(actor), store.keyId(), fileId.toString(), request, payload, sql(now), sql(now.plus(KEPT)));
                wake(ride, id, actor);
                return new Outcome<>(new MessageView(messageId, ride.role(actor), "photo", null, now, true, false), null);
            }));
            kept = !sent.idempotentReplay();
            tell(tell.get());
            return sent;
        } finally {
            Arrays.fill(photo.jpeg(), (byte) 0);
            if (!kept) store.deleteQuietly(fileId);
        }
    }

    /**
     * The client left something in the car: the driver's phone rings, without a call. In the {@link #AFTER_RIDE} after the ride
     * only, {@link #MAX_RINGS} times, {@link #RING_EVERY} apart; the same key rings once.
     */
    public RingView ring(char[] token, String client, UUID rideId, UUID key) {
        if (rideId == null || key == null) throw invalid();
        String id = rideId.toString();
        var tell = new AtomicReference<Runnable>();
        RingView rung = unwrap(sessions.withAuthenticatedSession(token, client, session -> {
            String actor = session.accountId().toString();
            Instant now = micros(session.serverTime());
            Ride ride = ride(id, actor, true);
            if (ride == null) return new Outcome<RingView>(null, FileException.Code.NOT_FOUND);
            if (!actor.equals(ride.client)) return new Outcome<RingView>(null, FileException.Code.NOT_AUTHORIZED);
            String request = store.mac("ride-ring-request-v1", actor, id, key.toString());
            var before = jdbc.query("SELECT created_at FROM ride_ring WHERE gate_hash=? AND request_mac=?",
                    (rs, n) -> rs.getObject(1, LocalDateTime.class).toInstant(ZoneOffset.UTC), gate, request);
            Rings rings = rings(id);
            if (!before.isEmpty()) return new Outcome<>(rang(ride, before.getFirst(), rings, now, true), null);
            if (!ride.after(now, "client")) return new Outcome<RingView>(null, FileException.Code.NOT_EDITABLE);
            if (!now.equals(rings.next(now, ride.endedAt.plus(AFTER_RIDE)))) return new Outcome<RingView>(null, FileException.Code.TOO_MANY_ATTEMPTS);
            jdbc.update("INSERT INTO ride_ring (gate_hash,id,reservation_id,request_mac,created_at,erase_after) VALUES (?,?,?,?,?,?)",
                    gate, UUID.randomUUID().toString(), id, request, sql(now), sql(now.plus(KEPT)));
            wake(ride, id, actor);
            var told = alerts;
            UUID driver = UUID.fromString(ride.driver);
            if (told != null && !ride.hushed("client")) tell.set(() -> told.clientRings(driver));
            return new Outcome<>(rang(ride, now, new Rings(rings.count + 1, now), now, false), null);
        }));
        tell(tell.get());
        return rung;
    }

    /** The caller's rides whose contact is still open, the latest first: what may have been left in a car. */
    public List<AfterRide> afterRides(char[] token, String client) {
        return unwrap(sessions.withAuthenticatedRead(token, client, session -> {
            String actor = session.accountId().toString();
            Instant now = micros(session.serverTime());
            String mine = "(SELECT MAX(o.created_at) FROM ride_message o WHERE o.gate_hash=r.gate_hash AND o.reservation_id=r.id AND o.created_at>=r.ended_at "
                    + "AND o.sender_role=IF(r.client_account_id=?,'client','driver'))";
            var open = jdbc.query("SELECT r.id,r.client_account_id,r.driver_account_id,r.ended_at,(SELECT COUNT(*) FROM ride_message m WHERE m.gate_hash=r.gate_hash "
                    + "AND m.reservation_id=r.id AND m.created_at>=r.ended_at AND m.sender_role<>IF(r.client_account_id=?,'client','driver') "
                    + "AND m.created_at>COALESCE(" + mine + ",'2000-01-01'))," + mine + " "
                    + "FROM ride_reservation r WHERE r.gate_hash=? AND (r.client_account_id=? OR r.driver_account_id=?) AND r.state='finished' AND r.ended_at>? "
                    + "AND NOT FIND_IN_SET(IF(r.client_account_id=?,'client','driver'),COALESCE(" + DANGER + ",'')) "
                    + "ORDER BY r.ended_at DESC,r.id LIMIT 10",
                    (rs, n) -> new Object[] { rs.getString(1), new Ride(rs.getString(2), rs.getString(3), "finished",
                            rs.getObject(4, LocalDateTime.class).toInstant(ZoneOffset.UTC), null), rs.getInt(5),
                            rs.getObject(6) == null ? null : rs.getObject(6, LocalDateTime.class).toInstant(ZoneOffset.UTC) },
                    actor, actor, actor, gate, actor, actor, sql(now.minus(AFTER_RIDE)), actor);
            List<AfterRide> all = new ArrayList<>();
            for (Object[] row : open) {
                Ride ride = (Ride) row[1];
                boolean isClient = actor.equals(ride.client);
                Rings rings = rings((String) row[0]);
                Instant until = ride.endedAt.plus(AFTER_RIDE);
                Names called = names;
                Instant wrote = (Instant) row[3];
                boolean answered = !isClient && wrote != null && rings.last != null && wrote.isAfter(rings.last);
                all.add(new AfterRide(UUID.fromString((String) row[0]), ride.role(actor), called == null ? null
                        : isClient ? called.ofDriver(UUID.fromString(ride.driver)) : called.ofClient(UUID.fromString(ride.client)),
                        ride.endedAt, until, (Integer) row[2], isClient ? rings.left() : 0, isClient ? rings.next(now, until) : null, answered ? null : rings.last));
            }
            return new Outcome<List<AfterRide>>(List.copyOf(all), null);
        }));
    }

    /** Both screens have something new to read; only the sender's, once out of the car, when the other one asked for help. */
    private void wake(Ride ride, String id, String actor) {
        if (!OPEN_STATES.contains(ride.state) && ride.hushed(ride.role(actor))) signals.changedOnceKept(UUID.fromString(actor), ScreenSignals.Part.RIDES);
        else signals.rideOnceKept(jdbc, gate, id);
    }

    private Rings rings(String rideId) {
        return jdbc.queryForObject("SELECT COUNT(*),MAX(created_at) FROM ride_ring WHERE gate_hash=? AND reservation_id=?",
                (rs, n) -> new Rings(rs.getInt(1), rs.getObject(2) == null ? null : rs.getObject(2, LocalDateTime.class).toInstant(ZoneOffset.UTC)), gate, rideId);
    }
    private RingView rang(Ride ride, Instant at, Rings rings, Instant now, boolean replay) {
        Integer phones = jdbc.queryForObject("SELECT COUNT(*) FROM push_device WHERE gate_hash=? AND account_id=?", Integer.class, gate, ride.driver);
        return new RingView(at, rings.left(), ride.endedAt == null ? null : rings.next(now, ride.endedAt.plus(AFTER_RIDE)), phones != null && phones > 0, replay);
    }
    /** What to tell the other party of a message written now, before it is kept; null during the ride, or told a moment ago. */
    private Runnable toldAfterRide(Ride ride, String id, String actor, Instant now) {
        var told = alerts;
        String role = ride.role(actor);
        if (told == null || !ride.after(now, role) || ride.hushed(role)) return null;
        // The ones that made a notification: the first since the end, then each at least a minute after the one before.
        Instant last = null;
        for (LocalDateTime at : jdbc.queryForList("SELECT created_at FROM ride_message WHERE gate_hash=? AND reservation_id=? AND sender_role=? AND created_at>=? ORDER BY created_at",
                LocalDateTime.class, gate, id, role, sql(ride.endedAt))) {
            Instant sent = at.toInstant(ZoneOffset.UTC);
            if (last == null || !sent.isBefore(last.plus(ALERT_EVERY))) last = sent;
        }
        boolean toDriver = "client".equals(role);
        UUID to = UUID.fromString(toDriver ? ride.driver : ride.client);
        return last != null && now.isBefore(last.plus(ALERT_EVERY)) ? null : () -> told.messageAfterRide(to, toDriver);
    }
    /** The message or the ring is kept: a notification that fails changes nothing. */
    private static void tell(Runnable alert) {
        if (alert == null) return;
        try { alert.run(); } catch (RuntimeException ignored) { /* the other party still finds it inside Ouimoon */ }
    }

    /** The photo of a message, for the ride's two parties only, as long as they read their messages. */
    public Photo photo(char[] token, String client, UUID rideId, UUID messageId) {
        if (rideId == null || messageId == null) throw invalid();
        String fileId = unwrap(sessions.withAuthenticatedRead(token, client, session -> {
            String actor = session.accountId().toString();
            Ride ride = ride(rideId.toString(), actor, false);
            if (ride == null || !ride.readable(micros(session.serverTime()), ride.role(actor))) return new Outcome<String>(null, FileException.Code.NOT_FOUND);
            var files = jdbc.queryForList("SELECT photo_file_id FROM ride_message WHERE gate_hash=? AND id=? AND reservation_id=? AND kind='photo'",
                    String.class, gate, messageId.toString(), rideId.toString());
            return files.isEmpty() ? new Outcome<String>(null, FileException.Code.NOT_FOUND) : new Outcome<>(files.getFirst(), null);
        }));
        return new Photo(store.read(UUID.fromString(fileId), gate));
    }

    /** Messages older than {@link #KEPT}: their rows, then their photo files, are erased, and the rings of that age. Returns how many messages. */
    public int sweep(Instant now, int limit) {
        jdbc.update("DELETE FROM ride_ring WHERE gate_hash=? AND erase_after<=? LIMIT " + Math.max(1, limit), gate, sql(now));
        var rows = jdbc.query("SELECT id,photo_file_id FROM ride_message WHERE gate_hash=? AND erase_after<=? ORDER BY erase_after LIMIT " + Math.max(1, limit),
                (rs, n) -> new String[] { rs.getString(1), rs.getString(2) }, gate, sql(now));
        int erased = 0;
        for (String[] row : rows) {
            if (jdbc.update("DELETE FROM ride_message WHERE gate_hash=? AND id=?", gate, row[0]) == 1) {
                erased++;
                if (row[1] != null) store.deleteQuietly(UUID.fromString(row[1]));
            }
        }
        return erased;
    }

    /**
     * How many messages the other party sent on the ride {@code r} being read: the screens show that something new arrived.
     * Read with the ride itself; its only value is the viewer's account, the client's or the driver's.
     * None once out of the car for whoever reported a danger: they no longer read them.
     */
    public static final String FROM_OTHER = "(SELECT COUNT(*) FROM ride_message m WHERE m.gate_hash=r.gate_hash AND m.reservation_id=r.id "
            + "AND m.sender_role<>IF(r.client_account_id=?,'client','driver') AND (r.state IN ('confirmed','driver_arrived','boarded') OR NOT EXISTS (SELECT 1 FROM incident i "
            + "WHERE i.gate_hash=r.gate_hash AND i.ride_reservation_id=r.id AND i.category='safety' AND i.reporter_role<>m.sender_role)))";

    // ---- For RideChatReview (ASSISTANCE, inside its own administrative transaction) ----

    String gate() { return gate; }

    /** Every listed message of a ride, oldest first, seen by nobody's side (mine is always false). */
    List<MessageView> reviewMessages(String rideId) {
        var rows = jdbc.query("SELECT id,sender_role,kind,key_id,text_cipher,created_at FROM ride_message WHERE gate_hash=? "
                + "AND reservation_id=? ORDER BY seq DESC LIMIT " + LISTED,
                (rs, n) -> view(rideId, rs.getString(1), rs.getString(2), rs.getString(3), rs.getString(4),
                        rs.getBytes(5), rs.getObject(6, LocalDateTime.class), "", false),
                gate, rideId);
        var oldestFirst = new ArrayList<>(rows);
        java.util.Collections.reverse(oldestFirst);
        return List.copyOf(oldestFirst);
    }

    /** The stored file of a photo message of this ride, or null. */
    String reviewPhotoFile(String rideId, String messageId) {
        var files = jdbc.queryForList("SELECT photo_file_id FROM ride_message WHERE gate_hash=? AND id=? AND reservation_id=? AND kind='photo'",
                String.class, gate, messageId, rideId);
        return files.isEmpty() ? null : files.getFirst();
    }

    Photo readPhoto(String fileId) { return new Photo(store.read(UUID.fromString(fileId), gate)); }

    // ---- Internals ----

    private Ride ride(String id, String actor, boolean lock) {
        var rows = jdbc.query("SELECT r.client_account_id,r.driver_account_id,r.state,r.ended_at," + DANGER + " FROM ride_reservation r WHERE r.gate_hash=? AND r.id=? "
                + "AND (r.client_account_id=? OR r.driver_account_id=?)" + (lock ? " FOR UPDATE OF r" : ""),
                (rs, n) -> new Ride(rs.getString(1), rs.getString(2), rs.getString(3), rs.getObject(4) == null ? null
                        : rs.getObject(4, LocalDateTime.class).toInstant(ZoneOffset.UTC), rs.getString(5)), gate, id, actor, actor);
        return rows.isEmpty() ? null : rows.getFirst();
    }

    /** Open ride, or over for less than {@link #AFTER_RIDE}, within the counts of this sender: {@link #MAX_TEXTS} texts, {@link #MAX_PHOTOS} photos, {@link #PER_MINUTE} a minute. */
    private FileException.Code refusal(Ride ride, String id, String role, String kind, Instant now) {
        if (!ride.open(now, role)) return FileException.Code.NOT_EDITABLE;
        Integer ofKind = jdbc.queryForObject("SELECT COUNT(*) FROM ride_message WHERE gate_hash=? AND reservation_id=? AND sender_role=? AND kind=?",
                Integer.class, gate, id, role, kind);
        if (ofKind != null && ofKind >= ("text".equals(kind) ? MAX_TEXTS : MAX_PHOTOS)) return FileException.Code.TOO_MANY_ATTEMPTS;
        Integer recent = jdbc.queryForObject("SELECT COUNT(*) FROM ride_message WHERE gate_hash=? AND reservation_id=? AND sender_role=? AND created_at>?",
                Integer.class, gate, id, role, sql(now.minus(Duration.ofMinutes(1))));
        return recent != null && recent >= PER_MINUTE ? FileException.Code.TOO_MANY_ATTEMPTS : null;
    }

    /** The message already recorded under this key: itself (replay), or a view without id when the content differs. */
    private MessageView replay(String request, String payload, String rideId, String viewerRole) {
        var rows = jdbc.query("SELECT id,sender_role,kind,key_id,text_cipher,created_at,payload_mac FROM ride_message WHERE gate_hash=? AND request_mac=?",
                (rs, n) -> payload.equals(rs.getString(7))
                        ? view(rideId, rs.getString(1), rs.getString(2), rs.getString(3), rs.getString(4), rs.getBytes(5),
                                rs.getObject(6, LocalDateTime.class), viewerRole, true)
                        : new MessageView(null, null, null, null, null, false, true),
                gate, request);
        return rows.isEmpty() ? null : rows.getFirst();
    }

    private MessageView view(String rideId, String id, String by, String kind, String keyId, byte[] cipher, LocalDateTime at,
            String viewerRole, boolean replay) {
        String text = null;
        if (cipher != null) {
            text = crypto.keyId().equals(keyId)
                    ? new String(crypto.decrypt(cipher, textAad(rideId, id, keyId)), StandardCharsets.UTF_8) : "";
        }
        return new MessageView(UUID.fromString(id), by, kind, text, at.toInstant(ZoneOffset.UTC), by.equals(viewerRole), replay);
    }

    private byte[] textAad(String rideId, String messageId, String keyId) {
        return ProfileCrypto.aad("waka-ride-message-v1", gate, rideId, messageId, keyId);
    }
    private static FileException invalid() { return new FileException(FileException.Code.INVALID_REQUEST); }
    private static Instant micros(Instant instant) { return instant.truncatedTo(ChronoUnit.MICROS); }
    private static LocalDateTime sql(Instant value) { return LocalDateTime.ofInstant(value, ZoneOffset.UTC); }
    /** Direction overrides (U+202A to U+202E, U+2066 to U+2069) would show a text in another order than written. */
    private static boolean bidiControl(int c) { return (c >= 0x202A && c <= 0x202E) || (c >= 0x2066 && c <= 0x2069); }

    private static <T> T unwrap(Outcome<T> outcome) {
        if (outcome.refusal != null) throw new FileException(outcome.refusal);
        return outcome.value;
    }

    @Override public String toString() { return "RideChatService[REDACTED]"; }
}
