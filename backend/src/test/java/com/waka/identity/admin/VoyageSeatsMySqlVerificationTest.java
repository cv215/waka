package com.waka.identity.admin;

import com.waka.drivers.VoyageSeatsException;
import com.waka.drivers.VoyageSeatsService;
import com.waka.mobility.voyage.PersistentVoyageService;
import com.waka.mobility.voyage.VoyageException;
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
 * Real opt-in MySQL/V68, founder's decision of 11 December 2026 (« permet aux services d'ajouter le nombre de place d'un
 * véhicule mais c'est éligible que pour les transport transville »; up to 30, examiners and founder, 5 per booking): an
 * examiner sets the voyage seats of an approved car within its authorized capacity; the driver may then publish a voyage
 * with that many seats; a client still books five at most; city rides are untouched.
 */
@EnabledIfEnvironmentVariable(named = "WAKA_VERIFY_MYSQL", matches = "true")
class VoyageSeatsMySqlVerificationTest {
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
    private VoyageSeatsService seats;
    private PersistentVoyageService voyages;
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
        keys = new byte[13][32];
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
        seats = new VoyageSeatsService(sessions, jdbc, applications, admin, profiles);
        voyages = new PersistentVoyageService(sessions, jdbc, applications, new ProfileCrypto(keys[11], keys[12], "test-key", random), clock);
        BufferedImage image = new BufferedImage(640, 480, BufferedImage.TYPE_INT_RGB);
        var out = new ByteArrayOutputStream();
        ImageIO.write(image, "jpeg", out);
        jpeg = out.toByteArray();
        nextYear = LocalDate.ofInstant(clock.instant(), ZoneId.of("Africa/Douala")).plusYears(1);

