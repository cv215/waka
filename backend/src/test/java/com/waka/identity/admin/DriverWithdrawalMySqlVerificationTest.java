package com.waka.identity.admin;

import com.waka.identity.admission.AdmissionCrypto;
import com.waka.identity.admission.AdmissionException;
import com.waka.identity.admission.AdmissionReviewService;
import com.waka.identity.admission.DocumentCatalog;
import com.waka.identity.admission.DriverWithdrawals;
import com.waka.identity.admission.PersistentDriverApplicationService;
import com.waka.identity.api.AdmissionReviewController;
import com.waka.identity.api.DriverWithdrawalController;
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
import com.waka.mobility.voyage.PersistentVoyageService;
import com.waka.mobility.voyage.VoyageException;
import com.waka.operations.api.ApiExceptionHandler;
import com.waka.operations.api.RequestDiagnosticsFilter;
import java.io.ByteArrayOutputStream;
import java.io.IOException;
import java.nio.charset.StandardCharsets;
import java.security.SecureRandom;
import java.time.Clock;
import java.time.Duration;
import java.time.Instant;
import java.time.LocalDateTime;
import java.time.ZoneId;
import java.time.ZoneOffset;
import java.util.ArrayList;
import java.util.Arrays;
import java.util.HashSet;
import java.util.HexFormat;
import java.util.List;
import java.util.Set;
import java.util.UUID;
import java.util.concurrent.atomic.AtomicReference;
import java.util.regex.Pattern;
import org.junit.jupiter.api.AfterEach;
import org.junit.jupiter.api.BeforeEach;
import org.junit.jupiter.api.Test;
import org.junit.jupiter.api.condition.EnabledIfEnvironmentVariable;
import org.springframework.beans.factory.support.DefaultListableBeanFactory;
import org.springframework.jdbc.core.JdbcTemplate;
import org.springframework.jdbc.datasource.DataSourceTransactionManager;
import org.springframework.jdbc.datasource.DriverManagerDataSource;
import org.springframework.test.web.servlet.MockMvc;
import org.springframework.test.web.servlet.MvcResult;
import org.springframework.test.web.servlet.RequestBuilder;
import org.springframework.test.web.servlet.request.MockHttpServletRequestBuilder;
import org.springframework.test.web.servlet.setup.MockMvcBuilders;
import tools.jackson.databind.JsonNode;
import tools.jackson.databind.json.JsonMapper;

import static com.waka.identity.admin.StaffPost.Level.CHEF;
import static com.waka.identity.admin.StaffPost.Level.MEMBRE;
import static org.junit.jupiter.api.Assertions.*;
import static org.springframework.test.web.servlet.request.MockMvcRequestBuilders.get;
import static org.springframework.test.web.servlet.request.MockMvcRequestBuilders.post;

/**
 * Founder, 13 December 2026: an examiner never removes an approved driver alone. He asks with a reason; the chief
 * examiner, the deputy or the super administrator decides, never the one who asked. Nothing is deleted. The queue and the
 * approved drivers are read page by page (more than a million files).
 */
@EnabledIfEnvironmentVariable(named = "WAKA_VERIFY_MYSQL", matches = "true")
class DriverWithdrawalMySqlVerificationTest {
    private record Person(char[] token, UUID account) { }
    private record Staff(Person person, byte[] secret, char[] adminToken) { }
    private static final Pattern CODE = Pattern.compile("(?m)^([0-9]{6})$");
    private static final String FOUNDER = "fondateur.ouimoon@gmail.com", PAUL = "paul.etoa@gmail.com", AMINA = "amina.nkoulou@yahoo.fr";
    private static final String CHRISTIAN = "christian.ndzana@gmail.com", BRUNO = "bruno.mbarga@gmail.com", SANDRINE = "sandrine.owona@gmail.com";
    private static final char[] PASSWORD = "Soleil de Kribi 7".toCharArray();
    private static final AdminPolicy POLICY = new AdminPolicy(Duration.ofMinutes(30), Duration.ofHours(2), 5,
            Duration.ofMinutes(2), Duration.ofMinutes(5));
    private static final String ROUTE = "/api/v1/admin/driver-withdrawals", APPROVED = "/api/v1/admin/approved-drivers";
    private static final String ADMIN_HEADER = "X-Waka-Admin-Session";
    private static final String WHY = "Signalé trois fois cette semaine pour excès de vitesse sur l’axe Douala–Yaoundé.";
    private static final JsonMapper JSON = new JsonMapper();
    private final String client = UUID.randomUUID().toString();
    private JdbcTemplate jdbc;
    private MutableClock clock;
    private Mailbox mailbox;
    private EmailAccounts emails;
    private PersistentAdminService admin;
    private AdminTeam team;
    private DriverWithdrawals withdrawals;
    private AdmissionReviewService reviews;
    private PersistentVoyageService voyages;
    private com.waka.drivers.DriverAccessService access;
    private PersistentDriverApplicationService driverFiles;
    private byte[][] keys;
    private String gate;

