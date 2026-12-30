package com.waka.identity.admin;

import com.waka.identity.admission.EndDate;
import com.waka.identity.admission.FileAnswers;
import com.waka.identity.admission.AdmissionCrypto;
import com.waka.identity.admission.AdmissionException;
import com.waka.identity.admission.AdmissionReviewService;
import com.waka.identity.admission.DocumentCatalog;
import com.waka.identity.admission.DriverFileSteps;
import com.waka.identity.admission.PersistentDriverApplicationService;
import com.waka.identity.admission.VehicleFields;
import com.waka.identity.files.DriverDocumentService;
import com.waka.identity.files.FileException;
import com.waka.identity.files.PrivateFileStore;
import com.waka.identity.files.VehiclePhotoService;
import com.waka.identity.api.DriverFileStepsController;
import com.waka.identity.email.EmailSender;
import com.waka.identity.email.PasswordHasher;
import com.waka.identity.otp.OtpCrypto;
import com.waka.identity.otp.PersistedOtpProofVerifier;
import com.waka.identity.profile.ProfileCrypto;
import com.waka.identity.session.EmailAccounts;
import com.waka.identity.session.PersistentSessionService;
import com.waka.identity.session.SessionCrypto;
import com.waka.identity.session.SessionGrant;
import com.waka.identity.session.SessionPolicy;
import com.waka.operations.api.ApiExceptionHandler;
import com.waka.operations.api.RequestDiagnosticsFilter;
import java.awt.image.BufferedImage;
import java.io.ByteArrayOutputStream;
import java.io.IOException;
import java.nio.charset.StandardCharsets;
import java.nio.file.Path;
import java.security.SecureRandom;
import java.time.Clock;
import java.time.Duration;
import java.time.Instant;
import java.time.ZoneId;
import java.time.ZoneOffset;
import java.util.ArrayList;
import java.util.Arrays;
import java.util.List;
import java.util.Set;
import java.util.UUID;
import java.util.concurrent.atomic.AtomicReference;
import java.util.regex.Pattern;
import javax.imageio.ImageIO;
import org.junit.jupiter.api.AfterEach;
import org.junit.jupiter.api.BeforeEach;
import org.junit.jupiter.api.Test;
import org.junit.jupiter.api.condition.EnabledIfEnvironmentVariable;
import org.junit.jupiter.api.io.TempDir;
import org.springframework.beans.factory.support.DefaultListableBeanFactory;
import org.springframework.jdbc.core.JdbcTemplate;
import org.springframework.jdbc.datasource.DataSourceTransactionManager;
import org.springframework.jdbc.datasource.DriverManagerDataSource;
import org.springframework.test.web.servlet.MockMvc;
import org.springframework.test.web.servlet.MvcResult;
import org.springframework.test.web.servlet.RequestBuilder;
import org.springframework.test.web.servlet.request.MockHttpServletRequestBuilder;
import org.springframework.test.web.servlet.request.MockMvcRequestBuilders;
import org.springframework.test.web.servlet.setup.MockMvcBuilders;
import tools.jackson.databind.JsonNode;
import tools.jackson.databind.json.JsonMapper;

import static com.waka.identity.admin.StaffPost.Level.CHEF;
import static com.waka.identity.admin.StaffPost.Level.MEMBRE;
import static org.junit.jupiter.api.Assertions.*;
import static org.springframework.test.web.servlet.request.MockMvcRequestBuilders.get;

/**
 * K94 on real MySQL (opt-in; founder, 25 December 2026): a driver sends his file with the essentials, the founder alone
 * chooses what comes before the sending, and the rest is added while the team examines, without ever replacing what it has
 * on screen.
 */
