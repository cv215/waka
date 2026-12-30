package com.waka.identity.admin;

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
import com.waka.mobility.incident.DisputeWindow;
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
 * K49 on real MySQL (opt-in), through the HTTP route (founder, 6 December 2026: « on va passer à 1 h minimum et 4 h
 * maximum », « Réglable de 1 à 4 h »), and the founder's summary of the payment disputes waiting more than 24 hours
 * (« Alertes, puis toi »). Security points 1, 5, 7, 8 and 14: the super administrator only (HABILITATIONS, never a
 * chief nor the deputy), the range checked on the server after the rights, a repeated request done once, the summary
 * outside the e-mail budget and at most once an hour, the audit journal. Random keys give each run its own namespace;
 * e-mails are captured in memory; synthetic people only.
 */
@EnabledIfEnvironmentVariable(named = "WAKA_VERIFY_MYSQL", matches = "true")
class DisputeWindowMySqlVerificationTest {
    private record Person(char[] token, UUID account) { }
    private record Staff(Person person, char[] adminToken) { }
    private static final Pattern CODE = Pattern.compile("(?m)^([0-9]{6})$");
    private static final String FOUNDER = "fondateur.ouimoon@exemple.cm", PAUL = "paul.etoa@exemple.cm";
    private static final String AMINA = "amina.nkoulou@exemple.cm", CHRISTIAN = "christian.ndzana@exemple.cm";
    private static final String BRUNO = "bruno.mbarga@exemple.cm";
    private static final char[] PASSWORD = "Soleil de Kribi 7".toCharArray();
    private static final AdminPolicy POLICY = new AdminPolicy(Duration.ofMinutes(30), Duration.ofHours(2), 5,
            Duration.ofMinutes(2), Duration.ofMinutes(5));
    private static final String ROUTE = "/api/v1/admin/settings/payment-dispute-window", ADMIN_HEADER = "X-Waka-Admin-Session";
    private static final Set<String> WINDOW = Set.of("hours", "minHours", "maxHours", "updatedAt", "updatedBy");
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

    /**
     * Points 1 and 8: only HABILITATIONS reads and changes the window, never the chief of marketing nor the deputy, whatever
     * value they send. The founder reads exactly five fields; a change is kept with its author's post, audited once, and
     * the same Idempotency-Key is the same change (another value with it is refused).
     */
    @Test void onlyTheSettingsAccessReadsAndChangesTheWindowAndARequestSentTwiceIsOneChange() throws Exception {
        Staff founder = staff(signUp(FOUNDER));
        team.invite(founder.person.token, client, founder.adminToken, PAUL, StaffPost.MARKETING, CHEF);
        team.invite(founder.person.token, client, founder.adminToken, AMINA, StaffPost.SUPPLEANT, CHEF);
        Staff paul = staff(signUp(PAUL)), amina = staff(signUp(AMINA));
        expect(as(paul, get(ROUTE)), 403, "ACTION_NOT_ALLOWED");
        expect(change(paul, UUID.randomUUID(), "{\"hours\":2}"), 403, "ACTION_NOT_ALLOWED");
        expect(change(paul, UUID.randomUUID(), "{\"hours\":9}"), 403, "ACTION_NOT_ALLOWED", "the rights before the range");
        assertEquals(0, count("SELECT COUNT(*) FROM platform_setting WHERE gate_hash=?"), "a refused change writes nothing");
        assertEquals(0, count("SELECT COUNT(*) FROM platform_setting_change WHERE gate_hash=?"));

        // The founder reads the default: 4 hours, never changed.
        MvcResult first = expect(as(founder, get(ROUTE)), 200, null);
        assertTrue(first.getResponse().getHeader("Cache-Control").contains("no-store"));
        JsonNode window = json(first);
        assertEquals(WINDOW, Set.copyOf(window.propertyNames()), "exactly five fields");
        assertEquals(List.of(4, 1, 4), List.of(window.get("hours").asInt(), window.get("minHours").asInt(), window.get("maxHours").asInt()));
        assertTrue(window.get("hours").isIntegralNumber());
        assertTrue(window.get("updatedAt").isNull());
        assertTrue(window.get("updatedBy").isNull());

        // He sets 2 hours: the answer is the window as GET gives it, with his post, never his address.
        clock.advance(5);
        UUID key = UUID.randomUUID();
        MvcResult changed = expect(change(founder, key, "{\"hours\":2}"), 200, null);
        assertTrue(changed.getResponse().getHeader("Cache-Control").contains("no-store"));
        assertWindow(json(changed), 2, clock.instant());
        assertWindow(json(expect(as(founder, get(ROUTE)), 200, null)), 2, clock.instant());
        assertEquals(2, DisputeWindow.hours(jdbc, gate));
        Instant at = clock.instant();

        // Sent again with the same key: the same change, once; another value with that key is refused.
        clock.advance(5);
        assertWindow(json(expect(change(founder, key, "{\"hours\":2}"), 200, null)), 2, at);
        expect(change(founder, key, "{\"hours\":3}"), 409, "IDEMPOTENCY_KEY_REUSED");
        assertEquals(2, DisputeWindow.hours(jdbc, gate));
        assertEquals(1, count("SELECT COUNT(*) FROM platform_setting_change WHERE gate_hash=?"));
        expect(as(amina, get(ROUTE)), 200, null, "the deputy has the settings (K106)");
        assertEquals(List.of("PLATFORM_SETTING_CHANGED|" + founder.person.account + "|HABILITATIONS|PAYMENT_DISPUTE_WINDOW_2H"),
                jdbc.queryForList("SELECT CONCAT(event_type,'|',actor_ref,'|',actor_scope,'|',reason_code) FROM audit_event WHERE id>? "
                        + "AND event_type='PLATFORM_SETTING_CHANGED' AND object_ref=? AND actor_ref=?", String.class, auditStart,
                        DisputeWindow.SETTING, founder.person.account.toString()), "audited once");
        // K106: the deputy changes it too, under her own access; still refused to the others.
        assertEquals("Suppléant", json(expect(change(amina, UUID.randomUUID(), "{\"hours\":3}"), 200, null)).get("updatedBy").asString());
        assertEquals(1, jdbc.queryForObject("SELECT COUNT(*) FROM audit_event WHERE id>? AND actor_ref=? AND actor_scope='SETTINGS' AND reason_code='PAYMENT_DISPUTE_WINDOW_3H'",
                Integer.class, auditStart, amina.person.account.toString()));
        expect(as(paul, get(ROUTE)), 403, "ACTION_NOT_ALLOWED");
    }