    @BeforeEach void prepare() {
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
        emails = new EmailAccounts(sessions, new ProfileCrypto(keys[3], keys[4], "email-local", random),
                new PasswordHasher(1_000, random), mailbox, EmailAccounts.Policy.standard(), random);
        admin = new PersistentAdminService(sessions, jdbc, manager, new AdminCrypto(keys[5], keys[6], "cle-locale", random), POLICY, clock, FOUNDER);
        team = new AdminTeam(admin, mailbox);
        var crypto = new AdmissionCrypto(keys[7], keys[8], "cle-locale", random);
        var applications = new PersistentDriverApplicationService(sessions, jdbc, manager, crypto, Duration.ofSeconds(600), clock, DocumentCatalog.CURRENT);
        withdrawals = new DriverWithdrawals(admin, jdbc, crypto, gate);
        reviews = new AdmissionReviewService(sessions, admin, applications, jdbc, crypto);
        voyages = new PersistentVoyageService(sessions, jdbc, applications, new ProfileCrypto(keys[9], keys[10], "profil-local", random), clock);
        access = new com.waka.drivers.DriverAccessService(sessions, applications);
        driverFiles = applications;
    }

    @AfterEach void cleanOnlyOurRandomNamespace() {
        try {
            if (jdbc != null && gate != null) {
                List<String> refs = new ArrayList<>(jdbc.queryForList("SELECT id FROM identity_account WHERE gate_hash=?", String.class, gate));
                refs.addAll(jdbc.queryForList("SELECT id FROM admin_invitation WHERE gate_hash=?", String.class, gate));
                refs.addAll(jdbc.queryForList("SELECT id FROM admin_grant WHERE gate_hash=?", String.class, gate));
                refs.addAll(jdbc.queryForList("SELECT id FROM driver_withdrawal WHERE gate_hash=?", String.class, gate));
                for (String ref : refs) jdbc.update("DELETE FROM audit_event WHERE object_ref=? OR actor_ref=?", ref, ref);
                for (String table : List.of("driver_withdrawal", "admission_decision", "voyage_reservation", "voyage_price", "voyage_stop", "voyage",
                        "driver_application_command", "driver_application", "admin_staff_post", "admin_invitation", "admin_session", "admin_totp", "admin_grant",
                        "identity_email_code", "identity_password_failure", "identity_session_recovery", "identity_session",
                        "filing_city", "connection_city", "connection_city_day", "identity_account", "identity_google_token_use", "identity_session_gate")) {
                    jdbc.update("DELETE FROM " + table + " WHERE gate_hash=?", gate);
                }
            }
        } finally {
            if (keys != null) for (byte[] key : keys) Arrays.fill(key, (byte) 0);
        }
    }