@EnabledIfEnvironmentVariable(named = "WAKA_VERIFY_MYSQL", matches = "true")
class DriverFileStepsMySqlVerificationTest {
    private record Person(char[] token, UUID account) { }
    private record Staff(Person person, byte[] secret, char[] adminToken) { }
    private static final Pattern CODE = Pattern.compile("(?m)^([0-9]{6})$");
    private static final String FOUNDER = "fondateur.ouimoon@gmail.com", PAUL = "paul.etoa@gmail.com", AMINA = "amina.nkoulou@yahoo.fr";
    private static final String CHRISTIAN = "christian.ndzana@gmail.com", BRUNO = "bruno.mbarga@gmail.com";
    private static final char[] PASSWORD = "Soleil de Kribi 7".toCharArray();
    private static final AdminPolicy POLICY = new AdminPolicy(Duration.ofMinutes(30), Duration.ofHours(2), 5,
            Duration.ofMinutes(2), Duration.ofMinutes(5));
    private static final String ROUTE = "/api/v1/admin/settings/driver-file-steps";
    private static final String MINE = "/api/v1/me/driver-application/steps";
    private static final String ESSENTIALS = "[\"brand\",\"model\",\"color\",\"registration\",\"offeredPassengerSeats\",\"PH01\",\"IDENTITY\",\"DRIVING_LICENCE\"]";
    private static final String ADMIN_HEADER = "X-Waka-Admin-Session";
    private static final JsonMapper JSON = new JsonMapper();
    private final String client = UUID.randomUUID().toString();
    private JdbcTemplate jdbc;
    private MutableClock clock;
    private Mailbox mailbox;
    private EmailAccounts emails;
    private PersistentAdminService admin;
    private AdminTeam team;
    private DriverFileSteps steps;
    private VehiclePhotoService photos;
    private DriverDocumentService documents;
    private AdmissionReviewService reviews;
    private byte[] jpeg;
    @TempDir Path storage;
    private PersistentDriverApplicationService applications;
    private byte[][] keys;
    private String gate;

    @BeforeEach void prepare() throws Exception {
        String url = required("WAKA_DB_URL");
        if (!url.startsWith("jdbc:mysql://127.0.0.1:3306/waka_test?")
                || !url.contains("sslMode=VERIFY_CA") || url.contains("user=") || url.contains("password=")) {
            throw new IllegalStateException("LOCAL_TEST_DATABASE_REQUIRED");
        }
        var source = new DriverManagerDataSource(url, required("WAKA_DB_USER"), required("WAKA_DB_PASSWORD"));
        jdbc = new JdbcTemplate(source); jdbc.setQueryTimeout(5);
        var manager = new DataSourceTransactionManager(source);
        var random = new SecureRandom();
        keys = new byte[11][32];
        for (byte[] key : keys) random.nextBytes(key);
        clock = new MutableClock(); mailbox = new Mailbox();
        var sessions = new PersistentSessionService(jdbc, manager, new PersistedOtpProofVerifier(jdbc, new OtpCrypto(keys[0], keys[1], random), clock),
                new SessionCrypto(keys[2], random), new SessionPolicy(Duration.ofHours(24), Duration.ofHours(2)), clock);
        gate = sessions.identityGateHash();
        com.waka.finance.LedgerGuard.open(jdbc, manager, gate, keys[9], clock); // the posts are sealed, as on the real server
        emails = new EmailAccounts(sessions, new ProfileCrypto(keys[3], keys[4], "email-local", random),
                new PasswordHasher(1_000, random), mailbox, EmailAccounts.Policy.standard(), random);
        admin = new PersistentAdminService(sessions, jdbc, manager, new AdminCrypto(keys[5], keys[6], "cle-locale", random), POLICY, clock, FOUNDER);
        team = new AdminTeam(admin, mailbox);
        var crypto = new AdmissionCrypto(keys[7], keys[8], "cle-locale", random);
        applications = new PersistentDriverApplicationService(sessions, jdbc, manager, crypto, Duration.ofSeconds(600), clock, DocumentCatalog.CURRENT);
        steps = new DriverFileSteps(sessions, admin, team, jdbc, crypto);
        var store = new PrivateFileStore(storage, keys[10], keys[9], "cle-locale", random);
        photos = new VehiclePhotoService(sessions, jdbc, store, admin);
        documents = new DriverDocumentService(sessions, applications, jdbc, store, admin);
        reviews = new AdmissionReviewService(sessions, admin, applications, jdbc, crypto);
        var out = new ByteArrayOutputStream();
        ImageIO.write(new BufferedImage(640, 480, BufferedImage.TYPE_INT_RGB), "jpeg", out);
        jpeg = out.toByteArray();
    }

