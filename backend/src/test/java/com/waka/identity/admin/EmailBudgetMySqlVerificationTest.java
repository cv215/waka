package com.waka.identity.admin;

import com.waka.identity.api.AdminEmailBudgetController;
import com.waka.identity.api.AdminGovernanceController;
import com.waka.identity.api.AdminTeamController;
import com.waka.identity.email.EmailException;
import com.waka.identity.email.EmailSender;
import com.waka.identity.email.PasswordHasher;
import com.waka.identity.otp.OtpCrypto;
import com.waka.identity.otp.PersistedOtpProofVerifier;
import com.waka.identity.profile.ProfileCrypto;
import com.waka.identity.session.EmailAccounts;
import com.waka.identity.session.EmailBudget;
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
import java.time.ZoneId;
import java.time.ZoneOffset;
import java.time.format.DateTimeFormatter;
import java.util.ArrayList;
import java.util.Arrays;
import java.util.List;
import java.util.Map;
import java.util.Set;
import java.util.TreeMap;
import java.util.UUID;
import java.util.concurrent.atomic.AtomicReference;
import java.util.regex.Pattern;
import org.junit.jupiter.api.AfterEach;
import org.junit.jupiter.api.BeforeEach;
import org.junit.jupiter.api.Test;
import org.junit.jupiter.api.condition.EnabledIfEnvironmentVariable;
import org.springframework.beans.factory.support.DefaultListableBeanFactory;
import org.springframework.http.MediaType;
import org.springframework.jdbc.core.JdbcTemplate;
import org.springframework.jdbc.datasource.DataSourceTransactionManager;
import org.springframework.jdbc.datasource.DriverManagerDataSource;
import org.springframework.test.web.servlet.MockMvc;
import org.springframework.test.web.servlet.MvcResult;
import org.springframework.test.web.servlet.RequestBuilder;
import org.springframework.test.web.servlet.request.AbstractMockHttpServletRequestBuilder;
import org.springframework.test.web.servlet.request.MockHttpServletRequestBuilder;
import org.springframework.test.web.servlet.setup.MockMvcBuilders;
import tools.jackson.databind.JsonNode;
import tools.jackson.databind.json.JsonMapper;

import static com.waka.identity.admin.StaffPost.Level.CHEF;
import static com.waka.identity.admin.StaffPost.Level.MEMBRE;
import static com.waka.identity.session.EmailBudget.Use.DELETION;
import static com.waka.identity.session.EmailBudget.Use.ORDINARY;
import static org.junit.jupiter.api.Assertions.*;
import static org.springframework.test.web.servlet.request.MockMvcRequestBuilders.delete;
import static org.springframework.test.web.servlet.request.MockMvcRequestBuilders.get;
import static org.springframework.test.web.servlet.request.MockMvcRequestBuilders.post;

/**
 * K48 on real MySQL (opt-in), through the HTTP routes (founder, 6 December 2026): the e-mail budget raised from the
 * administration for a chosen time, the founder told who raised it and to how much, and his alerts at 80 % and 100 %.
 * Security points 1, 5, 7, 8 and 14: the function on each route and given by the super administrator only, the range
 * checked on the server, a repeated request done once, the founder's alerts outside the budget, the audit journal.
 * Review 5 (6 December 2026): a member removed from the team keeps no access (M1), the end of a raise never holds back
 * the sign-in and deletion codes and is told to the founder (M2), « limite atteinte » once the ordinary e-mails are
 * refused (M3), five raises a day per member and none without its notice (L1), the switch of the Team page (L7).
 * Random keys give each run its own namespace; e-mails are captured in memory and leave at once (no background thread);
 * synthetic people only.
 */
