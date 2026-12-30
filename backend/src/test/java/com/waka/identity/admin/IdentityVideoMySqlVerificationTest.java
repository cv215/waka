package com.waka.identity.admin;

import com.waka.identity.admission.FileAnswers;
import com.waka.identity.admission.AdmissionCrypto;
import com.waka.identity.admission.PersistentDriverApplicationService;
import com.waka.identity.files.FileException;
import com.waka.identity.files.IdentityVideoService;
import com.waka.identity.files.PrivateFileStore;
import com.waka.identity.files.VideoSamples;
import com.waka.identity.otp.OtpCrypto;
import com.waka.identity.otp.OtpPolicy;
import com.waka.identity.otp.PersistentOtpService;
import com.waka.identity.otp.PersistedOtpProofVerifier;
import com.waka.identity.otp.SmsGateway;
import com.waka.identity.otp.SmsMessage;
import com.waka.identity.session.PersistentSessionService;
import com.waka.identity.session.SessionCrypto;
import com.waka.identity.session.SessionException;
import com.waka.identity.session.SessionGrant;
import com.waka.identity.session.SessionPolicy;
import java.io.ByteArrayOutputStream;
import java.nio.charset.StandardCharsets;
import java.nio.file.Files;
import java.nio.file.Path;
import java.security.SecureRandom;
import java.time.Clock;
import java.time.Duration;
import java.time.Instant;
import java.time.LocalDateTime;
import java.time.ZoneId;
import java.time.ZoneOffset;
import java.util.ArrayList;
import java.util.Arrays;
import java.util.List;
import java.util.Set;
import java.util.UUID;
import java.util.concurrent.Callable;
import java.util.concurrent.CountDownLatch;
import java.util.concurrent.Executors;
import java.util.concurrent.Future;
import java.util.concurrent.atomic.AtomicReference;
import org.junit.jupiter.api.AfterEach;
import org.junit.jupiter.api.BeforeEach;
import org.junit.jupiter.api.Test;
import org.junit.jupiter.api.condition.EnabledIfEnvironmentVariable;
import org.junit.jupiter.api.io.TempDir;
import org.springframework.jdbc.core.JdbcTemplate;
import org.springframework.jdbc.datasource.DataSourceTransactionManager;
import org.springframework.jdbc.datasource.DriverManagerDataSource;

import static org.junit.jupiter.api.Assertions.*;

/**
 * Real opt-in MySQL/V58: the identity video (founder, 6 December 2026) end to end with a temporary private directory
 * and synthetic recordings only. Security points 1 (examination is ADMISSION's), 2 (nobody reaches another person's
 * video, an examiner never their own), 7 (five sendings a day, replays, two sendings at once), 12 (files sent) and the
 * 30-day erasure.
 */
@EnabledIfEnvironmentVariable(named = "WAKA_VERIFY_MYSQL", matches = "true")
class IdentityVideoMySqlVerificationTest {
    private record Login(char[] token, UUID account) { }
    @TempDir Path storage;
    private JdbcTemplate jdbc;
    private DataSourceTransactionManager manager;
    private byte[][] keys;
    private MutableClock clock;
    private CapturingGateway gateway;
    private PersistentOtpService otp;
    private PersistentSessionService sessions;
    private PersistentAdminService admin;
    private PrivateFileStore store;
    private PersistentDriverApplicationService applications;
    private IdentityVideoService videos;
    private String gate, otpGate;
    private final String client = UUID.randomUUID().toString();
    private final String paulPhone = "+2376" + "0".repeat(7) + "3";
    private final String odilePhone = "+2376" + "0".repeat(7) + "4";
    private final String brunoPhone = "+2376" + "0".repeat(7) + "5";
    private final String consent = IdentityVideoService.CONSENT_VERSION;