    @AfterEach void cleanOnlyOurRandomNamespace() {
        try {
            if (jdbc != null && gate != null) {
                List<String> refs = new ArrayList<>(jdbc.queryForList("SELECT id FROM identity_account WHERE gate_hash=?", String.class, gate));
                refs.addAll(jdbc.queryForList("SELECT id FROM admin_invitation WHERE gate_hash=?", String.class, gate));
                refs.addAll(jdbc.queryForList("SELECT id FROM admin_grant WHERE gate_hash=?", String.class, gate));
                refs.addAll(jdbc.queryForList("SELECT id FROM driver_file_step_setting_change WHERE gate_hash=?", String.class, gate));
                for (String ref : refs) jdbc.update("DELETE FROM audit_event WHERE object_ref=? OR actor_ref=?", ref, ref);
                for (String table : List.of("money_seal", "ledger_alarm", "ledger_checkpoint", "ledger_late_seal", "driver_file_step_setting", "driver_file_step_setting_change", "driver_piece_review", "admission_declaration", "admission_waiver", "admission_document_review",
                        "admission_photo_review", "admission_decision", "driver_document",
                        "vehicle_photo", "identity_video", "driver_application_command", "driver_application", "admin_staff_post", "admin_invitation", "admin_session", "admin_totp", "admin_grant",
                        "identity_email_code", "identity_password_failure", "identity_session_recovery", "identity_session",
                        "filing_city", "connection_city", "connection_city_day", "identity_account", "identity_google_token_use", "identity_session_gate")) {
                    jdbc.update("DELETE FROM " + table + " WHERE gate_hash=?", gate);
                }
            }
        } finally {
            if (keys != null) for (byte[] key : keys) Arrays.fill(key, (byte) 0);
        }
    }

