package com.waka.identity.admin;

import com.waka.finance.Ledger;
import com.waka.finance.PaymentService;
import com.waka.geo.GeoPoint;
import com.waka.identity.admin.PeopleDirectory.People;
import com.waka.identity.admin.PeopleDirectory.Person;
import com.waka.identity.admission.FileAnswers;
import com.waka.identity.admission.AdmissionCrypto;
import com.waka.identity.admission.AdmissionReviewService;
import com.waka.identity.admission.DocumentCatalog;
import com.waka.identity.admission.EndDates;
import com.waka.identity.admission.PersistentDriverApplicationService;
import com.waka.identity.admission.VehicleFields;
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
import com.waka.identity.profile.PersistentProfileService;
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
import java.awt.image.BufferedImage;
import java.io.ByteArrayOutputStream;
import java.lang.reflect.InvocationTargetException;
import java.lang.reflect.Proxy;
import java.math.BigDecimal;
import java.nio.file.Path;
import java.security.SecureRandom;
import java.sql.Connection;
import java.sql.SQLException;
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
import java.util.HashSet;
import java.util.List;
import java.util.Map;
import java.util.Set;
import java.util.UUID;
import java.util.concurrent.Callable;
import java.util.concurrent.ConcurrentHashMap;
import java.util.concurrent.Executors;
import java.util.concurrent.atomic.AtomicInteger;
import java.util.concurrent.atomic.AtomicReference;
import java.util.function.Supplier;
import javax.imageio.ImageIO;
import javax.sql.DataSource;
import org.junit.jupiter.api.AfterEach;
import org.junit.jupiter.api.BeforeEach;
import org.junit.jupiter.api.Test;
import org.junit.jupiter.api.condition.EnabledIfEnvironmentVariable;
import org.junit.jupiter.api.io.TempDir;
import org.springframework.jdbc.core.JdbcTemplate;
import org.springframework.jdbc.datasource.DataSourceTransactionManager;
import org.springframework.jdbc.datasource.DelegatingDataSource;
import org.springframework.jdbc.datasource.DriverManagerDataSource;

import static org.junit.jupiter.api.Assertions.*;

/**
 * Founder, 21 December 2026 (« il nous faut garder les infos des utilisateurs dans l'admin et meme de ceux des chauffeurs »),
 * on the real MySQL: the list of people, the search and the full sheet. Only the super administrator and ASSISTANCE; the
 * team and the founder do not exist for ASSISTANCE; 60 different sheets and 120 pages a day per agent, even sent together;
 * a closed or erased account is shown to nobody; every reading is in the journal without a name, an address nor the words
 * searched; nothing else is ever written. Random keys give each run its own namespace.
 */
@EnabledIfEnvironmentVariable(named = "WAKA_VERIFY_MYSQL", matches = "true")
class PeopleDirectoryMySqlVerificationTest {
    private record Login(char[] token, UUID account, String client) { }
    private static final GeoPoint CENTRE = new GeoPoint(new BigDecimal("3.848"), new BigDecimal("11.502"));
    private static final GeoPoint THERE = new GeoPoint(new BigDecimal("3.87"), new BigDecimal("11.52"));
    private static final char[] PASSWORD = "Soleil de Kribi 7".toCharArray();
    private static final VehicleFields TAXI = new VehicleFields("Toyota", "Corolla", 2020, "Jaune", "CE 801-AB", 5, 4, "holder");
    private static final VehicleFields OWN = new VehicleFields("Kia", "Rio", 2018, "Grise", "LT 455-CD", 5, 3, "holder");
    @TempDir Path storage;
    private JdbcTemplate jdbc;
    private CountingSource source;
    private byte[][] keys;
    private MutableClock clock;
    private CapturingGateway gateway;
    private PersistentOtpService otp;
    private PersistentSessionService sessions;
    private PersistentAdminService admin;
    private AccountSuspensions suspensions;
    private PersistentProfileService profiles;
    private EmailAccounts emails;
    private AccountDevices devices;
    private VehiclePhotoService photos;
    private PersistentDriverApplicationService applications;
    private DriverDocumentService documents;
    private AdmissionReviewService reviews;
    private PersistentQuoteService quotes;
    private PersistentRideService rides;
    private PaymentService pay;
    private PersistentVoyageService voyages;
    private PeopleDirectory people;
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
        DriverManagerDataSource direct = new DriverManagerDataSource();
        direct.setUrl(url); direct.setUsername(required("WAKA_DB_USER")); direct.setPassword(required("WAKA_DB_PASSWORD"));
        source = new CountingSource(direct);
        jdbc = new JdbcTemplate(source); jdbc.setQueryTimeout(10);
        var manager = new DataSourceTransactionManager(source);
        SecureRandom random = new SecureRandom();
        keys = new byte[24][32];
        for (byte[] key : keys) random.nextBytes(key);
        OtpCrypto otpCrypto = new OtpCrypto(keys[0], keys[1], random);
        clock = new MutableClock(); gateway = new CapturingGateway();
        otp = new PersistentOtpService(jdbc, manager, otpCrypto, new OtpPolicy(100), gateway, clock);
        sessions = new PersistentSessionService(jdbc, manager, new PersistedOtpProofVerifier(jdbc, otpCrypto, clock),
                new SessionCrypto(keys[2], random), new SessionPolicy(Duration.ofSeconds(200_000), Duration.ofSeconds(180_000)), clock);
        gate = sessions.identityGateHash();
        admin = new PersistentAdminService(sessions, jdbc, manager, new AdminCrypto(keys[3], keys[4], "cle-1", random),
                new AdminPolicy(Duration.ofDays(1), Duration.ofDays(1), 5, Duration.ofSeconds(120), Duration.ofSeconds(300)), clock);
        EmailSender mailbox = message -> { };
        suspensions = new AccountSuspensions(admin, new AdminTeam(admin, mailbox));
        profiles = new PersistentProfileService(sessions, jdbc, manager, new ProfileCrypto(keys[17], keys[18], "cle-1", random), Duration.ofMinutes(10), clock);
        emails = new EmailAccounts(sessions, new ProfileCrypto(keys[19], keys[20], "email-1", random), new PasswordHasher(1_000, random),
                mailbox, EmailAccounts.Policy.standard(), random);
        devices = new AccountDevices(sessions, admin);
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
        pay.useServicePaid((purpose, id) -> {
            if ("ride".equals(purpose)) rides.paid(id);
            else if ("voyage".equals(purpose)) voyages.paid(id);
        });
        people = directory(PeopleDirectory.NAMES_READ);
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

