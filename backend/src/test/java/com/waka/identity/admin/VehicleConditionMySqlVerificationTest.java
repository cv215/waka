package com.waka.identity.admin;

import com.waka.drivers.VehicleConditionException;
import com.waka.drivers.VehicleConditionService;
import com.waka.identity.admission.FileAnswers;
import com.waka.identity.admission.AdmissionCrypto;
import com.waka.identity.admission.AdmissionReviewService;
import com.waka.identity.admission.DocumentCatalog;
import com.waka.identity.admission.EndDates;
import com.waka.identity.admission.PersistentDriverApplicationService;
import com.waka.identity.admission.VehicleFields;
import com.waka.identity.files.DriverDocumentService;
import com.waka.identity.files.IdentityVideoFixtures;
import com.waka.identity.files.PrivateFileStore;
import com.waka.identity.files.VehiclePhotoService;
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
import java.awt.image.BufferedImage;
import java.io.ByteArrayOutputStream;
import java.nio.file.Path;
import java.security.SecureRandom;
import java.time.Clock;
import java.time.Duration;
import java.time.Instant;
import java.time.LocalDate;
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
import java.util.concurrent.TimeUnit;
import java.util.concurrent.atomic.AtomicReference;
import javax.imageio.ImageIO;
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
 * Real opt-in MySQL/V66, founder's decision of 11 December 2026: an approved driver classes the condition of his car (1
 * Correct, 2 Bon, 3 Excellent); examiners (ADMISSION) validate it or not; the client of a ride sees only the validated
 * level of the driver's current car. Whose car it is comes from the session alone; a decision is made once.
 */
@EnabledIfEnvironmentVariable(named = "WAKA_VERIFY_MYSQL", matches = "true")
class VehicleConditionMySqlVerificationTest {
    private record Login(char[] token, UUID account) { }
    private static final List<String> WAIVED = List.of("REGISTRATION_CERTIFICATE", "INSURANCE", "TECHNICAL_INSPECTION", "TRANSPORT_LICENCE",
            "PUBLIC_TRANSPORT_CARD");
    @TempDir Path storage;
    private JdbcTemplate jdbc;
    private byte[][] keys;
    private MutableClock clock;
    private CapturingGateway gateway;
    private PersistentOtpService otp;
    private PersistentSessionService sessions;
    private PersistentAdminService admin;
    private PersistentDriverApplicationService applications;
    private DriverDocumentService documents;
    private AdmissionReviewService reviews;
    private VehiclePhotoService photos;
    private PersistentProfileService profiles;
    private VehicleConditionService conditions;
    private String gate, otpGate;
    private final String client = UUID.randomUUID().toString();
    private byte[] jpeg;
    private LocalDate nextYear;
    private Login agent, paul, amina, stranger;
    private char[] adminToken;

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
        // Long sessions: the daily limit is counted over hours of the test clock.
        sessions = new PersistentSessionService(jdbc, manager, new PersistedOtpProofVerifier(jdbc, otpCrypto, clock),
                new SessionCrypto(keys[2], random), new SessionPolicy(Duration.ofDays(3), Duration.ofDays(2)), clock);
        gate = sessions.identityGateHash();
        admin = new PersistentAdminService(sessions, jdbc, manager, new AdminCrypto(keys[3], keys[4], "test-key", random),
                new AdminPolicy(Duration.ofHours(12), Duration.ofDays(1), 5, Duration.ofSeconds(120), Duration.ofSeconds(300)), clock);
        AdmissionCrypto admissionCrypto = new AdmissionCrypto(keys[5], keys[6], "test-key", random);
        PrivateFileStore store = new PrivateFileStore(storage, keys[7], keys[8], "test-key", random);
        photos = new VehiclePhotoService(sessions, jdbc, store, admin);
        applications = new PersistentDriverApplicationService(sessions, jdbc, manager, admissionCrypto, Duration.ofSeconds(600), clock,
                DocumentCatalog.CURRENT);
        documents = new DriverDocumentService(sessions, applications, jdbc, store, admin);
        reviews = new AdmissionReviewService(sessions, admin, applications, jdbc, admissionCrypto);
        profiles = new PersistentProfileService(sessions, jdbc, manager, new ProfileCrypto(keys[9], keys[10], "test-key", random),
                Duration.ofSeconds(600), clock);
        conditions = new VehicleConditionService(sessions, jdbc, applications, admin, profiles);
        BufferedImage image = new BufferedImage(640, 480, BufferedImage.TYPE_INT_RGB);
        var out = new ByteArrayOutputStream();
        ImageIO.write(image, "jpeg", out);
        jpeg = out.toByteArray();
        nextYear = LocalDate.ofInstant(clock.instant(), ZoneId.of("Africa/Douala")).plusYears(1);

