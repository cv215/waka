package com.waka.identity.admin;

import com.waka.identity.admission.FileAnswers;
import com.waka.identity.admission.AdmissionCrypto;
import com.waka.identity.admission.AdmissionReviewService;
import com.waka.identity.admission.DocumentCatalog;
import com.waka.identity.admission.PersistentDriverApplicationService;
import com.waka.identity.admission.VehicleFields;
import com.waka.identity.otp.OtpCrypto;
import com.waka.identity.otp.OtpPolicy;
import com.waka.identity.otp.PersistentOtpService;
import com.waka.identity.otp.PersistedOtpProofVerifier;
import com.waka.identity.otp.SmsGateway;
import com.waka.identity.otp.SmsMessage;
import com.waka.identity.profile.PersistentProfileService;
import com.waka.identity.profile.ProfileCrypto;
import com.waka.identity.session.PersistentSessionService;
import com.waka.identity.session.SessionCrypto;
import com.waka.identity.session.SessionException;
import com.waka.identity.session.SessionGrant;
import com.waka.identity.session.SessionPolicy;
import com.waka.referrals.ReferralException;
import java.io.ByteArrayOutputStream;
import java.nio.charset.StandardCharsets;
import java.security.SecureRandom;
import java.time.Clock;
import java.time.Duration;
import java.time.Instant;
import java.time.ZoneId;
import java.time.ZoneOffset;
import java.util.Arrays;
import java.util.List;
import java.util.Objects;
import java.util.Set;
import java.util.UUID;
import java.util.concurrent.Callable;
import java.util.concurrent.CountDownLatch;
import java.util.concurrent.Executors;
import java.util.concurrent.TimeUnit;
import java.util.concurrent.atomic.AtomicReference;
import org.junit.jupiter.api.AfterEach;
import org.junit.jupiter.api.BeforeEach;
import org.junit.jupiter.api.Test;
import org.junit.jupiter.api.condition.EnabledIfEnvironmentVariable;
import org.springframework.jdbc.core.JdbcTemplate;
import org.springframework.jdbc.datasource.DataSourceTransactionManager;
import org.springframework.jdbc.datasource.DriverManagerDataSource;

import static org.junit.jupiter.api.Assertions.*;

/**
 * Real opt-in MySQL/V110, founder's decisions of 24 December 2026 (K92): « Comment as-tu connu Ouimoon ? » once, for a new
 * account; a commercial's code before the first sending of the file, once, never corrected; the counts for the founder, the
 * deputy and the chief of finances; the names, and who creates or stops, for the founder and the deputy (DIRECTION, K106).
 */
@EnabledIfEnvironmentVariable(named = "WAKA_VERIFY_MYSQL", matches = "true")
class CommercialsMySqlVerificationTest {
    private record Login(char[] token, UUID account) { }
    private JdbcTemplate jdbc;
    private byte[][] keys;
    private MutableClock clock;
    private CapturingGateway gateway;
    private PersistentOtpService otp;
    private PersistentSessionService sessions;
    private PersistentAdminService admin;
    private PersistentDriverApplicationService applications;
    private AdmissionReviewService reviews;
    private PersistentProfileService profiles;
    private Commercials commercials;
    private String month;
    private final java.util.Map<Login, byte[]> secrets = new java.util.IdentityHashMap<>();
    private String gate, otpGate;
    private final String client = UUID.randomUUID().toString();
    private Login founder, deputy, finances, examiner, paul, amina;
    private char[] founderToken, deputyToken, financesToken, examinerToken;

