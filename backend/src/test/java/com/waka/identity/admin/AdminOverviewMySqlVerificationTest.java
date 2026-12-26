package com.waka.identity.admin;

import com.waka.finance.Ledger;
import com.waka.identity.api.AdminOverviewController;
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
import java.io.ByteArrayOutputStream;
import java.io.IOException;
import java.nio.charset.StandardCharsets;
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

import static com.waka.identity.admin.StaffPost.Level.MEMBRE;
import static org.junit.jupiter.api.Assertions.*;
import static org.springframework.test.web.servlet.request.MockMvcRequestBuilders.get;

/**
 * K103 on real MySQL (opt-in), through the HTTP route: the figures at the top of the administration. Each measure beside
 * the same time before, each part for who holds its right, and the money never given without FINANCE. Random keys give
 * each run its own namespace; synthetic people and rows only.
 */
@EnabledIfEnvironmentVariable(named = "WAKA_VERIFY_MYSQL", matches = "true")
class AdminOverviewMySqlVerificationTest {
    private record Person(char[] token, UUID account) { }
    private record Staff(Person person, byte[] secret, char[] adminToken) { }
    private static final Pattern CODE = Pattern.compile("(?m)^([0-9]{6})$");
    private static final Pattern IDENTIFIER = Pattern.compile("[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-");
    private static final String FOUNDER = "fondateur.ouimoon@gmail.com", PAUL = "paul.etoa@gmail.com", AMINA = "amina.nkoulou@yahoo.fr";
    private static final String CHRISTIAN = "christian.ndzana@gmail.com", BRUNO = "bruno.mbarga@gmail.com";
    private static final char[] PASSWORD = "Soleil de Kribi 7".toCharArray();
    private static final AdminPolicy POLICY = new AdminPolicy(Duration.ofMinutes(30), Duration.ofHours(2), 5,
            Duration.ofMinutes(2), Duration.ofMinutes(5));
    private static final String ROUTE = "/api/v1/admin/overview", ADMIN_HEADER = "X-Waka-Admin-Session";
    private static final Instant LONG_AGO = Instant.parse("2026-08-01T10:00:00Z");
    private static final Set<String> TOP = Set.of("period", "from", "to", "beforeFrom", "beforeTo", "openedOn", "people", "money");
    private static final Set<String> PEOPLE = Set.of("accounts", "clients", "drivers", "openedApp", "away", "newAccounts", "closedAccounts",
            "ridesFinished", "ridesFailed", "voyageSeatsBoarded", "series", "baselines");
    private static final Set<String> MONEY = Set.of("ownXaf", "keptForPeopleXaf", "expectedAtProviderXaf", "earnedXaf", "received", "sent", "series");
    private static final JsonMapper JSON = new JsonMapper();
    private final String client = UUID.randomUUID().toString();
    private JdbcTemplate jdbc;
    private MutableClock clock;
    private Mailbox mailbox;
    private EmailAccounts emails;
    private PersistentAdminService admin;
    private AdminTeam team;
    private byte[] adminEnc, adminMac;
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
        byte[] otpMac = new byte[32], otpEnc = new byte[32], lookup = new byte[32], vaultEnc = new byte[32], vaultMac = new byte[32];
        adminEnc = new byte[32]; adminMac = new byte[32];
        for (byte[] key : new byte[][] { otpMac, otpEnc, lookup, vaultEnc, vaultMac, adminEnc, adminMac }) random.nextBytes(key);
        clock = new MutableClock(); mailbox = new Mailbox();
        try {
            var sessions = new PersistentSessionService(jdbc, manager, new PersistedOtpProofVerifier(jdbc, new OtpCrypto(otpMac, otpEnc, random), clock),
                    new SessionCrypto(lookup, random), new SessionPolicy(Duration.ofHours(24), Duration.ofHours(2)), clock);
            gate = sessions.identityGateHash();
            emails = new EmailAccounts(sessions, new ProfileCrypto(vaultEnc, vaultMac, "email-local", random),
                    new PasswordHasher(1_000, random), mailbox, EmailAccounts.Policy.standard(), random);
            admin = new PersistentAdminService(sessions, jdbc, manager, new AdminCrypto(adminEnc, adminMac, "cle-locale", random), POLICY, clock,
                    FOUNDER);
            team = new AdminTeam(admin, mailbox);
        } finally {
            for (byte[] key : new byte[][] { otpMac, otpEnc, lookup, vaultEnc, vaultMac }) Arrays.fill(key, (byte) 0);
        }
    }

    @AfterEach void cleanOnlyOurRandomNamespace() {
        try {
            if (jdbc != null && gate != null) {
                List<String> refs = new ArrayList<>(jdbc.queryForList("SELECT id FROM identity_account WHERE gate_hash=?", String.class, gate));
                refs.addAll(jdbc.queryForList("SELECT id FROM admin_invitation WHERE gate_hash=?", String.class, gate));
                refs.addAll(jdbc.queryForList("SELECT id FROM admin_grant WHERE gate_hash=?", String.class, gate));
                for (String ref : refs) jdbc.update("DELETE FROM audit_event WHERE object_ref=? OR actor_ref=?", ref, ref);
                for (String table : List.of("ledger_entry", "account_deletion", "admin_statistics_baseline", "voyage_reservation", "voyage_stop", "voyage",
                        "ride_message", "ride_reservation", "ride_search", "quote", "driver_application", "admin_staff_post", "admin_invitation", "admin_session",
                        "admin_totp", "admin_grant", "identity_email_code", "identity_password_failure", "identity_session_recovery",
                        "identity_session", "connection_city", "connection_city_day", "identity_account", "identity_google_token_use", "identity_session_gate")) {
                    jdbc.update("DELETE FROM " + table + " WHERE gate_hash=?", gate);
                }
            }
        } finally {
            for (byte[] key : new byte[][] { adminEnc, adminMac }) if (key != null) Arrays.fill(key, (byte) 0);
        }
    }

    /** Friday 4 December, 10:00 in Douala. The week: 28 November to today; before: 21 November to the 27th at 10:00. */
    @Test void eachFigureStandsBesideTheSameTimeBefore() throws Exception {
        Staff founder = staff(signUp(FOUNDER));
        opened(LONG_AGO);
        UUID aline = person("aline.mballa@gmail.com", LONG_AGO.toString()), herve = person("herve.manga@gmail.com", LONG_AGO.toString());
        UUID rose = person("rose.edzoa@gmail.com", LONG_AGO.toString()), alain = person("alain.tchoua@gmail.com", LONG_AGO.toString());
        UUID ines = person("ines.kotto@gmail.com", LONG_AGO.toString()), luc = person("luc.abega@gmail.com", LONG_AGO.toString());
        // 23:30 UTC on the 27th is already the 28th in Douala; the 27th at 13:00 is after the same moment a week ago: in neither.
        person("joseph.owona@gmail.com", "2026-11-27T23:30:00Z"); person("nadia.bella@gmail.com", "2026-12-04T08:00:00Z");
        person("serge.nkodo@gmail.com", "2026-11-27T12:00:00Z"); person("mireille.ateba@yahoo.fr", "2026-11-22T12:00:00Z");
        UUID carole = person("carole.eyenga@gmail.com", LONG_AGO.toString()), pascal = person("pascal.essomba@gmail.com", LONG_AGO.toString());

        UUID file = application(herve, "approved", null, 1, null, "2026-11-01T10:00:00Z");
        application(rose, "submitted", 1, null, null, "2026-11-30T10:00:00Z");
        application(alain, "replaced", null, null, null, "2026-09-30T10:00:00Z");

        // Rose has not come for 40 days; Alain neither, but he is suspended; Ines came 10 days ago.
        lastSeen(rose, Duration.ofDays(40)); lastSeen(alain, Duration.ofDays(40)); lastSeen(ines, Duration.ofDays(10));
        jdbc.update("UPDATE identity_account SET status='DISABLED' WHERE gate_hash=? AND id=?", gate, alain.toString());

        // Accounts closed: one leaving, one erased last week; the one who changed their mind is still there.
        closing(carole, "closing", "2026-12-02T10:00:00Z"); jdbc.update("UPDATE identity_account SET status='CLOSING',deletion_due_at=? WHERE gate_hash=? AND id=?",
                sql(Instant.parse("2027-01-01T10:00:00Z")), gate, carole.toString());
        closing(luc, "cancelled", "2026-12-01T10:00:00Z"); closing(pascal, "erased", "2026-11-23T10:00:00Z");

        ride(aline, herve, "finished", "2026-11-29T10:00:00Z"); ride(aline, herve, "finished", "2026-12-03T10:00:00Z");
        ride(aline, herve, "cancelled_by_client", "2026-12-03T11:00:00Z"); ride(aline, herve, "client_absent", "2026-12-04T07:00:00Z");
        ride(ines, herve, "cancelled_by_driver", "2026-11-23T11:00:00Z"); ride(ines, herve, "finished", "2026-11-24T10:00:00Z");
        UUID voyage = voyage(herve, file, "2026-12-02T07:00:00Z");
        seat(voyage, aline, 3, "boarded", "2026-12-02T08:00:00Z"); seat(voyage, ines, 1, "confirmed", null);

        // Money: a fee is a line of its own in the same payment. Paid from the credit of a person: nothing enters.
        String credit = Ledger.account(aline.toString()), earnings = Ledger.earnings(herve.toString()), hold = Ledger.hold("ride", UUID.randomUUID().toString());
        payment("2026-12-01T10:00:00Z", new Ledger.Line("provider:saspay", credit, 1000), new Ledger.Line("provider:saspay", Ledger.REVENUE, 35));
        payment("2026-12-03T10:00:00Z", new Ledger.Line("provider:saspay", credit, 500));
        payment("2026-11-22T10:00:00Z", new Ledger.Line("provider:saspay", credit, 700));
        payment("2026-11-27T12:00:00Z", new Ledger.Line("provider:saspay", credit, 90));
        post("apply:" + UUID.randomUUID(), "2026-12-03T10:00:01Z", new Ledger.Line(credit, hold, 360), new Ledger.Line("waka:promotions", hold, 40));
        post("release:" + hold, "2026-12-03T11:00:00Z", new Ledger.Line(hold, earnings, 340), new Ledger.Line(hold, Ledger.REVENUE, 60));
        String withdrawal = UUID.randomUUID().toString();
        post("withdrawal:" + withdrawal, "2026-12-03T12:00:00Z", new Ledger.Line(earnings, "payout:" + withdrawal, 200), new Ledger.Line(earnings, Ledger.REVENUE, 10));
        post("payout:" + withdrawal, "2026-12-03T12:05:00Z", new Ledger.Line("payout:" + withdrawal, "provider:saspay", 200));
        // Asked but not sent yet: still kept for the driver.
        post("withdrawal:" + UUID.randomUUID(), "2026-12-04T07:00:00Z", new Ledger.Line(earnings, "payout:" + UUID.randomUUID(), 50));

        JsonNode week = overview(mvc(), founder, "7d");
        assertEquals("2026-11-28", week.get("from").asString()); assertEquals("2026-12-04", week.get("to").asString());
        assertEquals("2026-11-21", week.get("beforeFrom").asString()); assertEquals("2026-11-27", week.get("beforeTo").asString());
        assertEquals("2026-08-01", week.get("openedOn").asString());
        JsonNode people = week.get("people");
        // The founder, Aline, Hervé, Rose, Alain, Ines, Luc, Pascal and four newer accounts; Carole is leaving.
        assertEquals(12, people.get("accounts").asLong()); assertEquals(1, people.get("drivers").asLong()); assertEquals(11, people.get("clients").asLong());
        assertEquals(9, people.get("openedApp").asLong(), "all but Rose, Alain and Ines");
        assertEquals(1, people.get("away").asLong(), "Rose only: a suspended person did not leave");
        assertCount(people, "newAccounts", 2, 1L); assertCount(people, "closedAccounts", 1, 1L);
        assertCount(people, "ridesFinished", 2, 1L); assertCount(people, "voyageSeatsBoarded", 3, 0L);
        assertCount(people, "ridesFailed", 2, 1L);
        assertEquals(7, people.get("series").size());
        assertBar(people, 0, "2026-11-28", 1, 0, 0, 0); assertBar(people, 1, "2026-11-29", 0, 0, 1, 0);
        assertBar(people, 4, "2026-12-02", 0, 1, 0, 3); assertBar(people, 6, "2026-12-04", 1, 0, 0, 0);
        JsonNode money = week.get("money");
        assertEquals(65, money.get("ownXaf").asLong(), "35 + 60 + 10 - 40");
        assertEquals(2125, money.get("expectedAtProviderXaf").asLong(), "2 325 received, 200 sent");
        assertEquals(2060, money.get("keptForPeopleXaf").asLong());
        assertEquals(people(credit) + people(earnings) + people(hold) + 50, money.get("keptForPeopleXaf").asLong(), "what the people hold, and nothing else");
        assertCount(money, "earnedXaf", 65, 0L);
        assertFlow(money, "received", 2, 1535, 1L, 700L); assertFlow(money, "sent", 1, 200, 0L, 0L);
        assertEquals(7, money.get("series").size());
        assertEquals(1, money.get("series").get(3).get("receivedCount").asLong()); assertEquals(1035, money.get("series").get(3).get("receivedXaf").asLong());

        JsonNode month = overview(mvc(), founder, "30d");
        assertEquals("2026-11-05", month.get("from").asString()); assertEquals("2026-10-06", month.get("beforeFrom").asString());
        assertEquals(30, month.get("people").get("series").size());
        assertEquals(10, month.get("people").get("openedApp").asLong(), "Ines came 10 days ago");
        assertCount(month.get("people"), "newAccounts", 4, 0L); assertFlow(month.get("money"), "received", 4, 2325, 0L, 0L);

        // Nothing but numbers and dates.
        String text = week.toString();
        assertFalse(IDENTIFIER.matcher(text).find() || text.contains("@") || text.contains("saspay"));
        assertEquals(TOP, Set.copyOf(week.propertyNames())); assertEquals(PEOPLE, Set.copyOf(people.propertyNames()));
        assertEquals(MONEY, Set.copyOf(money.propertyNames()));
    }

    @Test void aYearIsTwelveMonthsAndATimeBeforeTheOpeningIsNeverAZero() throws Exception {
        Staff founder = staff(signUp(FOUNDER));
        opened(Instant.parse("2024-06-01T10:00:00Z"));
        UUID aline = person("aline.mballa@gmail.com", "2025-03-10T10:00:00Z"), herve = person("herve.manga@gmail.com", "2026-03-31T23:30:00Z");
        ride(aline, herve, "finished", "2026-03-15T10:00:00Z"); ride(aline, herve, "finished", "2025-12-04T08:00:00Z");
        ride(aline, herve, "finished", "2025-12-04T12:00:00Z");
        payment("2026-02-10T10:00:00Z", new Ledger.Line("provider:saspay", Ledger.account(aline.toString()), 800));
        payment("2026-02-20T10:00:00Z", new Ledger.Line("provider:saspay", Ledger.account(aline.toString()), 200));
        JsonNode year = overview(mvc(), founder, "1y");
        assertEquals("2026-01-01", year.get("from").asString()); assertEquals("2025-01-01", year.get("beforeFrom").asString());
        assertEquals("2025-12-04", year.get("beforeTo").asString());
        JsonNode people = year.get("people");
        assertEquals(12, people.get("series").size());
        assertBar(people, 2, "2026-03-01", 0, 0, 1, 0); assertBar(people, 3, "2026-04-01", 1, 0, 0, 0); assertBar(people, 11, "2026-12-01", 0, 0, 0, 0);
        assertCount(people, "newAccounts", 1, 1L);
        // The ride of 4 December 2025 at 13:00 came after this very moment a year ago.
        assertCount(people, "ridesFinished", 1, 1L);
        assertEquals(2, year.get("money").get("series").get(1).get("receivedCount").asLong());
        assertEquals(1000, year.get("money").get("series").get(1).get("receivedXaf").asLong());

        // Opened last Wednesday: the week before was not lived through, so there is nothing to compare with.
        jdbc.update("UPDATE identity_account SET created_at=? WHERE gate_hash=?", sql(Instant.parse("2026-11-25T10:00:00Z")), gate);
        JsonNode week = overview(mvc(), founder, "7d");
        assertEquals("2026-11-25", week.get("openedOn").asString());
        for (String measure : List.of("newAccounts", "closedAccounts", "ridesFinished", "ridesFailed", "voyageSeatsBoarded")) assertCount(week.get("people"), measure, 0, null);
        assertCount(week.get("money"), "earnedXaf", 0, null); assertFlow(week.get("money"), "received", 0, 0, null, null);
    }

    /** Protocol points 1, 8 and 14: each part only with its right, checked on every call, even with an answer kept. */
    @Test void theMoneyIsNeverGivenWithoutFinanceNorThePeopleWithoutStatistics() throws Exception {
        Staff founder = staff(signUp(FOUNDER));
        team.invite(founder.person.token, client, founder.adminToken, BRUNO, StaffPost.MARKETING, MEMBRE);
        team.invite(founder.person.token, client, founder.adminToken, AMINA, StaffPost.FINANCES, MEMBRE);
        team.invite(founder.person.token, client, founder.adminToken, CHRISTIAN, StaffPost.GRAPHISTE, MEMBRE);
        team.invite(founder.person.token, client, founder.adminToken, PAUL, StaffPost.SERVICE_CLIENT, MEMBRE);
        Staff bruno = staff(signUp(BRUNO)), amina = staff(signUp(AMINA)), christian = staff(signUp(CHRISTIAN)), paul = staff(signUp(PAUL));
        payment("2026-12-01T10:00:00Z", new Ledger.Line("provider:saspay", Ledger.account(bruno.person.account.toString()), 1234));
        MockMvc mvc = mvc();
        // The founder first, so that both parts are kept in memory when the others ask.
        JsonNode all = overview(mvc, founder, "7d");
        assertFalse(all.get("people").isNull()); assertEquals(1234, all.get("money").get("expectedAtProviderXaf").asLong());

        for (String period : List.of("7d", "30d", "1y")) {
            MvcResult marketing = expect(mvc, as(bruno, get(ROUTE + "?period=" + period)), 200, null);
            assertEquals("no-store", marketing.getResponse().getHeader("Cache-Control"));
            JsonNode seen = JSON.readTree(body(marketing));
            assertTrue(seen.get("money").isNull(), "no money without FINANCE"); assertFalse(seen.get("people").isNull());
            assertFalse(body(marketing).contains("Xaf") || body(marketing).contains("1234"), "not even a trace of it");
            JsonNode finance = overview(mvc, amina, period);
            assertTrue(finance.get("people").isNull(), "no people without STATISTICS"); assertFalse(finance.get("money").isNull());
            for (Staff refused : List.of(christian, paul)) expect(mvc, as(refused, get(ROUTE + "?period=" + period)), 403, "ACTION_NOT_ALLOWED");
        }
        // Without the administrative session, or with somebody else's.
        expect(mvc, get(ROUTE + "?period=7d").header("Authorization", "Bearer " + new String(founder.person.token)).header("X-Waka-Client-Instance", client), 401, null);
        expect(mvc, get(ROUTE + "?period=7d").header("Authorization", "Bearer " + new String(bruno.person.token)).header("X-Waka-Client-Instance", client)
                .header(ADMIN_HEADER, new String(founder.adminToken)), 401, null);

        // Given FINANCE by the founder, then taken back: the money goes at once, though it is still kept in memory.
        var grant = admin.grant(founder.person.token, client, founder.adminToken, bruno.person.account, AdminFunction.FINANCE, "NOUVELLE_MISSION");
        assertEquals(1234, overview(mvc, bruno, "7d").get("money").get("expectedAtProviderXaf").asLong());
        admin.revoke(founder.person.token, client, founder.adminToken, grant.grantId(), "FIN_DE_MISSION");
        assertTrue(overview(mvc, bruno, "7d").get("money").isNull());

        for (String query : List.of("", "?period=", "?period=7", "?period=90d", "?period=7d&period=1y", "?period=7d&scope=all", "?Period=7d", "?period=7D",
                "?period=1y%27%20OR%201=1")) expect(mvc, as(founder, get(java.net.URI.create(ROUTE + query))), 400, "INVALID_REQUEST", query);
        expect(mvc, as(founder, get(ROUTE + "?period=7d").content("{\"period\":\"1y\"}")), 400, "INVALID_REQUEST", "a body");
    }

    @Test void theFiguresAreKeptSixtySecondsAndAResetShowsAtOnce() throws Exception {
        Staff founder = staff(signUp(FOUNDER));
        opened(LONG_AGO);
        UUID aline = person("aline.mballa@gmail.com", LONG_AGO.toString()), herve = person("herve.manga@gmail.com", LONG_AGO.toString());
        ride(aline, herve, "finished", "2026-12-03T10:00:00Z"); ride(aline, herve, "finished", "2026-11-24T10:00:00Z");
        MockMvc mvc = mvc();
        JsonNode first = overview(mvc, founder, "7d");
        assertCount(first.get("people"), "ridesFinished", 1, 1L);
        ride(aline, herve, "finished", "2026-12-04T08:00:00Z");
        payment("2026-12-04T08:00:00Z", new Ledger.Line("provider:saspay", Ledger.account(aline.toString()), 300));
        clock.advance(59);
        assertEquals(first, overview(mvc, founder, "7d"), "kept, the money too");
        clock.advance(2);
        JsonNode later = overview(mvc, founder, "7d");
        assertCount(later.get("people"), "ridesFinished", 2, 1L); assertEquals(300, later.get("money").get("expectedAtProviderXaf").asLong());

        // The rides reset by the founder: counted from now, nothing to compare with, and said so. The other figures stay.
        new StatisticsBaselines(admin).reset(founder.person.token, client, founder.adminToken, "RIDES");
        JsonNode reset = overview(mvc, founder, "7d");
        assertCount(reset.get("people"), "ridesFinished", 0, null); assertCount(reset.get("people"), "newAccounts", 0, 0L);
        assertEquals("RIDES", reset.get("people").get("baselines").get(0).get("category").asString());
        assertEquals(1, reset.get("people").get("baselines").size());
        assertEquals(3, jdbc.queryForObject("SELECT COUNT(*) FROM ride_reservation WHERE gate_hash=?", Integer.class, gate), "nothing deleted");
    }

    // ---- Rows written as the services would, only the columns these figures read matter ----

    /** The day Ouimoon opened: the first account, here the team's. */
    private void opened(Instant at) { jdbc.update("UPDATE identity_account SET created_at=? WHERE gate_hash=?", sql(at), gate); }
    private void lastSeen(UUID account, Duration ago) {
        jdbc.update("UPDATE identity_session SET created_at=?,last_seen_at=? WHERE gate_hash=? AND account_id=?", sql(clock.instant().minus(ago).minusSeconds(60)),
                sql(clock.instant().minus(ago)), gate, account.toString());
    }
    private void closing(UUID account, String state, String requested) {
        Instant at = Instant.parse(requested);
        jdbc.update("INSERT INTO account_deletion (gate_hash,id,account_id,origin,state,requested_at,due_at,settled_at) VALUES (?,?,?,'APP',?,?,?,?)", gate,
                UUID.randomUUID().toString(), account.toString(), state, sql(at), sql(at.plus(Duration.ofDays(30))),
                "closing".equals(state) ? null : sql(at.plus(Duration.ofDays(1))));
    }
    private void payment(String at, Ledger.Line... lines) { post("payment:" + UUID.randomUUID(), at, lines); }
    private void post(String journal, String at, Ledger.Line... lines) {
        assertTrue(Ledger.post(jdbc, gate, journal, Instant.parse(at), List.of(lines)));
    }
    private long people(String account) { return Ledger.balance(jdbc, gate, account); }
    private UUID person(String email, String created) {
        UUID account;
        try (SessionGrant grant = emails.register(email, PASSWORD, client)) { account = grant.accountId(); }
        jdbc.update("UPDATE identity_account SET created_at=? WHERE gate_hash=? AND id=?", sql(Instant.parse(created)), gate, account.toString());
        return account;
    }
    private UUID ride(UUID rider, UUID driver, String state, String ended) {
        UUID quote = UUID.randomUUID(), search = UUID.randomUUID(), ride = UUID.randomUUID();
        LocalDateTime at = sql(Instant.parse(ended).minus(Duration.ofMinutes(40)));
        jdbc.update("INSERT INTO quote (gate_hash,id,account_id,request_mac,payload_mac,mode,passenger_count,distance_metres,fare_version,"
                + "band_code,place_price_xaf,total_xaf,key_id,points_cipher,created_at,expires_at) VALUES (?,?,?,?,?,'shared',1,500,'launch-v1','B01',150,150,'cle-locale',?,?,?)",
                gate, quote.toString(), rider.toString(), mac(), mac(), new byte[32], at, at.plusMinutes(5));
        jdbc.update("INSERT INTO ride_search (gate_hash,id,quote_id,client_account_id,state,reservation_id,request_mac,created_at,expires_at) "
                + "VALUES (?,?,?,?,'matched',?,?,?,?)", gate, search.toString(), quote.toString(), rider.toString(), ride.toString(), mac(), at, at.plusMinutes(5));
        jdbc.update("INSERT INTO ride_reservation (gate_hash,id,search_id,client_account_id,driver_account_id,mode,seats,price_xaf,commission_xaf,driver_xaf,"
                + "fare_version,state,active_marker,hold_expires_at,ended_at,key_id,boarding_code_mac,boarding_code_cipher,created_at) "
                + "VALUES (?,?,?,?,?,'shared',1,150,15,135,'launch-v1',?,NULL,?,?,'cle-locale',?,?,?)", gate, ride.toString(), search.toString(),
                rider.toString(), driver.toString(), state, at.plusMinutes(3), sql(Instant.parse(ended)), mac(), new byte[16], at);
        return ride;
    }
    private UUID application(UUID driver, String state, Integer open, Integer serving, UUID replaces, String submitted) {
        UUID id = UUID.randomUUID();
        LocalDateTime created = sql(submitted == null ? Instant.parse("2026-11-01T08:00:00Z") : Instant.parse(submitted).minus(Duration.ofHours(1)));
        jdbc.update("INSERT INTO driver_application (gate_hash,id,account_id,requested_category,state,open_marker,serving_marker,replaces_id,version,key_id,"
                + "vehicle_cipher,created_at,updated_at,submitted_at) VALUES (?,?,?,'taxi',?,?,?,?,3,'cle-locale',?,?,?,?)", gate, id.toString(),
                driver.toString(), state, open, serving, replaces == null ? null : replaces.toString(), new byte[32], created, created,
                submitted == null ? null : sql(Instant.parse(submitted)));
        return id;
    }
    private UUID voyage(UUID driver, UUID application, String departure) {
        UUID id = UUID.randomUUID();
        LocalDateTime created = sql(Instant.parse(departure).minus(Duration.ofDays(3)));
        jdbc.update("INSERT INTO voyage (gate_hash,id,driver_account_id,application_id,category,seats,state,departure_at,request_mac,payload_mac,created_at) "
                + "VALUES (?,?,?,?,'taxi',4,'published',?,?,?,?)", gate, id.toString(), driver.toString(), application.toString(),
                sql(Instant.parse(departure)), mac(), mac(), created);
        return id;
    }
    private void seat(UUID voyage, UUID rider, int seats, String state, String boarded) {
        LocalDateTime created = sql(Instant.parse("2026-11-01T08:00:00Z"));
        jdbc.update("INSERT INTO voyage_reservation (gate_hash,id,voyage_id,client_account_id,from_index,to_index,seats,seat_price_xaf,total_xaf,state,"
                + "request_mac,payload_mac,created_at,hold_expires_at,boarded_at) VALUES (?,?,?,?,0,1,?,5000,?,?,?,?,?,?,?)", gate,
                UUID.randomUUID().toString(), voyage.toString(), rider.toString(), seats, 5000 * seats, state, mac(), mac(), created,
                created.plusMinutes(3), boarded == null ? null : sql(Instant.parse(boarded)));
    }

    // ---- Helpers ----

    private JsonNode overview(MockMvc mvc, Staff who, String period) throws Exception {
        JsonNode answer = JSON.readTree(body(expect(mvc, as(who, get(ROUTE + "?period=" + period)), 200, null)));
        assertEquals(period, answer.get("period").asString());
        assertEquals(LocalDate.ofInstant(clock.instant(), ZoneId.of("Africa/Douala")).toString(), answer.get("to").asString(), "today in Douala included");
        return answer;
    }
    private static void assertCount(JsonNode part, String measure, long now, Long before) {
        JsonNode count = part.get(measure);
        assertEquals(now, count.get("now").asLong(), measure);
        if (before == null) assertTrue(count.get("before").isNull(), measure); else assertEquals(before, count.get("before").asLong(), measure + " before");
    }
    private static void assertFlow(JsonNode money, String way, long count, long xaf, Long countBefore, Long xafBefore) {
        JsonNode flow = money.get(way);
        assertEquals(count, flow.get("count").asLong(), way); assertEquals(xaf, flow.get("xaf").asLong(), way);
        if (countBefore == null) { assertTrue(flow.get("countBefore").isNull() && flow.get("xafBefore").isNull(), way); return; }
        assertEquals(countBefore, flow.get("countBefore").asLong(), way); assertEquals(xafBefore, flow.get("xafBefore").asLong(), way);
    }
    private static void assertBar(JsonNode people, int index, String day, long accounts, long closed, long rides, long seats) {
        JsonNode bar = people.get("series").get(index);
        assertEquals(day, bar.get("day").asString());
        assertEquals(List.of(accounts, closed, rides, seats), List.of(bar.get("newAccounts").asLong(), bar.get("closedAccounts").asLong(),
                bar.get("ridesFinished").asLong(), bar.get("voyageSeatsBoarded").asLong()), day);
    }
    private MockMvc mvc() {
        var beans = new DefaultListableBeanFactory();
        beans.registerSingleton("overview", new AdminOverview(admin));
        return MockMvcBuilders.standaloneSetup(new AdminOverviewController(beans.getBeanProvider(AdminOverview.class)))
                .setControllerAdvice(new ApiExceptionHandler()).addFilters(new RequestDiagnosticsFilter()).build();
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
