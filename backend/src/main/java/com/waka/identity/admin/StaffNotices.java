package com.waka.identity.admin;

import com.waka.finance.MoneySeals;
import com.waka.identity.admin.PersistentAdminService.AdminContext;
import com.waka.identity.admin.StaffNoticeKind.Member;
import com.waka.identity.admin.StaffNoticeKind.Subject;
import com.waka.identity.admin.StaffNoticeKind.Waiting;
import com.waka.identity.profile.ProfileCrypto;
import com.waka.identity.session.PersistentSessionService.AuthenticatedSession;
import com.waka.identity.session.RateWindows;
import com.waka.notifications.PushSender;
import com.waka.notifications.WebPushSender;
import java.nio.charset.StandardCharsets;
import java.sql.ResultSet;
import java.sql.SQLException;
import java.time.Clock;
import java.time.Duration;
import java.time.Instant;
import java.time.LocalDateTime;
import java.time.ZoneId;
import java.time.ZoneOffset;
import java.time.ZonedDateTime;
import java.time.temporal.ChronoUnit;
import java.util.ArrayList;
import java.util.Arrays;
import java.util.Collection;
import java.util.Collections;
import java.util.EnumMap;
import java.util.EnumSet;
import java.util.HashMap;
import java.util.HashSet;
import java.util.HexFormat;
import java.util.LinkedHashMap;
import java.util.LinkedHashSet;
import java.util.List;
import java.util.Locale;
import java.util.Map;
import java.util.Objects;
import java.util.Set;
import java.util.UUID;
import java.util.function.BiFunction;
import java.util.function.BooleanSupplier;
import java.util.function.Supplier;
import javax.crypto.Mac;
import javax.crypto.spec.SecretKeySpec;
import org.springframework.jdbc.core.JdbcTemplate;
import org.springframework.transaction.PlatformTransactionManager;
import org.springframework.transaction.TransactionDefinition;
import org.springframework.transaction.support.TransactionTemplate;

/**
 * K61. Founder, 16 December 2026: « je veux etre notifié par mon compte admin et que les autres membre le soit aussi sur ce
 * qui concerne leur travail ». His four choices the same day: everything for him, with one switch per subject; on the phone
 * and in a bell of the administration; a reported danger or stopped withdrawals at any hour, everything else from 7:00 to
 * 21:00 in Douala and what came at night in one notification in the morning; one short sound for those two, silence for the rest.
 *
 * <p>A round, twice a minute, compares what waits now (the same conditions as the administration's pages,
 * {@link StaffNoticeKind}) with what was already told, so a restart or a second server forgets and repeats nothing. Who is
 * told is chosen from the sealed functions only, and asked again when the list is read and when a phone is notified: a
 * right taken away closes the notifications with it. No text carries a name, a phone
 * number or what somebody paid; K108's alone says figures, those of the payment provider's price list.
 */
public final class StaffNotices {
    public static final ZoneId DOUALA = ZoneId.of("Africa/Douala");
    static final int DAY_STARTS = 7, DAY_ENDS = 21, MAX_DEVICES = 5, LISTED = 100, MAX_TRIES = 20, REACHED = 190;
    /** Two ordinary notifications on the same phones are at least this far apart: what comes in between leaves together. */
    static final Duration SPACING = Duration.ofMinutes(10);
    /** A notification taken by a server that stopped before sending it is taken again after this. */
    static final Duration TAKEN_FOR = Duration.ofMinutes(5);
    /**
     * The withdrawals are told stopped once they have been for this long: a passing doubt stops them too, and the control
     * that clears it needs two minutes, then up to one round of its own (LedgerGuard.DOUBT, MoneyControls).
     */
    static final Duration SETTLED = Duration.ofMinutes(3);
    /** After {@link #MAX_TRIES} tries in a row, a phone nothing reaches is tried again this far apart, as long as the thing waits unread. */
    static final Duration SLOWER = Duration.ofMinutes(10);
    /** How often what already waits is told to somebody who arrived, changed post or turned a subject on again since. */
    static final Duration CATCH_UP = Duration.ofMinutes(5);
    /** What was handled stays in the list this long, then goes. */
    static final Duration KEPT = Duration.ofDays(30);
    /** The two kinds a phone receives; the administration's worker (web/push-sw.js) rings for the second one only. */
    public static final String ORDINARY = "staff_notice", URGENT = "staff_urgent";
    private static final String TOKEN_MAC = "waka-staff-push-token-v1", TOKEN_AAD = "waka-staff-push-v1";
    private static final List<String> URGENT_KINDS = Arrays.stream(StaffNoticeKind.values()).filter(StaffNoticeKind::urgent).map(Enum::name).toList();

    /** {@code many}: the words after a number, for several of the same kind; {@code done}: handled since. */
    public record Notice(UUID id, String kind, String text, String many, String section, boolean urgent, Instant since, boolean read, boolean done) { }
    /** {@code asOf}: what {@link #read} is told once these were shown. */
    public record Page(List<Notice> notices, Instant asOf) { }
    public record Unread(int count, boolean urgent) { }
    public record SubjectView(String code, String label, boolean on, boolean always) { }
    /** {@code refusedSince}: the last notifications never arrived there, so the person has to turn them on again. */
    public record DeviceView(UUID id, String label, Instant since, Instant refusedSince) { }
    /** {@code publicKey}: null when notifications on phones are unavailable on this server. */
    public record Settings(List<SubjectView> subjects, List<DeviceView> devices, String publicKey, int maxDevices) { }
    /** {@code reached}: whether the confirmation asked for arrived at the push service; null when none was asked. */
    public record Registered(UUID id, Boolean reached) { }
    /** {@code sent}: phones' notifications that left; {@code failure}: the first kind that failed, never a cause or a person. */
    public record Round(int created, int ended, int sent, int failed, String failure) { }
    private record Out<T>(T value, AdminException.Code refusal) { }
    private record Device(String id, String mac, byte[] cipher) { }
    /** What waits before what is done, the urgent before the rest, then the latest: a danger never leaves the list behind newer lines. */
    private static final String LATEST_WAITING_FIRST = " ORDER BY n.open_marker IS NULL,n.kind NOT IN ('" + String.join("','", URGENT_KINDS)
            + "'),n.created_at DESC,n.waiting_since DESC,n.id LIMIT " + LISTED;