    @Test void anExaminerAsksTheChiefDecidesAndNothingIsDeleted() throws Exception {
        Staff founder = staff(signUp(FOUNDER));
        team.invite(founder.person.token, client, founder.adminToken, PAUL, StaffPost.EXAMINATEUR, CHEF);
        team.invite(founder.person.token, client, founder.adminToken, AMINA, StaffPost.EXAMINATEUR, MEMBRE);
        team.invite(founder.person.token, client, founder.adminToken, CHRISTIAN, StaffPost.EXAMINATEUR, MEMBRE);
        team.invite(founder.person.token, client, founder.adminToken, BRUNO, StaffPost.MARKETING, MEMBRE);
        Staff paul = staff(signUp(PAUL)), amina = staff(signUp(AMINA)), christian = staff(signUp(CHRISTIAN)), bruno = staff(signUp(BRUNO));
        UUID driver = person("herve.manga@gmail.com"), rider = person("aline.mballa@gmail.com");
        UUID file = application(driver, "approved", 1, null, "2026-11-20T08:00:00Z");
        decision(file, paul.person.account);
        UUID voyage = voyage(driver, file, "2026-12-20T07:00:00Z");
        seat(voyage, rider, 2, "confirmed");
        MockMvc mvc = mvc();

        // Without ADMISSION (marketing), without the administrative session, without any session: refused, nothing written.
        expect(mvc, as(bruno, get(ROUTE)), 403, "ACTION_NOT_ALLOWED");
        expect(mvc, ask(bruno, file, UUID.randomUUID(), "CONDUITE_DANGEREUSE", WHY), 403, "ACTION_NOT_ALLOWED");
        expect(mvc, post(ROUTE).header("Authorization", "Bearer " + new String(amina.person.token)).header("X-Waka-Client-Instance", client)
                .contentType("application/json").content(body(file, UUID.randomUUID(), "CONDUITE_DANGEREUSE", WHY)), 401, null, "no admin session");
        expect(mvc, get(ROUTE), 401, null, "no session");
        // Strict input: unknown reason, empty text, a field too many, an identifier that is not one.
        expect(mvc, ask(amina, file, UUID.randomUUID(), "SUPPRESSION", WHY), 400, null, "unknown reason");
        expect(mvc, ask(amina, file, UUID.randomUUID(), "CONDUITE_DANGEREUSE", "   "), 400, null, "empty text");
        expect(mvc, as(amina, post(ROUTE)).contentType("application/json").content("{\"applicationId\":\"" + file + "\",\"key\":\"" + UUID.randomUUID()
                + "\",\"reasonCode\":\"AUTRE\",\"details\":\"x\",\"state\":\"accepted\"}"), 400, null, "a field too many");
        expect(mvc, ask(amina, file, UUID.randomUUID(), "AUTRE", "<script>alert(1)</script>".repeat(30)), 400, null, "more than 500 characters");
        assertEquals(0, count("driver_withdrawal"));

        // Amina asks; a second click gives the same request back; the same key with another text is refused.
        UUID key = UUID.randomUUID();
        JsonNode asked = json(expect(mvc, ask(amina, file, key, "CONDUITE_DANGEREUSE", WHY), 200, null));
        assertEquals("pending", asked.get("state").asString());
        assertTrue(asked.get("mine").asBoolean());
        assertFalse(asked.get("mayDecide").asBoolean());
        assertEquals(WHY, asked.get("details").asString());
        assertEquals(1, asked.get("upcomingVoyages").asInt());
        assertEquals(2, asked.get("upcomingPassengers").asInt());
        JsonNode again = json(expect(mvc, ask(amina, file, key, "CONDUITE_DANGEREUSE", WHY), 200, null));
        assertEquals(asked.get("withdrawalId").asString(), again.get("withdrawalId").asString());
        assertTrue(again.get("replay").asBoolean());
        expect(mvc, ask(amina, file, key, "AUTRE", WHY), 409, "IDEMPOTENCY_KEY_REUSED");
        // One request waits per driver: Christian cannot ask again.
        expect(mvc, ask(christian, file, UUID.randomUUID(), "PLAINTES_REPETEES", WHY), 409, "WITHDRAWAL_PENDING");
        String id = asked.get("withdrawalId").asString();
        // The text is kept encrypted, never in clear in the database.
        byte[] stored = jdbc.queryForObject("SELECT details_cipher FROM driver_withdrawal WHERE gate_hash=? AND id=?", byte[].class, gate, id);
        assertFalse(new String(stored, StandardCharsets.ISO_8859_1).contains("Signal"));

        // The queue is shared: Christian reads it, but neither he nor Amina may decide (an examiner never removes alone).
        JsonNode seen = json(expect(mvc, as(christian, get(ROUTE)), 200, null));
        assertEquals(1, seen.size());
        assertFalse(seen.get(0).get("mayDecide").asBoolean());
        assertEquals(WHY, seen.get(0).get("details").asString());
        expect(mvc, as(christian, post(ROUTE + "/" + id + "/accept")).contentType("application/json").content("{}"), 403, "ACTION_NOT_ALLOWED");
        expect(mvc, as(amina, post(ROUTE + "/" + id + "/accept")).contentType("application/json").content("{}"), 403, "ACTION_NOT_ALLOWED");
        expect(mvc, as(bruno, post(ROUTE + "/" + id + "/accept")).contentType("application/json").content("{}"), 403, "ACTION_NOT_ALLOWED");
        assertEquals("approved", jdbc.queryForObject("SELECT state FROM driver_application WHERE gate_hash=? AND id=?", String.class, gate, file.toString()));

        // The chief examiner sees he may decide; a refusal needs its reason, an acceptance no field.
        JsonNode forPaul = json(expect(mvc, as(paul, get(ROUTE)), 200, null));
        assertTrue(forPaul.get(0).get("mayDecide").asBoolean());
        expect(mvc, as(paul, post(ROUTE + "/" + id + "/refuse")).contentType("application/json").content("{}"), 400, null, "refusal without reason");
        expect(mvc, as(paul, post(ROUTE + "/" + id + "/refuse")).contentType("application/json").content("{\"reason\":\"PARCE_QUE\"}"), 400, null, "unknown refusal");
        expect(mvc, as(paul, post(ROUTE + "/" + id + "/accept")).contentType("application/json").content("{\"reason\":\"AUTRE\"}"), 400, null, "accept with a field");
        expect(mvc, as(paul, post(ROUTE + "/not-an-id/accept")).contentType("application/json").content("{}"), 400, null, "bad identifier");
        expect(mvc, as(paul, post(ROUTE + "/" + UUID.randomUUID() + "/accept")).contentType("application/json").content("{}"), 404, "RESOURCE_NOT_FOUND");
        JsonNode accepted = json(expect(mvc, as(paul, post(ROUTE + "/" + id + "/accept")).contentType("application/json").content("{}"), 200, null));
        assertEquals("accepted", accepted.get("state").asString());
        // A second click gives the same decision back; the founder, arriving after, is told it is decided.
        assertTrue(json(expect(mvc, as(paul, post(ROUTE + "/" + id + "/accept")).contentType("application/json").content("{}"), 200, null))
                .get("replay").asBoolean());
        expect(mvc, as(founder, post(ROUTE + "/" + id + "/refuse")).contentType("application/json").content("{\"reason\":\"AUTRE\"}"), 409, "ALREADY_DECIDED");

        // Nothing deleted: the file is closed as withdrawn with its decisions; no file serves the driver any more, so no
        // ride reaches him (the access reads the open or serving file only). His voyage leaves the search and takes no
        // booking; the passengers already booked stay for the assistance.
        assertEquals("withdrawn", jdbc.queryForObject("SELECT state FROM driver_application WHERE gate_hash=? AND id=?", String.class, gate, file.toString()));
        assertEquals(0, jdbc.queryForObject("SELECT COUNT(*) FROM driver_application WHERE gate_hash=? AND account_id=? AND (open_marker=1 OR serving_marker=1)",
                Integer.class, gate, driver.toString()));
        assertEquals(1, count("admission_decision"));
        assertEquals(1, count("voyage_reservation"));
        assertTrue(voyages.upcoming(paul.person.token, client).isEmpty());
        UUID other = person("carine.ateba@gmail.com");
        var refused = assertThrows(VoyageException.class, () -> voyages.reserve(signIn("carine.ateba@gmail.com").token, client, UUID.randomUUID(), voyage, 0, 1, 1));
        assertEquals(VoyageException.Code.NOT_FOUND, refused.code());
        assertNotNull(other);
        // A withdrawn driver is no longer approved: no new request about him.
        expect(mvc, ask(christian, file, UUID.randomUUID(), "AUTRE", WHY), 409, "NOT_APPROVED");

        // The journal: who asked, who accepted, with the reason codes only.
        assertEquals(List.of("DRIVER_WITHDRAWAL_REQUESTED:" + amina.person.account + ":CONDUITE_DANGEREUSE",
                        "DRIVER_WITHDRAWAL_ACCEPTED:" + paul.person.account + ":CONDUITE_DANGEREUSE"),
                jdbc.query("SELECT event_type,actor_ref,reason_code FROM audit_event WHERE object_ref=? AND outcome='APPLIED' ORDER BY id",
                        (rs, n) -> rs.getString(1) + ":" + rs.getString(2) + ":" + rs.getString(3), id));
        // The attempts refused (security review): Christian and Amina tried to accept without being deciders, Bruno
        // without even the admission access.
        assertEquals(List.of("DRIVER_WITHDRAWAL_DECISION_DENIED:" + christian.person.account + ":NOT_A_DECIDER",
                        "DRIVER_WITHDRAWAL_DECISION_DENIED:" + amina.person.account + ":NOT_A_DECIDER",
                        "DRIVER_WITHDRAWAL_DECISION_DENIED:" + bruno.person.account + ":NO_ADMISSION"),
                jdbc.query("SELECT event_type,actor_ref,reason_code FROM audit_event WHERE object_ref=? AND outcome='DENIED' ORDER BY id",
                        (rs, n) -> rs.getString(1) + ":" + rs.getString(2) + ":" + rs.getString(3), id));

        // Founder, 13 December 2026: the driver reads in his app that his authorization is withdrawn, with the reason
        // chosen in the list; never the examiner's text. Only his own account is read: another one sees nothing of it.
        MockMvc driverMvc = driverMvc();
        Person herve = signIn("herve.manga@gmail.com");
        MvcResult own = expect(driverMvc, get("/api/v1/driver/access").header("Authorization", "Bearer " + new String(herve.token))
                .header("X-Waka-Client-Instance", client), 200, null);
        JsonNode mine = json(own);
        assertEquals("none", mine.get("access").asString());
        assertEquals("AUTHORIZATION_WITHDRAWN", mine.get("reasons").get(0).asString());
        assertEquals(1, mine.get("reasons").size());
        assertEquals("CONDUITE_DANGEREUSE", mine.get("withdrawal").get("reasonCode").asString());
        assertEquals("taxi", mine.get("withdrawal").get("category").asString());
        assertEquals(3, mine.get("withdrawal").size(), "the reason, the type and the moment, nothing else");
        String raw = body(own);
        assertFalse(raw.contains("Signal") || raw.contains("excès") || raw.contains(amina.person.account.toString())
                || raw.contains(paul.person.account.toString()), "no internal text nor who asked or decided");
        Person aline = signIn("aline.mballa@gmail.com");
        JsonNode stranger = json(expect(driverMvc, get("/api/v1/driver/access").header("Authorization", "Bearer " + new String(aline.token))
                .header("X-Waka-Client-Instance", client), 200, null));
        assertTrue(stranger.get("withdrawal").isNull());
        assertEquals("NO_APPLICATION", stranger.get("reasons").get(0).asString());
        expect(driverMvc, get("/api/v1/driver/access?accountId=" + driver).header("Authorization", "Bearer " + new String(aline.token))
                .header("X-Waka-Client-Instance", client), 400, null, "no account chosen by the request");
        expect(driverMvc, get("/api/v1/driver/access"), 401, null, "no session");
        // He sends a new file: the withdrawal stays told while it is examined; once approved again, it is gone.
        // A real file (the hand-made rows of this test carry no readable vehicle).
        UUID refiled = driverFiles.create(herve.token, client, UUID.randomUUID(), "taxi").applicationId();
        JsonNode drafting = json(expect(driverMvc, get("/api/v1/driver/access").header("Authorization", "Bearer " + new String(herve.token))
                .header("X-Waka-Client-Instance", client), 200, null));
        assertEquals("NOT_APPROVED", drafting.get("reasons").get(0).asString());
        assertEquals("CONDUITE_DANGEREUSE", drafting.get("withdrawal").get("reasonCode").asString());
        jdbc.update("UPDATE driver_application SET state='approved',submitted_at=? WHERE gate_hash=? AND id=?",
                sql(Instant.parse("2026-12-10T08:00:00Z")), gate, refiled.toString());
        JsonNode back = json(expect(driverMvc, get("/api/v1/driver/access").header("Authorization", "Bearer " + new String(herve.token))
                .header("X-Waka-Client-Instance", client), 200, null));
        assertTrue(back.get("withdrawal").isNull());
    }

