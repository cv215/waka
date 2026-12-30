package com.waka.identity.admin;

import com.waka.finance.Ledger;
import com.waka.finance.PaymentService;
import com.waka.geo.GeoPoint;
import com.waka.identity.admission.FileAnswers;
import com.waka.identity.admission.AdmissionCrypto;
import com.waka.identity.admission.AdmissionReviewService;
import com.waka.identity.admission.DocumentCatalog;
import com.waka.identity.admission.EndDates;
import com.waka.identity.admission.PersistentDriverApplicationService;
import com.waka.identity.admission.VehicleFields;
import com.waka.identity.email.EmailException;
import com.waka.identity.email.EmailSender;
import com.waka.identity.email.PasswordHasher;
import com.waka.identity.files.DriverDocumentService;
import com.waka.identity.files.IdentityVideoFixtures;
import com.waka.identity.files.PrivateFileStore;
import com.waka.identity.files.VehiclePhotoService;
import com.waka.identity.otp.OtpCrypto;
import com.waka.identity.otp.OtpPolicy;
import com.waka.identity.otp.PersistedOtpProofVerifier;
import com.waka.identity.otp.PersistentOtpService;
import com.waka.identity.otp.SmsGateway;
import com.waka.identity.otp.SmsMessage;
import com.waka.identity.profile.ProfileCrypto;
import com.waka.identity.session.EmailAccounts;
import com.waka.identity.session.PersistentSessionService;
import com.waka.identity.session.SessionCrypto;
import com.waka.identity.session.SessionException;
import com.waka.identity.session.SessionGrant;
import com.waka.identity.session.SessionPolicy;
import com.waka.mobility.quote.PersistentQuoteService;
import com.waka.mobility.quote.PersistentQuoteService.Mode;
import com.waka.mobility.ride.PersistentRideService;
import com.waka.mobility.voyage.PersistentVoyageService;
import com.waka.mobility.voyage.VoyageException;
import com.waka.notifications.NotificationService;
import com.waka.notifications.PushSender;
import java.awt.image.BufferedImage;
import java.io.ByteArrayOutputStream;
import java.math.BigDecimal;
import java.nio.charset.StandardCharsets;
import java.nio.file.Path;
import java.security.SecureRandom;
import java.time.Clock;
import java.time.Duration;
import java.time.Instant;
import java.time.LocalDate;
import java.time.LocalDateTime;
import java.time.ZoneId;
import java.time.ZoneOffset;
import java.util.ArrayList;
import java.util.Arrays;
import java.util.EnumSet;
import java.util.List;
import java.util.Map;
import java.util.Set;
import java.util.UUID;
import java.util.concurrent.ConcurrentHashMap;
import java.util.concurrent.atomic.AtomicReference;
import java.util.function.Supplier;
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
 * Founder, 19 December 2026 (« Les 4 corrections »), on the real MySQL: the assistance suspends an account and lifts the
 * suspension, with a reason (T40). Every session and device ends at once; signing in says why, only to the right password
 * or Google; no quote, ride, voyage, payment, withdrawal nor driver file; a suspended driver gets no proposal and his voyages
 * leave the search; a ride under way goes on; no money, right or post is ever written. Nobody suspends himself nor the
 * founder; the team is the founder's; foreign identifiers give 404. Random keys give each run its own namespace.
 */
@EnabledIfEnvironmentVariable(named = "WAKA_VERIFY_MYSQL", matches = "true")
class AccountSuspensionMySqlVerificationTest {
    private record Login(char[] token, UUID account, String client) { }
    private static final GeoPoint CENTRE = new GeoPoint(new BigDecimal("3.848"), new BigDecimal("11.502"));
    private static final GeoPoint THERE = new GeoPoint(new BigDecimal("3.87"), new BigDecimal("11.52"));
    private static final String PAUL = "paul.etoa@gmail.com";
    private static final char[] PASSWORD = "Soleil de Kribi 7".toCharArray();
    private static final String REASON = "Plaintes répétées de passagers à Kribi, à vérifier avec lui avant toute course";
    @TempDir Path storage;
    private JdbcTemplate jdbc;
    private byte[][] keys;
    private MutableClock clock;
    private CapturingGateway gateway;
    private PersistentOtpService otp;
    private PersistentSessionService sessions;
    private PersistentAdminService admin;
    private AccountSuspensions suspensions;
    private EmailAccounts emails;
    private VehiclePhotoService photos;
    private PersistentDriverApplicationService applications;
    private DriverDocumentService documents;
    private AdmissionReviewService reviews;
    private PersistentQuoteService quotes;
    private PersistentRideService rides;
    private PaymentService pay;
    private NotificationService notifications;
    private PersistentVoyageService voyages;
    private final Map<UUID, byte[]> secrets = new ConcurrentHashMap<>();
    private String gate, otpGate;
    private byte[] jpeg;
    private LocalDate nextYear;
    /** The founder (every function) and an agent of the customer service (ASSISTANCE only), each with an open administration. */
    private Login founder, agent;
    private char[] founderAdmin, agentAdmin;