    @BeforeEach void prepare() {
        String url = required("WAKA_DB_URL");
        if (!url.startsWith("jdbc:mysql://127.0.0.1:3306/waka_test?")
                || !url.contains("sslMode=VERIFY_CA") || url.contains("user=") || url.contains("password=")) {
            throw new IllegalStateException("LOCAL_TEST_DATABASE_REQUIRED");
        }
        DriverManagerDataSource source = new DriverManagerDataSource();
        source.setUrl(url); source.setUsername(required("WAKA_DB_USER")); source.setPassword(required("WAKA_DB_PASSWORD"));
        jdbc = new JdbcTemplate(source); jdbc.setQueryTimeout(10);
        manager = new DataSourceTransactionManager(source);
        SecureRandom random = new SecureRandom();
        keys = new byte[9][32];
        for (byte[] key : keys) random.nextBytes(key);
        OtpCrypto otpCrypto = new OtpCrypto(keys[0], keys[1], random);
        clock = new MutableClock(); gateway = new CapturingGateway();
        otp = new PersistentOtpService(jdbc, manager, otpCrypto, new OtpPolicy(100), gateway, clock);
        sessions = new PersistentSessionService(jdbc, manager, new PersistedOtpProofVerifier(jdbc, otpCrypto, clock),
                new SessionCrypto(keys[2], random), new SessionPolicy(Duration.ofSeconds(7200), Duration.ofSeconds(1800)), clock);
        gate = sessions.identityGateHash();
        admin = new PersistentAdminService(sessions, jdbc, manager, new AdminCrypto(keys[3], keys[4], "test-key", random),
                new AdminPolicy(Duration.ofSeconds(900), Duration.ofSeconds(3600), 5, Duration.ofSeconds(120), Duration.ofSeconds(300)), clock);
        applications = new PersistentDriverApplicationService(sessions, jdbc, manager, new AdmissionCrypto(keys[5], keys[6], "test-key", random),
                Duration.ofSeconds(600), clock);
        store = new PrivateFileStore(storage, keys[7], keys[8], "test-key", random);
        videos = new IdentityVideoService(sessions, jdbc, store, admin);
    }

    @AfterEach void cleanOnlyRandomNamespacesAndRespectForeignKeys() {
        try {
            if (jdbc != null && gate != null) {
                jdbc.update("DELETE FROM audit_event WHERE object_type='identity_video' AND object_ref IN (SELECT id FROM identity_video WHERE gate_hash=?)", gate);
                jdbc.update("DELETE FROM audit_event WHERE correlation_ref IN (SELECT id FROM admin_session WHERE gate_hash=?)", gate);
                for (String table : List.of("identity_video", "admission_declaration", "driver_application_command", "driver_application", "admin_session",
                        "admin_totp", "admin_grant", "identity_session", "identity_account", "identity_session_gate")) {
                    jdbc.update("DELETE FROM " + table + " WHERE gate_hash=?", gate);
                }
            }
            if (jdbc != null && otpGate != null) {
                jdbc.update("DELETE FROM otp_verification WHERE global_gate=?", otpGate);
                jdbc.update("DELETE FROM otp_rate_event WHERE global_gate=?", otpGate);
                jdbc.update("DELETE FROM otp_challenge WHERE global_gate=?", otpGate);
                jdbc.update("DELETE FROM otp_gate WHERE gate_hash=?", otpGate);
            }
        } finally {
            if (keys != null) for (byte[] key : keys) Arrays.fill(key, (byte) 0);
            if (gateway != null && gateway.code != null) Arrays.fill(gateway.code, '\0');
        }
    }