    @BeforeEach void prepare() throws Exception {
        String url = required("WAKA_DB_URL");
        if (!url.startsWith("jdbc:mysql://127.0.0.1:3306/waka_test?")
                || !url.contains("sslMode=VERIFY_CA") || url.contains("user=") || url.contains("password=")) {
            throw new IllegalStateException("LOCAL_TEST_DATABASE_REQUIRED");
        }
        DriverManagerDataSource source = new DriverManagerDataSource();
        source.setUrl(url); source.setUsername(required("WAKA_DB_USER")); source.setPassword(required("WAKA_DB_PASSWORD"));
        jdbc = new JdbcTemplate(source); jdbc.setQueryTimeout(5);
        DataSourceTransactionManager manager = new DataSourceTransactionManager(source);
        SecureRandom random = new SecureRandom();
        keys = new byte[11][32];
        for (byte[] key : keys) random.nextBytes(key);
        OtpCrypto otpCrypto = new OtpCrypto(keys[0], keys[1], random);
        clock = new MutableClock(); gateway = new CapturingGateway();
        otp = new PersistentOtpService(jdbc, manager, otpCrypto, new OtpPolicy(100), gateway, clock);
        // Long sessions: a document expires after a few days of the test clock.
        sessions = new PersistentSessionService(jdbc, manager, new PersistedOtpProofVerifier(jdbc, otpCrypto, clock),
                new SessionCrypto(keys[2], random), new SessionPolicy(Duration.ofDays(30), Duration.ofDays(20)), clock);
        gate = sessions.identityGateHash();
        admin = new PersistentAdminService(sessions, jdbc, manager, new AdminCrypto(keys[3], keys[4], "test-key", random),
                new AdminPolicy(Duration.ofHours(12), Duration.ofDays(1), 5, Duration.ofSeconds(120), Duration.ofSeconds(300)), clock);
        AdmissionCrypto admissionCrypto = new AdmissionCrypto(keys[5], keys[6], "test-key", random);
        applications = new PersistentDriverApplicationService(sessions, jdbc, manager, admissionCrypto, Duration.ofSeconds(600), clock,
                DocumentCatalog.CURRENT);
        reviews = new AdmissionReviewService(sessions, admin, applications, jdbc, admissionCrypto);
        profiles = new PersistentProfileService(sessions, jdbc, manager, new ProfileCrypto(keys[9], keys[10], "test-key", random),
                Duration.ofSeconds(600), clock);
        commercials = new Commercials(sessions, admin, profiles, applications, random);
        month = "2026-12";

        // The founder, the deputy and the chief of finances with what their posts give (StaffPostTest), and an examiner.
        founder = login("+237600000008");
        admin.bootstrapFounder(founder.account, Set.of(AdminFunction.ADMISSION, AdminFunction.HABILITATIONS, AdminFunction.PROMOTION_APPROVAL));
        founderToken = openSession(founder);
        deputy = login("+237600000001");
        finances = login("+237600000002");
        examiner = login("+237600000007");
        for (AdminFunction function : List.of(AdminFunction.ADMISSION, AdminFunction.PROMOTION_APPROVAL, AdminFunction.DIRECTION)) grant(deputy, function);
        for (AdminFunction function : List.of(AdminFunction.FINANCE, AdminFunction.PROMOTION_APPROVAL)) grant(finances, function);
        grant(examiner, AdminFunction.ADMISSION);
        deputyToken = openSession(deputy);
        financesToken = openSession(finances);
        examinerToken = openSession(examiner);
        clock.advance(3 * 3600); // codes asked from one device are limited over a few hours
        paul = login("+237600000005");
        amina = login("+237600000006");
        profiles.patch(paul.token, client, UUID.randomUUID(), 1, "Paul Etoa");
    }