    /** Point 5: a whole number from 1 to 4 (422 otherwise), exactly one field and an Idempotency-Key (400 otherwise). */
    @Test void theWindowIsAWholeNumberOfHoursFrom1To4AndNothingElse() throws Exception {
        Staff founder = staff(signUp(FOUNDER));
        for (String body : List.of("{\"hours\":0}", "{\"hours\":5}", "{\"hours\":-1}", "{\"hours\":2.5}", "{\"hours\":2.0}", "{\"hours\":1e0}",
                "{\"hours\":\"2\"}", "{\"hours\":true}", "{\"hours\":null}", "{\"hours\":99999999999999999999}", "{\"hours\":4294967298}")) {
            expect(change(founder, UUID.randomUUID(), body), 422, "WINDOW_OUT_OF_RANGE", body);
        }
        for (String body : List.of("{\"hours\":2,\"reason\":\"x\"}", "{}", "{\"hours\":2,\"hours\":3}", "[2]", "{\"hours\":[2]}",
                "{\"hours\":{\"value\":2}}", "", "{\"hours\":2", "{\"hours\":2} {}", "2")) {
            expect(change(founder, UUID.randomUUID(), body), 400, null, body);
        }
        expect(change(founder, null, "{\"hours\":2}"), 400, null, "no Idempotency-Key");
        assertEquals(0, count("SELECT COUNT(*) FROM platform_setting WHERE gate_hash=?"), "nothing refused is stored");
        assertEquals(0, count("SELECT COUNT(*) FROM platform_setting_change WHERE gate_hash=?"));

        assertWindow(json(expect(change(founder, UUID.randomUUID(), "{\"hours\":1}"), 200, null)), 1, clock.instant());
        clock.advance(1);
        assertWindow(json(expect(change(founder, UUID.randomUUID(), "{\"hours\":4}"), 200, null)), 4, clock.instant());
        assertEquals(2, count("SELECT COUNT(*) FROM platform_setting_change WHERE gate_hash=?"));
        assertEquals(1, count("SELECT COUNT(*) FROM platform_setting WHERE gate_hash=?"), "one row for the setting");
    }