    @Test void aDriverSendsTheVideoAnExaminerWatchesAndAcceptsItThenItIsErased30DaysLater() throws Exception {
        Login paul = login(paulPhone);
        assertEquals("none", videos.status(paul.token, client).state());
        assertEquals(5, videos.status(paul.token, client).sendingsLeft());
        UUID app = applications.create(paul.token, client, UUID.randomUUID(), "taxi").applicationId();
        // Without the consent nothing is read nor written.
        assertFile(FileException.Code.CONSENT_REQUIRED, () -> videos.upload(paul.token, client, UUID.randomUUID(), null, "video/mp4", VideoSamples.mp4()));
        assertFile(FileException.Code.CONSENT_REQUIRED, () -> videos.upload(paul.token, client, UUID.randomUUID(), "yes", "video/mp4", VideoSamples.mp4()));
        UUID key = UUID.randomUUID();
        byte[] recording = VideoSamples.mp4();
        var sent = videos.upload(paul.token, client, key, consent, "video/mp4", recording);
        assertEquals("received", sent.state());
        assertFalse(sent.idempotentReplay());
        assertEquals(4, sent.sendingsLeft());
        // The same sending again is found, never counted twice; the same key with another video is refused.
        var replay = videos.upload(paul.token, client, key, consent, "video/mp4", recording);
        assertTrue(replay.idempotentReplay());
        assertEquals(sent.videoId(), replay.videoId());
        assertFile(FileException.Code.IDEMPOTENCY_KEY_REUSED, () -> videos.upload(paul.token, client, key, consent, "video/mp4", VideoSamples.mp4(9_000, 1280, 720)));
        assertEquals(1, rows());
        assertEquals(1, filesKept(), "one encrypted file, no leftover from the replay or the refusal");
        assertFalse(VideoSamples.contains(Files.readAllBytes(Files.list(storage).findFirst().orElseThrow()),
                "ftyp".getBytes(StandardCharsets.US_ASCII)), "the file at rest is encrypted");
        applications.submit(paul.token, client, app, UUID.randomUUID(), 1, FileAnswers.NOT_NOW);

        clock.advance(61);
        Login odile = login(odilePhone);
        char[] odileAdmin = adminSession(odile);
        var queue = videos.queue(odile.token, client, odileAdmin);
        assertEquals(1, queue.size());
        assertEquals("driver", queue.getFirst().person());
        assertEquals(app, queue.getFirst().applicationId());
        assertEquals(8_000, queue.getFirst().durationMs());
        var content = videos.examinationContent(odile.token, client, odileAdmin, sent.videoId());
        assertEquals("mp4", content.container());
        assertFalse(VideoSamples.contains(content.bytes(), VideoSamples.PLACE.getBytes(StandardCharsets.US_ASCII)), "the place of recording is gone");
        assertEquals(1, jdbc.queryForObject("SELECT COUNT(*) FROM audit_event WHERE event_type='PRIVATE_FILE_READ' AND object_type='identity_video' "
                + "AND object_ref=? AND actor_ref=?", Integer.class, sent.videoId().toString(), odile.account.toString()), "each viewing is journaled");

        // An acceptance names no reason; a refusal names a known one.
        assertFile(FileException.Code.INVALID_REQUEST, () -> videos.decide(odile.token, client, odileAdmin, sent.videoId(), UUID.randomUUID(), "accept", "CARD_UNREADABLE"));
        assertFile(FileException.Code.INVALID_REQUEST, () -> videos.decide(odile.token, client, odileAdmin, sent.videoId(), UUID.randomUUID(), "approve", null));
        UUID decisionKey = UUID.randomUUID();
        var accepted = videos.decide(odile.token, client, odileAdmin, sent.videoId(), decisionKey, "accept", null);
        assertEquals("accepted", accepted.state());
        assertEquals(accepted.decidedAt().plus(Duration.ofDays(30)), accepted.eraseAfter(), "kept 30 days after the decision");
        assertTrue(videos.decide(odile.token, client, odileAdmin, sent.videoId(), decisionKey, "accept", null).idempotentReplay());
        assertFile(FileException.Code.IDEMPOTENCY_KEY_REUSED,
                () -> videos.decide(odile.token, client, odileAdmin, sent.videoId(), decisionKey, "refuse", "CARD_UNREADABLE"));
        assertFile(FileException.Code.ALREADY_DECIDED,
                () -> videos.decide(odile.token, client, odileAdmin, sent.videoId(), UUID.randomUUID(), "refuse", "CARD_UNREADABLE"));
        assertEquals(1, jdbc.queryForObject("SELECT COUNT(*) FROM audit_event WHERE event_type='IDENTITY_VIDEO_DECISION' AND object_ref=?",
                Integer.class, sent.videoId().toString()), "one decision, one line in the journal");
        assertTrue(videos.queue(odile.token, client, odileAdmin).isEmpty());
        assertEquals("accepted", videos.status(paul.token, client).state());
        assertEquals(0, videos.status(paul.token, client).sendingsLeft());
        assertFile(FileException.Code.ALREADY_VERIFIED, () -> videos.upload(paul.token, client, UUID.randomUUID(), consent, "video/mp4", VideoSamples.mp4()));
        assertTrue(IdentityVideoService.accepted(jdbc, gate, paul.account));

        // The hourly sweep keeps the content until its day, then erases it and keeps the decision.
        Instant decided = accepted.decidedAt();
        assertEquals(0, videos.sweep(decided.plus(Duration.ofDays(29)), 100).erased());
        assertEquals(1, filesKept());
        assertEquals(1, videos.sweep(decided.plus(Duration.ofDays(30)), 100).erased());
        assertEquals(0, filesKept(), "the content is gone");
        assertEquals(0, videos.sweep(decided.plus(Duration.ofDays(31)), 100).erased(), "erased once");
        assertEquals(odile.account.toString(), jdbc.queryForObject("SELECT decided_by FROM identity_video WHERE gate_hash=? AND id=?",
                String.class, gate, sent.videoId().toString()), "the decision, its date and its examiner stay");
        assertFile(FileException.Code.NOT_FOUND, () -> videos.examinationContent(odile.token, client, odileAdmin, sent.videoId()));
        assertEquals("accepted", videos.status(paul.token, client).state());
        assertFalse(IdentityVideoService.forFile(jdbc, gate, paul.account).contentAvailable());
    }