    @AfterEach void cleanOnlyRandomNamespacesAndRespectForeignKeys() {
        try {
            if (jdbc != null && gate != null) {
                jdbc.update("DELETE FROM audit_event WHERE correlation_ref IN (SELECT id FROM admin_session WHERE gate_hash=?)", gate);
                jdbc.update("DELETE FROM audit_event WHERE object_type='admin_grant' AND object_ref IN (SELECT id FROM admin_grant WHERE gate_hash=?)", gate);
                // The pieces first: they reference the accounts, the files and the documents.
                for (String table : List.of("commercial_link", "commercial", "account_welcome", "referral_attempt", "driver_piece_review", "identity_profile_command", "identity_profile",
                        "admission_declaration", "admission_waiver", "admission_document_review", "admission_photo_review", "admission_decision",
                        "driver_document", "vehicle_photo", "driver_application_command", "driver_application", "admin_session", "admin_totp",
                        "admin_grant", "identity_session", "identity_video", "filing_city", "connection_city", "connection_city_day", "identity_account",
                        "identity_session_gate")) {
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

    @Test void theQuestionIsAskedOnceToANewAccountOnly() {
        assertEquals(new Commercials.WelcomeView(true, null, null, true, true), commercials.welcome(paul.token, client));
        assertEquals("FRIEND", commercials.answer(paul.token, client, "FRIEND").source());
        assertEquals("FRIEND", commercials.answer(paul.token, client, "OTHER").source(), "the first answer stays");
        assertFalse(commercials.welcome(paul.token, client).ask());
        assertTrue(commercials.welcome(amina.token, client).ask(), "one person's answer is not another's");
        assertReferral(ReferralException.Code.INVALID_REQUEST, () -> commercials.answer(amina.token, client, "RADIO"));
        clock.advance(Commercials.ASKED_FOR.toSeconds());
        assertFalse(commercials.welcome(amina.token, client).ask(), "nobody who already uses Ouimoon is asked");
        assertTrue(commercials.welcome(amina.token, client).codeOpen(), "the code stays possible before the sending");
        assertThrows(SessionException.class, () -> commercials.welcome("A".repeat(43).toCharArray(), client));
    }

    @Test void aCommercialIsRecognizedThenKeptOnceForAll() {
        var emile = create("Emile Mbarga", "YAOUNDE");
        var rose = create("Rose Nkoulou", "DOUALA");
        assertEquals("Rose Nkoulou", rose.name());
        assertNotEquals(emile.code(), rose.code());
        assertTrue(Commercials.CODE.matcher(emile.code()).matches());

        assertEquals(new Commercials.CommercialName("Emile M.", "YAOUNDE"), commercials.look(paul.token, client, emile.code()));
        assertNull(commercials.welcome(paul.token, client).commercial(), "looking keeps nothing");
        var kept = commercials.attach(paul.token, client, emile.code());
        assertTrue(kept.created());
        assertEquals("Emile M.", kept.name());
        clock.advance(60);
        var again = commercials.attach(paul.token, client, emile.code());
        assertFalse(again.created());
        assertEquals(kept.attachedAt(), again.attachedAt());
        assertReferral(ReferralException.Code.REFERRER_ALREADY_SET, () -> commercials.attach(paul.token, client, rose.code()));
        assertEquals("Emile M.", commercials.welcome(paul.token, client).commercial());
        assertFalse(commercials.welcome(paul.token, client).codeOpen());
        // The app of before does not say which side it is: with the clients, until a driver's file is opened.
        assertEquals(List.of(0, 1), List.of(view(emile.id()).registered(), view(emile.id()).clients()));
        draft(paul, "CE 3187 TX");
        assertEquals(List.of(1, 0), List.of(view(emile.id()).registered(), view(emile.id()).clients()));
        assertEquals(0, view(rose.id()).registered());
        assertEquals(0, rows("referral_link"), "never a sponsor: no money follows");
        assertFalse(new String(jdbc.queryForObject("SELECT name_cipher FROM commercial WHERE gate_hash=? AND id=?", byte[].class, gate,
                emile.id().toString()), StandardCharsets.UTF_8).contains("Mbarga"), "the name is encrypted in the base");
    }

    @Test void afterTheFirstSendingNoCodeIsAcceptedAnyMore() {
        var emile = create("Emile Mbarga", "YAOUNDE");
        UUID file = draft(paul, "CE 3187 TX");
        assertTrue(commercials.welcome(paul.token, client).codeOpen(), "a file being filled in is not sent");
        applications.submit(paul.token, client, file, UUID.randomUUID(), 2, FileAnswers.NOT_NOW);
        assertFalse(commercials.welcome(paul.token, client).codeOpen());
        assertReferral(ReferralException.Code.WINDOW_CLOSED, () -> commercials.attach(paul.token, client, emile.code()));
        clock.advance(61);
        approve(file);
        assertReferral(ReferralException.Code.WINDOW_CLOSED, () -> commercials.attach(paul.token, client, emile.code()));
        // Another file afterwards opens nothing: this driver was already here.
        applications.create(paul.token, client, UUID.randomUUID(), "private");
        assertReferral(ReferralException.Code.WINDOW_CLOSED, () -> commercials.attach(paul.token, client, emile.code()));
        assertEquals(0, rows("commercial_link"));
        assertEquals(0, view(emile.id()).allRegistered());
    }

    @Test void unknownAndStoppedCodesGetTheSameAnswerAndFiveTriesADay() {
        var emile = create("Emile Mbarga", "YAOUNDE");
        var rose = create("Rose Nkoulou", "DOUALA");
        commercials.change(founder.token, client, founderToken, rose.id(), false);
        String unknown = List.of("ABCDEF", "ABCDEG", "ABCDEH").stream().filter(c -> !c.equals(emile.code()) && !c.equals(rose.code())).findFirst().orElseThrow();
        assertReferral(ReferralException.Code.CODE_NOT_RECOGNIZED, () -> commercials.look(paul.token, client, rose.code()));
        assertReferral(ReferralException.Code.CODE_NOT_RECOGNIZED, () -> commercials.look(paul.token, client, unknown));
        assertReferral(ReferralException.Code.CODE_NOT_RECOGNIZED, () -> commercials.attach(paul.token, client, rose.code()));
        assertReferral(ReferralException.Code.CODE_NOT_RECOGNIZED, () -> commercials.attach(paul.token, client, unknown));
        assertReferral(ReferralException.Code.CODE_NOT_RECOGNIZED, () -> commercials.look(paul.token, client, unknown));
        assertReferral(ReferralException.Code.TOO_MANY_ATTEMPTS, () -> commercials.look(paul.token, client, emile.code()));
        assertReferral(ReferralException.Code.TOO_MANY_ATTEMPTS, () -> commercials.attach(paul.token, client, emile.code()));
        assertEquals("Emile M.", commercials.look(amina.token, client, emile.code()).name(), "one account's tries never stop another");
        for (String malformed : new String[] { null, "", "abcdef", "ABCDE", "ABCDEFG", "ABCDE0", "' OR 1" }) {
            assertReferral(ReferralException.Code.INVALID_REQUEST, () -> commercials.attach(amina.token, client, malformed));
        }
        clock.advance(24 * 3600 + 1);
        assertTrue(commercials.attach(paul.token, client, emile.code()).created());
    }

    @Test void twoCodesAtTheSameTimeLeaveOneCommercial() throws Exception {
        var emile = create("Emile Mbarga", "YAOUNDE");
        var rose = create("Rose Nkoulou", "DOUALA");
        var start = new CountDownLatch(1);
        try (var pool = Executors.newFixedThreadPool(2)) {
            var a = pool.submit(attaching(start, emile.code()));
            var b = pool.submit(attaching(start, rose.code()));
            start.countDown();
            assertEquals(Set.of("kept", "REFERRER_ALREADY_SET"), Set.of(a.get(30, TimeUnit.SECONDS), b.get(30, TimeUnit.SECONDS)));
        }
        assertEquals(1, rows("commercial_link"));
    }

    @Test void theCountsFollowTheFileMonthByMonthInCameroonTime() {
        var emile = create("Emile Mbarga", "YAOUNDE");
        commercials.attach(paul.token, client, emile.code(), Commercials.Side.DRIVER, true);
        commercials.attach(amina.token, client, emile.code(), Commercials.Side.DRIVER, true);
        commercials.answer(amina.token, client, "COMMERCIAL");
        UUID file = draft(paul, "CE 3187 TX");
        applications.submit(paul.token, client, file, UUID.randomUUID(), 2, FileAnswers.NOT_NOW);
        assertCounts(view(emile.id()), 2, 1, 0, 2, 1, 0);

        // 31 December, 23:30 UTC: already January in Douala.
        clock.advance(Duration.between(clock.instant(), Instant.parse("2026-12-31T23:30:00Z")).toSeconds());
        founderToken = openSession(founder);
        approve(file);
        assertCounts(view(emile.id()), 2, 1, 0, 2, 1, 1);
        month = "2027-01";
        assertCounts(view(emile.id()), 0, 0, 1, 2, 1, 1);
        assertEquals(0, sources().get("COMMERCIAL"));

        // A second file, approved later, never counts the same driver twice.
        clock.advance(61);
        UUID change = applications.create(paul.token, client, UUID.randomUUID(), "private").applicationId();
        applications.updateVehicle(paul.token, client, change, UUID.randomUUID(), 1, car("CE 4410 BC"));
        applications.submit(paul.token, client, change, UUID.randomUUID(), 2, FileAnswers.NOT_NOW);
        clock.advance(61);
        approve(change);
        assertCounts(view(emile.id()), 0, 0, 1, 2, 1, 1);
        month = "2026-12";
        assertCounts(view(emile.id()), 2, 1, 0, 2, 1, 1);
        assertEquals(1, sources().get("COMMERCIAL"));

        // Stopped, he keeps his drivers, and comes after those who still work.
        create("Zita Abena", "OTHER");
        commercials.change(founder.token, client, founderToken, emile.id(), false);
        var all = commercials.month(founder.token, client, founderToken, month).commercials();
        assertEquals(List.of("Zita Abena", "Emile Mbarga"), all.stream().map(Commercials.CommercialView::name).toList());
        assertCounts(all.getLast(), 2, 1, 0, 2, 1, 1);
    }

    /** What the founder must look at before paying; nothing is taken off by itself. */
    @Test void aSharedCarOrAClosedAccountIsPointedOut() {
        var emile = create("Emile Mbarga", "YAOUNDE");
        commercials.attach(paul.token, client, emile.code());
        UUID file = draft(paul, "CE 3187 TX");
        applications.submit(paul.token, client, file, UUID.randomUUID(), 2, FileAnswers.NOT_NOW);
        clock.advance(61);
        approve(file);
        assertEquals(0, view(emile.id()).toCheck());
        assertFalse(only(emile).sameCar());
        assertEquals("open", only(emile).account());

        // The same plate on another account, written otherwise and never signed up by anyone: a draft says nothing yet.
        UUID copy = draft(amina, "ce3187tx");
        assertEquals(0, view(emile.id()).toCheck());
        applications.submit(amina.token, client, copy, UUID.randomUUID(), 2, FileAnswers.NOT_NOW);
        assertEquals(1, view(emile.id()).toCheck());
        assertTrue(only(emile).sameCar());
        assertEquals(1, view(emile.id()).approved());

        // Another car: only the state of the account speaks.
        jdbc.update("UPDATE driver_application SET submitted_at=NULL,state='draft' WHERE gate_hash=? AND id=?", gate, copy.toString());
        assertEquals(0, view(emile.id()).toCheck());
        jdbc.update("UPDATE identity_account SET status='DISABLED' WHERE gate_hash=? AND id=?", gate, paul.account.toString());
        assertEquals(1, view(emile.id()).toCheck());
        assertEquals("suspended", only(emile).account());
        assertEquals("Paul Etoa", only(emile).name());
        assertEquals(1, view(emile.id()).approved());
    }

    /** The sending and the code at the same instant: the code is kept before the sending, or refused after it. */
    @Test void theCodeAndTheSendingAtTheSameTimeNeverCross() throws Exception {
        var emile = create("Emile Mbarga", "YAOUNDE");
        for (Login driver : List.of(paul, amina)) {
            UUID file = draft(driver, driver == paul ? "CE 3187 TX" : "LT 4410 BC");
            var start = new CountDownLatch(1);
            String answer;
            try (var pool = Executors.newFixedThreadPool(2)) {
                var code = pool.submit(() -> {
                    start.await(10, TimeUnit.SECONDS);
                    try { commercials.attach(driver.token, client, emile.code()); return "kept"; }
                    catch (ReferralException refused) { return refused.code().name(); }
                });
                var sent = pool.submit(() -> { start.await(10, TimeUnit.SECONDS); return applications.submit(driver.token, client, file, UUID.randomUUID(), 2, FileAnswers.NOT_NOW); });
                start.countDown();
                answer = code.get(30, TimeUnit.SECONDS);
                sent.get(30, TimeUnit.SECONDS);
            }
            assertTrue(Set.of("kept", "WINDOW_CLOSED").contains(answer), answer);
            Integer kept = jdbc.queryForObject("SELECT COUNT(*) FROM commercial_link WHERE gate_hash=? AND account_id=? AND sent_at IS NOT NULL",
                    Integer.class, gate, driver.account.toString());
            assertEquals("kept".equals(answer) ? 1 : 0, kept, "kept before: the sending is counted");
        }
        assertEquals(view(emile.id()).allRegistered(), view(emile.id()).allSent());
    }

    @Test void eachRoleSeesAndDoesOnlyItsOwnPart() {
        var emile = create("Emile Mbarga", "YAOUNDE");
        commercials.attach(paul.token, client, emile.code(), Commercials.Side.DRIVER, true);

        var founders = commercials.month(founder.token, client, founderToken, month);
        assertTrue(founders.mayManage() && founders.mayReadDrivers());
        var deputys = commercials.month(deputy.token, client, deputyToken, month);
        assertTrue(deputys.mayManage() && deputys.mayReadDrivers());
        var chiefs = commercials.month(finances.token, client, financesToken, month);
        assertTrue(!chiefs.mayManage() && !chiefs.mayReadDrivers());
        assertEquals(1, chiefs.commercials().getFirst().registered());
        assertAdmin(AdminException.Code.NOT_AUTHORIZED, () -> commercials.month(examiner.token, client, examinerToken, month));

        for (var who : List.of(founder, deputy)) {
            var drivers = commercials.drivers(who.token, client, who == founder ? founderToken : deputyToken, emile.id());
            assertEquals(List.of("Paul Etoa"), drivers.drivers().stream().map(Commercials.DriverView::name).toList());
            assertNull(drivers.drivers().getFirst().fileState());
            assertEquals(1, audits("COMMERCIAL_DRIVERS_READ", who, emile.id()));
        }
        assertAdmin(AdminException.Code.NOT_AUTHORIZED, () -> commercials.drivers(finances.token, client, financesToken, emile.id()));
        assertAdmin(AdminException.Code.NOT_AUTHORIZED, () -> commercials.drivers(examiner.token, client, examinerToken, emile.id()));
        assertAdmin(AdminException.Code.NOT_FOUND, () -> commercials.drivers(founder.token, client, founderToken, UUID.randomUUID()));

        for (var who : List.of(finances, examiner)) {
            char[] token = who == finances ? financesToken : examinerToken;
            assertAdmin(AdminException.Code.NOT_AUTHORIZED, () -> commercials.change(who.token, client, token, emile.id(), false));
        }
        // An ordinary person, and a founder's administrative token in somebody else's hands.
        assertThrows(AdminException.class, () -> commercials.month(paul.token, client, founderToken, month));
        assertThrows(AdminException.class, () -> commercials.month(founder.token, client, "A".repeat(43).toCharArray(), month));
        assertEquals(1, rows("commercial"));
        assertTrue(view(emile.id()).active());

        // The deputy stops one: the journal says by which access.
        assertFalse(commercials.change(deputy.token, client, deputyToken, emile.id(), false).active());
        assertEquals(List.of("DIRECTION"), jdbc.queryForList("SELECT actor_scope FROM audit_event WHERE event_type='COMMERCIAL_STOPPED' AND object_ref=?",
                String.class, emile.id().toString()));
    }

    /** The commercials of before K119: their code is stopped and given back; nobody creates a new one without an account. */
    @Test void aCommercialOfBeforeIsStoppedAndGivenBackAndWrongMonthsAreRefused() {
        var emile = create("Emile Mbarga", "YAOUNDE");
        UUID id = emile.id();
        assertFalse(commercials.change(founder.token, client, founderToken, id, false).active());
        assertFalse(commercials.change(founder.token, client, founderToken, id, false).active());
        assertEquals(1, audits("COMMERCIAL_STOPPED", founder, id), "the same choice again is not an event");
        assertTrue(commercials.change(founder.token, client, founderToken, id, true).active());
        assertEquals(emile.code(), view(id).code(), "the code never changes");
        assertEquals("NONE", view(id).holder());
        assertAdmin(AdminException.Code.NOT_FOUND, () -> commercials.change(founder.token, client, founderToken, UUID.randomUUID(), true));
        for (String wrong : new String[] { null, "2026", "2026-13", "2026-11", "2026-12-01", "' OR 1" }) {
            assertAdmin(AdminException.Code.INVALID_REQUEST, () -> commercials.month(founder.token, client, founderToken, wrong));
        }
    }

    // ---- Helpers ----

    private void grant(Login who, AdminFunction function) { admin.grant(founder.token, client, founderToken, who.account, function, "STAFFING"); }
    private Commercials.CommercialView create(String name, String city) {
        // As the version of before K119 wrote it: a name, a town and a code, without an account.
        UUID id = UUID.randomUUID();
        String code = new java.util.Random().ints(6, 0, 32).mapToObj(i -> "" + com.waka.referrals.PersistentReferralService.ALPHABET.charAt(i))
                .collect(java.util.stream.Collectors.joining());
        var now = java.time.LocalDateTime.ofInstant(clock.instant(), java.time.ZoneOffset.UTC);
        jdbc.update("INSERT INTO commercial (gate_hash,id,key_id,name_cipher,city,code,active,created_by,created_at,updated_at) VALUES (?,?,?,?,?,?,1,?,?,?)", gate, id.toString(),
                admin.crypto().keyId(), admin.crypto().encrypt(name.getBytes(StandardCharsets.UTF_8), Prospectors.aad(gate, id.toString())), city, code,
                founder.account.toString(), now, now);
        return view(id);
    }
    private Commercials.CommercialView view(UUID id) {
        return commercials.month(founder.token, client, founderToken, month).commercials().stream().filter(c -> c.id().equals(id)).findFirst().orElseThrow();
    }
    private Commercials.DriverView only(Commercials.CommercialView of) {
        return commercials.drivers(founder.token, client, founderToken, of.id()).drivers().getFirst();
    }
    private java.util.Map<String, Integer> sources() {
        return commercials.month(founder.token, client, founderToken, month).sources().stream()
                .collect(java.util.stream.Collectors.toMap(Commercials.SourceCount::source, Commercials.SourceCount::count));
    }
    private static void assertCounts(Commercials.CommercialView view, int... expected) {
        assertArrayEquals(expected, new int[] { view.registered(), view.sent(), view.approved(), view.allRegistered(), view.allSent(), view.allApproved() });
    }
    private Callable<String> attaching(CountDownLatch start, String code) {
        return () -> {
            start.await(10, TimeUnit.SECONDS);
            try { commercials.attach(paul.token, client, code); return "kept"; }
            catch (ReferralException refused) { return refused.code().name(); }
        };
    }
    private int rows(String table) {
        return Objects.requireNonNull(jdbc.queryForObject("SELECT COUNT(*) FROM " + table + " WHERE gate_hash=?", Integer.class, gate));
    }
    private int audits(String event, Login actor, UUID object) {
        return Objects.requireNonNull(jdbc.queryForObject("SELECT COUNT(*) FROM audit_event WHERE event_type=? AND actor_ref=? AND object_type='commercial' AND object_ref=?",
                Integer.class, event, actor.account.toString(), object.toString()));
    }
    private void approve(UUID app) {
        var detail = reviews.detail(founder.token, client, founderToken, app);
        reviews.decide(founder.token, client, founderToken, app, UUID.randomUUID(), detail.application().version(), "approve",
                "APPROVED_WITH_WAIVER", null, List.of(), List.of());
    }
    private static void assertReferral(ReferralException.Code code, Runnable operation) {
        assertEquals(code, assertThrows(ReferralException.class, operation::run).code());
    }
    private static void assertAdmin(AdminException.Code code, Runnable operation) {
        assertEquals(code, assertThrows(AdminException.class, operation::run).code());
    }
    private static VehicleFields car(String plate) { return new VehicleFields("Marque", "Modele", 2020, "Bleu", plate, 5, 4, "holder"); }

    private UUID draft(Login driver, String plate) {
        UUID app = applications.create(driver.token, client, UUID.randomUUID(), "taxi").applicationId();
        applications.updateVehicle(driver.token, client, app, UUID.randomUUID(), 1, car(plate));
        return app;
    }
    private char[] openSession(Login who) {
        byte[] secret = secrets.get(who);
        if (secret == null) {
            secret = decode(admin.enroll(who.token, client).secret());
            secrets.put(who, secret);
            admin.confirmEnrollment(who.token, client, Totp.code(secret, Totp.step(clock.instant()), Totp.DIGITS));
        }
        clock.advance(30);
        try (var grant = admin.open(who.token, client, Totp.code(secret, Totp.step(clock.instant()), Totp.DIGITS))) {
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
        private final AtomicReference<Instant> time = new AtomicReference<>(Instant.parse("2026-12-20T08:00:00Z"));
        @Override public ZoneId getZone() { return ZoneOffset.UTC; }
        @Override public Clock withZone(ZoneId zone) {
            if (!ZoneOffset.UTC.equals(zone)) throw new IllegalArgumentException(); return this;
        }
        @Override public Instant instant() { return time.get(); }
        void advance(long seconds) { time.updateAndGet(value -> value.plusSeconds(seconds)); }
    }
}