    @Test void theFounderAloneChoosesWhatComesBeforeTheSending() throws Exception {
        Staff founder = staff(signUp(FOUNDER));
        team.invite(founder.person.token, client, founder.adminToken, PAUL, StaffPost.EXAMINATEUR, CHEF);
        team.invite(founder.person.token, client, founder.adminToken, AMINA, StaffPost.EXAMINATEUR, MEMBRE);
        team.invite(founder.person.token, client, founder.adminToken, CHRISTIAN, StaffPost.SUPPLEANT, CHEF);
        team.invite(founder.person.token, client, founder.adminToken, BRUNO, StaffPost.MARKETING, MEMBRE);
        Staff paul = staff(signUp(PAUL)), amina = staff(signUp(AMINA)), christian = staff(signUp(CHRISTIAN)), bruno = staff(signUp(BRUNO));
        Person jean = signUp("jean.abega@gmail.com");
        MockMvc mvc = mvc();

        // The essentials, read by every examiner and by the driver's app, which learns nothing about the team.
        JsonNode start = json(expect(mvc, as(amina, get(ROUTE)), 200, null));
        assertEquals(ESSENTIALS, start.get("before").toString());
        assertEquals(8 + 6 + 8 + 1, start.get("known").size());
        assertEquals("[\"IDENTITY\",\"DRIVING_LICENCE\"]", start.get("locked").toString());
        assertFalse(start.get("mayChange").asBoolean());
        assertEquals("{\"beforeSending\":" + ESSENTIALS + "}", body(expect(mvc, mine(jean), 200, null)));
        expect(mvc, get(MINE), 401, null);
        expect(mvc, mine(jean).queryParam("account", "autre"), 400, null);

        // The chief examiner, an examiner, another post, a driver, a missing administrative session: nothing.
        String short6 = "{\"before\":[\"brand\",\"registration\",\"IDENTITY\",\"DRIVING_LICENCE\"]}";
        assertTrue(json(expect(mvc, as(christian, get(ROUTE)), 200, null)).get("mayChange").asBoolean(), "the deputy decides it too (K106)");
        for (Staff who : List.of(paul, amina)) {
            assertFalse(json(expect(mvc, as(who, get(ROUTE)), 200, null)).get("mayChange").asBoolean());
            expect(mvc, put(who, UUID.randomUUID(), short6), 403, "ACTION_NOT_ALLOWED");
        }
        expect(mvc, put(paul, UUID.randomUUID(), "{\"before\":[\"INCONNUE\"]}"), 403, "ACTION_NOT_ALLOWED", "the right first");
        expect(mvc, as(bruno, get(ROUTE)), 403, "ACTION_NOT_ALLOWED");
        expect(mvc, put(bruno, UUID.randomUUID(), short6), 403, "ACTION_NOT_ALLOWED");
        expect(mvc, MockMvcRequestBuilders.put(ROUTE).header("Authorization", "Bearer " + new String(jean.token)).header("X-Waka-Client-Instance", client)
                .header("Idempotency-Key", UUID.randomUUID().toString()).contentType("application/json").content(short6), 401, null);
        // A post raised by hand in the database gives nothing.
        jdbc.update("UPDATE admin_staff_post SET post='SUPPLEANT',post_level='CHEF' WHERE gate_hash=? AND account_id=?", gate, amina.person.account.toString());
        expect(mvc, put(amina, UUID.randomUUID(), short6), 403, "ACTION_NOT_ALLOWED", "raised by hand");

        // Strict input; identity and licence can never be moved, even by the founder.
        for (String bad : List.of("{\"before\":[]}", "{\"before\":[\"brand\"]}", "{\"before\":[\"IDENTITY\"]}", "{\"before\":[\"DRIVING_LICENCE\",\"brand\"]}",
                "{\"before\":[\"IDENTITY\",\"DRIVING_LICENCE\",\"INCONNUE\"]}", "{\"before\":[\"IDENTITY\",\"DRIVING_LICENCE\",\"BRAND\"]}",
                "{\"before\":[\"IDENTITY\",\"DRIVING_LICENCE\",\"IDENTITY\"]}", "{\"before\":[\"IDENTITY,DRIVING_LICENCE\"]}",
                "{\"before\":[\"IDENTITY\",\"DRIVING_LICENCE\",\"x' OR '1'='1\"]}", "{\"before\":[1]}", "{\"before\":null}", "{}", "[]", "",
                "{\"before\":[\"IDENTITY\",\"DRIVING_LICENCE\"],\"mayChange\":true}", "{\"before\":[\"IDENTITY\",\"DRIVING_LICENCE\"]}{}")) {
            expect(mvc, put(founder, UUID.randomUUID(), bad), 400, null, bad);
        }
        expect(mvc, put(founder, UUID.randomUUID(), "{\"before\":[" + "\"IDENTITY\",".repeat(400) + "\"IDENTITY\"]}"), 413, null, "too long");
        expect(mvc, as(founder, MockMvcRequestBuilders.put(ROUTE)).contentType("application/json").content(short6), 400, null, "no key");
        assertEquals(0, count("driver_file_step_setting"));
        assertEquals(0, count("driver_file_step_setting_change"));

        // The founder chooses, in any order; what a paper needs comes with it; the same click twice is one change.
        UUID key = UUID.randomUUID();
        String wanted = "{\"before\":[\"USE_AUTHORIZATION\",\"DRIVING_LICENCE\",\"IDENTITY\",\"PH01\"]}";
        JsonNode chosen = json(expect(mvc, put(founder, key, wanted), 200, null));
        String normal = "[\"registration\",\"usageRight\",\"PH01\",\"IDENTITY\",\"DRIVING_LICENCE\",\"USE_AUTHORIZATION\"]";
        assertEquals(normal, chosen.get("before").toString(), "in the order of the path, with the plate and the owner question");
        assertTrue(chosen.get("mayChange").asBoolean());
        assertEquals("Fondateur", chosen.get("updatedBy").asString());
        expect(mvc, put(founder, key, wanted), 200, null);
        expect(mvc, put(founder, key, short6), 409, "IDEMPOTENCY_KEY_REUSED");
        assertEquals(1, count("driver_file_step_setting_change"));
        assertEquals("{\"beforeSending\":" + normal + "}", body(expect(mvc, mine(jean), 200, null)), "at once, for everyone");
        expect(mvc, put(founder, UUID.randomUUID(), "{\"before\":[\"IDENTITY\",\"DRIVING_LICENCE\"]}"), 200, null);
        assertEquals("Suppléant", json(expect(mvc, put(christian, UUID.randomUUID(), wanted), 200, null)).get("updatedBy").asString());
        assertEquals(List.of(founder.person.account + ":HABILITATIONS:BEFORE_6", founder.person.account + ":HABILITATIONS:BEFORE_2",
                        christian.person.account + ":DIRECTION:BEFORE_6"),
                jdbc.query("SELECT a.actor_ref,a.actor_scope,a.reason_code FROM audit_event a JOIN driver_file_step_setting_change c ON c.id=a.object_ref "
                        + "WHERE c.gate_hash=? AND a.event_type='DRIVER_FILE_STEPS_CHANGED' ORDER BY a.id", (rs, n) -> rs.getString(1) + ":" + rs.getString(2) + ":" + rs.getString(3), gate));
        // A row written by hand never lifts identity and licence.
        jdbc.update("UPDATE driver_file_step_setting SET before_items='brand,INCONNUE' WHERE gate_hash=?", gate);
        assertEquals("{\"beforeSending\":[\"brand\",\"IDENTITY\",\"DRIVING_LICENCE\"]}", body(expect(mvc, mine(jean), 200, null)));
    }