    @Test void aRefusalTellsWhyANewSendingReplacesTheWaitingOneAndFiveADayIsTheLimit() throws Exception {
        Login paul = login(paulPhone);
        clock.advance(61);
        Login odile = login(odilePhone);
        char[] odileAdmin = adminSession(odile);
        var first = videos.upload(paul.token, client, UUID.randomUUID(), consent, "video/webm", VideoSamples.webm(10));
        assertEquals("client", videos.queue(odile.token, client, odileAdmin).getFirst().person(), "no driver file: a client's video");
        assertFile(FileException.Code.INVALID_REQUEST, () -> videos.decide(odile.token, client, odileAdmin, first.videoId(), UUID.randomUUID(), "refuse", null));
        assertFile(FileException.Code.INVALID_REQUEST, () -> videos.decide(odile.token, client, odileAdmin, first.videoId(), UUID.randomUUID(), "refuse", "<b>"));
        List<UUID> told = new java.util.ArrayList<>();
        videos.useRefusalAlerts(who -> { told.add(who); throw new IllegalStateException("PHONE_SERVICE_DOWN"); });
        UUID refusal = UUID.randomUUID();
        videos.decide(odile.token, client, odileAdmin, first.videoId(), refusal, "refuse", "CARD_UNREADABLE");
        assertTrue(videos.decide(odile.token, client, odileAdmin, first.videoId(), refusal, "refuse", "CARD_UNREADABLE").idempotentReplay());
        assertEquals(List.of(paul.account), told, "K82: he is told once that the video is to make again");
        var refused = videos.status(paul.token, client);
        assertEquals("refused", refused.state());
        assertEquals("CARD_UNREADABLE", refused.reasonCode());
        assertEquals(IdentityVideoService.REASONS.get("CARD_UNREADABLE"), refused.reason());
        assertEquals(4, refused.sendingsLeft());

        // A new sending: the refused one stays until 30 days after its decision.
        var second = videos.upload(paul.token, client, UUID.randomUUID(), consent, "video/mp4", VideoSamples.mp4());
        assertEquals("received", videos.status(paul.token, client).state());
        assertEquals(2, filesKept());
        // Another sending before any decision: the waiting one is erased at once.
        var third = videos.upload(paul.token, client, UUID.randomUUID(), consent, "video/mp4", VideoSamples.fragmented(6));
        assertEquals(2, filesKept(), "the refused one and the newest; the unexamined one is gone");
        assertEquals(List.of(third.videoId()), videos.queue(odile.token, client, odileAdmin).stream().map(IdentityVideoService.QueueItem::videoId).toList());
        assertFile(FileException.Code.ALREADY_DECIDED, () -> videos.decide(odile.token, client, odileAdmin, second.videoId(), UUID.randomUUID(), "accept", null),
                "a replaced video can no longer be decided");
        assertFile(FileException.Code.NOT_FOUND, () -> videos.examinationContent(odile.token, client, odileAdmin, second.videoId()));

        videos.upload(paul.token, client, UUID.randomUUID(), consent, "video/mp4", VideoSamples.mp4());
        // Last sending of the day: two at once, only one passes (the account row is locked first).
        assertEquals(1, videos.status(paul.token, client).sendingsLeft());
        var pool = Executors.newFixedThreadPool(2);
        try {
            CountDownLatch start = new CountDownLatch(1);
            List<Future<String>> results = new ArrayList<>();
            for (int i = 0; i < 2; i++) {
                Callable<String> sending = () -> {
                    start.await();
                    try { return videos.upload(paul.token, client, UUID.randomUUID(), consent, "video/mp4", VideoSamples.mp4()).state(); }
                    catch (FileException error) { return error.code().name(); }
                };
                results.add(pool.submit(sending));
            }
            start.countDown();
            List<String> outcomes = new ArrayList<>();
            for (var result : results) outcomes.add(result.get());
            outcomes.sort(String::compareTo);
            assertEquals(List.of("TOO_MANY_ATTEMPTS", "received"), outcomes);
        } finally { pool.shutdownNow(); }
        assertEquals(5, jdbc.queryForObject("SELECT COUNT(*) FROM identity_video WHERE gate_hash=? AND account_id=?", Integer.class, gate, paul.account.toString()));
        assertFile(FileException.Code.TOO_MANY_ATTEMPTS, () -> videos.upload(paul.token, client, UUID.randomUUID(), consent, "video/mp4", VideoSamples.mp4()));
        assertEquals(0, videos.status(paul.token, client).sendingsLeft());

        clock.advance(Duration.ofHours(24).toSeconds() + 60);
        Login later = login(paulPhone);
        assertEquals(5, videos.status(later.token, client).sendingsLeft(), "a new day");
        assertEquals("received", videos.upload(later.token, client, UUID.randomUUID(), consent, "video/mp4", VideoSamples.mp4()).state());
    }