    @BeforeEach void prepare() throws Exception {
        String url = required("WAKA_DB_URL");
        if (!url.startsWith("jdbc:mysql://127.0.0.1:3306/waka_test?")
                || !url.contains("sslMode=VERIFY_CA") || url.contains("user=") || url.contains("password=")) {
            throw new IllegalStateException("LOCAL_TEST_DATABASE_REQUIRED");
        }
        DriverManagerDataSource source = new DriverManagerDataSource();
        source.setUrl(url); source.setUsername(required("WAKA_DB_USER")); source.setPassword(required("WAKA_DB_PASSWORD"));
        jdbc = new JdbcTemplate(source); jdbc.setQueryTimeout(5);
        var manager = new DataSourceTransactionManager(source);
        SecureRandom random = new SecureRandom();
        keys = new byte[24][32];
        for (byte[] key : keys) random.nextBytes(key);
        OtpCrypto otpCrypto = new OtpCrypto(keys[0], keys[1], random);
        clock = new MutableClock(); gateway = new CapturingGateway();
        otp = new PersistentOtpService(jdbc, manager, otpCrypto, new OtpPolicy(100), gateway, clock);
        sessions = new PersistentSessionService(jdbc, manager, new PersistedOtpProofVerifier(jdbc, otpCrypto, clock),
                new SessionCrypto(keys[2], random), new SessionPolicy(Duration.ofSeconds(7200), Duration.ofSeconds(1800)), clock);
        gate = sessions.identityGateHash();
        admin = new PersistentAdminService(sessions, jdbc, manager, new AdminCrypto(keys[3], keys[4], "cle-1", random),
                new AdminPolicy(Duration.ofSeconds(900), Duration.ofSeconds(3600), 5, Duration.ofSeconds(120), Duration.ofSeconds(300)), clock);
        EmailSender mailbox = message -> { };
        suspensions = new AccountSuspensions(admin, new AdminTeam(admin, mailbox));
        emails = new EmailAccounts(sessions, new ProfileCrypto(keys[19], keys[20], "email-1", random), new PasswordHasher(1_000, random),
                mailbox, EmailAccounts.Policy.standard(), random);
        var admissionCrypto = new AdmissionCrypto(keys[5], keys[6], "cle-1", random);
        var store = new PrivateFileStore(storage, keys[7], keys[8], "cle-1", random);
        photos = new VehiclePhotoService(sessions, jdbc, store, admin);
        applications = new PersistentDriverApplicationService(sessions, jdbc, manager, admissionCrypto, Duration.ofSeconds(600), clock, DocumentCatalog.CURRENT);
        documents = new DriverDocumentService(sessions, applications, jdbc, store, admin);
        reviews = new AdmissionReviewService(sessions, admin, applications, jdbc, admissionCrypto);
        var fares = new com.waka.pricing.infrastructure.JdbcFareScheduleRepository(jdbc);
        quotes = new PersistentQuoteService(sessions, jdbc, new ProfileCrypto(keys[9], keys[10], "cle-1", random), fares, "launch-v3",
                (a, b) -> new BigDecimal("4500"), com.waka.geo.CircleServiceArea.LAUNCH, clock);
        rides = new PersistentRideService(sessions, jdbc, applications, quotes, fares, (from, to) -> 300,
                new ProfileCrypto(keys[11], keys[12], "cle-1", random), clock);
        pay = new PaymentService(sessions, jdbc, manager, new FakeProvider(), new ProfileCrypto(keys[13], keys[14], "cle-1", random), clock);
        voyages = new PersistentVoyageService(sessions, jdbc, applications, new ProfileCrypto(keys[15], keys[16], "cle-1", random), clock);
        var push = new PushSender() {
            @Override public Result send(String token, String title, String body) { return Result.SENT; }
            @Override public Result alert(String token, Alert alert) { return Result.SENT; }
        };
        notifications = new NotificationService(sessions, jdbc, new ProfileCrypto(keys[17], keys[18], "cle-1", random), keys[21], push, null,
                new NotificationService.Settings(false, 0, 1000, "https://ouimoon.com"));
        pay.useServicePaid((purpose, id) -> {
            if ("ride".equals(purpose)) rides.paid(id);
            else if ("voyage".equals(purpose)) voyages.paid(id);
        });
        BufferedImage image = new BufferedImage(640, 480, BufferedImage.TYPE_INT_RGB);
        var out = new ByteArrayOutputStream();
        ImageIO.write(image, "jpeg", out);
        jpeg = out.toByteArray();
        nextYear = LocalDate.ofInstant(clock.instant(), ZoneId.of("Africa/Douala")).plusYears(1);

        founder = login(phone(1));
        admin.bootstrapFounder(founder.account, EnumSet.allOf(AdminFunction.class));
        founderAdmin = openSession(founder);
        agent = login(phone(2));
        admin.grant(founder.token, founder.client, founderAdmin, agent.account, AdminFunction.ASSISTANCE, "SERVICE_CLIENT");
        agentAdmin = openSession(agent);
    }

