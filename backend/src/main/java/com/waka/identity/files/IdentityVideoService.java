package com.waka.identity.files;

import com.waka.identity.admin.AdminFunction;
import com.waka.identity.admin.FounderShield;
import com.waka.identity.admin.PersistentAdminService;
import com.waka.identity.session.PersistentSessionService;
import java.time.Duration;
import java.time.Instant;
import java.time.LocalDateTime;
import java.time.ZoneOffset;
import java.util.ArrayList;
import java.util.Arrays;
import java.util.HashSet;
import java.util.LinkedHashMap;
import java.util.List;
import java.util.Map;
import java.util.Objects;
import java.util.Set;
import java.util.UUID;
import org.springframework.jdbc.core.JdbcTemplate;

/**
 * The identity video (founder, 6 December 2026): the person films themself holding their identity card, easy to read.
 * Required in a driver's file, optional for a client; one account, one video at a time.
 * <ul>
 *   <li>The owner sends it with the explicit consent of the current wording ({@link #CONSENT_VERSION}, law n° 2024/017:
 *   a filmed face is sensitive data). Five sendings in 24 hours at most; once accepted, nothing more is sent.</li>
 *   <li>Examiners (ADMISSION only) see the waiting videos, never their own, watch one (each viewing is written to the
 *   audit journal) and accept or refuse it with a reason from a fixed list.</li>
 *   <li>The content is erased 30 days after the decision, or at once when a newer video replaces one never examined;
 *   the decision, its date, its reason and the examiner stay. An hourly sweep does the erasing and removes any file of
 *   this folder that no row still needs.</li>
 * </ul>
 * The session and the quota are checked before the server reads a single byte of the video: {@link #admit} runs before
 * the body is even received, and {@link #upload} checks them again.
 */
public final class IdentityVideoService {
    public static final String CONSENT_VERSION = "identity-video-v1";
    public static final int SENDINGS_PER_DAY = 5;
    public static final Duration KEPT_AFTER_DECISION = Duration.ofDays(30);
    /** The reasons of a refusal, with the sentence the person reads. */
    public static final Map<String, String> REASONS;
    static {
        Map<String, String> reasons = new LinkedHashMap<>();
        reasons.put("CARD_UNREADABLE", "Ta carte d'identité n'est pas lisible : approche-la de la caméra, dans un endroit bien éclairé.");
        reasons.put("CARD_MISSING", "Ta carte d'identité n'apparaît pas dans la vidéo : montre-la bien, près de ton visage puis près de la caméra.");
        reasons.put("FACE_NOT_VISIBLE", "Ton visage n'est pas bien visible : filme-toi de face, sans lunettes de soleil ni casquette.");
        reasons.put("PERSON_MISMATCH", "Le visage de la vidéo ne correspond pas à la photo de la carte d'identité.");
        reasons.put("CARD_EXPIRED", "La carte d'identité montrée n'est plus valide.");
        reasons.put("NAME_MISMATCH", "Le nom sur la carte d'identité ne correspond pas à celui de ton dossier.");
        reasons.put("VIDEO_UNUSABLE", "La vidéo ne permet pas de vérifier ton identité : refais-la en suivant les conseils.");
        REASONS = java.util.Collections.unmodifiableMap(reasons);
    }
    static final Duration ORPHAN_AGE = Duration.ofHours(1);

    /** {@code state}: none, received, accepted or refused. */
    public record Status(String state, UUID videoId, String reasonCode, String reason, Instant sentAt, Instant decidedAt,
            int sendingsLeft, boolean idempotentReplay) { }
    /** {@code person}: driver (a driver's file was sent) or client. */
    public record QueueItem(UUID videoId, String person, UUID applicationId, Instant sentAt, int durationMs, int byteSize,
            int width, int height) { }
    public record Decision(UUID videoId, String state, String reasonCode, Instant decidedAt, Instant eraseAfter, boolean idempotentReplay) { }
    public record Content(String container, byte[] bytes) {
        @Override public String toString() { return "Content[REDACTED]"; }
    }
    public record Sweep(int erased, int orphans, int failed) { }
    private record Outcome<T>(T value, FileException.Code refusal) { }
    private record Row(UUID id, UUID account, String state, boolean current, String container, Instant erased) { }

    private final PersistentSessionService sessions;
    private final JdbcTemplate jdbc;
    private final PrivateFileStore store;
    private final PersistentAdminService admin;
    private final String gate;
    private volatile java.util.function.Consumer<UUID> refusals = person -> { };