    @Test void nobodyReachesAnotherPersonsVideoAndAnExaminerNeverTheirOwn() throws Exception {
        Login odile = login(odilePhone);
        char[] odileAdmin = adminSession(odile);
        var own = videos.upload(odile.token, client, UUID.randomUUID(), consent, "video/mp4", VideoSamples.mp4());
        assertTrue(videos.queue(odile.token, client, odileAdmin).isEmpty(), "own video never listed");
        assertFile(FileException.Code.NOT_FOUND, () -> videos.examinationContent(odile.token, client, odileAdmin, own.videoId()));
        assertFile(FileException.Code.NOT_FOUND, () -> videos.decide(odile.token, client, odileAdmin, own.videoId(), UUID.randomUUID(), "accept", null));
        assertFile(FileException.Code.NOT_FOUND, () -> videos.examinationContent(odile.token, client, odileAdmin, UUID.randomUUID()));
        assertEquals("received", videos.status(odile.token, client).state(), "nothing was decided");

        clock.advance(61);
        Login paul = login(paulPhone);
        assertEquals("none", videos.status(paul.token, client).state(), "another person's video is never shown");
        // Without the examiners' function: refused, whatever the video.
        jdbc.update("INSERT INTO admin_grant (gate_hash,id,account_id,admin_function,granted_at,granted_by,reason_code) VALUES (?,?,?,?,NOW(6),'TEST','TEST')",
                gate, UUID.randomUUID().toString(), paul.account.toString(), "AUDIT");
        char[] paulAdmin = openSession(paul);
        assertFile(FileException.Code.NOT_AUTHORIZED, () -> videos.queue(paul.token, client, paulAdmin));
        assertFile(FileException.Code.NOT_AUTHORIZED, () -> videos.examinationContent(paul.token, client, paulAdmin, own.videoId()));
        assertFile(FileException.Code.NOT_AUTHORIZED, () -> videos.decide(paul.token, client, paulAdmin, own.videoId(), UUID.randomUUID(), "accept", null));
        assertFile(FileException.Code.INVALID_ADMIN_SESSION, () -> videos.queue(paul.token, client, "x".repeat(43).toCharArray()));
        assertFile(FileException.Code.INVALID_ADMIN_SESSION, () -> videos.queue(paul.token, client, odileAdmin), "another person's admin session");

        // A file that is not a video is refused before anything is written; a closed session reads nothing.
        assertFile(FileException.Code.INVALID_FILE, () -> videos.upload(paul.token, client, UUID.randomUUID(), consent, "video/mp4",
                "<html><script>alert(1)</script></html>".getBytes(StandardCharsets.US_ASCII)));
        assertFile(FileException.Code.INVALID_FILE, () -> videos.upload(paul.token, client, UUID.randomUUID(), consent, "video/webm", VideoSamples.mp4()));
        assertEquals(1, filesKept());
        assertEquals(1, rows());
        sessions.revoke(paul.token, client);
        assertSession(() -> videos.status(paul.token, client));
        // The session is checked before the video is read: a caller without one never makes the server parse a file.
        assertSession(() -> videos.upload(paul.token, client, UUID.randomUUID(), consent, "video/mp4", new byte[] { 1, 2, 3 }));
        assertSession(() -> videos.upload("y".repeat(43).toCharArray(), client, UUID.randomUUID(), consent, "video/mp4", VideoSamples.mp4()));

        // Another person's video is the examiner's to watch; the owner reads only their own state.
        Login bruno = login(brunoPhone);
        var brunos = videos.upload(bruno.token, client, UUID.randomUUID(), consent, "video/mp4", VideoSamples.mp4());
        assertEquals(List.of(brunos.videoId()), videos.queue(odile.token, client, odileAdmin).stream().map(IdentityVideoService.QueueItem::videoId).toList());
        assertTrue(videos.examinationContent(odile.token, client, odileAdmin, brunos.videoId()).bytes().length > 0);
        assertEquals(brunos.videoId(), videos.status(bruno.token, client).videoId());

        // Security review of 7 December (point 2): an account no longer open never fills the list, and content due for
        // erasure is no longer shown, even before the hourly sweep.
        jdbc.update("UPDATE identity_account SET status='DISABLED' WHERE gate_hash=? AND id=?", gate, bruno.account.toString());
        assertTrue(videos.queue(odile.token, client, odileAdmin).isEmpty(), "a suspended or closed account is not in the list");
        jdbc.update("UPDATE identity_account SET status='ACTIVE' WHERE gate_hash=? AND id=?", gate, bruno.account.toString());
        assertEquals(1, videos.queue(odile.token, client, odileAdmin).size());
        jdbc.update("UPDATE identity_video SET erase_after=? WHERE gate_hash=? AND id=?", java.time.LocalDateTime.ofInstant(clock.instant(), java.time.ZoneOffset.UTC), gate,
                brunos.videoId().toString());
        assertTrue(videos.queue(odile.token, client, odileAdmin).isEmpty(), "content due for erasure is not examined");
        assertFile(FileException.Code.NOT_FOUND, () -> videos.examinationContent(odile.token, client, odileAdmin, brunos.videoId()));
        // Point 6: a file gone between the check and the reading answers « not found », never an error.
        jdbc.update("UPDATE identity_video SET erase_after=NULL WHERE gate_hash=? AND id=?", gate, brunos.videoId().toString());
        jdbc.update("UPDATE identity_video SET content_erased_at=? WHERE gate_hash=? AND id=?", java.time.LocalDateTime.ofInstant(clock.instant(), java.time.ZoneOffset.UTC), gate,
                brunos.videoId().toString());
        assertFile(FileException.Code.NOT_FOUND, () -> videos.examinationContent(odile.token, client, odileAdmin, brunos.videoId()));
    }