    @Test void theEssentialsAreEnoughAndTheRestIsAddedWhileTheTeamExamines() throws Exception {
        Staff founder = staff(signUp(FOUNDER));
        team.invite(founder.person.token, client, founder.adminToken, AMINA, StaffPost.EXAMINATEUR, CHEF);
        Staff amina = staff(signUp(AMINA));
        Person jean = signUp("jean.abega@gmail.com"), rose = signUp("rose.ngo@gmail.com");
        UUID file = applications.create(jean.token, client, UUID.randomUUID(), "taxi").applicationId();
        var essentials = new VehicleFields("Toyota", "Corolla", null, "Jaune", "CE 3187 TX", null, 4, null);
        applications.updateVehicle(jean.token, client, file, UUID.randomUUID(), 1, essentials);
        photos.upload(jean.token, client, file, "PH01", UUID.randomUUID(), "image/jpeg", jpeg);
        UUID identity = document(jean, file, "IDENTITY");
        refused(AdmissionException.Code.INCOMPLETE, () -> applications.submit(jean.token, client, file, UUID.randomUUID(), 2));
        assertEquals("draft", applications.read(jean.token, client, file).state());
        document(jean, file, "DRIVING_LICENCE");
        // Eight things, not one answer to give: sent.
        var sent = applications.submit(jean.token, client, file, UUID.randomUUID(), 2);
        assertEquals("submitted", sent.state());

        // Meanwhile he adds what is asked afterwards; nothing the examiner may be reading is replaced.
        photos.upload(jean.token, client, file, "PH02", UUID.randomUUID(), "image/jpeg", jpeg);
        document(jean, file, "INSURANCE");
        fileRefused(FileException.Code.PIECE_UNDER_REVIEW, () -> document(jean, file, "IDENTITY"));
        fileRefused(FileException.Code.PIECE_UNDER_REVIEW, () -> document(jean, file, "INSURANCE"));
        fileRefused(FileException.Code.PIECE_UNDER_REVIEW, () -> photos.upload(jean.token, client, file, "PH01", UUID.randomUUID(), "image/jpeg", jpeg));
        assertEquals(identity.toString(), jdbc.queryForObject("SELECT id FROM driver_document WHERE gate_hash=? AND document_type='IDENTITY' AND current_marker=1", String.class, gate));
        assertEquals(0, count("driver_piece_review"), "examined with the whole file");
        // Nobody else adds anything to his file, nor completes it.
        fileRefused(FileException.Code.NOT_FOUND, () -> photos.upload(rose.token, client, file, "PH03", UUID.randomUUID(), "image/jpeg", jpeg));
        fileRefused(FileException.Code.NOT_FOUND, () -> document(rose, file, "REGISTRATION_CERTIFICATE"));
        var whole = new VehicleFields("Toyota", "Corolla", 2015, "Jaune", "CE 3187 TX", 5, 4, "holder");
        refused(AdmissionException.Code.NOT_FOUND, () -> applications.updateVehicle(rose.token, client, file, UUID.randomUUID(), sent.version(), whole));

        // The car is completed, never changed; the examiner who had the earlier version reads the file again.
        refused(AdmissionException.Code.NOT_EDITABLE, () -> applications.updateVehicle(jean.token, client, file, UUID.randomUUID(), sent.version(),
                new VehicleFields("Toyota", "Corolla", 2015, "Jaune", "LT 2045 KA", 5, 4, "holder")));
        refused(AdmissionException.Code.NOT_EDITABLE, () -> applications.updateVehicle(jean.token, client, file, UUID.randomUUID(), sent.version(),
                new VehicleFields("Toyota", null, 2015, "Jaune", "CE 3187 TX", 5, 4, "holder")));
        var before = reviews.detail(amina.person.token, client, amina.adminToken, file);
        assertEquals(2, before.photos().size());
        var completed = applications.updateVehicle(jean.token, client, file, UUID.randomUUID(), sent.version(), whole);
        assertEquals("submitted", completed.state());
        assertEquals(sent.version() + 1, completed.version());
        refused(AdmissionException.Code.VERSION_CONFLICT, () -> decide(amina, before, "request_correction", "to_correct"));
        refused(AdmissionException.Code.NOT_EDITABLE, () -> applications.updateVehicle(jean.token, client, file, UUID.randomUUID(), completed.version(), whole));

        // Sent back: the same essentials, the piece to correct first; then a new sending needs no other answer.
        decide(amina, reviews.detail(amina.person.token, client, amina.adminToken, file), "request_correction", "to_correct");
        long version = applications.read(jean.token, client, file).version();
        refused(AdmissionException.Code.INCOMPLETE, () -> applications.submit(jean.token, client, file, UUID.randomUUID(), version));
        document(jean, file, "IDENTITY");
        document(jean, file, "DRIVING_LICENCE");
        // A paper asked afterwards, but sent back by the team: the file never leaves again without a word about it.
        jdbc.update("UPDATE driver_document SET review_state='to_correct' WHERE gate_hash=? AND document_type='INSURANCE' AND current_marker=1", gate);
        refused(AdmissionException.Code.INCOMPLETE, () -> applications.submit(jean.token, client, file, UUID.randomUUID(), version));
        applications.submit(jean.token, client, file, UUID.randomUUID(), version,
                List.of(new PersistentDriverApplicationService.Declaration("INSURANCE", "unable")));
        // Sent again with that paper still to correct: he may replace it during the examination too.
        document(jean, file, "INSURANCE");
        fileRefused(FileException.Code.PIECE_UNDER_REVIEW, () -> document(jean, file, "INSURANCE"));
        // Approval keeps its own conditions: the chief approves with identity and licence, what is missing stays to send.
        decide(amina, reviews.detail(amina.person.token, client, amina.adminToken, file), "approve", "acceptable");
        assertEquals("approved", applications.read(jean.token, client, file).state());
        assertTrue(count("admission_waiver") > 0, "the papers still to send are written with the decision");
    }