    public IdentityVideoService(PersistentSessionService sessions, JdbcTemplate jdbc, PrivateFileStore store, PersistentAdminService admin) {
        this.sessions = Objects.requireNonNull(sessions);
        this.jdbc = Objects.requireNonNull(jdbc);
        this.store = Objects.requireNonNull(store);
        this.admin = admin;
        if (!sessions.usesDataSource(jdbc.getDataSource())) throw new IllegalArgumentException("FILES_DEPENDENCIES_MISMATCH");
        if (store.reusesSessionKey(sessions)) throw new IllegalArgumentException("FILES_SESSION_KEY_REUSE");
        this.gate = sessions.identityGateHash();
    }

    /** K82: who tells the person that the video is to make again, once the refusal is kept. */
    public void useRefusalAlerts(java.util.function.Consumer<UUID> alerts) { refusals = Objects.requireNonNull(alerts); }

    /** The caller's own verification. */
    public Status status(char[] token, String client) {
        return sessions.withAuthenticatedSession(token, client, session -> status(session.accountId(), session.serverTime(), false));
    }

    /**
     * Sends a new video. {@code consent} must be {@link #CONSENT_VERSION}; {@code declaredType} one of
     * {@link VideoSanitizer#TYPES}. The same key with the same video gives the same answer again.
     */
    public Status upload(char[] token, String client, UUID key, String consent, String declaredType, byte[] received) {
        if (key == null || declaredType == null || !VideoSanitizer.TYPES.contains(declaredType) || received == null) {
            throw new FileException(FileException.Code.INVALID_REQUEST);
        }
        if (!CONSENT_VERSION.equals(consent)) throw new FileException(FileException.Code.CONSENT_REQUIRED);
        // Session, quota and state first: an unknown caller, or one over the limit, never makes the server read the video.
        admit(token, client, key);
        VideoSanitizer.Checked video = VideoSanitizer.check(received, declaredType);
        UUID fileId = UUID.randomUUID();
        store.write(fileId, gate, video.bytes());
        boolean kept = false;
        List<UUID> replaced = new ArrayList<>();
        try {
            Outcome<Status> outcome = sessions.withAuthenticatedSession(token, client, session -> {
                UUID account = session.accountId();
                String actor = account.toString();
                Instant now = session.serverTime();
                String request = store.mac("identity-video-request-v1", actor, key.toString());
                String payload = store.mac("identity-video-payload-v1", actor, consent, declaredType,
                        store.contentMac("identity-video-received-v1", received));
                var previous = jdbc.query("SELECT payload_mac FROM identity_video WHERE gate_hash=? AND request_mac=? FOR UPDATE",
                        (rs, n) -> rs.getString(1), gate, request);
                if (!previous.isEmpty()) {
                    if (!payload.equals(previous.getFirst())) return new Outcome<Status>(null, FileException.Code.IDEMPOTENCY_KEY_REUSED);
                    return new Outcome<>(status(account, now, true), null);
                }
                // The account row is locked first, so that two sendings of the same person are counted one after the other.
                jdbc.query("SELECT id FROM identity_account WHERE gate_hash=? AND id=? FOR UPDATE", (rs, n) -> rs.getString(1), gate, actor);
                FileException.Code refusal = refusal(account, now);
                if (refusal != null) return new Outcome<Status>(null, refusal);
                for (Row current : jdbc.query("SELECT id,account_id,state,current_marker,container,content_erased_at FROM identity_video "
                        + "WHERE gate_hash=? AND account_id=? AND current_marker=1 FOR UPDATE", IdentityVideoService::row, gate, actor)) {
                    if ("received".equals(current.state)) {
                        // Never examined: its content goes at once.
                        jdbc.update("UPDATE identity_video SET current_marker=NULL,superseded_at=?,erase_after=?,content_erased_at=? WHERE gate_hash=? AND id=?",
                                sql(now), sql(now), sql(now), gate, current.id.toString());
                        replaced.add(current.id);
                    } else {
                        // Refused: kept until 30 days after its decision, as decided.
                        jdbc.update("UPDATE identity_video SET current_marker=NULL,superseded_at=? WHERE gate_hash=? AND id=?",
                                sql(now), gate, current.id.toString());
                    }
                }
                jdbc.update("INSERT INTO identity_video (gate_hash,id,account_id,current_marker,state,container,byte_size,duration_ms,width,height,"
                        + "consent_version,key_id,request_mac,payload_mac,created_at) VALUES (?,?,?,1,'received',?,?,?,?,?,?,?,?,?,?)",
                        gate, fileId.toString(), actor, video.container(), video.bytes().length, video.durationMs(), video.width(), video.height(),
                        consent, store.keyId(), request, payload, sql(now));
                jdbc.update("INSERT INTO audit_event (occurred_at,event_type,actor_ref,actor_scope,object_type,object_ref,reason_code,outcome,correlation_ref) VALUES (?,?,?,?,?,?,?,?,?)",
                        sql(now), "IDENTITY_VIDEO_SENT", actor, "OWNER", "identity_video", fileId.toString(), CONSENT_VERSION, "GRANTED", null);
                return new Outcome<>(status(account, now, false), null);
            });
            if (outcome.refusal != null) throw new FileException(outcome.refusal);
            kept = !outcome.value.idempotentReplay();
            return outcome.value;
        } finally {
            Arrays.fill(video.bytes(), (byte) 0);
            if (!kept) { store.deleteQuietly(fileId); replaced.clear(); }
            for (UUID old : replaced) store.deleteQuietly(old);
        }
    }