    @Test void nobodyDecidesHisOwnRequestTheDeputyRefusesAndAChangeOfSituationClosesWithTheDriver() {
        Staff founder = staff(signUp(FOUNDER));
        team.invite(founder.person.token, client, founder.adminToken, PAUL, StaffPost.EXAMINATEUR, CHEF);
        team.invite(founder.person.token, client, founder.adminToken, SANDRINE, StaffPost.SUPPLEANT, CHEF);
        team.invite(founder.person.token, client, founder.adminToken, AMINA, StaffPost.EXAMINATEUR, MEMBRE);
        Staff paul = staff(signUp(PAUL)), sandrine = staff(signUp(SANDRINE)), amina = staff(signUp(AMINA));
        UUID driver = person("herve.manga@gmail.com");
        UUID file = application(driver, "approved", 1, null, "2026-11-20T08:00:00Z");

        // The chief asks: he may not decide his own request; the deputy refuses it with its reason; the driver stays.
        var asked = withdrawals.request(paul.person.token, client, paul.adminToken, file, UUID.randomUUID(), "PLAINTES_REPETEES", WHY);
        assertFalse(asked.mayDecide());
        var own = assertThrows(AdmissionException.class, () -> withdrawals.decide(paul.person.token, client, paul.adminToken, asked.withdrawalId(), true, null));
        assertEquals(AdmissionException.Code.CONFLICT_OF_INTEREST, own.code());
        // The attempt stays in the journal; a second click in the same minute adds no line.
        assertThrows(AdmissionException.class, () -> withdrawals.decide(paul.person.token, client, paul.adminToken, asked.withdrawalId(), true, null));
        assertEquals(List.of(paul.person.account + ":CONFLICT_OF_INTEREST:DENIED"), jdbc.query(
                "SELECT actor_ref,reason_code,outcome FROM audit_event WHERE event_type='DRIVER_WITHDRAWAL_DECISION_DENIED' AND object_ref=?",
                (rs, n) -> rs.getString(1) + ":" + rs.getString(2) + ":" + rs.getString(3), asked.withdrawalId().toString()));
        var refusedOne = withdrawals.decide(sandrine.person.token, client, sandrine.adminToken, asked.withdrawalId(), false, "AVERTISSEMENT_SUFFIT");
        assertEquals("refused", refusedOne.state());
        assertEquals("AVERTISSEMENT_SUFFIT", refusedOne.decisionReason());
        assertEquals("approved", jdbc.queryForObject("SELECT state FROM driver_application WHERE gate_hash=? AND id=?", String.class, gate, file.toString()));

        // During a change of situation (approved file serving, new one in draft), an accepted withdrawal closes both:
        // the draft is never sent; the founder decides.
        jdbc.update("UPDATE driver_application SET open_marker=NULL,serving_marker=1 WHERE gate_hash=? AND id=?", gate, file.toString());
        UUID draft = application(driver, "draft", 1, null, null);
        var second = withdrawals.request(amina.person.token, client, amina.adminToken, file, UUID.randomUUID(), "FAUX_DOCUMENTS", WHY);
        assertEquals("accepted", withdrawals.decide(founder.person.token, client, founder.adminToken, second.withdrawalId(), true, null).state());
        assertEquals(List.of("withdrawn", "withdrawn"), jdbc.query("SELECT state FROM driver_application WHERE gate_hash=? AND id IN (?,?)",
                (rs, n) -> rs.getString(1), gate, file.toString(), draft.toString()));
        assertEquals(0, jdbc.queryForObject("SELECT COUNT(*) FROM driver_application WHERE gate_hash=? AND (open_marker=1 OR serving_marker=1)", Integer.class, gate));
        // A staff member who is also a driver may not ask about his own file.
        UUID paulsFile = application(paul.person.account, "approved", 1, null, "2026-11-21T08:00:00Z");
        var self = assertThrows(AdmissionException.class, () -> withdrawals.request(paul.person.token, client, paul.adminToken, paulsFile,
                UUID.randomUUID(), "AUTRE", WHY));
        assertEquals(AdmissionException.Code.CONFLICT_OF_INTEREST, self.code());
    }