    private final PersistentAdminService admin;
    private final JdbcTemplate jdbc;
    private final TransactionTemplate alone;
    private final ProfileCrypto vault;
    private final byte[] macKey;
    private final String publicKey;
    private final PushSender push;
    private final BooleanSupplier withdrawalsStopped;
    private final Clock clock;
    private final String gate;
    private final RateWindows confirmations, registrations;
    private Instant swept, stoppedSince, caughtUp;

    /** @param push null when this server cannot notify phones: the list in the administration works all the same */
    public StaffNotices(PersistentAdminService admin, PlatformTransactionManager manager, ProfileCrypto vault, byte[] macKey, WebPushSender push,
            BooleanSupplier withdrawalsStopped, Clock clock) {
        this(admin, manager, vault, macKey, push == null ? null : push.publicKey(), push, withdrawalsStopped, clock);
    }

    StaffNotices(PersistentAdminService admin, PlatformTransactionManager manager, ProfileCrypto vault, byte[] macKey, String publicKey, PushSender push,
            BooleanSupplier withdrawalsStopped, Clock clock) {
        this.admin = Objects.requireNonNull(admin);
        this.jdbc = admin.jdbc();
        this.gate = admin.gate();
        this.vault = Objects.requireNonNull(vault);
        if (macKey == null || macKey.length < 32) throw new IllegalArgumentException("STAFF_NOTICE_KEY");
        this.macKey = macKey.clone();
        this.publicKey = publicKey;
        this.push = push;
        this.withdrawalsStopped = Objects.requireNonNull(withdrawalsStopped);
        this.clock = Objects.requireNonNull(clock);
        this.confirmations = new RateWindows(clock::millis, new RateWindows.Window(10, Duration.ofHours(1)));
        this.registrations = new RateWindows(clock::millis, new RateWindows.Window(60, Duration.ofHours(1)));
        alone = new TransactionTemplate(Objects.requireNonNull(manager));
        alone.setIsolationLevel(TransactionDefinition.ISOLATION_READ_COMMITTED);
        alone.setPropagationBehavior(TransactionDefinition.PROPAGATION_REQUIRES_NEW);
    }

    // ---- The administration ----

    /** The number on the bell: what still waits and was not read yet. Nothing of a function the person no longer holds is counted. */
    public Unread unread(char[] token, String client, char[] adminToken) {
        return with(token, client, adminToken, (session, context) -> {
            Member me = me(context);
            int[] count = { 0 };
            boolean[] urgent = { false };
            jdbc.query("SELECT n.kind,COUNT(*) FROM staff_notice_recipient r JOIN staff_notice n ON n.gate_hash=r.gate_hash AND n.id=r.notice_id "
                    + "WHERE r.gate_hash=? AND r.account_id=? AND r.read_at IS NULL AND n.open_marker=1 GROUP BY n.kind", rs -> {
                        StaffNoticeKind kind = StaffNoticeKind.parse(rs.getString(1));
                        if (kind == null || !kind.suits(me)) return;
                        count[0] += rs.getInt(2);
                        urgent[0] |= kind.urgent();
                    }, gate, context.accountId().toString());
            return new Out<>(new Unread(count[0], urgent[0]), null);
        });
    }

    /** What waits first, of the functions the person holds at this moment. Reading the list changes nothing. */
    public Page list(char[] token, String client, char[] adminToken) {
        return with(token, client, adminToken, (session, context) -> {
            Instant now = micros(session.serverTime());
            var kinds = kinds(me(context));
            if (kinds.isEmpty()) return new Out<>(new Page(List.of(), now), null);
            var notices = jdbc.query("SELECT n.id,n.kind,n.waiting_since,n.ended_at,r.read_at FROM staff_notice_recipient r "
                    + "JOIN staff_notice n ON n.gate_hash=r.gate_hash AND n.id=r.notice_id WHERE r.gate_hash=? AND r.account_id=? AND n.created_at<=? AND n.kind IN ("
                    + marks(kinds.size()) + ")" + LATEST_WAITING_FIRST, (rs, n) -> {
                        StaffNoticeKind kind = StaffNoticeKind.valueOf(rs.getString(2));
                        return new Notice(UUID.fromString(rs.getString(1)), kind.name(), kind.one, kind.many, kind.section, kind.urgent(),
                                instant(rs.getObject(3, LocalDateTime.class)), rs.getObject(5) != null, rs.getObject(4) != null && !kind.news());
                    }, values(List.of(gate, context.accountId().toString(), sql(now)), kinds));
            // Nothing told after this reading is in it: it stays unread.
            return new Out<>(new Page(List.copyOf(notices), now), null);
        });
    }

    /** The person saw the list given at {@code asOf}: no phone is notified later for those. Only the person's own. */
    public void read(char[] token, String client, char[] adminToken, Instant asOf) {
        if (asOf == null) throw new AdminException(AdminException.Code.INVALID_REQUEST);
        with(token, client, adminToken, (session, context) -> {
            Instant now = micros(session.serverTime());
            String account = context.accountId().toString();
            var kinds = kinds(me(context));
            if (kinds.isEmpty()) return new Out<>(Boolean.TRUE, null);
            // The same lines as the list gave: what did not fit in it was not seen.
            jdbc.update("UPDATE staff_notice_recipient t JOIN (SELECT n.id FROM staff_notice_recipient r JOIN staff_notice n ON n.gate_hash=r.gate_hash "
                    + "AND n.id=r.notice_id WHERE r.gate_hash=? AND r.account_id=? AND n.created_at<=? AND n.kind IN (" + marks(kinds.size()) + ")"
                    + LATEST_WAITING_FIRST + ") shown ON shown.id=t.notice_id SET t.read_at=? WHERE t.gate_hash=? AND t.account_id=? AND t.read_at IS NULL",
                    values(List.of(gate, account, sql(asOf.isAfter(now) ? now : micros(asOf))), kinds, List.of(sql(now), gate, account)));
            return new Out<>(Boolean.TRUE, null);
        });
    }