        // Paul drives a 16-seat minibus (15 passengers, 4 offered for the city), Amina a 5-seat car; an account without any
        // driver file, and an examiner.
        paul = login("+2376" + "0".repeat(7) + "5");
        amina = login("+2376" + "0".repeat(7) + "6");
        stranger = login("+2376" + "0".repeat(7) + "7");
        agent = login("+2376" + "0".repeat(7) + "8");
        admin.bootstrapFounder(agent.account, Set.of(AdminFunction.ADMISSION, AdminFunction.HABILITATIONS));
        adminToken = openSession(agent);
        approve(paul, "CE 3187 TX", 16);
        approve(amina, "LT 2045 KA", 5);
        profiles.patch(paul.token, client, UUID.randomUUID(), 1, "Paul Etoa");
    }

    @AfterEach void cleanOnlyRandomNamespacesAndRespectForeignKeys() {
        try {
            if (jdbc != null && gate != null) {
                jdbc.update("DELETE FROM audit_event WHERE correlation_ref IN (SELECT id FROM admin_session WHERE gate_hash=?)", gate);
                jdbc.update("DELETE FROM audit_event WHERE object_type='admin_grant' AND object_ref IN (SELECT id FROM admin_grant WHERE gate_hash=?)", gate);
                // The declarations first: they reference the accounts.
                for (String table : List.of("driver_piece_review", "voyage_reservation", "voyage_price", "voyage_stop", "voyage", "voyage_vehicle_seats", "identity_profile_command", "identity_profile",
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

    @Test void examinersSeeOnlyTheCarsAbleToCarryMoreThanFivePassengersWithoutPlateNorAccount() {
        var listed = seats.list(agent.token, client, adminToken);
        assertEquals(1, listed.size(), "Amina's 5-seat car cannot carry more than five passengers");
        var item = listed.getFirst();
        assertEquals("Paul", item.firstName());
        assertEquals(16, item.authorizedTotalCapacity());
        assertEquals(4, item.cityPassengers());
        assertNull(item.voyageSeats());
        assertEquals(15, item.maxVoyageSeats(), "16 occupants, driver included");
        assertFalse(item.toString().contains("CE 3187"), "no plate in the logs");
    }

    @Test void anExaminerSetsTheVoyageSeatsWithinTheCapacityAndEachChangeIsAudited() {
        UUID file = seats.list(agent.token, client, adminToken).getFirst().applicationId();
        assertCode(VoyageSeatsException.Code.TOO_MANY_SEATS, () -> seats.set(agent.token, client, adminToken, file, 16), "above 15 passengers");
        for (int n : new int[] { 5, 0, 31, -1 }) {
            assertCode(VoyageSeatsException.Code.INVALID_REQUEST, () -> seats.set(agent.token, client, adminToken, file, n), n + " seats");
        }
        var set = seats.set(agent.token, client, adminToken, file, 15);
        assertEquals(15, set.voyageSeats());
        assertEquals(clock.instant(), set.setAt());
        assertEquals(4, set.cityPassengers(), "the city seats never change");
        assertEquals(15, seats.set(agent.token, client, adminToken, file, 15).voyageSeats(), "the same number again");
        assertEquals(1, count("SELECT COUNT(*) FROM audit_event WHERE event_type='VOYAGE_SEATS_CHANGE' AND correlation_ref IN (SELECT id FROM admin_session WHERE gate_hash=?)"),
                "the same number again changes nothing");
        assertEquals(new VoyageSeatsService.DriverSeats(15, true), seats.driverSeats(paul.token, client));
        assertEquals(new VoyageSeatsService.DriverSeats(4, false), seats.driverSeats(amina.token, client), "nothing set: the file's seats");
        assertCode(VoyageSeatsException.Code.DRIVER_NOT_ALLOWED, () -> seats.driverSeats(stranger.token, client), "no driver file");
        // Amina's car: any number above five is beyond its capacity.
        UUID aminaFile = UUID.fromString(jdbc.queryForObject("SELECT id FROM driver_application WHERE gate_hash=? AND account_id=?",
                String.class, gate, amina.account.toString()));
        assertCode(VoyageSeatsException.Code.TOO_MANY_SEATS, () -> seats.set(agent.token, client, adminToken, aminaFile, 6), "a 5-seat car");
        assertCode(VoyageSeatsException.Code.NOT_FOUND, () -> seats.set(agent.token, client, adminToken, UUID.randomUUID(), 10), "unknown file");

        assertNull(seats.set(agent.token, client, adminToken, file, null).voyageSeats(), "removed: back to the file");
        assertEquals(new VoyageSeatsService.DriverSeats(4, false), seats.driverSeats(paul.token, client));
        assertEquals(List.of("SEATS_15", "SEATS_REMOVED"), jdbc.queryForList("SELECT reason_code FROM audit_event WHERE event_type='VOYAGE_SEATS_CHANGE' "
                + "AND correlation_ref IN (SELECT id FROM admin_session WHERE gate_hash=?) ORDER BY id", String.class, gate));
    }

    @Test void theDriverPublishesAVoyageWithTheSeatsSetAndAClientStillBooksFiveAtMost() {
        Instant start = clock.instant().plus(Duration.ofDays(2));
        var stops = List.of(new PersistentVoyageService.Stop("Yaoundé, gare de Mvan", start),
                new PersistentVoyageService.Stop("Douala, Akwa", start.plus(Duration.ofHours(4))));
        var prices = java.util.Map.of("0-1", 6000);
        assertEquals(VoyageException.Code.TOO_MANY_SEATS, assertThrows(VoyageException.class,
                () -> voyages.publish(paul.token, client, UUID.randomUUID(), stops, 5, prices)).code(), "nothing set: the 4 of the file");
        UUID file = seats.list(agent.token, client, adminToken).getFirst().applicationId();
        seats.set(agent.token, client, adminToken, file, 15);
        assertEquals(VoyageException.Code.TOO_MANY_SEATS, assertThrows(VoyageException.class,
                () -> voyages.publish(paul.token, client, UUID.randomUUID(), stops, 16, prices)).code(), "above the seats set");
        var voyage = voyages.publish(paul.token, client, UUID.randomUUID(), stops, 15, prices);
        assertEquals(15, voyage.seats());
        assertEquals(VoyageException.Code.INVALID_REQUEST, assertThrows(VoyageException.class,
                () -> voyages.reserve(stranger.token, client, UUID.randomUUID(), voyage.voyageId(), 0, 1, 6)).code(), "five per booking at most");
        voyages.reserve(stranger.token, client, UUID.randomUUID(), voyage.voyageId(), 0, 1, 5);
        assertEquals(10, voyages.upcoming(stranger.token, client).stream().filter(v -> v.voyageId().equals(voyage.voyageId()))
                .findFirst().orElseThrow().availableSeats().get("0-1"), "15 seats, 5 held");
        // Amina's car keeps the seats of her file.
        assertEquals(VoyageException.Code.TOO_MANY_SEATS, assertThrows(VoyageException.class,
                () -> voyages.publish(amina.token, client, UUID.randomUUID(), stops, 5, prices)).code());
        assertEquals(4, voyages.publish(amina.token, client, UUID.randomUUID(), stops, 4, prices).seats());
    }

    @Test void neverTheExaminersOwnCarNorADisabledAccount() {
        UUID file = seats.list(agent.token, client, adminToken).getFirst().applicationId();
        // Paul becomes an examiner: his own minibus disappears from his list and he cannot set it.
        admin.grant(agent.token, client, adminToken, paul.account, AdminFunction.ADMISSION, "STAFFING");
        char[] paulToken = openSession(paul);
        assertTrue(seats.list(paul.token, client, paulToken).isEmpty(), "never his own car");
        assertCode(VoyageSeatsException.Code.NOT_FOUND, () -> seats.set(paul.token, client, paulToken, file, 15), "his own file");
        // A disabled account: nothing is set.
        jdbc.update("UPDATE identity_account SET status='DISABLED' WHERE gate_hash=? AND id=?", gate, paul.account.toString());
        assertCode(VoyageSeatsException.Code.NOT_FOUND, () -> seats.set(agent.token, client, adminToken, file, 15), "a disabled account");
        assertEquals(0, count("SELECT COUNT(*) FROM voyage_vehicle_seats WHERE gate_hash=?"));
    }

    /** « Il peut pas me toucher » (30 December 2026): the seats of the founder's car are set by him alone. */
    @Test void theFoundersSeatsAreSetByHimAlone() {
        approve(agent, "CE 911 AB", 16);
        admin.grant(agent.token, client, adminToken, stranger.account, AdminFunction.ADMISSION, "STAFFING");
        char[] strangerToken = openSession(stranger);
        UUID his = UUID.fromString(jdbc.queryForObject("SELECT id FROM driver_application WHERE gate_hash=? AND account_id=?", String.class, gate, agent.account.toString()));
        assertTrue(seats.list(stranger.token, client, strangerToken).stream().noneMatch(one -> one.applicationId().equals(his)));
        assertCode(VoyageSeatsException.Code.NOT_FOUND, () -> seats.set(stranger.token, client, strangerToken, his, 6), "the founder's");
        assertTrue(seats.list(agent.token, client, adminToken).stream().anyMatch(one -> one.applicationId().equals(his)));
        assertEquals(14, seats.set(agent.token, client, adminToken, his, 14).voyageSeats());
    }

    @Test void aNumberNoLongerFittingTheCarOrAnotherCarIsIgnored() {
        Instant start = clock.instant().plus(Duration.ofDays(2));
        var stops = List.of(new PersistentVoyageService.Stop("Yaoundé, gare de Mvan", start),
                new PersistentVoyageService.Stop("Douala, Akwa", start.plus(Duration.ofHours(4))));
        var prices = java.util.Map.of("0-1", 6000);
        UUID file = seats.list(agent.token, client, adminToken).getFirst().applicationId();
        seats.set(agent.token, client, adminToken, file, 15);
        // As if the file now declared fewer occupants than the number set (16 occupants: 15 passengers at most).
        jdbc.update("UPDATE voyage_vehicle_seats SET seats=20 WHERE gate_hash=? AND account_id=?", gate, paul.account.toString());
        assertEquals(new VoyageSeatsService.DriverSeats(4, false), seats.driverSeats(paul.token, client), "20 no longer fits");
        assertNull(seats.list(agent.token, client, adminToken).getFirst().voyageSeats());
        assertEquals(VoyageException.Code.TOO_MANY_SEATS, assertThrows(VoyageException.class,
                () -> voyages.publish(paul.token, client, UUID.randomUUID(), stops, 20, prices)).code());
        // The number was set for another car (another key): it does not follow the driver.
        jdbc.update("UPDATE voyage_vehicle_seats SET seats=15, vehicle_key=? WHERE gate_hash=? AND account_id=?",
                "c".repeat(64), gate, paul.account.toString());
        assertEquals(new VoyageSeatsService.DriverSeats(4, false), seats.driverSeats(paul.token, client), "another car");
        assertEquals(VoyageException.Code.TOO_MANY_SEATS, assertThrows(VoyageException.class,
                () -> voyages.publish(paul.token, client, UUID.randomUUID(), stops, 15, prices)).code());
    }

    @Test void withoutTheFunctionOrTheAdministrativeSessionNothingIsSeenNorChanged() {
        UUID file = seats.list(agent.token, client, adminToken).getFirst().applicationId();
        assertThrows(RuntimeException.class, () -> seats.list(amina.token, client, "X".repeat(43).toCharArray()));
        assertThrows(RuntimeException.class, () -> seats.set(amina.token, client, "X".repeat(43).toCharArray(), file, 10));
        // A team member with another function (AUDIT): no access.
        admin.grant(agent.token, client, adminToken, amina.account, AdminFunction.AUDIT, "STAFFING");
        char[] auditToken = openSession(amina);
        assertCode(VoyageSeatsException.Code.NOT_AUTHORIZED, () -> seats.list(amina.token, client, auditToken), "AUDIT only");
        assertCode(VoyageSeatsException.Code.NOT_AUTHORIZED, () -> seats.set(amina.token, client, auditToken, file, 10), "AUDIT only");
        assertEquals(0, count("SELECT COUNT(*) FROM voyage_vehicle_seats WHERE gate_hash=?"), "nothing set");
    }

    private int count(String sql) {
        Integer value = jdbc.queryForObject(sql, Integer.class, gate);
        return value == null ? 0 : value;
    }

    private static void assertCode(VoyageSeatsException.Code code, Runnable operation, String reason) {
        assertEquals(code, assertThrows(VoyageSeatsException.class, operation::run, reason).code(), reason);
    }

    private static VehicleFields car(String plate, int total) { return new VehicleFields("Toyota", "Hiace", 2019, "Blanc", plate, total, 4, "holder"); }

    private void approve(Login driver, String plate, int total) {
        UUID app = applications.create(driver.token, client, UUID.randomUUID(), "taxi").applicationId();
        applications.updateVehicle(driver.token, client, app, UUID.randomUUID(), 1, car(plate, total));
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