    /**
     * Security review of 7 December (point 4): called before the server receives the video, so that an unknown caller,
     * or one over the limit, never makes it hold 10 MiB in memory. A key already used is let through: its answer is given again.
     */
    public void admit(char[] token, String client, UUID key) {
        if (key == null) throw new FileException(FileException.Code.INVALID_REQUEST);
        Outcome<Boolean> allowed = sessions.withAuthenticatedSession(token, client, session -> {
            String actor = session.accountId().toString();
            String request = store.mac("identity-video-request-v1", actor, key.toString());
            if (!jdbc.queryForList("SELECT id FROM identity_video WHERE gate_hash=? AND request_mac=?", String.class, gate, request).isEmpty()) {
                return new Outcome<>(Boolean.TRUE, null);
            }
            FileException.Code refusal = refusal(session.accountId(), session.serverTime());
            return refusal == null ? new Outcome<>(Boolean.TRUE, null) : new Outcome<Boolean>(null, refusal);
        });
        if (allowed.refusal != null) throw new FileException(allowed.refusal);
    }

    /**
     * ADMISSION: the videos waiting for a decision, oldest first, never the examiner's own. Security review of 7 December
     * (point 2): only content still kept, of an account still open, so that closed accounts never fill the list.
     */
    public List<QueueItem> queue(char[] token, String client, char[] adminToken) {
        Outcome<List<QueueItem>> outcome = admin().withAdmin(token, client, adminToken, AdminFunction.ADMISSION, (session, context) ->
                new Outcome<>(jdbc.query("SELECT v.id,v.created_at,v.duration_ms,v.byte_size,v.width,v.height,"
                        + "(SELECT a.id FROM driver_application a WHERE a.gate_hash=v.gate_hash AND a.account_id=v.account_id AND a.state<>'draft' "
                        + "ORDER BY a.submitted_at DESC,a.id LIMIT 1) AS application_id FROM identity_video v "
                        + "WHERE v.gate_hash=? AND v.state='received' AND v.current_marker=1 AND v.content_erased_at IS NULL"
                        + (context.allows(AdminFunction.HABILITATIONS) ? "" : " AND v.account_id<>?" + FounderShield.outside("v.gate_hash", "v.account_id")) + " "
                        + "AND v.erase_after IS NULL AND EXISTS (SELECT 1 FROM identity_account acc WHERE acc.gate_hash=v.gate_hash "
                        + "AND acc.id=v.account_id AND acc.status='ACTIVE') ORDER BY v.created_at,v.id LIMIT 50",
                        (rs, n) -> {
                            String application = rs.getString("application_id");
                            return new QueueItem(UUID.fromString(rs.getString("id")), application == null ? "client" : "driver",
                                    application == null ? null : UUID.fromString(application), instant(rs.getObject("created_at", LocalDateTime.class)),
                                    rs.getInt("duration_ms"), rs.getInt("byte_size"), rs.getInt("width"), rs.getInt("height"));
                        }, context.allows(AdminFunction.HABILITATIONS) ? new Object[] { gate } : new Object[] { gate, context.accountId().toString() }), null),
                code -> new Outcome<List<QueueItem>>(null, adminRefusal(code)));
        if (outcome.refusal != null) throw new FileException(outcome.refusal);
        return outcome.value;
    }