    /** The subjects of the person's own functions, and the person's own phones. */
    public Settings settings(char[] token, String client, char[] adminToken) {
        return with(token, client, adminToken, (session, context) -> new Out<>(settings(context), null));
    }

    /** Turns one subject on or off, for this person only. The urgent ones cannot be turned off. */
    public Settings choose(char[] token, String client, char[] adminToken, String subject, boolean on) {
        Subject chosen = Subject.of(subject);
        if (chosen == null) throw new AdminException(AdminException.Code.INVALID_REQUEST);
        return with(token, client, adminToken, (session, context) -> {
            if (!subjects(me(context)).contains(chosen)) return new Out<Settings>(null, AdminException.Code.NOT_FOUND);
            if (chosen.urgent) return new Out<Settings>(null, AdminException.Code.INVALID_REQUEST);
            String account = context.accountId().toString();
            if (on) {
                jdbc.update("DELETE FROM staff_notice_mute WHERE gate_hash=? AND account_id=? AND subject=?", gate, account, chosen.code());
            } else {
                Instant now = micros(session.serverTime());
                jdbc.update("INSERT IGNORE INTO staff_notice_mute (gate_hash,account_id,subject,muted_at) VALUES (?,?,?,?)", gate, account, chosen.code(), sql(now));
                // What was already told of it leaves the bell's number, and no phone is notified of it later.
                var kinds = Arrays.stream(StaffNoticeKind.values()).filter(kind -> kind.subject == chosen).map(Enum::name).toList();
                if (!kinds.isEmpty()) jdbc.update("UPDATE staff_notice_recipient r JOIN staff_notice n ON n.gate_hash=r.gate_hash AND n.id=r.notice_id SET r.read_at=? "
                        + "WHERE r.gate_hash=? AND r.account_id=? AND r.read_at IS NULL AND n.kind IN (" + marks(kinds.size()) + ")",
                        values(List.of(sql(now), gate, account), kinds));
            }
            return new Out<>(settings(context), null);
        });
    }

    /**
     * This browser accepted notifications for the person signed in to the administration. Already known, it is the same one
     * (and moves to this person if the phone changed hands). {@code confirm}: one notification at once, so that the person
     * sees it works, after the transaction.
     */
    public Registered register(char[] token, String client, char[] adminToken, String subscription, String userAgent, boolean confirm) {
        if (publicKey == null || push == null) throw new AdminException(AdminException.Code.SERVICE_UNAVAILABLE);
        // A real subscription at a known push service, or nothing: the server calls no other address.
        if (WebPushSender.parse(subscription) == null) throw new AdminException(AdminException.Code.INVALID_REQUEST);
        String mac = mac(subscription), label = PersistentAdminService.deviceLabel(userAgent);
        byte[] plain = subscription.getBytes(StandardCharsets.US_ASCII);
        byte[] cipher;
        try { cipher = vault.encrypt(plain, ProfileCrypto.aad(TOKEN_AAD, gate, mac)); }
        finally { Arrays.fill(plain, (byte) 0); }
        UUID kept = with(token, client, adminToken, (session, context) -> {
            Instant now = micros(session.serverTime());
            String account = context.accountId().toString();
            if (!registrations.take(account).counted() || confirm && !confirmations.take(account).counted()) {
                return new Out<UUID>(null, AdminException.Code.TOO_MANY_REQUESTS);
            }
            var known = jdbc.query("SELECT id,account_id FROM staff_push_device WHERE gate_hash=? AND token_mac=? FOR UPDATE",
                    (rs, n) -> new String[] { rs.getString(1), rs.getString(2) }, gate, mac);
            boolean same = !known.isEmpty() && known.getFirst()[1].equals(account);
            String id = known.isEmpty() ? UUID.randomUUID().toString() : known.getFirst()[0];
            if (same) {
                jdbc.update("UPDATE staff_push_device SET token_cipher=?,key_id=?,label=?,last_seen_at=GREATEST(created_at,?) WHERE gate_hash=? AND id=?",
                        cipher, vault.keyId(), label, sql(now), gate, id);
            } else {
                if (!known.isEmpty()) jdbc.update("DELETE FROM staff_push_device WHERE gate_hash=? AND id=?", gate, id);
                id = UUID.randomUUID().toString();
                jdbc.update("INSERT INTO staff_push_device (gate_hash,id,account_id,token_mac,token_cipher,key_id,label,created_at,last_seen_at) "
                        + "VALUES (?,?,?,?,?,?,?,?,?)", gate, id, account, mac, cipher, vault.keyId(), label, sql(now), sql(now));
                admin.auditEvent(now, "STAFF_NOTICE_DEVICE_ADDED", account, "ADMIN_SESSION", "staff_push_device", id, "AGENT_CHOICE", context.adminSessionId().toString());
            }
            for (String extra : jdbc.queryForList("SELECT id FROM staff_push_device WHERE gate_hash=? AND account_id=? ORDER BY id=? DESC,last_seen_at DESC,id LIMIT 100 OFFSET "
                    + MAX_DEVICES, String.class, gate, account, id)) {
                jdbc.update("DELETE FROM staff_push_device WHERE gate_hash=? AND id=?", gate, extra);
            }
            return new Out<>(UUID.fromString(id), null);
        });
        if (!confirm) return new Registered(kept, null);
        var message = new PushSender.Message("Notifications activées", "Cet appareil te dira ce qui attend dans ton travail.", ORDINARY,
                Map.of("about", "active", "section", "notices"), null, 600, false);
        return new Registered(kept, deliver(new Device(kept.toString(), mac, cipher), message, clock.instant()) == PushSender.Result.SENT);
    }