    /** « Il peut pas me toucher » (founder, 30 December 2026): nobody withdraws the founder as a driver, nor finds him in the list. */
    @Test void nobodyWithdrawsTheFounder() {
        Staff founder = staff(signUp(FOUNDER));
        team.invite(founder.person.token, client, founder.adminToken, PAUL, StaffPost.EXAMINATEUR, CHEF);
        team.invite(founder.person.token, client, founder.adminToken, SANDRINE, StaffPost.SUPPLEANT, CHEF);
        Staff paul = staff(signUp(PAUL)), sandrine = staff(signUp(SANDRINE));
        UUID foundersFile = application(founder.person.account, "approved", 1, null, "2026-11-20T08:00:00Z");
        for (Staff who : List.of(paul, sandrine)) {
            var refused = assertThrows(AdmissionException.class, () -> withdrawals.request(who.person.token, client, who.adminToken, foundersFile,
                    UUID.randomUUID(), "AUTRE", WHY));
            assertEquals(AdmissionException.Code.NOT_FOUND, refused.code());
            assertTrue(withdrawals.approvedDrivers(who.person.token, client, who.adminToken, null, founder.person.account).items().isEmpty());
        }
        // Asked about somebody who then holds the founder's right: the request is no longer decided by the others.
        UUID driver = person("herve.manga@gmail.com");
        UUID file = application(driver, "approved", 1, null, "2026-11-21T08:00:00Z");
        var asked = withdrawals.request(paul.person.token, client, paul.adminToken, file, UUID.randomUUID(), "AUTRE", WHY);
        jdbc.update("INSERT INTO admin_grant (gate_hash,id,account_id,admin_function,granted_at,granted_by,reason_code) VALUES (?,?,?,'HABILITATIONS',?,'main','A_LA_MAIN')",
                gate, UUID.randomUUID().toString(), driver.toString(), java.time.LocalDateTime.ofInstant(clock.instant(), java.time.ZoneOffset.UTC));
        var late = assertThrows(AdmissionException.class, () -> withdrawals.decide(sandrine.person.token, client, sandrine.adminToken, asked.withdrawalId(), true, null));
        assertEquals(AdmissionException.Code.NOT_FOUND, late.code());
        for (Staff who : List.of(paul, sandrine)) assertTrue(withdrawals.list(who.person.token, client, who.adminToken).isEmpty(), "nor seen in their list");
        assertEquals(1, withdrawals.list(founder.person.token, client, founder.adminToken).size());
        assertEquals(2, jdbc.queryForObject("SELECT COUNT(*) FROM driver_application WHERE gate_hash=? AND state='approved'", Integer.class, gate));
    }