    /** ADMISSION: the identity video of one person whose driver file is examined (the latest current one), or null. */
    public record ForFile(UUID videoId, String state, String reasonCode, boolean contentAvailable) { }

    /** Never the examiner's own; the founder's own is his alone, as his file (16 and 30 December 2026). */
    private boolean readable(Row row, PersistentAdminService.AdminContext context) {
        return context.allows(AdminFunction.HABILITATIONS)
                || !row.account.equals(context.accountId()) && !FounderShield.covers(jdbc, gate, row.account.toString(), context);
    }

    /** ADMISSION: watches a video whose content is still kept, never their own; every viewing is in the audit journal. */
    public Content examinationContent(char[] token, String client, char[] adminToken, UUID videoId) {
        if (videoId == null) throw new FileException(FileException.Code.INVALID_REQUEST);
        Outcome<Row> outcome = admin().withAdmin(token, client, adminToken, AdminFunction.ADMISSION, (session, context) -> {
            // Content whose erasure is due (a closed account, the 30 days passed) is no longer shown, even before the sweep.
            var rows = jdbc.query("SELECT id,account_id,state,current_marker,container,content_erased_at FROM identity_video WHERE gate_hash=? AND id=? "
                    + "AND (erase_after IS NULL OR erase_after>?)", IdentityVideoService::row, gate, videoId.toString(), sql(session.serverTime()));
            if (rows.isEmpty() || !readable(rows.getFirst(), context) || rows.getFirst().erased != null) {
                return new Outcome<Row>(null, FileException.Code.NOT_FOUND);
            }
            jdbc.update("INSERT INTO audit_event (occurred_at,event_type,actor_ref,actor_scope,object_type,object_ref,reason_code,outcome,correlation_ref) VALUES (?,?,?,?,?,?,?,?,?)",
                    sql(session.serverTime()), "PRIVATE_FILE_READ", context.accountId().toString(), "ADMISSION", "identity_video",
                    videoId.toString(), "EXAMINATION", "GRANTED", context.adminSessionId().toString());
            return new Outcome<>(rows.getFirst(), null);
        }, code -> new Outcome<Row>(null, adminRefusal(code)));
        if (outcome.refusal != null) throw new FileException(outcome.refusal);
        try {
            return new Content(outcome.value.container, store.read(outcome.value.id, gate));
        } catch (FileException unreadable) {
            // Point 6 of the review: erased by the sweep, or replaced, between the check and the reading.
            Integer kept = jdbc.queryForObject("SELECT COUNT(*) FROM identity_video WHERE gate_hash=? AND id=? AND content_erased_at IS NULL",
                    Integer.class, gate, videoId.toString());
            if (kept == null || kept == 0) throw new FileException(FileException.Code.NOT_FOUND);
            throw unreadable;
        }
    }