    /** That phone of the person's own receives nothing more. Somebody else's is « not found ». */
    public void forget(char[] token, String client, char[] adminToken, UUID device) {
        if (device == null) throw new AdminException(AdminException.Code.INVALID_REQUEST);
        with(token, client, adminToken, (session, context) -> {
            String account = context.accountId().toString();
            if (jdbc.update("DELETE FROM staff_push_device WHERE gate_hash=? AND id=? AND account_id=?", gate, device.toString(), account) == 0) {
                return new Out<Boolean>(null, AdminException.Code.NOT_FOUND);
            }
            admin.auditEvent(micros(session.serverTime()), "STAFF_NOTICE_DEVICE_REMOVED", account, "ADMIN_SESSION", "staff_push_device",
                    device.toString(), "AGENT_CHOICE", context.adminSessionId().toString());
            return new Out<>(Boolean.TRUE, null);
        });
    }

    private Settings settings(AdminContext context) {
        String account = context.accountId().toString();
        Set<Subject> muted = muted(account);
        return new Settings(subjects(me(context)).stream()
                .map(subject -> new SubjectView(subject.code(), subject.label, subject.urgent || !muted.contains(subject), subject.urgent)).toList(),
                jdbc.query("SELECT id,label,created_at,failing_since FROM staff_push_device WHERE gate_hash=? AND account_id=? ORDER BY last_seen_at DESC,id",
                        (rs, n) -> new DeviceView(UUID.fromString(rs.getString(1)), rs.getString(2), instant(rs.getObject(3, LocalDateTime.class)),
                                rs.getObject(4) == null ? null : instant(rs.getObject(4, LocalDateTime.class))), gate, account),
                publicKey, MAX_DEVICES);
    }

    /** What this person is told about, in the order of the page. */
    private static Set<Subject> subjects(Member me) {
        var subjects = EnumSet.noneOf(Subject.class);
        for (StaffNoticeKind kind : StaffNoticeKind.values()) if (kind.suits(me)) subjects.add(kind.subject);
        subjects.add(Subject.MESSAGES);
        return subjects;
    }
    private static List<String> kinds(Member me) {
        return Arrays.stream(StaffNoticeKind.values()).filter(kind -> kind.suits(me)).map(Enum::name).toList();
    }
    /** The person signed in, whose functions the administration has just checked. */
    private Member me(AdminContext context) { return member(context.accountId().toString(), Set.copyOf(context.functions())); }
    private Set<Subject> muted(String account) {
        var muted = EnumSet.noneOf(Subject.class);
        jdbc.query("SELECT subject FROM staff_notice_mute WHERE gate_hash=? AND account_id=?", rs -> {
            Subject subject = Subject.of(rs.getString(1));
            if (subject != null && !subject.urgent) muted.add(subject);
        }, gate, account);
        return muted;
    }

    // ---- The round ----

    /** What started to wait is told, what was handled is closed, and the phones are notified. One kind that fails leaves the others. */
    public synchronized Round run(Instant at) {
        Instant now = micros(at);
        int created = 0, ended = 0, failed = 0;
        String failure = null;
        Map<String, Member> team = null;
        for (StaffNoticeKind kind : StaffNoticeKind.values()) {
            try {
                // First: something handled then waiting again between two rounds is told again.
                ended += end(kind, now);
                var fresh = fresh(kind, now);
                if (fresh.isEmpty()) continue;
                if (team == null) team = team();
                created += tell(kind, fresh, team.values(), now);
            } catch (RuntimeException problem) {
                failed++;
                if (failure == null) failure = kind + ":" + problem.getClass().getSimpleName();
            }
        }
        int sent = 0;
        try {
            int[] phones = notifyPhones(now, clock.instant());
            sent = phones[0];
            failed += phones[1];
            if (phones[1] > 0 && failure == null) failure = "PUSH";
            sweep(now);
        } catch (RuntimeException problem) {
            failed++;
            if (failure == null) failure = "PHONES:" + problem.getClass().getSimpleName();
        }
        // After the phones: many things told to a newcomer never delay a danger. They are sent at the next round.
        if (caughtUp == null || !caughtUp.plus(CATCH_UP).isAfter(now)) {
            caughtUp = now;
            Map<String, Member> whole = null;
            var muted = new HashMap<String, Set<Subject>>();
            for (StaffNoticeKind kind : StaffNoticeKind.values()) {
                try {
                    var open = kind.news() ? Map.<String, Waiting>of() : open(kind, now);
                    if (open.isEmpty()) continue;
                    if (whole == null) whole = team();
                    catchUp(kind, open, whole.values(), muted);
                } catch (RuntimeException problem) {
                    failed++;
                    if (failure == null) failure = "CATCH_UP_" + kind + ":" + problem.getClass().getSimpleName();
                }
            }
        }
        return new Round(created, ended, sent, failed, failure);
    }

    private record Fresh(Waiting waiting, Instant since) { }

    /** What waits and was not told yet, oldest first; more than that waits for the next round. Plain reading, no lock. */
    private List<Fresh> fresh(StaffNoticeKind kind, Instant now) {
        if (kind.waiting == null) {
            if (!withdrawalsStopped.getAsBoolean()) {
                stoppedSince = null;
                return List.of();
            }
            // A doubt the control clears by itself wakes nobody up.
            if (stoppedSince == null) stoppedSince = now;
            if (stoppedSince.plus(SETTLED).isAfter(now)) return List.of();
            Integer open = jdbc.queryForObject("SELECT COUNT(*) FROM staff_notice WHERE gate_hash=? AND kind=? AND open_marker=1", Integer.class, gate, kind.name());
            return open != null && open > 0 ? List.of() : List.of(new Fresh(STOPPED, now));
        }
        return jdbc.query("SELECT w.* FROM (" + kind.waiting + ") w WHERE NOT EXISTS (SELECT 1 FROM staff_notice n WHERE n.gate_hash=? AND n.kind=? "
                + "AND n.subject_ref=w.ref AND n.open_marker=1) ORDER BY w.since,w.ref LIMIT 200",
                (rs, n) -> new Fresh(waiting(rs), instant(rs.getObject("since", LocalDateTime.class))),
                values(Arrays.asList(kind.values(gate, now)), List.of(gate, kind.name())));
    }