    private PeopleDirectory directory(int namesRead) {
        return new PeopleDirectory(admin, suspensions, emails, profiles, applications, pay, namesRead);
    }

    @AfterEach void cleanOnlyRandomNamespacesAndRespectForeignKeys() {
        try {
            if (jdbc != null && gate != null) {
                jdbc.update("DELETE FROM audit_event WHERE correlation_ref IN (SELECT id FROM admin_session WHERE gate_hash=?)", gate);
                jdbc.update("DELETE FROM audit_event WHERE object_type='admin_grant' AND object_ref IN (SELECT id FROM admin_grant WHERE gate_hash=?)", gate);
                jdbc.update("DELETE FROM audit_event WHERE object_type='identity_account' AND object_ref IN (SELECT id FROM identity_account WHERE gate_hash=?)", gate);
                for (String table : List.of("people_lookup", "account_suspension", "identity_profile_command", "identity_profile", "driver_piece_review", "activity_notification_optout", "activity_notification_sent",
                        "activity_optout_day", "voyage_route_interest", "identity_nickname", "voyage_vehicle_seats", "vehicle_condition",
                        "privacy_email_deletion", "account_deletion", "refund_request", "incident_message", "incident",
                        "voyage_request_match", "voyage_request", "ride_alert_round", "driver_alert_sent", "driver_alert_area",
                        "driver_alert_setting", "push_device", "notification_preference", "ledger_entry", "promotion_use", "promotion_claim",
                        "promotion_code_failure", "promotion", "withdrawal", "payment", "subscription_period", "subscription_policy", "driver_trial", "referral_bonus", "ride_message", "ride_reservation",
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

    // ---- Who ----

    @Test void onlyBothProofsAndAssistanceOpenTheListAndTheSheet() {
        Login marie = login(phone(20));
        Login colleague = login(phone(3));
        // Every other function together, except the super administrator's: still not this one.
        for (AdminFunction function : AdminFunction.OFFICE) {
            if (function != AdminFunction.ASSISTANCE && function != AdminFunction.HABILITATIONS) grant(colleague, function);
        }
        char[] colleagueAdmin = openSession(colleague);
        assertAdmin(AdminException.Code.NOT_AUTHORIZED, () -> people.list(colleague.token, colleague.client, colleagueAdmin, "all", null, null));
        assertAdmin(AdminException.Code.NOT_AUTHORIZED, () -> people.sheet(colleague.token, colleague.client, colleagueAdmin, marie.account));
        // Without the administration's own proof, with a wrong one, or with somebody else's.
        for (char[] wrong : new char[][] { null, "A".repeat(43).toCharArray(), founderAdmin }) {
            assertAdmin(AdminException.Code.INVALID_ADMIN_SESSION, () -> people.list(agent.token, agent.client, wrong, "all", null, null));
            assertAdmin(AdminException.Code.INVALID_ADMIN_SESSION, () -> people.sheet(agent.token, agent.client, wrong, marie.account));
        }
        assertThrows(SessionException.class, () -> people.list("B".repeat(43).toCharArray(), agent.client, agentAdmin, "all", null, null));
        assertThrows(SessionException.class, () -> people.sheet(agent.token, marie.client, agentAdmin, marie.account));
        assertEquals(0, looked(agent) + looked(colleague), "a refused request counts nothing");
        assertEquals(List.of(), journal(agent));
        assertEquals(List.of(), journal(colleague));
        // An access withdrawn closes the door at once.
        assertNotNull(people.list(agent.token, agent.client, agentAdmin, "all", null, null));
        UUID access = UUID.fromString(jdbc.queryForObject("SELECT id FROM admin_grant WHERE gate_hash=? AND account_id=? AND revoked_at IS NULL",
                String.class, gate, agent.account.toString()));
        admin.revoke(founder.token, founder.client, founderAdmin, access, "FIN_DE_MISSION");
        assertThrows(AdminException.class, () -> people.list(agent.token, agent.client, agentAdmin, "all", null, null));
        assertThrows(AdminException.class, () -> people.sheet(agent.token, agent.client, agentAdmin, marie.account));
    }

    // ---- The list ----

    @Test void theListShowsEveryOpenAccountNewestFirstWithItsKindAndItsTotals() {
        Login paul = person(phone(20), "Paul Etoa");
        clock.advance(5);
        Login marie = driver(phone(10), "taxi", TAXI);
        name(marie, "Marie Ngo");
        clock.advance(5);
        Login samuel = driver(phone(11), "private", OWN);
        clock.advance(5);
        Login aminata = registered("aminata.nkoulou@gmail.com", "Aminata Nkoulou");
        devices.report(aminata.token, aminata.client, "iphone_home");
        Instant opened = clock.instant();
        clock.advance(5);
        Login ondoa = login(phone(21));
        applications.create(ondoa.token, ondoa.client, UUID.randomUUID(), "taxi");
        clock.advance(5);
        Login closing = person(phone(22), "Rose Mballa"), erased = person(phone(23), "Serge Tamba");
        close(closing.account); erase(erased.account);
        suspensions.suspend(agent.token, agent.client, agentAdmin, paul.account, UUID.randomUUID(), "Plaintes répétées");

        People page = people.list(agent.token, agent.client, agentAdmin, "all", null, null);
        assertEquals(List.of(ondoa.account, aminata.account, samuel.account, marie.account, paul.account), ids(page), "newest first, no team, nothing closed");
        assertNull(page.next());
        assertFalse(page.capReached());
        assertEquals(new PeopleDirectory.Totals(5, 3, 2, 1), page.totals());
        Person first = page.people().get(1);
        assertEquals("Aminata Nkoulou", first.name());
        assertEquals("am…@gmail.com", first.email(), "the agent recognises the address, he does not read it here");
        assertEquals("client", first.kind());
        assertEquals("active", first.state());
        assertEquals(opened, first.lastOpenedAt());
        assertFalse(first.team());
        assertEquals("application", page.people().get(0).kind());
        assertNull(page.people().get(0).name());
        assertNull(page.people().get(0).email());
        assertEquals("private", page.people().get(2).kind());
        assertEquals("taxi", page.people().get(3).kind());
        assertEquals("suspended", page.people().get(4).state());
        assertEquals(PeopleDirectory.DAILY_LISTS - 1, page.remaining());

        assertEquals(List.of(samuel.account, marie.account), ids(people.list(agent.token, agent.client, agentAdmin, "drivers", null, null)));
        assertEquals(List.of(ondoa.account, aminata.account, paul.account), ids(people.list(agent.token, agent.client, agentAdmin, "clients", null, null)));
        assertEquals(List.of(paul.account), ids(people.list(agent.token, agent.client, agentAdmin, "suspended", null, null)));

        // The super administrator: the whole address, the team too, told apart, and no daily count.
        People whole = people.list(founder.token, founder.client, founderAdmin, "all", null, null);
        assertEquals(List.of(ondoa.account, aminata.account, samuel.account, marie.account, paul.account, agent.account, founder.account), ids(whole));
        assertEquals("aminata.nkoulou@gmail.com", whole.people().get(1).email());
        assertEquals(List.of(false, false, false, false, false, true, true), whole.people().stream().map(Person::team).toList());
        assertEquals(new PeopleDirectory.Totals(7, 5, 2, 1), whole.totals());
        assertNull(whole.remaining());
        assertEquals(0, looked(founder));
    }

    @Test void thePagesFollowEachOtherWithoutLosingNorRepeatingAnybodyAndWithoutOneQuestionPerRow() {
        List<UUID> expected = new ArrayList<>();
        // 65 accounts, by groups opened at the very same moment.
        for (int i = 0; i < 65; i++) {
            if (i % 7 == 0) clock.advance(1);
            expected.add(bareAccount());
        }
        List<UUID> seen = new ArrayList<>();
        String cursor = null;
        List<Integer> sizes = new ArrayList<>();
        do {
            People page = people.list(agent.token, agent.client, agentAdmin, "all", null, cursor);
            assertEquals(cursor == null, page.totals() != null, "the totals come with the first page only");
            sizes.add(page.people().size());
            seen.addAll(ids(page));
            cursor = page.next();
            // Somebody registers meanwhile: the following pages do not move.
            clock.advance(1);
            bareAccount();
        } while (cursor != null);
        assertEquals(List.of(30, 30, 5), sizes);
        assertEquals(65, new HashSet<>(seen).size());
        assertEquals(new HashSet<>(expected), new HashSet<>(seen));
        // As many questions to the database for 30 people as for 2.
        jdbc.update("UPDATE identity_account SET status='DISABLED' WHERE gate_hash=? AND id IN (?,?)", gate, expected.get(0).toString(), expected.get(1).toString());
        int two = questions(() -> assertEquals(2, people.list(agent.token, agent.client, agentAdmin, "suspended", null, null).people().size()));
        int thirty = questions(() -> assertEquals(30, people.list(agent.token, agent.client, agentAdmin, "all", null, null).people().size()));
        assertEquals(two, thirty, "never a question per row");
        assertTrue(thirty <= 40, "questions: " + thirty);
        // The page is read along its index, whatever the number of accounts.
        String plan = String.join(" ", jdbc.query("EXPLAIN FORMAT=TREE " + PeopleDirectory.pageSql("all", false, null, 31),
                (rs, n) -> rs.getString(1), gate, gate));
        assertTrue(plan.contains("ix_identity_account_people"), plan);
        assertFalse(plan.contains("Table scan on a"), plan);
        // And so is a page far down the list: with 100 000 accounts MySQL preferred an older index and read all that came before.
        Object[] middle = { LocalDateTime.ofInstant(clock.instant(), ZoneOffset.UTC), UUID.randomUUID().toString() };
        for (String filter : List.of("all", "clients")) {
            String further = String.join(" ", jdbc.query("EXPLAIN FORMAT=TREE " + PeopleDirectory.pageSql(filter, true, middle, 1_000),
                    (rs, n) -> rs.getString(1), gate, middle[0], middle[0], middle[1], gate, middle[0], middle[0], middle[1]));
            assertTrue(further.contains("range scan on a using ix_identity_account_people"), further);
            assertFalse(further.contains("ix_identity_account_created") || further.contains("Table scan on a"), further);
        }
    }

    @Test void theSearchFindsAnExactAddressAnIdentifierOrAPartOfTheNameAndNothingElse() {
        Login helene = registered("helene.nkoa@yahoo.fr", "Hélène NKOA-Mbarga");
        clock.advance(1);
        Login paul = registered("paul.etoa@gmail.com", "Paul Etoa");
        clock.advance(1);
        Login pauline = person(phone(30), "Pauline Œuvré");
        clock.advance(1);
        Login colleague = registered("colette.etoa@ouimoon.com", "Colette Etoa");
        grant(colleague, AdminFunction.MEDIA);
        Login closing = registered("etoa.ferme@gmail.com", "Etoa Fermé");
        close(closing.account);

        assertEquals(List.of(paul.account), ids(find("  PAUL.Etoa@gmail.com ")));
        assertEquals("pa…@gmail.com", find("paul.etoa@gmail.com").people().getFirst().email());
        assertEquals(List.of(), ids(find("paul.eto@gmail.com")), "the whole address, never a part of it");
        assertEquals(List.of(helene.account), ids(find(helene.account.toString())));
        assertEquals(List.of(helene.account), ids(find("helene nkoa")));
        assertEquals(List.of(helene.account), ids(find("MBARGA héLÈNE")), "accents, capitals and order do not matter");
        assertEquals(List.of(pauline.account, paul.account), ids(find("paul")));
        assertEquals(List.of(pauline.account), ids(find("oeuvre")));
        assertEquals(List.of(), ids(find("Kribi")));
        assertNull(find("paul").totals());
        // The filter still applies.
        assertEquals(List.of(), ids(people.list(agent.token, agent.client, agentAdmin, "drivers", "paul", null)));
        assertEquals(List.of(), ids(people.list(agent.token, agent.client, agentAdmin, "suspended", "paul.etoa@gmail.com", null)));
        // The team and the closed accounts: nothing says they exist.
        for (String hidden : List.of("colette", "colette.etoa@ouimoon.com", colleague.account.toString(), founder.account.toString(),
                "etoa.ferme@gmail.com", "ferme", closing.account.toString(), UUID.randomUUID().toString())) {
            assertEquals(List.of(), ids(find(hidden)), hidden);
        }
        assertEquals(List.of(colleague.account), ids(people.list(founder.token, founder.client, founderAdmin, "all", "colette", null)));
        assertEquals(List.of(), ids(people.list(founder.token, founder.client, founderAdmin, "all", "etoa.ferme@gmail.com", null)));

        // The journal: which kind of search, and the account an exact one found; never the words, a name nor an address.
        var lines = journal(agent);
        assertTrue(lines.contains("PEOPLE_LIST_READ|SEARCH_EMAIL|" + paul.account), lines.toString());
        assertTrue(lines.contains("PEOPLE_LIST_READ|SEARCH_EMAIL|NONE"));
        assertTrue(lines.contains("PEOPLE_LIST_READ|SEARCH_ACCOUNT|" + helene.account));
        assertTrue(lines.contains("PEOPLE_LIST_READ|SEARCH_NAME|ALL"));
        for (String personal : List.of("etoa", "nkoa", "paul", "colette", "gmail", "kribi", colleague.account.toString(), closing.account.toString())) {
            assertTrue(lines.stream().noneMatch(line -> line.toLowerCase().contains(personal)), personal);
        }
        assertEquals(0, count("SELECT COUNT(*) FROM people_lookup WHERE gate_hash=? AND (kind<>'list' OR opened_account_id IS NOT NULL)"));
    }

    @Test void aSearchByNameStopsAfterTheNewestAccountsSaysSoAndItsPagesStayWithin() {
        Login oldest = person(phone(40), "Paul Etoa");
        clock.advance(1);
        List<UUID> pauls = new ArrayList<>();
        for (int i = 0; i < 32; i++) { clock.advance(1); pauls.addFirst(named("Paul Atangana")); }
        for (int i = 0; i < 8; i++) { clock.advance(1); bareAccount(); }
        // 40 accounts read at most: the 32 newest « Paul », never the first one, and the answer says it stopped.
        PeopleDirectory narrow = directory(40);
        People page = narrow.list(agent.token, agent.client, agentAdmin, "all", "paul", null);
        assertEquals(pauls.subList(0, 30), ids(page));
        assertNotNull(page.next());
        assertFalse(page.capReached(), "the page is full: more may follow");
        People rest = narrow.list(agent.token, agent.client, agentAdmin, "all", "paul", page.next());
        assertEquals(pauls.subList(30, 32), ids(rest));
        assertNull(rest.next());
        assertTrue(rest.capReached());
        assertEquals(40, rest.namesRead());
        // Wide enough: he is found, nothing stopped.
        People wide = find("etoa");
        assertEquals(List.of(oldest.account), ids(wide));
        assertFalse(wide.capReached());
        assertEquals(20_000, wide.namesRead());
    }

    @Test void whatIsNotAFilterACursorOrASearchIsRefusedAndCountsNothing() {
        for (String filter : Arrays.asList(null, "", "ALL", "team", "all ", "clients;drivers", "all' OR '1'='1")) {
            assertAdmin(AdminException.Code.INVALID_REQUEST, () -> people.list(agent.token, agent.client, agentAdmin, filter, null, null));
        }
        String id = UUID.randomUUID().toString();
        for (String cursor : List.of("", "1", "abc_" + id, "1_" + id.toUpperCase(), "-1_" + id, "1_" + id + "'", "999999999999999999_" + id, "1_" + id + "_1")) {
            assertAdmin(AdminException.Code.INVALID_REQUEST, () -> people.list(agent.token, agent.client, agentAdmin, "all", null, cursor), cursor);
        }
        String control = "Paul" + (char) 0x0007, turned = "Paul" + (char) 0x202E;
        for (String search : List.of("", " ", "p", "é", "é".repeat(81), "paul@", "@gmail.com", "a@b@c.com", "p".repeat(250) + "@gmail.com", control, turned, "--", "'%")) {
            assertAdmin(AdminException.Code.INVALID_REQUEST, () -> people.list(agent.token, agent.client, agentAdmin, "all", search, null), search);
        }
        // An exact search has one page only.
        assertAdmin(AdminException.Code.INVALID_REQUEST, () -> people.list(agent.token, agent.client, agentAdmin, "all", id, "1_" + id));
        assertAdmin(AdminException.Code.INVALID_REQUEST, () -> people.sheet(agent.token, agent.client, agentAdmin, null));
        assertEquals(0, looked(agent));
        assertEquals(List.of(), journal(agent));
        // The signs of a SQL pattern are ordinary letters.
        named("Paul Etoa");
        assertEquals(List.of(), ids(find("pa%")));
        assertEquals(List.of(), ids(find("pa_l")));
    }

    // ---- The sheet ----

    @Test void theSheetSaysEverythingTheServerKnowsOfAClientAndReadsMoneyFromTheLedger() {
        Login aminata = registered("aminata.nkoulou@gmail.com", "Aminata Nkoulou");
        profiles.setNickname(aminata.token, aminata.client, "Mina");
        devices.report(aminata.token, aminata.client, "android_home");
        clock.advance(700);
        devices.report(aminata.token, aminata.client, "computer");
        Instant last = clock.instant();
        Login marie = driver(phone(10), "taxi", TAXI), samuel = driver(phone(11), "private", OWN);
        fund(aminata, 20_000);
        UUID done = boarded(aminata, marie);
        rides.driverAction(marie.token, marie.client, done, "finish", null);
        settleArrival(done, aminata);
        clock.advance(120);
        UUID cancelled = paidRide(aminata, marie);
        rides.cancelByClient(aminata.token, aminata.client, cancelled);
        clock.advance(120);
        UUID voyage = publish(samuel, 6000);
        var seat = voyages.reserve(aminata.token, aminata.client, UUID.randomUUID(), voyage, 0, 1, 2);
        assertTrue(pay.pay(aminata.token, aminata.client, UUID.randomUUID(), "voyage", seat.reservationId(), "credit", null, null).applied());
        incident(aminata, marie, done, "client");
        incident(marie, aminata, cancelled, "driver");
        String money = money(), rights = rightsAndPosts();

        var sheet = people.sheet(agent.token, agent.client, agentAdmin, aminata.account);
        assertEquals(aminata.account, sheet.accountId());
        assertEquals("Aminata Nkoulou", sheet.name());
        assertEquals("Mina", sheet.shownToDrivers());
        assertEquals("aminata.nkoulou@gmail.com", sheet.email(), "the whole address, here only");
        assertFalse(sheet.emailVerified());
        assertEquals(List.of("email"), sheet.signIn());
        assertEquals("client", sheet.kind());
        assertEquals(last, sheet.lastOpenedAt());
        assertEquals(List.of("computer", "android_home"), sheet.devices().stream().map(AccountDevices.Seen::kind).toList());
        assertEquals("active", sheet.account().state());
        assertEquals(1, sheet.account().engagements().voyages());
        var client = sheet.client();
        assertEquals(1, client.ridesFinished());
        assertEquals(1, client.ridesCancelled());
        assertEquals(2, client.voyageSeats());
        assertEquals(320, client.spentXaf(), "the finished ride; the cancelled one came back");
        assertEquals(12_000, client.heldXaf());
        assertEquals(20_000 - 320 - 12_000, client.creditXaf());
        assertEquals(Ledger.balance(jdbc, gate, Ledger.account(aminata.account.toString())), client.creditXaf());
        assertNull(sheet.driver());
        assertEquals(new PeopleDirectory.Incidents(1, 1), sheet.incidents());
        assertEquals(new PeopleDirectory.WithdrawalNumber(false, null), sheet.withdrawalNumber());
        assertEquals(List.of("voyage", "ride", "ride"), sheet.latest().stream().map(PeopleDirectory.Trip::kind).toList());
        var trip = sheet.latest().getFirst();
        assertEquals("Yaoundé, gare de Mvan", trip.from());
        assertEquals("Douala, Akwa", trip.to());
        assertEquals("client", trip.role());
        assertEquals(12_000, trip.priceXaf());
        assertEquals("confirmed", trip.state());
        assertEquals("cancelled_by_client", sheet.latest().get(1).state());
        assertEquals("finished", sheet.latest().get(2).state());
        assertEquals("Yaoundé", sheet.latest().get(2).from());
        assertNull(sheet.latest().get(2).to(), "the arrival town of a city ride is not kept");
        assertEquals(320, sheet.latest().get(2).priceXaf());
        assertEquals(PeopleDirectory.DAILY_SHEETS - 1, sheet.remaining());

        assertEquals(money, money(), "reading writes no money");
        assertEquals(rights, rightsAndPosts());
        assertEquals(List.of("PERSON_SHEET_READ|FULL_SHEET|" + aminata.account), journal(agent));
        assertFalse(sheet.toString().contains("Nkoulou") || sheet.toString().contains("gmail"), "nothing personal in a log line");
        var page = people.list(agent.token, agent.client, agentAdmin, "all", null, null);
        assertFalse(page.toString().contains("Nkoulou") || page.people().toString().contains("Nkoulou"));
    }

    /** Founder, 21 December 2026, « Éteint au départ », « Essai pour tous »: the sheet says what is true today. */
    /** K119: where somebody comes from is the founder's to read; the assistance's sheet says nothing of it. */
    @Test void theFounderAloneReadsWhereSomebodyComesFrom() {
        Login aminata = registered("aminata.nkoulou@gmail.com", "Aminata Nkoulou"), brice = registered("brice.talla@gmail.com", "Brice Talla");
        assertNull(people.sheet(agent.token, agent.client, agentAdmin, aminata.account).origin());
        assertEquals(new GivenSponsors.Origin(null, null, false, null, null, true), people.sheet(founder.token, founder.client, founderAdmin, aminata.account).origin());
        LocalDateTime at = LocalDateTime.ofInstant(clock.instant(), ZoneOffset.UTC).truncatedTo(java.time.temporal.ChronoUnit.MICROS);
        jdbc.update("INSERT INTO referral_link (gate_hash,account_id,referrer_account_id,source,linked_at) VALUES (?,?,?,'self_service',?)", gate,
                aminata.account.toString(), brice.account.toString(), at);
        var origin = people.sheet(founder.token, founder.client, founderAdmin, aminata.account).origin();
        assertEquals(new GivenSponsors.Sponsor(brice.account, "Brice Talla"), origin.sponsor());
        assertFalse(origin.given());
        assertFalse(origin.mayGive(), "a sponsor never changes");
        assertNull(people.sheet(agent.token, agent.client, agentAdmin, aminata.account).origin());
        assertAdmin(AdminException.Code.NOT_AUTHORIZED, () -> people.sponsors().look(agent.token, agent.client, agentAdmin, aminata.account, "ABCDEFGH"));
        assertAdmin(AdminException.Code.NOT_AUTHORIZED, () -> people.sponsors().give(agent.token, agent.client, agentAdmin, aminata.account, "ABCDEFGH"));
    }

    @Test void theSheetOfAPrivateDriverFollowsTheSubscription() {
        Login samuel = driver(phone(11), "private", OWN);
        Instant now = clock.instant();
        jdbc.update("INSERT INTO driver_trial (gate_hash,account_id,started_at,ends_at,source_type,source_id) VALUES (?,?,?,?,'ride_reservation',?)", gate,
                samuel.account.toString(), sql(now.minusSeconds(86_400 * 2)), sql(now.plusSeconds(86_400 * 5)), UUID.randomUUID().toString());
        jdbc.update("INSERT INTO subscription_period (id,gate_hash,account_id,state,price_xaf,starts_at,ends_at,request_mac,created_at) VALUES (?,?,?,'paid',3000,?,?,?,?)",
                UUID.randomUUID().toString(), gate, samuel.account.toString(), sql(now), sql(now.plusSeconds(86_400 * 20 - 60)), "ab".repeat(32), sql(now));
        var off = people.sheet(agent.token, agent.client, agentAdmin, samuel.account).driver();
        assertFalse(off.subscriptionOn());
        assertNull(off.trialEndsAt());
        assertNull(off.paidUntil());
        assertEquals(20, off.paidDaysLeft(), "what he paid is kept");
        com.waka.controls.SubscriptionOn.since(jdbc, gate, now);
        var on = people.sheet(agent.token, agent.client, agentAdmin, samuel.account).driver();
        assertTrue(on.subscriptionOn());
        assertEquals(now.plusSeconds(86_400 * 5), on.trialEndsAt());
        assertEquals(now.plusSeconds(86_400 * 20 - 60), on.paidUntil());
        assertEquals(20, on.paidDaysLeft());
    }

    @Test void theSheetOfADriverGivesHisFileHisCarHisEarningsAndTheEndOfHisNumberOnly() {
        Login samuel = driver(phone(11), "private", OWN), aminata = login(phone(20));
        name(samuel, "Samuel Ondoa");
        fund(aminata, 20_000);
        UUID ride = boarded(aminata, samuel);
        rides.driverAction(samuel.token, samuel.client, ride, "finish", null);
        settleArrival(ride, aminata);
        long fromRide = Ledger.balance(jdbc, gate, Ledger.earnings(samuel.account.toString()));
        assertTrue(fromRide > 0, "the ride is shared out");
        earn(samuel, 30_000);
        var withdrawal = pay.withdraw(samuel.token, samuel.client, UUID.randomUUID(), "earnings", 10_000, "cm.mtn", phone(11));

        var sheet = people.sheet(agent.token, agent.client, agentAdmin, samuel.account);
        assertEquals("private", sheet.kind());
        var driver = sheet.driver();
        assertEquals("private", driver.category());
        assertEquals("approved", driver.fileState());
        assertNotNull(driver.submittedAt());
        assertEquals(new PeopleDirectory.Vehicle("Kia", "Rio", 2018, "Grise", "LT 455-CD", 3), driver.vehicle());
        assertNotNull(driver.trialStartedAt(), "his first ride started the trial");
        assertFalse(driver.subscriptionOn());
        assertNull(driver.trialEndsAt(), "nobody pays: no trial runs out");
        assertNull(driver.paidUntil());
        assertEquals(0, driver.paidDaysLeft());
        assertEquals(1, driver.ridesDriven());
        assertEquals(0, driver.voyagesDriven());
        long taken = withdrawal.amountXaf() + withdrawal.feeXaf();
        assertEquals(fromRide + 30_000, driver.earnedXaf());
        assertEquals(taken, driver.withdrawnXaf());
        assertEquals(fromRide + 30_000 - taken, driver.earningsXaf());
        assertEquals(new PeopleDirectory.WithdrawalNumber(true, phone(11).substring(phone(11).length() - 2)), sheet.withdrawalNumber());
        assertEquals(List.of("phone"), sheet.signIn());
        assertEquals("driver", sheet.latest().getFirst().role());
        assertNull(driver.applicationId(), "an agent without the examination of files gets no way to the file");
        // The same agent, who examines files too, gets the button; the founder as well.
        assertNotNull(people.sheet(founder.token, founder.client, founderAdmin, samuel.account).driver().applicationId());
        grant(agent, AdminFunction.ADMISSION);
        assertNotNull(people.sheet(agent.token, agent.client, agentAdmin, samuel.account).driver().applicationId());

        // A withdrawal that came back: he has withdrawn nothing, and has earned nothing more.
        Ledger.post(jdbc, gate, "reversal:" + withdrawal.withdrawalId(), clock.instant(), List.of(
                new Ledger.Line("payout:" + withdrawal.withdrawalId(), Ledger.earnings(samuel.account.toString()), withdrawal.amountXaf()),
                new Ledger.Line(Ledger.REVENUE, Ledger.earnings(samuel.account.toString()), withdrawal.feeXaf())));
        // And a number that cannot be read is only said to be registered.
        jdbc.update("UPDATE withdrawal SET phone_cipher=? WHERE gate_hash=? AND account_id=?", new byte[64], gate, samuel.account.toString());
        var back = people.sheet(agent.token, agent.client, agentAdmin, samuel.account);
        assertEquals(0, back.driver().withdrawnXaf());
        assertEquals(fromRide + 30_000, back.driver().earnedXaf());
        assertEquals(fromRide + 30_000, back.driver().earningsXaf());
        assertEquals(new PeopleDirectory.WithdrawalNumber(true, null), back.withdrawalNumber());
        // A file refused: he is a client again, and the file is told.
        Login paul = login(phone(12));
        applications.create(paul.token, paul.client, UUID.randomUUID(), "taxi");
        jdbc.update("UPDATE driver_application SET state='refused',open_marker=NULL,submitted_at=created_at WHERE gate_hash=? AND account_id=?", gate, paul.account.toString());
        var refused = people.sheet(agent.token, agent.client, agentAdmin, paul.account);
        assertEquals("client", refused.kind());
        assertEquals("refused", refused.driver().fileState());
        assertNull(refused.driver().vehicle());
    }

    @Test void anUnknownAClosedOrATeamAccountIsTheSame404AndASuspendedOneIsStillRead() {
        Login colleague = login(phone(3)), closing = person(phone(20), "Rose Mballa"), erased = person(phone(21), "Serge Tamba");
        grant(colleague, AdminFunction.MEDIA);
        close(closing.account); erase(erased.account);
        for (UUID hidden : List.of(founder.account, colleague.account, closing.account, erased.account, UUID.randomUUID())) {
            assertAdmin(AdminException.Code.NOT_FOUND, () -> people.sheet(agent.token, agent.client, agentAdmin, hidden));
        }
        for (UUID hidden : List.of(closing.account, erased.account, UUID.randomUUID())) {
            assertAdmin(AdminException.Code.NOT_FOUND, () -> people.sheet(founder.token, founder.client, founderAdmin, hidden));
        }
        assertEquals(0, looked(agent), "nothing was opened");
        assertTrue(people.sheet(founder.token, founder.client, founderAdmin, colleague.account).account().team());
        // The rule of the suspensions: one's own account is one's own; the attempts on the team are written, refused.
        assertEquals("SELF", people.sheet(agent.token, agent.client, agentAdmin, agent.account).account().blockedBy());
        assertEquals(2, jdbc.queryForObject("SELECT COUNT(*) FROM audit_event WHERE event_type='PERSON_SHEET_DENIED' AND outcome='DENIED' AND actor_ref=? "
                + "AND object_ref IN (?,?)", Integer.class, agent.account.toString(), founder.account.toString(), colleague.account.toString()));
        Login paul = person(phone(22), "Paul Etoa");
        suspensions.suspend(agent.token, agent.client, agentAdmin, paul.account, UUID.randomUUID(), "Plaintes répétées");
        var sheet = people.sheet(agent.token, agent.client, agentAdmin, paul.account);
        assertEquals("suspended", sheet.account().state());
        assertEquals("Plaintes répétées", sheet.account().suspension().reason());
        assertEquals("Paul Etoa", sheet.name());
        suspensions.lift(agent.token, agent.client, agentAdmin, paul.account, UUID.randomUUID(), "Vérifié avec lui");
        assertEquals("active", people.sheet(agent.token, agent.client, agentAdmin, paul.account).account().state());
        // He joins the team: out of reach at once, even though the agent opened his sheet a moment ago.
        grant(paul, AdminFunction.STATISTICS);
        assertAdmin(AdminException.Code.NOT_FOUND, () -> people.sheet(agent.token, agent.client, agentAdmin, paul.account));
    }

    // ---- The limits ----

    @Test void anAgentOpensSixtyDifferentSheetsADayAndTheFounderAsManyAsHeWants() {
        List<UUID> many = new ArrayList<>();
        for (int i = 0; i < PeopleDirectory.DAILY_SHEETS + 1; i++) many.add(bareAccount());
        Instant start = clock.instant();
        for (int i = 0; i < PeopleDirectory.DAILY_SHEETS; i++) {
            assertEquals(PeopleDirectory.DAILY_SHEETS - 1 - i, people.sheet(agent.token, agent.client, agentAdmin, many.get(i)).remaining());
            if (i == 0) clock.advance(60);
        }
        UUID next = many.getLast();
        var refusal = assertThrows(AdminException.class, () -> people.sheet(agent.token, agent.client, agentAdmin, next));
        assertEquals(AdminException.Code.RATE_LIMITED, refusal.code());
        assertEquals(Duration.between(clock.instant(), start.plus(Duration.ofDays(1))).toSeconds(), refusal.retryAfterSeconds(), "until the first one is a day old");
        // An unknown identifier gets the same answer: the limit says nothing about the account.
        assertAdmin(AdminException.Code.RATE_LIMITED, () -> people.sheet(agent.token, agent.client, agentAdmin, UUID.randomUUID()));
        assertAdmin(AdminException.Code.RATE_LIMITED, () -> people.sheet(agent.token, agent.client, agentAdmin, founder.account));
        // A sheet already opened today opens again and counts nothing more; the list has its own count.
        assertEquals(0, people.sheet(agent.token, agent.client, agentAdmin, many.get(5)).remaining());
        assertEquals(PeopleDirectory.DAILY_LISTS - 1, people.list(agent.token, agent.client, agentAdmin, "all", null, null).remaining());
        for (UUID account : many) assertNull(people.sheet(founder.token, founder.client, founderAdmin, account).remaining());
        assertEquals(0, looked(founder));
        // A day after the first one, one place is free again, and only one.
        clock.set(start.plus(Duration.ofDays(1)));
        agent = login(phone(2));
        agentAdmin = reopen(agent);
        assertNotNull(people.sheet(agent.token, agent.client, agentAdmin, next));
        assertAdmin(AdminException.Code.RATE_LIMITED, () -> people.sheet(agent.token, agent.client, agentAdmin, many.getFirst()));
    }

    @Test void theLimitsHoldWhenEverythingIsSentAtOnce() throws Exception {
        for (int i = 0; i < PeopleDirectory.DAILY_LISTS - 3; i++) lookedBefore("list", null);
        for (int i = 0; i < PeopleDirectory.DAILY_SHEETS - 3; i++) lookedBefore("sheet", UUID.randomUUID());
        List<UUID> many = new ArrayList<>();
        for (int i = 0; i < 12; i++) many.add(bareAccount());
        // From two administrations of the same agent.
        clock.advance(61);
        Login again = login(phone(2));
        char[] second = reopen(again);
        char[] first = agentAdmin;
        List<Callable<String>> calls = new ArrayList<>();
        for (int i = 0; i < 12; i++) {
            UUID account = many.get(i);
            boolean other = i % 2 == 0;
            calls.add(() -> outcome("list", () -> people.list(other ? again.token : agent.token, other ? again.client : agent.client, other ? second : first, "all", null, null)));
            calls.add(() -> outcome("sheet", () -> people.sheet(other ? again.token : agent.token, other ? again.client : agent.client, other ? second : first, account)));
        }
        List<String> results = new ArrayList<>();
        try (var pool = Executors.newFixedThreadPool(calls.size())) {
            for (var done : pool.invokeAll(calls)) results.add(done.get());
        }
        assertEquals(3, results.stream().filter("list ok"::equals).count(), results.toString());
        assertEquals(3, results.stream().filter("sheet ok"::equals).count(), results.toString());
        assertEquals(18, results.stream().filter(line -> line.endsWith("RATE_LIMITED")).count(), results.toString());
        assertEquals(PeopleDirectory.DAILY_LISTS + PeopleDirectory.DAILY_SHEETS, looked(agent));
        // The rows of the day before go with the next reading.
        clock.advance(Duration.ofDays(1).toSeconds() + 1);
        agent = login(phone(2));
        agentAdmin = reopen(agent);
        people.list(agent.token, agent.client, agentAdmin, "all", null, null);
        assertEquals(1, looked(agent));
    }

    // ---- Helpers of the directory ----

    private String outcome(String what, Supplier<?> call) {
        try { call.get(); return what + " ok"; }
        catch (AdminException refused) { return what + " " + refused.code(); }
    }
    private People find(String search) { return people.list(agent.token, agent.client, agentAdmin, "all", search, null); }
    private static List<UUID> ids(People page) { return page.people().stream().map(Person::accountId).toList(); }
    private int looked(Login who) {
        return jdbc.queryForObject("SELECT COUNT(*) FROM people_lookup WHERE gate_hash=? AND agent_account_id=?", Integer.class, gate, who.account.toString());
    }
    private void lookedBefore(String kind, UUID account) {
        jdbc.update("INSERT INTO people_lookup (gate_hash,agent_account_id,kind,opened_account_id,looked_at) VALUES (?,?,?,?,?)", gate,
                agent.account.toString(), kind, account == null ? null : account.toString(), sql(clock.instant()));
    }
    private int questions(Runnable work) {
        int before = source.asked.get();
        work.run();
        return source.asked.get() - before;
    }
    /** Event, reason and object of what this person read here, in order. */
    private List<String> journal(Login who) {
        return jdbc.query("SELECT event_type,reason_code,object_ref FROM audit_event WHERE actor_ref=? AND event_type IN ('PEOPLE_LIST_READ','PERSON_SHEET_READ') ORDER BY id",
                (rs, n) -> rs.getString(1) + "|" + rs.getString(2) + "|" + rs.getString(3), who.account.toString());
    }
    private void grant(Login person, AdminFunction function) {
        admin.grant(founder.token, founder.client, founderAdmin, person.account, function, "RENFORT_EQUIPE");
    }
    private Login person(String phone, String name) {
        Login person = login(phone);
        name(person, name);
        return person;
    }
    private void name(Login person, String name) {
        long version = profiles.read(person.token, person.client).version();
        profiles.patch(person.token, person.client, UUID.randomUUID(), version, name);
    }
    private Login registered(String email, String name) {
        String client = UUID.randomUUID().toString();
        Login person;
        try (SessionGrant grant = emails.register(email, PASSWORD, client)) { person = new Login(grant.token().clone(), grant.accountId(), client); }
        name(person, name);
        return person;
    }
    private UUID named(String name) {
        return registered("p" + UUID.randomUUID().toString().substring(0, 8) + "@gmail.com", name).account;
    }
    private UUID bareAccount() {
        UUID id = UUID.randomUUID();
        var now = sql(clock.instant());
        jdbc.update("INSERT INTO identity_account (id,gate_hash,phone_lookup_mac,status,created_at,phone_verified_at) VALUES (?,?,?,'ACTIVE',?,?)",
                id.toString(), gate, (id.toString() + id).replace("-", "").substring(0, 64), now, now);
        return id;
    }
    private void close(UUID account) {
        jdbc.update("UPDATE identity_account SET status='CLOSING',deletion_due_at=? WHERE gate_hash=? AND id=?",
                sql(clock.instant().plus(Duration.ofDays(30))), gate, account.toString());
    }
    private void erase(UUID account) {
        jdbc.update("UPDATE identity_account SET status='DELETED',deleted_at=?,phone_lookup_mac=NULL,phone_verified_at=NULL,google_lookup_mac=NULL,google_linked_at=NULL,"
                + "email_lookup_mac=NULL,email_cipher=NULL,email_key_id=NULL,email_verified_at=NULL,password_hash=NULL,password_changed_at=NULL WHERE gate_hash=? AND id=?",
                sql(clock.instant()), gate, account.toString());
    }
    private void incident(Login reporter, Login other, UUID ride, String role) {
        Login client = "client".equals(role) ? reporter : other, driver = "client".equals(role) ? other : reporter;
        jdbc.update("INSERT INTO incident (gate_hash,id,reservation_kind,ride_reservation_id,reporter_account_id,reporter_role,client_account_id,driver_account_id,"
                + "category,state,open_marker,version,request_mac,payload_mac,created_at,updated_at) VALUES (?,?,'ride',?,?,?,?,?,'behaviour','open',1,1,?,?,?,?)",
                gate, UUID.randomUUID().toString(), ride.toString(), reporter.account.toString(), role, client.account.toString(), driver.account.toString(),
                (UUID.randomUUID().toString() + UUID.randomUUID()).replace("-", ""), "0".repeat(64), sql(clock.instant()), sql(clock.instant()));
    }
    private int count(String sql) { return jdbc.queryForObject(sql, Integer.class, gate); }
    /** Every ledger line of this namespace, in order: any line added or changed shows. */
    private String money() {
        return String.join(";", jdbc.query("SELECT CONCAT_WS(',',journal,line_no,debit_account,credit_account,amount_xaf) FROM ledger_entry "
                + "WHERE gate_hash=? ORDER BY journal,line_no", (rs, n) -> rs.getString(1), gate));
    }
    private String rightsAndPosts() {
        return String.join(";", jdbc.query("SELECT CONCAT_WS(',',id,account_id,admin_function,COALESCE(revoked_at,'')) FROM admin_grant WHERE gate_hash=? ORDER BY id",
                (rs, n) -> rs.getString(1), gate)) + "|" + count("SELECT COUNT(*) FROM admin_staff_post WHERE gate_hash=?") + "|" + count("SELECT COUNT(*) FROM money_seal WHERE gate_hash=?");
    }

    // ---- Rides and voyages ----

    private UUID paidRide(Login rider, Login driver) {
        rides.presence(driver.token, driver.client, true, CENTRE);
        var quote = quotes.create(rider.token, rider.client, UUID.randomUUID(), Mode.SHARED, 1, CENTRE, THERE);
        rides.search(rider.token, rider.client, UUID.randomUUID(), quote.quoteId());
        var proposal = rides.proposals(driver.token, driver.client).getFirst();
        UUID id = rides.respond(driver.token, driver.client, proposal.proposalId(), true).reservationId();
        assertTrue(pay.pay(rider.token, rider.client, UUID.randomUUID(), "ride", id, "credit", null, null).applied());
        return id;
    }
    private UUID boarded(Login rider, Login driver) {
        UUID id = paidRide(rider, driver);
        rides.driverAction(driver.token, driver.client, id, "board", rides.ride(rider.token, rider.client, id).boardingCode());
        return id;
    }
    /** The driver finished far from the arrival: the client says he arrived, and the money is shared out. */
    private void settleArrival(UUID ride, Login rider) {
        if (count("SELECT COUNT(*) FROM ride_reservation WHERE gate_hash=? AND arrival_held=1 AND id='" + ride + "'") > 0) {
            rides.answerArrival(rider.token, rider.client, ride, true);
        }
    }
    private UUID publish(Login driver, int price) {
        Instant start = clock.instant().plus(Duration.ofDays(2));
        return voyages.publish(driver.token, driver.client, UUID.randomUUID(), List.of(new PersistentVoyageService.Stop("Yaoundé, gare de Mvan", start),
                new PersistentVoyageService.Stop("Douala, Akwa", start.plus(Duration.ofHours(4)))), 3, Map.of("0-1", price)).voyageId();
    }
    private void fund(Login who, long xaf) {
        Ledger.post(jdbc, gate, "topup:" + UUID.randomUUID(), clock.instant(),
                List.of(new Ledger.Line("provider:fake", Ledger.account(who.account.toString()), xaf)));
    }
    private void earn(Login who, long xaf) {
        String hold = Ledger.hold("ride", UUID.randomUUID().toString());
        Ledger.post(jdbc, gate, "release:" + hold, clock.instant(), List.of(new Ledger.Line(hold, Ledger.earnings(who.account.toString()), xaf)));
    }
    private static LocalDateTime sql(Instant value) { return LocalDateTime.ofInstant(value, ZoneOffset.UTC); }

    // ---- People ----

    /** An approved driver (missing vehicle pieces waived by the founder, as he allows). */
    private Login driver(String phone, String category, VehicleFields car) {
        Login driver = login(phone);
        UUID app = applications.create(driver.token, driver.client, UUID.randomUUID(), category).applicationId();
        applications.updateVehicle(driver.token, driver.client, app, UUID.randomUUID(), 1, car);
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
    private static void assertAdmin(AdminException.Code code, Supplier<?> operation, String why) {
        assertEquals(code, assertThrows(AdminException.class, operation::get, why).code(), why);
    }

    /** The database, counting the questions asked: the list must not ask one per person. */
    private static final class CountingSource extends DelegatingDataSource {
        private final AtomicInteger asked = new AtomicInteger();
        CountingSource(DataSource direct) { super(direct); }
        @Override public Connection getConnection() throws SQLException {
            Connection real = super.getConnection();
            return (Connection) Proxy.newProxyInstance(getClass().getClassLoader(), new Class<?>[] { Connection.class }, (proxy, method, arguments) -> {
                if (method.getName().equals("prepareStatement") || method.getName().equals("createStatement")) asked.incrementAndGet();
                try { return method.invoke(real, arguments); }
                catch (InvocationTargetException failure) { throw failure.getCause(); }
            });
        }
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
        void set(Instant value) { time.set(value); }
        void advance(long seconds) { time.updateAndGet(value -> value.plusSeconds(seconds)); }
    }
}