    /** Security review of 7 December (point 4): the session and the quota are checked before the server receives the video. */
    /** « Il peut pas me toucher » (30 December 2026): the founder's video is watched and decided by him alone. */
    @Test void theFoundersVideoIsHisAlone() throws Exception {
        Login founder = login(odilePhone);
        admin.bootstrapFounder(founder.account, Set.of(AdminFunction.ADMISSION, AdminFunction.HABILITATIONS));
        char[] founderAdmin = openSession(founder);
        var his = videos.upload(founder.token, client, UUID.randomUUID(), consent, "video/mp4", VideoSamples.mp4());
        clock.advance(61);
        Login paul = login(paulPhone);
        jdbc.update("INSERT INTO admin_grant (gate_hash,id,account_id,admin_function,granted_at,granted_by,reason_code) VALUES (?,?,?,'ADMISSION',NOW(6),'main','A_LA_MAIN')",
                gate, UUID.randomUUID().toString(), paul.account.toString());
        char[] paulAdmin = openSession(paul);
        assertTrue(videos.queue(paul.token, client, paulAdmin).isEmpty());
        assertFile(FileException.Code.NOT_FOUND, () -> videos.examinationContent(paul.token, client, paulAdmin, his.videoId()));
        assertFile(FileException.Code.NOT_FOUND, () -> videos.decide(paul.token, client, paulAdmin, his.videoId(), UUID.randomUUID(), "refuse", "FACE_NOT_VISIBLE"));
        assertEquals("received", videos.status(founder.token, client).state());
        assertEquals(List.of(his.videoId()), videos.queue(founder.token, client, founderAdmin).stream().map(IdentityVideoService.QueueItem::videoId).toList());
        assertEquals("accepted", videos.decide(founder.token, client, founderAdmin, his.videoId(), UUID.randomUUID(), "accept", null).state());
    }