    private static final Waiting STOPPED = new Waiting("withdrawals", List.of(), null);
    private static Waiting waiting(ResultSet rs) throws SQLException {
        var concerned = new ArrayList<String>();
        String extra = null;
        var columns = rs.getMetaData();
        for (int i = 1; i <= columns.getColumnCount(); i++) {
            String value = switch (columns.getColumnLabel(i)) { case "a", "b", "c", "extra" -> rs.getString(i); default -> null; };
            if (value == null) continue;
            if ("extra".equals(columns.getColumnLabel(i))) extra = value;
            else concerned.add(value);
        }
        return new Waiting(rs.getString("ref"), List.copyOf(concerned), extra);
    }

    /** What was told and still waits, by notice. */
    private Map<String, Waiting> open(StaffNoticeKind kind, Instant now) {
        var open = new LinkedHashMap<String, Waiting>();
        if (kind.waiting == null) {
            jdbc.queryForList("SELECT id FROM staff_notice WHERE gate_hash=? AND kind=? AND open_marker=1", String.class, gate, kind.name())
                    .forEach(id -> open.put(id, STOPPED));
        } else {
            jdbc.query("SELECT w.*,n.id AS notice FROM (" + kind.waiting + ") w JOIN staff_notice n ON n.gate_hash=? AND n.kind=? AND n.subject_ref=w.ref "
                    + "AND n.open_marker=1 LIMIT 5000", rs -> { open.put(rs.getString("notice"), waiting(rs)); },
                    values(Arrays.asList(kind.values(gate, now)), List.of(gate, kind.name())));
        }
        return open;
    }

    /**
     * Who may handle something told before their arrival is told now: a new examiner, a new post, a subject turned on
     * again. Their phones receive one notification for all of it. A piece of news is not told again to somebody who came after.
     */
    private void catchUp(StaffNoticeKind kind, Map<String, Waiting> open, Collection<Member> team, Map<String, Set<Subject>> muted) {
        var told = new HashSet<>(jdbc.queryForList("SELECT CONCAT(r.notice_id,'|',r.account_id) FROM staff_notice_recipient r JOIN staff_notice n "
                + "ON n.gate_hash=r.gate_hash AND n.id=r.notice_id WHERE n.gate_hash=? AND n.kind=? AND n.open_marker=1", String.class, gate, kind.name()));
        for (var one : open.entrySet()) for (Member member : team) {
            if (told.contains(one.getKey() + "|" + member.account()) || !kind.tells(member, one.getValue(), team)) continue;
            if (!kind.urgent() && muted.computeIfAbsent(member.account(), this::muted).contains(kind.subject)) continue;
            jdbc.update("INSERT IGNORE INTO staff_notice_recipient (gate_hash,notice_id,account_id,push_state) VALUES (?,?,?,'due')", gate, one.getKey(), member.account());
        }
    }

    private int tell(StaffNoticeKind kind, List<Fresh> fresh, Collection<Member> team, Instant now) {
        var muted = new HashMap<String, Set<Subject>>();
        int told = 0;
        for (Fresh one : fresh) {
            Boolean first = alone.execute(status -> {
                String id = UUID.randomUUID().toString();
                // The same thing told by another server at the same moment: its line exists, this one adds nothing.
                if (jdbc.update("INSERT IGNORE INTO staff_notice (gate_hash,id,kind,subject_ref,open_marker,waiting_since,created_at) VALUES (?,?,?,?,1,?,?)",
                        gate, id, kind.name(), one.waiting.ref(), sql(one.since.isAfter(now) ? now : one.since), sql(now)) == 0) return false;
                for (Member member : team) {
                    if (!kind.tells(member, one.waiting, team)) continue;
                    if (!kind.urgent() && muted.computeIfAbsent(member.account(), this::muted).contains(kind.subject)) continue;
                    jdbc.update("INSERT INTO staff_notice_recipient (gate_hash,notice_id,account_id,push_state) VALUES (?,?,?,'due')", gate, id, member.account());
                }
                return true;
            });
            if (Boolean.TRUE.equals(first)) told++;
        }
        return told;
    }

    private int end(StaffNoticeKind kind, Instant now) {
        List<String> over;
        if (kind.waiting == null) {
            over = withdrawalsStopped.getAsBoolean() ? List.of()
                    : jdbc.queryForList("SELECT id FROM staff_notice WHERE gate_hash=? AND kind=? AND open_marker=1", String.class, gate, kind.name());
        } else {
            over = jdbc.queryForList("SELECT n.id FROM staff_notice n WHERE n.gate_hash=? AND n.kind=? AND n.open_marker=1 "
                    + "AND NOT EXISTS (SELECT 1 FROM (" + kind.waiting + ") w WHERE w.ref=n.subject_ref) LIMIT 500", String.class,
                    values(List.of(gate, kind.name()), Arrays.asList(kind.values(gate, now))));
        }
        int ended = 0;
        for (String id : over) {
            ended += jdbc.update("UPDATE staff_notice SET open_marker=NULL,ended_at=GREATEST(created_at,?) WHERE gate_hash=? AND id=? AND open_marker=1", sql(now), gate, id);
        }
        return ended;
    }