    /** Security review, 13 December 2026: twenty requests waiting per examiner; a replaced file is not withdrawn. */
    @Test void anExaminerCannotFillTheListAndANewerFileIsNotWithdrawnByAnOldRequest() {
        Staff founder = staff(signUp(FOUNDER));
        team.invite(founder.person.token, client, founder.adminToken, AMINA, StaffPost.EXAMINATEUR, MEMBRE);
        team.invite(founder.person.token, client, founder.adminToken, SANDRINE, StaffPost.SUPPLEANT, CHEF);
        Staff amina = staff(signUp(AMINA)), sandrine = staff(signUp(SANDRINE));
        List<UUID> files = new ArrayList<>();
        for (int i = 0; i < 21; i++) {
            files.add(application(person("chauffeur" + i + ".ouimoon@gmail.com"), "approved", 1, null, "2026-11-20T08:00:00Z"));
        }
        List<DriverWithdrawals.Withdrawal> asked = new ArrayList<>();
        for (int i = 0; i < 20; i++) asked.add(withdrawals.request(amina.person.token, client, amina.adminToken, files.get(i), UUID.randomUUID(), "AUTRE", WHY));
        var full = assertThrows(AdmissionException.class, () -> withdrawals.request(amina.person.token, client, amina.adminToken, files.get(20),
                UUID.randomUUID(), "AUTRE", WHY));
        assertEquals(AdmissionException.Code.TOO_MANY_PENDING, full.code());
        // Once one is decided, she may ask again.
        assertEquals("refused", withdrawals.decide(sandrine.person.token, client, sandrine.adminToken, asked.get(19).withdrawalId(), false,
                "MOTIF_INSUFFISANT").state());
        assertEquals("pending", withdrawals.request(amina.person.token, client, amina.adminToken, files.get(20), UUID.randomUUID(), "AUTRE", WHY).state());

        // The driver of the first request changed his situation since: the old file is replaced by a newer approved one.
        UUID old = files.get(0);
        String driver = jdbc.queryForObject("SELECT account_id FROM driver_application WHERE gate_hash=? AND id=?", String.class, gate, old.toString());
        jdbc.update("UPDATE driver_application SET state='replaced',open_marker=NULL WHERE gate_hash=? AND id=?", gate, old.toString());
        UUID newer = application(UUID.fromString(driver), "approved", 1, null, "2026-12-01T08:00:00Z");
        var replaced = assertThrows(AdmissionException.class, () -> withdrawals.decide(sandrine.person.token, client, sandrine.adminToken,
                asked.get(0).withdrawalId(), true, null));
        assertEquals(AdmissionException.Code.NOT_APPROVED, replaced.code());
        assertEquals("approved", jdbc.queryForObject("SELECT state FROM driver_application WHERE gate_hash=? AND id=?", String.class, gate, newer.toString()));
        // The deputy accepts another one; the founder alone accepts a third, journaled under his own scope.
        assertEquals("accepted", withdrawals.decide(sandrine.person.token, client, sandrine.adminToken, asked.get(1).withdrawalId(), true, null).state());
        assertEquals("accepted", withdrawals.decide(founder.person.token, client, founder.adminToken, asked.get(2).withdrawalId(), true, null).state());
        assertEquals("HABILITATIONS", jdbc.queryForObject("SELECT actor_scope FROM audit_event WHERE object_ref=? AND event_type='DRIVER_WITHDRAWAL_ACCEPTED'",
                String.class, asked.get(2).withdrawalId().toString()));
        assertEquals("ADMISSION", jdbc.queryForObject("SELECT actor_scope FROM audit_event WHERE object_ref=? AND event_type='DRIVER_WITHDRAWAL_ACCEPTED'",
                String.class, asked.get(1).withdrawalId().toString()));
    }

