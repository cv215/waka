package com.waka.identity.admin;

import com.waka.drivers.DriverAccessService;
import com.waka.identity.admission.FileAnswers;
import com.waka.identity.admission.AdmissionCrypto;
import com.waka.identity.admission.AdmissionException;
import com.waka.identity.admission.AdmissionReviewService;
import com.waka.identity.admission.CarPapers;
import com.waka.identity.admission.DocumentCatalog;
import com.waka.identity.admission.DriverPieces;
import com.waka.identity.admission.EndDate;
import com.waka.identity.admission.EndDates;
import com.waka.identity.admission.PersistentDriverApplicationService;
import com.waka.identity.admission.VehicleFields;
import com.waka.identity.files.DriverDocumentService;
import com.waka.identity.files.FileException;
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
import java.nio.charset.StandardCharsets;
import java.nio.file.Files;
import java.nio.file.Path;
import java.security.SecureRandom;
import java.time.Clock;
import java.time.Duration;
import java.time.Instant;
import java.time.LocalDate;
import java.time.LocalDateTime;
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
import java.util.stream.Stream;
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
 * Real opt-in MySQL/V85, founder's decision of 16 December 2026 (K58): an approved driver sends the pieces missing, to
 * correct or expired; an examiner accepts or asks for a correction, one piece at a time; he keeps driving meanwhile.
 * Whose file it is comes from the session alone; nobody but the founder decides his own pieces; each act is journaled.
 */
@EnabledIfEnvironmentVariable(named = "WAKA_VERIFY_MYSQL", matches = "true")
class DriverPiecesMySqlVerificationTest {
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
    private DriverPieces pieces;
    private CarPapers papers;
    private DriverAccessService access;
    private String gate, otpGate;
    private final String client = UUID.randomUUID().toString();
    private byte[] jpeg;
    private LocalDate nextYear;
    private Login founder, examiner, paul, amina;
    private char[] founderToken, examinerToken;
    private byte[] examinerSecret;
    private UUID paulsFile;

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
        PrivateFileStore store = new PrivateFileStore(storage, keys[7], keys[8], "test-key", random);
        photos = new VehiclePhotoService(sessions, jdbc, store, admin);
        applications = new PersistentDriverApplicationService(sessions, jdbc, manager, admissionCrypto, Duration.ofSeconds(600), clock,
                DocumentCatalog.CURRENT);
        documents = new DriverDocumentService(sessions, applications, jdbc, store, admin);
        reviews = new AdmissionReviewService(sessions, admin, applications, jdbc, admissionCrypto);
        profiles = new PersistentProfileService(sessions, jdbc, manager, new ProfileCrypto(keys[9], keys[10], "test-key", random),
                Duration.ofSeconds(600), clock);
        pieces = new DriverPieces(sessions, admin, applications, jdbc, profiles);
        papers = new CarPapers(sessions, admin, applications, jdbc, manager, profiles);
        access = new DriverAccessService(sessions, applications);
        BufferedImage image = new BufferedImage(640, 480, BufferedImage.TYPE_INT_RGB);
        var out = new ByteArrayOutputStream();
        ImageIO.write(image, "jpeg", out);
        jpeg = out.toByteArray();
        nextYear = LocalDate.ofInstant(clock.instant(), ZoneId.of("Africa/Douala")).plusYears(1);