    /** Everybody who really holds a function today: the seals are checked, so a right written by hand tells nothing to anybody. */
    private Map<String, Member> team() {
        var team = new LinkedHashMap<String, Member>();
        for (String account : jdbc.queryForList("SELECT DISTINCT account_id FROM admin_grant WHERE gate_hash=? AND revoked_at IS NULL ORDER BY account_id",
                String.class, gate)) {
            Member member = member(account);
            if (member != null) team.put(account, member);
        }
        return team;
    }
    /** Null for an account that is not open any more, or that holds nothing. */
    private Member member(String account) {
        if (jdbc.queryForList("SELECT id FROM identity_account WHERE gate_hash=? AND id=? AND status='ACTIVE'", String.class, gate, account).isEmpty()) return null;
        var functions = admin.functionsOf(account);
        return functions.isEmpty() ? null : member(account, Set.copyOf(functions));
    }
    private Member member(String account, Set<AdminFunction> functions) {
        var posts = jdbc.query("SELECT post,post_level FROM admin_staff_post WHERE gate_hash=? AND account_id=?",
                (rs, n) -> new Object[] { StaffPost.parse(rs.getString(1)), StaffPost.parseLevel(rs.getString(2)) }, gate, account);
        boolean sealed = !posts.isEmpty() && MoneySeals.genuine(jdbc, gate, MoneySeals.Kind.POST, account);
        return new Member(account, functions, sealed ? (StaffPost) posts.getFirst()[0] : null, sealed ? (StaffPost.Level) posts.getFirst()[1] : null);
    }

    // ---- The phones ----

    /** {@code reached}: the devices that already received it, while another could not be; {@code tries}: as read, so that nothing sent meanwhile is sent again. */
    private record Due(String notice, String account, StaffNoticeKind kind, Set<String> reached, int tries) { }
    private record Person(List<Due> dues, List<Device> phones, Member member) { }

    /** {sent, failed}: the urgent ones first for everybody, then one notification per person at most for the ordinary work. */
    private int[] notifyPhones(Instant now, Instant started) {
        jdbc.update("UPDATE staff_notice_recipient SET push_state='due' WHERE gate_hash=? AND push_state='sending' AND pushed_at<?", gate, sql(now.minus(TAKEN_FOR)));
        // Read in the bell, or handled by somebody before the phone was told: nothing leaves any more.
        jdbc.update("UPDATE staff_notice_recipient r JOIN staff_notice n ON n.gate_hash=r.gate_hash AND n.id=r.notice_id SET r.push_state='none' "
                + "WHERE r.gate_hash=? AND r.push_state='due' AND (r.read_at IS NOT NULL OR n.open_marker IS NULL)", gate);
        var waiting = new LinkedHashMap<String, List<Due>>();
        jdbc.query("SELECT r.notice_id,r.account_id,n.kind,r.push_reached,r.push_tries FROM staff_notice_recipient r JOIN staff_notice n ON n.gate_hash=r.gate_hash AND n.id=r.notice_id "
                + "WHERE r.gate_hash=? AND r.push_state='due' AND (r.push_tries<? OR r.pushed_at<=?) ORDER BY n.created_at,n.id LIMIT 5000", rs -> {
                    StaffNoticeKind kind = StaffNoticeKind.parse(rs.getString(3));
                    if (kind != null) waiting.computeIfAbsent(rs.getString(2), account -> new ArrayList<>())
                            .add(new Due(rs.getString(1), rs.getString(2), kind, new HashSet<>(Arrays.asList(rs.getString(4).split(","))), rs.getInt(5)));
                }, gate, MAX_TRIES, sql(now.minus(SLOWER)));
        var people = new LinkedHashMap<String, Person>();
        for (var entry : waiting.entrySet()) {
            String account = entry.getKey();
            Member member = member(account);
            // No function any more: the phones turned on for the team are forgotten with it. On a break (K119), they are kept.
            if (member == null && !admin.onBreak(account)) jdbc.update("DELETE FROM staff_push_device WHERE gate_hash=? AND account_id=?", gate, account);
            List<Device> phones = push == null || member == null ? List.of() : devicesOf(account);
            Set<Subject> muted = phones.isEmpty() ? Set.of() : muted(account);
            var kept = entry.getValue().stream().filter(due -> !phones.isEmpty() && due.kind.suits(member)
                    && (due.kind.urgent() || !muted.contains(due.kind.subject))).toList();
            settle(entry.getValue().stream().filter(due -> !kept.contains(due)).toList(), "none");
            if (!kept.isEmpty()) people.put(account, new Person(kept, phones, member));
        }
        int sent = 0, failed = 0;
        for (var entry : people.entrySet()) {
            var urgent = new EnumMap<StaffNoticeKind, List<Due>>(StaffNoticeKind.class);
            for (Due due : entry.getValue().dues) if (due.kind.urgent()) urgent.computeIfAbsent(due.kind, kind -> new ArrayList<>()).add(due);
            for (var kind : urgent.entrySet()) {
                int[] outcome = send(kind.getValue(), entry.getValue().phones, now, started, () -> urgent(kind.getKey(), entry.getValue().member));
                sent += outcome[0];
                failed += outcome[1];
            }
        }
        ZonedDateTime local = now.atZone(DOUALA);
        if (!daytime(local)) return new int[] { sent, failed };
        for (var entry : people.entrySet()) {
            var ordinary = entry.getValue().dues.stream().filter(due -> !due.kind.urgent()).toList();
            if (ordinary.isEmpty() || justNotified(entry.getKey(), now)) continue;
            int[] outcome = send(ordinary, entry.getValue().phones, now, started, () -> ordinary(entry.getValue().member, local));
            sent += outcome[0];
            failed += outcome[1];
        }
        return new int[] { sent, failed };
    }

    private boolean justNotified(String account, Instant now) {
        return !jdbc.queryForList("SELECT r.notice_id FROM staff_notice_recipient r JOIN staff_notice n ON n.gate_hash=r.gate_hash AND n.id=r.notice_id "
                + "WHERE r.gate_hash=? AND r.account_id=? AND (r.push_state IN ('sending','sent') OR r.push_reached<>'') AND r.pushed_at>? AND n.kind NOT IN (" + marks(URGENT_KINDS.size())
                + ") LIMIT 1", String.class, values(List.of(gate, account, sql(now.minus(SPACING))), URGENT_KINDS)).isEmpty();
    }

