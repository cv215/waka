package com.waka.identity.admin;

import com.waka.drivers.DriverAccessService;
import com.waka.identity.admission.ContactNumbers;
import com.waka.identity.admission.FiledDocuments;
import com.waka.identity.files.IdentityVideoFixtures;
import com.waka.identity.files.IdentityVideoService;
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
 * K100 and K101 on real MySQL (founder, 26 December 2026): the number to call a person back on, and the documents filed by
 * lot, town and person. Whose number it is comes from the session alone; the team reads one at a time, each reading in the
 * journal; the lots hold exactly what an examiner may already open.
 */
@EnabledIfEnvironmentVariable(named = "WAKA_VERIFY_MYSQL", matches = "true")
class NumbersAndLotsMySqlVerificationTest {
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
    private ContactNumbers numbers;
    private FiledDocuments lots;
    private IdentityVideoService videos;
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
        keys = new byte[13][32];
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
        numbers = new ContactNumbers(sessions, admin, jdbc, new ProfileCrypto(keys[11], keys[12], "test-key", random));
        lots = new FiledDocuments(sessions, admin, applications, profiles, jdbc);
        videos = new IdentityVideoService(sessions, jdbc, store, admin);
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
                jdbc.update("DELETE FROM audit_event WHERE object_type='identity_account' AND object_ref IN (SELECT id FROM identity_account WHERE gate_hash=?)", gate);
                for (String table : List.of("contact_number", "people_lookup", "admin_staff_post", "driver_piece_review", "identity_profile_command", "identity_profile",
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

    // ---- The number ----

    @Test void eachPersonGivesTheirOwnNumberInOneFormEncryptedAndTheOnesWhoSignUpNowHaveTo() {
        assertEquals(new ContactNumbers.View(null, null, false), numbers.mine(amina.token, client), "an account made before is only invited to");
        jdbc.update("UPDATE identity_account a JOIN contact_number_rule r ON r.id=1 SET a.created_at=r.since WHERE a.gate_hash=? AND a.id=?", gate, amina.account.toString());
        assertEquals(new ContactNumbers.View(null, null, true), numbers.mine(amina.token, client), "whoever signs up from now on has to");
        for (String wrong : List.of("", "   ", "650", "+237222000001", "222000001", "+0123456789", "+33 6", "amina", "<b>650000001</b>", "6500000012", "65000000\u0661",
                "+" + "1".repeat(16), "++33612345678", "650000001".repeat(6))) {
            assertPieces(AdmissionException.Code.INVALID_REQUEST, () -> numbers.give(amina.token, client, wrong, true));
        }
        assertPieces(AdmissionException.Code.INVALID_REQUEST, () -> numbers.give(amina.token, client, null, true));
        assertEquals(new ContactNumbers.View(null, null, true), numbers.mine(amina.token, client));
        for (String typed : List.of("650000001", "6 50 00 00 01", "+237 650-00-00-01", "00237650000001", "(650) 00.00.01")) {
            assertEquals(new ContactNumbers.View("+237650000001", true, false), numbers.give(amina.token, client, typed, true), typed);
        }
        assertEquals(new ContactNumbers.View("+33612345678", false, false), numbers.give(amina.token, client, "0033 6 12 34 56 78", false));
        assertEquals(new ContactNumbers.View("+33612345678", false, false), numbers.mine(amina.token, client));
        assertEquals(new ContactNumbers.View(null, null, false), numbers.mine(paul.token, client), "nobody else's is touched");
        String stored = jdbc.queryForObject("SELECT CONCAT(HEX(number_cipher),key_id) FROM contact_number WHERE gate_hash=? AND account_id=?", String.class,
                gate, amina.account.toString());
        assertFalse(stored.contains(java.util.HexFormat.of().withUpperCase().formatHex("612345678".getBytes(java.nio.charset.StandardCharsets.US_ASCII))), "encrypted at rest");
        // The line of one person put on another's account by hand in the database reads as nothing.
        jdbc.update("INSERT INTO contact_number SELECT gate_hash,?,key_id,number_cipher,whatsapp,given_at,changed_on,changes FROM contact_number WHERE gate_hash=? AND account_id=?",
                paul.account.toString(), gate, amina.account.toString());
        assertNull(numbers.mine(paul.token, client).number());
        // Ten changes a day at most, then again the next day.
        for (int more = 6; more < ContactNumbers.DAILY_CHANGES; more++) numbers.give(amina.token, client, "650000001", true);
        assertPieces(AdmissionException.Code.TOO_MANY_REQUESTS, () -> numbers.give(amina.token, client, "650000002", true));
        assertEquals("+237650000001", numbers.mine(amina.token, client).number());
        clock.advance(24 * 3600);
        assertEquals("+237650000002", numbers.give(amina.token, client, "650000002", true).number());
        assertFalse(numbers.mine(amina.token, client).toString().contains("65"), "never in a log");
    }

    @Test void aFileSentForTheFirstTimeNeedsTheNumberAndWhoeverSentOneIsNeverStopped() {
        UUID file = draft(amina, "LT 204 BC");
        applications.useContactNumbers(numbers);
        assertPieces(AdmissionException.Code.CONTACT_NUMBER_REQUIRED, () -> applications.submit(amina.token, client, file, UUID.randomUUID(), 2, FileAnswers.NOT_NOW));
        assertEquals("draft", applications.read(amina.token, client, file).state());
        numbers.give(amina.token, client, "650000006", true);
        UUID key = UUID.randomUUID();
        assertEquals("submitted", applications.submit(amina.token, client, file, key, 2, FileAnswers.NOT_NOW).state());
        jdbc.update("DELETE FROM contact_number WHERE gate_hash=?", gate);
        assertEquals("submitted", applications.submit(amina.token, client, file, key, 2, FileAnswers.NOT_NOW).state(), "the same sending again is found");
        // Paul drives already and never gave one.
        clock.advance(61);
        UUID change = applications.create(paul.token, client, UUID.randomUUID(), "private").applicationId();
        applications.updateVehicle(paul.token, client, change, UUID.randomUUID(), 1, car("CE 3187 TX"));
        assertEquals("submitted", applications.submit(paul.token, client, change, UUID.randomUUID(), 2, FileAnswers.NOT_NOW).state());
    }

    @Test void theTeamReadsOneNumberAtATimeForTheFilesItExaminesAndEachReadingIsJournaled() {
        numbers.give(paul.token, client, "650000005", true);
        numbers.give(amina.token, client, "650000006", false);
        numbers.give(founder.token, client, "650000008", true);
        var shown = numbers.ofApplication(examiner.token, client, examinerToken, paulsFile);
        assertEquals("+237650000005", shown.number());
        assertTrue(shown.whatsapp());
        assertEquals(clock.instant(), shown.givenAt());
        assertEquals(shown, numbers.ofPerson(examiner.token, client, examinerToken, paul.account));
        assertEquals(2, readings(paul), "each reading in the journal");
        assertEquals(1, count("SELECT COUNT(*) FROM people_lookup WHERE gate_hash=? AND kind='number'"), "the same person counts once");

        // A client, or a file not sent yet: the founder, and the chief for a person, never an ordinary examiner.
        UUID draft = draft(amina, "LT 204 BC");
        assertPieces(AdmissionException.Code.NOT_FOUND, () -> numbers.ofPerson(examiner.token, client, examinerToken, amina.account));
        assertPieces(AdmissionException.Code.NOT_FOUND, () -> numbers.ofApplication(examiner.token, client, examinerToken, draft));
        assertPieces(AdmissionException.Code.NOT_FOUND, () -> numbers.ofPerson(examiner.token, client, examinerToken, UUID.randomUUID()));
        assertEquals(0, readings(amina));
        assertEquals("+237650000006", numbers.ofApplication(founder.token, client, founderToken, draft).number());
        assertEquals("+237650000006", numbers.ofPerson(founder.token, client, founderToken, amina.account).number());
        assertNull(numbers.ofPerson(founder.token, client, founderToken, examiner.account).number(), "none given");
        post(examiner, "EXAMINATEUR", "CHEF");
        assertEquals("+237650000006", numbers.ofPerson(examiner.token, client, examinerToken, amina.account).number());
        assertPieces(AdmissionException.Code.NOT_FOUND, () -> numbers.ofApplication(examiner.token, client, examinerToken, draft));
        assertPieces(AdmissionException.Code.NOT_FOUND, () -> numbers.ofPerson(examiner.token, client, examinerToken, founder.account), "a member of the team: the founder alone");

        // So many people a day, whoever was already opened excepted; the founder without a limit.
        for (int more = 2; more < ContactNumbers.DAILY_NUMBERS; more++) {
            jdbc.update("INSERT INTO people_lookup (gate_hash,agent_account_id,kind,opened_account_id,looked_at) VALUES (?,?,'number',?,?)", gate, examiner.account.toString(),
                    UUID.randomUUID().toString(), java.time.LocalDateTime.ofInstant(clock.instant(), ZoneOffset.UTC));
        }
        assertEquals("+237650000006", numbers.ofPerson(examiner.token, client, examinerToken, amina.account).number());
        jdbc.update("DELETE FROM people_lookup WHERE gate_hash=? AND opened_account_id=?", gate, amina.account.toString());
        jdbc.update("INSERT INTO people_lookup (gate_hash,agent_account_id,kind,opened_account_id,looked_at) VALUES (?,?,'number',?,?)", gate, examiner.account.toString(),
                UUID.randomUUID().toString(), java.time.LocalDateTime.ofInstant(clock.instant(), ZoneOffset.UTC));
        int before = readings(amina);
        assertPieces(AdmissionException.Code.TOO_MANY_REQUESTS, () -> numbers.ofPerson(examiner.token, client, examinerToken, amina.account));
        assertEquals(before, readings(amina));
        assertEquals("+237650000006", numbers.ofPerson(founder.token, client, founderToken, amina.account).number());

        // An account closed or erased is no longer anybody to call.
        closing(amina);
        assertPieces(AdmissionException.Code.NOT_FOUND, () -> numbers.ofPerson(founder.token, client, founderToken, amina.account));
    }

    @Test void withoutTheFunctionOrTheAdministrativeSessionNoNumberNorLotIsRead() {
        numbers.give(paul.token, client, "650000005", true);
        char[] unknown = "X".repeat(43).toCharArray();
        admin.grant(founder.token, client, founderToken, amina.account, AdminFunction.ASSISTANCE, "STAFFING");
        char[] supportToken = openSession(amina);
        for (var asked : List.<java.util.function.BiConsumer<Login, char[]>>of(
                (who, token) -> numbers.ofPerson(who.token, client, token, paul.account), (who, token) -> numbers.ofApplication(who.token, client, token, paulsFile),
                (who, token) -> lots.folders(who.token, client, token), (who, token) -> lots.people(who.token, client, token, "drivers", "DOUALA"),
                (who, token) -> lots.of(who.token, client, token, paul.account))) {
            assertPieces(AdmissionException.Code.INVALID_ADMIN_SESSION, () -> asked.accept(paul, unknown));
            assertPieces(AdmissionException.Code.INVALID_ADMIN_SESSION, () -> asked.accept(paul, examinerToken));
            assertPieces(AdmissionException.Code.NOT_AUTHORIZED, () -> asked.accept(amina, supportToken));
        }
        assertEquals(0, readings(paul));
    }

    // ---- The lots ----

    @Test void theTownIsTheFirstOneThePersonConnectsFromAndStays() {
        ConnectionZones.write(jdbc, gate, paul.account.toString(), "AUTRE", "gps", clock.instant());
        assertEquals(List.of(), towns(paul), "outside every town of the list: the first real one is waited for");
        clock.advance(24 * 3600);
        ConnectionZones.write(jdbc, gate, paul.account.toString(), "DOUALA", "gps", clock.instant());
        // Again at once, then elsewhere: neither the spacing nor a trip changes it.
        ConnectionZones.write(jdbc, gate, paul.account.toString(), "DOUALA", "gps", clock.instant());
        for (String elsewhere : List.of("YAOUNDE", "BAFOUSSAM", "AUTRE")) {
            clock.advance(3 * 24 * 3600);
            ConnectionZones.write(jdbc, gate, paul.account.toString(), elsewhere, "ride", clock.instant());
        }
        assertEquals(List.of("DOUALA"), towns(paul));
        // A ride ordered from another town, for somebody else perhaps, is no place of connection.
        assertTrue(ConnectionZones.write(jdbc, gate, amina.account.toString(), "YAOUNDE", "ride", clock.instant()));
        assertEquals(List.of(), towns(amina));
        ConnectionZones.write(jdbc, gate, amina.account.toString(), "BAFOUSSAM", "gps", clock.instant());
        assertEquals(List.of("BAFOUSSAM"), towns(amina));
    }

    @Test void theDocumentsAreFiledByLotTownAndPersonWithTheirResultAndTheirDates() throws Exception {
        profiles.patch(amina.token, client, UUID.randomUUID(), 1, "Amina Nkoulou");
        town(paul, "DOUALA");
        town(amina, "BAFOUSSAM");
        assertEquals(List.of(), lots.folders(examiner.token, client, examinerToken).folders(), "nothing sent, nothing filed");
        assertPieces(AdmissionException.Code.NOT_FOUND, () -> lots.of(examiner.token, client, examinerToken, paul.account));

        UUID first = send(paul, paulsFile, "document", "INSURANCE");
        Instant firstSent = clock.instant();
        clock.advance(60);
        correct(waiting("INSURANCE").pieceId(), "DOCUMENT_UNREADABLE");
        Instant refused = clock.instant();
        clock.advance(60);
        UUID second = send(paul, paulsFile, "document", "INSURANCE");
        clock.advance(60);
        UUID photo = send(paul, paulsFile, "photo", "PH02");
        accept(waiting("PH02").pieceId());
        clock.advance(60);
        UUID video = videos.upload(amina.token, client, UUID.randomUUID(), IdentityVideoService.CONSENT_VERSION, "video/mp4", com.waka.identity.files.VideoSamples.mp4()).videoId();

        assertEquals(List.of(new FiledDocuments.Folder("drivers", "DOUALA", "Douala", 1, 3), new FiledDocuments.Folder("clients", "BAFOUSSAM", "Bafoussam", 1, 1)),
                lots.folders(examiner.token, client, examinerToken).folders());
        var drivers = lots.people(examiner.token, client, examinerToken, "drivers", "DOUALA");
        assertFalse(drivers.more());
        assertEquals(1, drivers.people().size());
        var person = drivers.people().getFirst();
        assertEquals(paul.account, person.accountId());
        assertEquals("Paul Etoa", person.name());
        assertEquals(List.of(3, 1, 1), List.of(person.documents(), person.waiting(), person.refused()));
        assertEquals(List.of(), lots.people(examiner.token, client, examinerToken, "clients", "DOUALA").people());
        assertEquals("Amina Nkoulou", lots.people(examiner.token, client, examinerToken, "clients", "BAFOUSSAM").people().getFirst().name());

        var sheet = lots.of(examiner.token, client, examinerToken, paul.account);
        assertEquals(List.of("Paul Etoa", "drivers", "DOUALA", "Douala"), List.of(sheet.name(), sheet.lot(), sheet.city(), sheet.cityLabel()));
        assertEquals(List.of(photo, second, first), sheet.documents().stream().map(FiledDocuments.Filed::id).toList(), "the latest first");
        assertEquals(List.of("accepted", "waiting", "refused"), sheet.documents().stream().map(FiledDocuments.Filed::state).toList());
        assertEquals(List.of("photo", "document", "document"), sheet.documents().stream().map(FiledDocuments.Filed::kind).toList());
        assertEquals("Photo de la voiture, arrière avec la plaque", sheet.documents().getFirst().label());
        var old = sheet.documents().getLast();
        assertEquals(firstSent, old.sentAt());
        assertEquals(refused, old.decidedAt());
        assertFalse(old.current());
        assertEquals(today().plusYears(1), old.validUntil());
        assertTrue(old.available());
        assertNull(sheet.documents().get(1).decidedAt());
        // A driver who is also a client keeps one place only: his own video joins his documents.
        var clientSheet = lots.of(examiner.token, client, examinerToken, amina.account);
        assertEquals("clients", clientSheet.lot());
        assertEquals(video, clientSheet.documents().getFirst().id());
        assertEquals(List.of("video", "waiting", "mp4", true), List.of(clientSheet.documents().getFirst().kind(), clientSheet.documents().getFirst().state(),
                clientSheet.documents().getFirst().extension(), clientSheet.documents().getFirst().available()));
        // Refused, then its content erased 30 days later as promised: the line, its result and its dates stay.
        videos.decide(examiner.token, client, examinerToken, video, UUID.randomUUID(), "refuse", "CARD_UNREADABLE");
        assertEquals("refused", lots.of(examiner.token, client, examinerToken, amina.account).documents().getFirst().state());
        assertTrue(lots.of(examiner.token, client, examinerToken, amina.account).documents().getFirst().available(), "kept 30 days after the decision");
        jdbc.update("UPDATE identity_video SET erase_after=? WHERE gate_hash=? AND id=?", java.time.LocalDateTime.ofInstant(clock.instant(), ZoneOffset.UTC), gate, video.toString());
        assertFalse(lots.of(examiner.token, client, examinerToken, amina.account).documents().getFirst().available(), "due for erasure: no longer offered");
        videos.sweep(clock.instant(), 100);
        assertEquals("refused", lots.of(examiner.token, client, examinerToken, amina.account).documents().getFirst().state());
        // The photos of a change of car still being prepared are not sent: nowhere until then.
        UUID change = applications.create(paul.token, client, UUID.randomUUID(), "private").applicationId();
        applications.updateVehicle(paul.token, client, change, UUID.randomUUID(), 1, car("LT 555 AB"));
        UUID prepared = send(paul, change, "photo", "PH01");
        assertEquals(3, lots.of(founder.token, client, founderToken, paul.account).documents().size());
        assertEquals(3, lots.folders(examiner.token, client, examinerToken).folders().getFirst().documents());
        applications.submit(paul.token, client, change, UUID.randomUUID(), 2, FileAnswers.NOT_NOW);
        assertEquals(prepared, lots.of(examiner.token, client, examinerToken, paul.account).documents().getFirst().id());
        // The journal says which town was opened, not only that one was.
        assertEquals(1, count("SELECT COUNT(*) FROM audit_event WHERE event_type='FILED_DOCUMENTS_READ' AND reason_code='TOWN' AND object_ref='drivers:DOUALA' AND actor_ref IN (SELECT id FROM identity_account WHERE gate_hash=?)"));
        // Each person opened is in the journal.
        assertTrue(count("SELECT COUNT(*) FROM audit_event WHERE event_type='FILED_DOCUMENTS_READ' AND object_ref IN (SELECT id FROM identity_account WHERE gate_hash=?)") >= 5);
    }

    @Test void aFileBeingFilledInHisOwnAndAClosedAccountAreNotInTheLotsOfAnExaminer() {
        UUID file = draft(amina, "LT 204 BC");
        send(amina, file, "document", "IDENTITY");
        clock.advance(60);
        send(amina, file, "document", "IDENTITY");
        assertEquals(List.of(), lots.folders(examiner.token, client, examinerToken).folders(), "not sent yet");
        assertPieces(AdmissionException.Code.NOT_FOUND, () -> lots.of(examiner.token, client, examinerToken, amina.account));
        assertPieces(AdmissionException.Code.NOT_FOUND, () -> lots.of(founder.token, client, founderToken, amina.account));
        applications.submit(amina.token, client, file, UUID.randomUUID(), 2, FileAnswers.NOT_NOW);
        assertEquals(List.of(new FiledDocuments.Folder("drivers", "INCONNUE", "Ville inconnue", 1, 2)), lots.folders(examiner.token, client, examinerToken).folders());
        assertNull(lots.people(examiner.token, client, examinerToken, "drivers", "INCONNUE").people().getFirst().name(), "no name yet: still found");
        assertEquals(List.of("waiting", "replaced"), lots.of(examiner.token, client, examinerToken, amina.account).documents().stream().map(FiledDocuments.Filed::state).toList());

        // The examiner drives too: his own documents are for the founder.
        UUID own = draft(examiner, "LT 777 ZZ");
        send(examiner, own, "document", "IDENTITY");
        applications.submit(examiner.token, client, own, UUID.randomUUID(), 2, FileAnswers.NOT_NOW);
        assertEquals(1, lots.folders(examiner.token, client, examinerToken).folders().getFirst().people());
        assertEquals(1, lots.people(examiner.token, client, examinerToken, "drivers", "INCONNUE").people().size());
        assertPieces(AdmissionException.Code.NOT_FOUND, () -> lots.of(examiner.token, client, examinerToken, examiner.account));
        assertEquals(2, lots.folders(founder.token, client, founderToken).folders().getFirst().people());
        assertEquals(1, lots.of(founder.token, client, founderToken, examiner.account).documents().size());

        // So many people a day for an examiner, whoever was already opened excepted; the founder without a limit.
        assertEquals(1, count("SELECT COUNT(*) FROM people_lookup WHERE gate_hash=? AND kind='papers'"));
        for (int more = 1; more < FiledDocuments.DAILY_PEOPLE; more++) {
            jdbc.update("INSERT INTO people_lookup (gate_hash,agent_account_id,kind,opened_account_id,looked_at) VALUES (?,?,'papers',?,?)", gate, examiner.account.toString(),
                    UUID.randomUUID().toString(), java.time.LocalDateTime.ofInstant(clock.instant(), ZoneOffset.UTC));
        }
        assertEquals(2, lots.of(examiner.token, client, examinerToken, amina.account).documents().size());
        jdbc.update("UPDATE people_lookup SET opened_account_id=? WHERE gate_hash=? AND opened_account_id=?", UUID.randomUUID().toString(), gate, amina.account.toString());
        assertPieces(AdmissionException.Code.TOO_MANY_REQUESTS, () -> lots.of(examiner.token, client, examinerToken, amina.account));
        assertEquals(2, lots.of(founder.token, client, founderToken, amina.account).documents().size());

        closing(amina);
        assertEquals(1, lots.folders(founder.token, client, founderToken).folders().getFirst().people());
        assertPieces(AdmissionException.Code.NOT_FOUND, () -> lots.of(founder.token, client, founderToken, amina.account));
        for (String[] wrong : new String[][] { { "team", "DOUALA" }, { "drivers", "PARIS" }, { "drivers", "AUTRE" }, { "drivers", "" }, { "drivers", "' OR 1=1" }, { "", "DOUALA" } }) {
            assertPieces(AdmissionException.Code.INVALID_REQUEST, () -> lots.people(founder.token, client, founderToken, wrong[0], wrong[1]));
        }
    }

    private void closing(Login who) {
        jdbc.update("UPDATE identity_account SET status='CLOSING',deletion_due_at=? WHERE gate_hash=? AND id=?", java.time.LocalDateTime.ofInstant(clock.instant(), ZoneOffset.UTC),
                gate, who.account.toString());
    }
    private void town(Login who, String city) { ConnectionZones.write(jdbc, gate, who.account.toString(), city, "gps", clock.instant()); }
    private List<String> towns(Login who) {
        return jdbc.queryForList("SELECT city_code FROM filing_city WHERE gate_hash=? AND account_id=?", String.class, gate, who.account.toString());
    }
    private int readings(Login of) {
        return jdbc.queryForObject("SELECT COUNT(*) FROM audit_event WHERE event_type='CONTACT_NUMBER_READ' AND object_ref=?", Integer.class, of.account.toString());
    }
    private void post(Login agent, String post, String level) {
        jdbc.update("INSERT INTO admin_staff_post (gate_hash,account_id,post,post_level,assigned_at,assigned_by) VALUES (?,?,?,?,NOW(6),?)",
                gate, agent.account.toString(), post, level, agent.account.toString());
    }
    private static void assertPieces(AdmissionException.Code code, Runnable operation, String why) {
        assertEquals(code, assertThrows(AdmissionException.class, operation::run, why).code(), why);
    }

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
