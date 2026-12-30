package com.waka.identity.admin;

import com.waka.geo.GeoPoint;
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
import com.waka.identity.session.PersistentSessionService;
import com.waka.identity.session.SessionCrypto;
import com.waka.identity.session.SessionException;
import com.waka.identity.session.SessionGrant;
import com.waka.identity.session.SessionPolicy;
import com.waka.mobility.road.PersistentRoadReportService;
import com.waka.mobility.road.PersistentRoadReportService.ReportView;
import com.waka.mobility.road.RoadReportException;
import java.awt.image.BufferedImage;
import java.io.ByteArrayOutputStream;
import java.math.BigDecimal;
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
import java.util.HashMap;
import java.util.List;
import java.util.Map;
import java.util.Set;
import java.util.UUID;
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
 * Real opt-in MySQL/V65, founder's decisions of 10 December 2026: only approved drivers report and read road events;
 * two distinct drivers confirm a report, the same driver never counts twice; reports end by their lifetime or two
 * « Plus là »; at most 12 reports per driver and per hour; no account ever appears in what a driver reads.
 */
@EnabledIfEnvironmentVariable(named = "WAKA_VERIFY_MYSQL", matches = "true")
class RoadReportMySqlVerificationTest {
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
    private PersistentRoadReportService roads;
    /** Each driver's own position, as his app sends it (none: offline). */
    private final Map<UUID, GeoPoint> at = new HashMap<>();
    private String gate, otpGate;
    private final String client = UUID.randomUUID().toString();
    private byte[] jpeg;
    private LocalDate nextYear;
    private Login first, second, third, stranger;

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
        keys = new byte[9][32];
        for (byte[] key : keys) random.nextBytes(key);
        OtpCrypto otpCrypto = new OtpCrypto(keys[0], keys[1], random);
        clock = new MutableClock(); gateway = new CapturingGateway();
        otp = new PersistentOtpService(jdbc, manager, otpCrypto, new OtpPolicy(100), gateway, clock);
        // Long sessions: the lifetimes of the reports are hours of the test clock.
        sessions = new PersistentSessionService(jdbc, manager, new PersistedOtpProofVerifier(jdbc, otpCrypto, clock),
                new SessionCrypto(keys[2], random), new SessionPolicy(Duration.ofDays(2), Duration.ofDays(1)), clock);
        gate = sessions.identityGateHash();
        admin = new PersistentAdminService(sessions, jdbc, manager, new AdminCrypto(keys[3], keys[4], "test-key", random),
                new AdminPolicy(Duration.ofSeconds(900), Duration.ofSeconds(3600), 5, Duration.ofSeconds(120), Duration.ofSeconds(300)), clock);
        AdmissionCrypto admissionCrypto = new AdmissionCrypto(keys[5], keys[6], "test-key", random);
        PrivateFileStore store = new PrivateFileStore(storage, keys[7], keys[8], "test-key", random);
        photos = new VehiclePhotoService(sessions, jdbc, store, admin);
        applications = new PersistentDriverApplicationService(sessions, jdbc, manager, admissionCrypto, Duration.ofSeconds(600), clock,
                DocumentCatalog.CURRENT);
        documents = new DriverDocumentService(sessions, applications, jdbc, store, admin);
        reviews = new AdmissionReviewService(sessions, admin, applications, jdbc, admissionCrypto);
        roads = new PersistentRoadReportService(sessions, jdbc, applications, (driver, now, freshness) -> at.get(driver));
        BufferedImage image = new BufferedImage(640, 480, BufferedImage.TYPE_INT_RGB);
        var out = new ByteArrayOutputStream();
        ImageIO.write(image, "jpeg", out);
        jpeg = out.toByteArray();
        nextYear = LocalDate.ofInstant(clock.instant(), ZoneId.of("Africa/Douala")).plusYears(1);