    /** Taken first, sent next: a second server sends nothing twice, and one that stops in between leaves it to a later round. */
    private int[] send(List<Due> dues, List<Device> phones, Instant now, Instant started, Supplier<PushSender.Message> words) {
        // A round slowed down by an outage takes each one at its own moment: another server does not believe it abandoned.
        LocalDateTime moment = sql(now.plus(Duration.between(started, clock.instant())));
        var taken = dues.stream().filter(due -> jdbc.update("UPDATE staff_notice_recipient SET push_state='sending',pushed_at=?,push_tries=LEAST(push_tries+1,100) "
                + "WHERE gate_hash=? AND notice_id=? AND account_id=? AND push_state='due' AND push_tries=?",
                moment, gate, due.notice, due.account, due.tries) == 1).toList();
        if (taken.isEmpty()) return new int[2];
        PushSender.Message message = words.get();
        var arrived = new LinkedHashSet<String>();
        boolean tried = false, outage = false;
        for (Device phone : phones) {
            // Nothing new for a phone that already received all of these: the others alone are tried again.
            if (taken.stream().allMatch(due -> due.reached.contains(phone.id))) continue;
            tried = true;
            PushSender.Result result = deliver(phone, message, now);
            if (result == PushSender.Result.SENT) arrived.add(phone.id);
            outage |= result == PushSender.Result.FAILED;
        }
        for (Due due : taken) {
            var reached = new LinkedHashSet<>(due.reached);
            reached.remove("");
            reached.addAll(arrived);
            // The push service is down for one phone at least: tried again, quickly then slowly, until the thing is read or
            // handled. A phone that refuses is not tried again.
            String kept = String.join(",", reached);
            jdbc.update("UPDATE staff_notice_recipient SET push_state=?,push_reached=? WHERE gate_hash=? AND notice_id=? AND account_id=?",
                    outage ? "due" : reached.isEmpty() ? "none" : "sent", kept.length() > REACHED ? "" : kept, gate, due.notice, due.account);
        }
        return new int[] { arrived.isEmpty() ? 0 : 1, tried && (arrived.isEmpty() || outage) ? 1 : 0 };
    }

    private void settle(List<Due> dues, String state) {
        for (Due due : dues) jdbc.update("UPDATE staff_notice_recipient SET push_state=? WHERE gate_hash=? AND notice_id=? AND account_id=?", state, gate, due.notice, due.account);
    }

    private PushSender.Result deliver(Device phone, PushSender.Message message, Instant now) {
        byte[] plain;
        try { plain = vault.decrypt(phone.cipher, ProfileCrypto.aad(TOKEN_AAD, gate, phone.mac)); }
        catch (RuntimeException unreadable) { plain = null; }
        PushSender.Result result;
        if (plain == null) result = PushSender.Result.REFUSED;
        else {
            String subscription = new String(plain, StandardCharsets.US_ASCII);
            Arrays.fill(plain, (byte) 0);
            result = push.deliver(subscription, message);
        }
        switch (result) {
            case SENT -> jdbc.update("UPDATE staff_push_device SET failing_since=NULL WHERE gate_hash=? AND id=? AND failing_since IS NOT NULL", gate, phone.id);
            case GONE -> jdbc.update("DELETE FROM staff_push_device WHERE gate_hash=? AND id=?", gate, phone.id);
            // Kept, and said on the page with the button that repairs it: a fault of ours must not wipe every phone.
            case REFUSED -> jdbc.update("UPDATE staff_push_device SET failing_since=? WHERE gate_hash=? AND id=? AND failing_since IS NULL", sql(micros(now)), gate, phone.id);
            case FAILED -> { }
        }
        return result;
    }

    private List<Device> devicesOf(String account) {
        return jdbc.query("SELECT id,token_mac,token_cipher FROM staff_push_device WHERE gate_hash=? AND account_id=? ORDER BY last_seen_at DESC,id LIMIT " + MAX_DEVICES,
                (rs, n) -> new Device(rs.getString(1), rs.getString(2), rs.getBytes(3)), gate, account);
    }

    /** What phones were told and that still waits unread, by kind: the last notification replaces the one before and says it all. */
    private Map<StaffNoticeKind, Integer> told(Member member) {
        var counts = new EnumMap<StaffNoticeKind, Integer>(StaffNoticeKind.class);
        jdbc.query("SELECT n.kind,COUNT(*) FROM staff_notice_recipient r JOIN staff_notice n ON n.gate_hash=r.gate_hash AND n.id=r.notice_id "
                + "WHERE r.gate_hash=? AND r.account_id=? AND r.read_at IS NULL AND n.open_marker=1 AND r.push_state IN ('sending','sent') GROUP BY n.kind", rs -> {
                    StaffNoticeKind kind = StaffNoticeKind.parse(rs.getString(1));
                    if (kind != null && kind.suits(member)) counts.put(kind, rs.getInt(2));
                }, gate, member.account());
        return counts;
    }

    private PushSender.Message urgent(StaffNoticeKind kind, Member member) {
        int count = told(member).getOrDefault(kind, 1);
        return new PushSender.Message(kind.title(count), kind == StaffNoticeKind.DANGER
                ? "Un problème de sécurité sur un trajet. Ouvre l’administration pour t’en occuper tout de suite."
                : "Un contrôle de l’argent a arrêté tous les retraits. Ouvre l’administration pour voir pourquoi.",
                URGENT, Map.of("about", kind.name().toLowerCase(Locale.ROOT), "section", kind.section), null, 86_400, true);
    }

    /** As much as a phone can show, cut at the end of a sentence: a longer text would not leave at all. */
    static String fits(String text) {
        if (text.length() <= PushSender.MAX_BODY) return text;
        int end = text.lastIndexOf(". ", PushSender.MAX_BODY - 1);
        return end > 0 ? text.substring(0, end + 1) : text.substring(0, PushSender.MAX_BODY - 1) + "…";
    }

