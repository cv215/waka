package com.waka.identity.admin;

import com.waka.identity.api.AdminActivityNotificationsController;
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
 * Founder, 13 December 2026, on real MySQL (opt-in), through the HTTP routes: how many activity notifications a day and
 * when (« 5 notifications minimum par jour »), and their counts by kind. Security points 1, 5, 7, 8 and 14: the setting
 * for the super administrator only (HABILITATIONS), the counts for those who see the statistics, the bounds checked on
 * the server after the rights, a repeated request done once, each change in the journal, counts without any person.
 * Random keys give each run its own namespace; synthetic people only.
 */
@EnabledIfEnvironmentVariable(named = "WAKA_VERIFY_MYSQL", matches = "true")
class ActivityNotificationsAdminMySqlVerificationTest {
    private record Person(char[] token, UUID account) { }
    private record Staff(Person person, char[] adminToken) { }
    private static final Pattern CODE = Pattern.compile("(?m)^([0-9]{6})$");
    private static final String FOUNDER = "fondateur.ouimoon@exemple.cm", PAUL = "paul.etoa@exemple.cm";
    private static final String AMINA = "amina.nkoulou@exemple.cm", CHRISTIAN = "christian.ndzana@exemple.cm";
    private static final char[] PASSWORD = "Soleil de Kribi 7".toCharArray();
    private static final AdminPolicy POLICY = new AdminPolicy(Duration.ofMinutes(30), Duration.ofHours(2), 5,
            Duration.ofMinutes(2), Duration.ofMinutes(5));
    private static final String ROUTE = "/api/v1/admin/settings/activity-notifications", METRICS = "/api/v1/admin/statistics/activity-notifications";
    private static final String ADMIN_HEADER = "X-Waka-Admin-Session";
    private static final Set<String> FIELDS = Set.of("perDay", "startHour", "endHour", "weeklyRidesMin", "maxPerDay", "earliestHour",
            "latestHour", "updatedAt", "updatedBy");
    private static final JsonMapper JSON = new JsonMapper();
    private final String client = UUID.randomUUID().toString();
    private JdbcTemplate jdbc;
    private MutableClock clock;
    private Mailbox mailbox;
    private EmailAccounts emails;
    private PersistentAdminService admin;
    private AdminTeam team;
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
            emails = new EmailAccounts(sessions, new ProfileCrypto(vaultEnc, vaultMac, "email-local", random),
                    new PasswordHasher(1_000, random), mailbox, EmailAccounts.Policy.standard(), random);
            admin = new PersistentAdminService(sessions, jdbc, manager, new AdminCrypto(adminEnc, adminMac, "cle-locale", random), POLICY, clock,
                    FOUNDER);
            team = new AdminTeam(admin, mailbox);
            var beans = new DefaultListableBeanFactory();
            beans.registerSingleton("activity", new ActivityNotificationsAdmin(admin, team));
            mvc = MockMvcBuilders.standaloneSetup(new AdminActivityNotificationsController(beans.getBeanProvider(ActivityNotificationsAdmin.class)))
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
                jdbc.update("DELETE FROM audit_event WHERE id>? AND event_type='ACTIVITY_NOTIFICATIONS_CHANGED'", auditStart);
                for (String table : List.of("activity_notification_sent", "activity_notification_optout", "activity_optout_day", "activity_notification_setting_change",
                        "activity_notification_setting", "admin_staff_post", "admin_invitation", "admin_session", "admin_totp", "admin_grant",
                        "identity_email_code", "identity_password_failure", "identity_session_recovery", "identity_session", "identity_account",
                        "identity_google_token_use", "identity_session_gate")) {
                    jdbc.update("DELETE FROM " + table + " WHERE gate_hash=?", gate);
                }
            }
        } finally {
            for (byte[] key : new byte[][] { adminEnc, adminMac }) if (key != null) Arrays.fill(key, (byte) 0);
        }
    }

    /**
     * Points 1 and 8: only HABILITATIONS reads and changes the setting, never the chief of marketing nor the deputy,
     * whatever they send. A change is kept with its author's post, audited once, and the same Idempotency-Key is the same
     * change. Without a session: 401.
     */
    @Test void onlyTheSuperAdministratorReadsAndChangesTheSettingAndARequestSentTwiceIsOneChange() throws Exception {
        Staff founder = staff(signUp(FOUNDER));
        team.invite(founder.person.token, client, founder.adminToken, PAUL, StaffPost.MARKETING, CHEF);
        team.invite(founder.person.token, client, founder.adminToken, AMINA, StaffPost.SUPPLEANT, CHEF);
        Staff paul = staff(signUp(PAUL)), amina = staff(signUp(AMINA));
        expect(get(ROUTE), 401, null, "no session");
        expect(change(null, UUID.randomUUID(), body(3, 9, 19, 50)), 401, null, "no session");
        for (Staff member : List.of(paul)) {
            expect(as(member, get(ROUTE)), 403, "ACTION_NOT_ALLOWED");
            expect(change(member, UUID.randomUUID(), body(10, 7, 21, 1)), 403, "ACTION_NOT_ALLOWED");
            expect(change(member, UUID.randomUUID(), body(99, 3, 23, 0)), 403, "ACTION_NOT_ALLOWED", "the rights before the range");
        }
        assertEquals(0, count("SELECT COUNT(*) FROM activity_notification_setting WHERE gate_hash=?"), "a refused change writes nothing");
        expect(as(amina, get(ROUTE)), 200, null, "the deputy has the settings (K106)");

        JsonNode first = json(expect(as(founder, get(ROUTE)), 200, null));
        assertEquals(FIELDS, Set.copyOf(first.propertyNames()));
        assertEquals(List.of(5, 8, 20, 100, 10, 7, 21), ints(first), "the founder's minimum by default: five a day, 8:00 to 20:00");
        assertTrue(first.get("updatedAt").isNull() && first.get("updatedBy").isNull());

        clock.advance(5);
        UUID key = UUID.randomUUID();
        MvcResult changed = expect(change(founder, key, body(3, 9, 19, 50)), 200, null);
        assertTrue(changed.getResponse().getHeader("Cache-Control").contains("no-store"));
        JsonNode view = json(changed);
        assertEquals(List.of(3, 9, 19, 50, 10, 7, 21), ints(view));
        assertEquals(clock.instant(), Instant.parse(view.get("updatedAt").asString()));
        assertEquals("Fondateur", view.get("updatedBy").asString(), "his post, never his address");
        assertEquals(List.of(3, 9, 19, 50, 10, 7, 21), ints(json(expect(as(founder, get(ROUTE)), 200, null))));

        clock.advance(5);
        assertEquals(List.of(3, 9, 19, 50, 10, 7, 21), ints(json(expect(change(founder, key, body(3, 9, 19, 50)), 200, null))));
        expect(change(founder, key, body(4, 9, 19, 50)), 409, "IDEMPOTENCY_KEY_REUSED");
        assertEquals(1, count("SELECT COUNT(*) FROM activity_notification_setting_change WHERE gate_hash=?"));
        assertEquals(List.of("ACTIVITY_NOTIFICATIONS_CHANGED|" + founder.person.account + "|HABILITATIONS|PER_DAY_3_HOURS_9_19_RIDES_50"),
                jdbc.queryForList("SELECT CONCAT(event_type,'|',actor_ref,'|',actor_scope,'|',reason_code) FROM audit_event WHERE id>? "
                        + "AND event_type='ACTIVITY_NOTIFICATIONS_CHANGED' AND actor_ref=?", String.class, auditStart, founder.person.account.toString()),
                "audited once");
        expect(as(paul, get(ROUTE)), 403, "ACTION_NOT_ALLOWED");
    }

    /** Point 5: whole numbers in their bounds (422 otherwise, never at night), exactly four fields and a key (400 otherwise). */
    @Test void wholeNumbersInTheirBoundsNeverAtNightAndNothingElse() throws Exception {
        Staff founder = staff(signUp(FOUNDER));
        for (String body : List.of(body(11, 8, 20, 100), body(-1, 8, 20, 100), body(5, 6, 20, 100), body(5, 8, 22, 100), body(5, 12, 13, 100),
                body(5, 20, 21, 100), body(5, 8, 20, 0), body(5, 8, 20, 1_000_001), "{\"perDay\":2.5,\"startHour\":8,\"endHour\":20,\"weeklyRidesMin\":100}",
                "{\"perDay\":\"5\",\"startHour\":8,\"endHour\":20,\"weeklyRidesMin\":100}", "{\"perDay\":null,\"startHour\":8,\"endHour\":20,\"weeklyRidesMin\":100}",
                "{\"perDay\":true,\"startHour\":8,\"endHour\":20,\"weeklyRidesMin\":100}",
                "{\"perDay\":99999999999999999999,\"startHour\":8,\"endHour\":20,\"weeklyRidesMin\":100}")) {
            expect(change(founder, UUID.randomUUID(), body), 422, "SETTING_OUT_OF_RANGE", body);
        }
        for (String body : List.of("{\"perDay\":5,\"startHour\":8,\"endHour\":20}", "{}", "[5]", "", "{\"perDay\":5,\"perDay\":6,\"startHour\":8,\"endHour\":20,\"weeklyRidesMin\":100}",
                "{\"perDay\":5,\"startHour\":8,\"endHour\":20,\"weeklyRidesMin\":100,\"accountId\":\"x\"}", "{\"perDay\":[5],\"startHour\":8,\"endHour\":20,\"weeklyRidesMin\":100}",
                body(5, 8, 20, 100) + " {}", "{\"perDay\":5,\"startHour\":8,\"endHour\":20,\"weeklyRidesMin\":100,\"x\":\"" + "y".repeat(600) + "\"}")) {
            int status = mvc.perform(change(founder, UUID.randomUUID(), body)).andReturn().getResponse().getStatus();
            assertTrue(status == 400 || status == 413, body + " : " + status);
        }
        expect(change(founder, null, body(5, 8, 20, 100)), 400, null, "no Idempotency-Key");
        assertEquals(0, count("SELECT COUNT(*) FROM activity_notification_setting WHERE gate_hash=?"), "nothing refused is stored");
        assertEquals(List.of(0, 7, 21, 1, 10, 7, 21), ints(json(expect(change(founder, UUID.randomUUID(), body(0, 7, 21, 1)), 200, null))),
                "zero stops them; the widest hours allowed");
        clock.advance(1);
        assertEquals(List.of(10, 19, 21, 1_000_000, 10, 7, 21), ints(json(expect(change(founder, UUID.randomUUID(), body(10, 19, 21, 1_000_000)), 200, null))));
        assertEquals(1, count("SELECT COUNT(*) FROM activity_notification_setting WHERE gate_hash=?"), "one row for the setting");
    }

    /** The counts by kind, over 7 and 30 days, for those who see the statistics: numbers only, never a person. */
    @Test void theCountsByKindForTheStatisticsAndNeverAPerson() throws Exception {
        Staff founder = staff(signUp(FOUNDER));
        team.invite(founder.person.token, client, founder.adminToken, PAUL, StaffPost.MARKETING, CHEF);
        team.invite(founder.person.token, client, founder.adminToken, CHRISTIAN, StaffPost.FINANCES, CHEF);
        Staff paul = staff(signUp(PAUL)), christian = staff(signUp(CHRISTIAN));
        String someone = founder.person.account.toString();
        Instant now = clock.instant();
        sent(someone, "ride_wish", "w1", now.minus(Duration.ofDays(1)), true);
        sent(someone, "ride_wish", "w2", now.minus(Duration.ofDays(2)), false);
        sent(someone, "drivers_nearby", "near", now.minus(Duration.ofDays(3)), true);
        sent(someone, "voyage_seats", "seats", now.minus(Duration.ofDays(10)), false);
        jdbc.update("INSERT INTO activity_notification_sent (gate_hash,id,account_id,slot_day,slot_index,kind,variant,state,created_at) VALUES (?,?,?,?,?,?,?,?,?)",
                gate, UUID.randomUUID().toString(), someone, LocalDate.of(2026, 12, 3), 4, "first_ride", "first", "failed", sql(now.minus(Duration.ofDays(1))));
        optout("ride_wish", now.minus(Duration.ofDays(1)));
        optout("none", now.minus(Duration.ofDays(20)));

        expect(get(METRICS), 401, null, "no session");
        expect(as(christian, get(METRICS)), 403, "ACTION_NOT_ALLOWED");
        for (Staff reader : List.of(founder, paul)) {
            JsonNode metrics = json(expect(as(reader, get(METRICS)), 200, null));
            assertEquals(Set.of("lastSevenDays", "lastThirtyDays", "countedAt"), Set.copyOf(metrics.propertyNames()));
            assertEquals(List.of("first_ride|0|0|0", "voyage_seats|0|0|0", "drivers_nearby|1|1|0", "city_moment|0|0|0", "weekly_rides|0|0|0",
                    "ride_wish|2|1|1", "none|0|0|0"), rowsOf(metrics.get("lastSevenDays")), "a failed one is not « sent »");
            assertEquals(List.of("first_ride|0|0|0", "voyage_seats|1|0|0", "drivers_nearby|1|1|0", "city_moment|0|0|0", "weekly_rides|0|0|0",
                    "ride_wish|2|1|1", "none|0|0|1"), rowsOf(metrics.get("lastThirtyDays")));
            assertFalse(metrics.toString().contains(someone), "never an account");
        }
    }

    // ---- Helpers ----

    private void sent(String account, String kind, String variant, Instant at, boolean opened) {
        jdbc.update("INSERT INTO activity_notification_sent (gate_hash,id,account_id,slot_day,slot_index,kind,variant,state,created_at,opened_at) "
                + "VALUES (?,?,?,?,?,?,?,'sent',?,?)", gate, UUID.randomUUID().toString(), account, LocalDate.ofInstant(at, ZoneOffset.UTC),
                (int) (at.getEpochSecond() % 10), kind, variant, sql(at), opened ? sql(at.plusSeconds(600)) : null);
    }
    private void optout(String kind, Instant at) {
        jdbc.update("INSERT INTO activity_notification_optout (gate_hash,id,kind,cause,created_at) VALUES (?,?,?,'switch',?)", gate,
                UUID.randomUUID().toString(), kind, sql(at));
    }
    private static List<String> rowsOf(JsonNode list) {
        List<String> out = new ArrayList<>();
        for (JsonNode row : list) {
            assertEquals(Set.of("kind", "sent", "opened", "turnedOff"), Set.copyOf(row.propertyNames()));
            out.add(row.get("kind").asString() + "|" + row.get("sent").asInt() + "|" + row.get("opened").asInt() + "|" + row.get("turnedOff").asInt());
        }
        return out;
    }
    private static List<Integer> ints(JsonNode view) {
        List<Integer> out = new ArrayList<>();
        for (String field : List.of("perDay", "startHour", "endHour", "weeklyRidesMin", "maxPerDay", "earliestHour", "latestHour")) {
            assertTrue(view.get(field).isIntegralNumber(), field);
            out.add(view.get(field).asInt());
        }
        return out;
    }
    private static String body(long perDay, long startHour, long endHour, long weeklyRidesMin) {
        return "{\"perDay\":" + perDay + ",\"startHour\":" + startHour + ",\"endHour\":" + endHour + ",\"weeklyRidesMin\":" + weeklyRidesMin + "}";
    }
    private <B extends AbstractMockHttpServletRequestBuilder<B>> B as(Staff who, B builder) {
        return builder.header("Authorization", "Bearer " + new String(who.person.token)).header("X-Waka-Client-Instance", client)
                .header(ADMIN_HEADER, new String(who.adminToken));
    }
    private MockHttpServletRequestBuilder change(Staff who, UUID key, String body) {
        MockHttpServletRequestBuilder builder = put(ROUTE).contentType(MediaType.APPLICATION_JSON).content(body);
        if (key != null) builder.header("Idempotency-Key", key.toString());
        return who == null ? builder : as(who, builder);
    }
    private MvcResult expect(RequestBuilder request, int status, String code) throws Exception { return expect(request, status, code, null); }
    private MvcResult expect(RequestBuilder request, int status, String code, String why) throws Exception {
        MvcResult result = mvc.perform(request).andReturn();
        assertEquals(status, result.getResponse().getStatus(), () -> (why == null ? "" : why + ": ") + text(result));
        if (code != null) assertEquals(code, json(result).get("code").asString(), why);
        return result;
    }
    private static String text(MvcResult result) {
        try { return result.getResponse().getContentAsString(StandardCharsets.UTF_8); }
        catch (IOException e) { throw new IllegalStateException(e); }
    }
    private static JsonNode json(MvcResult result) { return JSON.readTree(text(result)); }
    private long count(String query) {
        Long value = jdbc.queryForObject(query, Long.class, gate);
        return value == null ? 0 : value;
    }
    private Person signUp(String email) {
        UUID signup = emails.startSignup(email, PASSWORD, client);
        try (SessionGrant grant = emails.confirmSignup(signup, mailbox.code(), client)) { return new Person(grant.token().clone(), grant.accountId()); }
    }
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
        @Override public synchronized void send(Message message) { sent.add(message); }
        synchronized char[] code() {
            var matcher = CODE.matcher(sent.getLast().text());
            if (!matcher.find()) throw new AssertionError("NO_CODE_IN_LAST_EMAIL");
            return matcher.group(1).toCharArray();
        }
    }
    private static final class MutableClock extends Clock {
        private final AtomicReference<Instant> time = new AtomicReference<>(Instant.parse("2026-12-14T09:00:00Z"));
        @Override public ZoneId getZone() { return ZoneOffset.UTC; }
        @Override public Clock withZone(ZoneId zone) { if (!ZoneOffset.UTC.equals(zone)) throw new IllegalArgumentException(); return this; }
        @Override public Instant instant() { return time.get(); }
        void advance(long seconds) { time.updateAndGet(value -> value.plusSeconds(seconds)); }
    }
}