    /**
     * « Alertes, puis toi »: each super administrator receives at most one summary an hour, a count only, outside the
     * e-mail budget and audited. A dispute counts when created 24 hours ago or more and still open or contested; one
     * decided, a younger one and another kind of report do not. A restart sends nothing more within the hour.
     */
    @Test void theFounderIsToldAtMostOnceAnHourHowManyPaymentDisputesWaitMoreThan24Hours() throws Exception {
        Staff founder = staff(signUp(FOUNDER));
        team.invite(founder.person.token, client, founder.adminToken, PAUL, StaffPost.MARKETING, CHEF);
        staff(signUp(PAUL));
        Person christian = signUp(CHRISTIAN), bruno = signUp(BRUNO);
        UUID voyage = syntheticVoyage(bruno.account);
        Instant now = clock.instant();
        incident(seat(voyage, christian.account), christian.account, bruno.account, "payment", "open", now.minus(Duration.ofHours(25)));
        UUID boundary = incident(seat(voyage, christian.account), christian.account, bruno.account, "payment", "contested", now.minus(Duration.ofHours(24)));
        UUID younger = incident(seat(voyage, christian.account), christian.account, bruno.account, "payment", "open",
                now.minus(Duration.ofHours(24)).plusSeconds(1));
        incident(seat(voyage, christian.account), christian.account, bruno.account, "payment", "decided", now.minus(Duration.ofHours(30)));
        incident(seat(voyage, christian.account), christian.account, bruno.account, "safety", "open", now.minus(Duration.ofHours(30)));
        var usage = budget.usage();
        int before = mailbox.size();

        assertEquals(new PaymentDisputeWatch.Check(2, true), watch.check());
        var sent = mailbox.since(before);
        assertEquals(1, sent.size(), "the founder only: the chief of marketing is not a super administrator");
        assertEquals(FOUNDER, sent.getFirst().to());
        assertEquals("Contestations de paiement en attente", sent.getFirst().subject());
        assertEquals("2 contestations de paiement attendent une décision depuis plus de 24 h." + WHERE, sent.getFirst().text(),
                "a count only: no name, amount, place or reference");
        assertEquals(List.of("PAYMENT_DISPUTES_OVERDUE_TOLD|HABILITATIONS|payment_dispute|OVERDUE_2"), summaries());
        assertEquals(List.of(usage.usedHour(), usage.usedDay()), List.of(budget.usage().usedHour(), budget.usage().usedDay()),
                "outside the e-mail budget");

        // Within the hour nothing more, even after a restart; an hour after the last one, again.
        assertEquals(new PaymentDisputeWatch.Check(2, false), watch.check());
        clock.advance(3599);
        // By then the younger one has waited 24 hours too: three are counted, still nothing is sent.
        assertEquals(new PaymentDisputeWatch.Check(3, false), new PaymentDisputeWatch(admin, emails, clock).check(), "a restart within the hour");
        assertEquals(1, mailbox.since(before).size());
        assertEquals(1, summaries().size());
        clock.advance(1);
        // An hour after the summary, the contested one was decided meanwhile: two are left, the younger among them.
        jdbc.update("UPDATE incident SET state='decided' WHERE gate_hash=? AND id=?", gate, boundary.toString());
        assertEquals(new PaymentDisputeWatch.Check(2, true), watch.check());
        assertEquals(2, mailbox.since(before).size());
        // Another hour, the younger one decided too: one is left, said in the singular.
        jdbc.update("UPDATE incident SET state='decided' WHERE gate_hash=? AND id=?", gate, younger.toString());
        clock.advance(3600);
        assertEquals(new PaymentDisputeWatch.Check(1, true), watch.check());
        assertEquals("1 contestation de paiement attend une décision depuis plus de 24 h." + WHERE, mailbox.since(before).getLast().text());
        assertEquals(List.of("PAYMENT_DISPUTES_OVERDUE_TOLD|HABILITATIONS|payment_dispute|OVERDUE_2",
                "PAYMENT_DISPUTES_OVERDUE_TOLD|HABILITATIONS|payment_dispute|OVERDUE_2",
                "PAYMENT_DISPUTES_OVERDUE_TOLD|HABILITATIONS|payment_dispute|OVERDUE_1"), summaries());

        // Nothing waits any more: nothing is sent nor audited.
        jdbc.update("UPDATE incident SET state='decided' WHERE gate_hash=?", gate);
        clock.advance(3600);
        assertEquals(new PaymentDisputeWatch.Check(0, false), watch.check());
        assertEquals(3, mailbox.since(before).size());
        assertEquals(3, summaries().size());
    }