    private PushSender.Message ordinary(Member member, ZonedDateTime local) {
        var counts = told(member);
        counts.keySet().removeIf(StaffNoticeKind::urgent);
        int total = counts.values().stream().mapToInt(Integer::intValue).sum();
        String title, body = "Touche pour ouvrir l’administration.";
        if (counts.isEmpty()) title = "Du travail t’attend";
        else if (counts.size() == 1) {
            title = counts.keySet().iterator().next().title(total);
            // K108: what changed, in figures, without opening anything.
            if (counts.containsKey(StaffNoticeKind.PROVIDER_RATES)) body = jdbc.queryForList("SELECT summary FROM provider_rates_notice WHERE gate_hash=? AND state='open' "
                    + "ORDER BY found_at DESC LIMIT 1", String.class, gate).stream().findFirst().map(StaffNotices::fits).orElse(body);
        }
        else {
            title = total + " nouveautés dans ton travail";
            var parts = counts.entrySet().stream().map(one -> one.getValue() + " " + one.getKey().brief(one.getValue())).toList();
            body = String.join(", ", parts.subList(0, Math.min(4, parts.size()))) + (parts.size() > 4 ? "…" : ".");
        }
        var sections = new HashSet<String>();
        counts.keySet().forEach(kind -> sections.add(kind.section));
        return new PushSender.Message(title, body, ORDINARY, Map.of("about", "work", "section", sections.size() == 1 ? sections.iterator().next() : "notices"),
                null, untilTheEvening(local), false);
    }

    // ---- The messages of the team (K114) ----

    /** NOBODY: no phone, or the person turned these off. OUTAGE: worth trying again later. */
    enum Reach { NOBODY, ARRIVED, OUTAGE }
    boolean notifiesPhones() { return push != null; }

    /** « 3 nouveaux messages de l’équipe » on the phones of one person: neither who wrote, nor what. Silent, as the ordinary work. */
    Reach messages(String account, int count, ZonedDateTime local) {
        List<Device> phones = push == null ? List.of() : devicesOf(account);
        if (phones.isEmpty() || muted(account).contains(Subject.MESSAGES)) return Reach.NOBODY;
        var message = new PushSender.Message(count <= 1 ? "Nouveau message de l’équipe" : count + " nouveaux messages de l’équipe", "Touche pour lire et répondre.",
                ORDINARY, Map.of("about", "message", "section", "messages"), null, untilTheEvening(local), false);
        boolean arrived = false, outage = false;
        for (Device phone : phones) {
            PushSender.Result result = deliver(phone, message, clock.instant());
            arrived |= result == PushSender.Result.SENT;
            outage |= result == PushSender.Result.FAILED;
        }
        return arrived ? Reach.ARRIVED : outage ? Reach.OUTAGE : Reach.NOBODY;
    }

    /** Never at night, even for a phone that comes back on then: the push service drops it at 21:00. */
    private static int untilTheEvening(ZonedDateTime local) {
        long left = Duration.between(local, local.toLocalDate().atTime(DAY_ENDS, 0).atZone(DOUALA)).getSeconds();
        return (int) Math.max(60, Math.min(86_400, left));
    }
    static boolean daytime(ZonedDateTime local) { return local.getHour() >= DAY_STARTS && local.getHour() < DAY_ENDS; }

    // ---- Once an hour ----

    private void sweep(Instant now) {
        if (swept != null && swept.isAfter(now.minus(Duration.ofHours(1)))) return;
        swept = now;
        for (String id : jdbc.queryForList("SELECT id FROM staff_notice WHERE gate_hash=? AND ended_at<? ORDER BY ended_at LIMIT 2000", String.class, gate, sql(now.minus(KEPT)))) {
            alone.executeWithoutResult(status -> {
                jdbc.update("DELETE FROM staff_notice_recipient WHERE gate_hash=? AND notice_id=?", gate, id);
                jdbc.update("DELETE FROM staff_notice WHERE gate_hash=? AND id=?", gate, id);
            });
        }
        // The phones of somebody who left the team go within the hour, even when nothing was due to them. Somebody on a break (K119)
        // is told nothing meanwhile, and finds them again.
        for (String account : jdbc.queryForList("SELECT DISTINCT account_id FROM staff_push_device WHERE gate_hash=?", String.class, gate)) {
            if (member(account) == null && !admin.onBreak(account)) jdbc.update("DELETE FROM staff_push_device WHERE gate_hash=? AND account_id=?", gate, account);
        }
    }

    // ---- Helpers ----

    private <T> T with(char[] token, String client, char[] adminToken, BiFunction<AuthenticatedSession, AdminContext, Out<T>> operation) {
        Out<T> out = admin.withAdmin(token, client, adminToken, null, operation, code -> new Out<T>(null, code));
        if (out.refusal != null) throw new AdminException(out.refusal);
        return out.value;
    }

    private String mac(String subscription) {
        try {
            Mac mac = Mac.getInstance("HmacSHA256");
            mac.init(new SecretKeySpec(macKey, "HmacSHA256"));
            return HexFormat.of().formatHex(mac.doFinal((TOKEN_MAC + "|" + gate + "|" + subscription).getBytes(StandardCharsets.UTF_8)));
        } catch (java.security.GeneralSecurityException impossible) {
            throw new IllegalStateException("STAFF_NOTICE_KEY");
        }
    }

    private static String marks(int count) { return String.join(",", Collections.nCopies(count, "?")); }
    private static Object[] values(List<?>... parts) {
        var all = new ArrayList<Object>();
        for (List<?> part : parts) all.addAll(part);
        return all.toArray();
    }
    private static Instant micros(Instant value) { return value.truncatedTo(ChronoUnit.MICROS); }
    private static LocalDateTime sql(Instant value) { return LocalDateTime.ofInstant(value, ZoneOffset.UTC); }
    private static Instant instant(LocalDateTime value) { return value.toInstant(ZoneOffset.UTC); }

    @Override public String toString() { return "StaffNotices[REDACTED]"; }
}