    @Test void theSessionAndTheQuotaAreCheckedBeforeTheVideoIsReceived() throws Exception {
        Login paul = login(paulPhone);
        videos.admit(paul.token, client, UUID.randomUUID());
        assertSession(() -> videos.admit("z".repeat(43).toCharArray(), client, UUID.randomUUID()));
        for (int i = 0; i < IdentityVideoService.SENDINGS_PER_DAY; i++) {
            videos.upload(paul.token, client, UUID.randomUUID(), consent, "video/mp4", VideoSamples.mp4());
        }
        UUID used = UUID.randomUUID();
        assertFile(FileException.Code.TOO_MANY_ATTEMPTS, () -> videos.admit(paul.token, client, used), "over the limit: refused before the video comes");
        assertFile(FileException.Code.INVALID_REQUEST, () -> videos.admit(paul.token, client, null));
    }

    @Test void filesNoKeptVideoNeedsAreRemovedOnceOlderThanAnHour() throws Exception {
        Login paul = login(paulPhone);
        videos.upload(paul.token, client, UUID.randomUUID(), consent, "video/mp4", VideoSamples.mp4());
        // A file no row names, a leftover of an interrupted write and a stray file.
        Files.write(storage.resolve(UUID.randomUUID().toString()), new byte[] { 9, 9, 9 });
        Files.write(storage.resolve(UUID.randomUUID() + ".tmp"), new byte[] { 9 });
        Files.write(storage.resolve("notes.txt"), new byte[] { 9 });
        assertEquals(4, filesKept());
        Instant soon = Instant.now();
        assertEquals(0, videos.sweep(soon, 100).orphans(), "a sending in progress writes its file before its row");
        var sweep = videos.sweep(soon.plus(Duration.ofHours(2)), 100);
        assertEquals(3, sweep.orphans());
        assertEquals(0, sweep.failed());
        assertEquals(1, filesKept(), "the waiting video stays");
    }