@EnabledIfEnvironmentVariable(named = "WAKA_VERIFY_MYSQL", matches = "true")
class EmailBudgetMySqlVerificationTest {
    private record Person(char[] token, UUID account) { }
    private record Staff(Person person, byte[] secret, char[] adminToken, List<AdminFunction> functions) { }
    private static final Pattern CODE = Pattern.compile("(?m)^([0-9]{6})$");
    private static final String FOUNDER = "fondateur.ouimoon@exemple.cm", PAUL = "paul.etoa@exemple.cm";
    private static final String AMINA = "amina.nkoulou@exemple.cm", CHRISTIAN = "christian.ndzana@exemple.cm";
    private static final String BRUNO = "bruno.mbarga@exemple.cm";
    private static final char[] PASSWORD = "Soleil de Kribi 7".toCharArray();
    private static final AdminPolicy POLICY = new AdminPolicy(Duration.ofMinutes(30), Duration.ofHours(2), 5,
            Duration.ofMinutes(2), Duration.ofMinutes(5));
    private static final String ROUTE = "/api/v1/admin/email-budget", GRANTS = "/api/v1/admin/grants", ADMIN_HEADER = "X-Waka-Admin-Session";
    private static final String TEAM = "/api/v1/admin/team";
    private static final String WEEK = "{\"perDay\":5000,\"duration\":\"7d\"}";
    private static final Set<String> BUDGET = Set.of("defaultPerHour", "defaultPerDay", "perHour", "perDay", "maxPerDay", "usedHour", "usedDay",
            "alert", "raise", "ordinaryLeft24h");
    private static final Set<String> RAISE = Set.of("perHour", "perDay", "duration", "until", "by", "at");
    private static final DateTimeFormatter UNTIL = DateTimeFormatter.ofPattern("dd/MM/yyyy 'à' HH:mm");
    private static final ZoneId DOUALA = ZoneId.of("Africa/Douala");
    private static final String WHERE = "\n\nPour le changer : administration Ouimoon, section « Budget d'e-mails ».";
    private static final JsonMapper JSON = new JsonMapper();
    private final String client = UUID.randomUUID().toString();
    private JdbcTemplate jdbc;
    private MutableClock clock;
    private Mailbox mailbox;
    private EmailAccounts emails;
    private PersistentSessionService sessions;
    private PersistentAdminService admin;
    private AdminTeam team;
    private EmailBudget budget;
    private EmailBudgetAdmin service;
    private MockMvc mvc;
    private byte[] adminEnc, adminMac;
    private String gate;
    private long auditStart;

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
            sessions = new PersistentSessionService(jdbc, manager, new PersistedOtpProofVerifier(jdbc, new OtpCrypto(otpMac, otpEnc, random), clock),
                    new SessionCrypto(lookup, random), new SessionPolicy(Duration.ofHours(24), Duration.ofHours(2)), clock);
            gate = sessions.identityGateHash();
            budget = EmailBudget.standard(clock::millis);
            emails = new EmailAccounts(sessions, new ProfileCrypto(vaultEnc, vaultMac, "email-local", random),
                    new PasswordHasher(1_000, random), mailbox, EmailAccounts.Policy.standard(), random, budget);
            admin = new PersistentAdminService(sessions, jdbc, manager, new AdminCrypto(adminEnc, adminMac, "cle-locale", random), POLICY, clock,
                    FOUNDER);
            team = new AdminTeam(admin, mailbox);
            service = new EmailBudgetAdmin(admin, team, budget, emails, Runnable::run, clock);
            service.restore();
            mvc = mvc(service, admin, team);
            auditStart = jdbc.queryForObject("SELECT COALESCE(MAX(id),0) FROM audit_event", Long.class);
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
                refs.addAll(jdbc.queryForList("SELECT id FROM email_budget_raise WHERE gate_hash=?", String.class, gate));
                for (String ref : refs) jdbc.update("DELETE FROM audit_event WHERE object_ref=? OR actor_ref=?", ref, ref);
                // The threshold alerts name no person (the budget is the service's): those written by this run.
                jdbc.update("DELETE FROM audit_event WHERE id>? AND event_type LIKE 'EMAIL_BUDGET_ALERT%'", auditStart);
                for (String table : List.of("email_budget_raise", "email_budget_alert", "admin_staff_post", "admin_invitation", "admin_session",
                        "admin_totp", "admin_grant", "identity_email_code", "identity_password_failure", "identity_session_recovery",
                        "identity_session", "identity_account", "identity_google_token_use", "identity_session_gate")) {
                    jdbc.update("DELETE FROM " + table + " WHERE gate_hash=?", gate);
                }
            }
        } finally {
            for (byte[] key : new byte[][] { adminEnc, adminMac }) if (key != null) Arrays.fill(key, (byte) 0);
        }
    }

    /**
     * Points 1 and 8: of the posts, the deputy's alone gives EMAIL_BUDGET (K106), and a chief cannot hand it on; the founder
     * gives and withdraws it (through the grants, NOUVELLE_MISSION and FIN_DE_MISSION). Withdrawn, the function stops new raises;
     * the raise in force stays until its end or until a holder ends it (team decision, 6 December 2026).
     */
    @Test void onlyAMemberTheFounderChoseRaisesTheBudgetAndTheRaiseOutlivesTheFunction() throws Exception {
        Staff founder = staff(signUp(FOUNDER));
        assertTrue(founder.functions.contains(AdminFunction.EMAIL_BUDGET), "the founder's session carries the function");
        assertTrue(admin.authenticate(founder.person.token, client, founder.adminToken).functions().contains(AdminFunction.EMAIL_BUDGET));
        team.invite(founder.person.token, client, founder.adminToken, PAUL, StaffPost.MARKETING, CHEF);
        team.invite(founder.person.token, client, founder.adminToken, AMINA, StaffPost.SUPPLEANT, CHEF);
        team.invite(founder.person.token, client, founder.adminToken, CHRISTIAN, StaffPost.MARKETING, MEMBRE);
        Staff paul = staff(signUp(PAUL)), amina = staff(signUp(AMINA)), christian = staff(signUp(CHRISTIAN));
        assertTrue(amina.functions.contains(AdminFunction.EMAIL_BUDGET), "the deputy has it with his post (K106)");
        expect(as(amina, get(ROUTE)), 200, null);
        for (Staff member : List.of(paul, christian)) {
            assertFalse(member.functions.contains(AdminFunction.EMAIL_BUDGET), "no other post gives the function");
            expect(as(member, get(ROUTE)), 403, "ACTION_NOT_ALLOWED");
            expect(raise(member, UUID.randomUUID(), WEEK), 403, "ACTION_NOT_ALLOWED");
            expect(as(member, delete(ROUTE + "/raises/current")), 403, "ACTION_NOT_ALLOWED");
        }
        assertEquals(0, count("SELECT COUNT(*) FROM email_budget_raise WHERE gate_hash=?", gate), "a refused raise writes nothing");
        assertEquals(1000, budget.usage().perDay());

        // The chief of marketing (who holds TEAM) gives nothing. The deputy gives what he holds, never to himself.
        expect(grant(paul, christian.person.account), 403, "ACTION_NOT_ALLOWED");
        expect(grant(amina, amina.person.account), 403, "SELF_GRANT_FORBIDDEN");
        assertEquals(0, count("SELECT COUNT(*) FROM admin_grant WHERE gate_hash=? AND admin_function='EMAIL_BUDGET' AND account_id NOT IN (?,?)",
                gate, founder.person.account.toString(), amina.person.account.toString()));

        // The founder gives it to Paul for a mission: listed with its reason; the same grant again is the same grant.
        JsonNode given = json(expect(grant(founder, paul.person.account), 201, null));
        assertEquals("EMAIL_BUDGET", given.get("function").asString());
        assertEquals("NOUVELLE_MISSION", given.get("reasonCode").asString());
        String grantId = given.get("grantId").asString();
        assertTrue(json(expect(grant(founder, paul.person.account), 200, null)).get("idempotentReplay").asBoolean());
        JsonNode listed = null;
        for (JsonNode row : json(expect(as(founder, get(GRANTS)), 200, null))) if (grantId.equals(row.get("grantId").asString())) listed = row;
        assertNotNull(listed, "the grant is listed");
        assertEquals("EMAIL_BUDGET", listed.get("function").asString());
        assertTrue(listed.get("revokedAt").isNull());

        // Paul now reads and raises; his post still cannot hand the function on.
        expect(as(paul, get(ROUTE)), 200, null);
        JsonNode raised = json(expect(raise(paul, UUID.randomUUID(), WEEK), 201, null));
        assertEquals("Marketing (responsable)", raised.get("raise").get("by").asString());
        assertEquals(5000, budget.usage().perDay());
        expect(grant(paul, christian.person.account), 403, "ACTION_NOT_ALLOWED");

        // Paul does not withdraw it himself. The deputy may (K105, 30 December 2026).
        expect(revoke(paul, grantId), 403, "ACTION_NOT_ALLOWED");
        assertEquals(1, count("SELECT COUNT(*) FROM admin_grant WHERE gate_hash=? AND id=? AND revoked_at IS NULL", gate, grantId));
        JsonNode withdrawn = json(expect(revoke(founder, grantId), 200, null));
        assertEquals("FIN_DE_MISSION", withdrawn.get("revokeReason").asString());
        assertFalse(withdrawn.get("revokedAt").isNull());
        expect(as(paul, get(ROUTE)), 403, "ACTION_NOT_ALLOWED");
        expect(raise(paul, UUID.randomUUID(), "{\"perDay\":9000,\"duration\":\"30d\"}"), 403, "ACTION_NOT_ALLOWED");
        expect(as(paul, delete(ROUTE + "/raises/current")), 403, "ACTION_NOT_ALLOWED");

        // The raise he made stays in force, shown to the founder, until its end or until a holder ends it.
        JsonNode still = json(expect(as(founder, get(ROUTE)), 200, null));
        assertEquals(5000, still.get("perDay").asInt());
        assertEquals("Marketing (responsable)", still.get("raise").get("by").asString());
        assertEquals(5000, budget.usage().perDay());
        expect(as(founder, delete(ROUTE + "/raises/current")), 204, null);
        assertTrue(json(expect(as(founder, get(ROUTE)), 200, null)).get("raise").isNull());
        assertEquals(1000, budget.usage().perDay());
    }

    /**
     * Point 5: a whole number from 1 001 to 10 000, one of three durations, nothing else in the body; the GET shape is exact.
     * Review 5: the rights first, so a member without the function gets 403 whatever number he sends.
     */
    @Test void aRaiseIsAWholeNumberFrom1001To10000ForOneOfThreeDurations() throws Exception {
        Staff founder = staff(signUp(FOUNDER));
        team.invite(founder.person.token, client, founder.adminToken, PAUL, StaffPost.MARKETING, MEMBRE);
        Staff paul = staff(signUp(PAUL));
        for (String perDay : List.of("1000", "10001", "0", "-5000", "5000.5", "5e3", "\"5000\"", "null", "true", "99999999999999999999")) {
            expect(raise(founder, UUID.randomUUID(), "{\"perDay\":" + perDay + ",\"duration\":\"7d\"}"), 422, "BUDGET_OUT_OF_RANGE", perDay);
            expect(raise(paul, UUID.randomUUID(), "{\"perDay\":" + perDay + ",\"duration\":\"7d\"}"), 403, "ACTION_NOT_ALLOWED", "without the function " + perDay);
        }
        for (String body : List.of("{\"perDay\":5000,\"duration\":\"48h\"}", "{\"perDay\":5000,\"duration\":\"7D\"}", "{\"perDay\":5000}",
                "{\"duration\":\"7d\"}", "{\"perDay\":5000,\"duration\":\"7d\",\"perHour\":2000}", "{\"perDay\":5000,\"perDay\":6000,\"duration\":\"7d\"}",
                "{\"perDay\":5000,\"duration\":\"7d\",\"duration\":\"24h\"}", "{\"perDay\":5000,\"duration\":7}", "[5000,\"7d\"]",
                "{\"perDay\":5000,\"duration\":\"7d\"", "")) {
            expect(raise(founder, UUID.randomUUID(), body), 400, null, body);
        }
        expect(raise(founder, null, WEEK), 400, null, "an Idempotency-Key is required");
        assertEquals(0, count("SELECT COUNT(*) FROM email_budget_raise WHERE gate_hash=?", gate), "nothing refused is written");
        assertEquals(1000, budget.usage().perDay());

        // The bounds are accepted; the hour is the day divided by 5, rounded down.
        MvcResult lowest = expect(raise(founder, UUID.randomUUID(), "{\"perDay\":1001,\"duration\":\"24h\"}"), 201, null);
        assertEquals("no-store", lowest.getResponse().getHeader("Cache-Control"));
        JsonNode low = json(lowest);
        assertEquals(BUDGET, Set.copyOf(low.propertyNames()));
        assertEquals(List.of(200, 1000, 200, 1001, 10000), List.of(low.get("defaultPerHour").asInt(), low.get("defaultPerDay").asInt(),
                low.get("perHour").asInt(), low.get("perDay").asInt(), low.get("maxPerDay").asInt()));
        assertTrue(low.get("alert").isNull());
        assertEquals(budget.usage().ordinaryLeft24h(), low.get("ordinaryLeft24h").asInt(), "review 8 (L-3): the 24-hour ceiling's room");
        assertTrue(low.get("ordinaryLeft24h").asInt() < 10000, "the sign-up codes of this test are counted");
        assertRaise(low.get("raise"), 1001, "24h", Duration.ofHours(24), "Fondateur");
        JsonNode high = json(expect(raise(founder, UUID.randomUUID(), "{\"perDay\":10000,\"duration\":\"30d\"}"), 201, null));
        assertEquals(2000, high.get("perHour").asInt());
        assertEquals(10000, high.get("perDay").asInt());
        assertRaise(high.get("raise"), 10000, "30d", Duration.ofDays(30), "Fondateur");
        assertEquals(2000, budget.usage().perHour());
        assertEquals(10000, budget.usage().perDay());
        MvcResult weekly = expect(raise(founder, UUID.randomUUID(), WEEK), 201, null);
        assertRaise(json(weekly).get("raise"), 5000, "7d", Duration.ofDays(7), "Fondateur");
        assertEquals(List.of("1001:REPLACED", "5000:current", "10000:REPLACED"), jdbc.queryForList(
                "SELECT CONCAT(per_day,':',COALESCE(end_reason,'current')) FROM email_budget_raise WHERE gate_hash=? ORDER BY per_day", String.class, gate));

        // The GET has the same exact shape and never an address.
        MvcResult read = expect(as(founder, get(ROUTE)), 200, null);
        assertEquals("no-store", read.getResponse().getHeader("Cache-Control"));
        assertEquals(BUDGET, Set.copyOf(json(read).propertyNames()));
        assertEquals(json(weekly).get("raise"), json(read).get("raise"));
        for (MvcResult result : List.of(lowest, weekly, read)) assertFalse(body(result).contains("@"), body(result));

        // Review 8 (L-3): raises used up and ended until the 24-hour ceiling of 10 000: the screen reads 0 left, and « reached ».
        while (budget.usage().ordinaryLeft24h() > 0) {
            budget.raise(10_000, 10_000, clock.millis() + 3_600_000);
            while (budget.acquire(null, EmailBudget.Use.ORDINARY) == 0) { }
            budget.reset();
        }
        JsonNode ceiling = json(expect(as(founder, get(ROUTE)), 200, null));
        assertEquals(0, ceiling.get("ordinaryLeft24h").asInt(), "the ceiling of 10 000 reached");
        assertEquals("reached", ceiling.get("alert").asString());
    }

    /**
     * The raise is the limit in force (shares and reserve included), ends early or by itself, and survives a restart.
     * Review 5 (M2): at its end, early or at its time, the default budget starts afresh: sign-up, new-password and deletion
     * codes leave at once, whatever the raised hour counted; and the founder is told when it reaches its time. Review 7
     * (M3): a network address that used its share of the raised hour still waits for those e-mails.
     */
    @Test void theRaiseIsTheLimitInForceUntilItEndsEarlyOrByItselfAndSurvivesARestart() throws Exception {
        Staff founder = staff(signUp(FOUNDER));
        Person christian = signUp(CHRISTIAN);
        // Default: one network address gets 20 an hour; the ordinary e-mails stop at 180, the last 20 being kept for deletions.
        for (int i = 0; i < 20; i++) assertEquals(0, budget.acquire("v4:cb007107", ORDINARY));
        assertTrue(budget.acquire("v4:cb007107", ORDINARY) > 0);
        while (budget.usage().usedHour() < 180) assertEquals(0, budget.acquire(null, ORDINARY));
        assertTrue(budget.acquire(null, ORDINARY) > 0, "180 of 200: the ordinary e-mails stop");

        JsonNode raised = json(expect(raise(founder, UUID.randomUUID(), "{\"perDay\":5000,\"duration\":\"24h\"}"), 201, null));
        assertEquals(1000, raised.get("perHour").asInt());
        assertEquals(180, raised.get("usedHour").asInt(), "the counts are kept across the change");
        // 1 000 an hour: 100 for one address, the ordinary e-mails up to 900.
        for (int i = 20; i < 100; i++) assertEquals(0, budget.acquire("v4:cb007107", ORDINARY), "address e-mail " + (i + 1));
        assertTrue(budget.acquire("v4:cb007107", ORDINARY) > 0, "10 % of the raised hour for one address");
        for (int i = 0; i < 100; i++) assertEquals(0, budget.acquire(null, ORDINARY));
        assertUsage(budget.usage(), 1000, 5000, 360, 360);

        // A restart reads the raise back from the database (its counts start again).
        EmailBudget restarted = EmailBudget.standard(clock::millis);
        new EmailBudgetAdmin(admin, team, restarted, emails, Runnable::run, clock).restore();
        assertUsage(restarted.usage(), 1000, 5000, 0, 0);

        // Ended early, without an Idempotency-Key, with 360 counted in the hour (more than the default 200): the default
        // starts afresh, so a sign-up code, a new-password code and a deletion code leave at once. Review 7 (M3): the
        // network address that sent 100 of its raised share waits until they are an hour old (its deletion codes have
        // their own share); another address is not held back. Again: still 204, nothing written.
        expect(as(founder, delete(ROUTE + "/raises/current")), 204, null);
        assertUsage(budget.usage(), 200, 1000, 0, 0);
        int codes = mailbox.size();
        assertEquals(EmailException.Code.RATE_LIMITED, assertThrows(EmailException.class,
                () -> emails.startSignup(BRUNO, PASSWORD, client, "v4:cb007107")).code(), "its raised share stays spent");
        assertEquals(EmailException.Code.RATE_LIMITED, assertThrows(EmailException.class,
                () -> emails.startReset(FOUNDER, client, "v4:cb007107")).code());
        assertEquals(codes, mailbox.size(), "refused, nothing left");
        assertNotNull(emails.startSignup(BRUNO, PASSWORD, client, "v4:c6336404"), "a sign-up code");
        assertNotNull(emails.startReset(FOUNDER, client, "v4:c6336404"), "a code to sign in again with a new password");
        assertNotNull(emails.startDeletion(christian.token, client, "v4:cb007107"), "a deletion code, from the same address");
        assertEquals(List.of(BRUNO, FOUNDER, CHRISTIAN), mailbox.since(codes).stream().map(EmailSender.Message::to).toList());
        assertTrue(mailbox.since(codes).stream().allMatch(m -> CODE.matcher(m.text()).find()), "three codes left");
        JsonNode normal = json(expect(as(founder, get(ROUTE)), 200, null));
        assertEquals(List.of(200, 1000, 3), List.of(normal.get("perHour").asInt(), normal.get("perDay").asInt(), normal.get("usedHour").asInt()));
        assertTrue(normal.get("alert").isNull());
        assertTrue(normal.get("raise").isNull());
        expect(as(founder, delete(ROUTE + "/raises/current")), 204, null);
        assertEquals(1, count("SELECT COUNT(*) FROM audit_event WHERE event_type='EMAIL_BUDGET_ENDED' AND actor_ref=?", founder.person.account.toString()));
        assertEquals(founder.person.account.toString(), jdbc.queryForObject("SELECT ended_by FROM email_budget_raise WHERE gate_hash=? AND end_reason='ENDED_EARLY'",
                String.class, gate));

        // A raise for 24 hours ends by itself: the default is back after it, without any request, and starts afresh
        // although 300 e-mails left in its last half hour (the default hour allows 180 ordinary ones).
        expect(raise(founder, UUID.randomUUID(), "{\"perDay\":2000,\"duration\":\"24h\"}"), 201, null);
        String dailyId = jdbc.queryForObject("SELECT id FROM email_budget_raise WHERE gate_hash=? AND current_marker=1", String.class, gate);
        assertEquals(2000, budget.usage().perDay());
        clock.advance(24 * 3600 - 1800);
        for (int i = 0; i < 300; i++) assertEquals(0, budget.acquire(null, ORDINARY));
        clock.advance(1801);
        assertUsage(budget.usage(), 200, 1000, 0, 0);
        // The minute's check closes it and tells the founder, once.
        int told = mailbox.size();
        service.closeExpired();
        List<EmailSender.Message> expiry = mailbox.since(told);
        assertEquals(1, expiry.size());
        assertEquals(FOUNDER, expiry.getFirst().to());
        assertEquals("Budget d'e-mails revenu à la normale", expiry.getFirst().subject());
        assertEquals("Le budget d'e-mails est revenu à la normale : la hausse à 2 000 par jour faite par Fondateur (" + FOUNDER
                + ") est arrivée à son terme." + WHERE, expiry.getFirst().text());
        service.closeExpired();
        assertEquals(1, mailbox.since(told).size(), "told once");
        assertEquals(List.of("EXPIRED|1|-"), jdbc.queryForList(
                "SELECT CONCAT(end_reason,'|',ended_at=until_at,'|',COALESCE(ended_by,'-')) FROM email_budget_raise WHERE gate_hash=? AND id=?",
                String.class, gate, dailyId), "ended at its time, by nobody");
        assertEquals(List.of("EMAIL_BUDGET_RAISED|" + founder.person.account + "|PER_DAY_2000_24H", "EMAIL_BUDGET_FOUNDER_TOLD|" + founder.person.account + "|RAISED",
                "EMAIL_BUDGET_EXPIRED|-|EXPIRED", "EMAIL_BUDGET_FOUNDER_TOLD|-|EXPIRED"), jdbc.queryForList(
                "SELECT CONCAT(event_type,'|',COALESCE(actor_ref,'-'),'|',reason_code) FROM audit_event WHERE object_ref=? ORDER BY id", String.class, dailyId));
        int after = mailbox.size();
        assertNotNull(emails.startReset(FOUNDER, client, null), "a code to sign in again");
        Person christianBack = signIn(CHRISTIAN);
        assertNotNull(emails.startDeletion(christianBack.token, client, null), "a deletion code");
        assertEquals(2, mailbox.since(after).size());
        Staff back = again(founder, FOUNDER);
        JsonNode over = json(expect(as(back, get(ROUTE)), 200, null));
        assertTrue(over.get("raise").isNull(), "past its end, a raise is read as none");
        assertEquals(1000, over.get("perDay").asInt());
        assertEquals(3, mailbox.since(told).size(), "nobody told again");
        // The next raise replaces nothing: the one that ended by itself is closed already.
        expect(raise(back, UUID.randomUUID(), "{\"perDay\":1500,\"duration\":\"7d\"}"), 201, null);
        assertEquals(List.of("1500:current", "2000:EXPIRED", "5000:ENDED_EARLY"), jdbc.queryForList(
                "SELECT CONCAT(per_day,':',COALESCE(end_reason,'current')) FROM email_budget_raise WHERE gate_hash=? ORDER BY per_day", String.class, gate));
        assertEquals(1500, budget.usage().perDay());
    }

    /** The founder's e-mail names who raised and to how much; a repeated request is done and told once; all is audited. */
    @Test void theFounderIsToldWhoRaisedTheBudgetToHowMuchAndForHowLong() throws Exception {
        Staff founder = staff(signUp(FOUNDER));
        team.invite(founder.person.token, client, founder.adminToken, PAUL, StaffPost.MARKETING, CHEF);
        Staff paul = staff(signUp(PAUL));
        admin.grant(founder.person.token, client, founder.adminToken, paul.person.account, AdminFunction.EMAIL_BUDGET, "NOUVELLE_MISSION");
        int before = mailbox.size();
        UUID key = UUID.randomUUID();
        MvcResult created = expect(raise(paul, key, WEEK), 201, null);
        Instant until = Instant.parse(json(created).get("raise").get("until").asString());
        String asked = "5 000 par jour (1 000 par heure) pour 7 jours, jusqu'au " + UNTIL.format(until.atZone(DOUALA)) + " (heure de Douala)";
        List<EmailSender.Message> told = mailbox.since(before);
        assertEquals(1, told.size());
        assertEquals(FOUNDER, told.getFirst().to());
        assertEquals("Budget d'e-mails monté à 5 000 par jour", told.getFirst().subject());
        assertEquals("Marketing (responsable) (" + PAUL + ") a monté le budget d'e-mails à " + asked + "." + WHERE, told.getFirst().text());
        assertFalse(body(created).contains("@"), "the address is in the founder's e-mail only");

        // The same request again: the same answer (200), nothing more, nobody told twice. Another request: 409.
        MvcResult replay = expect(raise(paul, key, WEEK), 200, null);
        assertEquals(json(created), json(replay));
        expect(raise(paul, key, "{\"perDay\":6000,\"duration\":\"7d\"}"), 409, "IDEMPOTENCY_KEY_REUSED");
        expect(raise(paul, key, "{\"perDay\":5000,\"duration\":\"30d\"}"), 409, "IDEMPOTENCY_KEY_REUSED");
        assertEquals(1, mailbox.since(before).size());
        assertEquals(1, count("SELECT COUNT(*) FROM email_budget_raise WHERE gate_hash=?", gate));
        assertEquals(5000, budget.usage().perDay());
        String raiseId = jdbc.queryForObject("SELECT id FROM email_budget_raise WHERE gate_hash=?", String.class, gate);
        String by = paul.person.account.toString();
        assertEquals(List.of("EMAIL_BUDGET_RAISED|" + by + "|PER_DAY_5000_7D", "EMAIL_BUDGET_FOUNDER_TOLD|" + by + "|RAISED"), audits(raiseId));

        // Ended early by Paul: the founder is told the same way.
        int beforeEnd = mailbox.size();
        expect(as(paul, delete(ROUTE + "/raises/current")), 204, null);
        List<EmailSender.Message> ended = mailbox.since(beforeEnd);
        assertEquals(1, ended.size());
        assertEquals(FOUNDER, ended.getFirst().to());
        assertEquals("Budget d'e-mails remis à la normale", ended.getFirst().subject());
        assertEquals("Marketing (responsable) (" + PAUL + ") a remis le budget d'e-mails à la normale : 1 000 par jour (200 par heure). "
                + "La hausse arrêtée était de " + asked + "." + WHERE, ended.getFirst().text());
        assertEquals(List.of("EMAIL_BUDGET_RAISED|" + by + "|PER_DAY_5000_7D", "EMAIL_BUDGET_FOUNDER_TOLD|" + by + "|RAISED",
                "EMAIL_BUDGET_ENDED|" + by + "|ENDED_EARLY", "EMAIL_BUDGET_FOUNDER_TOLD|" + by + "|ENDED_EARLY"), audits(raiseId));
        // Nothing in force: nothing is ended, nobody is told, nothing is written.
        expect(as(paul, delete(ROUTE + "/raises/current")), 204, null);
        assertEquals(1, mailbox.since(beforeEnd).size());
        assertEquals(4, audits(raiseId).size());
        assertTrue(mailbox.all().stream().filter(m -> m.subject().startsWith("Budget d'e-mails")).allMatch(m -> FOUNDER.equals(m.to())),
                "the budget's e-mails go to the founder only");
    }

    /**
     * 80 % of the hour and of the day, then « limite atteinte » once the ordinary e-mails are refused (review 5, M3: 90 %,
     * the rest being the deletion codes' reserve): one alert of each kind per window, kept across a restart, sent from the
     * alerts' own reserve even when the budget is used up, and never counted in it.
     */
    @Test void eachThresholdTellsTheFounderOncePerWindowEvenWithTheBudgetUsedUp() throws Exception {
        Staff founder = staff(signUp(FOUNDER));
        int before = mailbox.size();
        while (budget.usage().usedHour() < 159) assertEquals(0, budget.acquire(null, ORDINARY));
        assertEquals(0, mailbox.since(before).size(), "159 of 200: no alert");
        assertEquals(0, budget.acquire(null, ORDINARY));
        List<EmailSender.Message> near = mailbox.since(before);
        assertEquals(1, near.size(), "160 of 200: 80 %");
        assertEquals(FOUNDER, near.getFirst().to());
        assertEquals("Budget d'e-mails : 80 % atteint", near.getFirst().subject());
        assertTrue(near.getFirst().text().startsWith("Dans la dernière heure, Ouimoon a envoyé 160 e-mails sur 200 permis."), near.getFirst().text());
        assertTrue(near.getFirst().text().contains("section « Budget d'e-mails »"), near.getFirst().text());
        while (budget.usage().usedHour() < 179) assertEquals(0, budget.acquire(null, ORDINARY));
        assertEquals(1, mailbox.since(before).size(), "one 80 % alert in the hour");
        assertEquals("near", json(expect(as(founder, get(ROUTE)), 200, null)).get("alert").asString(), "179: the codes still leave");

        // The 180th fills the ordinary e-mails' share: sign-up and new-password codes are refused from now on, and the
        // founder is told so at once, with the window and where to raise the budget.
        assertEquals(0, budget.acquire(null, ORDINARY));
        assertTrue(budget.acquire(null, ORDINARY) > 0);
        List<EmailSender.Message> reached = mailbox.since(before);
        assertEquals(2, reached.size());
        assertEquals(FOUNDER, reached.getLast().to());
        assertEquals("Budget d'e-mails : limite atteinte", reached.getLast().subject());
        assertTrue(reached.getLast().text().startsWith("Limite atteinte : les codes de connexion et d'inscription sont refusés.\n\n"
                + "Dans la dernière heure, Ouimoon a envoyé 180 e-mails sur 200 permis. Les 20 derniers sont gardés pour les codes de suppression de compte."),
                reached.getLast().text());
        assertTrue(reached.getLast().text().contains("section « Budget d'e-mails »"), reached.getLast().text());
        assertEquals("reached", json(expect(as(founder, get(ROUTE)), 200, null)).get("alert").asString());

        // The deletion codes fill their reserve up to 200: nobody is told twice; the alerts are not counted in the budget.
        for (int i = 0; i < 20; i++) assertEquals(0, budget.acquire(null, DELETION));
        assertTrue(budget.acquire(null, DELETION) > 0);
        assertEquals(2, mailbox.since(before).size());
        assertEquals(200, budget.usage().usedHour(), "the alerts are not counted");
        assertEquals(Map.of("HOUR|NEAR", 1, "HOUR|REACHED", 1), alertAudits());

        // A restart in the same hour: its counts start again, but the alert already sent is not sent twice.
        EmailBudget restarted = EmailBudget.standard(clock::millis);
        new EmailBudgetAdmin(admin, team, restarted, emails, Runnable::run, clock).restore();
        for (int i = 0; i < 170; i++) assertEquals(0, restarted.acquire(null, ORDINARY));
        assertEquals(2, mailbox.since(before).size(), "kept in the database: once in the hour");

        // The next four hours: 180 each, two hourly alerts each; the day passes 800 in the fourth, once.
        for (int hour = 0; hour < 4; hour++) {
            clock.advance(3_601);
            for (int i = 0; i < 180; i++) assertEquals(0, restarted.acquire(null, ORDINARY), "hour " + (hour + 1) + ", e-mail " + (i + 1));
        }
        assertEquals(170 + 4 * 180, restarted.usage().usedDay());
        // The fifth: the ordinary e-mails stop at 900 of the day (the day's limit is reached for them); the deletion codes
        // take the day to 1 000.
        clock.advance(3_601);
        while (restarted.acquire(null, ORDINARY) == 0) { /* up to 90 % of the day */ }
        while (restarted.acquire(null, DELETION) == 0) { /* up to the day */ }
        assertEquals(1000, restarted.usage().usedDay());
        assertEquals(Map.of("HOUR|NEAR", 5, "HOUR|REACHED", 5, "DAY|NEAR", 1, "DAY|REACHED", 1), alertAudits());
        List<EmailSender.Message> all = mailbox.since(before);
        assertEquals(12, all.size());
        assertTrue(all.stream().allMatch(m -> FOUNDER.equals(m.to())));
        assertEquals(1, all.stream().filter(m -> m.text().startsWith("Dans les dernières 24 heures, Ouimoon a envoyé 800 e-mails sur 1 000 permis.")).count());
        assertEquals(1, all.stream().filter(m -> m.text().startsWith("Limite atteinte : les codes de connexion et d'inscription sont refusés.\n\n"
                + "Dans les dernières 24 heures, Ouimoon a envoyé 900 e-mails sur 1 000 permis. Les 100 derniers sont gardés pour les codes de suppression de compte.")).count());
    }

    /**
     * Review 5 (M1, L7): the Team page reads a member's EMAIL_BUDGET grant from the team list, as a string like the grants'
     * ids, the super administrator only. Removed from the team, the member loses that direct grant with those of his post,
     * in the same transaction: his administrative session closes, a new one is refused, and so is a raise.
     */
    @Test void aMemberRemovedFromTheTeamLosesTheBudgetFunctionHisSessionAndTheWayBackIn() throws Exception {
        Staff founder = staff(signUp(FOUNDER));
        team.invite(founder.person.token, client, founder.adminToken, PAUL, StaffPost.MARKETING, MEMBRE);
        team.invite(founder.person.token, client, founder.adminToken, AMINA, StaffPost.SUPPLEANT, CHEF);
        Staff paul = staff(signUp(PAUL)), amina = staff(signUp(AMINA));
        // The admin reads the field on every member: always written, null included.
        for (JsonNode each : json(expect(as(founder, get(TEAM)), 200, null)).get("members")) assertTrue(each.has("emailBudgetGrantId"));
        assertTrue(member(founder, paul.person.account).get("emailBudgetGrantId").isNull(), "no grant yet");
        assertEquals(jdbc.queryForObject("SELECT id FROM admin_grant WHERE gate_hash=? AND account_id=? AND admin_function='EMAIL_BUDGET'", String.class, gate,
                amina.person.account.toString()), member(founder, amina.person.account).get("emailBudgetGrantId").asString(), "the deputy's comes with his post");
        String grantId = json(expect(grant(founder, paul.person.account), 201, null)).get("grantId").asString();

        JsonNode row = member(founder, paul.person.account);
        assertTrue(row.get("emailBudgetGrantId").isString(), "the same JSON type as a grant's id: a string");
        assertEquals(grantId, row.get("emailBudgetGrantId").asString());
        assertEquals(UUID.fromString(grantId).toString(), grantId, "a UUID in its lower-case canonical form");
        assertTrue(member(founder, founder.person.account).get("emailBudgetGrantId").isNull(), "the super administrator holds every function");
        assertTrue(member(amina, paul.person.account).get("emailBudgetGrantId").isNull(), "only the super administrator gives and withdraws it");
        for (JsonNode each : json(expect(as(amina, get(TEAM)), 200, null)).get("members")) assertTrue(each.has("emailBudgetGrantId"));
        expect(raise(paul, UUID.randomUUID(), WEEK), 201, null);

        // Removed from the team by the deputy (who manages his post, not the grant): every access ends together.
        team.remove(amina.person.token, client, amina.adminToken, paul.person.account);
        String account = paul.person.account.toString();
        assertEquals("TEAM_REMOVAL", jdbc.queryForObject("SELECT revoke_reason FROM admin_grant WHERE gate_hash=? AND id=?", String.class, gate, grantId));
        assertEquals(amina.person.account.toString(), jdbc.queryForObject("SELECT revoked_by FROM admin_grant WHERE gate_hash=? AND id=?", String.class, gate, grantId));
        assertEquals(0, count("SELECT COUNT(*) FROM admin_grant WHERE gate_hash=? AND account_id=? AND revoked_at IS NULL", gate, account));
        assertEquals(0, count("SELECT COUNT(*) FROM admin_session WHERE gate_hash=? AND account_id=? AND ended_at IS NULL", gate, account));
        assertEquals(0, count("SELECT COUNT(*) FROM admin_totp WHERE gate_hash=? AND account_id=?", gate, account), "an old phone opens nothing later");
        assertEquals(1, count("SELECT COUNT(*) FROM audit_event WHERE event_type='ADMIN_REVOKE' AND object_ref=? AND reason_code='TEAM_REMOVAL' AND actor_ref=?",
                grantId, amina.person.account.toString()));
        assertNull(member(founder, paul.person.account), "off the Team page");

        // His session is closed: no raise, no reading, no end; and no way back in.
        expect(raise(paul, UUID.randomUUID(), "{\"perDay\":10000,\"duration\":\"30d\"}"), 401, "INVALID_ADMIN_SESSION");
        expect(as(paul, get(ROUTE)), 401, "INVALID_ADMIN_SESSION");
        expect(as(paul, delete(ROUTE + "/raises/current")), 401, "INVALID_ADMIN_SESSION");
        clock.advance(31);
        assertEquals(AdminException.Code.NOT_AUTHORIZED,
                assertThrows(AdminException.class, () -> admin.open(paul.person.token, client, current(paul.secret))).code());
        assertEquals(1, count("SELECT COUNT(*) FROM email_budget_raise WHERE gate_hash=?", gate), "only the raise made before");
        assertEquals(5000, budget.usage().perDay(), "the raise made before stays until its end or until a holder ends it");
    }

    /**
     * Review 5 (L1): five raises a day per member, and none without the founder's notice: the notices of the day have their
     * own reserve of 20, apart from the threshold alerts'. Past either limit: 429 RATE_LIMITED with Retry-After, nothing
     * written. Ending a raise is never refused, even untold.
     */
    @Test void fiveRaisesADayPerMemberAndNoRaiseWithoutItsNotice() throws Exception {
        Staff founder = staff(signUp(FOUNDER));
        for (String email : List.of(PAUL, AMINA, CHRISTIAN)) team.invite(founder.person.token, client, founder.adminToken, email, StaffPost.MARKETING, MEMBRE);
        Staff paul = staff(signUp(PAUL)), amina = staff(signUp(AMINA)), christian = staff(signUp(CHRISTIAN));
        for (Staff member : List.of(paul, amina, christian)) expect(grant(founder, member.person.account), 201, null);
        int before = mailbox.size();

        // The founder: five raises and five ends; a sixth raise waits until the first is a day old.
        for (int i = 0; i < 5; i++) {
            expect(raise(founder, UUID.randomUUID(), WEEK), 201, null, "raise " + (i + 1));
            expect(as(founder, delete(ROUTE + "/raises/current")), 204, null);
        }
        MvcResult sixth = expect(raise(founder, UUID.randomUUID(), WEEK), 429, "RATE_LIMITED");
        assertEquals("86400", sixth.getResponse().getHeader("Retry-After"));
        assertEquals("no-store", sixth.getResponse().getHeader("Cache-Control"));
        assertEquals(5, count("SELECT COUNT(*) FROM email_budget_raise WHERE gate_hash=? AND raised_by=?", gate, founder.person.account.toString()));

        // Paul: five raises, four ends; Christian's raise takes the twentieth notice of the day.
        for (int i = 0; i < 5; i++) {
            expect(raise(paul, UUID.randomUUID(), WEEK), 201, null, "Paul's raise " + (i + 1));
            if (i < 4) expect(as(paul, delete(ROUTE + "/raises/current")), 204, null);
        }
        expect(raise(christian, UUID.randomUUID(), "{\"perDay\":3000,\"duration\":\"24h\"}"), 201, null);
        assertEquals(20, mailbox.since(before).size());
        assertEquals(3000, budget.usage().perDay());

        // Amina's raise cannot be told to the founder today: refused, nothing written, nothing changed.
        MvcResult untold = expect(raise(amina, UUID.randomUUID(), WEEK), 429, "RATE_LIMITED");
        assertEquals("86400", untold.getResponse().getHeader("Retry-After"));
        assertEquals(0, count("SELECT COUNT(*) FROM email_budget_raise WHERE gate_hash=? AND raised_by=?", gate, amina.person.account.toString()));
        assertEquals(3000, budget.usage().perDay());
        assertEquals(20, mailbox.since(before).size());

        // Ending is never refused: Christian's raise ends at once, and the notice that could not leave is in the journal.
        expect(as(christian, delete(ROUTE + "/raises/current")), 204, null);
        assertEquals(1000, budget.usage().perDay());
        assertEquals(20, mailbox.since(before).size());
        String christianRaise = jdbc.queryForObject("SELECT id FROM email_budget_raise WHERE gate_hash=? AND raised_by=?", String.class, gate,
                christian.person.account.toString());
        String by = christian.person.account.toString();
        assertEquals(List.of("EMAIL_BUDGET_RAISED|" + by + "|PER_DAY_3000_24H", "EMAIL_BUDGET_FOUNDER_TOLD|" + by + "|RAISED",
                "EMAIL_BUDGET_ENDED|" + by + "|ENDED_EARLY", "EMAIL_BUDGET_FOUNDER_NOT_TOLD|" + by + "|ENDED_EARLY"), audits(christianRaise));

        // The threshold alerts keep their own reserve: 80 % of the hour still reaches the founder.
        while (budget.usage().usedHour() < 160) assertEquals(0, budget.acquire(null, ORDINARY));
        List<EmailSender.Message> all = mailbox.since(before);
        assertEquals(21, all.size());
        assertEquals("Budget d'e-mails : 80 % atteint", all.getLast().subject());
        assertTrue(all.stream().allMatch(m -> FOUNDER.equals(m.to())));

        // A day later, the raises and the notices are free again.
        clock.advance(86_401);
        Staff back = again(amina, AMINA);
        expect(raise(back, UUID.randomUUID(), WEEK), 201, null);
        assertEquals(22, mailbox.since(before).size());
        assertEquals("Budget d'e-mails monté à 5 000 par jour", mailbox.since(before).getLast().subject());
    }

    // ---- Helpers ----

    private void assertRaise(JsonNode raise, int perDay, String duration, Duration length, String by) {
        assertEquals(RAISE, Set.copyOf(raise.propertyNames()));
        assertEquals(perDay, raise.get("perDay").asInt());
        assertEquals(perDay / 5, raise.get("perHour").asInt());
        assertEquals(duration, raise.get("duration").asString());
        assertEquals(by, raise.get("by").asString());
        Instant at = Instant.parse(raise.get("at").asString()), until = Instant.parse(raise.get("until").asString());
        assertEquals(clock.instant(), at);
        assertEquals(at.plus(length), until);
    }
    private List<String> audits(String objectRef) {
        return jdbc.queryForList("SELECT CONCAT(event_type,'|',actor_ref,'|',reason_code) FROM audit_event WHERE object_ref=? ORDER BY id",
                String.class, objectRef);
    }
    private Map<String, Integer> alertAudits() {
        Map<String, Integer> sent = new TreeMap<>();
        for (String row : jdbc.queryForList("SELECT CONCAT(object_ref,'|',reason_code) FROM audit_event WHERE id>? AND event_type='EMAIL_BUDGET_ALERT_SENT'",
                String.class, auditStart)) sent.merge(row, 1, Integer::sum);
        return sent;
    }
    private static void assertUsage(EmailBudget.Usage usage, int perHour, int perDay, int usedHour, int usedDay) {
        assertEquals(List.of(perHour, perDay, usedHour, usedDay), List.of(usage.perHour(), usage.perDay(), usage.usedHour(), usage.usedDay()));
    }
    /** The member's row in the team list, as the Team page reads it. */
    private JsonNode member(Staff reader, UUID account) throws Exception {
        for (JsonNode row : json(expect(as(reader, get(TEAM)), 200, null)).get("members")) {
            if (account.toString().equals(row.get("accountId").asString())) return row;
        }
        return null;
    }
    private static MockMvc mvc(EmailBudgetAdmin budgets, PersistentAdminService admins, AdminTeam teams) {
        var beans = new DefaultListableBeanFactory();
        beans.registerSingleton("budgets", budgets);
        beans.registerSingleton("admins", admins);
        beans.registerSingleton("teams", teams);
        return MockMvcBuilders.standaloneSetup(new AdminEmailBudgetController(beans.getBeanProvider(EmailBudgetAdmin.class)),
                        new AdminGovernanceController(beans.getBeanProvider(PersistentAdminService.class)),
                        new AdminTeamController(beans.getBeanProvider(AdminTeam.class)))
                .setControllerAdvice(new ApiExceptionHandler()).addFilters(new RequestDiagnosticsFilter()).build();
    }
    private <B extends AbstractMockHttpServletRequestBuilder<B>> B as(Staff who, B builder) {
        return builder.header("Authorization", "Bearer " + new String(who.person.token)).header("X-Waka-Client-Instance", client)
                .header(ADMIN_HEADER, new String(who.adminToken));
    }
    private MockHttpServletRequestBuilder raise(Staff who, UUID key, String body) {
        MockHttpServletRequestBuilder builder = post(ROUTE + "/raises").contentType(MediaType.APPLICATION_JSON).content(body);
        if (key != null) builder.header("Idempotency-Key", key.toString());
        return as(who, builder);
    }
    private MockHttpServletRequestBuilder grant(Staff who, UUID account) {
        return as(who, post(GRANTS).contentType(MediaType.APPLICATION_JSON)
                .content("{\"accountId\":\"" + account + "\",\"function\":\"EMAIL_BUDGET\",\"reasonCode\":\"NOUVELLE_MISSION\"}"));
    }
    private MockHttpServletRequestBuilder revoke(Staff who, String grantId) {
        return as(who, post(GRANTS + "/" + grantId + "/revocations").contentType(MediaType.APPLICATION_JSON).content("{\"reasonCode\":\"FIN_DE_MISSION\"}"));
    }
    private MvcResult expect(RequestBuilder request, int status, String code) throws Exception { return expect(request, status, code, null); }
    private MvcResult expect(RequestBuilder request, int status, String code, String why) throws Exception {
        MvcResult result = mvc.perform(request).andReturn();
        assertEquals(status, result.getResponse().getStatus(), () -> (why == null ? "" : why + ": ") + body(result));
        if (code != null) assertEquals(code, json(result).get("code").asString(), why);
        if (status >= 400) assertTrue(result.getResponse().getContentType().startsWith("application/problem+json"), why);
        return result;
    }
    private static String body(MvcResult result) {
        try { return result.getResponse().getContentAsString(StandardCharsets.UTF_8); }
        catch (IOException e) { throw new IllegalStateException(e); }
    }
    private static JsonNode json(MvcResult result) { return JSON.readTree(body(result)); }
    private long count(String query, Object... arguments) {
        Long value = jdbc.queryForObject(query, Long.class, arguments);
        return value == null ? 0 : value;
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
        try (var grant = admin.open(person.token, client, current(secret))) {
            return new Staff(person, secret, grant.token(), grant.context().functions());
        }
    }
    private Person signIn(String email) {
        try (SessionGrant grant = emails.signIn(email, PASSWORD.clone(), client)) { return new Person(grant.token().clone(), grant.accountId()); }
    }
    /** Signs in again with the password and opens a new administrative session, after both sessions ended. */
    private Staff again(Staff who, String email) {
        Person person;
        try (SessionGrant grant = emails.signIn(email, PASSWORD.clone(), client)) { person = new Person(grant.token().clone(), grant.accountId()); }
        clock.advance(31);
        try (var grant = admin.open(person.token, client, current(who.secret))) {
            return new Staff(person, who.secret, grant.token(), grant.context().functions());
        }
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
        private final List<Message> sent = new ArrayList<>();
        @Override public synchronized void send(Message message) { sent.add(message); }
        synchronized int size() { return sent.size(); }
        synchronized List<Message> all() { return List.copyOf(sent); }
        /** The e-mails sent after the first {@code count}. */
        synchronized List<Message> since(int count) { return List.copyOf(sent.subList(count, sent.size())); }
        synchronized char[] code() {
            var matcher = CODE.matcher(sent.getLast().text());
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