    @AfterEach void cleanOnlyRandomNamespacesAndRespectForeignKeys() {
        try {
            if (jdbc != null && gate != null) {
                jdbc.update("DELETE FROM audit_event WHERE correlation_ref IN (SELECT id FROM admin_session WHERE gate_hash=?)", gate);
                jdbc.update("DELETE FROM audit_event WHERE object_type='admin_grant' AND object_ref IN (SELECT id FROM admin_grant WHERE gate_hash=?)", gate);
                jdbc.update("DELETE FROM audit_event WHERE object_type='identity_account' AND object_ref IN (SELECT id FROM identity_account WHERE gate_hash=?)", gate);
                for (String table : List.of("examiner_account", "account_suspension", "driver_piece_review", "activity_notification_optout", "activity_notification_sent",
                        "activity_optout_day", "voyage_route_interest", "identity_nickname", "voyage_vehicle_seats", "vehicle_condition",
                        "privacy_email_deletion", "account_deletion", "refund_request", "incident_message", "incident",
                        "voyage_request_match", "voyage_request", "ride_alert_round", "driver_alert_sent", "driver_alert_area",
                        "driver_alert_setting", "push_device", "notification_preference", "ledger_entry", "promotion_use", "promotion_claim",
                        "promotion_code_failure", "promotion", "withdrawal", "payment", "subscription_period", "driver_trial", "referral_bonus", "ride_message", "ride_reservation",
                        "ride_proposal", "ride_search", "quote", "driver_presence", "referral_attempt", "referral_link", "referral_code",
                        "voyage_reservation", "voyage_price", "voyage_stop", "voyage", "admission_declaration", "admission_waiver",
                        "admission_document_review", "admission_photo_review", "admission_decision", "driver_document", "vehicle_photo",
                        "driver_application_command", "driver_application", "privacy_request_command", "privacy_request",
                        "admin_trusted_device", "staff_push_device", "admin_session",
                        "admin_totp", "admin_grant", "identity_email_code", "identity_password_failure", "identity_google_token_use",
                        "identity_session_recovery", "identity_session", "identity_video", "filing_city", "connection_city", "connection_city_day",
                        "account_device", "identity_account", "identity_session_gate")) {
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

    @Test void aSuspensionEndsEverySessionAndDeviceAtOnceAndSignInSaysWhyOnlyToTheRightProof() {
        String client = UUID.randomUUID().toString();
        Login paul;
        try (SessionGrant grant = emails.register(PAUL, PASSWORD, client)) { paul = new Login(grant.token().clone(), grant.accountId(), client); }
        char[] second;
        try (SessionGrant grant = emails.signIn(PAUL, PASSWORD, client)) { second = grant.token().clone(); }
        notifications.registerDevice(paul.token, paul.client, "dP4nT2aB_UwC:APA91bH-telephone-de-paul", "android");
        assertEquals(2, openSessions(paul.account));
        assertEquals(1, rows("push_device", paul.account));

        var sheet = suspensions.suspend(agent.token, agent.client, agentAdmin, paul.account, UUID.randomUUID(), REASON);
        assertEquals("suspended", sheet.state());
        assertEquals(REASON, sheet.suspension().reason());
        assertEquals("Ancien membre", sheet.suspension().by(), "a post label, never an address (the agent has a grant, no post)");
        assertNull(sheet.blockedBy());
        assertEquals("DISABLED", status(paul.account));
        assertEquals(0, openSessions(paul.account), "every session ended at once");
        assertEquals(0, rows("push_device", paul.account), "no phone is told anything any more");
        assertThrows(SessionException.class, () -> sessions.authenticate(paul.token, paul.client));
        assertThrows(SessionException.class, () -> sessions.authenticate(second, paul.client));

        // The right password: told why. A wrong one, or an unknown address: the usual refusal, nothing more.
        assertEmail(EmailException.Code.ACCOUNT_SUSPENDED, () -> emails.signIn(PAUL, PASSWORD, UUID.randomUUID().toString()));
        assertEmail(EmailException.Code.INVALID_CREDENTIALS, () -> emails.signIn(PAUL, "Soleil de Kribi 8".toCharArray(), UUID.randomUUID().toString()));
        assertEmail(EmailException.Code.INVALID_CREDENTIALS, () -> emails.signIn("amina.nkoulou@yahoo.fr", PASSWORD, UUID.randomUUID().toString()));
        // Google proves the address: told why, and nothing of the account changes (no link, the password kept).
        String password = jdbc.queryForObject("SELECT password_hash FROM identity_account WHERE gate_hash=? AND id=?", String.class, gate, paul.account.toString());
        assertEmail(EmailException.Code.ACCOUNT_SUSPENDED, () -> emails.openGoogle("108234567890123456789", PAUL, "eyJhbGciOi.eyJzdWIiOi.c2lnbmF0dXJl",
                clock.instant().plus(Duration.ofMinutes(30)), UUID.randomUUID().toString()));
        assertEquals(password, jdbc.queryForObject("SELECT password_hash FROM identity_account WHERE gate_hash=? AND id=?", String.class, gate, paul.account.toString()));
        assertEquals(0, jdbc.queryForObject("SELECT COUNT(*) FROM identity_account WHERE gate_hash=? AND id=? AND google_lookup_mac IS NOT NULL",
                Integer.class, gate, paul.account.toString()));
        assertEquals(0, openSessions(paul.account), "nothing opened");

        // Audited with opaque codes; the reason is stored encrypted and is nowhere in the journal.
        assertEquals(List.of("ACCOUNT_SUSPENDED|SUSPENDED_BY_ASSISTANCE|ASSISTANCE|" + agent.account), audits(paul.account));
        assertEquals(0, jdbc.queryForObject("SELECT COUNT(*) FROM audit_event WHERE CONCAT_WS('|',event_type,actor_ref,actor_scope,object_type,"
                + "object_ref,reason_code,outcome,correlation_ref) LIKE '%Kribi%'", Integer.class));
        assertEquals(0, jdbc.queryForObject("SELECT COUNT(*) FROM account_suspension WHERE gate_hash=? AND INSTR(reason_cipher, ?) > 0",
                Integer.class, gate, "Kribi".getBytes(StandardCharsets.UTF_8)));

        var lifted = suspensions.lift(agent.token, agent.client, agentAdmin, paul.account, UUID.randomUUID(), "Vérifié avec Paul Etoa au téléphone");
        assertEquals("active", lifted.state());
        assertNull(lifted.suspension());
        assertEquals(List.of("lift", "suspend"), lifted.history().stream().map(AccountSuspensions.Decision::action).toList());
        assertEquals("ACTIVE", status(paul.account));
        assertThrows(SessionException.class, () -> sessions.authenticate(paul.token, paul.client), "the old sessions never come back");
        assertThrows(SessionException.class, () -> sessions.authenticate(second, paul.client));
        try (SessionGrant grant = emails.signIn(PAUL, PASSWORD, client)) { assertEquals(paul.account, sessions.authenticate(grant.token(), client).accountId()); }
        assertEquals(List.of("ACCOUNT_SUSPENSION_LIFTED|LIFTED_BY_ASSISTANCE|ASSISTANCE|" + agent.account,
                "ACCOUNT_SUSPENDED|SUSPENDED_BY_ASSISTANCE|ASSISTANCE|" + agent.account), audits(paul.account));
    }

    @Test void aSuspendedClientGetsNoQuoteRideVoyagePaymentWithdrawalNorDriverFileAndNoMoneyMoves() {
        Login aminata = login(phone(20));
        fund(aminata, 10_000);
        var quote = quotes.create(aminata.token, aminata.client, UUID.randomUUID(), Mode.SHARED, 1, CENTRE, THERE);
        UUID search = rides.search(aminata.token, aminata.client, UUID.randomUUID(), quote.quoteId()).searchId();
        var spare = quotes.create(aminata.token, aminata.client, UUID.randomUUID(), Mode.SHARED, 1, CENTRE, THERE);
        String money = money(), rights = rightsAndPosts();
        int refunds = count("SELECT COUNT(*) FROM refund_request WHERE gate_hash=?");

        suspensions.suspend(agent.token, agent.client, agentAdmin, aminata.account, UUID.randomUUID(), REASON);
        assertEquals("cancelled", jdbc.queryForObject("SELECT state FROM ride_search WHERE gate_hash=? AND id=?", String.class, gate, search.toString()),
                "no driver can accept what she was looking for");
        assertSession(() -> quotes.create(aminata.token, aminata.client, UUID.randomUUID(), Mode.SHARED, 1, CENTRE, THERE));
        assertSession(() -> rides.search(aminata.token, aminata.client, UUID.randomUUID(), spare.quoteId()));
        assertSession(() -> pay.pay(aminata.token, aminata.client, UUID.randomUUID(), "ride", UUID.randomUUID(), "credit", null, null));
        assertSession(() -> pay.withdraw(aminata.token, aminata.client, UUID.randomUUID(), "credit", 2_000, "cm.mtn", phone(20)));
        assertSession(() -> applications.create(aminata.token, aminata.client, UUID.randomUUID(), "taxi"));
        assertSession(() -> voyages.reserve(aminata.token, aminata.client, UUID.randomUUID(), UUID.randomUUID(), 0, 1, 1));
        clock.advance(61); // a new SMS code is sent after a minute
        assertSession(() -> login(phone(20)), "no new session either");
        assertEquals(money, money(), "no ledger line, nothing taken nor given");
        assertEquals(rights, rightsAndPosts(), "no right nor post written");
        assertEquals(refunds, count("SELECT COUNT(*) FROM refund_request WHERE gate_hash=?"));

        suspensions.lift(agent.token, agent.client, agentAdmin, aminata.account, UUID.randomUUID(), "Erreur de compte, vérifié");
        clock.advance(61);
        Login again = login(phone(20));
        assertEquals(aminata.account, again.account);
        assertEquals(10_000, credit(aminata), "her money is all there");
        assertEquals(money, money());
        assertNotNull(quotes.create(again.token, again.client, UUID.randomUUID(), Mode.SHARED, 1, CENTRE, THERE).quoteId());
        assertSession(() -> sessions.authenticate(aminata.token, aminata.client), "her old session stays ended");
    }

    @Test void aSuspendedDriverGetsNoProposalHisVoyagesLeaveTheSearchAndHisRideUnderWayGoesOn() {
        Login paul = driver(phone(10), "CE 801-AB"), samuel = driver(phone(11), "CE 802-CD");
        Login aminata = login(phone(20)), sandrine = login(phone(21));
        fund(aminata, 10_000);
        fund(sandrine, 10_000);
        UUID ride = boarded(aminata, paul);
        Instant start = clock.instant().plus(Duration.ofDays(2));
        var voyage = voyages.publish(samuel.token, samuel.client, UUID.randomUUID(), List.of(
                new PersistentVoyageService.Stop("Yaoundé, gare de Mvan", start), new PersistentVoyageService.Stop("Douala, Akwa", start.plus(Duration.ofHours(4)))),
                4, Map.of("0-1", 6000));
        assertTrue(listed(sandrine, voyage.voyageId()));
        // Before: Samuel, online and free, receives Sandrine's search.
        rides.presence(samuel.token, samuel.client, true, CENTRE);
        UUID first = search(sandrine);
        assertEquals(1, proposalsTo(samuel));
        assertEquals(1, liveProposalsTo(samuel));
        String money = money(), rights = rightsAndPosts();
        Object[] position = jdbc.queryForObject("SELECT position_cipher,key_id FROM driver_presence WHERE gate_hash=? AND account_id=?",
                (rs, n) -> new Object[] { rs.getBytes(1), rs.getString(2) }, gate, samuel.account.toString());

        suspensions.suspend(agent.token, agent.client, agentAdmin, paul.account, UUID.randomUUID(), REASON);
        suspensions.suspend(agent.token, agent.client, agentAdmin, samuel.account, UUID.randomUUID(), "Faux documents signalés par un passager");
        for (Login driver : List.of(paul, samuel)) {
            assertEquals(0, jdbc.queryForObject("SELECT COUNT(*) FROM driver_presence WHERE gate_hash=? AND account_id=? AND (online=1 OR position_cipher IS NOT NULL)",
                    Integer.class, gate, driver.account.toString()), "offline, his last position forgotten");
        }
        // The proposal he had not answered ends at once: Sandrine's search goes on without waiting for it.
        assertEquals(0, liveProposalsTo(samuel));
        assertEquals("searching", jdbc.queryForObject("SELECT state FROM ride_search WHERE gate_hash=? AND id=?", String.class, gate, first.toString()));
        rides.cancelSearch(sandrine.token, sandrine.client, first);
        // The ride under way is neither stopped nor cancelled: the client still follows it, the assistance sees it.
        assertEquals("boarded", state(ride));
        assertEquals("boarded", rides.ride(aminata.token, aminata.client, ride).state());
        var paulSheet = suspensions.sheet(agent.token, agent.client, agentAdmin, paul.account);
        assertEquals(new AccountSuspensions.Engagements(1, 0, 0), paulSheet.engagements());
        assertTrue(paulSheet.driver());
        assertEquals(new AccountSuspensions.Engagements(0, 1, 0), suspensions.sheet(agent.token, agent.client, agentAdmin, samuel.account).engagements());
        assertEquals(money, money(), "no money moved");
        assertEquals(rights, rightsAndPosts());
        // His voyage leaves the search and takes no booking.
        assertFalse(listed(sandrine, voyage.voyageId()));
        assertEquals(VoyageException.Code.NOT_FOUND, assertThrows(VoyageException.class,
                () -> voyages.reserve(sandrine.token, sandrine.client, UUID.randomUUID(), voyage.voyageId(), 0, 1, 1)).code());
        // Even shown online again with a fresh position (a stale row), he is never offered a ride.
        online(samuel, position);
        search(sandrine);
        assertEquals(1, proposalsTo(samuel), "no proposal to a suspended driver");

        // Lifted: the same search reaches him again once his rights are read again; nothing else changed.
        suspensions.lift(agent.token, agent.client, agentAdmin, samuel.account, UUID.randomUUID(), "Documents vérifiés, conformes");
        assertTrue(listed(sandrine, voyage.voyageId()));
        clock.advance(31);
        online(samuel, position);
        search(sandrine);
        assertEquals(2, proposalsTo(samuel), "the refusal came from the suspension");
        assertEquals(money, money());
    }

    /** Founder, 25 December 2026 (« Compte d'examen isolé »): Google Play's examiner, kept apart from every real ride and money. */
    @Test void anExaminersAccountIsTurnedOnByTheFounderOnlyAndTouchesNoRideNorMoney() {
        var examiners = new com.waka.controls.ExaminerAccounts(jdbc, gate, clock);
        sessions.keptApart(new com.waka.identity.api.ExaminerWall(examiners));
        var service = new ExaminerSwitch(admin, suspensions, examiners);
        var me = new com.waka.identity.application.MeService(sessions, examiners::is);
        Login paul = login(phone(10)), aminata = login(phone(11));
        assertNull(asked("GET", "/api/v1/me", () -> me.read(paul.token, paul.client)).examiner());

        // The founder only, on an ordinary account with nothing under way and nothing in its pockets.
        assertAdmin(AdminException.Code.NOT_AUTHORIZED, () -> service.view(agent.token, agent.client, agentAdmin, paul.account));
        assertAdmin(AdminException.Code.NOT_AUTHORIZED, () -> service.change(agent.token, agent.client, agentAdmin, paul.account, true));
        assertAdmin(AdminException.Code.NOT_FOUND, () -> service.change(founder.token, founder.client, founderAdmin, UUID.randomUUID(), true));
        assertEquals("SELF", service.view(founder.token, founder.client, founderAdmin, founder.account).blockedBy());
        assertEquals("TEAM", service.view(founder.token, founder.client, founderAdmin, agent.account).blockedBy());
        fund(aminata, 5_000);
        assertEquals("MONEY", service.view(founder.token, founder.client, founderAdmin, aminata.account).blockedBy());
        for (Login refused : List.of(founder, agent, aminata)) {
            assertAdmin(AdminException.Code.EXAMINER_NOT_POSSIBLE, () -> service.change(founder.token, founder.client, founderAdmin, refused.account, true));
        }
        assertEquals(0, count("SELECT COUNT(*) FROM examiner_account WHERE gate_hash=?"));
        // A driver being looked for goes on by itself behind the wall: it ends first (second review, 26 December 2026).
        UUID looked = rides.search(paul.token, paul.client, UUID.randomUUID(),
                quotes.create(paul.token, paul.client, UUID.randomUUID(), Mode.SHARED, 1, CENTRE, THERE).quoteId()).searchId();
        assertEquals("BUSY", service.view(founder.token, founder.client, founderAdmin, paul.account).blockedBy());
        rides.cancelSearch(paul.token, paul.client, looked);
        assertNull(service.view(founder.token, founder.client, founderAdmin, paul.account).blockedBy());

        String money = money(), rights = rightsAndPosts();
        var on = service.change(founder.token, founder.client, founderAdmin, paul.account, true);
        assertTrue(on.examiner());
        assertEquals(on, service.change(founder.token, founder.client, founderAdmin, paul.account, true), "asked twice, changed once");
        assertEquals(List.of("EXAMINER_ACCOUNT_ON|FOUNDER|HABILITATIONS|" + founder.account), audits(paul.account));

        // At once: the app is told, the account reads itself, and nothing real begins.
        assertTrue(asked("GET", "/api/v1/me", () -> me.read(paul.token, paul.client)).examiner());
        assertNull(asked("GET", "/api/v1/me", () -> me.read(aminata.token, aminata.client)).examiner());
        apart("POST", "/api/v1/quotes", () -> quotes.create(paul.token, paul.client, UUID.randomUUID(), Mode.SHARED, 1, CENTRE, THERE));
        apart("POST", "/api/v1/searches", () -> rides.search(paul.token, paul.client, UUID.randomUUID(), UUID.randomUUID()));
        apart("PUT", "/api/v1/driver/presence", () -> rides.presence(paul.token, paul.client, true, CENTRE));
        apart("POST", "/api/v1/payments", () -> pay.pay(paul.token, paul.client, UUID.randomUUID(), "topup", null, "cm.mtn", phone(10), 2_000));
        apart("POST", "/api/v1/withdrawals", () -> pay.withdraw(paul.token, paul.client, UUID.randomUUID(), "credit", 2_000, "cm.mtn", phone(10)));
        apart("POST", "/api/v1/driver-applications", () -> applications.create(paul.token, paul.client, UUID.randomUUID(), "taxi"));
        apart("POST", "/api/v1/voyages/3f2a6b1c-8d4e-4f5a-9b7c-1d2e3f4a5b6c/reservations",
                () -> voyages.reserve(paul.token, paul.client, UUID.randomUUID(), UUID.randomUUID(), 0, 1, 1));
        apart("POST", "/api/v1/me/payout-number-codes", () -> emails.startPayoutNumber(paul.token, paul.client, phone(10)));
        assertThrows(com.waka.controls.ExaminerAccountException.class, () -> sessions.authenticate(paul.token, paul.client), "without a request to look at");
        assertEquals(money, money());
        assertEquals(rights, rightsAndPosts());
        assertNotNull(asked("POST", "/api/v1/quotes", () -> quotes.create(aminata.token, aminata.client, UUID.randomUUID(), Mode.SHARED, 1, CENTRE, THERE)).quoteId(),
                "everybody else is untouched");

        // Off: an ordinary account again, at once; its history stays.
        assertFalse(service.change(founder.token, founder.client, founderAdmin, paul.account, false).examiner());
        assertNull(asked("GET", "/api/v1/me", () -> me.read(paul.token, paul.client)).examiner());
        assertNotNull(quotes.create(paul.token, paul.client, UUID.randomUUID(), Mode.SHARED, 1, CENTRE, THERE).quoteId());
        assertEquals(List.of("EXAMINER_ACCOUNT_OFF|FOUNDER|HABILITATIONS|" + founder.account, "EXAMINER_ACCOUNT_ON|FOUNDER|HABILITATIONS|" + founder.account),
                audits(paul.account));

        // K106: whoever the founder gave the reserved decisions to does the same, and the team, him first, does not exist there.
        admin.grant(founder.token, founder.client, founderAdmin, agent.account, AdminFunction.DIRECTION, "NOUVELLE_MISSION");
        for (UUID hidden : List.of(founder.account, UUID.randomUUID())) {
            assertAdmin(AdminException.Code.NOT_FOUND, () -> service.view(agent.token, agent.client, agentAdmin, hidden));
            assertAdmin(AdminException.Code.NOT_FOUND, () -> service.change(agent.token, agent.client, agentAdmin, hidden, true));
        }
        assertEquals("MONEY", service.view(agent.token, agent.client, agentAdmin, aminata.account).blockedBy());
        assertTrue(service.change(agent.token, agent.client, agentAdmin, paul.account, true).examiner());
        assertEquals(1, count("SELECT COUNT(*) FROM audit_event WHERE '" + gate + "'=? AND event_type='EXAMINER_ACCOUNT_ON' AND actor_scope='DIRECTION' AND actor_ref='"
                + agent.account + "'"));
    }

    private static <T> T asked(String method, String path, Supplier<T> operation) {
        org.springframework.web.context.request.RequestContextHolder.setRequestAttributes(
                new org.springframework.web.context.request.ServletRequestAttributes(new org.springframework.mock.web.MockHttpServletRequest(method, path)));
        try { return operation.get(); } finally { org.springframework.web.context.request.RequestContextHolder.resetRequestAttributes(); }
    }
    private static void apart(String method, String path, Supplier<?> operation) {
        assertThrows(com.waka.controls.ExaminerAccountException.class, () -> asked(method, path, operation), path);
    }

    @Test void nobodySuspendsHimselfNorTheFounderTheTeamIsTheFoundersAndForeignIdentifiersGive404() {
        Login paul = login(phone(10)), mireille = login(phone(3)), rose = login(phone(4));
        admin.grant(founder.token, founder.client, founderAdmin, mireille.account, AdminFunction.STATISTICS, "STATISTIQUES_MENSUELLES");
        char[] mireilleAdmin = openSession(mireille);
        char[] device = admin.trustDevice(mireille.token, mireille.client, mireilleAdmin, "Ordinateur du bureau");
        // A second super administrator written by hand (unsealed): it only makes the account harder to suspend.
        jdbc.update("INSERT INTO admin_grant (gate_hash,id,account_id,admin_function,granted_at,granted_by,reason_code) VALUES (?,?,?,'HABILITATIONS',?,?,'FOUNDER_BOOTSTRAP')",
                gate, UUID.randomUUID().toString(), rose.account.toString(), LocalDateTime.ofInstant(clock.instant(), ZoneOffset.UTC), founder.account.toString());
        String rights = rightsAndPosts();

        // Without ASSISTANCE: 403 everywhere.
        assertAdmin(AdminException.Code.NOT_AUTHORIZED, () -> suspensions.sheet(mireille.token, mireille.client, mireilleAdmin, paul.account));
        assertAdmin(AdminException.Code.NOT_AUTHORIZED, () -> suspensions.suspend(mireille.token, mireille.client, mireilleAdmin, paul.account, UUID.randomUUID(), REASON));
        assertAdmin(AdminException.Code.NOT_AUTHORIZED, () -> suspensions.lift(mireille.token, mireille.client, mireilleAdmin, paul.account, UUID.randomUUID(), REASON));
        // The agent: never himself; the founder and the team do not exist for him; nor does an unknown identifier.
        assertAdmin(AdminException.Code.SELF_SUSPENSION_FORBIDDEN, () -> suspend(agent, agentAdmin, agent.account));
        assertEquals("SELF", suspensions.sheet(agent.token, agent.client, agentAdmin, agent.account).blockedBy());
        for (UUID foreign : List.of(founder.account, mireille.account, rose.account, UUID.randomUUID())) {
            assertAdmin(AdminException.Code.NOT_FOUND, () -> suspensions.sheet(agent.token, agent.client, agentAdmin, foreign));
            assertAdmin(AdminException.Code.NOT_FOUND, () -> suspend(agent, agentAdmin, foreign));
            assertAdmin(AdminException.Code.NOT_FOUND, () -> suspensions.lift(agent.token, agent.client, agentAdmin, foreign, UUID.randomUUID(), REASON));
        }
        // The founder: never himself nor another super administrator; a member of the team, yes.
        assertAdmin(AdminException.Code.SELF_SUSPENSION_FORBIDDEN, () -> suspend(founder, founderAdmin, founder.account));
        assertAdmin(AdminException.Code.FOUNDER_PROTECTED, () -> suspend(founder, founderAdmin, rose.account));
        assertEquals("FOUNDER", suspensions.sheet(founder.token, founder.client, founderAdmin, rose.account).blockedBy());
        assertEquals(List.of("ACTIVE", "ACTIVE", "ACTIVE"), List.of(status(founder.account), status(agent.account), status(rose.account)));
        var team = suspend(founder, founderAdmin, mireille.account);
        assertTrue(team.team());
        assertEquals("suspended", team.state());
        assertEquals("Fondateur", team.suspension().by());
        // Her administration ends with her sessions, and her trusted computer no longer opens anything.
        assertThrows(SessionException.class, () -> suspensions.sheet(mireille.token, mireille.client, mireilleAdmin, paul.account));
        assertEquals(1, jdbc.queryForObject("SELECT COUNT(*) FROM admin_session WHERE gate_hash=? AND account_id=? AND end_reason='ACCOUNT_SUSPENDED'",
                Integer.class, gate, mireille.account.toString()));
        assertEquals(1, jdbc.queryForObject("SELECT COUNT(*) FROM admin_trusted_device WHERE gate_hash=? AND account_id=? AND end_reason='ACCOUNT_SUSPENDED'",
                Integer.class, gate, mireille.account.toString()));
        assertThrows(RuntimeException.class, () -> admin.resume(device, mireille.client));
        assertEquals(0, openSessions(mireille.account));
        assertAdmin(AdminException.Code.NOT_FOUND, () -> suspensions.lift(agent.token, agent.client, agentAdmin, mireille.account, UUID.randomUUID(), REASON));
        assertEquals("active", suspensions.lift(founder.token, founder.client, founderAdmin, mireille.account, UUID.randomUUID(), "Malentendu réglé").state());

        // A suspension the founder decided is lifted by the founder only; one the assistance decided, by the assistance.
        suspend(founder, founderAdmin, paul.account);
        assertEquals("FOUNDER_DECISION", suspensions.sheet(agent.token, agent.client, agentAdmin, paul.account).blockedBy());
        assertAdmin(AdminException.Code.FOUNDER_ONLY, () -> suspensions.lift(agent.token, agent.client, agentAdmin, paul.account, UUID.randomUUID(), REASON));
        assertEquals("DISABLED", status(paul.account));
        assertNull(suspensions.sheet(founder.token, founder.client, founderAdmin, paul.account).blockedBy());
        suspensions.lift(founder.token, founder.client, founderAdmin, paul.account, UUID.randomUUID(), "Vérifié");
        UUID replayed = UUID.randomUUID();
        suspensions.suspend(agent.token, agent.client, agentAdmin, paul.account, replayed, REASON);
        assertEquals("active", suspensions.lift(agent.token, agent.client, agentAdmin, paul.account, UUID.randomUUID(), "Vérifié").state());
        assertEquals(rights, rightsAndPosts(), "no right, post nor seal written or taken");
        assertEquals(2, count("SELECT COUNT(*) FROM admin_grant WHERE gate_hash=? AND admin_function<>'HABILITATIONS' AND revoked_at IS NULL"
                + " AND account_id IN ('" + agent.account + "','" + mireille.account + "')"));

        // Second review, 19 December 2026: each refusal touching the rights leaves one DENIED line (once a minute), an
        // unknown identifier none; the reason of a decision never goes to the journal.
        assertEquals(List.of("SELF_SUSPENSION_FORBIDDEN"), denials(agent.account, agent.account));
        // The sheet once, the decisions once (suspend, lift and the later lift on Mireille within the same minute).
        assertEquals(List.of("TEAM_MEMBER", "TEAM_MEMBER"), denials(agent.account, founder.account));
        assertEquals(List.of("TEAM_MEMBER", "TEAM_MEMBER"), denials(agent.account, mireille.account));
        assertEquals(List.of("FOUNDER_ONLY"), denials(agent.account, paul.account));
        assertEquals(List.of("SELF_SUSPENSION_FORBIDDEN"), denials(founder.account, founder.account));
        assertEquals(List.of("FOUNDER_PROTECTED"), denials(founder.account, rose.account));
        assertEquals(0, jdbc.queryForObject("SELECT COUNT(*) FROM audit_event WHERE actor_ref=? AND outcome='DENIED' AND object_ref NOT IN (?,?,?,?,?)",
                Integer.class, agent.account.toString(), agent.account.toString(), founder.account.toString(), mireille.account.toString(),
                rose.account.toString(), paul.account.toString()), "the unknown identifier writes nothing");
        assertEquals(0, jdbc.queryForObject("SELECT COUNT(*) FROM audit_event WHERE reason_code LIKE '%Kribi%' OR reason_code LIKE '%rifi%'",
                Integer.class));
        // An old decision sent again once Paul joined the team: he is out of the agent's reach, even through the replay.
        admin.grant(founder.token, founder.client, founderAdmin, paul.account, AdminFunction.STATISTICS, "STATISTIQUES_MENSUELLES");
        assertAdmin(AdminException.Code.NOT_FOUND, () -> suspensions.suspend(agent.token, agent.client, agentAdmin, paul.account, replayed, REASON));
        assertEquals("ACTIVE", status(paul.account));
        assertEquals(List.of("FOUNDER_ONLY", "TEAM_MEMBER"), denials(agent.account, paul.account));
    }

    @Test void aDecisionSentTwiceCountsOnceTheReasonIsBoundedAndAnAgentHasADailyLimit() {
        Login paul = login(phone(10));
        UUID key = UUID.randomUUID(), liftKey = UUID.randomUUID();
        var first = suspensions.suspend(agent.token, agent.client, agentAdmin, paul.account, key, REASON);
        var again = suspensions.suspend(agent.token, agent.client, agentAdmin, paul.account, key, REASON);
        assertEquals(first, again, "the same decision, read again");
        assertEquals(1, rows("account_suspension", paul.account));
        assertEquals(1, audits(paul.account).size());
        assertAdmin(AdminException.Code.IDEMPOTENCY_KEY_REUSED, () -> suspensions.suspend(agent.token, agent.client, agentAdmin, paul.account, key, "Autre motif"));
        assertAdmin(AdminException.Code.IDEMPOTENCY_KEY_REUSED, () -> suspensions.lift(agent.token, agent.client, agentAdmin, paul.account, key, REASON));
        assertAdmin(AdminException.Code.ALREADY_SUSPENDED, () -> suspend(agent, agentAdmin, paul.account));
        suspensions.lift(agent.token, agent.client, agentAdmin, paul.account, liftKey, "Vérifié");
        assertEquals("active", suspensions.lift(agent.token, agent.client, agentAdmin, paul.account, liftKey, "Vérifié").state());
        assertAdmin(AdminException.Code.NOT_SUSPENDED, () -> suspensions.lift(agent.token, agent.client, agentAdmin, paul.account, UUID.randomUUID(), "Vérifié"));
        // The first suspension sent once more, after the lift: read again, never applied a second time.
        assertEquals("active", suspensions.suspend(agent.token, agent.client, agentAdmin, paul.account, key, REASON).state());
        assertEquals("ACTIVE", status(paul.account));
        assertEquals(2, rows("account_suspension", paul.account));

        // The reason: 1 to 300 characters, no control nor invisible character; checked before anything is read.
        String control = "Motif" + (char) 0x0007, invisible = "Motif" + (char) 0x202E + "lanigiro";
        for (String bad : Arrays.asList(null, "", "   ", "é".repeat(301), control, invisible)) {
            assertAdmin(AdminException.Code.INVALID_REQUEST, () -> suspensions.suspend(agent.token, agent.client, agentAdmin, paul.account, UUID.randomUUID(), bad));
        }
        assertAdmin(AdminException.Code.INVALID_REQUEST, () -> suspensions.suspend(agent.token, agent.client, agentAdmin, paul.account, null, REASON));
        var longest = suspensions.suspend(agent.token, agent.client, agentAdmin, paul.account, UUID.randomUUID(), "é".repeat(300) + "\n");
        assertEquals("é".repeat(300), longest.suspension().reason());
        suspensions.lift(agent.token, agent.client, agentAdmin, paul.account, UUID.randomUUID(), "Deux lignes\nde motif");

        // An account closed, waiting for its deletion, is not suspended (it opens nothing until the person comes back).
        UUID closing = bareAccount();
        jdbc.update("UPDATE identity_account SET status='CLOSING',deletion_due_at=? WHERE gate_hash=? AND id=?",
                LocalDateTime.ofInstant(clock.instant().plus(Duration.ofDays(30)), ZoneOffset.UTC), gate, closing.toString());
        assertAdmin(AdminException.Code.ACCOUNT_NOT_ACTIVE, () -> suspend(agent, agentAdmin, closing));
        assertEquals("CLOSING", suspensions.sheet(agent.token, agent.client, agentAdmin, closing).blockedBy());

        // 30 suspensions a day per agent (the founder has no limit), counted over the last 24 hours.
        int already = count("SELECT COUNT(*) FROM account_suspension WHERE gate_hash=? AND action='suspend'");
        List<UUID> many = new ArrayList<>();
        for (int i = 0; i < AccountSuspensions.DAILY_DECISIONS + 1; i++) many.add(bareAccount());
        for (int i = 0; i < AccountSuspensions.DAILY_DECISIONS - already; i++) suspend(agent, agentAdmin, many.get(i));
        UUID next = many.get(AccountSuspensions.DAILY_DECISIONS - already);
        assertAdmin(AdminException.Code.TOO_MANY_REQUESTS, () -> suspend(agent, agentAdmin, next));
        assertEquals("ACTIVE", status(next));
        assertEquals("suspended", suspend(founder, founderAdmin, next).state());
        clock.advance(Duration.ofDays(1).toSeconds() + 1);
        agent = login(phone(2));
        agentAdmin = reopen(agent);
        assertEquals("suspended", suspend(agent, agentAdmin, many.get(AccountSuspensions.DAILY_DECISIONS)).state());
    }

    // ---- Suspensions ----

    /** The reasons of the DENIED lines one person left on one account, sorted. */
    private List<String> denials(UUID actor, UUID account) {
        return jdbc.queryForList("SELECT reason_code FROM audit_event WHERE actor_ref=? AND object_ref=? AND outcome='DENIED' "
                + "AND event_type IN ('ACCOUNT_SUSPENSION_DENIED','ACCOUNT_SHEET_DENIED') ORDER BY reason_code", String.class,
                actor.toString(), account.toString());
    }

    private AccountSuspensions.AccountSheet suspend(Login who, char[] adminToken, UUID account) {
        return suspensions.suspend(who.token, who.client, adminToken, account, UUID.randomUUID(), REASON);
    }
    /** Event, reason code, scope and author of the account's audit entries, newest first. */
    private List<String> audits(UUID account) {
        return jdbc.query("SELECT event_type,reason_code,actor_scope,actor_ref FROM audit_event WHERE object_type='identity_account' AND object_ref=? "
                + "AND event_type IN ('ACCOUNT_SUSPENDED','ACCOUNT_SUSPENSION_LIFTED','EXAMINER_ACCOUNT_ON','EXAMINER_ACCOUNT_OFF') ORDER BY id DESC",
                (rs, n) -> rs.getString(1) + "|" + rs.getString(2) + "|" + rs.getString(3) + "|" + rs.getString(4), account.toString());
    }
    private int openSessions(UUID account) {
        return jdbc.queryForObject("SELECT COUNT(*) FROM identity_session WHERE gate_hash=? AND account_id=? AND ended_at IS NULL",
                Integer.class, gate, account.toString());
    }
    private int rows(String table, UUID account) {
        return jdbc.queryForObject("SELECT COUNT(*) FROM " + table + " WHERE gate_hash=? AND account_id=?", Integer.class, gate, account.toString());
    }
    private int count(String sql) { return jdbc.queryForObject(sql, Integer.class, gate); }
    private String status(UUID account) {
        return jdbc.queryForObject("SELECT status FROM identity_account WHERE gate_hash=? AND id=?", String.class, gate, account.toString());
    }
    /** Every ledger line of this namespace, in order: any line added or changed shows. */
    private String money() {
        return String.join(";", jdbc.query("SELECT CONCAT_WS(',',journal,line_no,debit_account,credit_account,amount_xaf) FROM ledger_entry "
                + "WHERE gate_hash=? ORDER BY journal,line_no", (rs, n) -> rs.getString(1), gate));
    }
    /** Every access, post and seal of this namespace. */
    private String rightsAndPosts() {
        return String.join(";", jdbc.query("SELECT CONCAT_WS(',',id,account_id,admin_function,COALESCE(revoked_at,'')) FROM admin_grant WHERE gate_hash=? ORDER BY id",
                (rs, n) -> rs.getString(1), gate)) + "|" + count("SELECT COUNT(*) FROM admin_staff_post WHERE gate_hash=?")
                + "|" + jdbc.queryForObject("SELECT COUNT(*) FROM money_seal WHERE gate_hash=? AND kind IN ('GRANT','GRANT_ENDED','POST')", Integer.class, gate);
    }
    private UUID bareAccount() {
        UUID id = UUID.randomUUID();
        var now = LocalDateTime.ofInstant(clock.instant(), ZoneOffset.UTC);
        jdbc.update("INSERT INTO identity_account (id,gate_hash,phone_lookup_mac,status,created_at,phone_verified_at) VALUES (?,?,?,'ACTIVE',?,?)",
                id.toString(), gate, (id.toString() + id).replace("-", "").substring(0, 64), now, now);
        return id;
    }

    // ---- Rides and voyages ----

    private UUID search(Login rider) {
        var quote = quotes.create(rider.token, rider.client, UUID.randomUUID(), Mode.SHARED, 1, CENTRE, THERE);
        return rides.search(rider.token, rider.client, UUID.randomUUID(), quote.quoteId()).searchId();
    }
    private int proposalsTo(Login driver) {
        return jdbc.queryForObject("SELECT COUNT(*) FROM ride_proposal WHERE gate_hash=? AND driver_account_id=?", Integer.class, gate, driver.account.toString());
    }
    private int liveProposalsTo(Login driver) {
        return jdbc.queryForObject("SELECT COUNT(*) FROM ride_proposal WHERE gate_hash=? AND driver_account_id=? AND state='sent' AND expires_at>?",
                Integer.class, gate, driver.account.toString(), LocalDateTime.ofInstant(clock.instant(), ZoneOffset.UTC));
    }
    /** The driver's row as a stale one could still say: online, with his last position, fresh. */
    private void online(Login driver, Object[] position) {
        jdbc.update("UPDATE driver_presence SET online=1,position_cipher=?,key_id=?,position_at=? WHERE gate_hash=? AND account_id=?",
                position[0], position[1], LocalDateTime.ofInstant(clock.instant(), ZoneOffset.UTC), gate, driver.account.toString());
    }
    private boolean listed(Login who, UUID voyage) {
        return voyages.upcoming(who.token, who.client).stream().anyMatch(v -> v.voyageId().equals(voyage));
    }
    private UUID boarded(Login rider, Login driver) {
        rides.presence(driver.token, driver.client, true, CENTRE);
        var quote = quotes.create(rider.token, rider.client, UUID.randomUUID(), Mode.SHARED, 1, CENTRE, THERE);
        rides.search(rider.token, rider.client, UUID.randomUUID(), quote.quoteId());
        var proposal = rides.proposals(driver.token, driver.client).getFirst();
        UUID id = rides.respond(driver.token, driver.client, proposal.proposalId(), true).reservationId();
        assertTrue(pay.pay(rider.token, rider.client, UUID.randomUUID(), "ride", id, "credit", null, null).applied());
        rides.driverAction(driver.token, driver.client, id, "board", rides.ride(rider.token, rider.client, id).boardingCode());
        return id;
    }
    private String state(UUID ride) {
        return jdbc.queryForObject("SELECT state FROM ride_reservation WHERE gate_hash=? AND id=?", String.class, gate, ride.toString());
    }
    private long credit(Login who) { return Ledger.balance(jdbc, gate, Ledger.account(who.account.toString())); }
    private void fund(Login who, long xaf) {
        Ledger.post(jdbc, gate, "topup:" + UUID.randomUUID(), clock.instant(),
                List.of(new Ledger.Line("provider:fake", Ledger.account(who.account.toString()), xaf)));
    }

    // ---- People ----

    /** An approved taxi driver (missing vehicle pieces waived by the founder, as he allows). */
    private Login driver(String phone, String plate) {
        Login driver = login(phone);
        UUID app = applications.create(driver.token, driver.client, UUID.randomUUID(), "taxi").applicationId();
        applications.updateVehicle(driver.token, driver.client, app, UUID.randomUUID(), 1, new VehicleFields("Toyota", "Corolla", 2020, "Jaune", plate, 5, 4, "holder"));
        for (String view : AdmissionReviewService.VIEWS) photos.upload(driver.token, driver.client, app, view, UUID.randomUUID(), "image/jpeg", jpeg);
        for (var requirement : applications.requirements(driver.token, driver.client, app)) {
            if (requirement.requiredForSubmission()) {
                documents.upload(driver.token, driver.client, app, requirement.code(), UUID.randomUUID(), "image/jpeg", jpeg, nextYear);
            }
        }
        IdentityVideoFixtures.accepted(jdbc, gate, driver.account, clock.instant());
        applications.submit(driver.token, driver.client, app, UUID.randomUUID(), 2, FileAnswers.NOT_NOW);
        clock.advance(61);
        var detail = reviews.detail(founder.token, founder.client, founderAdmin, app);
        var waivers = new ArrayList<AdmissionReviewService.Waiver>();
        for (var r : detail.requirements()) {
            if (r.documentId() == null && "established".equals(r.status())) waivers.add(new AdmissionReviewService.Waiver(r.code(), "TO_PROVIDE_AFTER_START"));
        }
        reviews.decide(founder.token, founder.client, founderAdmin, app, UUID.randomUUID(), detail.application().version(), "approve", "ALL_CONDITIONS_MET", null,
                detail.photos().stream().map(p -> new AdmissionReviewService.PhotoReview(p.view(), p.fileId(), "acceptable", null)).toList(),
                detail.requirements().stream().filter(r -> r.documentId() != null).map(r -> EndDates.accepted(r)).toList(), waivers);
        assertEquals("approved", applications.read(driver.token, driver.client, app).state());
        return driver;
    }
    private char[] openSession(Login who) {
        byte[] secret = decode(admin.enroll(who.token, who.client).secret());
        secrets.put(who.account, secret);
        admin.confirmEnrollment(who.token, who.client, Totp.code(secret, Totp.step(clock.instant()), Totp.DIGITS));
        return reopen(who);
    }
    private char[] reopen(Login who) {
        byte[] secret = secrets.get(who.account);
        clock.advance(30);
        try (var grant = admin.open(who.token, who.client, Totp.code(secret, Totp.step(clock.instant()), Totp.DIGITS))) {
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
        String client = UUID.randomUUID().toString();
        var challenge = otp.request(client, UUID.randomUUID(), phone);
        otpGate = jdbc.queryForObject("SELECT global_gate FROM otp_challenge WHERE id=?", String.class, challenge.id().toString());
        char[] code = gateway.code.clone();
        PersistentOtpService.Proof proof;
        try { proof = otp.verify(challenge.id(), client, UUID.randomUUID(), code); }
        finally { Arrays.fill(code, '\0'); }
        try (SessionGrant grant = sessions.open(proof, client, phone)) { return new Login(grant.token(), grant.accountId(), client); }
    }
    private static String phone(int n) { return "+23767" + String.format("%07d", 1_000_000 + n); }
    private static String required(String key) {
        String value = System.getenv(key);
        if (value == null || value.isBlank()) throw new IllegalStateException("LOCAL_TEST_CONFIGURATION_REQUIRED");
        return value;
    }
    private static void assertAdmin(AdminException.Code code, Supplier<?> operation) {
        assertEquals(code, assertThrows(AdminException.class, operation::get).code());
    }
    private static void assertEmail(EmailException.Code code, Supplier<?> operation) {
        assertEquals(code, assertThrows(EmailException.class, operation::get).code());
    }
    private static void assertSession(Supplier<?> operation) { assertSession(operation, null); }
    private static void assertSession(Supplier<?> operation, String why) {
        assertEquals(SessionException.Code.INVALID_SESSION, assertThrows(SessionException.class, operation::get, why).code(), why);
    }

    private static final class FakeProvider implements com.waka.finance.PaymentProvider {
        private final Map<String, Status> statuses = new ConcurrentHashMap<>();
        @Override public String name() { return "fake"; }
        @Override public Started collect(String reference, long amountXaf, String channel, String phone, String description) { return new Started("fk-" + reference); }
        @Override public Status payment(String reference) { return statuses.getOrDefault(reference, new Status(State.PENDING, null, null)); }
        @Override public Started send(String reference, long amountXaf, String channel, String phone, String description) { return new Started("fk-" + reference); }
        @Override public Status transfer(String reference) { return payment(reference); }
        @Override public boolean authentic(byte[] body, java.util.function.UnaryOperator<String> header) { return false; }
        @Override public Set<String> references(byte[] body) { return Set.of(); }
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