    /**
     * ADMISSION: accepts or refuses a waiting video. {@code action}: accept or refuse; a refusal names one of
     * {@link #REASONS}, an acceptance none. The content is then kept 30 days.
     */
    public Decision decide(char[] token, String client, char[] adminToken, UUID videoId, UUID key, String action, String reasonCode) {
        if (videoId == null || key == null || !("accept".equals(action) || "refuse".equals(action))) {
            throw new FileException(FileException.Code.INVALID_REQUEST);
        }
        if ("accept".equals(action) ? reasonCode != null : reasonCode == null || !REASONS.containsKey(reasonCode)) {
            throw new FileException(FileException.Code.INVALID_REQUEST);
        }
        var person = new java.util.concurrent.atomic.AtomicReference<UUID>();
        Outcome<Decision> outcome = admin().withAdmin(token, client, adminToken, AdminFunction.ADMISSION, (session, context) -> {
            String agent = context.accountId().toString();
            Instant now = session.serverTime();
            String request = store.mac("identity-video-decision-request-v1", agent, videoId.toString(), key.toString());
            String payload = store.mac("identity-video-decision-payload-v1", agent, videoId.toString(), action, reasonCode == null ? "" : reasonCode);
            var previous = jdbc.query("SELECT id,decision_payload_mac FROM identity_video WHERE gate_hash=? AND decision_request_mac=? FOR UPDATE",
                    (rs, n) -> new String[] { rs.getString(1), rs.getString(2) }, gate, request);
            if (!previous.isEmpty()) {
                if (!payload.equals(previous.getFirst()[1])) return new Outcome<Decision>(null, FileException.Code.IDEMPOTENCY_KEY_REUSED);
                return new Outcome<>(decision(videoId, true), null);
            }
            var rows = jdbc.query("SELECT id,account_id,state,current_marker,container,content_erased_at FROM identity_video WHERE gate_hash=? AND id=? FOR UPDATE",
                    IdentityVideoService::row, gate, videoId.toString());
            if (rows.isEmpty() || !readable(rows.getFirst(), context)) return new Outcome<Decision>(null, FileException.Code.NOT_FOUND);
            Row row = rows.getFirst();
            if (!"received".equals(row.state) || !row.current || row.erased != null) return new Outcome<Decision>(null, FileException.Code.ALREADY_DECIDED);
            String state = "accept".equals(action) ? "accepted" : "refused";
            int changed = jdbc.update("UPDATE identity_video SET state=?,decided_at=?,decided_by=?,reason_code=?,decision_request_mac=?,decision_payload_mac=?,erase_after=? "
                    + "WHERE gate_hash=? AND id=? AND state='received' AND current_marker=1",
                    state, sql(now), agent, reasonCode, request, payload, sql(now.plus(KEPT_AFTER_DECISION)), gate, videoId.toString());
            if (changed != 1) return new Outcome<Decision>(null, FileException.Code.ALREADY_DECIDED);
            jdbc.update("INSERT INTO audit_event (occurred_at,event_type,actor_ref,actor_scope,object_type,object_ref,reason_code,outcome,correlation_ref) VALUES (?,?,?,?,?,?,?,?,?)",
                    sql(now), "IDENTITY_VIDEO_DECISION", agent, "ADMISSION", "identity_video", videoId.toString(),
                    reasonCode == null ? "ACCEPTED" : reasonCode, state.toUpperCase(java.util.Locale.ROOT), context.adminSessionId().toString());
            person.set(row.account);
            return new Outcome<>(decision(videoId, false), null);
        }, code -> new Outcome<Decision>(null, adminRefusal(code)));
        if (outcome.refusal != null) throw new FileException(outcome.refusal);
        if ("refuse".equals(action) && !outcome.value.idempotentReplay() && person.get() != null) {
            try { refusals.accept(person.get()); }
            catch (RuntimeException untold) { /* the video page says it too */ }
        }
        return outcome.value;
    }

    /**
     * Every hour: erases the content whose time has come (30 days after the decision, or at the account's erasure),
     * then removes the files of this folder that no kept video needs, once older than an hour (a sending in progress
     * writes its file before its row).
     */
    public Sweep sweep(Instant now, int limit) {
        int erased = 0, orphans = 0, failed = 0;
        List<String> due = jdbc.queryForList("SELECT id FROM identity_video WHERE gate_hash=? AND content_erased_at IS NULL AND erase_after IS NOT NULL "
                + "AND erase_after<=? ORDER BY erase_after LIMIT ?", String.class, gate, sql(now), Math.max(1, Math.min(limit, 1000)));
        for (String id : due) {
            if (jdbc.update("UPDATE identity_video SET content_erased_at=? WHERE gate_hash=? AND id=? AND content_erased_at IS NULL",
                    sql(now), gate, id) == 1) {
                store.deleteQuietly(UUID.fromString(id));
                erased++;
            }
        }
        Set<String> kept = new HashSet<>(jdbc.queryForList("SELECT id FROM identity_video WHERE gate_hash=? AND content_erased_at IS NULL",
                String.class, gate));
        for (PrivateFileStore.StoredFile file : store.files()) {
            UUID id = file.id();
            if (id != null && kept.contains(id.toString())) continue;
            if (!file.modifiedAt().isBefore(now.minus(ORPHAN_AGE))) continue;
            if (store.delete(file)) orphans++; else failed++;
        }
        return new Sweep(erased, orphans, failed);
    }

    /** Has this account an accepted identity video (its content may already be erased; the decision stays)? */
    public static boolean accepted(JdbcTemplate jdbc, String gate, UUID account) {
        return !jdbc.queryForList("SELECT id FROM identity_video WHERE gate_hash=? AND account_id=? AND state='accepted' LIMIT 1",
                String.class, gate, account.toString()).isEmpty();
    }