        // The founder, an ordinary examiner, and two drivers. Paul was approved by the founder without any piece.
        founder = login("+2376" + "0".repeat(7) + "8");
        admin.bootstrapFounder(founder.account, Set.of(AdminFunction.ADMISSION, AdminFunction.HABILITATIONS));
        founderToken = openSession(founder);
        paul = login("+2376" + "0".repeat(7) + "5");
        amina = login("+2376" + "0".repeat(7) + "6");
        examiner = login("+2376" + "0".repeat(7) + "7");
        admin.grant(founder.token, client, founderToken, examiner.account, AdminFunction.ADMISSION, "STAFFING");
        examinerToken = openSession(examiner);
        paulsFile = draft(paul, "CE 3187 TX");
        approveAsFounder(paul, paulsFile);
        profiles.patch(paul.token, client, UUID.randomUUID(), 1, "Paul Etoa");
    }

    @AfterEach void cleanOnlyRandomNamespacesAndRespectForeignKeys() {
        try {
            if (jdbc != null && gate != null) {
                jdbc.update("DELETE FROM audit_event WHERE correlation_ref IN (SELECT id FROM admin_session WHERE gate_hash=?)", gate);
                jdbc.update("DELETE FROM audit_event WHERE object_type='admin_grant' AND object_ref IN (SELECT id FROM admin_grant WHERE gate_hash=?)", gate);
                // The pieces first: they reference the accounts, the files and the documents.
                for (String table : List.of("driver_piece_review", "identity_profile_command", "identity_profile",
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

    @Test void anApprovedDriverSendsWhatIsMissingAndKeepsDriving() {
        var before = pieces.pieces(paul.token, client, paulsFile);
        assertEquals(paulsFile, before.applicationId());
        assertEquals(7 + 6, before.pieces().size(), "the seven documents of a taxi and the six views");
        assertTrue(before.pieces().stream().allMatch(p -> p.state().equals("missing") && p.sendable() && !p.waiting() && !p.blocking()
                && !p.needsRegistration() && p.sentAt() == null && p.reasonCode() == null), before.toString());
        assertEquals("active", driving(paul));

        for (var p : before.pieces()) send(paul, paulsFile, p.kind(), p.code());
        assertEquals(13, count("SELECT COUNT(*) FROM driver_piece_review WHERE gate_hash=? AND state='waiting'"));
        assertEquals("active", driving(paul), "he keeps driving while the pieces are examined");
        assertEquals("approved", jdbc.queryForObject("SELECT state FROM driver_application WHERE gate_hash=? AND id=?", String.class, gate,
                paulsFile.toString()));
        for (var p : pieces.pieces(paul.token, client, paulsFile).pieces()) {
            assertEquals("received", p.state(), p.code());
            assertTrue(p.waiting() && !p.sendable() && !p.blocking(), p.code());
            assertEquals(clock.instant(), p.sentAt());
        }

        // Accepted one by one: he still drives, and nothing waits any more.
        for (var item : queue(examiner, examinerToken)) assertEquals("accepted", accept(item.pieceId()).state());
        assertTrue(pieces.pieces(paul.token, client, paulsFile).pieces().stream().allMatch(p -> p.state().equals("accepted") && !p.sendable()));
        assertEquals("active", driving(paul));
        assertTrue(queue(examiner, examinerToken).isEmpty());
        assertEquals(7, count("SELECT COUNT(*) FROM driver_document WHERE gate_hash=? AND review_state='accepted'"));
        assertEquals(13, jdbc.queryForObject("SELECT COUNT(*) FROM audit_event WHERE event_type='DRIVER_PIECE_DECIDED' AND actor_ref=? "
                + "AND reason_code='ACCEPTED' AND outcome='APPLIED'", Integer.class, examiner.account.toString()));
    }

    @Test void anotherDriversFileAndAFileNotApprovedAreRefused() {
        UUID aminasFile = draft(amina, "LT 2045 KA");
        assertPieces(AdmissionException.Code.NOT_FOUND, () -> pieces.pieces(amina.token, client, paulsFile));
        assertPieces(AdmissionException.Code.NOT_FOUND, () -> pieces.pieces(amina.token, client, UUID.randomUUID()));
        assertPieces(AdmissionException.Code.NOT_FOUND, () -> pieces.pieces(founder.token, client, paulsFile));
        assertFile(FileException.Code.NOT_FOUND, () -> send(amina, paulsFile, "document", "IDENTITY"));
        assertFile(FileException.Code.NOT_FOUND, () -> send(amina, paulsFile, "photo", "PH01"));
        assertEquals(0, count("SELECT COUNT(*) FROM driver_document WHERE gate_hash=?") + count("SELECT COUNT(*) FROM vehicle_photo WHERE gate_hash=?"));
        assertEquals(0, stored(), "no file was written");
        assertThrows(SessionException.class, () -> pieces.pieces("W".repeat(43).toCharArray(), client, paulsFile));

        // A draft sends as before and never enters the queue; once sent, what is absent is still added (K94), nothing is replaced.
        assertPieces(AdmissionException.Code.NOT_APPROVED, () -> pieces.pieces(amina.token, client, aminasFile));
        send(amina, aminasFile, "document", "IDENTITY");
        send(amina, aminasFile, "document", "IDENTITY");
        send(amina, aminasFile, "photo", "PH01");
        assertEquals(0, count("SELECT COUNT(*) FROM driver_piece_review WHERE gate_hash=?"));
        applications.submit(amina.token, client, aminasFile, UUID.randomUUID(), 2, FileAnswers.NOT_NOW);
        send(amina, aminasFile, "document", "DRIVING_LICENCE");
        send(amina, aminasFile, "photo", "PH02");
        assertFile(FileException.Code.PIECE_UNDER_REVIEW, () -> send(amina, aminasFile, "document", "IDENTITY"));
        assertFile(FileException.Code.PIECE_UNDER_REVIEW, () -> send(amina, aminasFile, "photo", "PH01"));
        assertEquals(0, count("SELECT COUNT(*) FROM driver_piece_review WHERE gate_hash=?"), "examined with the whole file");

        // Withdrawn afterwards: nothing is sent, listed nor decided any more.
        send(paul, paulsFile, "document", "IDENTITY");
        UUID waiting = waiting("IDENTITY").pieceId();
        jdbc.update("UPDATE driver_application SET state='withdrawn',open_marker=NULL,serving_marker=NULL WHERE gate_hash=? AND id=?", gate,
                paulsFile.toString());
        assertFile(FileException.Code.NOT_EDITABLE, () -> send(paul, paulsFile, "document", "DRIVING_LICENCE"));
        assertFile(FileException.Code.NOT_EDITABLE, () -> send(paul, paulsFile, "photo", "PH02"));
        assertPieces(AdmissionException.Code.NOT_APPROVED, () -> pieces.pieces(paul.token, client, paulsFile));
        assertTrue(queue(examiner, examinerToken).isEmpty());
        assertPieces(AdmissionException.Code.NOT_APPROVED, () -> accept(waiting));
    }

    @Test void aPieceStillValidOrAlreadyUnderReviewIsNeverReplaced() {
        for (String[] piece : new String[][] { { "document", "IDENTITY" }, { "document", "INSURANCE" }, { "photo", "PH03" } }) {
            UUID key = UUID.randomUUID();
            UUID first = send(paul, paulsFile, piece[0], piece[1], key, nextYear);
            assertFile(FileException.Code.PIECE_UNDER_REVIEW, () -> send(paul, paulsFile, piece[0], piece[1]));
            assertEquals(first, send(paul, paulsFile, piece[0], piece[1], key, nextYear), "the same request sent again: the first answer");
            int files = stored();
            accept(waiting(piece[1]).pieceId());
            assertFile(FileException.Code.PIECE_STILL_VALID, () -> send(paul, paulsFile, piece[0], piece[1]));
            assertEquals(files, stored(), "a refused sending writes no file");
            assertEquals(first, send(paul, paulsFile, piece[0], piece[1], key, nextYear), "even once accepted");
            assertFalse(piece(piece[1]).sendable());
        }
        assertEquals("active", driving(paul));
        assertTrue(queue(examiner, examinerToken).isEmpty());
        assertEquals(3, count("SELECT COUNT(*) FROM driver_piece_review WHERE gate_hash=?"), "one examination each");
    }

    @Test void twoSendingsAtTheSameTimeLeaveOnePieceWaiting() throws Exception {
        for (String[] piece : new String[][] { { "document", "IDENTITY" }, { "photo", "PH04" } }) {
            var start = new CountDownLatch(1);
            var pool = Executors.newFixedThreadPool(2);
            try {
                Callable<String> sending = () -> {
                    start.await();
                    try { send(paul, paulsFile, piece[0], piece[1]); return "sent"; }
                    catch (FileException refused) { return refused.code().name(); }
                };
                var a = pool.submit(sending);
                var b = pool.submit(sending);
                start.countDown();
                assertEquals(List.of("PIECE_UNDER_REVIEW", "sent"),
                        Stream.of(a.get(20, TimeUnit.SECONDS), b.get(20, TimeUnit.SECONDS)).sorted().toList());
            } finally { pool.shutdownNow(); }
        }
        assertEquals(2, count("SELECT COUNT(*) FROM driver_piece_review WHERE gate_hash=? AND waiting_marker=1"));
        assertEquals(1, count("SELECT COUNT(*) FROM driver_document WHERE gate_hash=? AND current_marker=1"));
        assertEquals(1, count("SELECT COUNT(*) FROM vehicle_photo WHERE gate_hash=? AND current_marker=1"));
    }

    @Test void anInvalidFileOrDateNeverEntersTheQueue() {
        byte[] script = "<script>alert(1)</script>".getBytes(StandardCharsets.UTF_8);
        assertThrows(FileException.class, () -> documents.upload(paul.token, client, paulsFile, "IDENTITY", UUID.randomUUID(), "image/jpeg", script, nextYear));
        assertThrows(FileException.class, () -> photos.upload(paul.token, client, paulsFile, "PH01", UUID.randomUUID(), "image/jpeg", script));
        assertFile(FileException.Code.EXPIRED, () -> send(paul, paulsFile, "document", "IDENTITY", UUID.randomUUID(), today().minusDays(1)));
        assertFile(FileException.Code.NOT_APPLICABLE, () -> send(paul, paulsFile, "document", "USE_AUTHORIZATION"));
        assertFile(FileException.Code.INVALID_REQUEST, () -> send(paul, paulsFile, "document", "ANYTHING"));
        assertFile(FileException.Code.INVALID_REQUEST, () -> send(paul, paulsFile, "photo", "PH07"));
        assertEquals(0, count("SELECT COUNT(*) FROM driver_piece_review WHERE gate_hash=?"));
        assertEquals(0, count("SELECT COUNT(*) FROM driver_document WHERE gate_hash=?") + count("SELECT COUNT(*) FROM vehicle_photo WHERE gate_hash=?"));
    }

    @Test void aRefusedPieceNeverCutsADriverApprovedWithoutItAndIsSentAgain() {
        send(paul, paulsFile, "document", "DRIVING_LICENCE");
        send(paul, paulsFile, "document", "INSURANCE");
        send(paul, paulsFile, "photo", "PH01");
        List<UUID> told = new java.util.ArrayList<>();
        pieces.useCorrectionAlerts(who -> { told.add(who); throw new IllegalStateException("PHONE_SERVICE_DOWN"); });
        correct(waiting("DRIVING_LICENCE").pieceId(), "LICENCE_CATEGORY_WRONG");
        correct(waiting("INSURANCE").pieceId(), "INSURANCE_NOT_COVERING");
        correct(waiting("PH01").pieceId(), "PLATE_UNREADABLE");
        assertEquals("active", driving(paul), "refused afterwards: he was approved without them");
        for (String[] seen : new String[][] { { "DRIVING_LICENCE", "LICENCE_CATEGORY_WRONG" }, { "INSURANCE", "INSURANCE_NOT_COVERING" },
                { "PH01", "PLATE_UNREADABLE" } }) {
            var p = piece(seen[0]);
            assertEquals("to_correct", p.state());
            assertEquals(seen[1], p.reasonCode());
            assertTrue(p.sendable() && !p.waiting() && !p.blocking());
        }
        clock.advance(60);
        send(paul, paulsFile, "document", "DRIVING_LICENCE");
        send(paul, paulsFile, "photo", "PH01");
        assertEquals("received", piece("DRIVING_LICENCE").state());
        assertNull(piece("DRIVING_LICENCE").reasonCode());
        accept(waiting("DRIVING_LICENCE").pieceId());
        accept(waiting("PH01").pieceId());
        assertEquals("accepted", piece("PH01").state(), "the latest examination counts");
        assertEquals(List.of(paul.account, paul.account, paul.account), told, "K82: told for each piece to send again, never for one accepted");
        assertNull(piece("PH01").reasonCode());
        assertEquals("active", driving(paul));
    }

    @Test void anIdentityOrALicenceAcceptedThenExpiredStillBlocksUntilANewOneIsAccepted() {
        for (String code : List.of("IDENTITY", "DRIVING_LICENCE")) {
            send(paul, paulsFile, "document", code, UUID.randomUUID(), today().plusDays(1));
            assertEquals("active", driving(paul));
            accept(waiting(code).pieceId());
            assertEquals("active", driving(paul));
            clock.advance(2 * 24 * 3600);
            reconnect();
            var expired = access.access(paul.token, client);
            assertEquals("new_reservations_blocked", expired.access(), code + ": accepted, then expired");
            assertEquals(List.of(code), expired.documentsToRenew());
            var seen = piece(code);
            assertEquals("expired", seen.state());
            assertTrue(seen.blocking() && seen.sendable());
            send(paul, paulsFile, "document", code);
            assertEquals("new_reservations_blocked", driving(paul), "sending is not enough");
            assertTrue(piece(code).blocking());
            correct(waiting(code).pieceId(), "DOCUMENT_UNREADABLE");
            assertEquals("new_reservations_blocked", driving(paul), "nor is a refused one");
            clock.advance(60);
            send(paul, paulsFile, "document", code);
            accept(waiting(code).pieceId());
            assertEquals("active", driving(paul), "accepted: new rides again");
        }
    }

    @Test void aPieceAcceptedAtTheApprovalAndExpiredIsSentAgain() {
        // The ordinary way: Amina's whole file was examined, her licence expired later.
        UUID file = draft(amina, "LT 2045 KA");
        for (String view : AdmissionReviewService.VIEWS) send(amina, file, "photo", view);
        send(amina, file, "document", "IDENTITY");
        UUID licence = send(amina, file, "document", "DRIVING_LICENCE");
        IdentityVideoFixtures.accepted(jdbc, gate, amina.account, clock.instant());
        applications.submit(amina.token, client, file, UUID.randomUUID(), 2, FileAnswers.NOT_NOW);
        clock.advance(61);
        var detail = reviews.detail(examiner.token, client, examinerToken, file);
        reviews.decide(examiner.token, client, examinerToken, file, UUID.randomUUID(), detail.application().version(), "approve",
                "ALL_CONDITIONS_MET", null,
                detail.photos().stream().map(p -> new AdmissionReviewService.PhotoReview(p.view(), p.fileId(), "acceptable", null)).toList(),
                detail.requirements().stream().filter(r -> r.documentId() != null)
                        .map(r -> EndDates.accepted(r)).toList(),
                WAIVED.stream().map(code -> new AdmissionReviewService.Waiver(code, "TO_PROVIDE_AFTER_START")).toList());
        assertEquals(0, count("SELECT COUNT(*) FROM driver_piece_review WHERE gate_hash=?"), "everything was judged: nothing waits");
        for (String code : List.of("IDENTITY", "DRIVING_LICENCE")) {
            assertFile(FileException.Code.PIECE_STILL_VALID, () -> send(amina, file, "document", code));
        }
        assertFile(FileException.Code.PIECE_STILL_VALID, () -> send(amina, file, "photo", "PH01"));
        jdbc.update("UPDATE driver_document SET valid_until=? WHERE gate_hash=? AND id=?", today().minusDays(1), gate, licence.toString());
        assertEquals("new_reservations_blocked", driving(amina));
        send(amina, file, "document", "DRIVING_LICENCE");
        assertEquals("new_reservations_blocked", driving(amina), "not before an examiner accepted it");
        accept(waiting("DRIVING_LICENCE").pieceId());
        assertEquals("active", driving(amina));
    }

    /** K99 (founder, 26 December 2026: « Prévenir sans bloquer »): from the expiry to the new paper, he drives all along. */
    @Test void aPaperOfTheCarAcceptedAtTheApprovalThenExpiredNeverStopsHimAndTheTeamSeesIt() {
        UUID file = draft(amina, "LT 2045 KA");
        for (String view : AdmissionReviewService.VIEWS) send(amina, file, "photo", view);
        send(amina, file, "document", "IDENTITY");
        send(amina, file, "document", "DRIVING_LICENCE");
        UUID insurance = send(amina, file, "document", "INSURANCE", UUID.randomUUID(), today().plusDays(20));
        IdentityVideoFixtures.accepted(jdbc, gate, amina.account, clock.instant());
        applications.submit(amina.token, client, file, UUID.randomUUID(), 2, FileAnswers.NOT_NOW);
        clock.advance(61);
        var detail = reviews.detail(examiner.token, client, examinerToken, file);
        reviews.decide(examiner.token, client, examinerToken, file, UUID.randomUUID(), detail.application().version(), "approve", "ALL_CONDITIONS_MET", null,
                detail.photos().stream().map(p -> new AdmissionReviewService.PhotoReview(p.view(), p.fileId(), "acceptable", null)).toList(),
                detail.requirements().stream().filter(r -> r.documentId() != null).map(r -> EndDates.accepted(r)).toList(),
                WAIVED.stream().filter(code -> !code.equals("INSURANCE")).map(code -> new AdmissionReviewService.Waiver(code, "TO_PROVIDE_AFTER_START")).toList());
        profiles.patch(amina.token, client, UUID.randomUUID(), 1, "Amina Nkoulou");
        assertEquals(List.of(new CarPapers.Paper(insurance, "INSURANCE", today().plusDays(20))), papers.of(amina.account, clock.instant()),
                "the identity document and the licence are not papers of the car");
        assertEquals(List.of(), papers.expired(examiner.token, client, examinerToken));
        assertEquals("active", driving(amina));

        LocalDate last = today().minusDays(3);
        jdbc.update("UPDATE driver_document SET valid_until=? WHERE gate_hash=? AND id=?", last, gate, insurance.toString());
        assertEquals("active", driving(amina), "expired: reminded, never blocked");
        var seen = pieceOf(amina, file, "INSURANCE");
        assertEquals("expired", seen.state());
        assertTrue(seen.sendable() && !seen.blocking());
        assertEquals(List.of(new CarPapers.Expired(insurance, file, "taxi", "Amina", "Marque", "Modele", "Bleu", 2020, "INSURANCE",
                applications.requirement("INSURANCE").documentFor("taxi"), last, false)), papers.expired(examiner.token, client, examinerToken));
        assertFalse(papers.expired(examiner.token, client, examinerToken).toString().contains("Amina"));

        // The day itself still counts; the day after does not.
        jdbc.update("UPDATE driver_document SET valid_until=? WHERE gate_hash=? AND id=?", today(), gate, insurance.toString());
        assertEquals(List.of(), papers.expired(examiner.token, client, examinerToken));
        jdbc.update("UPDATE driver_document SET valid_until=? WHERE gate_hash=? AND id=?", last, gate, insurance.toString());

        // He sends the new one: he drives while it is examined, even when it is sent back, and the team's line ends.
        send(amina, file, "document", "INSURANCE");
        assertEquals("active", driving(amina), "the one who renews is never worse off than the one who does not");
        assertFalse(pieceOf(amina, file, "INSURANCE").blocking());
        assertEquals(List.of(), papers.expired(examiner.token, client, examinerToken));
        assertEquals(List.of(), papers.of(amina.account, clock.instant()), "received is not accepted: nothing to remind");
        correct(waiting("INSURANCE").pieceId(), "INSURANCE_NOT_COVERING");
        assertEquals("active", driving(amina));
        // Refused, it renewed nothing: any picture sent must not end the reminders nor the team's line.
        assertEquals(List.of(new CarPapers.Paper(insurance, "INSURANCE", last)), papers.of(amina.account, clock.instant()));
        assertEquals(List.of(insurance), papers.expired(examiner.token, client, examinerToken).stream().map(CarPapers.Expired::documentId).toList());
        clock.advance(60);
        send(amina, file, "document", "INSURANCE");
        assertEquals(List.of(), papers.expired(examiner.token, client, examinerToken), "being examined");
        accept(waiting("INSURANCE").pieceId());
        assertEquals("active", driving(amina));
        assertEquals(List.of(today().plusYears(1)), papers.of(amina.account, clock.instant()).stream().map(CarPapers.Paper::validUntil).toList(), "the new one alone");

        // The licence still blocks, whatever the papers of the car.
        jdbc.update("UPDATE driver_document SET valid_until=? WHERE gate_hash=? AND account_id=? AND document_type='DRIVING_LICENCE'", last, gate, amina.account.toString());
        assertEquals("new_reservations_blocked", driving(amina));
    }

    @Test void theExpiredPapersAreReadByTheExaminersAloneAndNeverOfAClosedAccountNorAnotherCar() {
        send(paul, paulsFile, "document", "INSURANCE");
        accept(waiting("INSURANCE").pieceId());
        jdbc.update("UPDATE driver_document SET valid_until=? WHERE gate_hash=? AND document_type='INSURANCE'", today().minusDays(1), gate);
        assertEquals(1, papers.expired(examiner.token, client, examinerToken).size());
        assertPieces(AdmissionException.Code.INVALID_ADMIN_SESSION, () -> papers.expired(paul.token, client, examinerToken));
        assertPieces(AdmissionException.Code.INVALID_ADMIN_SESSION, () -> papers.expired(examiner.token, client, "A".repeat(43).toCharArray()));
        admin.grant(founder.token, client, founderToken, amina.account, AdminFunction.FINANCE, "STAFFING");
        char[] finances = openSession(amina);
        assertPieces(AdmissionException.Code.NOT_AUTHORIZED, () -> papers.expired(amina.token, client, finances));

        String key = jdbc.queryForObject("SELECT vehicle_key FROM driver_document WHERE gate_hash=? AND document_type='INSURANCE'", String.class, gate);
        jdbc.update("UPDATE driver_document SET vehicle_key=? WHERE gate_hash=? AND document_type='INSURANCE'", "f".repeat(64), gate);
        assertEquals(List.of(), papers.expired(examiner.token, client, examinerToken), "the paper of a car he no longer works with");
        assertEquals(List.of(), papers.of(paul.account, clock.instant()));
        jdbc.update("UPDATE driver_document SET vehicle_key=? WHERE gate_hash=? AND document_type='INSURANCE'", key, gate);
        assertEquals(1, papers.of(paul.account, clock.instant()).size());
        jdbc.update("UPDATE identity_account SET status='DISABLED' WHERE gate_hash=? AND id=?", gate, paul.account.toString());
        assertEquals(List.of(), papers.expired(examiner.token, client, examinerToken));
    }

    @Test void whatNobodyJudgedAtTheApprovalWaitsForAnExaminerToo() {
        UUID file = draft(amina, "LT 2045 KA");
        send(amina, file, "document", "IDENTITY");
        send(amina, file, "document", "INSURANCE");
        send(amina, file, "photo", "PH01");
        send(amina, file, "photo", "PH02");
        applications.submit(amina.token, client, file, UUID.randomUUID(), 2, FileAnswers.NOT_NOW);
        clock.advance(61);
        var detail = reviews.detail(founder.token, client, founderToken, file);
        var second = detail.photos().stream().filter(p -> p.view().equals("PH02")).findFirst().orElseThrow();
        var insurance = detail.requirements().stream().filter(r -> r.code().equals("INSURANCE")).findFirst().orElseThrow();
        reviews.decide(founder.token, client, founderToken, file, UUID.randomUUID(), detail.application().version(), "approve",
                "APPROVED_WITH_WAIVER", null,
                List.of(new AdmissionReviewService.PhotoReview("PH02", second.fileId(), "to_correct", "PHOTO_FRAMING")),
                List.of(new AdmissionReviewService.DocumentReview(insurance.documentId(), null, "to_correct", "DOCUMENT_INCOMPLETE")));
        assertEquals(List.of("IDENTITY", "PH01"), queue(examiner, examinerToken).stream().map(DriverPieces.QueueItem::code).sorted().toList());
        var mine = pieces.pieces(amina.token, client, file).pieces();
        assertEquals("DOCUMENT_INCOMPLETE", mine.stream().filter(p -> p.code().equals("INSURANCE")).findFirst().orElseThrow().reasonCode());
        assertEquals("PHOTO_FRAMING", mine.stream().filter(p -> p.code().equals("PH02")).findFirst().orElseThrow().reasonCode());
        assertFile(FileException.Code.PIECE_UNDER_REVIEW, () -> send(amina, file, "document", "IDENTITY"));
        assertFile(FileException.Code.PIECE_UNDER_REVIEW, () -> send(amina, file, "photo", "PH01"));
        // Approved before this version: received, but waiting for nobody. He may send again, and it is then examined.
        jdbc.update("DELETE FROM driver_piece_review WHERE gate_hash=?", gate);
        assertTrue(pieces.pieces(amina.token, client, file).pieces().stream().filter(p -> p.state().equals("received"))
                .allMatch(p -> p.sendable() && !p.waiting()));
        send(amina, file, "document", "IDENTITY");
        send(amina, file, "photo", "PH01");
        assertEquals(2, queue(examiner, examinerToken).size());
        assertEquals("active", driving(amina));
    }

    @Test void theQueueShowsWhatIsNeededAndNothingMoreOldestFirst() {
        send(paul, paulsFile, "document", "IDENTITY", UUID.randomUUID(), today().plusDays(1));
        clock.advance(10);
        UUID photo = send(paul, paulsFile, "photo", "PH01");
        var items = queue(examiner, examinerToken);
        assertEquals(List.of("IDENTITY", "PH01"), items.stream().map(DriverPieces.QueueItem::code).toList(), "the oldest first");
        var item = items.getLast();
        assertEquals("photo", item.kind());
        assertEquals(photo, item.fileId());
        assertEquals("Paul", item.firstName());
        assertEquals("Marque", item.brand());
        assertEquals("taxi", item.category());
        assertEquals(paulsFile, item.applicationId());
        assertFalse(item.own());
        assertFalse(items.toString().contains("Paul"), "nothing personal in a log");
        // Expired while waiting: shown as such, never accepted, and he may send another one at once.
        clock.advance(2 * 24 * 3600);
        reconnect();
        var late = waiting("IDENTITY");
        assertTrue(late.expired());
        assertPieces(AdmissionException.Code.PIECE_EXPIRED, () -> accept(late.pieceId()));
        send(paul, paulsFile, "document", "IDENTITY");
        assertPieces(AdmissionException.Code.ALREADY_DECIDED, () -> accept(late.pieceId()));
        assertEquals(1, queue(examiner, examinerToken).stream().filter(i -> i.code().equals("IDENTITY")).count());
        // An account no longer active is neither listed nor decided.
        UUID row = waiting("PH01").pieceId();
        jdbc.update("UPDATE identity_account SET status='DISABLED' WHERE gate_hash=? AND id=?", gate, paul.account.toString());
        assertTrue(queue(examiner, examinerToken).isEmpty());
        assertPieces(AdmissionException.Code.NOT_FOUND, () -> accept(row));
    }

    @Test void fiftyPiecesAPageThenTheRestAndNoneTwice() {
        UUID insurance = send(paul, paulsFile, "document", "INSURANCE");
        // Fifty-one more waiting pieces: the same paper of other vehicles.
        var at = LocalDateTime.ofInstant(clock.instant(), ZoneOffset.UTC);
        for (int i = 0; i < 51; i++) {
            String id = UUID.randomUUID().toString(), vehicle = mac(), request = mac();
            jdbc.update("INSERT INTO driver_document (gate_hash,id,account_id,document_type,vehicle_key,current_marker,review_state,valid_until,byte_size,key_id,"
                    + "request_mac,payload_mac,created_at) SELECT gate_hash,?,account_id,document_type,?,1,'received',valid_until,byte_size,key_id,?,payload_mac,created_at "
                    + "FROM driver_document WHERE gate_hash=? AND id=?", id, vehicle, request, gate, insurance.toString());
            jdbc.update("INSERT INTO driver_piece_review (gate_hash,id,account_id,application_id,piece_code,document_id,state,waiting_marker,sent_at) "
                    + "VALUES (?,?,?,?,'INSURANCE',?,'waiting',1,?)", gate, UUID.randomUUID().toString(), paul.account.toString(), paulsFile.toString(), id, at);
        }
        var page = pieces.queue(examiner.token, client, examinerToken, null);
        assertEquals(50, page.items().size());
        var rest = pieces.queue(examiner.token, client, examinerToken, page.next());
        assertEquals(2, rest.items().size());
        assertNull(rest.next());
        assertEquals(52, Stream.concat(page.items().stream(), rest.items().stream()).map(DriverPieces.QueueItem::pieceId).distinct().count());
        // A piece replaced meanwhile by a server that does not know this queue is never judged.
        var old = page.items().getFirst();
        jdbc.update("UPDATE driver_document SET current_marker=NULL,superseded_at=created_at WHERE gate_hash=? AND id=?", gate, old.fileId().toString());
        assertPieces(AdmissionException.Code.VERSION_CONFLICT, () -> accept(old.pieceId()));
        assertEquals("waiting", state(old.pieceId()));
    }

    @Test void nobodyDecidesHisOwnPiecesExceptTheFounder() {
        UUID examinersFile = draft(examiner, "LT 2045 KA"), foundersFile = draft(founder, "LT 7781 AB");
        approveAsFounder(examiner, examinersFile);
        approveAsFounder(founder, foundersFile);
        UUID examinersDocument = send(examiner, examinersFile, "document", "IDENTITY");
        UUID foundersDocument = send(founder, foundersFile, "document", "IDENTITY");
        UUID examiners = rowOf(examiner), founders = rowOf(founder);
        // The examiner never sees, reads nor decides his own; the founder has both, his own marked as such.
        // « Il peut pas me toucher » (30 December 2026): nor the founder's, which he alone sees and decides.
        assertEquals(List.of(), queue(examiner, examinerToken).stream().map(DriverPieces.QueueItem::pieceId).toList());
        assertPieces(AdmissionException.Code.NOT_FOUND, () -> correct(founders, "DOCUMENT_UNREADABLE"));
        assertPieces(AdmissionException.Code.NOT_FOUND, () -> accept(founders));
        assertThrows(FileException.class, () -> documents.examinationContent(examiner.token, client, examinerToken, foundersDocument));
        assertEquals("waiting", state(founders));
        assertPieces(AdmissionException.Code.CONFLICT_OF_INTEREST, () -> accept(examiners));
        assertPieces(AdmissionException.Code.CONFLICT_OF_INTEREST, () -> correct(examiners, "DOCUMENT_UNREADABLE"));
        assertThrows(FileException.class, () -> documents.examinationContent(examiner.token, client, examinerToken, examinersDocument));
        assertEquals("waiting", state(examiners));
        assertEquals(List.of("DRIVER_PIECE_DECISION_DENIED:CONFLICT_OF_INTEREST"), audited(examiners), "written down, once a minute at most");
        var all = queue(founder, founderToken);
        assertEquals(2, all.size());
        assertEquals(List.of(founders), all.stream().filter(DriverPieces.QueueItem::own).map(DriverPieces.QueueItem::pieceId).toList());
        assertEquals("accepted", pieces.decide(founder.token, client, founderToken, founders, UUID.randomUUID(), "accept", null, read(founders)).state());
        assertEquals("accepted", pieces.decide(founder.token, client, founderToken, examiners, UUID.randomUUID(), "accept", null, read(examiners)).state());
        assertEquals(List.of("DRIVER_OWN_PIECE_DECIDED:ACCEPTED"), audited(founders));
        assertTrue(audited(examiners).contains("DRIVER_PIECE_DECIDED:ACCEPTED"));
    }

    @Test void withoutTheFunctionOrTheAdministrativeSessionNothingIsSeenNorDecided() {
        UUID document = send(paul, paulsFile, "document", "IDENTITY");
        UUID waiting = waiting("IDENTITY").pieceId();
        char[] unknown = "X".repeat(43).toCharArray();
        assertPieces(AdmissionException.Code.INVALID_ADMIN_SESSION, () -> pieces.queue(amina.token, client, unknown, null));
        assertPieces(AdmissionException.Code.INVALID_ADMIN_SESSION, () -> pieces.decide(paul.token, client, unknown, waiting, UUID.randomUUID(), "accept", null, read(waiting)));
        // The administrative session of another person never serves.
        assertPieces(AdmissionException.Code.INVALID_ADMIN_SESSION, () -> pieces.decide(paul.token, client, examinerToken, waiting, UUID.randomUUID(), "accept", null, read(waiting)));
        admin.grant(founder.token, client, founderToken, amina.account, AdminFunction.AUDIT, "STAFFING");
        char[] auditToken = openSession(amina);
        assertPieces(AdmissionException.Code.NOT_AUTHORIZED, () -> pieces.queue(amina.token, client, auditToken, null));
        assertPieces(AdmissionException.Code.NOT_AUTHORIZED, () -> pieces.decide(amina.token, client, auditToken, waiting, UUID.randomUUID(), "accept", null, read(waiting)));
        assertFile(FileException.Code.NOT_AUTHORIZED, () -> documents.examinationContent(amina.token, client, auditToken, document));
        assertEquals("waiting", state(waiting));
        // The examiner reads the piece, and the reading is written in the journal.
        assertTrue(documents.examinationContent(examiner.token, client, examinerToken, document).jpeg().length > 0);
        assertEquals(1, jdbc.queryForObject("SELECT COUNT(*) FROM audit_event WHERE event_type='PRIVATE_FILE_READ' AND object_ref=? AND actor_ref=?",
                Integer.class, document.toString(), examiner.account.toString()));
    }

    @Test void aPieceIsDecidedOnceEvenByTwoExaminersAtTheSameTime() throws Exception {
        send(paul, paulsFile, "document", "IDENTITY");
        UUID id = waiting("IDENTITY").pieceId(), key = UUID.randomUUID();
        // A reason of another kind of piece, then the decision, the same request again, and the key used for something else.
        assertPieces(AdmissionException.Code.INVALID_REQUEST, () -> correct(id, "PLATE_UNREADABLE"));
        assertPieces(AdmissionException.Code.INVALID_REQUEST, () -> correct(id, "INSURANCE_NOT_COVERING"));
        assertPieces(AdmissionException.Code.INVALID_REQUEST, () -> examine(id, key, "refuse", "NAME_MISMATCH"));
        assertPieces(AdmissionException.Code.INVALID_REQUEST, () -> examine(id, key, "accept", "NAME_MISMATCH"));
        assertPieces(AdmissionException.Code.INVALID_REQUEST, () -> examine(id, key, "request_correction", null));
        assertEquals("waiting", state(id));
        var made = examine(id, key, "request_correction", "NAME_MISMATCH");
        assertFalse(made.idempotentReplay());
        var again = examine(id, key, "request_correction", "NAME_MISMATCH");
        assertTrue(again.idempotentReplay());
        assertEquals(made.decidedAt(), again.decidedAt());
        assertPieces(AdmissionException.Code.IDEMPOTENCY_KEY_REUSED, () -> examine(id, key, "accept", null));
        assertPieces(AdmissionException.Code.ALREADY_DECIDED, () -> accept(id));
        assertPieces(AdmissionException.Code.NOT_FOUND, () -> accept(UUID.randomUUID()));
        assertEquals(List.of("DRIVER_PIECE_DECIDED:NAME_MISMATCH"), audited(id));

        send(paul, paulsFile, "photo", "PH02");
        UUID raced = waiting("PH02").pieceId();
        var start = new CountDownLatch(1);
        var pool = Executors.newFixedThreadPool(2);
        try {
            Callable<String> one = () -> { start.await(); return attempt(examiner, examinerToken, raced, "accept", null); };
            Callable<String> two = () -> { start.await(); return attempt(founder, founderToken, raced, "request_correction", "PHOTO_FRAMING"); };
            var a = pool.submit(one);
            var b = pool.submit(two);
            start.countDown();
            List<String> results = List.of(a.get(20, TimeUnit.SECONDS), b.get(20, TimeUnit.SECONDS));
            assertEquals(1, results.stream().filter(r -> r.equals("accepted") || r.equals("to_correct")).count(), results.toString());
            assertTrue(results.contains("ALREADY_DECIDED"), results.toString());
        } finally { pool.shutdownNow(); }
        assertEquals(1, audited(raced).size());
    }

    @Test void aChangeOfSituationNeverReplacesAPieceHeDrivesWith() {
        send(paul, paulsFile, "document", "IDENTITY");
        accept(waiting("IDENTITY").pieceId());
        send(paul, paulsFile, "document", "DRIVING_LICENCE");
        clock.advance(61);
        UUID change = applications.create(paul.token, client, UUID.randomUUID(), "private").applicationId();
        assertEquals("active", driving(paul));
        assertFile(FileException.Code.PIECE_STILL_VALID, () -> send(paul, change, "document", "IDENTITY"));
        // What an examiner already has does not leave his queue through the new file either: both files share it.
        UUID waited = waiting("DRIVING_LICENCE").pieceId();
        assertFile(FileException.Code.PIECE_UNDER_REVIEW, () -> send(paul, change, "document", "DRIVING_LICENCE"));
        assertEquals("waiting", state(waited));
        accept(waited);
        assertTrue(queue(examiner, examinerToken).isEmpty());
        assertEquals("active", driving(paul));
        // The approved file still serves and still receives its own photos.
        send(paul, paulsFile, "photo", "PH01");
        assertEquals(1, queue(examiner, examinerToken).size());
    }

    @Test void anExpiredPieceJudgedAgainInAnotherFileNeverGivesTheAccessBack() {
        for (String code : List.of("DRIVING_LICENCE", "IDENTITY")) send(paul, paulsFile, "document", code, UUID.randomUUID(), today().plusDays(1));
        accept(waiting("DRIVING_LICENCE").pieceId());
        accept(waiting("IDENTITY").pieceId());
        clock.advance(61);
        UUID change = applications.create(paul.token, client, UUID.randomUUID(), "private").applicationId();
        applications.updateVehicle(paul.token, client, change, UUID.randomUUID(), 1, car("CE 4410 BC"));
        applications.submit(paul.token, client, change, UUID.randomUUID(), 2, FileAnswers.NOT_NOW);
        clock.advance(2 * 24 * 3600);
        reconnect();
        assertEquals("new_reservations_blocked", driving(paul));
        var detail = reviews.detail(examiner.token, client, examinerToken, change);
        var judged = detail.requirements().stream().filter(r -> r.documentId() != null).map(r ->
                new AdmissionReviewService.DocumentReview(r.documentId(), null, "to_correct", "DOCUMENT_EXPIRED")).toList();
        assertEquals(2, judged.size());
        reviews.decide(examiner.token, client, examinerToken, change, UUID.randomUUID(), detail.application().version(), "request_correction",
                "DOCUMENT_EXPIRED", null, List.of(), judged);
        assertEquals("new_reservations_blocked", driving(paul), "the founder's waiver ended with the first acceptance");
        for (String code : List.of("DRIVING_LICENCE", "IDENTITY")) send(paul, paulsFile, "document", code);
        accept(waiting("DRIVING_LICENCE").pieceId());
        assertEquals("new_reservations_blocked", driving(paul), "one of the two is not enough");
        accept(waiting("IDENTITY").pieceId());
        assertEquals("active", driving(paul));
    }

    /** The previous server, put back for a while, replaces and judges pieces without knowing this queue. */
    @Test void whatThePreviousServerReplacedOrJudgedNoLongerWaits() {
        UUID licence = send(paul, paulsFile, "document", "DRIVING_LICENCE");
        UUID photo = send(paul, paulsFile, "photo", "PH01");
        assertEquals(2, queue(examiner, examinerToken).size());
        jdbc.update("UPDATE driver_document SET review_state='accepted',reviewed_at=created_at WHERE gate_hash=? AND id=?", gate, licence.toString());
        jdbc.update("UPDATE vehicle_photo SET current_marker=NULL,superseded_at=created_at WHERE gate_hash=? AND id=?", gate, photo.toString());
        assertTrue(queue(examiner, examinerToken).isEmpty());
        assertEquals("accepted", piece("DRIVING_LICENCE").state());
        assertFalse(piece("DRIVING_LICENCE").waiting());
        assertEquals("missing", piece("PH01").state());
        assertTrue(piece("PH01").sendable());
    }

    /** Founder, 16 December 2026: « L'agent saisit la date lue », or says that the piece carries none. */
    @Test void anIdentityOrALicenceIsAcceptedOnlyWithTheEndDateReadOnIt() {
        UUID identity = send(paul, paulsFile, "document", "IDENTITY", UUID.randomUUID(), null);
        UUID id = waiting("IDENTITY").pieceId(), key = UUID.randomUUID();
        LocalDate end = today().plusYears(5);
        assertPieces(AdmissionException.Code.END_DATE_REQUIRED, () -> acceptRead(id, key, null));
        assertPieces(AdmissionException.Code.PIECE_EXPIRED, () -> acceptRead(id, key, new EndDate(today().minusDays(1))));
        assertPieces(AdmissionException.Code.INVALID_REQUEST, () -> acceptRead(id, key, new EndDate(today().plusYears(50).plusDays(1))));
        assertPieces(AdmissionException.Code.INVALID_REQUEST, () -> pieces.decide(examiner.token, client, examinerToken, id, key,
                "request_correction", "NAME_MISMATCH", new EndDate(end)));
        assertEquals("waiting", state(id));
        assertNull(piece("IDENTITY").validUntil());
        assertTrue(dates(identity).isEmpty(), "a refusal writes nothing");
        assertFalse(acceptRead(id, key, new EndDate(end)).idempotentReplay());
        assertEquals(end, piece("IDENTITY").validUntil());
        assertEquals(List.of("DATE_ADDED"), dates(identity));
        assertTrue(acceptRead(id, key, new EndDate(end)).idempotentReplay());
        assertPieces(AdmissionException.Code.IDEMPOTENCY_KEY_REUSED, () -> acceptRead(id, key, new EndDate(end.plusDays(1))));
        assertPieces(AdmissionException.Code.IDEMPOTENCY_KEY_REUSED, () -> acceptRead(id, key, EndDate.NONE));
        assertPieces(AdmissionException.Code.IDEMPOTENCY_KEY_REUSED, () -> acceptRead(id, key, null));
        assertEquals(1, dates(identity).size());

        // The date of the examiner counts, not the one the driver typed: here a passed one, typed by mistake.
        LocalDate typed = today().plusDays(1);
        UUID licence = send(paul, paulsFile, "document", "DRIVING_LICENCE", UUID.randomUUID(), typed);
        clock.advance(2 * 24 * 3600);
        reconnect();
        assertTrue(waiting("DRIVING_LICENCE").expired());
        LocalDate read = today().plusDays(3);
        acceptRead(waiting("DRIVING_LICENCE").pieceId(), UUID.randomUUID(), new EndDate(read));
        assertEquals(List.of("DATE_CHANGED"), dates(licence));
        assertEquals("active", driving(paul));
        assertFalse(piece("DRIVING_LICENCE").sendable());
        // The day after it, his access stops and he may send another one; an old licence without any end date never stops.
        clock.advance(4 * 24 * 3600);
        reconnect();
        assertEquals("new_reservations_blocked", driving(paul));
        UUID old = send(paul, paulsFile, "document", "DRIVING_LICENCE", UUID.randomUUID(), typed.plusYears(1));
        acceptRead(waiting("DRIVING_LICENCE").pieceId(), UUID.randomUUID(), EndDate.NONE);
        assertNull(piece("DRIVING_LICENCE").validUntil());
        assertEquals(List.of("DATE_REMOVED"), dates(old));
        assertEquals("active", driving(paul));

        // Nothing of the kind with a paper of the vehicle or a photo.
        send(paul, paulsFile, "document", "INSURANCE");
        send(paul, paulsFile, "photo", "PH01");
        for (String code : List.of("INSURANCE", "PH01")) {
            UUID other = waiting(code).pieceId();
            assertPieces(AdmissionException.Code.INVALID_REQUEST, () -> acceptRead(other, UUID.randomUUID(), new EndDate(end)));
            assertPieces(AdmissionException.Code.INVALID_REQUEST, () -> acceptRead(other, UUID.randomUUID(), EndDate.NONE));
            assertEquals("waiting", state(other));
        }
    }
    private DriverPieces.Decision acceptRead(UUID piece, UUID key, EndDate read) {
        return pieces.decide(examiner.token, client, examinerToken, piece, key, "accept", null, read);
    }
    private List<String> dates(UUID document) {
        return jdbc.queryForList("SELECT reason_code FROM audit_event WHERE event_type='DRIVER_DOCUMENT_END_DATE' AND object_type='driver_document' "
                + "AND object_ref=? AND actor_ref=?", String.class, document.toString(), examiner.account.toString());
    }

    @Test void anAcceptedPhotoNeverCarriesAReason() {
        send(paul, paulsFile, "photo", "PH01");
        correct(waiting("PH01").pieceId(), "PHOTO_UNUSABLE");
        assertEquals("PHOTO_UNUSABLE", piece("PH01").reasonCode());
        clock.advance(61);
        UUID photo = send(paul, paulsFile, "photo", "PH01");
        accept(waiting("PH01").pieceId());
        // The examination of a whole file may keep a remark with a photo it accepts.
        clock.advance(61);
        jdbc.update("INSERT INTO admission_photo_review (gate_hash,decision_id,file_id,photo_view,result,reason_code) "
                + "SELECT gate_hash,id,?,'PH01','acceptable','PHOTO_FRAMING' FROM admission_decision WHERE gate_hash=? AND application_id=?",
                photo.toString(), gate, paulsFile.toString());
        jdbc.update("DELETE FROM driver_piece_review WHERE gate_hash=? AND photo_id=?", gate, photo.toString());
        assertEquals("accepted", piece("PH01").state());
        assertNull(piece("PH01").reasonCode());
    }

    // ---- Helpers ----

    private static String mac() { return (UUID.randomUUID().toString() + UUID.randomUUID()).replace("-", ""); }
    private LocalDate today() { return LocalDate.ofInstant(clock.instant(), ZoneId.of("Africa/Douala")); }
    private String driving(Login driver) { return access.access(driver.token, client).access(); }
    /** The administrative sessions last one day at most: the examiner opens a new one after the days that passed. */
    private void reconnect() {
        try (var grant = admin.open(examiner.token, client, Totp.code(examinerSecret, Totp.step(clock.instant()), Totp.DIGITS))) {
            examinerToken = grant.token();
        }
    }
    private UUID send(Login driver, UUID file, String kind, String code) {
        return send(driver, file, kind, code, UUID.randomUUID(), today().plusYears(1));
    }
    private UUID send(Login driver, UUID file, String kind, String code, UUID key, LocalDate validUntil) {
        return kind.equals("photo") ? photos.upload(driver.token, client, file, code, key, "image/jpeg", jpeg).fileId()
                : documents.upload(driver.token, client, file, code, key, "image/jpeg", jpeg, validUntil).documentId();
    }
    private DriverPieces.Piece piece(String code) { return pieceOf(paul, paulsFile, code); }
    private DriverPieces.Piece pieceOf(Login driver, UUID file, String code) {
        return pieces.pieces(driver.token, client, file).pieces().stream().filter(p -> p.code().equals(code)).findFirst().orElseThrow();
    }
    private List<DriverPieces.QueueItem> queue(Login who, char[] token) { return pieces.queue(who.token, client, token, null).items(); }
    private DriverPieces.QueueItem waiting(String code) {
        return queue(examiner, examinerToken).stream().filter(i -> i.code().equals(code)).findFirst().orElseThrow();
    }
    private UUID rowOf(Login who) {
        return UUID.fromString(jdbc.queryForObject("SELECT id FROM driver_piece_review WHERE gate_hash=? AND account_id=? AND waiting_marker=1",
                String.class, gate, who.account.toString()));
    }
    private String state(UUID piece) {
        return jdbc.queryForObject("SELECT state FROM driver_piece_review WHERE gate_hash=? AND id=?", String.class, gate, piece.toString());
    }
    private DriverPieces.Decision examine(UUID piece, UUID key, String action, String reason) {
        return pieces.decide(examiner.token, client, examinerToken, piece, key, action, reason, "accept".equals(action) ? read(piece) : null);
    }
    /** What the examiner reads on an identity document or a licence: here the date the driver typed. */
    private EndDate read(UUID piece) {
        return jdbc.query("SELECT r.piece_code,d.valid_until FROM driver_piece_review r JOIN driver_document d ON d.gate_hash=r.gate_hash AND d.id=r.document_id WHERE r.gate_hash=? AND r.id=?",
                (rs, n) -> EndDates.asked(rs.getString(1)) ? new EndDate(rs.getObject(2, LocalDate.class)) : null, gate, piece.toString())
                .stream().filter(Objects::nonNull).findFirst().orElse(null);
    }
    private DriverPieces.Decision accept(UUID piece) { return examine(piece, UUID.randomUUID(), "accept", null); }
    private DriverPieces.Decision correct(UUID piece, String reason) { return examine(piece, UUID.randomUUID(), "request_correction", reason); }
    private String attempt(Login who, char[] token, UUID piece, String action, String reason) {
        try { return pieces.decide(who.token, client, token, piece, UUID.randomUUID(), action, reason, "accept".equals(action) ? read(piece) : null).state(); }
        catch (AdmissionException refused) { return refused.code().name(); }
    }
    private List<String> audited(UUID piece) {
        return jdbc.queryForList("SELECT CONCAT(event_type,':',reason_code) FROM audit_event WHERE object_type='driver_piece_review' AND object_ref=?",
                String.class, piece.toString());
    }
    /** The encrypted files on the disk: a refused sending leaves none. */
    private int stored() {
        try (var files = Files.walk(storage)) { return (int) files.filter(Files::isRegularFile).count(); }
        catch (java.io.IOException error) { throw new IllegalStateException(error); }
    }
    private int count(String sql) {
        Integer value = jdbc.queryForObject(sql, Integer.class, gate);
        return value == null ? 0 : value;
    }
    private static void assertPieces(AdmissionException.Code code, Runnable operation) {
        assertEquals(code, assertThrows(AdmissionException.class, operation::run).code());
    }
    private static void assertFile(FileException.Code code, Runnable operation) {
        assertEquals(code, assertThrows(FileException.class, operation::run).code());
    }
    private static VehicleFields car(String plate) { return new VehicleFields("Marque", "Modele", 2020, "Bleu", plate, 5, 4, "holder"); }

    private UUID draft(Login driver, String plate) {
        UUID app = applications.create(driver.token, client, UUID.randomUUID(), "taxi").applicationId();
        applications.updateVehicle(driver.token, client, app, UUID.randomUUID(), 1, car(plate));
        return app;
    }
    /** Sent and approved by the founder with nothing in it: every document is set aside (K57). */
    private void approveAsFounder(Login driver, UUID app) {
        applications.submit(driver.token, client, app, UUID.randomUUID(), 2, FileAnswers.NOT_NOW);
        clock.advance(61);
        var detail = reviews.detail(founder.token, client, founderToken, app);
        reviews.decide(founder.token, client, founderToken, app, UUID.randomUUID(), detail.application().version(), "approve",
                "APPROVED_WITH_WAIVER", null, List.of(), List.of());
        clock.advance(61);
    }

    private char[] openSession(Login who) {
        byte[] secret = decode(admin.enroll(who.token, client).secret());
        if (who == examiner) examinerSecret = secret;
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