        // Three approved taxi drivers, and an account without any driver file.
        first = login("+2376" + "0".repeat(8));
        second = login("+2376" + "0".repeat(7) + "1");
        third = login("+2376" + "0".repeat(7) + "2");
        stranger = login("+2376" + "0".repeat(7) + "3");
        Login agent = login("+2376" + "0".repeat(7) + "4");
        admin.bootstrapFounder(agent.account, Set.of(AdminFunction.ADMISSION));
        char[] adminToken = openSession(agent);
        approve(agent, adminToken, first, "RS 11-AB");
        approve(agent, adminToken, second, "RS 12-AB");
        approve(agent, adminToken, third, "RS 13-AB");
    }

    @AfterEach void cleanOnlyRandomNamespacesAndRespectForeignKeys() {
        try {
            if (jdbc != null && gate != null) {
                jdbc.update("DELETE FROM audit_event WHERE correlation_ref IN (SELECT id FROM admin_session WHERE gate_hash=?)", gate);
                // The road report tables first: their votes reference the reports and the accounts.
                for (String table : List.of("driver_piece_review", "road_report_vote", "road_report",
                        "voyage_request_match", "voyage_request", "ride_alert_round", "driver_alert_sent", "driver_alert_area", "driver_alert_setting",
                        "push_device", "notification_preference", "ledger_entry", "promotion_use", "promotion_claim", "promotion_code_failure",
                        "promotion", "withdrawal", "payment", "subscription_period", "driver_trial", "refund_request", "incident_message", "incident",
                        "ride_message", "ride_reservation", "ride_proposal", "ride_search", "quote", "driver_presence", "referral_attempt",
                        "referral_link", "referral_code", "voyage_reservation", "voyage_price", "voyage_stop", "voyage", "admission_declaration",
                        "admission_waiver", "admission_document_review", "admission_photo_review", "admission_decision", "driver_document",
                        "vehicle_photo", "driver_application_command", "driver_application", "admin_session", "admin_totp", "admin_grant",
                        "identity_session", "identity_video", "filing_city", "connection_city", "connection_city_day", "identity_account", "identity_session_gate")) {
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

    /** A road report is allowed on both sides even with sales of rides in mainland France switched off. */
    @Test void roadReportsInFranceAndCameroonShareTheSameSafeguards() {
        var points = List.of(point("50.6360", "3.0707"), point("48.8566", "2.3522"),
                point("48.3904", "-4.4861"), point("51.24", "2.3768"), point("3.848", "11.502"));
        for (GeoPoint here : points) {
            var created = report(first, "accident", here);
            assertTrue(created.created());
            assertFalse(created.report().confirmed());
            var confirmed = report(second, "accident", here);
            assertFalse(confirmed.created());
            assertTrue(confirmed.report().confirmed());
            assertEquals(created.report().reportId(), confirmed.report().reportId());
            assertEquals(List.of(created.report().reportId()), ids(around(third, here)));
        }
        // A point in Switzerland inside the SQL envelope is still outside the precise French border.
        for (GeoPoint outside : List.of(point("46.5197", "6.6323"), point("0", "0"))) {
            assertRoad(RoadReportException.Code.INVALID_REQUEST, () -> report(first, "traffic", outside), "outside the service area");
            assertRoad(RoadReportException.Code.INVALID_REQUEST, () -> around(first, outside), "outside the service area");
        }
        assertEquals(points.size(), count("SELECT COUNT(*) FROM road_report WHERE gate_hash=?"));
        assertEquals(2 * points.size(), count("SELECT COUNT(*) FROM road_report_vote WHERE gate_hash=?"));
    }

    @Test void onlyApprovedDriversReportReadAndSayGone() {
        GeoPoint here = point("3.848", "11.502");
        assertRoad(RoadReportException.Code.DRIVER_NOT_ALLOWED, () -> report(stranger, "accident", here), "no driver file");
        assertRoad(RoadReportException.Code.DRIVER_NOT_ALLOWED, () -> around(stranger, here), "no driver file");
        var made = report(first, "accident", here);
        assertRoad(RoadReportException.Code.DRIVER_NOT_ALLOWED, () -> roads.gone(stranger.token, client, made.report().reportId()), "no driver file");
        assertEquals(1, count("SELECT COUNT(*) FROM road_report_vote WHERE gate_hash=?"), "the refused calls left nothing");
        char[] wrong = "W".repeat(43).toCharArray();
        assertThrows(SessionException.class, () -> roads.report(wrong, client, "accident", here));
        assertThrows(SessionException.class, () -> roads.around(first.token, UUID.randomUUID().toString(), here), "another client context");
        assertRoad(RoadReportException.Code.INVALID_REQUEST, () -> report(first, "police", here), "unknown kind");
        assertRoad(RoadReportException.Code.INVALID_REQUEST, () -> report(first, "check' OR '1'='1", here), "never reaches SQL");
        // Since 20 December 2026 all of France is served for road reports; Madrid stands for abroad.
        assertRoad(RoadReportException.Code.INVALID_REQUEST, () -> report(first, "camera", point("40.4168", "-3.7038")), "Madrid");
        assertRoad(RoadReportException.Code.INVALID_REQUEST, () -> around(first, point("6.5244", "3.3792")), "Lagos");
        assertRoad(RoadReportException.Code.NOT_FOUND, () -> roads.gone(first.token, client, UUID.randomUUID()), "unknown report");
    }

    @Test void twoDistinctDriversConfirmAndTheSameDriverCountsOnce() {
        GeoPoint here = point("3.848123", "11.502167"), nearby = point("3.850823", "11.502167"), far = point("3.854", "11.502167");
        Instant start = clock.instant();
        var made = report(first, "check", here);
        assertTrue(made.created());
        ReportView view = made.report();
        assertEquals("check", view.kind());
        assertEquals(1, view.confirmations());
        assertFalse(view.confirmed());
        assertTrue(view.mine());
        assertEquals(start.plus(Duration.ofMinutes(60)), view.expiresAt());
        assertEquals(3.8481, view.latitude());
        assertEquals(11.5022, view.longitude());
        assertEquals("3.848123", jdbc.queryForObject("SELECT latitude FROM road_report WHERE gate_hash=?", BigDecimal.class, gate).toPlainString());

        // The same driver again, at the same place or 300 m away: the same report, still one confirmation.
        clock.advance(120);
        for (GeoPoint again : List.of(here, nearby)) {
            var repeated = report(first, "check", again);
            assertFalse(repeated.created());
            assertEquals(view.reportId(), repeated.report().reportId());
            assertEquals(1, repeated.report().confirmations(), "no self-confirmation");
            assertFalse(repeated.report().confirmed());
            assertEquals(view.expiresAt(), repeated.report().expiresAt(), "his own repetition does not keep it alive");
        }
        assertEquals(1, count("SELECT COUNT(*) FROM road_report WHERE gate_hash=?"));
        assertEquals(1, count("SELECT COUNT(*) FROM road_report_vote WHERE gate_hash=?"));

        // Another driver sees it, not as his; another kind at the same place is another report.
        ReportView seen = around(second, here).getFirst();
        assertEquals(view.reportId(), seen.reportId());
        assertFalse(seen.mine());
        assertFalse(seen.confirmed());
        var camera = report(second, "camera", here);
        assertTrue(camera.created());

        // He reports the same kind 300 m away: a confirmation, its lifetime starts again.
        var confirmed = report(second, "check", nearby);
        assertFalse(confirmed.created());
        assertEquals(view.reportId(), confirmed.report().reportId());
        assertEquals(2, confirmed.report().confirmations());
        assertTrue(confirmed.report().confirmed());
        assertTrue(confirmed.report().mine());
        assertEquals(clock.instant().plus(Duration.ofMinutes(60)), confirmed.report().expiresAt());
        // 650 m away it is another place.
        var elsewhere = report(third, "check", far);
        assertTrue(elsewhere.created());
        assertNotEquals(view.reportId(), elsewhere.report().reportId());

        // Each reader: nearest first, « mine » his own, and never an account.
        List<ReportView> forFirst = around(first, here);
        assertEquals(List.of(view.reportId(), camera.report().reportId(), elsewhere.report().reportId()), ids(forFirst));
        assertEquals("check", forFirst.getFirst().kind());
        assertTrue(forFirst.getFirst().mine());
        assertTrue(forFirst.getFirst().confirmed());
        assertFalse(forFirst.stream().filter(r -> r.reportId().equals(elsewhere.report().reportId())).findFirst().orElseThrow().mine());
        List<ReportView> forThird = around(third, here);
        assertFalse(forThird.getFirst().mine());
        assertTrue(forThird.stream().filter(r -> r.reportId().equals(elsewhere.report().reportId())).findFirst().orElseThrow().mine());
        Set<UUID> accounts = Set.of(first.account, second.account, third.account, stranger.account);
        for (ReportView r : forThird) assertFalse(accounts.contains(r.reportId()));
        // 15 km at most: from Douala, nothing of Yaounde.
        assertTrue(around(first, point("4.051", "9.768")).isEmpty());
    }

    @Test void reportsEndByTheirLifetimeOrTwoDistinctGone() {
        GeoPoint here = point("3.87", "11.52");
        var traffic = report(first, "traffic", here).report();
        clock.advance(29 * 60);
        var refreshed = report(second, "traffic", here).report();
        assertEquals(traffic.reportId(), refreshed.reportId());
        assertEquals(clock.instant().plus(Duration.ofMinutes(30)), refreshed.expiresAt(), "30 minutes from the latest confirmation");
        clock.advance(2 * 60);
        assertTrue(ids(around(third, here)).contains(traffic.reportId()), "alive past its first 30 minutes");
        clock.advance(28 * 60);
        assertFalse(ids(around(third, here)).contains(traffic.reportId()), "gone by itself");
        assertRoad(RoadReportException.Code.NOT_FOUND, () -> roads.gone(third.token, client, traffic.reportId()), "expired");
        // An expired report is a new one when reported again.
        var again = report(third, "traffic", here);
        assertTrue(again.created());
        assertNotEquals(traffic.reportId(), again.report().reportId());

        var camera = report(first, "camera", here).report();
        roads.gone(first.token, client, camera.reportId());
        roads.gone(first.token, client, camera.reportId());
        assertEquals(1, jdbc.queryForObject("SELECT gone_votes FROM road_report WHERE gate_hash=? AND id=?", Integer.class, gate,
                camera.reportId().toString()), "once per driver");
        assertTrue(ids(around(second, here)).contains(camera.reportId()), "one « Plus là » does not end it");
        roads.gone(second.token, client, camera.reportId());
        assertFalse(ids(around(second, here)).contains(camera.reportId()), "two distinct « Plus là » end it");
        assertEquals("ended", jdbc.queryForObject("SELECT state FROM road_report WHERE gate_hash=? AND id=?", String.class, gate, camera.reportId().toString()));
        assertRoad(RoadReportException.Code.NOT_FOUND, () -> roads.gone(third.token, client, camera.reportId()), "ended");
    }

    @Test void aDriverReportsAtMostTwelveTimesAnHour() {
        Instant start = clock.instant();
        List<UUID> made = new ArrayList<>();
        for (int i = 0; i < PersistentRoadReportService.REPORTS_PER_HOUR; i++) {
            // About 1.1 km apart: each one is a new report.
            made.add(report(first, "accident", point(new BigDecimal("3.80").add(new BigDecimal("0.01").multiply(BigDecimal.valueOf(i))),
                    new BigDecimal("11.50"))).report().reportId());
            clock.advance(60);
        }
        var refusal = assertThrows(RoadReportException.class, () -> report(first, "accident", point("4.5", "11.5")));
        assertEquals(RoadReportException.Code.TOO_MANY_REQUESTS, refusal.code());
        long expected = Duration.between(clock.instant(), start.plus(Duration.ofHours(1))).toSeconds();
        assertEquals(expected, refusal.retryAfterSeconds(), "until his oldest report leaves the hour");
        // His own report sent again is still answered (a lost answer), and changes nothing.
        var repeated = report(first, "accident", point("3.80", "11.50"));
        assertEquals(made.getFirst(), repeated.report().reportId());
        assertEquals(1, repeated.report().confirmations());
        // Confirming another driver's report counts too.
        var others = report(second, "camera", point("4.6", "11.5")).report();
        assertRoad(RoadReportException.Code.TOO_MANY_REQUESTS, () -> report(first, "camera", point("4.6", "11.5")), "limit");
        assertEquals(1, around(second, point("4.6", "11.5")).getFirst().confirmations());
        clock.advance(expected + 1);
        var later = report(first, "camera", point("4.6", "11.5"));
        assertEquals(others.reportId(), later.report().reportId());
        assertEquals(2, later.report().confirmations());
    }

    @Test void endedAndExpiredReportsAreErasedWithTheirVotesAnHourLater() {
        GeoPoint here = point("3.9", "11.5");
        var traffic = report(first, "traffic", here).report();
        var camera = report(second, "camera", here).report();
        roads.gone(first.token, client, camera.reportId());
        at.put(third.account, here);
        roads.gone(third.token, client, camera.reportId());
        assertEquals(0, roads.sweep(clock.instant(), 100), "nothing before an hour");
        clock.advance(61 * 60);
        assertEquals(1, roads.sweep(clock.instant(), 100), "the ended camera, not the traffic jam that expired 31 minutes ago");
        clock.advance(30 * 60);
        assertEquals(1, roads.sweep(clock.instant(), 100));
        assertEquals(0, count("SELECT COUNT(*) FROM road_report WHERE gate_hash=?"));
        assertEquals(0, count("SELECT COUNT(*) FROM road_report_vote WHERE gate_hash=?"));
        assertNotEquals(traffic.reportId(), camera.reportId());
    }

    // ---- Helpers ----

    private static List<UUID> ids(List<ReportView> views) { return views.stream().map(ReportView::reportId).toList(); }

    private int count(String sql) {
        Integer value = jdbc.queryForObject(sql, Integer.class, gate);
        return value == null ? 0 : value;
    }

    private static GeoPoint point(String lat, String lng) { return point(new BigDecimal(lat), new BigDecimal(lng)); }
    private static GeoPoint point(BigDecimal lat, BigDecimal lng) { return new GeoPoint(lat, lng); }

    private static void assertRoad(RoadReportException.Code code, Runnable operation, String reason) {
        assertEquals(code, assertThrows(RoadReportException.class, operation::run, reason).code(), reason);
    }

    private void approve(Login agent, char[] adminToken, Login driver, String plate) {
        UUID app = applications.create(driver.token, client, UUID.randomUUID(), "taxi").applicationId();
        applications.updateVehicle(driver.token, client, app, UUID.randomUUID(), 1, new VehicleFields("Marque", "Modele", 2020, "Bleu", plate, 5, 4, "holder"));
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

    /** The driver is where he reports (his app sends his position), then reports. */
    private PersistentRoadReportService.Reported report(Login who, String kind, GeoPoint where) {
        at.put(who.account, where);
        return roads.report(who.token, client, kind, where);
    }
    private List<ReportView> around(Login who, GeoPoint centre) {
        at.put(who.account, centre);
        return roads.around(who.token, client, centre);
    }

    /**
     * Security review of 10 December 2026: two accounts can no longer forge or erase an alert from afar. Offline, or more
     * than a kilometre from the place, a report, a confirmation or a « Plus là » is refused; the list only around oneself.
     */
    @Test void onlyADriverOnThePlaceReportsConfirmsOrEndsIt() {
        GeoPoint here = point("3.848", "11.502"), at900 = point("3.8561", "11.502"), at1500 = point("3.8615", "11.502");
        // Offline (no position): nothing at all.
        at.remove(first.account);
        assertRoad(RoadReportException.Code.TOO_FAR_FROM_REPORT, () -> roads.report(first.token, client, "check", here), "offline");
        assertRoad(RoadReportException.Code.TOO_FAR_FROM_REPORT, () -> roads.around(first.token, client, here), "offline");
        assertEquals(0, count("SELECT COUNT(*) FROM road_report WHERE gate_hash=?"), "nothing written");
        // 1.5 km away: refused; 900 m away: accepted.
        at.put(first.account, at1500);
        assertRoad(RoadReportException.Code.TOO_FAR_FROM_REPORT, () -> roads.report(first.token, client, "check", here), "1.5 km away");
        at.put(first.account, at900);
        var made = roads.report(first.token, client, "check", here);
        assertTrue(made.created());
        // A second account far away cannot confirm it, nor end it.
        at.put(second.account, point("3.90", "11.502"));
        assertRoad(RoadReportException.Code.TOO_FAR_FROM_REPORT, () -> roads.report(second.token, client, "check", here), "confirm from afar");
        assertRoad(RoadReportException.Code.TOO_FAR_FROM_REPORT, () -> roads.gone(second.token, client, made.report().reportId()), "end from afar");
        assertEquals(1, count("SELECT COUNT(*) FROM road_report_vote WHERE gate_hash=?"), "the refused calls left nothing");
        // Nor read the reports of a place where he is not (no national map of road checks).
        assertRoad(RoadReportException.Code.TOO_FAR_FROM_REPORT, () -> roads.around(second.token, client, here), "list from afar");
        at.put(second.account, here);
        assertEquals(made.report().reportId(), roads.around(second.token, client, here).getFirst().reportId());
        assertEquals(2, roads.report(second.token, client, "check", here).report().confirmations(), "on the place: confirmed");
        roads.gone(second.token, client, made.report().reportId());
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
        private final AtomicReference<Instant> time = new AtomicReference<>(Instant.parse("2026-12-10T08:00:00Z"));
        @Override public ZoneId getZone() { return ZoneOffset.UTC; }
        @Override public Clock withZone(ZoneId zone) {
            if (!ZoneOffset.UTC.equals(zone)) throw new IllegalArgumentException(); return this;
        }
        @Override public Instant instant() { return time.get(); }
        void advance(long seconds) { time.updateAndGet(value -> value.plusSeconds(seconds)); }
    }
}