    @Test void theQueueAndTheApprovedDriversAreReadPageByPageWithoutGapsOrRepeats() throws Exception {
        Staff founder = staff(signUp(FOUNDER));
        team.invite(founder.person.token, client, founder.adminToken, AMINA, StaffPost.EXAMINATEUR, MEMBRE);
        Staff amina = staff(signUp(AMINA));
        Instant first = Instant.parse("2026-11-01T08:00:00Z");
        Set<String> submitted = new HashSet<>(), approved = new HashSet<>();
        for (int i = 0; i < 75; i++) {
            UUID candidate = person("candidat" + i + ".ouimoon@gmail.com");
            // Two files share each second, so the identifier orders them.
            String at = first.plusSeconds(i / 2).toString();
            if (i % 5 == 0) approved.add(application(candidate, "approved", 1, null, at).toString());
            else submitted.add(application(candidate, "submitted", 1, null, at).toString());
        }
        application(amina.person.account, "submitted", 1, null, first.toString());
        MockMvc mvc = mvc();

        Set<String> read = new HashSet<>();
        JsonNode page = json(expect(mvc, as(amina, get("/api/v1/admin/work-items?category=admission")), 200, null));
        assertEquals(DriverWithdrawals.PAGE, page.get("items").size());
        String next = page.get("next").asString();
        page.get("items").forEach(item -> read.add(item.get("applicationId").asString()));
        page = json(expect(mvc, as(amina, get("/api/v1/admin/work-items?category=admission&after=" + next)), 200, null));
        page.get("items").forEach(item -> assertTrue(read.add(item.get("applicationId").asString()), "never twice"));
        assertTrue(page.get("next").isNull());
        assertEquals(submitted, read, "every file once, never the examiner's own");
        expect(mvc, as(amina, get("/api/v1/admin/work-items?category=admission&after=12_abc")), 400, null, "cursor not given by the server");
        expect(mvc, as(amina, get("/api/v1/admin/work-items?category=admission&after=" + next + "&after=" + next)), 400, null, "twice");

        JsonNode list = json(expect(mvc, as(amina, get(APPROVED)), 200, null));
        assertEquals(approved.size(), list.get("items").size());
        assertTrue(list.get("next").isNull());
        String one = approved.iterator().next();
        String account = jdbc.queryForObject("SELECT account_id FROM driver_application WHERE gate_hash=? AND id=?", String.class, gate, one);
        JsonNode found = json(expect(mvc, as(amina, get(APPROVED + "?account=" + account)), 200, null));
        assertEquals(1, found.get("items").size());
        assertEquals(one, found.get("items").get(0).get("applicationId").asString());
        expect(mvc, as(amina, get(APPROVED + "?account=" + account + "&name=Paul")), 400, null, "unknown parameter");
        expect(mvc, as(amina, get(APPROVED + "?account=%27%20OR%201=1")), 400, null, "injection");
    }

