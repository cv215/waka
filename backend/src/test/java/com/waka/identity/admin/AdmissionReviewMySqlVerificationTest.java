package com.waka.identity.admin;

import com.waka.identity.admission.FileAnswers;
import com.waka.identity.admission.AdmissionCrypto;
import com.waka.identity.admission.AdmissionException;
import com.waka.identity.admission.AdmissionReviewService;
import com.waka.identity.admission.DocumentCatalog;
import com.waka.identity.admission.EndDate;
import com.waka.identity.admission.EndDates;
import com.waka.identity.admission.PersistentDriverApplicationService;
import com.waka.identity.admission.PersistentDriverApplicationService.RequirementStatus;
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
import com.waka.identity.session.PersistentSessionService;
import com.waka.identity.session.SessionCrypto;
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
import java.util.Map;
import java.util.Set;
import java.util.UUID;
import java.util.concurrent.atomic.AtomicReference;
import java.util.stream.Collectors;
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
 * Real opt-in MySQL/V11, both routes end to end: candidate documents, submission, ADMISSION examination
 * with a TOTP session, correction of one piece only, renewal reuse and approval rules. Catalogue v1
 * keeps approval blocked; a test catalogue with every requirement established proves the approval path.
 */
@EnabledIfEnvironmentVariable(named = "WAKA_VERIFY_MYSQL", matches = "true")
class AdmissionReviewMySqlVerificationTest {
    private record Login(char[] token, UUID account) { }
    /** The three services that depend on a catalogue, wired together. */
    private record Stack(PersistentDriverApplicationService applications, DriverDocumentService documents, AdmissionReviewService reviews) { }
    private static final List<DocumentCatalog.Requirement> ALL_ESTABLISHED = DocumentCatalog.V1.stream()
            .map(r -> new DocumentCatalog.Requirement(r.code(), r.document(), r.explanation(), r.categories(),
                    r.onlyForAuthorizedUse(), r.scope(), DocumentCatalog.Status.ESTABLISHED)).toList();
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
    private AdmissionCrypto admissionCrypto;
    private VehiclePhotoService photos;
    private Stack v1, established, current;
    private String gate, otpGate;
    private final String client = UUID.randomUUID().toString();
    private final String candidatePhone = "+2376" + "0".repeat(8);
    private final String agentPhone = "+2376" + "0".repeat(7) + "1";
    private final String thirdPhone = "+2376" + "0".repeat(7) + "2";
    private byte[] jpeg;
    private LocalDate nextYear;

    @BeforeEach void prepare() throws Exception {
        String url = required("WAKA_DB_URL");
        if (!url.startsWith("jdbc:mysql://127.0.0.1:3306/waka_test?")
                || !url.contains("sslMode=VERIFY_CA") || url.contains("user=") || url.contains("password=")) {
            throw new IllegalStateException("LOCAL_TEST_DATABASE_REQUIRED");
        }
        DriverManagerDataSource source = new DriverManagerDataSource();
        source.setUrl(url); source.setUsername(required("WAKA_DB_USER")); source.setPassword(required("WAKA_DB_PASSWORD"));
        jdbc = new JdbcTemplate(source); jdbc.setQueryTimeout(5);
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
        admissionCrypto = new AdmissionCrypto(keys[5], keys[6], "test-key", random);
        store = new PrivateFileStore(storage, keys[7], keys[8], "test-key", random);
        photos = new VehiclePhotoService(sessions, jdbc, store, admin);
        v1 = stack(DocumentCatalog.V1);
        established = stack(ALL_ESTABLISHED);
        current = stack(DocumentCatalog.CURRENT);
        BufferedImage image = new BufferedImage(640, 480, BufferedImage.TYPE_INT_RGB);
        var out = new ByteArrayOutputStream();
        ImageIO.write(image, "jpeg", out);
        jpeg = out.toByteArray();
        nextYear = LocalDate.ofInstant(clock.instant(), ZoneId.of("Africa/Douala")).plusYears(1);
    }

    /** The same JPEG with an Exif segment carrying a position, as a phone camera writes it. */
    private static byte[] withPosition(byte[] jpeg) {
        byte[] exif = "Exif\0\0MM\0*GPSLatitude 3.8667 GPSLongitude 11.5167".getBytes(java.nio.charset.StandardCharsets.ISO_8859_1);
        var out = new ByteArrayOutputStream();
        out.write(0xFF); out.write(0xD8); out.write(0xFF); out.write(0xE1);
        out.write((exif.length + 2) >> 8); out.write((exif.length + 2) & 0xFF);
        out.write(exif, 0, exif.length);
        out.write(jpeg, 2, jpeg.length - 2);
        byte[] result = out.toByteArray();
        assertTrue(new String(result, java.nio.charset.StandardCharsets.ISO_8859_1).contains("GPSLatitude"));
        return result;
    }

    private Stack stack(List<DocumentCatalog.Requirement> catalog) {
        var applications = new PersistentDriverApplicationService(sessions, jdbc, manager, admissionCrypto, Duration.ofSeconds(600), clock, catalog);
        return new Stack(applications, new DriverDocumentService(sessions, applications, jdbc, store, admin),
                new AdmissionReviewService(sessions, admin, applications, jdbc, admissionCrypto));
    }