    /**
     * Review 7, L4: a summary that could not leave (the e-mail service refused it) does not spend the hour. It is audited
     * as not told, and the next check, 5 minutes later, sends it; then nothing more within the hour.
     */
    @Test void aSummaryThatCouldNotLeaveIsSentAtTheNextCheck() throws Exception {
        staff(signUp(FOUNDER));
        Person christian = signUp(CHRISTIAN), bruno = signUp(BRUNO);
        UUID voyage = syntheticVoyage(bruno.account);
        incident(seat(voyage, christian.account), christian.account, bruno.account, "payment", "open", clock.instant().minus(Duration.ofHours(25)));
        int before = mailbox.size();
        mailbox.failing = true;
        assertEquals(new PaymentDisputeWatch.Check(1, false), watch.check(), "refused by the e-mail service");
        assertEquals(0, mailbox.since(before).size());
        assertEquals(List.of("PAYMENT_DISPUTES_OVERDUE_NOT_TOLD|HABILITATIONS|payment_dispute|OVERDUE_1"), summaries());

        mailbox.failing = false;
        clock.advance(300);
        assertEquals(new PaymentDisputeWatch.Check(1, true), watch.check(), "the next check, 5 minutes later");
        assertEquals(1, mailbox.since(before).size());
        assertEquals(FOUNDER, mailbox.since(before).getFirst().to());
        clock.advance(300);
        assertEquals(new PaymentDisputeWatch.Check(1, false), watch.check(), "then one an hour");
        assertEquals(1, mailbox.since(before).size());
        assertEquals(List.of("PAYMENT_DISPUTES_OVERDUE_NOT_TOLD|HABILITATIONS|payment_dispute|OVERDUE_1",
                "PAYMENT_DISPUTES_OVERDUE_TOLD|HABILITATIONS|payment_dispute|OVERDUE_1"), summaries());
    }

    // ---- Helpers ----

    private void assertWindow(JsonNode window, int hours, Instant at) {
        assertEquals(WINDOW, Set.copyOf(window.propertyNames()), "exactly five fields");
        assertEquals(List.of(hours, 1, 4), List.of(window.get("hours").asInt(), window.get("minHours").asInt(), window.get("maxHours").asInt()));
        String updatedAt = window.get("updatedAt").asString();
        assertTrue(updatedAt.endsWith("Z"), updatedAt);
        assertEquals(at, Instant.parse(updatedAt));
        assertEquals("Fondateur", window.get("updatedBy").asString());
        assertFalse(window.get("updatedBy").asString().contains("@"));
    }
    private List<String> summaries() {
        return jdbc.queryForList("SELECT CONCAT(event_type,'|',actor_scope,'|',object_type,'|',reason_code) FROM audit_event WHERE id>? "
                + "AND event_type LIKE 'PAYMENT_DISPUTES_OVERDUE%' AND actor_ref IS NULL ORDER BY id", String.class, auditStart);
    }
    /** A published voyage in synthetic data (its driver file is never read by the services under test). */
    private UUID syntheticVoyage(UUID driver) {
        UUID application = UUID.randomUUID(), voyage = UUID.randomUUID();
        var now = sql(clock.instant());
        jdbc.update("INSERT INTO driver_application (gate_hash,id,account_id,requested_category,state,open_marker,version,key_id,vehicle_cipher,created_at,updated_at,submitted_at) "
                + "VALUES (?,?,?,'taxi','approved',1,3,'cle-1',?,?,?,?)", gate, application.toString(), driver.toString(), new byte[32], now, now, now);
        jdbc.update("INSERT INTO voyage (gate_hash,id,driver_account_id,application_id,category,seats,state,departure_at,request_mac,payload_mac,created_at) "
                + "VALUES (?,?,?,?,'taxi',4,'published',?,?,?,?)", gate, voyage.toString(), driver.toString(), application.toString(),
                now.plusDays(1), voyage.toString().replace("-", "").repeat(2), "b".repeat(64), now);
        return voyage;
    }
    private UUID seat(UUID voyage, UUID passenger) {
        UUID id = UUID.randomUUID();
        var now = sql(clock.instant());
        jdbc.update("INSERT INTO voyage_reservation (gate_hash,id,voyage_id,client_account_id,from_index,to_index,seats,seat_price_xaf,total_xaf,state,"
                + "request_mac,payload_mac,created_at,hold_expires_at) VALUES (?,?,?,?,0,1,1,5000,5000,'confirmed',?,?,?,?)", gate, id.toString(),
                voyage.toString(), passenger.toString(), id.toString().replace("-", "").repeat(2), "c".repeat(64), now, now.plusMinutes(3));
        return id;
    }
    /** Test data: an incident reported by the passenger of a seat, in the given state since {@code created}. */
    private UUID incident(UUID seat, UUID passenger, UUID driver, String category, String state, Instant created) {
        UUID id = UUID.randomUUID();
        jdbc.update("INSERT INTO incident (gate_hash,id,reservation_kind,voyage_reservation_id,ride_reservation_id,reporter_account_id,reporter_role,"
                + "client_account_id,driver_account_id,category,state,open_marker,version,request_mac,payload_mac,created_at,updated_at) "
                + "VALUES (?,?,'voyage',?,NULL,?,'client',?,?,?,?,1,1,?,?,?,?)", gate, id.toString(), seat.toString(), passenger.toString(),
                passenger.toString(), driver.toString(), category, state, id.toString().replace("-", "").repeat(2), "d".repeat(64), sql(created), sql(created));
        return id;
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