    private RequestBuilder ask(Staff who, UUID file, UUID key, String reason, String details) {
        return as(who, post(ROUTE)).contentType("application/json").content(body(file, key, reason, details));
    }
    private static String body(UUID file, UUID key, String reason, String details) {
        try {
            var node = JSON.createObjectNode();
            node.put("applicationId", file.toString()); node.put("key", key.toString()); node.put("reasonCode", reason); node.put("details", details);
            return JSON.writeValueAsString(node);
        } catch (Exception e) { throw new IllegalStateException(e); }
    }
    private MockMvc mvc() {
        var beans = new DefaultListableBeanFactory();
        beans.registerSingleton("withdrawals", withdrawals);
        beans.registerSingleton("reviews", reviews);
        return MockMvcBuilders.standaloneSetup(new DriverWithdrawalController(beans.getBeanProvider(DriverWithdrawals.class)),
                        new AdmissionReviewController(beans.getBeanProvider(AdmissionReviewService.class)))
                .setControllerAdvice(new ApiExceptionHandler()).addFilters(new RequestDiagnosticsFilter()).build();
    }
    private MockMvc driverMvc() {
        var beans = new DefaultListableBeanFactory();
        beans.registerSingleton("access", access);
        return MockMvcBuilders.standaloneSetup(new com.waka.identity.api.DriverAccessController(beans.getBeanProvider(com.waka.drivers.DriverAccessService.class)))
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
    private UUID application(UUID driver, String state, Integer open, Integer serving, String submitted) {
        UUID id = UUID.randomUUID();
        LocalDateTime created = sql(submitted == null ? Instant.parse("2026-10-01T08:00:00Z") : Instant.parse(submitted).minus(Duration.ofHours(1)));
        jdbc.update("INSERT INTO driver_application (gate_hash,id,account_id,requested_category,state,open_marker,serving_marker,version,key_id,"
                + "vehicle_cipher,created_at,updated_at,submitted_at) VALUES (?,?,?,'taxi',?,?,?,3,'cle-locale',?,?,?,?)", gate, id.toString(),
                driver.toString(), state, open, serving, new byte[32], created, created, submitted == null ? null : sql(Instant.parse(submitted)));
        return id;
    }
    private void decision(UUID application, UUID agent) {
        jdbc.update("INSERT INTO admission_decision (gate_hash,id,application_id,examined_version,agent_account_id,admin_function,action,reason_code,"
                + "key_id,request_mac,payload_mac,decided_at) VALUES (?,?,?,3,?,'ADMISSION','approve','DOSSIER_COMPLET','cle-locale',?,?,?)",
                gate, UUID.randomUUID().toString(), application.toString(), agent.toString(), mac(), mac(), sql(Instant.parse("2026-11-21T08:00:00Z")));
    }
    private UUID voyage(UUID driver, UUID application, String departure) {
        UUID id = UUID.randomUUID();
        jdbc.update("INSERT INTO voyage (gate_hash,id,driver_account_id,application_id,category,seats,state,departure_at,request_mac,payload_mac,created_at) "
                + "VALUES (?,?,?,?,'taxi',4,'published',?,?,?,?)", gate, id.toString(), driver.toString(), application.toString(),
                sql(Instant.parse(departure)), mac(), mac(), sql(Instant.parse("2026-12-01T08:00:00Z")));
        return id;
    }
    private void seat(UUID voyage, UUID rider, int seats, String state) {
        LocalDateTime created = sql(Instant.parse("2026-12-02T08:00:00Z"));
        jdbc.update("INSERT INTO voyage_reservation (gate_hash,id,voyage_id,client_account_id,from_index,to_index,seats,seat_price_xaf,total_xaf,state,"
                + "request_mac,payload_mac,created_at,hold_expires_at) VALUES (?,?,?,?,0,1,?,5000,?,?,?,?,?,?)", gate,
                UUID.randomUUID().toString(), voyage.toString(), rider.toString(), seats, 5000 * seats, state, mac(), mac(), created, created.plusMinutes(3));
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
    private static String mac() {
        byte[] bytes = new byte[32];
        new SecureRandom().nextBytes(bytes);
        return HexFormat.of().formatHex(bytes);
    }
    private static LocalDateTime sql(Instant value) { return LocalDateTime.ofInstant(value, ZoneOffset.UTC); }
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