    @AfterEach void cleanOnlyRandomNamespacesAndRespectForeignKeys() {
        try {
            if (jdbc != null && gate != null) {
                jdbc.update("DELETE FROM audit_event WHERE correlation_ref IN (SELECT id FROM admin_session WHERE gate_hash=?)", gate);
                for (String table : List.of("ride_call", "driver_file_step_setting", "driver_piece_review", "money_seal", "ledger_alarm", "ledger_checkpoint", "ledger_late_seal", "vehicle_condition", "voyage_request_match", "voyage_request", "ride_alert_round", "driver_alert_sent", "driver_alert_area", "driver_alert_setting", "push_device", "notification_preference", "ledger_entry", "promotion_use", "promotion_claim", "promotion_code_failure", "promotion", "withdrawal", "payment", "subscription_policy", "subscription_period", "driver_trial", "refund_request", "incident_message", "incident", "ride_message", "ride_reservation", "ride_proposal", "ride_search", "quote", "driver_presence", "referral_attempt", "referral_link", "referral_code", "voyage_reservation", "voyage_price", "voyage_stop", "voyage", "admission_declaration", "admission_waiver", "admission_document_review", "admission_photo_review", "admission_decision", "driver_document",
                        "vehicle_photo", "driver_application_command", "driver_application", "admin_staff_post", "admin_session", "admin_totp", "admin_grant",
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

    @Test void eachRouteShowsAndAcceptsOnlyItsOwnDocuments() {
        Login candidate = login(candidatePhone);
        UUID taxi = v1.applications.create(candidate.token, client, UUID.randomUUID(), "taxi").applicationId();
        assertFile(FileException.Code.VEHICLE_REQUIRED, () -> upload(v1, candidate, taxi, "REGISTRATION_CERTIFICATE"));
        v1.applications.updateVehicle(candidate.token, client, taxi, UUID.randomUUID(), 1, car("holder", "AB 12-CD"));
        assertEquals(List.of("IDENTITY", "DRIVING_LICENCE", "REGISTRATION_CERTIFICATE", "INSURANCE", "TECHNICAL_INSPECTION",
                "TRANSPORT_LICENCE", "PUBLIC_TRANSPORT_CARD"), codes(v1.applications.requirements(candidate.token, client, taxi)));
        assertFile(FileException.Code.NOT_APPLICABLE, () -> upload(v1, candidate, taxi, "PAID_TRANSPORT_AUTHORIZATION"));
        assertFile(FileException.Code.NOT_APPLICABLE, () -> upload(v1, candidate, taxi, "USE_AUTHORIZATION"));
        assertFile(FileException.Code.EXPIRED, () -> v1.documents.upload(candidate.token, client, taxi, "INSURANCE",
                UUID.randomUUID(), "image/jpeg", jpeg, LocalDate.of(2020, 1, 1)));
        for (String view : AdmissionReviewService.VIEWS) photos.upload(candidate.token, client, taxi, view, UUID.randomUUID(), "image/jpeg", jpeg);
        upload(v1, candidate, taxi, "IDENTITY");
        // Requirements still to be confirmed are shown, optional for submission and never satisfied.
        var statuses = v1.applications.requirements(candidate.token, client, taxi);
        assertTrue(statuses.stream().filter(s -> "to_confirm".equals(s.status())).noneMatch(RequirementStatus::requiredForSubmission));
        assertTrue(statuses.stream().noneMatch(RequirementStatus::satisfied), "received is never accepted");
        // Since 4 December 2026 the candidate says what he lacks and the agent decides.
        var sent = v1.applications.submit(candidate.token, client, taxi, UUID.randomUUID(), 2, List.of(
                new PersistentDriverApplicationService.Declaration("DRIVING_LICENCE", "absent"),
                new PersistentDriverApplicationService.Declaration("INSURANCE", "unable"),
                new PersistentDriverApplicationService.Declaration("IDENTITY", "absent")));
        assertEquals("submitted", sent.state());
        assertEquals(List.of("DRIVING_LICENCE:absent", "INSURANCE:unable"), declared(taxi), "only answers about pieces really missing are kept");

        clock.advance(61);
        Login other = login(thirdPhone);
        UUID personal = v1.applications.create(other.token, client, UUID.randomUUID(), "private").applicationId();
        v1.applications.updateVehicle(other.token, client, personal, UUID.randomUUID(), 1, car("authorized_use", "XY 99-ZZ"));
        assertEquals(List.of("IDENTITY", "DRIVING_LICENCE", "REGISTRATION_CERTIFICATE", "INSURANCE", "TECHNICAL_INSPECTION",
                "USE_AUTHORIZATION", "PAID_TRANSPORT_AUTHORIZATION"), codes(v1.applications.requirements(other.token, client, personal)));
        assertFile(FileException.Code.NOT_APPLICABLE, () -> upload(v1, other, personal, "TRANSPORT_LICENCE"));
        assertFile(FileException.Code.NOT_APPLICABLE, () -> upload(v1, other, personal, "PUBLIC_TRANSPORT_CARD"));
        assertEquals("received", upload(v1, other, personal, "USE_AUTHORIZATION").reviewState());
        assertFile(FileException.Code.NOT_FOUND, () -> upload(v1, other, taxi, "IDENTITY"));
    }

    @Test void anEmptyFileIsSentWithTheCandidatesAnswersAndApprovalKeepsItsConditions() {
        Login candidate = login(candidatePhone);
        UUID app = established.applications.create(candidate.token, client, UUID.randomUUID(), "taxi").applicationId();
        // Invalid answers are refused before anything is read or written.
        assertAdmission(AdmissionException.Code.INVALID_REQUEST, () -> established.applications.submit(candidate.token, client, app,
                UUID.randomUUID(), 1, List.of(new PersistentDriverApplicationService.Declaration("PH01", "maybe"))));
        assertAdmission(AdmissionException.Code.INVALID_REQUEST, () -> established.applications.submit(candidate.token, client, app,
                UUID.randomUUID(), 1, List.of(new PersistentDriverApplicationService.Declaration("PH01", "absent"),
                        new PersistentDriverApplicationService.Declaration("PH01", "unable"))), "one answer per piece");
        assertAdmission(AdmissionException.Code.INVALID_REQUEST, () -> established.applications.submit(candidate.token, client, app,
                UUID.randomUUID(), 1, List.of(new PersistentDriverApplicationService.Declaration("<b>", "absent"))));
        assertEquals("draft", established.applications.read(candidate.token, client, app).state());
        // K94: the essentials are given or answered; one of them forgotten, nothing is sent nor written.
        assertAdmission(AdmissionException.Code.INCOMPLETE, () -> established.applications.submit(candidate.token, client, app, UUID.randomUUID(), 1));
        assertAdmission(AdmissionException.Code.INCOMPLETE, () -> established.applications.submit(candidate.token, client, app,
                UUID.randomUUID(), 1, FileAnswers.NOT_NOW.stream().filter(d -> !d.item().equals("IDENTITY")).toList()));
        assertEquals("draft", established.applications.read(candidate.token, client, app).state());
        assertEquals(List.of(), declared(app));
        // Nothing filled, no photo, no document: the file is sent all the same, each essential answered.
        UUID key = UUID.randomUUID();
        var answers = new java.util.ArrayList<>(FileAnswers.NOT_NOW);
        answers.add(new PersistentDriverApplicationService.Declaration("PH05", "absent"));
        var sent = established.applications.submit(candidate.token, client, app, key, 1, answers);
        assertEquals("submitted", sent.state());
        assertEquals(8, sent.missingVehicleFields().size());
        assertEquals(List.of("brand:unable", "color:unable", "DRIVING_LICENCE:unable", "IDENTITY:unable", "model:unable",
                "offeredPassengerSeats:unable", "PH01:unable", "PH05:absent", "registration:unable"),
                declared(app).stream().sorted(String.CASE_INSENSITIVE_ORDER).toList());
        // The same request is found again; the same key with other answers is refused.
        assertTrue(established.applications.submit(candidate.token, client, app, key, 1, answers).idempotentReplay());
        assertAdmission(AdmissionException.Code.IDEMPOTENCY_KEY_REUSED, () -> established.applications.submit(candidate.token, client, app,
                key, 1, List.of(new PersistentDriverApplicationService.Declaration("registration", "unable"))));
        assertAdmission(AdmissionException.Code.NOT_EDITABLE, () -> established.applications.submit(candidate.token, client, app,
                UUID.randomUUID(), sent.version(), List.of()), "a sent file waits for the agent");
        clock.advance(61);
        Login agent = login(agentPhone);
        char[] adminToken = adminSession(agent);
        var detail = established.reviews.detail(agent.token, client, adminToken, app);
        assertEquals(List.of("brand:unable", "color:unable", "DRIVING_LICENCE:unable", "IDENTITY:unable", "model:unable",
                "offeredPassengerSeats:unable", "PH01:unable", "PH05:absent", "registration:unable"),
                detail.declarations().stream().map(d -> d.item() + ":" + d.answer()).sorted(String.CASE_INSENSITIVE_ORDER).toList(),
                "the agent sees what the candidate said");
        assertAdmission(AdmissionException.Code.INCOMPLETE, () -> established.reviews.decide(agent.token, client, adminToken, app,
                UUID.randomUUID(), detail.application().version(), "approve", "ALL_CONDITIONS_MET", null, List.of(), List.of()),
                "approval still needs the vehicle, the six photos and the identity documents");
        var correction = established.reviews.decide(agent.token, client, adminToken, app, UUID.randomUUID(), detail.application().version(),
                "request_correction", "FILE_INCOMPLETE", "Ajoute les informations du véhicule et les photos.", List.of(), List.of());
        assertEquals("correction_requested", established.applications.read(candidate.token, client, app).state());
        assertEquals("request_correction", correction.action());
    }

    @Test void catalogueV1KeepsApprovalBlockedWhileRequirementsAreToConfirm() {
        Login candidate = login(candidatePhone);
        UUID app = readyFile(v1, candidate, "taxi", "holder", "AB 12-CD", false);
        clock.advance(61);
        Login agent = login(agentPhone);
        char[] adminToken = adminSession(agent);
        var detail = v1.reviews.detail(agent.token, client, adminToken, app);
        assertTrue(detail.requirements().stream().anyMatch(r -> "to_confirm".equals(r.status())));
        assertAdmission(AdmissionException.Code.APPROVAL_NOT_AVAILABLE, () -> v1.reviews.decide(agent.token, client, adminToken, app,
                UUID.randomUUID(), detail.application().version(), "approve", "ALL_CONDITIONS_MET", null,
                allPhotos(detail, "acceptable"), allDocuments(detail, "acceptable")));
        assertEquals("submitted", v1.applications.read(candidate.token, client, app).state());
        assertEquals(0, jdbc.queryForObject("SELECT COUNT(*) FROM driver_document WHERE gate_hash=? AND review_state<>'received'", Integer.class, gate),
                "a refused approval changes no document");
    }

    /** Founder, 16 December 2026: the examiner types the end date read on an identity document or a licence. */
    @Test void aWholeFileIsApprovedOnlyWithTheEndDatesReadOnTheIdentityAndTheLicence() {
        Login candidate = login(candidatePhone);
        UUID app = readyFile(established, candidate, "private", "authorized_use", "XY 99-ZZ", true);
        clock.advance(61);
        Login agent = login(agentPhone);
        char[] adminToken = adminSession(agent);
        var detail = established.reviews.detail(agent.token, client, adminToken, app);
        var person = detail.requirements().stream().filter(r -> EndDates.asked(r.code())).toList();
        assertFalse(person.isEmpty());
        UUID first = person.getFirst().documentId(), key = UUID.randomUUID();
        var today = java.time.LocalDate.ofInstant(clock.instant(), java.time.ZoneId.of("Africa/Douala"));
        // The driver had typed a date already passed: the one read by the examiner counts.
        jdbc.update("UPDATE driver_document SET valid_until=? WHERE gate_hash=? AND id=?", today.minusDays(1), gate, first.toString());
        java.util.function.Function<EndDate, AdmissionReviewService.Decision> approve = read -> established.reviews.decide(agent.token, client, adminToken, app,
                key, detail.application().version(), "approve", "ALL_CONDITIONS_MET", null, allPhotos(detail, "acceptable"),
                detail.requirements().stream().filter(r -> r.documentId() != null).map(r -> new AdmissionReviewService.DocumentReview(r.documentId(), null,
                        "acceptable", null, r.documentId().equals(first) ? read : EndDates.asked(r.code()) ? EndDate.NONE : null)).toList());
        assertAdmission(AdmissionException.Code.END_DATE_REQUIRED, () -> approve.apply(null));
        assertAdmission(AdmissionException.Code.PIECE_EXPIRED, () -> approve.apply(new EndDate(today.minusDays(1))));
        assertAdmission(AdmissionException.Code.INVALID_REQUEST, () -> approve.apply(new EndDate(today.plusYears(51))));
        UUID insurance = documentOf(detail.requirements(), "INSURANCE");
        assertAdmission(AdmissionException.Code.INVALID_REQUEST, () -> established.reviews.decide(agent.token, client, adminToken, app, UUID.randomUUID(),
                detail.application().version(), "request_correction", "DOCUMENT_TO_REPLACE", null, List.of(),
                List.of(new AdmissionReviewService.DocumentReview(insurance, null, "acceptable", null, EndDate.NONE))), "never for a paper of the vehicle");
        assertEquals("submitted", established.applications.read(candidate.token, client, app).state());
        var made = approve.apply(new EndDate(today.plusYears(3)));
        assertFalse(made.idempotentReplay());
        assertTrue(made.documentReviews().stream().allMatch(r -> r.endDate() == null), "never in an answer");
        assertEquals(today.plusYears(3), jdbc.queryForObject("SELECT valid_until FROM driver_document WHERE gate_hash=? AND id=?",
                java.time.LocalDate.class, gate, first.toString()));
        assertEquals(person.size(), jdbc.queryForObject("SELECT COUNT(*) FROM audit_event WHERE event_type='DRIVER_DOCUMENT_END_DATE' AND actor_ref=?",
                Integer.class, agent.account.toString()));
        assertTrue(approve.apply(new EndDate(today.plusYears(3))).idempotentReplay());
        assertAdmission(AdmissionException.Code.IDEMPOTENCY_KEY_REUSED, () -> approve.apply(new EndDate(today.plusYears(4))));
        assertNotEquals("none", new com.waka.drivers.DriverAccessService(sessions, established.applications).access(candidate.token, client).access());
    }

    @Test void correctionTargetsOnlyThePieceConcernedThenApprovalWithEstablishedRequirements() {
        Login candidate = login(candidatePhone);
        UUID app = readyFile(established, candidate, "private", "authorized_use", "XY 99-ZZ", true);
        clock.advance(61);
        Login agent = login(agentPhone);
        char[] adminToken = adminSession(agent);
        var detail = established.reviews.detail(agent.token, client, adminToken, app);
        UUID insurance = documentOf(detail.requirements(), "INSURANCE");
        assertTrue(established.documents.examinationContent(agent.token, client, adminToken, insurance).jpeg().length > 0);
        assertEquals(1, jdbc.queryForObject("SELECT COUNT(*) FROM audit_event WHERE object_ref=? AND object_type='driver_document'",
                Integer.class, insurance.toString()));
        var reviews = new ArrayList<AdmissionReviewService.DocumentReview>();
        for (var requirement : detail.requirements()) {
            boolean target = requirement.code().equals("INSURANCE");
            reviews.add(EndDates.judged(requirement,
                    target ? "to_correct" : "acceptable", target ? "COVER_NOT_SHOWN" : null));
        }
        assertAdmission(AdmissionException.Code.INCOMPLETE, () -> established.reviews.decide(agent.token, client, adminToken, app,
                UUID.randomUUID(), detail.application().version(), "approve", "ALL_CONDITIONS_MET", null, List.of(), allDocuments(detail, "acceptable")),
                "approval needs all six photos acceptable");
        var correction = established.reviews.decide(agent.token, client, adminToken, app, UUID.randomUUID(), detail.application().version(),
                "request_correction", "DOCUMENT_TO_REPLACE", "L'attestation doit mentionner le transport de passagers.",
                allPhotos(detail, "acceptable"), reviews);
        assertEquals("INSURANCE", correction.documentReviews().stream().filter(r -> "to_correct".equals(r.result())).findFirst().orElseThrow().documentType());

        var mine = established.applications.requirements(candidate.token, client, app);
        assertEquals("to_correct", statusOf(mine, "INSURANCE").reviewState());
        assertTrue(mine.stream().filter(s -> !s.code().equals("INSURANCE")).allMatch(RequirementStatus::satisfied),
                "every other piece stays accepted");
        long version = established.applications.readCurrent(candidate.token, client).version();
        UUID newInsurance = upload(established, candidate, app, "INSURANCE").documentId();
        long resubmitted = established.applications.submit(candidate.token, client, app, UUID.randomUUID(), version, FileAnswers.NOT_NOW).version();

        var access = new com.waka.drivers.DriverAccessService(sessions, established.applications);
        assertEquals("none", access.access(candidate.token, client).access(), "submitted is not approved");
        var again = established.reviews.detail(agent.token, client, adminToken, app);
        assertEquals(newInsurance, documentOf(again.requirements(), "INSURANCE"));
        var approval = established.reviews.decide(agent.token, client, adminToken, app, UUID.randomUUID(), resubmitted, "approve",
                "ALL_CONDITIONS_MET", null, allPhotos(again, "acceptable"),
                List.of(new AdmissionReviewService.DocumentReview(newInsurance, null, "acceptable", null)));
        assertEquals("approve", approval.action());
        assertEquals("approved", established.applications.read(candidate.token, client, app).state());
        assertEquals("test", jdbc.queryForObject("SELECT catalogue_version FROM admission_decision WHERE gate_hash=? AND action='approve'", String.class, gate));
        var granted = access.access(candidate.token, client);
        assertEquals("provisional", granted.access(), "approved private driver before a first service");
        assertEquals("not_started", granted.trial());
        jdbc.update("UPDATE driver_document SET valid_until=? WHERE gate_hash=? AND id=?", java.time.LocalDate.of(2020, 1, 1), gate, newInsurance.toString());
        assertEquals("provisional", access.access(candidate.token, client).access(), "K99: an expired paper of the car is reminded, never blocking");
        jdbc.update("UPDATE driver_document SET valid_until=? WHERE gate_hash=? AND account_id=? AND document_type='DRIVING_LICENCE' AND current_marker=1",
                java.time.LocalDate.of(2020, 1, 1), gate, candidate.account.toString());
        var blocked = access.access(candidate.token, client);
        assertEquals("new_reservations_blocked", blocked.access(), "an expired licence blocks new reservations");
        assertEquals(List.of("DRIVING_LICENCE"), blocked.documentsToRenew());
    }

    @Test void catalogueV2LetsAnAgentApproveAnIncompleteFileWithTracedWaiversButNeverForIdentityOrLicence() {
        Login candidate = login(candidatePhone);
        UUID app = readyFile(current, candidate, "taxi", "holder", "CD 34-EF", false);
        assertEquals("submitted", current.applications.read(candidate.token, client, app).state(), "sent with identity and licence only");
        // K97: what the founder places « Avant » is what an ordinary examiner needs, and no waiver goes round it.
        askedBefore(candidate, "registration", "IDENTITY", "DRIVING_LICENCE", "REGISTRATION_CERTIFICATE", "INSURANCE", "TECHNICAL_INSPECTION",
                "TRANSPORT_LICENCE", "PUBLIC_TRANSPORT_CARD");
        clock.advance(61);
        Login agent = login(agentPhone);
        char[] adminToken = adminSession(agent);
        var detail = current.reviews.detail(agent.token, client, adminToken, app);
        long version = detail.application().version();
        var personDocuments = allDocuments(detail, "acceptable");
        assertAdmission(AdmissionException.Code.INCOMPLETE, () -> current.reviews.decide(agent.token, client, adminToken, app,
                UUID.randomUUID(), version, "approve", "ALL_CONDITIONS_MET", null, allPhotos(detail, "acceptable"), personDocuments, List.of()),
                "missing vehicle documents need an explicit waiver");
        assertAdmission(AdmissionException.Code.INVALID_REQUEST, () -> current.reviews.decide(agent.token, client, adminToken, app,
                UUID.randomUUID(), version, "approve", "ALL_CONDITIONS_MET", null, allPhotos(detail, "acceptable"), personDocuments,
                List.of(new AdmissionReviewService.Waiver("IDENTITY", "FOUNDER_POLICY"))), "identity is never waived");
        assertThrows(AdmissionException.class, () -> current.reviews.decide(agent.token, client, adminToken, app,
                UUID.randomUUID(), version, "request_correction", "DOCUMENT_TO_REPLACE", null, List.of(), List.of(),
                List.of(new AdmissionReviewService.Waiver("INSURANCE", "LATER"))), "a waiver only goes with an approval");
        var waivers = new ArrayList<AdmissionReviewService.Waiver>();
        for (String code : List.of("REGISTRATION_CERTIFICATE", "INSURANCE", "TECHNICAL_INSPECTION", "TRANSPORT_LICENCE", "PUBLIC_TRANSPORT_CARD")) {
            waivers.add(new AdmissionReviewService.Waiver(code, "TO_PROVIDE_AFTER_START"));
        }
        assertAdmission(AdmissionException.Code.INCOMPLETE, () -> current.reviews.decide(agent.token, client, adminToken, app,
                UUID.randomUUID(), version, "approve", "ALL_CONDITIONS_MET", null, allPhotos(detail, "acceptable"), personDocuments, waivers),
                "asked before by the founder: no examiner does without it");
        jdbc.update("DELETE FROM driver_file_step_setting WHERE gate_hash=?", gate); // back « Après »
        var approval = current.reviews.decide(agent.token, client, adminToken, app, UUID.randomUUID(), version, "approve",
                "ALL_CONDITIONS_MET", null, allPhotos(detail, "acceptable"), personDocuments, waivers);
        assertEquals(5, approval.waivers().size());
        assertEquals("approved", current.applications.read(candidate.token, client, app).state());
        assertEquals("v2", jdbc.queryForObject("SELECT catalogue_version FROM admission_decision WHERE gate_hash=? AND action='approve'", String.class, gate));
        assertEquals(5, jdbc.queryForObject("SELECT COUNT(*) FROM admission_waiver WHERE gate_hash=?", Integer.class, gate));
        var access = new com.waka.drivers.DriverAccessService(sessions, current.applications).access(candidate.token, client);
        assertEquals("active", access.access(), "waived documents do not block the taxi");
        var mine = current.applications.requirements(candidate.token, client, app);
        assertNull(statusOf(mine, "PUBLIC_TRANSPORT_CARD").documentId(), "a waived document stays to provide");
        assertEquals(5, current.reviews.candidateDecisions(candidate.token, client, app).getLast().waivers().size());

        // R11: the approved driver publishes an intercity voyage, no subscription needed.
        byte[] voyageEnc = new byte[32], voyageMac = new byte[32];
        new SecureRandom().nextBytes(voyageEnc); new SecureRandom().nextBytes(voyageMac);
        var voyages = new com.waka.mobility.voyage.PersistentVoyageService(sessions, jdbc, current.applications,
                new com.waka.identity.profile.ProfileCrypto(voyageEnc, voyageMac, "test-key", new SecureRandom()), clock);
        Instant start = clock.instant().plus(Duration.ofDays(2));
        var stops = List.of(new com.waka.mobility.voyage.PersistentVoyageService.Stop("Yaoundé, gare de Mvan", start),
                new com.waka.mobility.voyage.PersistentVoyageService.Stop("Edéa", start.plus(Duration.ofHours(3))),
                new com.waka.mobility.voyage.PersistentVoyageService.Stop("Douala, Akwa", start.plus(Duration.ofHours(4))));
        var prices = java.util.Map.of("0-1", 4000, "0-2", 6000, "1-2", 2000);
        UUID voyageKey = UUID.randomUUID();
        assertEquals(com.waka.mobility.voyage.VoyageException.Code.TOO_MANY_SEATS, assertThrows(com.waka.mobility.voyage.VoyageException.class,
                () -> voyages.publish(candidate.token, client, UUID.randomUUID(), stops, 5, prices)).code(), "the car offers 4 seats");
        var published = voyages.publish(candidate.token, client, voyageKey, stops, 4, prices);
        assertEquals("published", published.state());
        assertEquals(6000, published.prices().get("0-2"));
        assertEquals(published.voyageId(), voyages.publish(candidate.token, client, voyageKey, stops, 4, prices).voyageId(), "same key, same voyage");
        assertEquals(com.waka.mobility.voyage.VoyageException.Code.IDEMPOTENCY_KEY_REUSED, assertThrows(com.waka.mobility.voyage.VoyageException.class,
                () -> voyages.publish(candidate.token, client, voyageKey, stops, 3, prices)).code());
        assertEquals(com.waka.mobility.voyage.VoyageException.Code.DRIVER_NOT_ALLOWED, assertThrows(com.waka.mobility.voyage.VoyageException.class,
                () -> voyages.publish(agent.token, client, UUID.randomUUID(), stops, 1, prices)).code(), "no approved file");
        var listed = voyages.upcoming(agent.token, client);
        assertEquals(List.of(published.voyageId()), listed.stream().map(com.waka.mobility.voyage.PersistentVoyageService.VoyageView::voyageId).toList());
        assertEquals("Edéa", listed.getFirst().stops().get(1).place());
        // Seats are counted per leg (0: Yaoundé -> Edéa, 1: Edéa -> Douala); the car offers 4.
        java.util.function.Function<Runnable, com.waka.mobility.voyage.VoyageException.Code> code =
                action -> assertThrows(com.waka.mobility.voyage.VoyageException.class, action::run).code();
        assertEquals(com.waka.mobility.voyage.VoyageException.Code.OWN_VOYAGE,
                code.apply(() -> voyages.reserve(candidate.token, client, UUID.randomUUID(), published.voyageId(), 0, 2, 1)));
        UUID firstKey = UUID.randomUUID();
        var first = voyages.reserve(agent.token, client, firstKey, published.voyageId(), 0, 1, 2);
        assertEquals("awaiting_payment", first.state());
        assertEquals(8000, first.totalXaf(), "2 seats x 4 000 F from the driver's list");
        assertEquals(first.reservationId(), voyages.reserve(agent.token, client, firstKey, published.voyageId(), 0, 1, 2).reservationId());
        // Audit of 21 December 2026: one seat to pay at a time, so the first one is paid before the second is booked.
        assertEquals(com.waka.mobility.voyage.VoyageException.Code.UNPAID_WAITING,
                code.apply(() -> voyages.reserve(agent.token, client, UUID.randomUUID(), published.voyageId(), 1, 2, 4)));
        jdbc.update("UPDATE voyage_reservation SET state='confirmed' WHERE gate_hash=? AND id=?", gate, first.reservationId().toString());
        var second = voyages.reserve(agent.token, client, UUID.randomUUID(), published.voyageId(), 1, 2, 4);
        assertEquals(java.util.Map.of("0-1", 2, "0-2", 0, "1-2", 0), voyages.upcoming(agent.token, client).getFirst().availableSeats());
        jdbc.update("UPDATE voyage_reservation SET state='confirmed' WHERE gate_hash=? AND id=?", gate, second.reservationId().toString());
        assertEquals(com.waka.mobility.voyage.VoyageException.Code.NOT_ENOUGH_SEATS,
                code.apply(() -> voyages.reserve(agent.token, client, UUID.randomUUID(), published.voyageId(), 0, 2, 1)), "leg 1 is full");
        jdbc.update("UPDATE voyage_reservation SET state='awaiting_payment' WHERE gate_hash=? AND id=?", gate, second.reservationId().toString());
        assertEquals("cancelled_by_client", voyages.cancelReservation(agent.token, client, second.reservationId()).state());
        assertNull(voyages.myReservations(agent.token, client).stream().filter(r -> r.reservationId().equals(second.reservationId()))
                .findFirst().orElseThrow().refundXaf(), "never paid: nothing to refund");
        // Payment does not exist yet: the first reservation, confirmed above by hand, checks the R11 settlement.
        clock.advance(Duration.ofDays(2).minus(Duration.ofHours(5)).toSeconds());
        // Sessions last at most two hours here: both people log in again.
        Login rider = login(agentPhone);
        clock.advance(61);
        Login driver = login(candidatePhone);
        var cancelled = voyages.cancelReservation(rider.token, client, first.reservationId());
        assertEquals(15, cancelled.feePercent(), "5 h before departure");
        assertEquals(6800, cancelled.refundXaf());
        assertNull(cancelled.driverXaf(), "the client never receives the driver's part");
        assertNull(cancelled.wakaXaf(), "the client never receives Ouimoon's part");
        assertEquals(600, jdbc.queryForObject("SELECT driver_xaf FROM voyage_reservation WHERE gate_hash=? AND id=?", Integer.class,
                gate, first.reservationId().toString()), "the driver still gets half of the 15 % kept");
        assertEquals(cancelled.refundXaf(), voyages.cancelReservation(rider.token, client, first.reservationId()).refundXaf(), "repeat changes nothing");
        var held = voyages.reserve(rider.token, client, UUID.randomUUID(), published.voyageId(), 0, 2, 3);
        clock.advance(181);
        assertEquals("expired", voyages.myReservations(rider.token, client).getFirst().state(), "payment window over");
        assertEquals(4, voyages.upcoming(rider.token, client).getFirst().availableSeats().get("0-2"), "expired holds free their seats");
        var paid = voyages.reserve(rider.token, client, UUID.randomUUID(), published.voyageId(), 0, 2, 1);
        jdbc.update("UPDATE voyage_reservation SET state='confirmed' WHERE gate_hash=? AND id=?", gate, paid.reservationId().toString());
        assertNotNull(held);
        // Security audit of 3 December 2026: many ended reservations never hide a paid one from the seat count.
        for (int i = 0; i < 105; i++) {
            var noise = voyages.reserve(rider.token, client, UUID.randomUUID(), published.voyageId(), 0, 2, 1);
            voyages.cancelReservation(rider.token, client, noise.reservationId());
            // Seats never paid stop an account after five (audit of 21 December 2026): these are ended by the driver.
            jdbc.update("UPDATE voyage_reservation SET state='cancelled_by_driver' WHERE gate_hash=? AND id=?", gate, noise.reservationId().toString());
        }
        assertEquals(3, voyages.upcoming(rider.token, client).getFirst().availableSeats().get("0-2"),
                "the paid seat is still counted after 105 newer cancelled reservations");
        // The client's list shows his 100 newest reservations, and these 105 share one clock instant with the paid one:
        // the reservations made next are made a second later, so the list always shows them (the test stays deterministic).
        clock.advance(1);

        // Boarding: the driver sees sections and seats only, and boards with the code shown to the client.
        var boardedOne = voyages.reserve(rider.token, client, UUID.randomUUID(), published.voyageId(), 0, 2, 1);
        jdbc.update("UPDATE voyage_reservation SET state='confirmed' WHERE gate_hash=? AND id=?", gate, boardedOne.reservationId().toString());
        var unpaid = voyages.reserve(rider.token, client, UUID.randomUUID(), published.voyageId(), 1, 2, 1);
        String boardingCode = voyages.myReservations(rider.token, client).stream()
                .filter(r -> r.reservationId().equals(boardedOne.reservationId())).findFirst().orElseThrow().boardingCode();
        assertTrue(boardingCode.matches("[0-9]{6}"));
        var passengers = voyages.passengers(driver.token, client, published.voyageId());
        assertEquals(3, passengers.size(), "two paid, one awaiting payment; the expired hold is gone");
        assertEquals(com.waka.mobility.voyage.VoyageException.Code.NOT_FOUND,
                code.apply(() -> voyages.passengers(rider.token, client, published.voyageId())), "only the driver sees them");
        String wrong = boardingCode.equals("000000") ? "000001" : "000000";
        assertEquals(com.waka.mobility.voyage.VoyageException.Code.WRONG_CODE,
                code.apply(() -> voyages.board(driver.token, client, published.voyageId(), wrong)));
        assertEquals(com.waka.mobility.voyage.VoyageException.Code.NOT_PAID, code.apply(() -> voyages.board(driver.token, client,
                published.voyageId(), voyages.myReservations(rider.token, client).stream()
                        .filter(r -> r.reservationId().equals(unpaid.reservationId())).findFirst().orElseThrow().boardingCode())));
        // Founder, 22 December 2026: a code is taken within the three hours before the departure only.
        assertEquals(com.waka.mobility.voyage.VoyageException.Code.TOO_EARLY,
                code.apply(() -> voyages.board(driver.token, client, published.voyageId(), boardingCode)));
        jdbc.update("UPDATE voyage_stop SET planned_at=TIMESTAMPADD(HOUR,-2,planned_at) WHERE gate_hash=? AND voyage_id=?", gate, published.voyageId().toString());
        var boarded = voyages.board(driver.token, client, published.voyageId(), boardingCode);
        assertEquals("boarded", boarded.state());
        assertEquals(5400, boarded.driverXaf(), "6 000 F minus 10 % at boarding");
        assertEquals(boarded.reservationId(), voyages.board(driver.token, client, published.voyageId(), boardingCode).reservationId(), "same code again");
        assertNull(voyages.myReservations(rider.token, client).stream().filter(r -> r.reservationId().equals(boardedOne.reservationId()))
                .findFirst().orElseThrow().boardingCode(), "a used code is no longer shown");
        for (int i = 0; i < 9; i++) {
            assertEquals(com.waka.mobility.voyage.VoyageException.Code.WRONG_CODE,
                    code.apply(() -> voyages.board(driver.token, client, published.voyageId(), wrong)));
        }
        assertEquals(com.waka.mobility.voyage.VoyageException.Code.BOARDING_LOCKED,
                code.apply(() -> voyages.board(driver.token, client, published.voyageId(), boardingCode)), "ten wrong codes lock boarding");
        assertEquals(2, voyages.upcoming(rider.token, client).getFirst().availableSeats().get("0-1"),
                "a boarded passenger keeps the seat (boarded + paid on 0-2 out of 4)");

        // R12: once the rider took part in a completed paid service, no referrer can be attached any more.
        var referrals = new com.waka.referrals.PersistentReferralService(sessions, jdbc, new SecureRandom(), clock);
        String driverCode = referrals.mine(driver.token, client).referralCode();
        assertEquals(com.waka.referrals.ReferralException.Code.WINDOW_CLOSED, assertThrows(com.waka.referrals.ReferralException.class,
                () -> referrals.attach(rider.token, client, driverCode)).code());

        // R12: a paid passenger absent after the boarding time is settled like a late cancellation (30 %).
        clock.advance(181); // the seat never paid above is over
        var absent = voyages.reserve(rider.token, client, UUID.randomUUID(), published.voyageId(), 0, 2, 1);
        jdbc.update("UPDATE voyage_reservation SET state='confirmed' WHERE gate_hash=? AND id=?", gate, absent.reservationId().toString());
        assertEquals(com.waka.mobility.voyage.VoyageException.Code.TOO_EARLY,
                code.apply(() -> voyages.markNoShow(driver.token, client, published.voyageId(), absent.reservationId())));
        // The boarding time is moved into the past in the test data instead of waiting for it.
        jdbc.update("UPDATE voyage_stop SET planned_at=? WHERE gate_hash=? AND voyage_id=? AND stop_index=0",
                java.time.LocalDateTime.ofInstant(clock.instant().minusSeconds(600), java.time.ZoneOffset.UTC), gate, published.voyageId().toString());
        // Founder, 15 December 2026: no absence in a voyage he never started, the assistance decides.
        assertEquals(com.waka.mobility.voyage.VoyageException.Code.NOT_ON_ROAD,
                code.apply(() -> voyages.markNoShow(driver.token, client, published.voyageId(), absent.reservationId())));
        jdbc.update("INSERT INTO voyage_live (gate_hash,voyage_id,started_at) VALUES (?,?,?)", gate, published.voyageId().toString(),
                java.time.LocalDateTime.ofInstant(clock.instant(), java.time.ZoneOffset.UTC));
        // Audit of 21 December 2026: nor without a car the server saw waiting there for ten minutes.
        assertEquals(com.waka.mobility.voyage.VoyageException.Code.ABSENCE_NOT_PROVEN,
                code.apply(() -> voyages.markNoShow(driver.token, client, published.voyageId(), absent.reservationId())));
        jdbc.update("UPDATE voyage_stop SET waited_from=planned_at,waited_until=? WHERE gate_hash=? AND voyage_id=? AND stop_index=0",
                java.time.LocalDateTime.ofInstant(clock.instant(), java.time.ZoneOffset.UTC), gate, published.voyageId().toString());
        var noShow = voyages.markNoShow(driver.token, client, published.voyageId(), absent.reservationId());
        assertEquals("no_show", noShow.state());
        assertEquals(900, noShow.driverXaf(), "30 % of 6 000 F = 1 800 F, half to the driver");
        assertEquals(4200, voyages.myReservations(rider.token, client).stream().filter(r -> r.reservationId().equals(absent.reservationId()))
                .findFirst().orElseThrow().refundXaf());
        assertEquals("no_show", voyages.markNoShow(driver.token, client, published.voyageId(), absent.reservationId()).state(), "repeat");
        assertEquals(com.waka.mobility.voyage.VoyageException.Code.NOT_FOUND, assertThrows(com.waka.mobility.voyage.VoyageException.class,
                () -> voyages.cancel(rider.token, client, published.voyageId(), "CHANGE_OF_PLAN")).code(), "only its driver cancels");
        assertEquals("cancelled", voyages.cancel(driver.token, client, published.voyageId(), "CHANGE_OF_PLAN").state());
        // Read by its id (cancelling an ended reservation again changes nothing): the paid reservation shares its instant with
        // the 105 cancelled ones, so the list of the 100 newest may leave it out.
        var refunded = voyages.cancelReservation(rider.token, client, paid.reservationId());
        assertEquals("cancelled_by_driver", refunded.state());
        assertEquals(6000, refunded.refundXaf(), "driver cancellation: full refund");
        assertTrue(voyages.upcoming(rider.token, client).isEmpty());
        assertEquals(1, voyages.mine(driver.token, client).size());
    }
    @Test void cityRideFromQuoteToEndWithOneProposalAtATimeAndOneActiveRidePerCar() throws Exception {
        Login driver = login(candidatePhone);
        UUID app = readyFile(current, driver, "taxi", "holder", "RS 11-AB", false);
        clock.advance(61);
        Login agent = login(agentPhone);
        char[] adminToken = adminSession(agent);
        var detail = current.reviews.detail(agent.token, client, adminToken, app);
        var waivers = new ArrayList<AdmissionReviewService.Waiver>();
        for (String code : List.of("REGISTRATION_CERTIFICATE", "INSURANCE", "TECHNICAL_INSPECTION", "TRANSPORT_LICENCE", "PUBLIC_TRANSPORT_CARD")) {
            waivers.add(new AdmissionReviewService.Waiver(code, "TO_PROVIDE_AFTER_START"));
        }
        current.reviews.decide(agent.token, client, adminToken, app, UUID.randomUUID(), detail.application().version(), "approve",
                "ALL_CONDITIONS_MET", null, allPhotos(detail, "acceptable"), allDocuments(detail, "acceptable"), waivers);
        clock.advance(61);
        Login rider = login(thirdPhone);
        SecureRandom random = new SecureRandom();
        byte[] e1 = new byte[32], m1 = new byte[32], e2 = new byte[32], m2 = new byte[32];
        for (byte[] k : new byte[][] { e1, m1, e2, m2 }) random.nextBytes(k);
        var quoteCrypto = new com.waka.identity.profile.ProfileCrypto(e1, m1, "test-key", random);
        var fares = new com.waka.pricing.infrastructure.JdbcFareScheduleRepository(jdbc);
        var road = new com.waka.geo.RouteDistanceProvider() {
            @Override public java.math.BigDecimal roadDistanceMetres(com.waka.geo.GeoPoint a, com.waka.geo.GeoPoint b) { return new java.math.BigDecimal("7480"); }
            @Override public RoadRoute roadRoute(com.waka.geo.GeoPoint a, com.waka.geo.GeoPoint b) {
                return new RoadRoute(roadDistanceMetres(a, b), com.waka.geo.Polylines.encode(java.util.List.of(a, b)));
            }
        };
        var quotes = new com.waka.mobility.quote.PersistentQuoteService(sessions, jdbc, quoteCrypto, fares, "launch-v1",
                road, com.waka.geo.CircleServiceArea.LAUNCH, clock);
        java.util.concurrent.atomic.AtomicInteger pickup = new java.util.concurrent.atomic.AtomicInteger(420);
        java.util.concurrent.atomic.AtomicInteger roadTimes = new java.util.concurrent.atomic.AtomicInteger();
        var rides = new com.waka.mobility.ride.PersistentRideService(sessions, jdbc, current.applications, quotes, fares,
                (from, to) -> { roadTimes.incrementAndGet(); return pickup.get(); },
                new com.waka.identity.profile.ProfileCrypto(e2, m2, "test-key", random), clock);
        java.util.function.Function<Runnable, com.waka.mobility.ride.RideException.Code> code =
                action -> assertThrows(com.waka.mobility.ride.RideException.class, action::run).code();
        var centre = new com.waka.geo.GeoPoint(new java.math.BigDecimal("3.848"), new java.math.BigDecimal("11.502"));
        var there = new com.waka.geo.GeoPoint(new java.math.BigDecimal("3.87"), new java.math.BigDecimal("11.52"));

        assertEquals(com.waka.mobility.ride.RideException.Code.DRIVER_NOT_ALLOWED,
                code.apply(() -> rides.presence(rider.token, client, true, centre)), "a client without approval cannot go online");
        rides.presence(driver.token, client, true, centre);
        // Cost audit (11 December 2026): a client about 16.3 km away in a straight line (still in the city) cannot be
        // within a 10-minute drive, so the only car is set aside without any maps call.
        var straightFar = new com.waka.geo.GeoPoint(new java.math.BigDecimal("3.995"), new java.math.BigDecimal("11.502"));
        var farQuote = quotes.create(rider.token, client, UUID.randomUUID(), com.waka.mobility.quote.PersistentQuoteService.Mode.SHARED, 1, straightFar, there);
        assertFalse(rides.search(rider.token, client, UUID.randomUUID(), farQuote.quoteId()).proposalPending());
        assertEquals(0, roadTimes.get(), "cost audit: no road time asked for a car more than 15 km away in a straight line");
        var quote = quotes.create(rider.token, client, UUID.randomUUID(), com.waka.mobility.quote.PersistentQuoteService.Mode.SHARED, 2, centre, there);
        assertEquals(1200, quote.totalXaf(), "2 seats x 600 F");
        assertNotNull(quote.route(), "blue: the trip's shape comes with the price, from the same maps call");
        pickup.set(900);
        var tooFar = rides.search(rider.token, client, UUID.randomUUID(), quote.quoteId());
        assertFalse(tooFar.proposalPending(), "15 minutes away: above the 10-minute pickup target");
        assertEquals(1, roadTimes.get(), "one road time for the only car");
        rides.readSearch(rider.token, client, tooFar.searchId());
        clock.advance(30);
        rides.readSearch(rider.token, client, tooFar.searchId());
        assertEquals(1, roadTimes.get(), "cost audit: the client's screen reads again within the minute, the car has not moved: no new maps call");
        // After the minute, the car still there (it renews its position), its road time is asked again.
        pickup.set(420);
        clock.advance(31);
        rides.presence(driver.token, client, true, centre);
        var search = rides.readSearch(rider.token, client, tooFar.searchId());
        assertEquals(2, roadTimes.get());
        assertTrue(search.proposalPending());
        var proposal = rides.proposals(driver.token, client).getFirst();
        assertEquals(1080, proposal.driverXaf(), "R03: commission 120 F on 2 x 600 F");
        assertEquals(420, proposal.pickupSeconds());
        var ride = rides.respond(driver.token, client, proposal.proposalId(), true);
        // Founder, 9 December 2026: the driver sees only his share, the client only his price; neither sees the other.
        var asDriver = rides.ride(driver.token, client, ride.reservationId());
        var asClient = rides.ride(rider.token, client, ride.reservationId());
        assertEquals(0, ride.priceXaf(), "the driver never receives the client's price");
        assertEquals(0, asDriver.priceXaf(), "the driver never receives the client's price");
        assertEquals(1080, asDriver.driverXaf());
        assertEquals(1200, asClient.priceXaf());
        assertEquals(0, asClient.driverXaf(), "the client never receives the driver's share");
        assertTrue(java.util.Arrays.stream(proposal.getClass().getRecordComponents()).noneMatch(c -> c.getName().equals("priceXaf")),
                "the proposal carries no client price");
        assertEquals("awaiting_payment", ride.state());
        assertEquals("matched", rides.readSearch(rider.token, client, search.searchId()).state());
        String boardingCode = rides.readSearch(rider.token, client, search.searchId()).ride().boardingCode();
        assertTrue(boardingCode.matches("[0-9]{6}"));
        assertNull(rides.ride(driver.token, client, ride.reservationId()).boardingCode(), "the driver never sees the code");
        // Security review of 15 December 2026: a ride not paid yet never rings at the client's, however near the driver is.
        var rungTooSoon = new java.util.ArrayList<String>();
        rides.useClientAlerts(new com.waka.notifications.ClientAlerts() {
            @Override public void driverNear(UUID account, int minutes) { rungTooSoon.add("near"); }
            @Override public void driverArrived(UUID account) { rungTooSoon.add("arrived"); }
        });
        rides.presence(driver.token, client, true, asClient.pickup());
        rides.useClientAlerts(null);
        assertEquals(List.of(), rungTooSoon);
        assertEquals(0, jdbc.queryForObject("SELECT COUNT(*) FROM ride_reservation WHERE gate_hash=? AND id=? AND near_alert_at IS NOT NULL", Integer.class,
                gate, ride.reservationId().toString()), "the alert is kept for after the payment");
        // K36: the client follows the driver coming; the driver's own view carries no position; both find the ride again.
        var followed = rides.ride(rider.token, client, ride.reservationId());
        assertEquals(centre, followed.driverPosition());
        assertNotNull(followed.driverPositionAt());
        assertNull(rides.ride(driver.token, client, ride.reservationId()).driverPosition());
        assertEquals(quote.route(), followed.route(), "the client keeps seeing his trip in blue, without a new maps call");
        assertNull(followed.driver(), "no driver card before payment");
        assertEquals(ride.reservationId(), rides.activeRide(rider.token, client).reservationId());
        assertTrue(rides.pastRides(rider.token, client).stream().noneMatch(p -> p.reservationId().equals(ride.reservationId())),
                "a ride in progress is not history yet");
        assertEquals("driver", rides.activeRide(driver.token, client).viewerRole());
        assertNull(rides.activeRide(agent.token, client), "nothing in progress for a third account");
        clock.advance(61);
        assertNull(rides.ride(rider.token, client, ride.reservationId()).driverPosition(), "a position older than a minute is not shown");
        rides.presence(driver.token, client, true, centre);

        // One active ride per car: a second quote finds no free car.
        var second = quotes.create(rider.token, client, UUID.randomUUID(), com.waka.mobility.quote.PersistentQuoteService.Mode.VIP, 1, centre, there);
        assertFalse(rides.search(rider.token, client, UUID.randomUUID(), second.quoteId()).proposalPending());
        assertEquals(com.waka.mobility.ride.RideException.Code.NOT_PAID,
                code.apply(() -> rides.driverAction(driver.token, client, ride.reservationId(), "arrive", null)));
        jdbc.update("UPDATE ride_reservation SET state='confirmed' WHERE gate_hash=? AND id=?", gate, ride.reservationId().toString());

        // Founder, 9 December 2026: the client set the base point; either may propose another (500 m at most), the other answers.
        UUID rid = ride.reservationId();
        var nearPharmacy = new com.waka.geo.GeoPoint(new java.math.BigDecimal("3.850"), new java.math.BigDecimal("11.502"));
        var mainRoad = new com.waka.geo.GeoPoint(new java.math.BigDecimal("3.848"), new java.math.BigDecimal("11.504"));
        var farAway = new com.waka.geo.GeoPoint(new java.math.BigDecimal("3.856"), new java.math.BigDecimal("11.502"));
        assertEquals(centre, rides.ride(driver.token, client, rid).pickup(), "first the point the client ordered from");
        var proposedByClient = rides.proposeMeetingPoint(rider.token, client, rid, nearPharmacy);
        assertEquals("client", proposedByClient.meetingProposal().by());
        assertEquals(centre, proposedByClient.pickup(), "nothing moves before the driver answers");
        assertEquals(nearPharmacy, rides.ride(driver.token, client, rid).meetingProposal().point(), "the driver sees the proposal");
        assertEquals(com.waka.mobility.ride.RideException.Code.NO_PROPOSAL,
                code.apply(() -> rides.answerMeetingPoint(rider.token, client, rid, true, nearPharmacy)), "nobody accepts his own proposal");
        assertEquals(com.waka.mobility.ride.RideException.Code.PROPOSAL_CHANGED,
                code.apply(() -> rides.answerMeetingPoint(driver.token, client, rid, true, mainRoad)), "only the point he saw");
        assertEquals(com.waka.mobility.ride.RideException.Code.NOT_FOUND,
                code.apply(() -> rides.proposeMeetingPoint(agent.token, client, rid, nearPharmacy)), "a third account sees nothing");
        var agreed = rides.answerMeetingPoint(driver.token, client, rid, true, nearPharmacy);
        assertEquals(nearPharmacy, agreed.pickup());
        assertNull(agreed.meetingProposal());
        assertEquals(nearPharmacy, rides.ride(rider.token, client, rid).pickup(), "both now go to the new point");
        assertEquals(com.waka.mobility.ride.RideException.Code.MEETING_TOO_FAR,
                code.apply(() -> rides.proposeMeetingPoint(driver.token, client, rid, farAway)), "900 m from the order: refused");
        assertEquals("driver", rides.proposeMeetingPoint(driver.token, client, rid, mainRoad).meetingProposal().by());
        var refused = rides.answerMeetingPoint(rider.token, client, rid, false, mainRoad);
        assertEquals(nearPharmacy, refused.pickup(), "refused, the agreed point stays");
        assertNull(refused.meetingProposal());
        assertNotNull(jdbc.queryForObject("SELECT meeting_cipher FROM ride_reservation WHERE gate_hash=? AND id=?", byte[].class, gate, rid.toString()));
        assertFalse(new String(jdbc.queryForObject("SELECT meeting_cipher FROM ride_reservation WHERE gate_hash=? AND id=?", byte[].class,
                gate, rid.toString()), java.nio.charset.StandardCharsets.ISO_8859_1).contains("3.85"), "the point is stored encrypted");
        // At most six proposals on a ride: the same one twice counts once, then the seventh is refused.
        rides.proposeMeetingPoint(driver.token, client, rid, mainRoad);
        rides.proposeMeetingPoint(driver.token, client, rid, mainRoad);
        rides.proposeMeetingPoint(rider.token, client, rid, centre);
        rides.proposeMeetingPoint(driver.token, client, rid, mainRoad);
        rides.proposeMeetingPoint(rider.token, client, rid, nearPharmacy);
        assertEquals(com.waka.mobility.ride.RideException.Code.TOO_MANY_CHANGES,
                code.apply(() -> rides.proposeMeetingPoint(driver.token, client, rid, mainRoad)));
        rides.answerMeetingPoint(driver.token, client, rid, false, nearPharmacy);

        // Founder, 9 December 2026: messages inside the app between the two, never a phone number, a link or an e-mail;
        // photos to show where one stands, without their metadata.
        byte[] e3 = new byte[32], m3 = new byte[32], e4 = new byte[32], m4 = new byte[32];
        for (byte[] k : new byte[][] { e3, m3, e4, m4 }) random.nextBytes(k);
        var chat = new com.waka.identity.files.RideChatService(sessions, jdbc,
                new PrivateFileStore(java.nio.file.Files.createDirectories(storage.resolve("messages-courses")), e3, m3, "test-key", random),
                new com.waka.identity.profile.ProfileCrypto(e4, m4, "test-key", random));
        java.util.function.Function<Runnable, com.waka.identity.files.FileException.Code> chatRefused = action -> {
            try { action.run(); return null; } catch (com.waka.identity.files.FileException e) { return e.code(); }
        };
        var blocked = com.waka.identity.files.FileException.Code.CONTACT_BLOCKED;
        var hello = chat.send(rider.token, client, rid, UUID.randomUUID(), "Je suis devant la pharmacie");
        assertEquals("client", hello.by());
        UUID sameKey = UUID.randomUUID();
        var coming = chat.send(driver.token, client, rid, sameKey, "J'arrive");
        assertEquals(coming.messageId(), chat.send(driver.token, client, rid, sameKey, "J'arrive").messageId(), "the same key, the same message once");
        assertEquals(com.waka.identity.files.FileException.Code.IDEMPOTENCY_KEY_REUSED,
                chatRefused.apply(() -> chat.send(driver.token, client, rid, sameKey, "Je suis là dans deux minutes")));
        for (String contact : List.of("Appelle-moi au 6 90 12 34 56", "+237 690-123-456", "mon numéro : 69O.12.34.56",
                "\uFF16\uFF19\uFF10\uFF11\uFF12\uFF13\uFF14\uFF15\uFF16", "écris à paul.etoa@exemple.cm", "paul arobase exemple point cm",
                "https://exemple.cm/ma-position", "regarde www.exemple.com", "wa.me/237690123456", "exemple . com")) {
            assertEquals(blocked, chatRefused.apply(() -> chat.send(rider.token, client, rid, UUID.randomUUID(), contact)), contact);
        }
        assertEquals(com.waka.identity.files.FileException.Code.INVALID_REQUEST,
                chatRefused.apply(() -> chat.send(rider.token, client, rid, UUID.randomUUID(), "x".repeat(301))), "300 characters at most");
        assertEquals("text", chat.send(rider.token, client, rid, UUID.randomUUID(), "Le prix est 2 000 F, j'arrive dans 5 minutes au 3e carrefour").kind(),
                "prices and short numbers pass");
        assertEquals(com.waka.identity.files.FileException.Code.NOT_FOUND, chatRefused.apply(() -> chat.messages(agent.token, client, rid)),
                "a third account reads nothing");
        assertEquals(com.waka.identity.files.FileException.Code.NOT_FOUND,
                chatRefused.apply(() -> chat.send(agent.token, client, rid, UUID.randomUUID(), "Bonjour")));
        var listed = chat.messages(driver.token, client, rid);
        assertEquals(List.of("Je suis devant la pharmacie", "J'arrive", "Le prix est 2 000 F, j'arrive dans 5 minutes au 3e carrefour"),
                listed.stream().map(com.waka.identity.files.RideChatService.MessageView::text).toList());
        assertFalse(listed.getFirst().mine());
        assertTrue(listed.get(1).mine());
        assertEquals(2, rides.ride(driver.token, client, rid).messagesFromOther());
        assertEquals(1, rides.ride(rider.token, client, rid).messagesFromOther());
        assertFalse(new String(jdbc.queryForObject("SELECT text_cipher FROM ride_message WHERE gate_hash=? AND id=?", byte[].class, gate,
                hello.messageId().toString()), java.nio.charset.StandardCharsets.ISO_8859_1).contains("pharmacie"), "texts are stored encrypted");
        UUID photoKey = UUID.randomUUID();
        var photo = chat.sendPhoto(rider.token, client, rid, photoKey, "image/jpeg", withPosition(jpeg));
        assertEquals(photo.messageId(), chat.sendPhoto(rider.token, client, rid, photoKey, "image/jpeg", withPosition(jpeg)).messageId(),
                "a resent photo is recorded once");
        assertEquals(com.waka.identity.files.FileException.Code.IDEMPOTENCY_KEY_REUSED, chatRefused.apply(() -> chat.sendPhoto(rider.token,
                client, rid, photoKey, "image/jpeg", "pas une image".getBytes(java.nio.charset.StandardCharsets.US_ASCII))),
                "the same key with other bytes is refused before any decoding (no INVALID_FILE)");
        assertEquals(com.waka.identity.files.FileException.Code.INVALID_REQUEST,
                chatRefused.apply(() -> chat.send(rider.token, client, rid, UUID.randomUUID(), "‮etoa luap")), "no direction override");
        assertEquals("photo", photo.kind());
        assertNull(photo.text());
        byte[] seen = chat.photo(driver.token, client, rid, photo.messageId()).jpeg();
        assertEquals((byte) 0xFF, seen[0]);
        assertFalse(new String(seen, java.nio.charset.StandardCharsets.ISO_8859_1).contains("Exif"), "re-encoded: no metadata, no GPS position");
        assertEquals(com.waka.identity.files.FileException.Code.NOT_FOUND, chatRefused.apply(() -> chat.photo(agent.token, client, rid, photo.messageId())));
        assertEquals(com.waka.identity.files.FileException.Code.INVALID_FILE, chatRefused.apply(() -> chat.sendPhoto(rider.token, client, rid,
                UUID.randomUUID(), "image/jpeg", "<script>alert(1)</script>".getBytes(java.nio.charset.StandardCharsets.US_ASCII))),
                "only a real image is accepted");
        // Twelve a minute at most for one sender (three so far): the thirteenth waits.
        for (int i = 0; i < 9; i++) chat.send(rider.token, client, rid, UUID.randomUUID(), "Je suis là");
        assertEquals(com.waka.identity.files.FileException.Code.TOO_MANY_ATTEMPTS,
                chatRefused.apply(() -> chat.send(rider.token, client, rid, UUID.randomUUID(), "Je suis là")));
        clock.advance(61);
        rides.presence(driver.token, client, true, centre);

        // Paid: the client sees who to look for (car, colour, plate), the driver never gets such a card.
        var card = rides.ride(rider.token, client, ride.reservationId()).driver();
        assertEquals("Marque Modele", card.vehicle());
        assertEquals("Bleu", card.color());
        assertNotNull(card.plate());
        assertNull(card.firstName(), "no profile service assembled in this test: no name rather than a guess");
        // Founder, 11 December 2026: a taxi driver's car wears the TAXI sign; a private driver's car does not.
        assertTrue(card.taxi(), "a taxi file");
        jdbc.update("UPDATE driver_application SET requested_category='private' WHERE gate_hash=? AND account_id=?", gate, driver.account.toString());
        assertFalse(rides.ride(rider.token, client, ride.reservationId()).driver().taxi(), "a private file: no sign");
        jdbc.update("UPDATE driver_application SET requested_category='taxi' WHERE gate_hash=? AND account_id=?", gate, driver.account.toString());
        // Founder, 11 December 2026: the condition of the car, only once an examiner validated it, only for this car.
        assertNull(card.vehicleCondition(), "nothing declared: no condition");
        String carKey = current.applications.vehicleKeyOf(driver.account, car("holder", card.plate()));
        jdbc.update("INSERT INTO vehicle_condition (gate_hash,id,account_id,level,state,pending_marker,declared_at) VALUES (?,?,?,3,'pending',1,?)",
                gate, UUID.randomUUID().toString(), driver.account.toString(), java.time.LocalDateTime.ofInstant(clock.instant(), ZoneOffset.UTC));
        assertNull(rides.ride(rider.token, client, ride.reservationId()).driver().vehicleCondition(), "a level waiting is never shown");
        jdbc.update("INSERT INTO vehicle_condition (gate_hash,id,account_id,level,state,declared_at,decided_at,decided_by,decision_key,vehicle_key) "
                + "VALUES (?,?,?,2,'validated',?,?,?,?,?)", gate, UUID.randomUUID().toString(), driver.account.toString(),
                java.time.LocalDateTime.ofInstant(clock.instant(), ZoneOffset.UTC), java.time.LocalDateTime.ofInstant(clock.instant(), ZoneOffset.UTC),
                agent.account.toString(), UUID.randomUUID().toString(), "f".repeat(64));
        assertNull(rides.ride(rider.token, client, ride.reservationId()).driver().vehicleCondition(), "validated for another car: not shown");
        jdbc.update("UPDATE vehicle_condition SET vehicle_key=? WHERE gate_hash=? AND state='validated'", carKey, gate);
        assertEquals(2, rides.ride(rider.token, client, ride.reservationId()).driver().vehicleCondition(), "the validated level of this car");
        assertEquals(1080, rides.ride(driver.token, client, ride.reservationId()).driverXaf(), "it changes nothing in the driver's share");
        assertNull(rides.ride(driver.token, client, ride.reservationId()).driver());
        assertNull(rides.ride(rider.token, client, ride.reservationId()).clientFirstName(), "the client never gets his own name back");
        // Founder, 15 December 2026 (« Comme Google Maps », « Sonnerie + notification »): the client sees the time left, and is
        // told once two minutes before, then when the driver is there; the driver's screen never gets these.
        var told = new java.util.ArrayList<String>();
        rides.useClientAlerts(new com.waka.notifications.ClientAlerts() {
            @Override public void driverNear(UUID account, int minutes) { told.add("near " + minutes + " " + account.equals(rider.account)); }
            @Override public void driverArrived(UUID account) { told.add("arrived " + account.equals(rider.account)); }
        });
        jdbc.update("UPDATE ride_reservation SET near_alert_at=NULL WHERE gate_hash=? AND id=?", gate, ride.reservationId().toString());
        var meetingPoint = rides.ride(rider.token, client, ride.reservationId()).pickup();
        java.util.function.DoubleFunction<com.waka.geo.GeoPoint> south = metres -> new com.waka.geo.GeoPoint(
                meetingPoint.latitude().subtract(java.math.BigDecimal.valueOf(metres / 111_000)).setScale(6, java.math.RoundingMode.HALF_UP), meetingPoint.longitude());
        rides.presence(driver.token, client, true, south.apply(1_500));
        int far = rides.ride(rider.token, client, ride.reservationId()).etaSeconds();
        assertTrue(far > 120, "1.5 km away: several minutes, " + far);
        assertNull(rides.ride(driver.token, client, ride.reservationId()).etaSeconds(), "the driver gets no such time");
        // Founder, 17 December 2026: the yellow line from the car to the client, for this client only, until the car is there.
        String way = rides.driverWay(rider.token, client, ride.reservationId()).path();
        assertEquals(way, com.waka.geo.MapScreen.showing(com.waka.geo.MapProvider.GOOGLE, () -> rides.driverWay(rider.token, client, ride.reservationId()).path()),
                "drawn again for a Google screen, by the same lines here");
        assertTrue(com.waka.geo.Polylines.metresTo(way, south.apply(1_500)) < 20 && com.waka.geo.Polylines.metresTo(way, meetingPoint) < 20, "from the car to the meeting point");
        // Final review of 20 December 2026 (plan, point 2): the drivers on Google's map, an older app (no X-Ouimoon-Carte)
        // gets the way drawn by our engine and Google is never asked for it; a screen showing Google gets Google's.
        var googleAsked = new java.util.concurrent.atomic.AtomicInteger();
        var oursAsked = new java.util.concurrent.atomic.AtomicInteger();
        java.util.function.Function<com.waka.geo.GeoPoint, com.waka.geo.GeoPoint> east = point -> new com.waka.geo.GeoPoint(point.latitude(),
                point.longitude().add(new java.math.BigDecimal("0.05")));
        com.waka.geo.RoadProvider googleRoads = new com.waka.geo.RoadProvider() {
            @Override public java.math.BigDecimal roadDistanceMetres(com.waka.geo.GeoPoint from, com.waka.geo.GeoPoint to) { return java.math.BigDecimal.valueOf(2_000); }
            @Override public Integer pickupSeconds(com.waka.geo.GeoPoint from, com.waka.geo.GeoPoint to) { return 300; }
            @Override public String encodedPath(List<com.waka.geo.GeoPoint> stops) {
                googleAsked.incrementAndGet();
                return com.waka.geo.Polylines.encode(List.of(stops.getFirst(), east.apply(stops.getFirst()), stops.getLast()));
            }
        };
        com.waka.geo.RoadProvider ourRoads = new com.waka.geo.RoadProvider() {
            @Override public java.math.BigDecimal roadDistanceMetres(com.waka.geo.GeoPoint from, com.waka.geo.GeoPoint to) { return java.math.BigDecimal.valueOf(2_000); }
            @Override public Integer pickupSeconds(com.waka.geo.GeoPoint from, com.waka.geo.GeoPoint to) { return 300; }
            @Override public String encodedPath(List<com.waka.geo.GeoPoint> stops) { oursAsked.incrementAndGet(); return com.waka.geo.Polylines.encode(stops); }
        };
        var maps = new com.waka.geo.MapsRouter(audience -> com.waka.geo.MapProvider.GOOGLE, googleRoads, ourRoads, () -> true);
        var drawnForTheScreen = new com.waka.mobility.ride.PersistentRideService(sessions, jdbc, current.applications, quotes, fares,
                (from, to) -> 300, maps.drawingForTheScreen(), new com.waka.identity.profile.ProfileCrypto(e2, m2, "test-key", random), clock);
        String oursWay = drawnForTheScreen.driverWay(rider.token, client, ride.reservationId()).path();
        assertEquals(0, googleAsked.get(), "an older app never makes Google draw");
        assertEquals(1, oursAsked.get());
        assertTrue(com.waka.geo.Polylines.metresTo(oursWay, east.apply(south.apply(1_500))) > 1_000, "our engine's line");
        String googleWay = com.waka.geo.MapScreen.showing(com.waka.geo.MapProvider.GOOGLE,
                () -> drawnForTheScreen.driverWay(rider.token, client, ride.reservationId()).path());
        assertEquals(1, googleAsked.get());
        assertTrue(com.waka.geo.Polylines.metresTo(googleWay, east.apply(south.apply(1_500))) < 20, "Google's, on Google's map only");
        assertEquals(oursWay, drawnForTheScreen.driverWay(rider.token, client, ride.reservationId()).path(), "ours again for our map");
        assertEquals(1, googleAsked.get(), "the two maps' lines are kept apart");
        assertEquals(com.waka.mobility.ride.RideException.Code.NOT_FOUND, code.apply(() -> rides.driverWay(driver.token, client, ride.reservationId())));
        assertEquals(com.waka.mobility.ride.RideException.Code.NOT_FOUND, code.apply(() -> rides.driverWay(agent.token, client, ride.reservationId())), "nobody else");
        assertEquals(List.of(), told, "too far to ring");
        rides.presence(driver.token, client, true, south.apply(350));
        assertTrue(rides.ride(rider.token, client, ride.reservationId()).etaSeconds() <= 120);
        rides.presence(driver.token, client, true, south.apply(200));
        assertEquals(1, told.size(), "told once, however often the position comes: " + told);
        assertTrue(told.getFirst().matches("near [12] true"), told.toString());
        rides.driverAction(driver.token, client, ride.reservationId(), "arrive", null);
        rides.driverAction(driver.token, client, ride.reservationId(), "arrive", null);
        assertEquals(List.of("arrived true"), told.subList(1, told.size()), "told once that he is there");
        assertEquals(0, rides.ride(rider.token, client, ride.reservationId()).etaSeconds());
        assertNull(rides.driverWay(rider.token, client, ride.reservationId()).path(), "he is there: no way left");
        rides.useClientAlerts(null);
        assertEquals(com.waka.mobility.ride.RideException.Code.MEETING_CLOSED,
                code.apply(() -> rides.proposeMeetingPoint(rider.token, client, ride.reservationId(), centre)), "the driver is there: the point no longer moves");
        assertEquals(com.waka.mobility.ride.RideException.Code.TOO_EARLY,
                code.apply(() -> rides.driverAction(driver.token, client, ride.reservationId(), "client_absent", null)), "five minutes of waiting first");
        String wrong = boardingCode.equals("000000") ? "000001" : "000000";
        assertEquals(com.waka.mobility.ride.RideException.Code.WRONG_CODE,
                code.apply(() -> rides.driverAction(driver.token, client, ride.reservationId(), "board", wrong)));
        assertEquals("boarded", rides.driverAction(driver.token, client, ride.reservationId(), "board", boardingCode).state());
        assertEquals(com.waka.mobility.ride.RideException.Code.ALREADY_BOARDED,
                code.apply(() -> rides.cancelByClient(rider.token, client, ride.reservationId())));
        // Founder, 15 December 2026: on board, the client still follows the car, with the time left to the drop-off.
        rides.presence(driver.token, client, true, south.apply(100));
        var onBoard = rides.ride(rider.token, client, ride.reservationId());
        assertNotNull(onBoard.driverPosition());
        assertTrue(onBoard.etaSeconds() > 0);
        assertNull(rides.ride(driver.token, client, ride.reservationId()).driverPosition(), "the driver gets no position");
        var finished = rides.driverAction(driver.token, client, ride.reservationId(), "finish", null);
        assertEquals("finished", finished.state());
        // Thirty minutes after the ride (founder, 30 December 2026) nobody writes any more; before, see AfterRideContactMySqlVerificationTest.
        jdbc.update("UPDATE ride_reservation SET ended_at=ended_at - INTERVAL 30 MINUTE WHERE gate_hash=? AND id=?", gate, rid.toString());
        assertEquals(com.waka.identity.files.FileException.Code.NOT_EDITABLE,
                chatRefused.apply(() -> chat.send(rider.token, client, rid, UUID.randomUUID(), "Merci")), "the thirty minutes are over: no more messages");
        assertEquals(List.of(), chat.messages(rider.token, client, rid), "nor anything left to read (founder, 31 December 2026)");
        jdbc.update("UPDATE ride_reservation SET ended_at=ended_at + INTERVAL 30 MINUTE WHERE gate_hash=? AND id=?", gate, rid.toString());
        assertEquals(13, chat.messages(rider.token, client, rid).size(), "readable by the two during these thirty minutes");

        // « Écran de lecture » (founder, 9 December 2026): support reads them only through a report on this ride, and every
        // reading is in the audit journal.
        byte[] e5 = new byte[32], m5 = new byte[32];
        random.nextBytes(e5); random.nextBytes(m5);
        var incidents = new com.waka.mobility.incident.PersistentIncidentService(sessions, admin, jdbc,
                new com.waka.identity.profile.ProfileCrypto(e5, m5, "test-key", random), clock);
        var report = incidents.report(rider.token, client, UUID.randomUUID(), "ride", rid, "behaviour",
                "Le chauffeur m'a demandé de payer en espèces.", null);
        var review = new com.waka.identity.files.RideChatReview(admin, jdbc, chat, new com.waka.identity.files.RideCallService(sessions, jdbc,
                new PrivateFileStore(java.nio.file.Files.createDirectories(storage.resolve("appels")), e3, m3, "test-key", random), null, clock));
        java.util.function.Function<Runnable, AdminException.Code> reviewRefused = action -> {
            try { action.run(); return null; } catch (AdminException e) { return e.code(); }
        };
        assertEquals(AdminException.Code.NOT_AUTHORIZED, reviewRefused.apply(() -> review.messages(agent.token, client, adminToken,
                report.incidentId())), "admission alone does not read messages");
        jdbc.update("INSERT INTO admin_grant (gate_hash,id,account_id,admin_function,granted_at,granted_by,reason_code) VALUES (?,?,?,?,?,?,?)",
                gate, UUID.randomUUID().toString(), agent.account.toString(), "ASSISTANCE",
                java.time.LocalDateTime.ofInstant(clock.instant(), java.time.ZoneOffset.UTC), agent.account.toString(), "SUPPORT_TEAM");
        var read = review.messages(agent.token, client, adminToken, report.incidentId());
        assertEquals(13, read.size());
        assertEquals("Je suis devant la pharmacie", read.getFirst().text());
        assertEquals("client", read.getFirst().by());
        assertEquals("photo", read.stream().filter(m -> m.messageId().equals(photo.messageId())).findFirst().orElseThrow().kind());
        assertEquals((byte) 0xFF, review.photo(agent.token, client, adminToken, report.incidentId(), photo.messageId()).jpeg()[0]);
        assertEquals(AdminException.Code.NOT_FOUND, reviewRefused.apply(() -> review.photo(agent.token, client, adminToken,
                report.incidentId(), hello.messageId())), "a text has no photo");
        assertEquals(AdminException.Code.NOT_FOUND, reviewRefused.apply(() -> review.messages(agent.token, client, adminToken,
                UUID.randomUUID())), "no report, no reading");
        assertEquals(2, jdbc.queryForObject("SELECT COUNT(*) FROM audit_event WHERE event_type IN ('RIDE_CHAT_READ','RIDE_CHAT_PHOTO_READ') "
                + "AND outcome='READ' AND actor_ref=? AND object_ref=?", Integer.class, agent.account.toString(), report.incidentId().toString()),
                "the list and the photo, each written to the journal");
        // The voice calls of that ride (founder, 31 December 2026), by the same door: who, when, how long.
        jdbc.update("INSERT INTO ride_call (gate_hash,id,reservation_id,caller_role,request_mac,created_at,answered_at,ended_at,outcome,erase_after) "
                + "VALUES (?,?,?,'driver',?,'2026-01-01 10:00:00','2026-01-01 10:00:09','2026-01-01 10:00:51','hung_up','2099-01-01')",
                gate, UUID.randomUUID().toString(), rid.toString(), "a".repeat(64));
        var heard = review.calls(agent.token, client, adminToken, report.incidentId());
        assertEquals(1, heard.size());
        assertEquals("driver hung_up 42", heard.getFirst().by() + " " + heard.getFirst().outcome() + " " + heard.getFirst().seconds());
        assertEquals(AdminException.Code.NOT_FOUND, reviewRefused.apply(() -> review.calls(agent.token, client, adminToken, UUID.randomUUID())));
        assertEquals("DENIED 1,READ 1", jdbc.queryForObject("SELECT GROUP_CONCAT(t ORDER BY t) FROM (SELECT CONCAT(outcome,' ',COUNT(*)) t FROM audit_event "
                + "WHERE event_type='RIDE_CALLS_READ' AND actor_ref=? GROUP BY outcome) x", String.class, agent.account.toString()));
        assertEquals(2, jdbc.queryForObject("SELECT COUNT(*) FROM audit_event WHERE event_type IN ('RIDE_CHAT_READ','RIDE_CHAT_PHOTO_READ') "
                + "AND outcome='DENIED' AND actor_ref=?", Integer.class, agent.account.toString()),
                "a refused attempt is written too: numbers tried one by one show in the journal");
        jdbc.update("UPDATE incident SET state='decided', decision_final=1 WHERE gate_hash=? AND id=?", gate, report.incidentId().toString());
        assertEquals(AdminException.Code.NOT_FOUND, reviewRefused.apply(() -> review.messages(agent.token, client, adminToken,
                report.incidentId())), "a report closed for good no longer opens the messages");
        assertEquals(AdminException.Code.NOT_FOUND, reviewRefused.apply(() -> review.calls(agent.token, client, adminToken,
                report.incidentId())), "nor the calls");

        assertEquals(0, chat.sweep(clock.instant(), 500));
        assertEquals(13, chat.sweep(clock.instant().plus(java.time.Duration.ofDays(91)), 500), "erased after 90 days");
        assertEquals(com.waka.identity.files.FileException.Code.NOT_FOUND, chatRefused.apply(() -> chat.photo(rider.token, client, rid, photo.messageId())));
        assertEquals(1080, finished.driverXaf());
        assertNull(rides.activeRide(rider.token, client), "a finished ride is no longer in progress");
        var history = rides.pastRides(rider.token, client);
        assertEquals(ride.reservationId(), history.getFirst().reservationId(), "the finished ride heads the client's history");
        assertEquals("finished", history.getFirst().state());
        assertEquals(1200, history.getFirst().priceXaf());
        assertEquals(there, history.getFirst().dropoff());
        assertTrue(rides.pastRides(driver.token, client).isEmpty(), "the history lists rides as client only");

        // The car is free again; a client cancellation before boarding is fully refunded (R08).
        var third = quotes.create(rider.token, client, UUID.randomUUID(), com.waka.mobility.quote.PersistentQuoteService.Mode.VIP, 1, centre, there);
        var s3 = rides.search(rider.token, client, UUID.randomUUID(), third.quoteId());
        assertTrue(s3.proposalPending());
        var p3 = rides.proposals(driver.token, client).getFirst();
        var r3 = rides.respond(driver.token, client, p3.proposalId(), true);
        assertEquals(7500, rides.ride(rider.token, client, r3.reservationId()).priceXaf(), "VIP at 600 F a seat");
        jdbc.update("UPDATE ride_reservation SET state='confirmed' WHERE gate_hash=? AND id=?", gate, r3.reservationId().toString());
        // Security audit of 3 December 2026: ten wrong codes lock boarding, so the six digits cannot be tried one by one.
        String code3 = rides.readSearch(rider.token, client, s3.searchId()).ride().boardingCode();
        String wrong3 = code3.equals("000000") ? "000001" : "000000";
        for (int i = 0; i < 10; i++) {
            assertEquals(com.waka.mobility.ride.RideException.Code.WRONG_CODE,
                    code.apply(() -> rides.driverAction(driver.token, client, r3.reservationId(), "board", wrong3)));
        }
        assertEquals(com.waka.mobility.ride.RideException.Code.BOARDING_LOCKED,
                code.apply(() -> rides.driverAction(driver.token, client, r3.reservationId(), "board", code3)), "even the right code, once locked");
        var cancelled = rides.cancelByClient(rider.token, client, r3.reservationId());
        assertEquals("cancelled_by_client", cancelled.state());
        assertEquals(7500L, cancelled.refundXaf());
        assertEquals(com.waka.mobility.ride.RideException.Code.NOT_FOUND,
                code.apply(() -> rides.ride(agent.token, client, r3.reservationId())), "only its two parties see a ride");
    }

    /** Simulation of 5 December 2026 (E10): an app that reloads finds its search in progress again. */
    @Test void theCurrentSearchIsTheClientsOwnUntilItIsCancelledExpiresOrMatched() {
        Login driver = login(candidatePhone);
        UUID app = readyFile(current, driver, "taxi", "holder", "LT 21-CD", false);
        clock.advance(61);
        Login agent = login(agentPhone);
        char[] adminToken = adminSession(agent);
        var detail = current.reviews.detail(agent.token, client, adminToken, app);
        var waivers = new ArrayList<AdmissionReviewService.Waiver>();
        for (String code : List.of("REGISTRATION_CERTIFICATE", "INSURANCE", "TECHNICAL_INSPECTION", "TRANSPORT_LICENCE", "PUBLIC_TRANSPORT_CARD")) {
            waivers.add(new AdmissionReviewService.Waiver(code, "TO_PROVIDE_AFTER_START"));
        }
        current.reviews.decide(agent.token, client, adminToken, app, UUID.randomUUID(), detail.application().version(), "approve",
                "ALL_CONDITIONS_MET", null, allPhotos(detail, "acceptable"), allDocuments(detail, "acceptable"), waivers);
        clock.advance(61);
        Login rider = login(thirdPhone);
        SecureRandom random = new SecureRandom();
        byte[] e1 = new byte[32], m1 = new byte[32], e2 = new byte[32], m2 = new byte[32];
        for (byte[] k : new byte[][] { e1, m1, e2, m2 }) random.nextBytes(k);
        var fares = new com.waka.pricing.infrastructure.JdbcFareScheduleRepository(jdbc);
        var road = new com.waka.geo.RouteDistanceProvider() {
            @Override public java.math.BigDecimal roadDistanceMetres(com.waka.geo.GeoPoint a, com.waka.geo.GeoPoint b) { return new java.math.BigDecimal("7480"); }
            @Override public RoadRoute roadRoute(com.waka.geo.GeoPoint a, com.waka.geo.GeoPoint b) {
                return new RoadRoute(roadDistanceMetres(a, b), com.waka.geo.Polylines.encode(java.util.List.of(a, b)));
            }
        };
        var quotes = new com.waka.mobility.quote.PersistentQuoteService(sessions, jdbc, new com.waka.identity.profile.ProfileCrypto(e1, m1, "test-key", random),
                fares, "launch-v1", road, com.waka.geo.CircleServiceArea.LAUNCH, clock);
        java.util.concurrent.atomic.AtomicInteger pickup = new java.util.concurrent.atomic.AtomicInteger(900);
        var rides = new com.waka.mobility.ride.PersistentRideService(sessions, jdbc, current.applications, quotes, fares,
                (from, to) -> pickup.get(), new com.waka.identity.profile.ProfileCrypto(e2, m2, "test-key", random), clock);
        var centre = new com.waka.geo.GeoPoint(new java.math.BigDecimal("3.848"), new java.math.BigDecimal("11.502"));
        var there = new com.waka.geo.GeoPoint(new java.math.BigDecimal("3.87"), new java.math.BigDecimal("11.52"));
        java.util.function.Supplier<UUID> newSearch = () -> rides.search(rider.token, client, UUID.randomUUID(), quotes.create(rider.token, client,
                UUID.randomUUID(), com.waka.mobility.quote.PersistentQuoteService.Mode.SHARED, 1, centre, there).quoteId()).searchId();
        rides.presence(driver.token, client, true, centre);
        assertNull(rides.currentSearch(rider.token, client), "no search yet");

        // A search the only car is too far for: still searching, found again as GET /searches/{id} shows it.
        UUID first = newSearch.get();
        var found = rides.currentSearch(rider.token, client);
        assertEquals(first, found.searchId());
        assertEquals("searching", found.state());
        assertFalse(found.proposalPending());
        assertEquals(rides.readSearch(rider.token, client, first), rides.currentSearch(rider.token, client), "the same body as A10");
        assertNull(rides.currentSearch(agent.token, client), "never another client's search");
        assertNull(rides.currentSearch(driver.token, client));
        clock.advance(121);
        assertNull(rides.currentSearch(rider.token, client), "expired after its two minutes");
        assertEquals("expired", rides.readSearch(rider.token, client, first).state());

        UUID second = newSearch.get();
        assertEquals(second, rides.currentSearch(rider.token, client).searchId());
        rides.cancelSearch(rider.token, client, second);
        assertNull(rides.currentSearch(rider.token, client), "cancelled");

        // Reading the current search advances it as A10 does: the car comes closer, the proposal leaves on this read.
        rides.presence(driver.token, client, true, centre);
        UUID third = newSearch.get();
        assertTrue(rides.proposals(driver.token, client).isEmpty());
        pickup.set(420);
        // About 500 m nearer: a car that moved is timed again at once (cost audit: an unchanged one waits a minute).
        rides.presence(driver.token, client, true, new com.waka.geo.GeoPoint(new java.math.BigDecimal("3.8525"), new java.math.BigDecimal("11.502")));
        var advanced = rides.currentSearch(rider.token, client);
        assertEquals(third, advanced.searchId());
        assertTrue(advanced.proposalPending(), "the read sent the proposal");
        var proposal = rides.proposals(driver.token, client).getFirst();
        var ride = rides.respond(driver.token, client, proposal.proposalId(), true);
        assertNull(rides.currentSearch(rider.token, client), "matched: no search in progress any more");
        assertEquals(ride.reservationId(), rides.activeRide(rider.token, client).reservationId(), "the ride is found there");
        assertEquals("matched", rides.readSearch(rider.token, client, third).state());
        for (byte[] k : new byte[][] { e1, m1, e2, m2 }) Arrays.fill(k, (byte) 0);
    }

    /**
     * Load test of 15 December 2026: a search holds the session gate while it looks for cars, so it never waits for a
     * driver it cannot use. The only car is 20 km away (beyond the 15 km reach) and another transaction holds his file:
     * the search answers at once, without him, and he is proposed on the next read once he comes near.
     */
    @Test void aSearchNeverWaitsForADriverBeyondItsReach() throws Exception {
        Login driver = login(candidatePhone);
        UUID app = readyFile(current, driver, "taxi", "holder", "CE 15-DK", false);
        clock.advance(61);
        Login agent = login(agentPhone);
        char[] adminToken = adminSession(agent);
        var detail = current.reviews.detail(agent.token, client, adminToken, app);
        var waivers = new ArrayList<AdmissionReviewService.Waiver>();
        for (String code : List.of("REGISTRATION_CERTIFICATE", "INSURANCE", "TECHNICAL_INSPECTION", "TRANSPORT_LICENCE", "PUBLIC_TRANSPORT_CARD")) {
            waivers.add(new AdmissionReviewService.Waiver(code, "TO_PROVIDE_AFTER_START"));
        }
        current.reviews.decide(agent.token, client, adminToken, app, UUID.randomUUID(), detail.application().version(), "approve",
                "ALL_CONDITIONS_MET", null, allPhotos(detail, "acceptable"), allDocuments(detail, "acceptable"), waivers);
        clock.advance(61);
        Login rider = login(thirdPhone);
        SecureRandom random = new SecureRandom();
        byte[] e1 = new byte[32], m1 = new byte[32], e2 = new byte[32], m2 = new byte[32];
        for (byte[] k : new byte[][] { e1, m1, e2, m2 }) random.nextBytes(k);
        var fares = new com.waka.pricing.infrastructure.JdbcFareScheduleRepository(jdbc);
        var quotes = new com.waka.mobility.quote.PersistentQuoteService(sessions, jdbc, new com.waka.identity.profile.ProfileCrypto(e1, m1, "test-key", random),
                fares, "launch-v1", (a, b) -> new java.math.BigDecimal("7480"), com.waka.geo.CircleServiceArea.LAUNCH, clock);
        var rides = new com.waka.mobility.ride.PersistentRideService(sessions, jdbc, current.applications, quotes, fares,
                (from, to) -> 420, new com.waka.identity.profile.ProfileCrypto(e2, m2, "test-key", random), clock);
        var north = new com.waka.geo.GeoPoint(new java.math.BigDecimal("3.900"), new java.math.BigDecimal("11.502"));
        var south = new com.waka.geo.GeoPoint(new java.math.BigDecimal("3.720"), new java.math.BigDecimal("11.502"));
        var centre = new com.waka.geo.GeoPoint(new java.math.BigDecimal("3.848"), new java.math.BigDecimal("11.502"));
        assertTrue(com.waka.geo.CircleServiceArea.metres(north, south) > 15_000, "the car is beyond the 15 km reach");
        rides.presence(driver.token, client, true, north);
        UUID quote = quotes.create(rider.token, client, UUID.randomUUID(), com.waka.mobility.quote.PersistentQuoteService.Mode.SHARED, 1, south, centre).quoteId();

        var locked = new java.util.concurrent.CountDownLatch(1);
        var release = new java.util.concurrent.CountDownLatch(1);
        Thread holder = new Thread(() -> new org.springframework.transaction.support.TransactionTemplate(manager).executeWithoutResult(status -> {
            jdbc.query("SELECT id FROM driver_application WHERE gate_hash=? AND account_id=? FOR UPDATE", (rs, n) -> rs.getString(1),
                    gate, driver.account().toString());
            locked.countDown();
            try { release.await(20, java.util.concurrent.TimeUnit.SECONDS); } catch (InterruptedException e) { Thread.currentThread().interrupt(); }
        }));
        holder.start();
        assertTrue(locked.await(10, java.util.concurrent.TimeUnit.SECONDS), "the far car's file is held by another transaction");
        UUID searchId;
        long started = System.nanoTime();
        try {
            searchId = rides.search(rider.token, client, UUID.randomUUID(), quote).searchId();
            assertEquals("searching", rides.readSearch(rider.token, client, searchId).state());
        } finally {
            release.countDown();
            holder.join(10_000);
        }
        long waited = (System.nanoTime() - started) / 1_000_000;
        assertTrue(waited < 2_500, "the search and its read never waited for the far car's file: " + waited + " ms");
        assertTrue(rides.proposals(driver.token, client).isEmpty(), "beyond 15 km: not proposed");

        // The same car, now about 600 m from the client: proposed on the next read, as before.
        rides.presence(driver.token, client, true, new com.waka.geo.GeoPoint(new java.math.BigDecimal("3.725"), new java.math.BigDecimal("11.502")));
        assertTrue(rides.readSearch(rider.token, client, searchId).proposalPending(), "the read sent the proposal");
        assertEquals(1, rides.proposals(driver.token, client).size());
        for (byte[] k : new byte[][] { e1, m1, e2, m2 }) Arrays.fill(k, (byte) 0);
    }

    @Test void sharedRidesByDirectionGroupClientsGoingHisWayWithinSeats() {
        Login driver = login(candidatePhone);
        UUID app = readyFile(current, driver, "taxi", "holder", "RS 33-EF", false);
        clock.advance(61);
        Login agent = login(agentPhone);
        char[] adminToken = adminSession(agent);
        var detail = current.reviews.detail(agent.token, client, adminToken, app);
        var waivers = new ArrayList<AdmissionReviewService.Waiver>();
        for (String c : List.of("REGISTRATION_CERTIFICATE", "INSURANCE", "TECHNICAL_INSPECTION", "TRANSPORT_LICENCE", "PUBLIC_TRANSPORT_CARD")) {
            waivers.add(new AdmissionReviewService.Waiver(c, "TO_PROVIDE_AFTER_START"));
        }
        current.reviews.decide(agent.token, client, adminToken, app, UUID.randomUUID(), detail.application().version(), "approve",
                "ALL_CONDITIONS_MET", null, allPhotos(detail, "acceptable"), allDocuments(detail, "acceptable"), waivers);
        clock.advance(61);
        Login rider = login(thirdPhone);
        SecureRandom random = new SecureRandom();
        byte[] e1 = new byte[32], m1 = new byte[32], e2 = new byte[32], m2 = new byte[32];
        for (byte[] k : new byte[][] { e1, m1, e2, m2 }) random.nextBytes(k);
        var quotes = new com.waka.mobility.quote.PersistentQuoteService(sessions, jdbc, new com.waka.identity.profile.ProfileCrypto(e1, m1, "test-key", random),
                new com.waka.pricing.infrastructure.JdbcFareScheduleRepository(jdbc), "launch-v1", (a, b) -> new java.math.BigDecimal("7480"),
                com.waka.geo.CircleServiceArea.LAUNCH, clock);
        // Every road leg takes 60 s (a client on the way adds 60 + 60 + 60 - 60 = 120 s of detour), except the client's
        // drop-off -> the driver's direction, set apart to test a trip leading away from it.
        var a = new com.waka.geo.GeoPoint(new java.math.BigDecimal("3.848"), new java.math.BigDecimal("11.502"));
        var b = new com.waka.geo.GeoPoint(new java.math.BigDecimal("3.87"), new java.math.BigDecimal("11.52"));
        var mvan = new com.waka.geo.GeoPoint(new java.math.BigDecimal("3.827"), new java.math.BigDecimal("11.515"));
        java.util.concurrent.atomic.AtomicInteger leg = new java.util.concurrent.atomic.AtomicInteger(60);
        java.util.concurrent.atomic.AtomicInteger away = new java.util.concurrent.atomic.AtomicInteger(60);
        var rides = new com.waka.mobility.ride.PersistentRideService(sessions, jdbc, current.applications, quotes,
                new com.waka.pricing.infrastructure.JdbcFareScheduleRepository(jdbc),
                (from, to) -> from.equals(b) && to.equals(mvan) ? away.get() : leg.get(),
                new com.waka.identity.profile.ProfileCrypto(e2, m2, "test-key", random), clock);
        java.util.function.Function<com.waka.mobility.quote.PersistentQuoteService.Mode, Boolean> offered = m -> {
            var q = quotes.create(rider.token, client, UUID.randomUUID(), m, 1, a, b);
            return rides.search(rider.token, client, UUID.randomUUID(), q.quoteId()).proposalPending();
        };

        var presence = rides.presence(driver.token, client, true, a, mvan);
        assertEquals(mvan, presence.destination());
        assertNotNull(presence.route(), "green: his own route, as soon as he gives a direction");
        assertNull(presence.plan(), "no client yet, no tour");
        assertTrue(presence.stops().isEmpty());
        assertNull(rides.presence(driver.token, client, true, a).route(), "no direction, no route");
        presence = rides.presence(driver.token, client, true, a, mvan);
        assertFalse(offered.apply(com.waka.mobility.quote.PersistentQuoteService.Mode.VIP), "with a direction: never a VIP");
        assertTrue(offered.apply(com.waka.mobility.quote.PersistentQuoteService.Mode.SHARED));
        var p1 = rides.proposals(driver.token, client).getFirst();
        assertEquals(120, p1.detourSeconds());
        // The clients' roads come from another service than the drivers': the trip is then drawn with the drivers' own.
        assertNull(p1.route(), "this quote kept no shape");
        rides.driverRoadsApart(true);
        assertNotNull(rides.proposals(driver.token, client).getFirst().route(), "blue: asked once, then kept");
        rides.driverRoadsApart(false);
        var shapes = rides.proposalPaths(driver.token, client, p1.proposalId());
        assertNotNull(shapes.normal(), "green: his own route to his direction");
        assertNotNull(shapes.client(), "blue: the client's trip");
        assertNotNull(shapes.combined(), "yellow: his route with this client");
        assertSame(shapes, rides.proposalPaths(driver.token, client, p1.proposalId()), "asked once, then reused");
        // Founder, 20 December 2026: the lines kept for one map are never given to a screen showing the other.
        assertNotSame(shapes, com.waka.geo.MapScreen.showing(com.waka.geo.MapProvider.GOOGLE, () -> rides.proposalPaths(driver.token, client, p1.proposalId())));
        assertEquals(com.waka.mobility.ride.RideException.Code.NOT_FOUND, assertThrows(com.waka.mobility.ride.RideException.class,
                () -> rides.proposalPaths(rider.token, client, p1.proposalId())).code(), "only the driver it was sent to");
        var r1 = rides.respond(driver.token, client, p1.proposalId(), true);
        assertTrue(offered.apply(com.waka.mobility.quote.PersistentQuoteService.Mode.SHARED), "a second stranger on the way, the car still has seats");
        var r2 = rides.respond(driver.token, client, rides.proposals(driver.token, client).getFirst().proposalId(), true);
        assertEquals(2, rides.driverRides(driver.token, client).size(), "two clients in the same car");
        // Yellow: his tour through both clients (each pickup before its drop-off), then his direction.
        presence = rides.presence(driver.token, client, true, a, mvan);
        assertEquals(4, presence.stops().size());
        assertNotNull(presence.plan());
        for (UUID ride : List.of(r1.reservationId(), r2.reservationId())) {
            var kinds = presence.stops().stream().filter(st -> st.reservationId().equals(ride)).map(st -> st.kind()).toList();
            assertEquals(List.of("pickup", "dropoff"), kinds);
        }
        away.set(400);
        assertFalse(offered.apply(com.waka.mobility.quote.PersistentQuoteService.Mode.SHARED),
                "a trip leaving him 400 s from his direction, against 60 s at the pickup, is not on his way");
        // Shown to him faint red, about 300 m precise, and he may still take it: a third client in the car.
        var red = rides.nearby(driver.token, client);
        assertEquals(1, red.size());
        assertEquals(0, new java.math.BigDecimal("3.849").compareTo(red.getFirst().pickup().latitude()), "rounded to about 300 m");
        var r3 = rides.take(driver.token, client, red.getFirst().searchId());
        assertEquals("awaiting_payment", r3.state());
        assertEquals(3, rides.driverRides(driver.token, client).size(), "three clients in the same car");
        assertTrue(rides.nearby(driver.token, client).isEmpty(), "taken: no longer shown");
        assertEquals(6, rides.presence(driver.token, client, true, a, mvan).stops().size(), "the yellow tour goes through all of them");
        rides.cancelByClient(rider.token, client, r3.reservationId());

        // Both rides end: no tour any more.
        rides.cancelByClient(rider.token, client, r1.reservationId());
        rides.cancelByClient(rider.token, client, r2.reservationId());
        assertTrue(rides.driverRides(driver.token, client).isEmpty());
        presence = rides.presence(driver.token, client, true, a, mvan);
        assertNull(presence.plan());
        assertTrue(presence.stops().isEmpty());
        // Revised R15: a client 290 s away, going his way, is offered even with a 350 s detour (shown, no longer capped).
        away.set(60);
        leg.set(290);
        assertTrue(offered.apply(com.waka.mobility.quote.PersistentQuoteService.Mode.SHARED));
        var far = rides.proposals(driver.token, client).getFirst();
        assertEquals(350, far.detourSeconds());
        rides.respond(driver.token, client, far.proposalId(), false);
        // A refusal is not final: not shown again at once, but a minute later he sees that client again and may take him.
        assertTrue(rides.proposals(driver.token, client).isEmpty());
        assertTrue(rides.nearby(driver.token, client).isEmpty(), "just refused: not shown again at once");
        clock.advance(61);
        rides.presence(driver.token, client, true, a, mvan);
        var back = rides.nearby(driver.token, client);
        assertEquals(1, back.size(), "a minute later, the client still searching is back");
        assertEquals("awaiting_payment", rides.take(driver.token, client, back.getFirst().searchId()).state(),
                "a second proposal to the same driver for the same search");
        rides.cancelByClient(rider.token, client, rides.driverRides(driver.token, client).getFirst().reservationId());

        // Without a direction the car is as in R13: one reservation, VIP possible.
        leg.set(60);
        rides.presence(driver.token, client, true, a);
        assertTrue(offered.apply(com.waka.mobility.quote.PersistentQuoteService.Mode.VIP));
        var vip = rides.proposals(driver.token, client).getFirst();
        assertEquals(0, vip.detourSeconds());
        // One search at a time: the client asking again ends his VIP search, whose proposal can no longer be accepted.
        offered.apply(com.waka.mobility.quote.PersistentQuoteService.Mode.SHARED);
        assertEquals(com.waka.mobility.ride.RideException.Code.PROPOSAL_EXPIRED, assertThrows(com.waka.mobility.ride.RideException.class,
                () -> rides.respond(driver.token, client, vip.proposalId(), true)).code());
        assertEquals(1, jdbc.queryForObject("SELECT COUNT(*) FROM ride_search WHERE client_account_id=? AND state='searching'",
                Integer.class, rider.account().toString()), "never two searches at once for one client");
    }

    @Test void privateDriverTrialStartsWithTheFirstRideThenAPaidPeriodFollowsIt() {
        Login driver = login(candidatePhone);
        UUID app = readyFile(current, driver, "private", "holder", "PR 22-CD", false);
        clock.advance(61);
        Login agent = login(agentPhone);
        char[] adminToken = adminSession(agent);
        var detail = current.reviews.detail(agent.token, client, adminToken, app);
        current.reviews.decide(agent.token, client, adminToken, app, UUID.randomUUID(), detail.application().version(), "approve",
                "ALL_CONDITIONS_MET", null, allPhotos(detail, "acceptable"), allDocuments(detail, "acceptable"),
                List.of(new AdmissionReviewService.Waiver("REGISTRATION_CERTIFICATE", "LATER"), new AdmissionReviewService.Waiver("INSURANCE", "LATER")));
        clock.advance(61);
        Login rider = login(thirdPhone);
        SecureRandom random = new SecureRandom();
        byte[][] keys = new byte[6][32];
        for (byte[] k : keys) random.nextBytes(k);
        var fares = new com.waka.pricing.infrastructure.JdbcFareScheduleRepository(jdbc);
        var quotes = new com.waka.mobility.quote.PersistentQuoteService(sessions, jdbc, new com.waka.identity.profile.ProfileCrypto(keys[0], keys[1], "test-key", random),
                fares, "launch-v1", (a, b) -> new java.math.BigDecimal("3000"), com.waka.geo.CircleServiceArea.LAUNCH, clock);
        var rides = new com.waka.mobility.ride.PersistentRideService(sessions, jdbc, current.applications, quotes, fares, (from, to) -> 300,
                new com.waka.identity.profile.ProfileCrypto(keys[2], keys[3], "test-key", random), clock);
        var subscriptions = new com.waka.drivers.SubscriptionService(sessions, jdbc, manager, current.applications,
                new com.waka.identity.profile.ProfileCrypto(keys[4], keys[5], "test-key", random), clock);
        var access = new com.waka.drivers.DriverAccessService(sessions, current.applications);
        var centre = new com.waka.geo.GeoPoint(new java.math.BigDecimal("3.848"), new java.math.BigDecimal("11.502"));
        var there = new com.waka.geo.GeoPoint(new java.math.BigDecimal("3.87"), new java.math.BigDecimal("11.52"));

        com.waka.controls.SubscriptionOn.since(jdbc, gate, clock.instant());
        assertEquals("provisional", access.access(driver.token, client).access());
        assertEquals(com.waka.drivers.SubscriptionException.Code.TRIAL_NOT_STARTED, assertThrows(com.waka.drivers.SubscriptionException.class,
                () -> subscriptions.purchase(driver.token, client, UUID.randomUUID())).code(), "R12: no purchase before the first service");
        rides.presence(driver.token, client, true, centre);
        var quote = quotes.create(rider.token, client, UUID.randomUUID(), com.waka.mobility.quote.PersistentQuoteService.Mode.SHARED, 1, centre, there);
        rides.search(rider.token, client, UUID.randomUUID(), quote.quoteId());
        var ride = rides.respond(driver.token, client, rides.proposals(driver.token, client).getFirst().proposalId(), true);
        jdbc.update("UPDATE ride_reservation SET state='confirmed' WHERE gate_hash=? AND id=?", gate, ride.reservationId().toString());
        String code = rides.ride(rider.token, client, ride.reservationId()).boardingCode();
        rides.driverAction(driver.token, client, ride.reservationId(), "board", code);
        rides.driverAction(driver.token, client, ride.reservationId(), "finish", null);
        var trial = access.access(driver.token, client);
        assertEquals("active", trial.access());
        assertEquals("trial", trial.basis());
        assertEquals("running", trial.trial());

        UUID key = UUID.randomUUID();
        var bought = subscriptions.purchase(driver.token, client, key);
        assertEquals("awaiting_payment", bought.state());
        assertEquals(3000, bought.priceXaf());
        assertEquals(bought.periodId(), subscriptions.purchase(driver.token, client, key).periodId(), "same key, same purchase");
        var paid = subscriptions.markPaid(bought.periodId());
        var trialEnd = jdbc.queryForObject("SELECT ends_at FROM driver_trial WHERE gate_hash=?", java.time.LocalDateTime.class, gate)
                .toInstant(java.time.ZoneOffset.UTC);
        assertEquals(trialEnd, paid.startsAt(), "a period bought during the trial starts when the trial ends");
        assertEquals(trialEnd.plus(Duration.ofDays(30)), paid.endsAt());
        assertEquals(paid.startsAt(), subscriptions.markPaid(bought.periodId()).startsAt(), "repeat changes nothing");

        clock.advance(Duration.ofDays(8).toSeconds());
        Login later = login(candidatePhone);
        var periodAccess = access.access(later.token, client);
        assertEquals("paid_period", periodAccess.basis());
        assertEquals("ended", periodAccess.trial());
        clock.advance(Duration.ofDays(30).toSeconds());
        Login muchLater = login(candidatePhone);
        assertEquals("subscription_required", access.access(muchLater.token, client).access());
        assertEquals(com.waka.mobility.ride.RideException.Code.DRIVER_NOT_ALLOWED, assertThrows(com.waka.mobility.ride.RideException.class,
                () -> rides.presence(muchLater.token, client, true, centre)).code(), "no new rides without a subscription");
    }

    @Test void paymentsHoldTheMoneyUntilTheServiceAndEveryFrancIsAccountedFor() {
        Login driver = login(candidatePhone);
        UUID app = readyFile(current, driver, "taxi", "holder", "PY 33-AB", false);
        clock.advance(61);
        Login agent = login(agentPhone);
        admin.bootstrapFounder(agent.account, Set.of(AdminFunction.ADMISSION, AdminFunction.FINANCE));
        char[] adminToken = openSession(agent);
        var detail = current.reviews.detail(agent.token, client, adminToken, app);
        var waivers = new ArrayList<AdmissionReviewService.Waiver>();
        for (String code : List.of("REGISTRATION_CERTIFICATE", "INSURANCE", "TECHNICAL_INSPECTION", "TRANSPORT_LICENCE", "PUBLIC_TRANSPORT_CARD")) {
            waivers.add(new AdmissionReviewService.Waiver(code, "TO_PROVIDE_AFTER_START"));
        }
        current.reviews.decide(agent.token, client, adminToken, app, UUID.randomUUID(), detail.application().version(), "approve",
                "ALL_CONDITIONS_MET", null, allPhotos(detail, "acceptable"), allDocuments(detail, "acceptable"), waivers);
        clock.advance(61);
        Login rider = login(thirdPhone);
        SecureRandom random = new SecureRandom();
        byte[][] k = new byte[6][32];
        for (byte[] key : k) random.nextBytes(key);
        var fares = new com.waka.pricing.infrastructure.JdbcFareScheduleRepository(jdbc);
        var quotes = new com.waka.mobility.quote.PersistentQuoteService(sessions, jdbc, new com.waka.identity.profile.ProfileCrypto(k[0], k[1], "test-key", random),
                fares, "launch-v1", (a, b) -> new java.math.BigDecimal("9000"), com.waka.geo.CircleServiceArea.LAUNCH, clock);
        var rides = new com.waka.mobility.ride.PersistentRideService(sessions, jdbc, current.applications, quotes, fares, (from, to) -> 300,
                new com.waka.identity.profile.ProfileCrypto(k[2], k[3], "test-key", random), clock);
        var fake = new FakeProvider();
        var pay = new com.waka.finance.PaymentService(sessions, jdbc, manager, fake, new com.waka.identity.profile.ProfileCrypto(k[4], k[5], "test-key", random), clock);
        var centre = new com.waka.geo.GeoPoint(new java.math.BigDecimal("3.848"), new java.math.BigDecimal("11.502"));
        var there = new com.waka.geo.GeoPoint(new java.math.BigDecimal("3.87"), new java.math.BigDecimal("11.52"));
        java.util.function.Function<Runnable, com.waka.finance.PaymentException.Code> refused =
                action -> assertThrows(com.waka.finance.PaymentException.class, action::run).code();
        java.util.function.Function<Login, com.waka.mobility.ride.PersistentRideService.RideView> newRide = who -> {
            rides.presence(driver.token, client, true, centre);
            var quote = quotes.create(who.token, client, UUID.randomUUID(), com.waka.mobility.quote.PersistentQuoteService.Mode.SHARED, 1, centre, there);
            rides.search(who.token, client, UUID.randomUUID(), quote.quoteId());
            return rides.respond(driver.token, client, rides.proposals(driver.token, client).getFirst().proposalId(), true);
        };

        // Top-up: WAKA bears the 3 % collection fee, so the client is charged and credited the same amount;
        // nothing is credited before the provider says so.
        UUID topupKey = UUID.randomUUID();
        var topup = pay.pay(rider.token, client, topupKey, "topup", null, "cm.mtn", "+237670000000", 5000);
        assertEquals(5000, topup.chargedXaf());
        assertEquals(0, topup.feeXaf());
        assertEquals("pending", topup.state());
        assertEquals(5000L, fake.collected.get(topup.paymentId().toString()));
        assertEquals(topup.paymentId(), pay.pay(rider.token, client, topupKey, "topup", null, "cm.mtn", "+237670000000", 5000).paymentId(), "same key");
        assertEquals(0, pay.wallet(rider.token, client).creditXaf());
        fake.settle(topup.paymentId(), com.waka.finance.PaymentProvider.State.SUCCEEDED, 5000L);
        assertEquals("succeeded", pay.read(rider.token, client, topup.paymentId()).state());
        assertEquals(5000, pay.wallet(rider.token, client).creditXaf());
        // The 300 000 F cap counts the credit and the deposits still waiting: 5 000 + 200 000 passes, 100 000 more does not.
        assertEquals("pending", pay.pay(rider.token, client, UUID.randomUUID(), "topup", null, "cm.mtn", "+237670000000", 200_000).state());
        assertEquals(com.waka.finance.PaymentException.Code.CREDIT_LIMIT,
                refused.apply(() -> pay.pay(rider.token, client, UUID.randomUUID(), "topup", null, "cm.mtn", "+237670000000", 100_000)));

        // A ride paid with credit: the money waits in the ride's hold, then goes to the driver and WAKA at the end.
        var first = newRide.apply(rider);
        int price = (int) rides.ride(rider.token, client, first.reservationId()).priceXaf();
        var paid = pay.pay(rider.token, client, UUID.randomUUID(), "ride", first.reservationId(), "credit", null, null);
        assertTrue(paid.applied());
        assertEquals("confirmed", rides.ride(rider.token, client, first.reservationId()).state());
        assertEquals(5000 - price, pay.wallet(rider.token, client).creditXaf());
        assertEquals(com.waka.finance.PaymentException.Code.NOT_PAYABLE,
                refused.apply(() -> pay.pay(rider.token, client, UUID.randomUUID(), "ride", first.reservationId(), "credit", null, null)), "paid once");
        String hold = com.waka.finance.Ledger.hold("ride", first.reservationId().toString());
        assertEquals(price, com.waka.finance.Ledger.balance(jdbc, gate, hold));
        rides.driverAction(driver.token, client, first.reservationId(), "board", rides.ride(rider.token, client, first.reservationId()).boardingCode());
        rides.presence(driver.token, client, true, there);
        rides.driverAction(driver.token, client, first.reservationId(), "finish", null);
        rides.answerArrival(rider.token, client, first.reservationId(), true);
        int driverShare = (int) first.driverXaf();
        assertEquals(0, com.waka.finance.Ledger.balance(jdbc, gate, hold));
        assertEquals(driverShare, pay.wallet(driver.token, client).earningsXaf(), "R03 share in the driver's earnings");
        assertEquals(0, pay.wallet(driver.token, client).creditXaf());

        // A ride paid by Orange Money through a signed notification, then cancelled: R08 full refund to the credit.
        var second = newRide.apply(rider);
        var momo = pay.pay(rider.token, client, UUID.randomUUID(), "ride", second.reservationId(), "cm.orange", "+237690000000", null);
        assertEquals(price, momo.chargedXaf(), "no fee on a direct payment");
        fake.settle(momo.paymentId(), com.waka.finance.PaymentProvider.State.SUCCEEDED, (long) price);
        byte[] note = ("{\"type\":\"payment.complete\",\"data\":{\"reference\":\"fk-" + momo.paymentId() + "\"}}").getBytes(java.nio.charset.StandardCharsets.UTF_8);
        assertEquals(com.waka.finance.PaymentException.Code.NOT_AUTHENTIC, refused.apply(() -> pay.notification(note, name -> "forged")));
        assertEquals("awaiting_payment", rides.ride(rider.token, client, second.reservationId()).state());
        pay.notification(note, name -> "good");
        assertEquals("confirmed", rides.ride(rider.token, client, second.reservationId()).state());
        rides.cancelByClient(rider.token, client, second.reservationId());
        assertEquals(5000, pay.wallet(rider.token, client).creditXaf(), "paid by Orange Money, refunded in full to the credit");

        // Paid after the three-minute window: the service is not confirmed and the money stays as credit (R07).
        var third = newRide.apply(rider);
        var late = pay.pay(rider.token, client, UUID.randomUUID(), "ride", third.reservationId(), "cm.mtn", "+237670000000", null);
        clock.advance(181);
        fake.settle(late.paymentId(), com.waka.finance.PaymentProvider.State.SUCCEEDED, (long) price);
        var lateView = pay.read(rider.token, client, late.paymentId());
        assertEquals("succeeded", lateView.state());
        assertFalse(lateView.applied());
        assertEquals(5000 + price, pay.wallet(rider.token, client).creditXaf());

        // The provider's amount must match exactly; otherwise nothing is credited and finance reviews it.
        var odd = pay.pay(rider.token, client, UUID.randomUUID(), "topup", null, "cm.mtn", "+237670000000", 1000);
        fake.settle(odd.paymentId(), com.waka.finance.PaymentProvider.State.SUCCEEDED, 999L);
        assertEquals("review", pay.read(rider.token, client, odd.paymentId()).state());
        assertEquals(5000 + price, pay.wallet(rider.token, client).creditXaf());

        // Withdrawals go only to the account's own number; a failed transfer gives everything back.
        assertEquals(com.waka.finance.PaymentException.Code.PHONE_NOT_ACCOUNT,
                refused.apply(() -> pay.withdraw(rider.token, client, UUID.randomUUID(), "credit", 2000, "cm.mtn", candidatePhone)));
        assertEquals(com.waka.finance.PaymentException.Code.WITHDRAWAL_TOO_SMALL,
                refused.apply(() -> pay.withdraw(rider.token, client, UUID.randomUUID(), "credit", 1999, "cm.mtn", thirdPhone)), "2 000 F at least");
        var failed = pay.withdraw(rider.token, client, UUID.randomUUID(), "credit", 2000, "cm.mtn", thirdPhone);
        assertEquals(350, failed.feeXaf(), "the credit: 7 % of 2 000 = 140, plus 210 F (collection paid back, then 1 %)");
        assertEquals("pending", failed.state());
        assertEquals(5000 + price - 2350, pay.wallet(rider.token, client).creditXaf());
        fake.settle(failed.withdrawalId(), com.waka.finance.PaymentProvider.State.FAILED, null);
        assertEquals("failed", pay.readWithdrawal(rider.token, client, failed.withdrawalId()).state());
        assertEquals(5000 + price, pay.wallet(rider.token, client).creditXaf());
        var sent = pay.withdraw(rider.token, client, UUID.randomUUID(), "credit", 2000, "cm.mtn", thirdPhone);
        fake.settle(sent.withdrawalId(), com.waka.finance.PaymentProvider.State.SUCCEEDED, 2000L);
        assertEquals("succeeded", pay.readWithdrawal(rider.token, client, sent.withdrawalId()).state());
        assertEquals(5000 + price - 2350, pay.wallet(rider.token, client).creditXaf());
        assertEquals(com.waka.finance.PaymentException.Code.INSUFFICIENT_CREDIT,
                refused.apply(() -> pay.withdraw(rider.token, client, UUID.randomUUID(), "credit", 200_000, "cm.mtn", thirdPhone)));

        // A driver withdraws earnings at the operator's price plus 1 % (founder, 3 December 2026): 3.7 % + 100 F.
        // One ride's share is below the 2 000 F minimum: 2 000 F more arrive in the earnings, as sponsor bonuses would.
        com.waka.finance.Ledger.post(jdbc, gate, "bonus:" + driver.account, clock.instant(),
                List.of(new com.waka.finance.Ledger.Line("provider:fake", com.waka.finance.Ledger.earnings(driver.account.toString()), 2000)));
        var earned = pay.withdraw(driver.token, client, UUID.randomUUID(), "earnings", 2000, "cm.mtn", candidatePhone);
        assertEquals(174, earned.feeXaf(), "3.7 % of 2 000 = 74, plus 100 F");
        assertEquals(154, jdbc.queryForObject("SELECT expected_provider_cost_xaf FROM withdrawal WHERE gate_hash=? AND id=?", Integer.class,
                gate, earned.withdrawalId().toString()), "SasPay payout: 2.7 % of 2 000 = 54, plus 100 F");
        assertTrue(earned.feeXaf() > 154, "a withdrawal of earnings never costs WAKA money");
        fake.settle(earned.withdrawalId(), com.waka.finance.PaymentProvider.State.SUCCEEDED, 2000L);
        assertEquals("succeeded", pay.readWithdrawal(driver.token, client, earned.withdrawalId()).state());
        assertEquals(driverShare - 174, pay.wallet(driver.token, client).earningsXaf());

        // Every franc: what the provider holds for WAKA equals what was collected minus what was sent out,
        // and it is exactly the people's credit plus WAKA's revenue, with no money left in any hold.
        long atProvider = -com.waka.finance.Ledger.balance(jdbc, gate, "provider:fake");
        assertEquals(5000 + price + price + 2000 - 2000 - 2000, atProvider);
        long revenue = com.waka.finance.Ledger.balance(jdbc, gate, com.waka.finance.Ledger.REVENUE);
        assertEquals((price - driverShare) + 350 + 174, revenue, "R03 commission, then the credit and earnings withdrawal fees");
        assertEquals(atProvider, (5000 + price - 2350) + (driverShare - 174) + revenue);
        assertEquals(0L, jdbc.queryForObject("SELECT COALESCE(SUM(CASE WHEN credit_account LIKE 'hold:%' THEN amount_xaf "
                + "WHEN debit_account LIKE 'hold:%' THEN -amount_xaf ELSE 0 END),0) FROM ledger_entry WHERE gate_hash=?", Long.class, gate),
                "no money left in a hold");

        // FINANCE: the totals match the money at the provider; a mismatched payment is settled by a person, once.
        var finance = new com.waka.finance.FinanceAdminService(sessions, admin, jdbc, fake);
        var overview = finance.overview(agent.token, client, adminToken);
        assertEquals(atProvider, overview.expectedAtProviderXaf());
        assertEquals(revenue, overview.revenueXaf());
        assertEquals(5000 + price - 2350, overview.creditXaf());
        assertEquals(driverShare - 174, overview.earningsXaf());
        assertEquals(0, overview.heldXaf());
        assertEquals(overview.expectedAtProviderXaf(), overview.creditXaf() + overview.earningsXaf() + overview.heldXaf()
                + overview.payoutsInFlightXaf() + overview.revenueXaf(), "every franc at the provider belongs to someone");
        var review = finance.cases(agent.token, client, adminToken).stream().filter(c -> c.id().equals(odd.paymentId())).findFirst().orElseThrow();
        assertEquals("review", review.state());
        assertEquals(AdminException.Code.INVALID_REQUEST, assertThrows(AdminException.class, () -> finance.resolvePayment(agent.token, client,
                adminToken, odd.paymentId(), "received", 1001, "PROVIDER_DASHBOARD_CHECKED")).code(), "never more than asked");
        assertEquals("succeeded", finance.resolvePayment(agent.token, client, adminToken, odd.paymentId(), "received", 999,
                "PROVIDER_DASHBOARD_CHECKED").state());
        assertEquals(5000 + price - 2350 + 999, pay.wallet(rider.token, client).creditXaf(), "what really arrived goes to the credit");
        assertEquals(AdminException.Code.NOT_FOUND, assertThrows(AdminException.class, () -> finance.resolvePayment(agent.token, client,
                adminToken, odd.paymentId(), "not_received", 0, "PROVIDER_DASHBOARD_CHECKED")).code(), "settled once");
        assertEquals(1, jdbc.queryForObject("SELECT COUNT(*) FROM audit_event WHERE event_type='PAYMENT_RESOLVED' AND object_ref=?",
                Integer.class, odd.paymentId().toString()));
        var after = finance.overview(agent.token, client, adminToken);
        assertEquals(atProvider + 999, after.expectedAtProviderXaf());

        // The gauge of the balance at the provider (founder, 3 December 2026): the first reading above zero is the start,
        // below 20 % of it the administration warns, and another provider starts its own gauge.
        var gauged = new com.waka.finance.FinanceAdminService(sessions, admin, jdbc, fake);
        assertEquals(AdminException.Code.INVALID_ADMIN_SESSION, assertThrows(AdminException.class,
                () -> gauged.providerBalance(agent.token, client, "Z".repeat(43).toCharArray())).code());
        assertEquals(0, fake.readings.get(), "nobody unchecked reaches the provider");
        fake.balance = new com.waka.finance.PaymentProvider.Balance(0, 0, 0, false);
        var empty = gauged.providerBalance(agent.token, client, adminToken);
        assertTrue(empty.supported() && empty.fresh());
        assertEquals(0, empty.referenceXaf());
        assertNull(empty.percent(), "no start yet: an empty account is not 0 %");
        assertFalse(empty.low());
        clock.advance(61);
        fake.balance = new com.waka.finance.PaymentProvider.Balance(100_000, 5_000, 0, false);
        var start = gauged.providerBalance(agent.token, client, adminToken);
        assertEquals(100_000, start.referenceXaf());
        assertEquals(100, start.percent());
        assertFalse(start.low());
        fake.balance = new com.waka.finance.PaymentProvider.Balance(10_000, 0, 0, false);
        assertEquals(100_000L, gauged.providerBalance(agent.token, client, adminToken).availableXaf(), "read at most once a minute");
        assertEquals(2, fake.readings.get());
        clock.advance(61);
        var low = gauged.providerBalance(agent.token, client, adminToken);
        assertEquals(10_000L, low.availableXaf());
        assertEquals(100_000, low.referenceXaf(), "a later reading never moves the start");
        assertEquals(10, low.percent());
        assertTrue(low.low(), "below 20 % of the start");
        clock.advance(61);
        fake.balance = new com.waka.finance.PaymentProvider.Balance(20_000, 0, 0, false);
        var edge = gauged.providerBalance(agent.token, client, adminToken);
        assertEquals(20, edge.percent());
        assertFalse(edge.low(), "exactly 20 % is not below");
        clock.advance(61);
        fake.unreachable = true;
        var stale = gauged.providerBalance(agent.token, client, adminToken);
        assertFalse(stale.fresh(), "unreachable: the last reading, marked old");
        assertEquals(20_000L, stale.availableXaf());
        assertEquals(AdminException.Code.NOT_FOUND, assertThrows(AdminException.class,
                () -> gauged.resetProviderBalance(agent.token, client, adminToken, "TOPPED_UP")).code(), "never a new start on an old reading");
        fake.unreachable = false;
        int asked = fake.readings.get();
        assertFalse(gauged.providerBalance(agent.token, client, adminToken).fresh());
        assertEquals(asked, fake.readings.get(), "a provider that has just failed is left alone for 30 s");
        clock.advance(31);
        assertTrue(gauged.providerBalance(agent.token, client, adminToken).fresh());
        assertEquals(asked + 1, fake.readings.get());
        assertEquals(AdminException.Code.INVALID_REQUEST, assertThrows(AdminException.class,
                () -> gauged.resetProviderBalance(agent.token, client, adminToken, "topped up")).code());
        var restarted = gauged.resetProviderBalance(agent.token, client, adminToken, "TOPPED_UP");
        assertEquals(20_000, restarted.referenceXaf());
        assertEquals(100, restarted.percent());
        assertEquals(20_000, gauged.resetProviderBalance(agent.token, client, adminToken, "TOPPED_UP").referenceXaf(), "asking again");
        assertEquals(List.of("fake:20000"), jdbc.queryForList("SELECT object_ref FROM audit_event WHERE event_type='PROVIDER_GAUGE_RESET' "
                + "AND reason_code='TOPPED_UP' AND correlation_ref IN (SELECT id FROM admin_session WHERE gate_hash=?)", String.class, gate),
                "once in the journal, with the amount kept");
        clock.advance(61);
        fake.balance = new com.waka.finance.PaymentProvider.Balance(30_000, 0, 30_000, true);
        var frozen = gauged.providerBalance(agent.token, client, adminToken);
        assertTrue(frozen.frozen() && frozen.low(), "outflows blocked by the provider: a warning whatever the balance");
        var other = new FakeProvider();
        other.name = "autre";
        other.balance = new com.waka.finance.PaymentProvider.Balance(7_000, 0, 0, false);
        var switched = new com.waka.finance.FinanceAdminService(sessions, admin, jdbc, other).providerBalance(agent.token, client, adminToken);
        assertEquals("autre", switched.provider());
        assertEquals(7_000, switched.referenceXaf(), "a new provider starts its own gauge");
        var none = new FakeProvider();
        none.name = "sans-solde";
        assertFalse(new com.waka.finance.FinanceAdminService(sessions, admin, jdbc, none).providerBalance(agent.token, client, adminToken).supported());
    }

    private static final class FakeProvider implements com.waka.finance.PaymentProvider {
        final Map<String, Long> collected = new java.util.concurrent.ConcurrentHashMap<>();
        final Map<String, Status> statuses = new java.util.concurrent.ConcurrentHashMap<>();
        final java.util.concurrent.atomic.AtomicInteger readings = new java.util.concurrent.atomic.AtomicInteger();
        volatile String name = "fake";
        volatile Balance balance;
        volatile boolean unreachable;
        @Override public String name() { return name; }
        @Override public Balance balance() throws ProviderUnavailable {
            if (balance == null) return null;
            readings.incrementAndGet();
            if (unreachable) throw new ProviderUnavailable("FAKE_UNREACHABLE");
            return balance;
        }
        @Override public Started collect(String reference, long amountXaf, String channel, String phone, String description) {
            collected.put(reference, amountXaf);
            return new Started("fk-" + reference);
        }
        @Override public Status payment(String reference) { return statuses.getOrDefault(reference, new Status(State.PENDING, null, null)); }
        @Override public Started send(String reference, long amountXaf, String channel, String phone, String description) {
            return new Started("fk-" + reference);
        }
        @Override public Status transfer(String reference) { return payment(reference); }
        @Override public boolean authentic(byte[] body, java.util.function.UnaryOperator<String> header) { return "good".equals(header.apply("x-wh-secret")); }
        @Override public Set<String> references(byte[] body) {
            var m = java.util.regex.Pattern.compile("fk-[0-9a-f-]{36}").matcher(new String(body, java.nio.charset.StandardCharsets.UTF_8));
            return m.find() ? Set.of(m.group()) : Set.of();
        }
        void settle(UUID id, State state, Long amount) { statuses.put("fk-" + id, new Status(state, amount, "XAF")); }
    }

    /** R16: one profile at a time; an approved driver changes situation and keeps working until the new file is decided. */
    /**
     * K43: launch offers. Ouimoon pays the discount from its promotion account: the client pays less, the hold still
     * holds the full price, the driver's share and the commission do not change; a cancelled or expired ride gives the
     * discount back to the offer's budget. Only PROMOTIONS manages offers; every bound is checked on the server.
     */
    @Test void launchOffersArePaidByOuimoonAndNeverTouchTheDriversShare() {
        Login driver = login(candidatePhone);
        UUID app = readyFile(current, driver, "taxi", "holder", "PY 44-CD", false);
        clock.advance(61);
        Login agent = login(agentPhone);
        admin.bootstrapFounder(agent.account, Set.of(AdminFunction.ADMISSION));
        char[] adminToken = openSession(agent);
        var detail = current.reviews.detail(agent.token, client, adminToken, app);
        var waivers = new ArrayList<AdmissionReviewService.Waiver>();
        for (String code : List.of("REGISTRATION_CERTIFICATE", "INSURANCE", "TECHNICAL_INSPECTION", "TRANSPORT_LICENCE", "PUBLIC_TRANSPORT_CARD")) {
            waivers.add(new AdmissionReviewService.Waiver(code, "TO_PROVIDE_AFTER_START"));
        }
        current.reviews.decide(agent.token, client, adminToken, app, UUID.randomUUID(), detail.application().version(), "approve",
                "ALL_CONDITIONS_MET", null, allPhotos(detail, "acceptable"), allDocuments(detail, "acceptable"), waivers);
        clock.advance(61);
        Login rider = login(thirdPhone);
        SecureRandom random = new SecureRandom();
        byte[][] k = new byte[6][32];
        for (byte[] key : k) random.nextBytes(key);
        var fares = new com.waka.pricing.infrastructure.JdbcFareScheduleRepository(jdbc);
        var quotes = new com.waka.mobility.quote.PersistentQuoteService(sessions, jdbc, new com.waka.identity.profile.ProfileCrypto(k[0], k[1], "test-key", random),
                fares, "launch-v1", (a, b) -> new java.math.BigDecimal("9000"), com.waka.geo.CircleServiceArea.LAUNCH, clock);
        var rides = new com.waka.mobility.ride.PersistentRideService(sessions, jdbc, current.applications, quotes, fares, (from, to) -> 300,
                new com.waka.identity.profile.ProfileCrypto(k[2], k[3], "test-key", random), clock);
        var pay = new com.waka.finance.PaymentService(sessions, jdbc, manager, new FakeProvider(),
                new com.waka.identity.profile.ProfileCrypto(k[4], k[5], "test-key", random), clock);
        var offers = new com.waka.finance.PromotionService(sessions, admin, jdbc);
        var centre = new com.waka.geo.GeoPoint(new java.math.BigDecimal("3.848"), new java.math.BigDecimal("11.502"));
        var there = new com.waka.geo.GeoPoint(new java.math.BigDecimal("3.87"), new java.math.BigDecimal("11.52"));
        java.util.function.Supplier<com.waka.mobility.ride.PersistentRideService.RideView> newRide = () -> {
            rides.presence(driver.token, client, true, centre);
            var quote = quotes.create(rider.token, client, UUID.randomUUID(), com.waka.mobility.quote.PersistentQuoteService.Mode.SHARED, 1, centre, there);
            rides.search(rider.token, client, UUID.randomUUID(), quote.quoteId());
            return rides.respond(driver.token, client, rides.proposals(driver.token, client).getFirst().proposalId(), true);
        };
        java.util.function.Function<Runnable, AdminException.Code> adminRefused = action -> assertThrows(AdminException.class, action::run).code();
        java.util.function.Function<Runnable, com.waka.finance.PromotionException.Code> clientRefused =
                action -> assertThrows(com.waka.finance.PromotionException.class, action::run).code();
        String promotions = com.waka.finance.PromotionService.ACCOUNT;
        java.time.Instant inAMonth = clock.instant().plus(Duration.ofDays(30));
        java.util.function.BiFunction<String, String, com.waka.finance.PromotionService.Draft> draft = (kind, code) -> new com.waka.finance.PromotionService.Draft(
                UUID.randomUUID(), kind, code, "Bienvenue sur Ouimoon", "percent", 50, 1000, 1, null, 1500, null, inAMonth);

        // Only PROMOTIONS manages offers.
        assertEquals(AdminException.Code.NOT_AUTHORIZED, adminRefused.apply(() -> offers.list(agent.token, client, adminToken)));
        jdbc.update("INSERT INTO admin_grant (gate_hash,id,account_id,admin_function,granted_at,granted_by,reason_code) VALUES (?,?,?,?,NOW(6),'TEST','TEST')",
                gate, UUID.randomUUID().toString(), agent.account.toString(), "PROMOTIONS");
        char[] promoToken = adminToken; // the functions are read again at each call: the new grant counts at once
        assertTrue(offers.list(agent.token, client, promoToken).isEmpty());

        // Every bound on the server: a percentage above 100, a code on first rides, no code on a code offer, a budget
        // under 1 000 F, an offer already over, more than ten rides, a label with markup.
        var good = draft.apply("first_rides", null);
        for (var bad : List.of(
                new com.waka.finance.PromotionService.Draft(UUID.randomUUID(), "first_rides", null, "Bienvenue", "percent", 150, 1000, 1, null, 1500, null, inAMonth),
                new com.waka.finance.PromotionService.Draft(UUID.randomUUID(), "first_rides", "BIENVENUE", "Bienvenue", "percent", 50, 1000, 1, null, 1500, null, inAMonth),
                new com.waka.finance.PromotionService.Draft(UUID.randomUUID(), "code", null, "Bienvenue", "amount", 300, 300, 1, null, 1500, null, inAMonth),
                new com.waka.finance.PromotionService.Draft(UUID.randomUUID(), "first_rides", null, "Bienvenue", "percent", 50, 1000, 1, null, 999, null, inAMonth),
                new com.waka.finance.PromotionService.Draft(UUID.randomUUID(), "first_rides", null, "Bienvenue", "percent", 50, 1000, 1, null, 1500, null, clock.instant().minusSeconds(1)),
                new com.waka.finance.PromotionService.Draft(UUID.randomUUID(), "first_rides", null, "Bienvenue", "percent", 50, 1000, 11, null, 1500, null, inAMonth),
                new com.waka.finance.PromotionService.Draft(UUID.randomUUID(), "first_rides", null, "<b>Bienvenue</b>", "percent", 50, 1000, 1, null, 1500, null, inAMonth),
                new com.waka.finance.PromotionService.Draft(UUID.randomUUID(), "code", "LANCEMENT", "Lancement", "amount", -300, 300, 2, null, 100_000, null, inAMonth))) {
            assertEquals(AdminException.Code.INVALID_REQUEST, adminRefused.apply(() -> offers.create(agent.token, client, promoToken, bad)));
        }
        var welcome = offers.create(agent.token, client, promoToken, good);
        assertEquals(welcome.id(), offers.create(agent.token, client, promoToken, good).id(), "the same request creates nothing more");
        var launch = offers.create(agent.token, client, promoToken, new com.waka.finance.PromotionService.Draft(UUID.randomUUID(), "code", "lancement",
                "Code de lancement", "amount", 300, 999, 2, null, 100_000, null, inAMonth));
        assertEquals("LANCEMENT", launch.code());
        assertEquals(300, launch.maxDiscountXaf(), "an amount is its own ceiling");
        assertEquals(AdminException.Code.CODE_TAKEN, adminRefused.apply(() -> offers.create(agent.token, client, promoToken,
                new com.waka.finance.PromotionService.Draft(UUID.randomUUID(), "code", "LANCEMENT", "Autre", "amount", 300, 300, 1, null, 2000, null, inAMonth))));
        // 16 December 2026: both wait for a second person and give nothing yet; PromotionApprovalMySqlVerificationTest
        // proves who may accept them, here they are simply accepted by somebody else.
        assertEquals("pending", welcome.state());
        assertTrue(offers.offers(rider.token, client, false).isEmpty(), "an offer that waits is offered to nobody");
        assertEquals(com.waka.finance.PromotionException.Code.CODE_NOT_RECOGNIZED, clientRefused.apply(() -> offers.claim(rider.token, client, "LANCEMENT")));
        jdbc.update("DELETE FROM promotion_code_failure WHERE gate_hash=?", gate);
        assertEquals(2, jdbc.update("UPDATE promotion SET state='active',decided_by=?,decided_at=created_at WHERE gate_hash=? AND state='pending'",
                UUID.randomUUID().toString(), gate));
        assertEquals(2, offers.list(agent.token, client, promoToken).size());
        assertEquals(2, jdbc.queryForObject("SELECT COUNT(*) FROM audit_event WHERE event_type='PROMOTION_CREATED' AND correlation_ref IN "
                + "(SELECT id FROM admin_session WHERE gate_hash=?)", Integer.class, gate));

        // The client sees the welcome offer; a code waits until it is typed. Wrong codes are counted.
        assertEquals(List.of(welcome.id()), offers.offers(rider.token, client, false).stream().map(com.waka.finance.PromotionService.OfferView::id).toList());
        assertEquals(com.waka.finance.PromotionException.Code.CODE_NOT_RECOGNIZED, clientRefused.apply(() -> offers.claim(rider.token, client, "BIENVENUE")));
        assertEquals(com.waka.finance.PromotionException.Code.INVALID_REQUEST, clientRefused.apply(() -> offers.claim(rider.token, client, "x'; DROP")));
        assertTrue(offers.claim(rider.token, client, " lancement ").created());
        assertFalse(offers.claim(rider.token, client, "LANCEMENT").created(), "the same code again changes nothing");
        assertEquals(2, offers.offers(rider.token, client, false).size());

        // Credit for the rides.
        com.waka.finance.Ledger.post(jdbc, gate, "topup:" + rider.account, clock.instant(),
                List.of(new com.waka.finance.Ledger.Line("provider:fake", com.waka.finance.Ledger.account(rider.account.toString()), 20_000)));

        // First ride: the welcome offer (50 %, at most 1 000 F, within its 1 500 F budget) is the largest.
        var first = newRide.get();
        long price = rides.ride(rider.token, client, first.reservationId()).priceXaf(), driverShare = first.driverXaf();
        long expected = Math.min(Math.min((price * 50 + 50) / 100, 1000), price - 100);
        assertEquals(0, first.discountXaf(), "the driver never sees the client's offer");
        var mine = rides.ride(rider.token, client, first.reservationId());
        assertEquals(expected, mine.discountXaf());
        assertEquals(price, mine.priceXaf());
        assertEquals(0, mine.driverXaf(), "the client never receives the driver's share");
        var paid = pay.pay(rider.token, client, UUID.randomUUID(), "ride", first.reservationId(), "credit", null, null);
        assertEquals(price - expected, paid.creditedXaf(), "the client pays the price less the offer");
        assertEquals(20_000 - (price - expected), pay.wallet(rider.token, client).creditXaf());
        String hold = com.waka.finance.Ledger.hold("ride", first.reservationId().toString());
        assertEquals(price, com.waka.finance.Ledger.balance(jdbc, gate, hold), "Ouimoon completes the hold up to the full price");
        assertEquals(-expected, com.waka.finance.Ledger.balance(jdbc, gate, promotions));
        rides.driverAction(driver.token, client, first.reservationId(), "board", mine.boardingCode());
        rides.presence(driver.token, client, true, there);
        rides.driverAction(driver.token, client, first.reservationId(), "finish", null);
        rides.answerArrival(rider.token, client, first.reservationId(), true);
        assertEquals(driverShare, pay.wallet(driver.token, client).earningsXaf(), "the driver earns his normal share");
        assertEquals(price - driverShare, com.waka.finance.Ledger.balance(jdbc, gate, com.waka.finance.Ledger.REVENUE), "the commission is unchanged");
        assertEquals("used", jdbc.queryForObject("SELECT state FROM promotion_use WHERE gate_hash=? AND ride_id=?", String.class, gate, first.reservationId().toString()));
        assertEquals(expected, offers.list(agent.token, client, promoToken).stream().filter(o -> o.id().equals(welcome.id())).findFirst().orElseThrow().spentXaf());
        assertEquals(price - expected, rides.pastRides(rider.token, client).getFirst().priceXaf(), "the history shows what the client paid");

        // Second ride: one ride finished, the welcome offer is over for him; the typed code gives 300 F. Cancelled after
        // payment: the client gets back what he paid, the 300 F return to the promotion account and to the budget.
        assertEquals(List.of(launch.id()), offers.offers(rider.token, client, false).stream().map(com.waka.finance.PromotionService.OfferView::id).toList());
        var second = newRide.get();
        assertEquals(300, rides.ride(rider.token, client, second.reservationId()).discountXaf());
        pay.pay(rider.token, client, UUID.randomUUID(), "ride", second.reservationId(), "credit", null, null);
        assertEquals(-expected - 300, com.waka.finance.Ledger.balance(jdbc, gate, promotions));
        var cancelled = rides.cancelByClient(rider.token, client, second.reservationId());
        assertEquals(price - 300, cancelled.refundXaf(), "refunded what he paid");
        assertEquals(20_000 - (price - expected), pay.wallet(rider.token, client).creditXaf());
        assertEquals(-expected, com.waka.finance.Ledger.balance(jdbc, gate, promotions));
        assertEquals(0, com.waka.finance.Ledger.balance(jdbc, gate, com.waka.finance.Ledger.hold("ride", second.reservationId().toString())));
        assertEquals(0L, offers.list(agent.token, client, promoToken).stream().filter(o -> o.id().equals(launch.id())).findFirst().orElseThrow().spentXaf());

        // Third ride, never paid: the payment window closes and the discount goes back to the budget.
        var third = newRide.get();
        assertEquals(300, rides.ride(rider.token, client, third.reservationId()).discountXaf());
        assertEquals(300L, offers.list(agent.token, client, promoToken).stream().filter(o -> o.id().equals(launch.id())).findFirst().orElseThrow().spentXaf());
        clock.advance(181);
        rides.pastRides(rider.token, client);
        assertEquals("released", jdbc.queryForObject("SELECT state FROM promotion_use WHERE gate_hash=? AND ride_id=?", String.class, gate, third.reservationId().toString()));
        assertEquals(0L, offers.list(agent.token, client, promoToken).stream().filter(o -> o.id().equals(launch.id())).findFirst().orElseThrow().spentXaf());

        // Paused, the code gives nothing; ended, it cannot come back. Each change is audited.
        assertEquals("paused", offers.change(agent.token, client, promoToken, launch.id(), "pause").state());
        assertTrue(offers.offers(rider.token, client, false).isEmpty());
        var fourth = newRide.get();
        assertEquals(0, rides.ride(rider.token, client, fourth.reservationId()).discountXaf());
        rides.cancelByClient(rider.token, client, fourth.reservationId());
        assertEquals("ended", offers.change(agent.token, client, promoToken, launch.id(), "end").state());
        assertEquals(AdminException.Code.INVALID_REQUEST, adminRefused.apply(() -> offers.change(agent.token, client, promoToken, launch.id(), "resume")));
        assertEquals(AdminException.Code.NOT_FOUND, adminRefused.apply(() -> offers.change(agent.token, client, promoToken, UUID.randomUUID(), "pause")));
        assertEquals(2, jdbc.queryForObject("SELECT COUNT(*) FROM audit_event WHERE event_type IN ('PROMOTION_PAUSED','PROMOTION_ENDED') AND correlation_ref IN "
                + "(SELECT id FROM admin_session WHERE gate_hash=?)", Integer.class, gate));

        // Guessing codes: after five wrong codes in 24 hours, even a right one waits.
        for (int i = 0; i < 4; i++) clientRefused.apply(() -> offers.claim(rider.token, client, "DEVINE" + random.nextInt(1000)));
        assertEquals(com.waka.finance.PromotionException.Code.TOO_MANY_ATTEMPTS, clientRefused.apply(() -> offers.claim(rider.token, client, "LANCEMENT")));

        // Every franc: nothing left in a hold; what the promotion account paid is exactly the discount used.
        assertEquals(0L, jdbc.queryForObject("SELECT COALESCE(SUM(CASE WHEN credit_account LIKE 'hold:%' THEN amount_xaf "
                + "WHEN debit_account LIKE 'hold:%' THEN -amount_xaf ELSE 0 END),0) FROM ledger_entry WHERE gate_hash=?", Long.class, gate));
        assertEquals(-expected, com.waka.finance.Ledger.balance(jdbc, gate, promotions));

        // FINANCE: the money balance still adds up, the offers' cost shown on its own line.
        jdbc.update("INSERT INTO admin_grant (gate_hash,id,account_id,admin_function,granted_at,granted_by,reason_code) VALUES (?,?,?,?,NOW(6),'TEST','TEST')",
                gate, UUID.randomUUID().toString(), agent.account.toString(), "FINANCE");
        var overview = new com.waka.finance.FinanceAdminService(sessions, admin, jdbc).overview(agent.token, client, adminToken);
        assertEquals(-expected, overview.promotionsXaf());
        assertEquals(overview.expectedAtProviderXaf(), overview.creditXaf() + overview.earningsXaf() + overview.heldXaf()
                + overview.payoutsInFlightXaf() + overview.revenueXaf() + overview.promotionsXaf(), "every franc at the provider belongs to someone");
    }

    @Test void anApprovedDriverChangesSituationAndKeepsWorkingMeanwhile() {
        Login driver = login(candidatePhone);
        UUID taxi = readyFile(current, driver, "taxi", "holder", "CS 10-AA", false);
        clock.advance(61);
        Login agent = login(agentPhone);
        char[] adminToken = adminSession(agent);
        approveWithWaivers(agent, adminToken, taxi);
        var access = new com.waka.drivers.DriverAccessService(sessions, current.applications);
        assertEquals("taxi", access.access(driver.token, client).category());
        assertEquals(AdmissionException.Code.APPLICATION_ALREADY_OPEN, assertThrows(AdmissionException.class,
                () -> current.applications.create(driver.token, client, UUID.randomUUID(), "taxi")).code(), "already a taxi");

        UUID change = changeFile(driver, "private", "CS 10-AA");
        var during = access.access(driver.token, client);
        assertEquals("active", during.access(), "the taxi keeps working while the change is examined");
        assertEquals("taxi", during.category());
        assertEquals(taxi, during.applicationId());
        assertEquals("submitted", current.applications.readCurrent(driver.token, client).state(), "his own file is the new one");
        assertEquals(AdmissionException.Code.APPLICATION_ALREADY_OPEN, assertThrows(AdmissionException.class,
                () -> current.applications.create(driver.token, client, UUID.randomUUID(), "taxi")).code(), "one change at a time");

        // Refused: nothing changes, the taxi is his file again.
        var detail = current.reviews.detail(agent.token, client, adminToken, change);
        current.reviews.decide(agent.token, client, adminToken, change, UUID.randomUUID(), detail.application().version(),
                "refuse", "VEHICLE_NOT_ELIGIBLE", null, List.of(), allDocuments(detail, "acceptable"));
        assertEquals("taxi", access.access(driver.token, client).category());
        assertEquals(taxi, current.applications.readCurrent(driver.token, client).applicationId());
        // K82: he reads that his change was refused, for thirty days; his taxi file never says it.
        assertEquals(change, current.reviews.candidateRefusal(driver.token, client).applicationId());
        jdbc.update("UPDATE admission_decision SET decided_at=decided_at-INTERVAL 31 DAY WHERE gate_hash=? AND application_id=?", gate, change.toString());
        jdbc.update("UPDATE driver_application SET created_at=created_at-INTERVAL 40 DAY WHERE gate_hash=? AND account_id=?", gate, driver.account.toString());
        assertNull(current.reviews.candidateRefusal(driver.token, client));
        jdbc.update("UPDATE admission_decision SET decided_at=decided_at+INTERVAL 31 DAY WHERE gate_hash=? AND application_id=?", gate, change.toString());

        // Asked again and approved: the private profile replaces the taxi, closed.
        UUID again = changeFile(driver, "private", "CS 10-AA");
        assertNull(current.reviews.candidateRefusal(driver.token, client), "another change is being examined");
        clock.advance(61);
        approveWithWaivers(agent, adminToken, again);
        var after = access.access(driver.token, client);
        assertEquals("private", after.category());
        assertEquals(again, after.applicationId());
        assertEquals("replaced", current.applications.read(driver.token, client, taxi).state());
        assertEquals(1, jdbc.queryForObject("SELECT COUNT(*) FROM driver_application WHERE gate_hash=? AND account_id=? AND state='approved'",
                Integer.class, gate, driver.account.toString()), "one profile at a time");
    }

    /** K82 (audit of 21 December 2026): a candidate never learnt the decision, and his refused file read as « no file ». */
    @Test void aCandidateLearnsEachDecisionAndReadsWhyHisFileWasRefused() {
        record Told(UUID candidate, String action) { }
        List<Told> told = new ArrayList<>();
        current.reviews.useDecisionAlerts((who, action) -> { told.add(new Told(who, action)); throw new IllegalStateException("PHONE_SERVICE_DOWN"); });
        Login candidate = login(candidatePhone);
        assertNull(current.reviews.candidateRefusal(candidate.token, client), "nothing sent, nothing to tell");
        UUID app = readyFile(current, candidate, "private", "holder", "LT 20-AB", false);
        clock.advance(61);
        Login agent = login(agentPhone);
        char[] adminToken = adminSession(agent);
        long version = current.reviews.detail(agent.token, client, adminToken, app).application().version();
        assertAdmission(AdmissionException.Code.VERSION_CONFLICT, () -> current.reviews.decide(agent.token, client, adminToken, app, UUID.randomUUID(),
                version + 1, "refuse", "VEHICLE_NOT_ELIGIBLE", null, List.of(), List.of()));
        assertEquals(List.of(), told, "a decision not kept is told to nobody");

        UUID key = UUID.randomUUID();
        current.reviews.decide(agent.token, client, adminToken, app, key, version, "request_correction", "MISSING_ITEMS", "Ajoute ta carte grise.", List.of(), List.of());
        assertEquals("correction_requested", current.applications.readCurrent(candidate.token, client).state(), "a phone that cannot be reached never undoes the decision");
        assertTrue(current.reviews.decide(agent.token, client, adminToken, app, key, version, "request_correction", "MISSING_ITEMS", "Ajoute ta carte grise.",
                List.of(), List.of()).idempotentReplay());
        assertEquals(List.of(new Told(candidate.account, "request_correction")), told, "told once, even when the examiner's request is sent again");
        assertNull(current.reviews.candidateRefusal(candidate.token, client), "a correction is read in the file itself");

        long corrected = current.applications.submit(candidate.token, client, app, UUID.randomUUID(), current.applications.readCurrent(candidate.token, client).version(), FileAnswers.NOT_NOW).version();
        clock.advance(61);
        current.reviews.decide(agent.token, client, adminToken, app, UUID.randomUUID(), corrected, "refuse", "VEHICLE_NOT_ELIGIBLE", "Le véhicule a plus de quinze ans.",
                List.of(), List.of());
        assertEquals(new Told(candidate.account, "refuse"), told.getLast());
        assertAdmission(AdmissionException.Code.NOT_FOUND, () -> current.applications.readCurrent(candidate.token, client));
        var refusal = current.reviews.candidateRefusal(candidate.token, client);
        assertEquals(new AdmissionReviewService.Refusal(app, "private", "VEHICLE_NOT_ELIGIBLE", "Le véhicule a plus de quinze ans.", clock.instant()), refusal);
        assertEquals("Refusal[REDACTED]", refusal.toString());
        assertNull(current.reviews.candidateRefusal(agent.token, client), "nobody reads it for him");
        jdbc.update("UPDATE admission_decision SET decided_at=decided_at-INTERVAL 90 DAY WHERE gate_hash=? AND application_id=?", gate, app.toString());
        jdbc.update("UPDATE driver_application SET created_at=created_at-INTERVAL 100 DAY WHERE gate_hash=? AND id=?", gate, app.toString());
        assertEquals(app, current.reviews.candidateRefusal(candidate.token, client).applicationId(), "without any other file, it stays readable");

        current.applications.create(candidate.token, client, UUID.randomUUID(), "taxi");
        assertNull(current.reviews.candidateRefusal(candidate.token, client), "his new file leads the page");
    }

    /** A change of situation as the app makes it: the pieces already valid carry over, only the missing ones are sent. */
    private UUID changeFile(Login owner, String category, String plate) {
        UUID app = current.applications.create(owner.token, client, UUID.randomUUID(), category).applicationId();
        current.applications.updateVehicle(owner.token, client, app, UUID.randomUUID(), 1, car("holder", plate));
        for (String view : AdmissionReviewService.VIEWS) photos.upload(owner.token, client, app, view, UUID.randomUUID(), "image/jpeg", jpeg);
        for (var requirement : current.applications.requirements(owner.token, client, app)) {
            if (requirement.requiredForSubmission() && requirement.documentId() == null) upload(current, owner, app, requirement.code());
        }
        IdentityVideoFixtures.accepted(jdbc, gate, owner.account, clock.instant());
        current.applications.submit(owner.token, client, app, UUID.randomUUID(), 2, FileAnswers.NOT_NOW);
        return app;
    }

    private void approveWithWaivers(Login agent, char[] adminToken, UUID app) {
        var detail = current.reviews.detail(agent.token, client, adminToken, app);
        var waivers = new ArrayList<AdmissionReviewService.Waiver>();
        for (var r : detail.requirements()) {
            if (r.documentId() == null && "established".equals(r.status())) waivers.add(new AdmissionReviewService.Waiver(r.code(), "TO_PROVIDE_AFTER_START"));
        }
        current.reviews.decide(agent.token, client, adminToken, app, UUID.randomUUID(), detail.application().version(), "approve",
                "ALL_CONDITIONS_MET", null, allPhotos(detail, "acceptable"), allDocuments(detail, "acceptable"), waivers);
    }

    /**
     * Founder, 6 December 2026: a driver is approved only once an examiner has accepted the video where he holds his
     * identity card. A file without it is still sent (the candidate says he lacks it), but approval is refused.
     */
    @Test void approvalWaitsForAnAcceptedIdentityVideo() {
        Login driver = login(candidatePhone);
        UUID app = current.applications.create(driver.token, client, UUID.randomUUID(), "taxi").applicationId();
        current.applications.updateVehicle(driver.token, client, app, UUID.randomUUID(), 1, car("holder", "IV 10-AB"));
        for (String view : AdmissionReviewService.VIEWS) photos.upload(driver.token, client, app, view, UUID.randomUUID(), "image/jpeg", jpeg);
        for (var requirement : current.applications.requirements(driver.token, client, app)) {
            if (requirement.requiredForSubmission()) upload(current, driver, app, requirement.code());
        }
        var sent = current.applications.submit(driver.token, client, app, UUID.randomUUID(), 2,
                List.of(new PersistentDriverApplicationService.Declaration("IDENTITY_VIDEO", "unable")));
        assertEquals("submitted", sent.state());
        assertEquals(List.of("IDENTITY_VIDEO:unable"), declared(app), "the missing video is a piece the candidate answers for");
        clock.advance(61);
        Login agent = login(agentPhone);
        char[] adminToken = adminSession(agent);
        var detail = current.reviews.detail(agent.token, client, adminToken, app);
        assertNull(detail.identityVideo(), "the examiner sees that no video was sent");
        askedBefore(driver, "IDENTITY", "DRIVING_LICENCE", "IDENTITY_VIDEO"); // K97: the founder made the video compulsory
        var waivers = new ArrayList<AdmissionReviewService.Waiver>();
        for (var r : detail.requirements()) {
            if (r.documentId() == null && "established".equals(r.status())) waivers.add(new AdmissionReviewService.Waiver(r.code(), "TO_PROVIDE_AFTER_START"));
        }
        assertAdmission(AdmissionException.Code.IDENTITY_VIDEO_REQUIRED, () -> current.reviews.decide(agent.token, client, adminToken, app,
                UUID.randomUUID(), detail.application().version(), "approve", "ALL_CONDITIONS_MET", null,
                allPhotos(detail, "acceptable"), allDocuments(detail, "acceptable"), waivers));
        assertEquals("submitted", current.applications.read(driver.token, client, app).state(), "nothing was written");
        // A video sent but not yet examined is not enough either.
        jdbc.update("INSERT INTO identity_video (gate_hash,id,account_id,current_marker,state,container,byte_size,duration_ms,width,height,"
                + "consent_version,key_id,request_mac,payload_mac,created_at) VALUES (?,?,?,1,'received','mp4',4096,8000,1280,720,'identity-video-v1','fixture',?,?,NOW(6))",
                gate, UUID.randomUUID().toString(), driver.account.toString(), "a".repeat(64), "b".repeat(64));
        assertEquals("received", current.reviews.detail(agent.token, client, adminToken, app).identityVideo().state());
        assertAdmission(AdmissionException.Code.IDENTITY_VIDEO_REQUIRED, () -> current.reviews.decide(agent.token, client, adminToken, app,
                UUID.randomUUID(), detail.application().version(), "approve", "ALL_CONDITIONS_MET", null,
                allPhotos(detail, "acceptable"), allDocuments(detail, "acceptable"), waivers));
        jdbc.update("UPDATE identity_video SET state='accepted', decided_at=NOW(6), decided_by=? WHERE gate_hash=? AND account_id=?",
                agent.account.toString(), gate, driver.account.toString());
        current.reviews.decide(agent.token, client, adminToken, app, UUID.randomUUID(), detail.application().version(), "approve",
                "ALL_CONDITIONS_MET", null, allPhotos(detail, "acceptable"), allDocuments(detail, "acceptable"), waivers);
        assertEquals("approved", current.applications.read(driver.token, client, app).state());
    }

    /**
     * Founder, 16 December 2026 (« ce niveau de derogation permet le moi à moi seul, le reste incombe leur au moins la
     * pièce d'identité et le permis »): he approves any file without a reason and the driver may work at once; he also
     * reads and decides his own. Nobody else can.
     */
    @Test void theFounderAloneApprovesAnEmptyFileAndDecidesHisOwn() {
        Login founder = login(agentPhone);
        UUID own = current.applications.create(founder.token, client, UUID.randomUUID(), "private").applicationId();
        current.applications.submit(founder.token, client, own, UUID.randomUUID(), 1, FileAnswers.NOT_NOW);
        admin.bootstrapFounder(founder.account, Set.of(AdminFunction.ADMISSION, AdminFunction.HABILITATIONS));
        char[] founderToken = openSession(founder);
        assertEquals(List.of(own), current.reviews.workItems(founder.token, client, founderToken).stream().map(AdmissionReviewService.WorkItem::applicationId).toList());
        var mine = current.reviews.detail(founder.token, client, founderToken, own);
        assertTrue(mine.own());
        assertEquals("founder", mine.approvalLevel());
        // « Il peut pas me toucher » (30 December 2026): for any other examiner, even his deputy, the founder's file does not exist.
        clock.advance(61);
        Login other = login(thirdPhone);
        admin.grant(founder.token, client, founderToken, other.account, AdminFunction.ADMISSION, "STAFFING");
        char[] otherToken = openSession(other);
        jdbc.update("INSERT INTO admin_staff_post (gate_hash,account_id,post,post_level,assigned_at,assigned_by) VALUES (?,?,'SUPPLEANT','CHEF',NOW(6),?)",
                gate, other.account.toString(), founder.account.toString());
        assertTrue(current.reviews.workItems(other.token, client, otherToken).isEmpty());
        assertAdmission(AdmissionException.Code.NOT_FOUND, () -> current.reviews.detail(other.token, client, otherToken, own));
        for (String action : List.of("approve", "refuse", "request_correction")) {
            assertAdmission(AdmissionException.Code.NOT_FOUND, () -> current.reviews.decide(other.token, client, otherToken, own, UUID.randomUUID(),
                    mine.application().version(), action, "approve".equals(action) ? "APPROVED_WITH_WAIVER" : "refuse".equals(action) ? "VEHICLE_NOT_ELIGIBLE" : "MISSING_ITEMS",
                    null, List.of(), List.of()));
        }
        assertEquals("submitted", jdbc.queryForObject("SELECT state FROM driver_application WHERE gate_hash=? AND id=?", String.class, gate, own.toString()));
        // The reasons that carry an approval without identity or licence belong to the server: never accepted in a request.
        assertThrows(AdmissionException.class, () -> current.reviews.decide(founder.token, client, founderToken, own, UUID.randomUUID(),
                mine.application().version(), "approve", "APPROVED_WITHOUT_ID_AND_LICENCE", null, List.of(), List.of()));
        UUID key = UUID.randomUUID();
        var approval = current.reviews.decide(founder.token, client, founderToken, own, key, mine.application().version(),
                "approve", "APPROVED_WITH_WAIVER", null, List.of(), List.of());
        assertEquals("APPROVED_WITH_WAIVER", approval.reasonCode(), "the candidate never reads an internal code");
        // The right of use was never declared: its authorization is set aside too, or the car completed later would block him.
        assertEquals(Set.of("IDENTITY", "DRIVING_LICENCE", "REGISTRATION_CERTIFICATE", "INSURANCE", "USE_AUTHORIZATION"),
                approval.waivers().stream().map(AdmissionReviewService.Waiver::code).collect(Collectors.toSet()));
        assertEquals("APPROVED_WITHOUT_ID_AND_LICENCE", jdbc.queryForObject("SELECT reason_code FROM admission_decision WHERE gate_hash=?", String.class, gate));
        assertEquals(Set.of("DRIVER_APPROVED_INCOMPLETE:APPROVED_WITHOUT_ID_AND_LICENCE", "DRIVER_OWN_FILE_DECIDED:APPROVED"), audited(approval.decisionId()));
        assertTrue(current.reviews.decide(founder.token, client, founderToken, own, key, mine.application().version(),
                "approve", "APPROVED_WITH_WAIVER", null, List.of(), List.of()).idempotentReplay(), "a second click changes nothing");
        assertEquals(2, audited(approval.decisionId()).size());
        assertEquals(approval.waivers(), current.reviews.candidateDecisions(founder.token, client, own).getLast().waivers());
        var access = new com.waka.drivers.DriverAccessService(sessions, current.applications).access(founder.token, client);
        assertEquals("provisional", access.access(), "he may work at once");
        assertTrue(access.documentsToRenew().isEmpty());
        assertNull(access(founder).offeredSeats(), "no seats declared: no request can reach him yet");

        // He completes his car after the approval, one part then the other, and never rewrites what is declared.
        var empty = current.applications.readCurrent(founder.token, client);
        var part = new VehicleFields("Toyota", null, null, null, "LT 482 KM", 5, 4, null);
        var partial = current.applications.updateVehicle(founder.token, client, own, UUID.randomUUID(), empty.version(), part);
        assertEquals("approved", partial.state());
        assertEquals(4, access(founder).offeredSeats());
        for (var changed : List.of(car("holder", "CE 911 AB"), new VehicleFields("Toyota", "Yaris", null, null, "LT 482 KM", 5, 3, null),
                new VehicleFields("Toyota", "Yaris", null, null, "LT 482 KM", null, 4, null))) {
            assertAdmission(AdmissionException.Code.NOT_EDITABLE, () -> current.applications.updateVehicle(founder.token, client, own,
                    UUID.randomUUID(), partial.version(), changed));
        }
        var full = new VehicleFields("Toyota", "Yaris", 2018, "Gris", "LT 482 KM", 5, 4, "authorized_use");
        var completed = current.applications.updateVehicle(founder.token, client, own, UUID.randomUUID(), partial.version(), full);
        assertTrue(completed.missingVehicleFields().isEmpty());
        assertEquals("provisional", new com.waka.drivers.DriverAccessService(sessions, current.applications).access(founder.token, client).access(),
                "the owner's authorization, asked only now, was waived with the rest");
        assertAdmission(AdmissionException.Code.NOT_EDITABLE, () -> current.applications.updateVehicle(founder.token, client, own,
                UUID.randomUUID(), completed.version(), full), "a complete car is closed");
    }

    /**
     * Founder, 24 December 2026 (« je n'arrive pas à avoir la main sur certains fichiers »): a file started but not sent
     * opens for him alone, its photos and pieces too, each reading in the journal; nobody decides it before its sending.
     */
    @Test void theFounderAloneReadsAFileNotSentYetAndNobodyDecidesIt() {
        Login driver = login(candidatePhone);
        UUID app = current.applications.create(driver.token, client, UUID.randomUUID(), "private").applicationId();
        UUID identity = upload(current, driver, app, "IDENTITY").documentId();
        UUID photo = photos.upload(driver.token, client, app, "PH01", UUID.randomUUID(), "image/jpeg", jpeg).fileId();
        clock.advance(61);
        Login founder = login(agentPhone);
        admin.bootstrapFounder(founder.account, Set.of(AdminFunction.ADMISSION, AdminFunction.HABILITATIONS));
        char[] founderToken = openSession(founder);
        assertTrue(current.reviews.workItems(founder.token, client, founderToken).isEmpty(), "it waits for nobody");
        var detail = current.reviews.detail(founder.token, client, founderToken, app);
        assertEquals("draft", detail.application().state());
        assertNull(detail.submittedAt());
        assertEquals(photo, detail.photos().getFirst().fileId());
        assertTrue(photos.examinationContent(founder.token, client, founderToken, photo).jpeg().length > 0);
        assertTrue(current.documents.examinationContent(founder.token, client, founderToken, identity).jpeg().length > 0);
        assertEquals(2, jdbc.queryForObject("SELECT COUNT(*) FROM audit_event WHERE event_type='PRIVATE_FILE_READ' AND actor_ref=? AND object_ref IN (?,?)",
                Integer.class, founder.account.toString(), photo.toString(), identity.toString()));
        for (String action : List.of("approve", "refuse", "request_correction")) {
            assertAdmission(AdmissionException.Code.NOT_FOUND, () -> current.reviews.decide(founder.token, client, founderToken, app,
                    UUID.randomUUID(), detail.application().version(), action, "APPROVED_WITH_WAIVER", null, List.of(), List.of()), action);
        }
        clock.advance(61);
        Login agent = login(thirdPhone);
        jdbc.update("INSERT INTO admin_grant (gate_hash,id,account_id,admin_function,granted_at,granted_by,reason_code) VALUES (?,?,?,?,NOW(6),'TEST','TEST')",
                gate, UUID.randomUUID().toString(), agent.account.toString(), "ADMISSION");
        char[] agentToken = openSession(agent);
        for (String[] post : new String[][] { null, { "EXAMINATEUR", "CHEF" }, { "SUPPLEANT", "CHEF" } }) {
            if (post != null) post(agent, post[0], post[1]);
            String who = post == null ? "examiner" : post[0];
            assertTrue(current.reviews.workItems(agent.token, client, agentToken).isEmpty(), who);
            assertAdmission(AdmissionException.Code.NOT_FOUND, () -> current.reviews.detail(agent.token, client, agentToken, app), who);
            assertFile(FileException.Code.NOT_FOUND, () -> photos.examinationContent(agent.token, client, agentToken, photo), who);
            assertFile(FileException.Code.NOT_FOUND, () -> current.documents.examinationContent(agent.token, client, agentToken, identity), who);
        }
    }

    private PersistentDriverApplicationService.AccessBasis access(Login driver) {
        return new org.springframework.transaction.support.TransactionTemplate(manager).execute(s ->
                current.applications.accessBasisLocked(driver.account, clock.instant()));
    }

    @Test void theFounderApprovesWithoutTheLicenceOnlyAndTheIdentityStillCounts() {
        Login driver = login(candidatePhone);
        UUID app = current.applications.create(driver.token, client, UUID.randomUUID(), "private").applicationId();
        UUID identity = upload(current, driver, app, "IDENTITY").documentId();
        current.applications.submit(driver.token, client, app, UUID.randomUUID(), 1, FileAnswers.NOT_NOW);
        clock.advance(61);
        Login founder = login(agentPhone);
        admin.bootstrapFounder(founder.account, Set.of(AdminFunction.ADMISSION, AdminFunction.HABILITATIONS));
        char[] founderToken = openSession(founder);
        var detail = current.reviews.detail(founder.token, client, founderToken, app);
        assertFalse(detail.own());
        var approval = current.reviews.decide(founder.token, client, founderToken, app, UUID.randomUUID(), detail.application().version(),
                "approve", "APPROVED_WITH_WAIVER", null, List.of(), allDocuments(detail, "acceptable"));
        assertEquals("APPROVED_WITHOUT_LICENCE", jdbc.queryForObject("SELECT reason_code FROM admission_decision WHERE gate_hash=?", String.class, gate));
        assertEquals(Set.of("DRIVER_APPROVED_INCOMPLETE:APPROVED_WITHOUT_LICENCE"), audited(approval.decisionId()));
        var access = new com.waka.drivers.DriverAccessService(sessions, current.applications);
        assertEquals("provisional", access.access(driver.token, client).access());
        // Only what he did without is let through: the identity he accepted still expires.
        jdbc.update("UPDATE driver_document SET valid_until='2020-01-01' WHERE gate_hash=? AND id=?", gate, identity.toString());
        var expired = access.access(driver.token, client);
        assertEquals("new_reservations_blocked", expired.access());
        assertEquals(List.of("IDENTITY"), expired.documentsToRenew());
    }

    @Test void theDeputyAndTheChiefExaminerApproveWithoutAReasonButNeverWithoutIdentityAndLicence() {
        Login driver = login(candidatePhone);
        UUID app = current.applications.create(driver.token, client, UUID.randomUUID(), "private").applicationId();
        upload(current, driver, app, "IDENTITY");
        current.applications.submit(driver.token, client, app, UUID.randomUUID(), 1, FileAnswers.NOT_NOW);
        clock.advance(61);
        Login agent = login(agentPhone);
        char[] adminToken = adminSession(agent);
        java.util.function.Supplier<AdmissionReviewService.Detail> read = () -> current.reviews.detail(agent.token, client, adminToken, app);
        java.util.function.Supplier<AdmissionReviewService.Decision> approve = () -> {
            var detail = read.get();
            return current.reviews.decide(agent.token, client, adminToken, app, UUID.randomUUID(), detail.application().version(),
                    "approve", "APPROVED_WITH_WAIVER", null, List.of(), allDocuments(detail, "acceptable"));
        };
        for (String[] post : new String[][] { { "EXAMINATEUR", "CHEF" }, { "SUPPLEANT", "CHEF" } }) {
            post(agent, post[0], post[1]);
            assertEquals("chief", read.get().approvalLevel());
            assertAdmission(AdmissionException.Code.INCOMPLETE, approve::get, "no licence: " + post[0]);
        }
        assertEquals("submitted", current.applications.read(driver.token, client, app).state(), "nothing was written");
        assertEquals(0, jdbc.queryForObject("SELECT COUNT(*) FROM admission_decision WHERE gate_hash=?", Integer.class, gate));

        // The driver adds his licence: the file is sent back to him first, then again.
        var detail = read.get();
        current.reviews.decide(agent.token, client, adminToken, app, UUID.randomUUID(), detail.application().version(),
                "request_correction", "MISSING_ITEMS", "Il manque ton permis.", List.of(), List.of());
        upload(current, driver, app, "DRIVING_LICENCE");
        current.applications.submit(driver.token, client, app, UUID.randomUUID(), current.applications.readCurrent(driver.token, client).version(), FileAnswers.NOT_NOW);

        // An ordinary examiner needs what is asked before the sending (K97): no car, no plate, no photo here.
        post(agent, "EXAMINATEUR", "MEMBRE");
        assertEquals("examiner", read.get().approvalLevel());
        assertAdmission(AdmissionException.Code.INCOMPLETE, approve::get, "nothing of the car was given");
        // Judged « to correct », a licence does not count as provided.
        post(agent, "EXAMINATEUR", "CHEF");
        var again = read.get();
        var judged = again.requirements().stream().filter(r -> r.documentId() != null).map(r -> EndDates.judged(r,
                r.code().equals("DRIVING_LICENCE") ? "to_correct" : "acceptable", r.code().equals("DRIVING_LICENCE") ? "DOCUMENT_UNREADABLE" : null)).toList();
        assertAdmission(AdmissionException.Code.INCOMPLETE, () -> current.reviews.decide(agent.token, client, adminToken, app, UUID.randomUUID(),
                again.application().version(), "approve", "APPROVED_WITH_WAIVER", null, List.of(), judged));
        assertAdmission(AdmissionException.Code.INCOMPLETE, () -> current.reviews.decide(agent.token, client, adminToken, app, UUID.randomUUID(),
                again.application().version(), "approve", "APPROVED_WITH_WAIVER", null, List.of(), List.of()), "nor one nobody judged");

        var approval = approve.get();
        assertEquals(Set.of("REGISTRATION_CERTIFICATE:RESPONSIBLE_DECISION", "INSURANCE:RESPONSIBLE_DECISION",
                "USE_AUTHORIZATION:RESPONSIBLE_DECISION"),
                approval.waivers().stream().map(w -> w.code() + ":" + w.reasonCode()).collect(Collectors.toSet()));
        assertEquals(Set.of("DRIVER_APPROVED_INCOMPLETE:APPROVED_WITH_WAIVER"), audited(approval.decisionId()), "no photo, no video, no car details");
        assertEquals("provisional", new com.waka.drivers.DriverAccessService(sessions, current.applications).access(driver.token, client).access());
    }

    /** Founder, 16 December 2026 (« verifie que tu as rendu impossible une trafication »): the access to the database raises nobody. */
    @Test void aPostRaisedByHandInTheDatabaseRaisesNothing() {
        Login driver = login(candidatePhone);
        UUID app = current.applications.create(driver.token, client, UUID.randomUUID(), "private").applicationId();
        current.applications.submit(driver.token, client, app, UUID.randomUUID(), 1, FileAnswers.NOT_NOW);
        clock.advance(61);
        Login agent = login(agentPhone);
        char[] adminToken = adminSession(agent);
        post(agent, "EXAMINATEUR", "MEMBRE");
        byte[] key = new byte[32];
        new SecureRandom().nextBytes(key);
        com.waka.finance.LedgerGuard.open(jdbc, manager, gate, key, clock); // what is there this day is sealed as it is
        assertEquals("examiner", current.reviews.detail(agent.token, client, adminToken, app).approvalLevel());
        for (String post : List.of("EXAMINATEUR", "SUPPLEANT")) {
            assertEquals(1, jdbc.update("UPDATE admin_staff_post SET post=?,post_level='CHEF' WHERE gate_hash=? AND account_id=?", post, gate, agent.account.toString()));
            assertEquals("examiner", current.reviews.detail(agent.token, client, adminToken, app).approvalLevel(), post);
        }
        com.waka.finance.MoneySeals.seal(jdbc, gate, com.waka.finance.MoneySeals.Kind.POST, agent.account.toString());
        assertEquals("chief", current.reviews.detail(agent.token, client, adminToken, app).approvalLevel(), "given by the server, it counts");
        // Taken away by the server: the same row put back, or left there, gives nothing any more.
        com.waka.finance.MoneySeals.sealNone(jdbc, gate, com.waka.finance.MoneySeals.Kind.POST, agent.account.toString());
        assertEquals("examiner", current.reviews.detail(agent.token, client, adminToken, app).approvalLevel());
    }

    @Test void aChiefNeverSeesNorDecidesHisOwnFile() {
        Login chief = login(agentPhone);
        UUID own = readyFile(current, chief, "private", "holder", "AB 12-CD", false);
        char[] adminToken = adminSession(chief);
        UUID photo = UUID.fromString(jdbc.queryForObject("SELECT id FROM vehicle_photo WHERE gate_hash=? LIMIT 1", String.class, gate));
        UUID document = UUID.fromString(jdbc.queryForObject("SELECT id FROM driver_document WHERE gate_hash=? LIMIT 1", String.class, gate));
        for (String post : List.of("EXAMINATEUR", "SUPPLEANT")) {
            post(chief, post, "CHEF");
            assertTrue(current.reviews.workItems(chief.token, client, adminToken).isEmpty());
            assertAdmission(AdmissionException.Code.CONFLICT_OF_INTEREST, () -> current.reviews.detail(chief.token, client, adminToken, own));
            assertAdmission(AdmissionException.Code.CONFLICT_OF_INTEREST, () -> current.reviews.decide(chief.token, client, adminToken, own,
                    UUID.randomUUID(), 3, "approve", "APPROVED_WITH_WAIVER", null, List.of(), List.of()));
            assertFile(FileException.Code.NOT_FOUND, () -> photos.examinationContent(chief.token, client, adminToken, photo));
            assertFile(FileException.Code.NOT_FOUND, () -> current.documents.examinationContent(chief.token, client, adminToken, document));
        }
        // The founder opens his own pieces as an examiner, and each reading is written.
        jdbc.update("INSERT INTO admin_grant (gate_hash,id,account_id,admin_function,granted_at,granted_by,reason_code) VALUES (?,?,?,?,NOW(6),'TEST','TEST')",
                gate, UUID.randomUUID().toString(), chief.account.toString(), "HABILITATIONS");
        assertTrue(photos.examinationContent(chief.token, client, adminToken, photo).jpeg().length > 0);
        assertTrue(current.documents.examinationContent(chief.token, client, adminToken, document).jpeg().length > 0);
        assertEquals(2, jdbc.queryForObject("SELECT COUNT(*) FROM audit_event WHERE event_type='PRIVATE_FILE_READ' AND object_ref IN (?,?)",
                Integer.class, photo.toString(), document.toString()));
    }

    /**
     * Founder, 26 December 2026 (« il faut retravailler les papiers demandé pour valider un compte chauffeur », « réduit le
     * au stricte minimum »), K97: what is asked before the sending is also enough for any examiner to approve.
     */
    @Test void anyExaminerApprovesWithOnlyWhatIsAskedBeforeTheSending() {
        Login driver = login(candidatePhone);
        UUID app = current.applications.create(driver.token, client, UUID.randomUUID(), "taxi").applicationId();
        current.applications.updateVehicle(driver.token, client, app, UUID.randomUUID(), 1,
                new VehicleFields("Toyota", "Corolla", null, "Jaune", "CE 31-TX", null, 4, null));
        photos.upload(driver.token, client, app, "PH01", UUID.randomUUID(), "image/jpeg", jpeg);
        upload(current, driver, app, "IDENTITY");
        upload(current, driver, app, "DRIVING_LICENCE");
        current.applications.submit(driver.token, client, app, UUID.randomUUID(), 2, FileAnswers.NOT_NOW);
        clock.advance(61);
        Login agent = login(agentPhone);
        char[] adminToken = adminSession(agent);
        var detail = current.reviews.detail(agent.token, client, adminToken, app);
        assertEquals("chief", detail.approvalLevel(), "his page asks no reason for what comes later");
        interface Attempt { AdmissionReviewService.Decision with(List<AdmissionReviewService.PhotoReview> views, List<AdmissionReviewService.DocumentReview> pieces); }
        Attempt approve = (views, pieces) -> current.reviews.decide(agent.token, client, adminToken, app, UUID.randomUUID(),
                detail.application().version(), "approve", "APPROVED_WITH_WAIVER", null, views, pieces);
        var front = allPhotos(detail, "acceptable");
        var papers = allDocuments(detail, "acceptable");
        assertAdmission(AdmissionException.Code.INCOMPLETE, () -> approve.with(List.of(), papers), "the front photo was judged by nobody");
        assertAdmission(AdmissionException.Code.INCOMPLETE, () -> approve.with(List.of(new AdmissionReviewService.PhotoReview("PH01",
                front.getFirst().fileId(), "to_correct", "PLATE_UNREADABLE")), papers), "an unreadable plate");
        for (var missing : papers) {
            assertAdmission(AdmissionException.Code.INCOMPLETE, () -> approve.with(front,
                    papers.stream().filter(d -> d != missing).toList()), "identity and licence are always judged");
        }
        // The founder makes the insurance compulsory again: at once, for the files already sent too.
        askedBefore(driver, "registration", "PH01", "IDENTITY", "DRIVING_LICENCE", "INSURANCE");
        assertEquals("examiner", current.reviews.detail(agent.token, client, adminToken, app).approvalLevel());
        assertAdmission(AdmissionException.Code.INCOMPLETE, () -> approve.with(front, papers), "insurance asked before");
        askedBefore(driver, "registration", "PH01", "IDENTITY", "DRIVING_LICENCE", "year");
        assertAdmission(AdmissionException.Code.INCOMPLETE, () -> approve.with(front, papers), "an information of the car asked before");
        jdbc.update("DELETE FROM driver_file_step_setting WHERE gate_hash=?", gate);
        assertEquals("submitted", current.applications.read(driver.token, client, app).state(), "nothing was written");
        assertEquals(0, jdbc.queryForObject("SELECT COUNT(*) FROM admission_decision WHERE gate_hash=?", Integer.class, gate));

        var approval = approve.with(front, papers);
        assertEquals("approved", current.applications.read(driver.token, client, app).state());
        assertEquals(Set.of("REGISTRATION_CERTIFICATE", "INSURANCE", "TECHNICAL_INSPECTION", "TRANSPORT_LICENCE", "PUBLIC_TRANSPORT_CARD",
                "USE_AUTHORIZATION"), approval.waivers().stream().map(AdmissionReviewService.Waiver::code).collect(Collectors.toSet()));
        assertTrue(approval.waivers().stream().allMatch(w -> "RESPONSIBLE_DECISION".equals(w.reasonCode())));
        assertEquals(Set.of("DRIVER_APPROVED_INCOMPLETE:APPROVED_WITH_WAIVER"), audited(approval.decisionId()));
        assertEquals("active", new com.waka.drivers.DriverAccessService(sessions, current.applications).access(driver.token, client).access());
    }
    /** K97: what somebody already refused or sent back never goes through in silence, even when it is only asked afterwards. */
    @Test void aRefusedVideoOrAPieceSentBackStopsAnOrdinaryExaminerEvenWhenAskedAfterwards() {
        Login driver = login(candidatePhone);
        UUID app = current.applications.create(driver.token, client, UUID.randomUUID(), "private").applicationId();
        current.applications.updateVehicle(driver.token, client, app, UUID.randomUUID(), 1,
                new VehicleFields("Toyota", "Corolla", null, "Grise", "CE 32-TX", null, 4, null));
        photos.upload(driver.token, client, app, "PH01", UUID.randomUUID(), "image/jpeg", jpeg);
        photos.upload(driver.token, client, app, "PH03", UUID.randomUUID(), "image/jpeg", jpeg);
        for (String code : List.of("IDENTITY", "DRIVING_LICENCE", "INSURANCE")) upload(current, driver, app, code);
        current.applications.submit(driver.token, client, app, UUID.randomUUID(), 2, FileAnswers.NOT_NOW);
        clock.advance(61);
        Login agent = login(agentPhone);
        char[] adminToken = adminSession(agent);
        java.util.function.Supplier<AdmissionReviewService.Detail> read = () -> current.reviews.detail(agent.token, client, adminToken, app);
        // Whatever he leaves out of his decision is still known to the server.
        interface Attempt { AdmissionReviewService.Decision without(String... silent); }
        Attempt approve = silent -> {
            var detail = read.get();
            var quiet = Set.of(silent);
            var ids = detail.requirements().stream().filter(r -> quiet.contains(r.code())).map(RequirementStatus::documentId).collect(Collectors.toSet());
            return current.reviews.decide(agent.token, client, adminToken, app, UUID.randomUUID(), detail.application().version(), "approve",
                    "APPROVED_WITH_WAIVER", null, allPhotos(detail, "acceptable").stream().filter(p -> !quiet.contains(p.view())).toList(),
                    allDocuments(detail, "acceptable").stream().filter(d -> !ids.contains(d.documentId())).toList());
        };
        // The person of the video is not the one of the card.
        jdbc.update("INSERT INTO identity_video (gate_hash,id,account_id,current_marker,state,reason_code,container,byte_size,duration_ms,width,height,"
                + "consent_version,key_id,request_mac,payload_mac,created_at,decided_at,decided_by) VALUES (?,?,?,1,'refused','PERSON_MISMATCH','mp4',4096,8000,1280,720,"
                + "'identity-video-v1','fixture',?,?,NOW(6),NOW(6),?)",
                gate, UUID.randomUUID().toString(), driver.account.toString(), "c".repeat(64), "d".repeat(64), agent.account.toString());
        assertEquals("refused", read.get().identityVideo().state());
        assertEquals("examiner", read.get().approvalLevel());
        assertAdmission(AdmissionException.Code.IDENTITY_VIDEO_REQUIRED, approve::without, "a refused video waits for another one");
        jdbc.update("DELETE FROM identity_video WHERE gate_hash=?", gate);
        assertEquals("chief", read.get().approvalLevel());

        // The insurance and a photo asked afterwards are sent back; he sends the file again without changing anything.
        var first = read.get();
        var judged = first.requirements().stream().filter(r -> r.documentId() != null).map(r -> EndDates.judged(r,
                r.code().equals("INSURANCE") ? "to_correct" : "acceptable", r.code().equals("INSURANCE") ? "DOCUMENT_FALSIFIED" : null)).toList();
        current.reviews.decide(agent.token, client, adminToken, app, UUID.randomUUID(), first.application().version(), "request_correction",
                "DOCUMENT_TO_REPLACE", null, first.photos().stream().map(p -> new AdmissionReviewService.PhotoReview(p.view(), p.fileId(),
                        p.view().equals("PH03") ? "to_correct" : "acceptable", p.view().equals("PH03") ? "PHOTO_VEHICLE_MISMATCH" : null)).toList(), judged);
        current.applications.submit(driver.token, client, app, UUID.randomUUID(), current.applications.readCurrent(driver.token, client).version(),
                List.of(new PersistentDriverApplicationService.Declaration("INSURANCE", "unable")));
        assertEquals("chief", read.get().approvalLevel(), "judged again, they would be enough: his page still lets him approve");
        assertAdmission(AdmissionException.Code.INCOMPLETE, () -> approve.without("INSURANCE", "PH03"), "both were sent back");
        assertAdmission(AdmissionException.Code.INCOMPLETE, () -> approve.without("INSURANCE"), "the insurance was sent back");
        assertAdmission(AdmissionException.Code.INCOMPLETE, () -> approve.without("PH03"), "the photo was sent back");

        // An out of date paper is never « acceptable », asked before or not.
        UUID insurance = documentOf(read.get().requirements(), "INSURANCE");
        jdbc.update("UPDATE driver_document SET valid_until='2020-01-01' WHERE gate_hash=? AND id=?", gate, insurance.toString());
        assertAdmission(AdmissionException.Code.PIECE_EXPIRED, approve::without, "out of date");
        jdbc.update("UPDATE driver_document SET valid_until=? WHERE gate_hash=? AND id=?", nextYear, gate, insurance.toString());
        assertEquals("submitted", current.applications.read(driver.token, client, app).state(), "nothing was written");

        // Looked at again and found good: approved.
        assertEquals("approve", approve.without().action());
        assertEquals("approved", current.applications.read(driver.token, client, app).state());
    }
    private void askedBefore(Login author, String... items) {
        jdbc.update("DELETE FROM driver_file_step_setting WHERE gate_hash=?", gate);
        jdbc.update("INSERT INTO driver_file_step_setting (gate_hash,before_items,updated_at,updated_by) VALUES (?,?,NOW(6),?)",
                gate, String.join(",", items), author.account.toString());
    }
    private void post(Login agent, String post, String level) {
        jdbc.update("DELETE FROM admin_staff_post WHERE gate_hash=? AND account_id=?", gate, agent.account.toString());
        jdbc.update("INSERT INTO admin_staff_post (gate_hash,account_id,post,post_level,assigned_at,assigned_by) VALUES (?,?,?,?,NOW(6),?)",
                gate, agent.account.toString(), post, level, agent.account.toString());
    }
    private Set<String> audited(UUID decision) {
        return Set.copyOf(jdbc.query("SELECT event_type,reason_code FROM audit_event WHERE object_type='admission_decision' AND object_ref=?",
                (rs, n) -> rs.getString(1) + ":" + rs.getString(2), decision.toString()));
    }

    @Test void renewalReusesValidPiecesAndVehiclePiecesFollowTheRegistration() {
        Login candidate = login(candidatePhone);
        UUID first = readyFile(established, candidate, "taxi", "holder", "AB 12-CD", true);
        clock.advance(61);
        Login agent = login(agentPhone);
        char[] adminToken = adminSession(agent);
        var detail = established.reviews.detail(agent.token, client, adminToken, first);
        established.reviews.decide(agent.token, client, adminToken, first, UUID.randomUUID(), detail.application().version(),
                "refuse", "VEHICLE_NOT_ELIGIBLE", null, List.of(), allDocuments(detail, "acceptable"));

        UUID second = established.applications.create(candidate.token, client, UUID.randomUUID(), "taxi").applicationId();
        established.applications.updateVehicle(candidate.token, client, second, UUID.randomUUID(), 1, car("holder", "AB 12-CD"));
        var sameVehicle = established.applications.requirements(candidate.token, client, second);
        assertTrue(sameVehicle.stream().allMatch(RequirementStatus::satisfied), "every valid accepted piece is reused, nothing uploaded again");

        established.applications.updateVehicle(candidate.token, client, second, UUID.randomUUID(), 2, car("holder", "CD 34-EF"));
        var otherVehicle = established.applications.requirements(candidate.token, client, second);
        Map<String, Boolean> satisfied = otherVehicle.stream().collect(Collectors.toMap(RequirementStatus::code, RequirementStatus::satisfied));
        assertTrue(satisfied.get("IDENTITY") && satisfied.get("DRIVING_LICENCE"), "person pieces follow the person");
        assertFalse(satisfied.get("REGISTRATION_CERTIFICATE") || satisfied.get("INSURANCE"), "vehicle pieces follow the registration");

        clock.advance(Duration.ofDays(400).toSeconds());
        Login later = login(candidatePhone);
        var expired = established.applications.requirements(later.token, client, second);
        assertTrue(statusOf(expired, "IDENTITY").expired(), "an expired piece must be provided again");
        assertFalse(statusOf(expired, "IDENTITY").satisfied());
    }

    @Test void agentScopeConflictsAndFunctionAreEnforced() {
        Login agent = login(agentPhone);
        UUID own = readyFile(v1, agent, "taxi", "holder", "AB 12-CD", false);
        char[] adminToken = adminSession(agent);
        assertTrue(v1.reviews.workItems(agent.token, client, adminToken).isEmpty(), "own file never listed");
        assertAdmission(AdmissionException.Code.CONFLICT_OF_INTEREST, () -> v1.reviews.detail(agent.token, client, adminToken, own));
        UUID ownDocument = UUID.fromString(jdbc.queryForObject("SELECT id FROM driver_document WHERE gate_hash=? LIMIT 1", String.class, gate));
        assertFile(FileException.Code.NOT_FOUND, () -> v1.documents.examinationContent(agent.token, client, adminToken, ownDocument));

        clock.advance(61);
        Login candidate = login(candidatePhone);
        UUID draft = v1.applications.create(candidate.token, client, UUID.randomUUID(), "taxi").applicationId();
        UUID draftDocument = upload(v1, candidate, draft, "IDENTITY").documentId();
        assertFile(FileException.Code.NOT_FOUND, () -> v1.documents.examinationContent(agent.token, client, adminToken, draftDocument),
                "pieces of a candidate who never submitted stay private");
        assertFile(FileException.Code.NOT_FOUND, () -> v1.documents.content(candidate.token, client, ownDocument));
        assertTrue(v1.documents.content(candidate.token, client, draftDocument).jpeg().length > 0);

        clock.advance(61);
        Login auditor = login(thirdPhone);
        jdbc.update("INSERT INTO admin_grant (gate_hash,id,account_id,admin_function,granted_at,granted_by,reason_code) VALUES (?,?,?,?,NOW(6),'TEST','TEST')",
                gate, UUID.randomUUID().toString(), auditor.account.toString(), "AUDIT");
        char[] auditorToken = openSession(auditor);
        assertAdmission(AdmissionException.Code.NOT_AUTHORIZED, () -> v1.reviews.workItems(auditor.token, client, auditorToken));
        assertFile(FileException.Code.NOT_AUTHORIZED, () -> v1.documents.examinationContent(auditor.token, client, auditorToken, ownDocument));
    }

    /** A complete, submitted file; {@code allPieces} also uploads the optional requirements. */
    /**
     * Founder, 4 and 5 December 2026: the driver chosen for a ride is alerted on his phone; when nobody online can take
     * the client, the drivers who went offline around are invited (only their area to about 1 km is kept, and each can
     * turn it off); a client's intercity request reaches the drivers of that trip, and a voyage that answers it tells
     * the client. Pushes are captured in memory, never sent.
     */
    @Test void driverAlertsReachTheChosenDriverThoseAroundAndTheIntercityDrivers() {
        Login driver = login(candidatePhone);
        UUID app = readyFile(current, driver, "taxi", "holder", "RS 11-AB", false);
        clock.advance(61);
        Login agent = login(agentPhone);
        char[] adminToken = adminSession(agent);
        var detail = current.reviews.detail(agent.token, client, adminToken, app);
        var waivers = new ArrayList<AdmissionReviewService.Waiver>();
        for (String code : List.of("REGISTRATION_CERTIFICATE", "INSURANCE", "TECHNICAL_INSPECTION", "TRANSPORT_LICENCE", "PUBLIC_TRANSPORT_CARD")) {
            waivers.add(new AdmissionReviewService.Waiver(code, "TO_PROVIDE_AFTER_START"));
        }
        current.reviews.decide(agent.token, client, adminToken, app, UUID.randomUUID(), detail.application().version(), "approve",
                "ALL_CONDITIONS_MET", null, allPhotos(detail, "acceptable"), allDocuments(detail, "acceptable"), waivers);
        clock.advance(61);
        Login rider = login(thirdPhone);
        SecureRandom random = new SecureRandom();
        byte[] e1 = new byte[32], m1 = new byte[32], e2 = new byte[32], m2 = new byte[32], e3 = new byte[32], m3 = new byte[32],
                pe = new byte[32], pm = new byte[32], nmac = new byte[32], amac = new byte[32];
        for (byte[] k : new byte[][] { e1, m1, e2, m2, e3, m3, pe, pm, nmac, amac }) random.nextBytes(k);
        var fares = new com.waka.pricing.infrastructure.JdbcFareScheduleRepository(jdbc);
        var road = new com.waka.geo.RouteDistanceProvider() {
            @Override public java.math.BigDecimal roadDistanceMetres(com.waka.geo.GeoPoint a, com.waka.geo.GeoPoint b) { return new java.math.BigDecimal("7480"); }
            @Override public RoadRoute roadRoute(com.waka.geo.GeoPoint a, com.waka.geo.GeoPoint b) {
                return new RoadRoute(roadDistanceMetres(a, b), com.waka.geo.Polylines.encode(java.util.List.of(a, b)));
            }
        };
        var quotes = new com.waka.mobility.quote.PersistentQuoteService(sessions, jdbc, new com.waka.identity.profile.ProfileCrypto(e1, m1, "test-key", random),
                fares, "launch-v1", road, com.waka.geo.CircleServiceArea.LAUNCH, clock);
        var rides = new com.waka.mobility.ride.PersistentRideService(sessions, jdbc, current.applications, quotes, fares,
                (from, to) -> 420, new com.waka.identity.profile.ProfileCrypto(e2, m2, "test-key", random), clock);
        var voyages = new com.waka.mobility.voyage.PersistentVoyageService(sessions, jdbc, current.applications,
                new com.waka.identity.profile.ProfileCrypto(e3, m3, "test-key", random), clock);
        record Push(String phone, String kind, String title, String body) { }
        List<Push> pushes = new java.util.concurrent.CopyOnWriteArrayList<>();
        var push = new com.waka.notifications.PushSender() {
            @Override public Result send(String token, String title, String body) { pushes.add(new Push(token, "reminder", title, body)); return Result.SENT; }
            @Override public Result alert(String token, Alert alert) { pushes.add(new Push(token, alert.kind(), alert.title(), alert.body())); return Result.SENT; }
        };
        var notifications = new com.waka.notifications.NotificationService(sessions, jdbc, new com.waka.identity.profile.ProfileCrypto(pe, pm, "test-key", random),
                nmac, push, null, new com.waka.notifications.NotificationService.Settings(false, 0, 1000, "https://ouimoon.com"));
        // Sent at once here, so that the test sees them (in the server, a separate thread sends them).
        var alerts = new com.waka.notifications.DriverAlerts(sessions, jdbc, manager, current.applications, notifications, amac, Runnable::run, Runnable::run);
        rides.useAlerts(alerts);
        voyages.useAlerts(alerts);
        String driverPhone = "dP4nT2aB_UwC:APA91bH-telephone-du-chauffeur-0001", riderPhone = "eQ5oU3bC_VxD:APA91bH-telephone-de-la-cliente-0002";
        notifications.registerDevice(driver.token, client, driverPhone, "android");
        notifications.registerDevice(rider.token, client, riderPhone, "android");
        java.util.function.Function<String, List<Push>> to = phone -> pushes.stream().filter(p -> p.phone().equals(phone)).toList();
        var centre = new com.waka.geo.GeoPoint(new java.math.BigDecimal("3.848"), new java.math.BigDecimal("11.502"));
        var there = new com.waka.geo.GeoPoint(new java.math.BigDecimal("3.87"), new java.math.BigDecimal("11.52"));
        java.util.function.Supplier<com.waka.mobility.ride.PersistentRideService.SearchView> order = () -> {
            var quote = quotes.create(rider.token, client, UUID.randomUUID(), com.waka.mobility.quote.PersistentQuoteService.Mode.SHARED, 2, centre, there);
            return rides.search(rider.token, client, UUID.randomUUID(), quote.quoteId());
        };

        // K82: the decision on his file, silent, without the reason.
        alerts.fileDecided(driver.account, "refuse");
        assertEquals(List.of(new Push(driverPhone, "driver_file", "Ton dossier chauffeur n’est pas accepté", "Ouvre Ouimoon pour lire le motif et voir quoi faire.")), pushes);
        pushes.clear();

        // 1. Online: the chosen driver is alerted, with his share and the pickup time, nothing about the client.
        rides.presence(driver.token, client, true, centre);
        var first = order.get();
        assertTrue(first.proposalPending());
        var proposalAlert = to.apply(driverPhone);
        assertEquals(1, proposalAlert.size());
        assertEquals("ride_proposal", proposalAlert.getFirst().kind());
        assertEquals("Nouvelle course à 7 min", proposalAlert.getFirst().title());
        assertTrue(proposalAlert.getFirst().body().contains("1" + (char) 0x202F + "080 F"), "his share, R03: " + proposalAlert.getFirst().body());
        rides.readSearch(rider.token, client, first.searchId());
        assertEquals(1, to.apply(driverPhone).size(), "reading the search again sends no second alert");
        rides.cancelSearch(rider.token, client, first.searchId());

        // 2. Offline: his position is erased, only his area to about 1 km is kept, 12 hours.
        clock.advance(30);
        rides.presence(driver.token, client, false, null);
        assertNull(jdbc.queryForObject("SELECT position_cipher FROM driver_presence WHERE gate_hash=?", byte[].class, gate));
        assertEquals(List.of(384, 1150), jdbc.queryForList("SELECT cell_lat FROM driver_alert_area WHERE gate_hash=? UNION ALL SELECT cell_lng FROM driver_alert_area WHERE gate_hash=?",
                Integer.class, gate, gate));

        // 3. Nobody online: the drivers who went offline around are invited, once per search.
        clock.advance(60);
        var second = order.get();
        assertFalse(second.proposalPending());
        var nearby = to.apply(driverPhone).stream().filter(p -> p.kind().equals("nearby_client")).toList();
        assertEquals(1, nearby.size());
        assertEquals("Un client cherche une course près de toi", nearby.getFirst().title());
        assertFalse(nearby.getFirst().body().matches(".*[0-9].*"), "no place, price or name of the client");
        rides.readSearch(rider.token, client, second.searchId());
        rides.readSearch(rider.token, client, second.searchId());
        assertEquals(1, to.apply(driverPhone).stream().filter(p -> p.kind().equals("nearby_client")).count(), "one call per search");
        rides.cancelSearch(rider.token, client, second.searchId());
        clock.advance(120);
        var third = order.get();
        assertEquals(1, to.apply(driverPhone).stream().filter(p -> p.kind().equals("nearby_client")).count(), "a driver at most once every 10 minutes");
        rides.cancelSearch(rider.token, client, third.searchId());
        java.util.function.LongSupplier called = () -> to.apply(driverPhone).stream().filter(p -> p.kind().equals("nearby_client")).count();
        // The driver and the agent keep using the app (their sessions would end after 30 idle minutes).
        Runnable using = () -> { alerts.nearbyAlerts(driver.token, client); alerts.myRequests(agent.token, client); };
        using.run();
        clock.advance(11 * 60);
        rides.cancelSearch(rider.token, client, order.get().searchId());
        assertEquals(2, called.getAsLong(), "ten minutes later he may be called again");
        using.run();
        clock.advance(11 * 60);
        rides.cancelSearch(rider.token, client, order.get().searchId());
        assertEquals(3, called.getAsLong());
        using.run();
        clock.advance(11 * 60);
        rides.cancelSearch(rider.token, client, order.get().searchId());
        assertEquals(3, called.getAsLong(), "a client calls the drivers around three times an hour at most");
        using.run();
        assertTrue(to.apply(riderPhone).stream().noneMatch(p -> p.kind().equals("nearby_client")), "the client himself is never called");

        // 4. The driver turns it off: his area is forgotten at once, nothing more reaches him.
        assertTrue(alerts.nearbyAlerts(driver.token, client), "on by default");
        assertFalse(alerts.changeNearbyAlerts(driver.token, client, false));
        assertEquals(0, jdbc.queryForObject("SELECT COUNT(*) FROM driver_alert_area WHERE gate_hash=?", Integer.class, gate));
        rides.presence(driver.token, client, true, centre);
        rides.presence(driver.token, client, false, null);
        assertEquals(0, jdbc.queryForObject("SELECT COUNT(*) FROM driver_alert_area WHERE gate_hash=?", Integer.class, gate), "off: no area kept");
        assertTrue(alerts.changeNearbyAlerts(driver.token, client, true));
        rides.presence(driver.token, client, true, centre);
        assertEquals(0, jdbc.queryForObject("SELECT COUNT(*) FROM driver_alert_area WHERE gate_hash=?", Integer.class, gate), "online: the live position is used");

        // 4b. Still online, but his page is frozen: phone locked or Waze in front (founder, 15 December 2026). He used to be
        // neither proposed nor called. Called like a driver gone offline; back in Ouimoon, the ride is proposed to him.
        for (int i = 0; i < 6; i++) { using.run(); alerts.myRequests(rider.token, client); clock.advance(11 * 60); }
        rides.presence(driver.token, client, true, centre);
        long before = called.getAsLong();
        clock.advance(90);
        var frozen = order.get();
        assertFalse(frozen.proposalPending(), "without a fresh position, no ride is ever proposed");
        assertEquals(before + 1, called.getAsLong(), "the phone rings although the page is frozen");
        rides.readSearch(rider.token, client, frozen.searchId());
        assertEquals(before + 1, called.getAsLong(), "once per search");
        rides.presence(driver.token, client, true, centre);
        assertEquals(0, jdbc.queryForObject("SELECT COUNT(*) FROM driver_alert_area WHERE gate_hash=?", Integer.class, gate), "back in front: the live position is used");
        assertTrue(rides.readSearch(rider.token, client, frozen.searchId()).proposalPending(), "back in front, the same search reaches him");
        rides.cancelSearch(rider.token, client, frozen.searchId());

        // 5. Intercity: the driver made the trip before; the client's request reaches him, the prices stay his.
        Instant start = clock.instant().plus(Duration.ofDays(2));
        LocalDate day = start.atZone(ZoneId.of("Africa/Douala")).toLocalDate();
        var stops = List.of(new com.waka.mobility.voyage.PersistentVoyageService.Stop("Yaoundé, gare de Mvan", start),
                new com.waka.mobility.voyage.PersistentVoyageService.Stop("Edéa", start.plus(Duration.ofHours(3))),
                new com.waka.mobility.voyage.PersistentVoyageService.Stop("Douala, Akwa", start.plus(Duration.ofHours(4))));
        var prices = java.util.Map.of("0-1", 4000, "0-2", 6000, "1-2", 2000);
        voyages.publish(driver.token, client, UUID.randomUUID(), stops, 4, prices);
        UUID key = UUID.randomUUID();
        var request = alerts.request(rider.token, client, key, "YAOUNDE", "douala", day.plusDays(1), 2);
        assertEquals(1, request.driversAlerted());
        var intercity = to.apply(driverPhone).stream().filter(p -> p.kind().equals("voyage_request")).toList();
        assertEquals(1, intercity.size());
        // In the driver's own words (his stops), never the client's text.
        assertTrue(intercity.getFirst().body().startsWith("Yaoundé → Douala, "), intercity.getFirst().body());
        assertFalse(intercity.getFirst().body().contains("YAOUNDE") || intercity.getFirst().body().contains("douala"));
        assertEquals(request.requestId(), alerts.request(rider.token, client, key, "YAOUNDE", "douala", day.plusDays(1), 2).requestId(), "same key, same request");
        assertEquals(1, to.apply(driverPhone).stream().filter(p -> p.kind().equals("voyage_request")).count(), "a replay alerts nobody");
        java.util.function.Function<Runnable, com.waka.notifications.DriverAlerts.AlertException.Code> refused =
                action -> assertThrows(com.waka.notifications.DriverAlerts.AlertException.class, action::run).code();
        assertEquals(com.waka.notifications.DriverAlerts.AlertException.Code.IDEMPOTENCY_KEY_REUSED,
                refused.apply(() -> alerts.request(rider.token, client, key, "Yaoundé", "Kribi", day, 2)));
        assertEquals(com.waka.notifications.DriverAlerts.AlertException.Code.INVALID_REQUEST,
                refused.apply(() -> alerts.request(rider.token, client, UUID.randomUUID(), "Douala, Akwa", "DOUALA", day, 1)), "same town");
        assertEquals(com.waka.notifications.DriverAlerts.AlertException.Code.INVALID_REQUEST,
                refused.apply(() -> alerts.request(rider.token, client, UUID.randomUUID(), "Douala", "Kribi", day.minusDays(5), 1)), "a past day");
        assertEquals(com.waka.notifications.DriverAlerts.AlertException.Code.INVALID_REQUEST,
                refused.apply(() -> alerts.request(rider.token, client, UUID.randomUUID(), "Douala", "Kribi", day, 6)), "five passengers at most");
        assertEquals(com.waka.notifications.DriverAlerts.AlertException.Code.INVALID_REQUEST,
                refused.apply(() -> alerts.request(rider.token, client, UUID.randomUUID(), "<img src=x onerror=alert(1)>", "Kribi", day, 1)));

        // Another account neither sees nor cancels the client's request.
        assertTrue(alerts.myRequests(agent.token, client).isEmpty());
        assertEquals(com.waka.notifications.DriverAlerts.AlertException.Code.NOT_FOUND,
                refused.apply(() -> alerts.cancelRequest(agent.token, client, request.requestId())));
        assertEquals("open", alerts.myRequests(rider.token, client).getFirst().state());

        // 6. A voyage that answers it tells the client, once; a voyage the other way or another day does not.
        Instant next = start.plus(Duration.ofDays(1));
        voyages.publish(driver.token, client, UUID.randomUUID(), List.of(new com.waka.mobility.voyage.PersistentVoyageService.Stop("Douala", next),
                new com.waka.mobility.voyage.PersistentVoyageService.Stop("Yaoundé", next.plus(Duration.ofHours(4)))), 4, java.util.Map.of("0-1", 6000));
        assertTrue(to.apply(riderPhone).stream().noneMatch(p -> p.kind().equals("voyage_match")), "the other way");
        UUID publishKey = UUID.randomUUID();
        var answering = List.of(new com.waka.mobility.voyage.PersistentVoyageService.Stop("Yaoundé (Mvan)", next),
                new com.waka.mobility.voyage.PersistentVoyageService.Stop("Edéa", next.plus(Duration.ofHours(3))),
                new com.waka.mobility.voyage.PersistentVoyageService.Stop("Douala, Bonabéri", next.plus(Duration.ofHours(4))));
        voyages.publish(driver.token, client, publishKey, answering, 4, prices);
        var told = to.apply(riderPhone).stream().filter(p -> p.kind().equals("voyage_match")).toList();
        assertEquals(1, told.size());
        assertEquals("Un voyage pour ta demande", told.getFirst().title());
        // In the client's own words (his request), never the driver's text.
        assertTrue(told.getFirst().body().startsWith("YAOUNDE → douala, "), told.getFirst().body());
        assertFalse(told.getFirst().body().contains("Mvan") || told.getFirst().body().contains("Bonabéri"));
        voyages.publish(driver.token, client, publishKey, answering, 4, prices);
        assertEquals(1, to.apply(riderPhone).stream().filter(p -> p.kind().equals("voyage_match")).count(), "the same voyage tells the client once");

        // 7. Cancelled, it answers nothing more; the client publishes five open requests at most.
        assertEquals("cancelled", alerts.cancelRequest(rider.token, client, request.requestId()).state());
        assertEquals("cancelled", alerts.cancelRequest(rider.token, client, request.requestId()).state(), "naturally idempotent");
        for (int i = 0; i < 5; i++) alerts.request(rider.token, client, UUID.randomUUID(), "Douala", "Town " + (char) ('A' + i), day, 1);
        assertEquals(com.waka.notifications.DriverAlerts.AlertException.Code.TOO_MANY_REQUESTS,
                refused.apply(() -> alerts.request(rider.token, client, UUID.randomUUID(), "Douala", "Limbé", day, 1)));
        assertTrue(pushes.stream().noneMatch(p -> p.body().contains(thirdPhone) || p.body().contains("RS 11-AB")), "no phone number nor plate in any alert");

        // 8. The sweep keeps only what is still needed.
        clock.advance(Duration.ofDays(40).toSeconds());
        alerts.sweep(clock.instant());
        assertEquals(0, jdbc.queryForObject("SELECT COUNT(*) FROM voyage_request WHERE gate_hash=?", Integer.class, gate));
        assertEquals(0, jdbc.queryForObject("SELECT COUNT(*) FROM driver_alert_sent WHERE gate_hash=?", Integer.class, gate));
    }

    private UUID readyFile(Stack stack, Login owner, String category, String right, String plate, boolean allPieces) {
        UUID app = stack.applications.create(owner.token, client, UUID.randomUUID(), category).applicationId();
        stack.applications.updateVehicle(owner.token, client, app, UUID.randomUUID(), 1, car(right, plate));
        for (String view : AdmissionReviewService.VIEWS) photos.upload(owner.token, client, app, view, UUID.randomUUID(), "image/jpeg", jpeg);
        for (var requirement : stack.applications.requirements(owner.token, client, app)) {
            if (allPieces || requirement.requiredForSubmission()) upload(stack, owner, app, requirement.code());
        }
        IdentityVideoFixtures.accepted(jdbc, gate, owner.account, clock.instant());
        stack.applications.submit(owner.token, client, app, UUID.randomUUID(), 2, FileAnswers.NOT_NOW);
        return app;
    }
    private DriverDocumentService.DocumentView upload(Stack stack, Login owner, UUID app, String code) {
        return stack.documents.upload(owner.token, client, app, code, UUID.randomUUID(), "image/jpeg", jpeg, nextYear);
    }
    private static VehicleFields car(String right, String plate) {
        return new VehicleFields("Marque", "Modele", 2020, "Bleu", plate, 5, 4, right);
    }
    private List<String> declared(UUID app) {
        return jdbc.query("SELECT item_code,answer FROM admission_declaration WHERE gate_hash=? AND application_id=? ORDER BY item_code",
                (rs, n) -> rs.getString(1) + ":" + rs.getString(2), gate, app.toString());
    }
    private static List<String> codes(List<RequirementStatus> statuses) { return statuses.stream().map(RequirementStatus::code).toList(); }
    private static RequirementStatus statusOf(List<RequirementStatus> statuses, String code) {
        return statuses.stream().filter(s -> s.code().equals(code)).findFirst().orElseThrow();
    }
    private static UUID documentOf(List<RequirementStatus> statuses, String code) { return statusOf(statuses, code).documentId(); }
    private static List<AdmissionReviewService.PhotoReview> allPhotos(AdmissionReviewService.Detail detail, String result) {
        return detail.photos().stream().map(p -> new AdmissionReviewService.PhotoReview(p.view(), p.fileId(), result, null)).toList();
    }
    private static List<AdmissionReviewService.DocumentReview> allDocuments(AdmissionReviewService.Detail detail, String result) {
        return detail.requirements().stream().filter(r -> r.documentId() != null)
                .map(r -> EndDates.judged(r, result, null)).toList();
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
    private static void assertAdmission(AdmissionException.Code code, Runnable operation) { assertAdmission(code, operation, ""); }
    private static void assertAdmission(AdmissionException.Code code, Runnable operation, String reason) {
        assertEquals(code, assertThrows(AdmissionException.class, operation::run, reason).code(), reason);
    }
    private static void assertFile(FileException.Code code, Runnable operation) { assertFile(code, operation, ""); }
    private static void assertFile(FileException.Code code, Runnable operation, String reason) {
        assertEquals(code, assertThrows(FileException.class, operation::run, reason).code(), reason);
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
