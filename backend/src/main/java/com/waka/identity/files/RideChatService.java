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
import org.springframework.jdbc.core.JdbcTemplate;

/**
 * Founder, 9 December 2026: messages inside the app between a city ride's client and its driver, so that no phone
 * number has to circulate. Open from the driver's acceptance to the end of the ride; ready-made or free text (no phone
 * number, link or e-mail address) and photos to show where one stands (re-encoded without metadata such as the GPS
 * position, stored encrypted). Only the ride's two parties read them; they are kept {@link #KEPT} for disputes.
 */
public final class RideChatService {
    public static final Set<String> OPEN_STATES = Set.of("awaiting_payment", "confirmed", "driver_arrived", "boarded");
    public static final int MAX_LINES = 10, MAX_TEXT = 300, MAX_TEXTS = 60, MAX_PHOTOS = 6, PER_MINUTE = 12, LISTED = 200;
    public static final Duration KEPT = Duration.ofDays(90);
    /** {@code by}: client or driver; {@code mine}: sent by the account reading. A photo has no text. */
    public record MessageView(UUID messageId, String by, String kind, String text, Instant at, boolean mine, boolean idempotentReplay) {
        @Override public String toString() { return "MessageView[REDACTED]"; }
    }
    public record Photo(byte[] jpeg) {
        @Override public String toString() { return "Photo[REDACTED]"; }
    }
    private record Ride(String client, String driver, String state) {
        String role(String actor) { return actor.equals(client) ? "client" : "driver"; }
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

    public RideChatService(PersistentSessionService sessions, JdbcTemplate jdbc, PrivateFileStore store, ProfileCrypto crypto) {
        this.sessions = Objects.requireNonNull(sessions);
        this.jdbc = Objects.requireNonNull(jdbc);
        this.store = Objects.requireNonNull(store);
        this.crypto = Objects.requireNonNull(crypto);
        if (!sessions.usesDataSource(jdbc.getDataSource())) throw new IllegalArgumentException("FILES_DEPENDENCIES_MISMATCH");
        if (store.reusesSessionKey(sessions) || crypto.reusesSessionKey(sessions)) throw new IllegalArgumentException("FILES_SESSION_KEY_REUSE");
        this.gate = sessions.identityGateHash();
    }

    /** The ride's messages, oldest first (the last {@link #LISTED}); anyone but its two parties gets NOT_FOUND. */
    public List<MessageView> messages(char[] token, String client, UUID rideId) {
        if (rideId == null) throw invalid();
        return unwrap(sessions.withAuthenticatedRead(token, client, session -> {
            String actor = session.accountId().toString();
            Ride ride = ride(rideId.toString(), actor, false);
            if (ride == null) return new Outcome<List<MessageView>>(null, FileException.Code.NOT_FOUND);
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
        return unwrap(sessions.withAuthenticatedSession(token, client, session -> {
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
            UUID messageId = UUID.randomUUID();
            byte[] cipher = crypto.encrypt(clean.getBytes(StandardCharsets.UTF_8), textAad(id, messageId.toString(), crypto.keyId()));
            jdbc.update("INSERT INTO ride_message (gate_hash,id,reservation_id,sender_role,kind,key_id,text_cipher,request_mac,payload_mac,"
                    + "created_at,erase_after) VALUES (?,?,?,?,'text',?,?,?,?,?,?)",
                    gate, messageId.toString(), id, ride.role(actor), crypto.keyId(), cipher, request, payload, sql(now), sql(now.plus(KEPT)));
            signals.rideOnceKept(jdbc, gate, id);
            return new Outcome<>(new MessageView(messageId, ride.role(actor), "text", clean, now, true, false), null);
        }));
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
                UUID messageId = UUID.randomUUID();
                jdbc.update("INSERT INTO ride_message (gate_hash,id,reservation_id,sender_role,kind,key_id,photo_file_id,request_mac,payload_mac,"
                        + "created_at,erase_after) VALUES (?,?,?,?,'photo',?,?,?,?,?,?)",
                        gate, messageId.toString(), id, ride.role(actor), store.keyId(), fileId.toString(), request, payload, sql(now), sql(now.plus(KEPT)));
                signals.rideOnceKept(jdbc, gate, id);
                return new Outcome<>(new MessageView(messageId, ride.role(actor), "photo", null, now, true, false), null);
            }));
            kept = !sent.idempotentReplay();
            return sent;
        } finally {
            Arrays.fill(photo.jpeg(), (byte) 0);
            if (!kept) store.deleteQuietly(fileId);
        }
    }

    /** The photo of a message, for the ride's two parties only. */
    public Photo photo(char[] token, String client, UUID rideId, UUID messageId) {
        if (rideId == null || messageId == null) throw invalid();
        String fileId = unwrap(sessions.withAuthenticatedRead(token, client, session -> {
            String actor = session.accountId().toString();
            if (ride(rideId.toString(), actor, false) == null) return new Outcome<String>(null, FileException.Code.NOT_FOUND);
            var files = jdbc.queryForList("SELECT photo_file_id FROM ride_message WHERE gate_hash=? AND id=? AND reservation_id=? AND kind='photo'",
                    String.class, gate, messageId.toString(), rideId.toString());
            return files.isEmpty() ? new Outcome<String>(null, FileException.Code.NOT_FOUND) : new Outcome<>(files.getFirst(), null);
        }));
        return new Photo(store.read(UUID.fromString(fileId), gate));
    }

    /** Messages older than {@link #KEPT}: their rows, then their photo files, are erased. Returns how many. */
    public int sweep(Instant now, int limit) {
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
     */
    public static final String FROM_OTHER = "(SELECT COUNT(*) FROM ride_message m WHERE m.gate_hash=r.gate_hash AND m.reservation_id=r.id "
            + "AND m.sender_role<>IF(r.client_account_id=?,'client','driver'))";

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
        var rows = jdbc.query("SELECT client_account_id,driver_account_id,state FROM ride_reservation WHERE gate_hash=? AND id=? "
                + "AND (client_account_id=? OR driver_account_id=?)" + (lock ? " FOR UPDATE" : ""),
                (rs, n) -> new Ride(rs.getString(1), rs.getString(2), rs.getString(3)), gate, id, actor, actor);
        return rows.isEmpty() ? null : rows.getFirst();
    }

    /** Open ride, within the counts of this sender: {@link #MAX_TEXTS} texts, {@link #MAX_PHOTOS} photos, {@link #PER_MINUTE} a minute. */
    private FileException.Code refusal(Ride ride, String id, String role, String kind, Instant now) {
        if (!OPEN_STATES.contains(ride.state)) return FileException.Code.NOT_EDITABLE;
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