        // Two approved taxi drivers, an account without any driver file, and an examiner.
        paul = login("+2376" + "0".repeat(7) + "5");
        amina = login("+2376" + "0".repeat(7) + "6");
        stranger = login("+2376" + "0".repeat(7) + "7");
        agent = login("+2376" + "0".repeat(7) + "8");
        admin.bootstrapFounder(agent.account, Set.of(AdminFunction.ADMISSION, AdminFunction.HABILITATIONS));
        adminToken = openSession(agent);
        approve(paul, "CE 3187 TX");
        approve(amina, "LT 2045 KA");
        profiles.patch(paul.token, client, UUID.randomUUID(), 1, "Paul Etoa");
    }

    @AfterEach void cleanOnlyRandomNamespacesAndRespectForeignKeys() {
        try {
            if (jdbc != null && gate != null) {
                jdbc.update("DELETE FROM audit_event WHERE correlation_ref IN (SELECT id FROM admin_session WHERE gate_hash=?)", gate);
                jdbc.update("DELETE FROM audit_event WHERE object_type='admin_grant' AND object_ref IN (SELECT id FROM admin_grant WHERE gate_hash=?)", gate);
                // The declarations first: they reference the accounts.
                for (String table : List.of("driver_piece_review", "vehicle_condition", "identity_profile_command", "identity_profile",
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

    @Test void onlyAnApprovedDriverDeclaresALevelFromOneToThree() {
        assertCode(VehicleConditionException.Code.DRIVER_NOT_ALLOWED, () -> conditions.status(stranger.token, client), "no driver file");
        assertCode(VehicleConditionException.Code.DRIVER_NOT_ALLOWED, () -> conditions.declare(stranger.token, client, 3), "no driver file");
        assertCode(VehicleConditionException.Code.DRIVER_NOT_ALLOWED, () -> conditions.declare(agent.token, client, 2), "an examiner is no driver");
        for (int level : new int[] { 0, 4, -1 }) {
            assertCode(VehicleConditionException.Code.INVALID_REQUEST, () -> conditions.declare(paul.token, client, level), "level " + level);
        }
        assertThrows(SessionException.class, () -> conditions.declare("W".repeat(43).toCharArray(), client, 2));
        assertEquals(0, count("SELECT COUNT(*) FROM vehicle_condition WHERE gate_hash=?"), "the refused calls left nothing");

        var empty = conditions.status(paul.token, client);
        assertNull(empty.validatedLevel());
        assertNull(empty.pendingLevel());
        assertEquals(VehicleConditionService.DECLARATIONS_PER_DAY, empty.declarationsLeft());
        var declared = conditions.declare(paul.token, client, 3);
        assertEquals(3, declared.pendingLevel());
        assertEquals(clock.instant(), declared.pendingSince());
        assertNull(declared.validatedLevel());
        // Amina reads her own state only: Paul's declaration is not hers.
        assertNull(conditions.status(amina.token, client).pendingLevel());
    }

    @Test void aNewDeclarationReplacesTheOneWaitingAndTheSameLevelChangesNothing() {
        conditions.declare(paul.token, client, 3);
        assertEquals(3, conditions.declare(paul.token, client, 3).pendingLevel(), "a lost answer sent again");
        assertEquals(1, count("SELECT COUNT(*) FROM vehicle_condition WHERE gate_hash=?"), "the same level again is not a new declaration");
        clock.advance(60);
        var replaced = conditions.declare(paul.token, client, 2);
        assertEquals(2, replaced.pendingLevel());
        assertEquals(1, count("SELECT COUNT(*) FROM vehicle_condition WHERE gate_hash=? AND state='pending'"), "one waiting at most");
        assertEquals(1, count("SELECT COUNT(*) FROM vehicle_condition WHERE gate_hash=? AND state='replaced'"));
        assertEquals(VehicleConditionService.DECLARATIONS_PER_DAY - 2, replaced.declarationsLeft());

        // Validated at 2; declaring 2 again changes nothing; declaring 3 then 2 withdraws the 3.
        decide(waiting(paul), "validate", null);
        int rows = count("SELECT COUNT(*) FROM vehicle_condition WHERE gate_hash=?");
        var same = conditions.declare(paul.token, client, 2);
        assertEquals(2, same.validatedLevel());
        assertNull(same.pendingLevel());
        assertEquals(rows, count("SELECT COUNT(*) FROM vehicle_condition WHERE gate_hash=?"), "the validated level again: nothing new");
        conditions.declare(paul.token, client, 3);
        var back = conditions.declare(paul.token, client, 2);
        assertNull(back.pendingLevel(), "back to the validated level: nothing waits");
        assertEquals(2, back.validatedLevel());
    }

    @Test void fiveDeclarationsADayThenTheDriverWaits() {
        // 1, 2, 3, 1, 2: each one replaces the one before.
        for (int i = 0; i < VehicleConditionService.DECLARATIONS_PER_DAY; i++) {
            conditions.declare(paul.token, client, 1 + i % 3);
            clock.advance(600);
        }
        assertEquals(0, conditions.status(paul.token, client).declarationsLeft());
        assertEquals(2, conditions.status(paul.token, client).pendingLevel());
        assertEquals(2, conditions.declare(paul.token, client, 2).pendingLevel(), "the same level again is never counted");
        var refused = assertThrows(VehicleConditionException.class, () -> conditions.declare(paul.token, client, 3));
        assertEquals(VehicleConditionException.Code.TOO_MANY_DECLARATIONS, refused.code());
        // The first was 50 minutes ago: it leaves the 24 hours in 23 h 10 min.
        assertEquals(24 * 3600 - 3000, refused.retryAfterSeconds());
        assertEquals(VehicleConditionService.DECLARATIONS_PER_DAY, count("SELECT COUNT(*) FROM vehicle_condition WHERE gate_hash=?"));
        assertNull(conditions.status(amina.token, client).pendingLevel(), "Amina's own limit is untouched");
        conditions.declare(amina.token, client, 2);
        clock.advance(24 * 3600 - 3000);
        assertEquals(3, conditions.declare(paul.token, client, 3).pendingLevel(), "the oldest left the day");
    }

    @Test void theClientSeesOnlyTheValidatedLevelOfThisCar() {
        String key = applications.vehicleKeyOf(paul.account, car("CE 3187 TX"));
        conditions.declare(paul.token, client, 3);
        assertNull(VehicleConditionService.validatedLevel(jdbc, gate, paul.account, key), "a level waiting is never shown");
        var refusal = decide(waiting(paul), "refuse", "LEVEL_TOO_HIGH");
        assertEquals("refused", refusal.state());
        assertNull(VehicleConditionService.validatedLevel(jdbc, gate, paul.account, key), "refused: nothing shown");
        var told = conditions.status(paul.token, client);
        assertEquals(3, told.refusedLevel());
        assertEquals("LEVEL_TOO_HIGH", told.refusalReasonCode());
        clock.advance(60);
        conditions.declare(paul.token, client, 2);
        assertNull(conditions.status(paul.token, client).refusedLevel(), "a new declaration waits: the refusal is no longer told");
        decide(waiting(paul), "validate", null);
        assertEquals(2, VehicleConditionService.validatedLevel(jdbc, gate, paul.account, key));
        assertEquals(2, conditions.status(paul.token, client).validatedLevel());
        assertNull(conditions.status(paul.token, client).refusedLevel(), "the validation is newer than the refusal");
        // Another car (another registration): the level validated for the first one is not shown for it.
        assertNull(VehicleConditionService.validatedLevel(jdbc, gate, paul.account, applications.vehicleKeyOf(paul.account, car("CE 9999 AA"))));
        assertNull(VehicleConditionService.validatedLevel(jdbc, gate, amina.account, key), "never another driver's level");
        assertEquals(1, count("SELECT COUNT(*) FROM audit_event WHERE event_type='VEHICLE_CONDITION_DECISION' AND outcome='VALIDATED' "
                + "AND correlation_ref IN (SELECT id FROM admin_session WHERE gate_hash=?)"), "each decision is in the audit journal");
        assertEquals(1, count("SELECT COUNT(*) FROM audit_event WHERE event_type='VEHICLE_CONDITION_DECISION' AND outcome='REFUSED' "
                + "AND reason_code='LEVEL_TOO_HIGH' AND correlation_ref IN (SELECT id FROM admin_session WHERE gate_hash=?)"));
    }

    @Test void examinersSeeTheCarAndItsPhotosButNoAccountNorTheirOwn() {
        conditions.declare(paul.token, client, 3);
        clock.advance(5);
        conditions.declare(amina.token, client, 1);
        // A declaration without an approved file (here the founder's own) is never listed, nor decided.
        UUID own = UUID.randomUUID();
        jdbc.update("INSERT INTO vehicle_condition (gate_hash,id,account_id,level,state,pending_marker,declared_at) VALUES (?,?,?,3,'pending',1,?)",
                gate, own.toString(), agent.account.toString(), java.time.LocalDateTime.ofInstant(clock.instant(), ZoneOffset.UTC));
        var queue = conditions.queue(agent.token, client, adminToken);
        assertEquals(2, queue.size(), "oldest first, never the examiner's own");
        var first = queue.getFirst();
        assertEquals(3, first.level());
        assertEquals("Paul", first.firstName(), "the first name only");
        assertEquals("Marque", first.brand());
        assertEquals("Modele", first.model());
        assertEquals("Bleu", first.color());
        assertEquals(2020, first.year());
        assertNull(first.validatedLevel());
        assertEquals(AdmissionReviewService.VIEWS.size(), first.photos().size(), "the photos of the approved file");
        assertNull(queue.get(1).firstName(), "no name given: none guessed");
        assertCode(VehicleConditionException.Code.NOT_FOUND,
                () -> conditions.decide(agent.token, client, adminToken, own, UUID.randomUUID(), "validate", null), "his own");
        assertCode(VehicleConditionException.Code.NOT_FOUND,
                () -> conditions.decide(agent.token, client, adminToken, UUID.randomUUID(), UUID.randomUUID(), "validate", null), "unknown");
        jdbc.update("DELETE FROM vehicle_condition WHERE gate_hash=? AND id=?", gate, own.toString());
    }

    /** « Il peut pas me toucher » (30 December 2026): the founder's car is seen and decided by him alone. */
    @Test void theFoundersCarIsDecidedByHimAlone() {
        approve(agent, "CE 911 AB");
        conditions.declare(agent.token, client, 2);
        admin.grant(agent.token, client, adminToken, stranger.account, AdminFunction.ADMISSION, "STAFFING");
        char[] strangerToken = openSession(stranger);
        assertTrue(conditions.queue(stranger.token, client, strangerToken).isEmpty());
        UUID his = conditions.queue(agent.token, client, adminToken).getFirst().declarationId();
        assertCode(VehicleConditionException.Code.NOT_FOUND,
                () -> conditions.decide(stranger.token, client, strangerToken, his, UUID.randomUUID(), "refuse", "LEVEL_TOO_HIGH"), "the founder's");
        assertEquals("validated", conditions.decide(agent.token, client, adminToken, his, UUID.randomUUID(), "validate", null).state());
    }

    @Test void aDriverNoLongerApprovedNeverTakesAPlaceInTheQueue() {
        // Security review, 11 December: the page of 50 was cut in SQL and filtered afterwards, so 50 old declarations of
        // drivers no longer approved could hide every valid one. The approval is now checked in the SQL itself.
        conditions.declare(paul.token, client, 3);
        clock.advance(5);
        conditions.declare(amina.token, client, 1);
        UUID paulsDeclaration = waiting(paul);
        jdbc.update("UPDATE driver_application SET state='submitted' WHERE gate_hash=? AND account_id=? AND state='approved'", gate, paul.account.toString());
        var queue = conditions.queue(agent.token, client, adminToken);
        assertEquals(1, queue.size(), "Paul is no longer approved: his older declaration is not listed");
        assertEquals(1, queue.getFirst().level(), "Amina's declaration is");
        assertEquals(1, count("SELECT COUNT(*) FROM vehicle_condition WHERE gate_hash=? AND state='pending' AND account_id IN "
                + "(SELECT account_id FROM driver_application WHERE gate_hash=vehicle_condition.gate_hash AND state='submitted')"),
                "the SQL itself leaves it out, before the limit of the page");
        assertCode(VehicleConditionException.Code.NOT_FOUND,
                () -> conditions.decide(agent.token, client, adminToken, paulsDeclaration, UUID.randomUUID(), "validate", null),
                "nor decided while he is not approved");
        jdbc.update("UPDATE driver_application SET state='approved' WHERE gate_hash=? AND account_id=? AND state='submitted'", gate, paul.account.toString());
        assertEquals(2, conditions.queue(agent.token, client, adminToken).size(), "approved again: listed again");
    }

    @Test void withoutTheFunctionOrTheAdministrativeSessionNothingIsSeenNorDecided() {
        conditions.declare(paul.token, client, 3);
        UUID id = waiting(paul);
        // A driver with no administrative session: refused.
        assertThrows(RuntimeException.class, () -> conditions.queue(amina.token, client, "X".repeat(43).toCharArray()));
        assertThrows(RuntimeException.class,
                () -> conditions.decide(amina.token, client, "X".repeat(43).toCharArray(), id, UUID.randomUUID(), "validate", null));
        // A team member with another function (AUDIT): no access to this queue.
        admin.grant(agent.token, client, adminToken, amina.account, AdminFunction.AUDIT, "STAFFING");
        char[] auditToken = openSession(amina);
        assertCode(VehicleConditionException.Code.NOT_AUTHORIZED, () -> conditions.queue(amina.token, client, auditToken), "AUDIT only");
        assertCode(VehicleConditionException.Code.NOT_AUTHORIZED,
                () -> conditions.decide(amina.token, client, auditToken, id, UUID.randomUUID(), "validate", null), "AUDIT only");
        assertEquals(1, count("SELECT COUNT(*) FROM vehicle_condition WHERE gate_hash=? AND state='pending'"), "still waiting");
    }

    @Test void aDeclarationIsDecidedOnceEvenByTwoExaminersAtTheSameTime() throws Exception {
        conditions.declare(paul.token, client, 3);
        UUID id = waiting(paul);
        UUID key = UUID.randomUUID();
        var made = conditions.decide(agent.token, client, adminToken, id, key, "validate", null);
        assertFalse(made.idempotentReplay());
        var again = conditions.decide(agent.token, client, adminToken, id, key, "validate", null);
        assertTrue(again.idempotentReplay(), "the same request sent again: the same answer");
        assertEquals(made.decidedAt(), again.decidedAt());
        assertCode(VehicleConditionException.Code.IDEMPOTENCY_KEY_REUSED,
                () -> conditions.decide(agent.token, client, adminToken, id, key, "refuse", "PHOTOS_UNCLEAR"), "the key for another decision");
        assertCode(VehicleConditionException.Code.ALREADY_DECIDED,
                () -> conditions.decide(agent.token, client, adminToken, id, UUID.randomUUID(), "refuse", "PHOTOS_UNCLEAR"), "already decided");
        // Replaced before the decision: refused too.
        clock.advance(60);
        conditions.declare(paul.token, client, 1);
        UUID old = waiting(paul);
        // 2, not 3: going back to the level already validated (3) would withdraw the declaration instead of replacing it.
        conditions.declare(paul.token, client, 2);
        assertCode(VehicleConditionException.Code.ALREADY_DECIDED,
                () -> conditions.decide(agent.token, client, adminToken, old, UUID.randomUUID(), "validate", null), "replaced");

        // Two decisions at the same instant: one wins, the other is refused, one audit line.
        UUID raced = waiting(paul);
        var start = new CountDownLatch(1);
        var pool = Executors.newFixedThreadPool(2);
        try {
            Callable<String> validate = () -> { start.await(); return attempt(raced, "validate", null); };
            Callable<String> refuse = () -> { start.await(); return attempt(raced, "refuse", "VEHICLE_MISMATCH"); };
            var a = pool.submit(validate);
            var b = pool.submit(refuse);
            start.countDown();
            List<String> results = new ArrayList<>(List.of(a.get(20, TimeUnit.SECONDS), b.get(20, TimeUnit.SECONDS)));
            assertEquals(1, results.stream().filter(r -> r.equals("validated") || r.equals("refused")).count(), results.toString());
            assertTrue(results.contains("ALREADY_DECIDED"), results.toString());
        } finally { pool.shutdownNow(); }
        assertEquals(1, jdbc.queryForObject("SELECT COUNT(*) FROM audit_event WHERE event_type='VEHICLE_CONDITION_DECISION' AND object_ref=?",
                Integer.class, raced.toString()));
    }

    // ---- Helpers ----

    private String attempt(UUID id, String action, String reason) {
        try { return conditions.decide(agent.token, client, adminToken, id, UUID.randomUUID(), action, reason).state(); }
        catch (VehicleConditionException refused) { return refused.code().name(); }
    }

    private VehicleConditionService.Decision decide(UUID id, String action, String reason) {
        return conditions.decide(agent.token, client, adminToken, id, UUID.randomUUID(), action, reason);
    }

    private UUID waiting(Login driver) {
        return UUID.fromString(jdbc.queryForObject("SELECT id FROM vehicle_condition WHERE gate_hash=? AND account_id=? AND state='pending'",
                String.class, gate, driver.account.toString()));
    }

    private int count(String sql) {
        Integer value = jdbc.queryForObject(sql, Integer.class, gate);
        return value == null ? 0 : value;
    }

    private static void assertCode(VehicleConditionException.Code code, Runnable operation, String reason) {
        assertEquals(code, assertThrows(VehicleConditionException.class, operation::run, reason).code(), reason);
    }

    private static VehicleFields car(String plate) { return new VehicleFields("Marque", "Modele", 2020, "Bleu", plate, 5, 4, "holder"); }

    private void approve(Login driver, String plate) {
        UUID app = applications.create(driver.token, client, UUID.randomUUID(), "taxi").applicationId();
        applications.updateVehicle(driver.token, client, app, UUID.randomUUID(), 1, car(plate));
        for (String view : AdmissionReviewService.VIEWS) photos.upload(driver.token, client, app, view, UUID.randomUUID(), "image/jpeg", jpeg);
        for (var requirement : applications.requirements(driver.token, client, app)) {
            if (requirement.requiredForSubmission()) {
                documents.upload(driver.token, client, app, requirement.code(), UUID.randomUUID(), "image/jpeg", jpeg, nextYear);
            }
        }
        IdentityVideoFixtures.accepted(jdbc, gate, driver.account, clock.instant());
        applications.submit(driver.token, client, app, UUID.randomUUID(), 2, FileAnswers.NOT_NOW);
        clock.advance(61);
        var detail = reviews.detail(agent.token, client, adminToken, app);
        var waivers = new ArrayList<AdmissionReviewService.Waiver>();
        for (String code : WAIVED) waivers.add(new AdmissionReviewService.Waiver(code, "TO_PROVIDE_AFTER_START"));
        reviews.decide(agent.token, client, adminToken, app, UUID.randomUUID(), detail.application().version(), "approve", "ALL_CONDITIONS_MET",
                null, detail.photos().stream().map(p -> new AdmissionReviewService.PhotoReview(p.view(), p.fileId(), "acceptable", null)).toList(),
                detail.requirements().stream().filter(r -> r.documentId() != null)
                        .map(r -> EndDates.accepted(r)).toList(), waivers);
        clock.advance(61);
    }

    private char[] openSession(Login who) {
        byte[] secret = decode(admin.enroll(who.token, client).secret());
        admin.confirmEnrollment(who.token, client, Totp.code(secret, Totp.step(clock.instant()), Totp.DIGITS));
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
        private final AtomicReference<Instant> time = new AtomicReference<>(Instant.parse("2026-12-11T08:00:00Z"));
        @Override public ZoneId getZone() { return ZoneOffset.UTC; }
        @Override public Clock withZone(ZoneId zone) {
            if (!ZoneOffset.UTC.equals(zone)) throw new IllegalArgumentException(); return this;
        }
        @Override public Instant instant() { return time.get(); }
        void advance(long seconds) { time.updateAndGet(value -> value.plusSeconds(seconds)); }
    }
}