    private int rows() {
        return jdbc.queryForObject("SELECT COUNT(*) FROM identity_video WHERE gate_hash=?", Integer.class, gate);
    }
    private long filesKept() throws Exception {
        try (var files = Files.list(storage)) { return files.count(); }
    }
    private char[] adminSession(Login agent) {
        admin.bootstrapFounder(agent.account, Set.of(AdminFunction.ADMISSION));
        return openSession(agent);
    }
    private char[] openSession(Login agent) {
        byte[] secret = decode(admin.enroll(agent.token, client).secret());
        admin.confirmEnrollment(agent.token, client, Totp.code(secret, Totp.step(clock.instant()), Totp.DIGITS));
        clock.advance(30);
        try (var grant = admin.open(agent.token, client, Totp.code(secret, Totp.step(clock.instant()), Totp.DIGITS))) {
            return grant.token();
        }
    }
    private static byte[] decode(String base32) {
        String alphabet = "ABCDEFGHIJKLMNOPQRSTUVWXYZ234567";
        var out = new ByteArrayOutputStream();
        int buffer = 0, bits = 0;
        for (char c : base32.toCharArray()) {
            buffer = (buffer << 5) | alphabet.indexOf(c); bits += 5;
            if (bits >= 8) { out.write((buffer >> (bits - 8)) & 0xff); bits -= 8; }
        }
        return out.toByteArray();
    }
    private Login login(String phone) {
        var challenge = otp.request(client, UUID.randomUUID(), phone);
        otpGate = jdbc.queryForObject("SELECT global_gate FROM otp_challenge WHERE id=?", String.class, challenge.id().toString());
        char[] code = gateway.code.clone();
        PersistentOtpService.Proof proof;
        try { proof = otp.verify(challenge.id(), client, UUID.randomUUID(), code); }
        finally { Arrays.fill(code, '\0'); }
        try (SessionGrant grant = sessions.open(proof, client, phone)) { return new Login(grant.token(), grant.accountId()); }
    }
    private static void assertFile(FileException.Code code, Runnable operation) { assertFile(code, operation, ""); }
    private static void assertFile(FileException.Code code, Runnable operation, String reason) {
        assertEquals(code, assertThrows(FileException.class, operation::run, reason).code(), reason);
    }
    private static void assertSession(Runnable operation) {
        assertEquals(SessionException.Code.INVALID_SESSION, assertThrows(SessionException.class, operation::run).code());
    }
    private static String required(String key) {
        String value = System.getenv(key);
        if (value == null || value.isBlank()) throw new IllegalStateException("LOCAL_TEST_CONFIGURATION_REQUIRED");
        return value;
    }
    private static final class CapturingGateway implements SmsGateway {
        private char[] code;
        @Override public Submission send(SmsMessage message) {
            if (code != null) Arrays.fill(code, '\0');
            code = message.code(); return Submission.ACCEPTED;
        }
    }
    private static final class MutableClock extends Clock {
        private final AtomicReference<Instant> time = new AtomicReference<>(Instant.parse("2026-10-29T10:00:00Z"));
        @Override public ZoneId getZone() { return ZoneOffset.UTC; }
        @Override public Clock withZone(ZoneId zone) {
            if (!ZoneOffset.UTC.equals(zone)) throw new IllegalArgumentException(); return this;
        }
        @Override public Instant instant() { return time.get(); }
        void advance(long seconds) { time.updateAndGet(value -> value.plusSeconds(seconds)); }
    }
}
