package com.waka.identity.admin;

import com.waka.finance.WithdrawalMinimum;
import com.waka.identity.api.AdminSettingsController;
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
import java.time.LocalDateTime;
import java.time.ZoneId;
import java.time.ZoneOffset;
import java.util.ArrayList;
import java.util.Arrays;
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
import static org.junit.jupiter.api.Assertions.*;
import static org.springframework.test.web.servlet.request.MockMvcRequestBuilders.get;
import static org.springframework.test.web.servlet.request.MockMvcRequestBuilders.put;

/**
 * K104 on real MySQL (opt-in), through the HTTP route (founder, 28 December 2026: « que je peux … mettre le minimum de
 * retrait »). Security points 1, 4, 5, 7 and 8: the super administrator only (HABILITATIONS; never the deputy nor the chief
 * of finances), the range checked on the server after the rights, a repeated request done once, the audit journal, and a
 * key shared with the other setting refused. Random keys give each run its own namespace; synthetic people only.
 */
@EnabledIfEnvironmentVariable(named = "WAKA_VERIFY_MYSQL", matches = "true")
class WithdrawalMinimumMySqlVerificationTest {
    private record Person(char[] token, UUID account) { }
    private record Staff(Person person, char[] adminToken) { }
    private static final Pattern CODE = Pattern.compile("(?m)^([0-9]{6})$");
    private static final String FOUNDER = "fondateur.ouimoon@exemple.cm", PAUL = "paul.etoa@exemple.cm";
    private static final String AMINA = "amina.nkoulou@exemple.cm", CHRISTIAN = "christian.ndzana@exemple.cm";
    private static final String BRUNO = "bruno.mbarga@exemple.cm";
    private static final char[] PASSWORD = "Soleil de Kribi 7".toCharArray();
    private static final AdminPolicy POLICY = new AdminPolicy(Duration.ofMinutes(30), Duration.ofHours(2), 5,
            Duration.ofMinutes(2), Duration.ofMinutes(5));
    private static final String ROUTE = "/api/v1/admin/settings/withdrawal-minimum", ADMIN_HEADER = "X-Waka-Admin-Session";
    private static final Set<String> FIELDS = Set.of("minimumXaf", "lowestXaf", "highestXaf", "stepXaf", "updatedAt", "updatedBy");
    private static final String WHERE = "\n\nPour les traiter : administration Ouimoon, sections « Assistance » et « Argent ».";
    private static final JsonMapper JSON = new JsonMapper();
    private final String client = UUID.randomUUID().toString();
    private JdbcTemplate jdbc;
    private MutableClock clock;
    private Mailbox mailbox;
    private EmailAccounts emails;
    private PersistentAdminService admin;
    private AdminTeam team;
    private EmailBudget budget;
    private PaymentDisputeWatch watch;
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
            var sessions = new PersistentSessionService(jdbc, manager, new PersistedOtpProofVerifier(jdbc, new OtpCrypto(otpMac, otpEnc, random), clock),
                    new SessionCrypto(lookup, random), new SessionPolicy(Duration.ofHours(24), Duration.ofHours(2)), clock);
            gate = sessions.identityGateHash();
            budget = EmailBudget.standard(clock::millis);
            emails = new EmailAccounts(sessions, new ProfileCrypto(vaultEnc, vaultMac, "email-local", random),
                    new PasswordHasher(1_000, random), mailbox, EmailAccounts.Policy.standard(), random, budget);
            admin = new PersistentAdminService(sessions, jdbc, manager, new AdminCrypto(adminEnc, adminMac, "cle-locale", random), POLICY, clock,
                    FOUNDER);
            team = new AdminTeam(admin, mailbox);
            watch = new PaymentDisputeWatch(admin, emails, clock);
            var beans = new DefaultListableBeanFactory();
            beans.registerSingleton("settings", new PlatformSettingsAdmin(admin, team, "saspay"));
            mvc = MockMvcBuilders.standaloneSetup(new AdminSettingsController(beans.getBeanProvider(PlatformSettingsAdmin.class)))
                    .setControllerAdvice(new ApiExceptionHandler()).addFilters(new RequestDiagnosticsFilter()).build();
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
                for (String ref : refs) jdbc.update("DELETE FROM audit_event WHERE object_ref=? OR actor_ref=?", ref, ref);
                // The founder's summaries name no person: those written by this run.
                jdbc.update("DELETE FROM audit_event WHERE id>? AND event_type LIKE 'PAYMENT_DISPUTES_OVERDUE%'", auditStart);
                for (String table : List.of("incident_message", "incident", "voyage_reservation", "voyage", "driver_application", "founder_notice",
                        "platform_setting_change", "platform_setting", "admin_staff_post", "admin_invitation", "admin_session", "admin_totp",
                        "admin_grant", "identity_email_code", "identity_password_failure", "identity_session_recovery", "identity_session",
                        "identity_account", "identity_google_token_use", "identity_session_gate")) {
                    jdbc.update("DELETE FROM " + table + " WHERE gate_hash=?", gate);
                }
            }
        } finally {
            for (byte[] key : new byte[][] { adminEnc, adminMac }) if (key != null) Arrays.fill(key, (byte) 0);
        }
    }

    @Test void onlyTheFounderReadsAndSetsTheMinimumAndARequestSentTwiceIsOneChange() throws Exception {
        Staff founder = staff(signUp(FOUNDER));
        team.invite(founder.person.token, client, founder.adminToken, PAUL, StaffPost.FINANCES, CHEF);
        team.invite(founder.person.token, client, founder.adminToken, AMINA, StaffPost.SUPPLEANT, CHEF);
        Staff paul = staff(signUp(PAUL)), amina = staff(signUp(AMINA));
        for (Staff member : List.of(paul)) {
            expect(as(member, get(ROUTE)), 403, "ACTION_NOT_ALLOWED");
            expect(change(member, UUID.randomUUID(), "{\"minimumXaf\":500}"), 403, "ACTION_NOT_ALLOWED");
            expect(change(member, UUID.randomUUID(), "{\"minimumXaf\":1}"), 403, "ACTION_NOT_ALLOWED", "the rights before the range");
        }
        assertEquals(0, count("SELECT COUNT(*) FROM platform_setting_change WHERE gate_hash=?"), "a refused change writes nothing");

        MvcResult first = expect(as(founder, get(ROUTE)), 200, null);
        assertTrue(first.getResponse().getHeader("Cache-Control").contains("no-store"));
        JsonNode start = json(first);
        assertEquals(FIELDS, Set.copyOf(start.propertyNames()), "exactly six fields");
        assertEquals(List.of(2_000, 500, 10_000, 100), List.of(start.get("minimumXaf").asInt(), start.get("lowestXaf").asInt(),
                start.get("highestXaf").asInt(), start.get("stepXaf").asInt()));
        assertTrue(start.get("updatedAt").isNull() && start.get("updatedBy").isNull(), "2 000 F until he changes it");
        assertEquals(2_000, WithdrawalMinimum.xaf(jdbc, gate));

        clock.advance(5);
        UUID key = UUID.randomUUID();
        assertMinimum(json(expect(change(founder, key, "{\"minimumXaf\":1000}"), 200, null)), 1_000, clock.instant());
        Instant at = clock.instant();
        assertMinimum(json(expect(as(founder, get(ROUTE)), 200, null)), 1_000, at);
        assertEquals(1_000, WithdrawalMinimum.xaf(jdbc, gate));

        // Sent again with the same key: the same change, once; another value, or the other setting, with that key is refused.
        clock.advance(5);
        assertMinimum(json(expect(change(founder, key, "{\"minimumXaf\":1000}"), 200, null)), 1_000, at);
        expect(change(founder, key, "{\"minimumXaf\":1500}"), 409, "IDEMPOTENCY_KEY_REUSED");
        expect(as(founder, put("/api/v1/admin/settings/payment-dispute-window").contentType(MediaType.APPLICATION_JSON).content("{\"hours\":2}")
                .header("Idempotency-Key", key.toString())), 409, "IDEMPOTENCY_KEY_REUSED");
        assertEquals(1_000, WithdrawalMinimum.xaf(jdbc, gate));
        assertEquals(1, count("SELECT COUNT(*) FROM platform_setting_change WHERE gate_hash=?"));
        assertEquals(List.of("HABILITATIONS|WITHDRAWAL_MINIMUM_1000_XAF"), jdbc.queryForList("SELECT CONCAT(actor_scope,'|',reason_code) FROM audit_event "
                + "WHERE id>? AND event_type='PLATFORM_SETTING_CHANGED' AND object_ref=? AND actor_ref=?", String.class, auditStart,
                WithdrawalMinimum.SETTING, founder.person.account.toString()), "audited once");

        // The two settings live side by side: one never moves the other.
        expect(as(founder, put("/api/v1/admin/settings/payment-dispute-window").contentType(MediaType.APPLICATION_JSON).content("{\"hours\":2}")
                .header("Idempotency-Key", UUID.randomUUID().toString())), 200, null);
        assertMinimum(json(expect(as(founder, get(ROUTE)), 200, null)), 1_000, at);
        // K106: the deputy has the settings with his post; a chief still has nothing here.
        assertEquals("Suppléant", json(expect(change(amina, UUID.randomUUID(), "{\"minimumXaf\":1200}"), 200, null)).get("updatedBy").asString());
        assertEquals(1_200, WithdrawalMinimum.xaf(jdbc, gate));
        expect(as(paul, get(ROUTE)), 403, "ACTION_NOT_ALLOWED");
    }

    @Test void theMinimumIsAWholeNumberOfHundredsFrom500To10000AndNothingElse() throws Exception {
        Staff founder = staff(signUp(FOUNDER));
        for (String value : List.of("0", "-2000", "400", "499", "550", "1999", "10100", "200000", "1000.0", "1e3", "\"1000\"", "true", "null",
                "99999999999999999999", "4294968296")) {
            expect(change(founder, UUID.randomUUID(), "{\"minimumXaf\":" + value + "}"), 422, "SETTING_OUT_OF_RANGE", value);
        }
        for (String body : List.of("{\"hours\":2}", "{\"minimumXaf\":1000,\"reason\":\"x\"}", "{}", "{\"minimumXaf\":1000,\"minimumXaf\":500}", "[1000]",
                "{\"minimumXaf\":[1000]}", "", "{\"minimumXaf\":1000", "1000")) {
            expect(change(founder, UUID.randomUUID(), body), 400, null, body);
        }
        expect(change(founder, null, "{\"minimumXaf\":1000}"), 400, null, "no Idempotency-Key");
        assertEquals(0, count("SELECT COUNT(*) FROM platform_setting WHERE gate_hash=?"), "nothing refused is stored");
        for (int edge : List.of(500, 10_000)) {
            clock.advance(1);
            assertMinimum(json(expect(change(founder, UUID.randomUUID(), "{\"minimumXaf\":" + edge + "}"), 200, null)), edge, clock.instant());
        }
        assertEquals(1, count("SELECT COUNT(*) FROM platform_setting WHERE gate_hash=?"), "one row for the setting");
        assertEquals(2, count("SELECT COUNT(*) FROM platform_setting_change WHERE gate_hash=?"), "every change is kept");
    }

    // ---- Helpers ----

    private void assertMinimum(JsonNode view, int xaf, Instant at) {
        assertEquals(FIELDS, Set.copyOf(view.propertyNames()), "exactly six fields");
        assertEquals(xaf, view.get("minimumXaf").asInt());
        assertEquals(at, Instant.parse(view.get("updatedAt").asString()));
        assertEquals("Fondateur", view.get("updatedBy").asString(), "a post, never an address");
    }

    private <B extends AbstractMockHttpServletRequestBuilder<B>> B as(Staff who, B builder) {
        return builder.header("Authorization", "Bearer " + new String(who.person.token)).header("X-Waka-Client-Instance", client)
                .header(ADMIN_HEADER, new String(who.adminToken));
    }
    private MockHttpServletRequestBuilder change(Staff who, UUID key, String body) {
        MockHttpServletRequestBuilder builder = put(ROUTE).contentType(MediaType.APPLICATION_JSON).content(body);
        if (key != null) builder.header("Idempotency-Key", key.toString());
        return as(who, builder);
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
    private long count(String query) {
        Long value = jdbc.queryForObject(query, Long.class, gate);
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
            return new Staff(person, grant.token());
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
    private static LocalDateTime sql(Instant at) { return LocalDateTime.ofInstant(at, ZoneOffset.UTC); }
    private static String required(String key) {
        String value = System.getenv(key);
        if (value == null || value.isBlank()) throw new IllegalStateException("LOCAL_TEST_CONFIGURATION_REQUIRED");
        return value;
    }
    private static final class Mailbox implements EmailSender {
        private final List<Message> sent = new ArrayList<>();
        /** The e-mail service refuses every message while this is set. */
        volatile boolean failing;
        @Override public synchronized void send(Message message) {
            if (failing) throw new IllegalStateException("EMAIL_SERVICE_UNAVAILABLE");
            sent.add(message);
        }
        synchronized int size() { return sent.size(); }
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