    @Test void whatHeSaidHeLackedDisappearsOnceItIsSent() {
        Staff founder = staff(signUp(FOUNDER));
        Person jean = signUp("jean.abega@gmail.com");
        UUID file = applications.create(jean.token, client, UUID.randomUUID(), "private").applicationId();
        applications.updateVehicle(jean.token, client, file, UUID.randomUUID(), 1, car("holder"));
        long version = applications.submit(jean.token, client, file, UUID.randomUUID(), 2, FileAnswers.NOT_NOW).version();
        assertEquals(List.of("DRIVING_LICENCE", "IDENTITY", "PH01"), declared(founder, file));
        document(jean, file, "IDENTITY");
        photos.upload(jean.token, client, file, "PH01", UUID.randomUUID(), "image/jpeg", jpeg);
        assertEquals(List.of("DRIVING_LICENCE"), declared(founder, file));
        assertEquals(version, applications.read(jean.token, client, file).version(), "a piece sent never moves the file under the examiner");
    }

    private List<String> declared(Staff who, UUID file) {
        return reviews.detail(who.person.token, client, who.adminToken, file).declarations().stream()
                .map(PersistentDriverApplicationService.Declaration::item).sorted().toList();
    }
    private AdmissionReviewService.Decision decide(Staff who, AdmissionReviewService.Detail file, String action, String result) {
        boolean fine = "acceptable".equals(result);
        return reviews.decide(who.person.token, client, who.adminToken, file.application().applicationId(), UUID.randomUUID(), file.application().version(), action,
                fine ? "ALL_CONDITIONS_MET" : "DOCUMENT_UNREADABLE", null,
                file.photos().stream().map(p -> new AdmissionReviewService.PhotoReview(p.view(), p.fileId(), "acceptable", null)).toList(),
                file.requirements().stream().filter(r -> r.documentId() != null).map(r -> {
                    boolean person = List.of("IDENTITY", "DRIVING_LICENCE").contains(r.code());
                    return new AdmissionReviewService.DocumentReview(r.documentId(), null, fine || !person ? "acceptable" : "to_correct",
                            fine || !person ? null : "DOCUMENT_UNREADABLE", fine && person ? EndDate.NONE : null);
                }).toList());
    }
    private UUID document(Person person, UUID file, String type) {
        return documents.upload(person.token, client, file, type, UUID.randomUUID(), "image/jpeg", jpeg, null).documentId();
    }
    private static void refused(AdmissionException.Code code, org.junit.jupiter.api.function.Executable operation) {
        assertEquals(code, assertThrows(AdmissionException.class, operation).code());
    }
    private static void fileRefused(FileException.Code code, org.junit.jupiter.api.function.Executable operation) {
        assertEquals(code, assertThrows(FileException.class, operation).code());
    }
    private MockHttpServletRequestBuilder mine(Person who) {
        return get(MINE).header("Authorization", "Bearer " + new String(who.token)).header("X-Waka-Client-Instance", client);
    }
    private MockHttpServletRequestBuilder put(Staff who, UUID key, String body) {
        return as(who, MockMvcRequestBuilders.put(ROUTE)).header("Idempotency-Key", key.toString()).contentType("application/json").content(body);
    }
    private static VehicleFields car(String usage) { return new VehicleFields("Toyota", "Corolla", 2015, "Jaune", "CE 3187 TX", 5, 4, usage); }
    private MockMvc mvc() {
        var beans = new DefaultListableBeanFactory();
        beans.registerSingleton("steps", steps);
        return MockMvcBuilders.standaloneSetup(new DriverFileStepsController(beans.getBeanProvider(DriverFileSteps.class)))
                .setControllerAdvice(new ApiExceptionHandler()).addFilters(new RequestDiagnosticsFilter()).build();
    }
    private int count(String table) {
        return jdbc.queryForObject("SELECT COUNT(*) FROM " + table + " WHERE gate_hash=?", Integer.class, gate);
    }
    private static JsonNode json(MvcResult result) { return JSON.readTree(body(result)); }
    private UUID person(String email) {
        try (SessionGrant grant = emails.register(email, PASSWORD, client)) { return grant.accountId(); }
    }
    private Person signIn(String email) {
        try (SessionGrant grant = emails.signIn(email, PASSWORD, client)) { return new Person(grant.token().clone(), grant.accountId()); }
    }
    private MockHttpServletRequestBuilder as(Staff who, MockHttpServletRequestBuilder builder) {
        return builder.header("Authorization", "Bearer " + new String(who.person.token)).header("X-Waka-Client-Instance", client)
                .header(ADMIN_HEADER, new String(who.adminToken));
    }
    private static MvcResult expect(MockMvc mvc, RequestBuilder request, int status, String code) throws Exception {
        return expect(mvc, request, status, code, null);
    }
    private static MvcResult expect(MockMvc mvc, RequestBuilder request, int status, String code, String why) throws Exception {
        MvcResult result = mvc.perform(request).andReturn();
        assertEquals(status, result.getResponse().getStatus(), () -> (why == null ? "" : why + ": ") + body(result));
        if (code != null) assertEquals(code, JSON.readTree(body(result)).get("code").asString(), why);
        return result;
    }
    private static String body(MvcResult result) {
        try { return result.getResponse().getContentAsString(StandardCharsets.UTF_8); }
        catch (IOException e) { throw new IllegalStateException(e); }
    }
    private Person signUp(String email) {
        UUID signup = emails.startSignup(email, PASSWORD, client);
        try (SessionGrant grant = emails.confirmSignup(signup, mailbox.code(), client)) { return new Person(grant.token().clone(), grant.accountId()); }
    }
    /** Enrolls the second factor, confirms it, then opens an administrative session, as the administration app does. */
    private Staff staff(Person person) {
        byte[] secret = decode(admin.enroll(person.token, client).secret());
        admin.confirmEnrollment(person.token, client, current(secret));
        clock.advance(31);
        try (var grant = admin.open(person.token, client, current(secret))) { return new Staff(person, secret, grant.token()); }
    }
    private String current(byte[] secret) { return Totp.code(secret, Totp.step(clock.instant()), Totp.DIGITS); }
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
    private static String required(String key) {
        String value = System.getenv(key);
        if (value == null || value.isBlank()) throw new IllegalStateException("LOCAL_TEST_CONFIGURATION_REQUIRED");
        return value;
    }
    private static final class Mailbox implements EmailSender {
        final List<Message> sent = new ArrayList<>();
        @Override public synchronized void send(Message message) { sent.add(message); }
        synchronized Message last() { return sent.getLast(); }
        synchronized char[] code() {
            var matcher = CODE.matcher(last().text());
            if (!matcher.find()) throw new AssertionError("NO_CODE_IN_LAST_EMAIL");
            return matcher.group(1).toCharArray();
        }
    }
    private static final class MutableClock extends Clock {
        private final AtomicReference<Instant> time = new AtomicReference<>(Instant.parse("2026-12-04T09:00:00Z"));
        @Override public ZoneId getZone() { return ZoneOffset.UTC; }
        @Override public Clock withZone(ZoneId zone) { if (!ZoneOffset.UTC.equals(zone)) throw new IllegalArgumentException(); return this; }
        @Override public Instant instant() { return time.get(); }
        void advance(long seconds) { time.updateAndGet(value -> value.plusSeconds(seconds)); }
    }
}