    /** For a driver's file under examination: the person's current video (or, failing one, the accepted one), or null. */
    public static ForFile forFile(JdbcTemplate jdbc, String gate, UUID account) {
        var rows = jdbc.query("SELECT id,state,reason_code,content_erased_at FROM identity_video WHERE gate_hash=? AND account_id=? "
                + "AND (current_marker=1 OR state='accepted') ORDER BY current_marker IS NULL,created_at DESC LIMIT 1",
                (rs, n) -> new ForFile(UUID.fromString(rs.getString(1)), rs.getString(2), rs.getString(3), rs.getObject(4) == null),
                gate, account.toString());
        return rows.isEmpty() ? null : rows.getFirst();
    }

    private FileException.Code refusal(UUID account, Instant now) {
        if (accepted(jdbc, gate, account)) return FileException.Code.ALREADY_VERIFIED;
        return sendingsLeft(account, now) <= 0 ? FileException.Code.TOO_MANY_ATTEMPTS : null;
    }

    private int sendingsLeft(UUID account, Instant now) {
        Long sent = jdbc.queryForObject("SELECT COUNT(*) FROM identity_video WHERE gate_hash=? AND account_id=? AND created_at>?",
                Long.class, gate, account.toString(), sql(now.minus(Duration.ofHours(24))));
        return (int) Math.max(0, SENDINGS_PER_DAY - (sent == null ? 0 : sent));
    }

    private Status status(UUID account, Instant now, boolean replay) {
        var rows = jdbc.query("SELECT id,state,reason_code,created_at,decided_at FROM identity_video WHERE gate_hash=? AND account_id=? "
                + "AND (current_marker=1 OR state='accepted') ORDER BY state='accepted' DESC,created_at DESC LIMIT 1",
                (rs, n) -> new Status(rs.getString("state"), UUID.fromString(rs.getString("id")), rs.getString("reason_code"),
                        rs.getString("reason_code") == null ? null : REASONS.get(rs.getString("reason_code")),
                        instant(rs.getObject("created_at", LocalDateTime.class)),
                        rs.getObject("decided_at") == null ? null : instant(rs.getObject("decided_at", LocalDateTime.class)), 0, replay),
                gate, account.toString());
        int left = rows.isEmpty() || !"accepted".equals(rows.getFirst().state()) ? sendingsLeft(account, now) : 0;
        if (rows.isEmpty()) return new Status("none", null, null, null, null, null, left, replay);
        Status s = rows.getFirst();
        return new Status(s.state(), s.videoId(), s.reasonCode(), s.reason(), s.sentAt(), s.decidedAt(), left, replay);
    }

    private Decision decision(UUID videoId, boolean replay) {
        return jdbc.queryForObject("SELECT state,reason_code,decided_at,erase_after FROM identity_video WHERE gate_hash=? AND id=?",
                (rs, n) -> new Decision(videoId, rs.getString(1), rs.getString(2), instant(rs.getObject(3, LocalDateTime.class)),
                        instant(rs.getObject(4, LocalDateTime.class)), replay), gate, videoId.toString());
    }

    private static Row row(java.sql.ResultSet rs, int n) throws java.sql.SQLException {
        LocalDateTime erased = rs.getObject("content_erased_at", LocalDateTime.class);
        return new Row(UUID.fromString(rs.getString("id")), UUID.fromString(rs.getString("account_id")), rs.getString("state"),
                rs.getObject("current_marker") != null, rs.getString("container"), erased == null ? null : instant(erased));
    }
    private PersistentAdminService admin() {
        if (admin == null) throw new FileException(FileException.Code.SERVICE_UNAVAILABLE);
        return admin;
    }
    private static FileException.Code adminRefusal(com.waka.identity.admin.AdminException.Code code) {
        return switch (code) {
            case NOT_AUTHORIZED -> FileException.Code.NOT_AUTHORIZED;
            case INVALID_ADMIN_SESSION -> FileException.Code.INVALID_ADMIN_SESSION;
            default -> FileException.Code.SERVICE_UNAVAILABLE;
        };
    }
    private static LocalDateTime sql(Instant value) { return LocalDateTime.ofInstant(value, ZoneOffset.UTC); }
    private static Instant instant(LocalDateTime value) { return value.toInstant(ZoneOffset.UTC); }
    @Override public String toString() { return "IdentityVideoService[REDACTED]"; }
}
