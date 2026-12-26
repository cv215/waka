package com.waka.identity.admin;

import com.waka.identity.api.AdminCitiesController;
import com.waka.identity.api.AdminStatisticsController;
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
import java.util.Map;
import java.util.Set;
import java.util.UUID;
import java.util.concurrent.atomic.AtomicInteger;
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
 * E6 on real MySQL (opt-in), through the HTTP route: the statistics of the marketing and advertising posts. Counts per
 * calendar day of Douala (UTC+1), each row placed on its own day, the edges of the period, and nothing but numbers and
 * dates in the answer. Random keys give each run its own namespace; synthetic people and rows only.
 */
@EnabledIfEnvironmentVariable(named = "WAKA_VERIFY_MYSQL", matches = "true")
class AdminStatisticsMySqlVerificationTest {
    private record Person(char[] token, UUID account) { }
    private record Staff(Person person, byte[] secret, char[] adminToken) { }
    private static final Pattern CODE = Pattern.compile("(?m)^([0-9]{6})$");
    private static final Pattern IDENTIFIER = Pattern.compile("[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-");
    private static final String FOUNDER = "fondateur.ouimoon@gmail.com", PAUL = "paul.etoa@gmail.com", AMINA = "amina.nkoulou@yahoo.fr";
    private static final String CHRISTIAN = "christian.ndzana@gmail.com", BRUNO = "bruno.mbarga@gmail.com";
    private static final char[] PASSWORD = "Soleil de Kribi 7".toCharArray();
    private static final AdminPolicy POLICY = new AdminPolicy(Duration.ofMinutes(30), Duration.ofHours(2), 5,
            Duration.ofMinutes(2), Duration.ofMinutes(5));
    private static final String ROUTE = "/api/v1/admin/statistics", ADMIN_HEADER = "X-Waka-Admin-Session";
    private static final Instant LONG_AGO = Instant.parse("2026-08-01T10:00:00Z");
    private static final Set<String> TOP = Set.of("days", "from", "to", "totals", "series", "maps", "baselines");
    private static final Set<String> TOTALS = Set.of("newAccounts", "newDriverApplications", "approvedDrivers", "ridesFinished",
            "voyageSeatsBoarded", "activeClients", "referralLinks", "offersUsed", "ridesCancelled", "ridesClientAbsent");
    private static final String RESET = "/api/v1/admin/statistics/baselines";
    private static final Set<String> DAY = Set.of("day", "newAccounts", "ridesFinished", "voyageSeatsBoarded", "activeClients");
    private static final JsonMapper JSON = new JsonMapper();
    private final String client = UUID.randomUUID().toString();
    private JdbcTemplate jdbc;
    private CountingJdbc counting;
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
        counting = new CountingJdbc(source);
        jdbc = counting; jdbc.setQueryTimeout(5);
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
                for (String table : List.of("admin_statistics_baseline", "promotion_use", "promotion", "referral_link", "admission_decision", "voyage_reservation", "voyage_stop", "voyage",
                        "ride_message", "ride_reservation", "ride_search", "quote", "driver_application", "admin_staff_post", "admin_invitation", "admin_session",
                        "admin_totp", "admin_grant", "identity_email_code", "identity_password_failure", "identity_session_recovery",
                        "identity_session", "filing_city", "connection_city", "connection_city_day", "identity_account", "identity_google_token_use", "identity_session_gate")) {
                    jdbc.update("DELETE FROM " + table + " WHERE gate_hash=?", gate);
                }
            }
        } finally {
            for (byte[] key : new byte[][] { adminEnc, adminMac }) if (key != null) Arrays.fill(key, (byte) 0);
        }
    }

    @Test void eachRowCountsOnItsDoualaDayAndTheAnswerHoldsOnlyNumbersAndDates() throws Exception {
        Staff founder = staff(signUp(FOUNDER));
        team.invite(founder.person.token, client, founder.adminToken, BRUNO, StaffPost.MARKETING, MEMBRE);
        Staff bruno = staff(signUp(BRUNO));
        // The team itself opened its accounts long ago.
        jdbc.update("UPDATE identity_account SET created_at=? WHERE gate_hash=?", sql(LONG_AGO), gate);
        MockMvc mvc = mvc();

        JsonNode empty = statistics(mvc, bruno, 7);
        assertEquals("2026-11-28", empty.get("from").asString()); assertEquals("2026-12-04", empty.get("to").asString());
        for (String total : TOTALS) assertEquals(0, empty.get("totals").get(total).asLong(), total);
        assertEquals(7, empty.get("series").size());
        for (JsonNode day : empty.get("series")) for (String measure : DAY) if (!"day".equals(measure)) assertEquals(0, day.get(measure).asLong());

        // Clients. A2 opened at 23:30 UTC on 27 November: 00:30 on the 28th in Douala, the first day of the week.
        UUID a1 = person("aline.mballa@gmail.com", "2026-11-26T12:00:00Z"), a2 = person("joseph.owona@gmail.com", "2026-11-27T23:30:00Z");
        UUID a3 = person("mireille.ateba@yahoo.fr", "2026-11-27T22:30:00Z"), a4 = person("serge.nkodo@gmail.com", "2026-12-01T23:30:00Z");
        UUID a5 = person("nadia.bella@gmail.com", "2026-12-04T08:00:00Z");
        UUID d1 = person("herve.manga@gmail.com", LONG_AGO.toString()), d2 = person("rose.edzoa@gmail.com", LONG_AGO.toString());
        UUID d3 = person("alain.tchoua@gmail.com", LONG_AGO.toString()), d4 = person("ines.kotto@gmail.com", LONG_AGO.toString());
        UUID d5 = person("luc.abega@gmail.com", LONG_AGO.toString()), d6 = person("carole.eyenga@gmail.com", LONG_AGO.toString());

        // City rides: only finished ones, on the day they ended in Douala.
        UUID r1 = ride(a2, d1, "finished", "2026-11-29T10:00:00Z");
        ride(a2, d1, "finished", "2026-12-01T23:30:00Z");
        ride(a3, d2, "finished", "2026-12-01T23:30:00Z");
        UUID r4 = ride(a4, d1, "cancelled_by_client", "2026-12-02T10:00:00Z");
        UUID r5 = ride(a1, d2, "finished", "2026-11-20T10:00:00Z");
        ride(a5, d1, "finished", "2026-11-27T22:30:00Z");

        // Driver files: a category change of a driver already approved is not a new driver.
        UUID da1 = application(d1, "approved", null, 1, null, "2026-12-03T10:00:00Z");
        decision(da1, "approve", "2026-12-03T15:00:00Z", founder.person.account);
        application(d2, "submitted", 1, null, null, "2026-11-30T10:00:00Z");
        application(d3, "draft", 1, null, null, null);
        UUID da4 = application(d4, "replaced", null, null, null, "2026-06-01T10:00:00Z");
        decision(da4, "approve", "2026-06-02T10:00:00Z", founder.person.account);
        UUID da4change = application(d4, "approved", null, 1, da4, "2026-12-01T10:00:00Z");
        decision(da4change, "approve", "2026-12-01T15:00:00Z", founder.person.account);
        UUID da5 = application(d5, "refused", null, null, null, "2026-11-29T10:00:00Z");
        decision(da5, "refuse", "2026-11-30T10:00:00Z", founder.person.account);
        UUID da6 = application(d6, "approved", null, 1, null, "2026-11-20T10:00:00Z");
        decision(da6, "approve", "2026-11-21T10:00:00Z", founder.person.account);

        // Voyage seats: the seats of the passengers who boarded.
        UUID v1 = voyage(d1, da1, "2026-12-02T07:00:00Z"), v2 = voyage(d1, da1, "2026-11-10T07:00:00Z");
        seat(v1, a4, 3, "boarded", "2026-12-02T08:00:00Z");
        seat(v1, a2, 1, "boarded", "2026-12-02T09:00:00Z");
        seat(v2, a5, 1, "confirmed", null);
        seat(v2, a1, 2, "boarded", "2026-11-10T08:00:00Z");

        referral(a2, a1, "2026-12-01T10:00:00Z");
        referral(a3, a1, "2026-11-20T10:00:00Z");
        UUID promotion = promotion(founder.person.account);
        offer(r1, promotion, a2, "used", "2026-11-29T10:00:00Z");
        offer(r4, promotion, a4, "released", "2026-12-02T10:00:00Z");
        offer(UUID.randomUUID(), promotion, a5, "reserved", "2026-12-03T10:00:00Z");
        offer(r5, promotion, a1, "used", "2026-11-20T10:00:00Z");

        // Cost audit (11 December 2026): paid Google calls counted on their Douala day, by kind; refusals apart.
        var mapsCalls = new MapsCalls(jdbc, gate, clock);
        for (var kind : List.of(com.waka.geo.MapsUsage.Kind.ROUTE_TIME, com.waka.geo.MapsUsage.Kind.ROUTE_TIME, com.waka.geo.MapsUsage.Kind.ROUTE_TIME,
                com.waka.geo.MapsUsage.Kind.ROUTE_QUOTE, com.waka.geo.MapsUsage.Kind.PLACE_SUGGEST, com.waka.geo.MapsUsage.Kind.PLACE_SUGGEST,
                com.waka.geo.MapsUsage.Kind.ROUTE_REFUSED)) mapsCalls.counted(kind);
        jdbc.update("INSERT INTO maps_usage (gate_hash,day,kind,calls) VALUES (?,'2026-11-01','route_time',5)", gate);
        assertEquals(3, jdbc.queryForObject("SELECT calls FROM maps_usage WHERE gate_hash=? AND day='2026-12-04' AND kind='route_time'",
                Integer.class, gate), "one row per day and kind, counted up");

        // Seven days: 28 November to 4 December in Douala, once the empty answer kept 60 seconds has expired.
        clock.advance(61);
        JsonNode week = statistics(mvc, bruno, 7);
        assertEquals(Map.of("placeSuggest", 2L, "placeDetails", 0L, "placeRefused", 0L, "routeQuote", 1L, "routeTime", 3L, "routePath", 0L,
                "routeRefused", 1L), JSON.convertValue(week.get("maps"), new tools.jackson.core.type.TypeReference<Map<String, Long>>() { }));
        assertEquals(Map.of("newAccounts", 3L, "newDriverApplications", 3L, "approvedDrivers", 1L, "ridesFinished", 3L,
                "voyageSeatsBoarded", 4L, "activeClients", 3L, "referralLinks", 1L, "offersUsed", 1L, "ridesCancelled", 1L,
                "ridesClientAbsent", 0L), totals(week));
        assertSeries(week, "2026-11-28", 7, Map.of(
                "2026-11-28", List.of(1L, 0L, 0L, 0L),
                "2026-11-29", List.of(0L, 1L, 0L, 1L),
                "2026-12-02", List.of(1L, 2L, 4L, 3L),
                "2026-12-04", List.of(1L, 0L, 0L, 0L)));

        // Thirty days: 5 November to 4 December.
        JsonNode month = statistics(mvc, bruno, 30);
        Map<String, Long> monthTotals = Map.of("newAccounts", 5L, "newDriverApplications", 4L, "approvedDrivers", 2L, "ridesFinished", 5L,
                "voyageSeatsBoarded", 6L, "activeClients", 5L, "referralLinks", 2L, "offersUsed", 2L, "ridesCancelled", 1L,
                "ridesClientAbsent", 0L);
        assertEquals(monthTotals, totals(month));
        assertSeries(month, "2026-11-05", 30, Map.of(
                "2026-11-10", List.of(0L, 0L, 2L, 1L),
                "2026-11-20", List.of(0L, 1L, 0L, 1L),
                "2026-11-26", List.of(1L, 0L, 0L, 0L),
                "2026-11-27", List.of(1L, 1L, 0L, 1L),
                "2026-11-28", List.of(1L, 0L, 0L, 0L),
                "2026-11-29", List.of(0L, 1L, 0L, 1L),
                "2026-12-02", List.of(1L, 2L, 4L, 3L),
                "2026-12-04", List.of(1L, 0L, 0L, 0L)));

        JsonNode quarter = statistics(mvc, founder, 90);
        assertEquals(monthTotals, totals(quarter));
        assertEquals("2026-09-06", quarter.get("from").asString());
        assertEquals(8, quarter.get("maps").get("routeTime").asLong(), "the older day counts in 90 days");
        assertEquals(3, month.get("maps").get("routeTime").asLong(), "but not in 30");
        assertEquals(90, quarter.get("series").size());

        // Nothing but counts and dates: no identifier, address, amount or place, whatever the period.
        List<String> ids = jdbc.queryForList("SELECT id FROM identity_account WHERE gate_hash=?", String.class, gate);
        for (int days : new int[] { 7, 30, 90 }) {
            String body = body(expect(mvc, as(bruno, get(ROUTE + "?days=" + days)), 200, null));
            assertFalse(IDENTIFIER.matcher(body).find(), "no identifier");
            assertFalse(body.contains("@"), "no address");
            for (String forbidden : List.of("xaf", "price", "amount", "point", "city", "name", "phone", "email")) {
                assertFalse(body.toLowerCase(java.util.Locale.ROOT).contains(forbidden), forbidden);
            }
            for (String id : ids) assertFalse(body.contains(id));
            JsonNode answer = JSON.readTree(body);
            assertEquals(TOP, Set.copyOf(answer.propertyNames()));
            assertEquals(TOTALS, Set.copyOf(answer.get("totals").propertyNames()));
            for (String total : TOTALS) assertTrue(answer.get("totals").get(total).isIntegralNumber(), total);
            for (JsonNode day : answer.get("series")) {
                assertEquals(DAY, Set.copyOf(day.propertyNames()));
                assertTrue(day.get("day").asString().matches("[0-9]{4}-[0-9]{2}-[0-9]{2}"));
                for (String measure : DAY) if (!"day".equals(measure)) assertTrue(day.get(measure).isIntegralNumber(), measure);
            }
        }
    }

    @Test void onlyTheHoldersOfStatisticsReadThemAndOnlyForSevenThirtyOrNinetyDays() throws Exception {
        Staff founder = staff(signUp(FOUNDER));
        team.invite(founder.person.token, client, founder.adminToken, PAUL, StaffPost.PUBLICITAIRE, MEMBRE);
        team.invite(founder.person.token, client, founder.adminToken, BRUNO, StaffPost.MARKETING, MEMBRE);
        team.invite(founder.person.token, client, founder.adminToken, CHRISTIAN, StaffPost.GRAPHISTE, MEMBRE);
        team.invite(founder.person.token, client, founder.adminToken, AMINA, StaffPost.DESIGNER, CHEF);
        Staff paul = staff(signUp(PAUL)), bruno = staff(signUp(BRUNO)), christian = staff(signUp(CHRISTIAN)), amina = staff(signUp(AMINA));
        MockMvc mvc = mvc();
        for (Staff allowed : List.of(founder, paul, bruno)) {
            MvcResult result = expect(mvc, as(allowed, get(ROUTE + "?days=30")), 200, null);
            assertEquals("no-store", result.getResponse().getHeader("Cache-Control"));
        }
        // Design and graphic posts hold MEDIA only, even as a chief.
        for (Staff refused : List.of(christian, amina)) expect(mvc, as(refused, get(ROUTE + "?days=7")), 403, "ACTION_NOT_ALLOWED");

        for (String query : List.of("", "?days=5", "?days=07", "?days=365", "?days=-7", "?days=7&days=7", "?days=7&scope=all", "?Days=7", "?days=")) {
            expect(mvc, as(bruno, get(ROUTE + query)), 400, "INVALID_REQUEST", query);
        }
        expect(mvc, as(bruno, get(ROUTE + "?days=7").content("{\"days\":90}")), 400, "INVALID_REQUEST", "a body");
        expect(mvc, get(ROUTE + "?days=7").header("Authorization", "Bearer " + new String(bruno.person.token))
                .header("X-Waka-Client-Instance", client), 401, null, "no administrative session");
    }

    /** Review L3: each period's answer is kept 60 seconds for every holder; the rights are still checked on every call. */
    @Test void theAnswerIsKeptSixtySecondsButTheRightsAreCheckedOnEveryCall() throws Exception {
        Staff founder = staff(signUp(FOUNDER));
        team.invite(founder.person.token, client, founder.adminToken, BRUNO, StaffPost.MARKETING, MEMBRE);
        team.invite(founder.person.token, client, founder.adminToken, CHRISTIAN, StaffPost.GRAPHISTE, MEMBRE);
        Staff bruno = staff(signUp(BRUNO)), christian = staff(signUp(CHRISTIAN));
        MockMvc mvc = mvc();
        int before = counting.offersQueries.get();

        JsonNode first = statistics(mvc, bruno, 7);
        assertEquals(before + 1, counting.offersQueries.get(), "computed once");
        person("nadia.bella@gmail.com", clock.instant().toString());

        // 59 seconds later, another holder gets the same answer, and no query runs for it.
        clock.advance(59);
        assertEquals(first, statistics(mvc, founder, 7));
        assertEquals(before + 1, counting.offersQueries.get(), "the kept answer, without a query");

        // Without STATISTICS, without the administrative session or with another query: refused, even with an answer kept.
        expect(mvc, as(christian, get(ROUTE + "?days=7")), 403, "ACTION_NOT_ALLOWED");
        expect(mvc, get(ROUTE + "?days=7").header("Authorization", "Bearer " + new String(bruno.person.token))
                .header("X-Waka-Client-Instance", client), 401, null, "no administrative session");
        expect(mvc, as(bruno, get(ROUTE + "?days=7&scope=all")), 400, "INVALID_REQUEST");
        assertEquals(before + 1, counting.offersQueries.get());

        // Another period is an answer of its own.
        statistics(mvc, bruno, 30);
        assertEquals(before + 2, counting.offersQueries.get());

        // Past 60 seconds the counts are read again: the new account appears.
        clock.advance(2);
        JsonNode later = statistics(mvc, bruno, 7);
        assertEquals(before + 3, counting.offersQueries.get());
        assertEquals(first.get("totals").get("newAccounts").asLong() + 1, later.get("totals").get("newAccounts").asLong());
    }

    /**
     * Founder, 6 December 2026: active clients city by city. A client is active with a finished city ride or a boarded
     * seat in the last 7, 30 or 90 days, counted in the city of departure; connected users (a session used in the last
     * 30 days) are placed in the city of their latest trip and split between drivers and clients. Numbers only.
     */
    @Test void activeClientsAndConnectedUsersAreCountedInTheCityOfDeparture() throws Exception {
        Staff founder = staff(signUp(FOUNDER));
        team.invite(founder.person.token, client, founder.adminToken, CHRISTIAN, StaffPost.DESIGNER, MEMBRE);
        Staff christian = staff(signUp(CHRISTIAN));
        UUID c1 = person("aline.mballa@gmail.com", LONG_AGO.toString()), c2 = person("joseph.owona@gmail.com", LONG_AGO.toString());
        UUID c3 = person("mireille.ateba@yahoo.fr", LONG_AGO.toString()), c4 = person("serge.nkodo@gmail.com", LONG_AGO.toString());
        UUID c5 = person("nadia.bella@gmail.com", LONG_AGO.toString()), c6 = person("pascal.essomba@gmail.com", LONG_AGO.toString());
        UUID d1 = person("herve.manga@gmail.com", LONG_AGO.toString());
        UUID file = application(d1, "approved", null, 1, null, "2026-11-01T10:00:00Z");

        cityRide(c1, d1, "finished", "2026-12-01T10:00:00Z", "YAOUNDE");   // 3 days ago
        cityRide(c2, d1, "finished", "2026-11-14T10:00:00Z", "YAOUNDE");   // 20 days ago
        cityRide(c3, d1, "finished", "2026-12-02T10:00:00Z", "YAOUNDE");   // 2 days ago
        cityRide(c4, d1, "cancelled_by_client", "2026-12-02T10:00:00Z", "YAOUNDE");
        cityRide(c6, d1, "finished", "2026-08-01T10:00:00Z", "YAOUNDE");   // 125 days ago: no longer active
        UUID toYaounde = voyage(d1, file, "2026-10-05T07:00:00Z");
        stop(toYaounde, 0, "Douala, Akwa", "2026-10-05T07:00:00Z");
        stop(toYaounde, 1, "Yaoundé (Mvan)", "2026-10-05T11:00:00Z");
        seat(toYaounde, c3, 1, "boarded", "2026-10-05T07:10:00Z");         // 60 days ago, from Douala
        UUID fromMfou = voyage(d1, file, "2026-11-29T07:00:00Z");
        stop(fromMfou, 0, "Mfou", "2026-11-29T07:00:00Z");
        stop(fromMfou, 1, "Douala", "2026-11-29T12:00:00Z");
        seat(fromMfou, c5, 1, "boarded", "2026-11-29T07:10:00Z");           // 5 days ago, from a town outside the list
        // Joseph has not opened the app for 40 days.
        // A session never seen before it was opened: it is moved back as a whole.
        jdbc.update("UPDATE identity_session SET created_at=?, last_seen_at=? WHERE gate_hash=? AND account_id=?",
                sql(clock.instant().minus(Duration.ofDays(41))), sql(clock.instant().minus(Duration.ofDays(40))), gate, c2.toString());

        MockMvc mvc = citiesMvc();
        JsonNode view = JSON.readTree(body(expect(mvc, as(founder, get(ROUTE + "/cities")), 200, null)));
        String text = view.toString();
        assertFalse(IDENTIFIER.matcher(text).find(), "no identifier");
        assertFalse(text.contains("Akwa") || text.contains("Mvan") || text.contains("Mfou") || text.contains("@"), "no stop's own text, no address");
        List<String> order = new ArrayList<>();
        view.get("cities").forEach(row -> order.add(row.get("city").asString()));
        assertEquals(List.of("YAOUNDE", "DOUALA", "AUTRE", "INCONNUE"), order, "the busiest first, the other and unknown towns last");
        // active 7, 30, 90; connected, of which drivers and clients.
        assertCity(view, "YAOUNDE", "Yaoundé", 2, 3, 3, 3, 1, 2);
        assertCity(view, "DOUALA", "Douala", 0, 0, 1, 0, 0, 0);
        assertCity(view, "AUTRE", "Autre ville", 1, 1, 1, 1, 0, 1);
        assertCity(view, "INCONNUE", "Ville non connue", 0, 0, 0, 4, 0, 4);
        JsonNode total = view.get("total");
        assertEquals(List.of(3L, 4L, 4L, 8L, 1L, 7L), List.of(total.get("active7").asLong(), total.get("active30").asLong(), total.get("active90").asLong(),
                total.get("connected").asLong(), total.get("connectedDrivers").asLong(), total.get("connectedClients").asLong()),
                "Mireille is active in two cities and counted once");

        // STATISTICS only: a designer is refused, and so is a person without an administrative session.
        expect(mvc, as(christian, get(ROUTE + "/cities")), 403, null);
        expect(mvc, get(ROUTE + "/cities").header("Authorization", "Bearer " + new String(founder.person.token))
                .header("X-Waka-Client-Instance", client), 401, null);
        expect(mvc, get(ROUTE + "/cities").header("Authorization", "Bearer " + new String(founder.person.token))
                .header("X-Waka-Client-Instance", client).header(ADMIN_HEADER, "z".repeat(43)), 401, null);
        expect(mvc, as(founder, get(ROUTE + "/cities")).queryParam("account", c1.toString()), 400, null);
    }

    /**
     * Founder, 13 December 2026: a reset counts a category again from now, without deleting anything, and the full
     * figures come back on restore. Only STATISTICS_RESET holders may do it, checked by the server; the founder gives it
     * member by member and a holder cannot hand it on (protocol point 8). Every change is in the journal.
     */
    @Test void aResetCountsFromNowWithoutDeletingAndOnlyTheChosenMembersMayDoIt() throws Exception {
        Staff founder = staff(signUp(FOUNDER));
        team.invite(founder.person.token, client, founder.adminToken, BRUNO, StaffPost.MARKETING, MEMBRE);
        team.invite(founder.person.token, client, founder.adminToken, PAUL, StaffPost.RH, CHEF);
        team.invite(founder.person.token, client, founder.adminToken, AMINA, StaffPost.MARKETING, CHEF);
        Staff bruno = staff(signUp(BRUNO)), paul = staff(signUp(PAUL)), amina = staff(signUp(AMINA));
        jdbc.update("UPDATE identity_account SET created_at=? WHERE gate_hash=?", sql(LONG_AGO), gate);
        UUID rider = person("aline.mballa@gmail.com", LONG_AGO.toString()), driver = person("herve.manga@gmail.com", LONG_AGO.toString());
        ride(rider, driver, "finished", "2026-12-03T10:00:00Z");
        ride(rider, driver, "cancelled_by_driver", "2026-12-03T11:00:00Z");
        ride(rider, driver, "client_absent", "2026-12-03T12:00:00Z");
        MockMvc mvc = statisticsAndResets();
        JsonNode before = statistics(mvc, bruno, 7);
        assertEquals(1, before.get("totals").get("ridesFinished").asLong());
        assertEquals(1, before.get("totals").get("ridesCancelled").asLong());
        assertEquals(1, before.get("totals").get("ridesClientAbsent").asLong());
        assertEquals(0, before.get("baselines").size());

        // Without the access: refused by the server, even to a chief of a statistics post or of the team (403), and
        // without the administrative session (401). Nothing is recorded.
        for (Staff refused : List.of(bruno, amina, paul)) expect(mvc, reset(refused, "RIDES", "reset"), 403, "ACTION_NOT_ALLOWED");
        expect(mvc, post(RESET).header("Authorization", "Bearer " + new String(bruno.person.token)).header("X-Waka-Client-Instance", client)
                .contentType("application/json").content("{\"category\":\"RIDES\",\"action\":\"reset\"}"), 401, null, "no administrative session");
        expect(mvc, post(RESET).contentType("application/json").content("{\"category\":\"RIDES\",\"action\":\"reset\"}"), 401, null, "no session");
        assertEquals(0, jdbc.queryForObject("SELECT COUNT(*) FROM admin_statistics_baseline WHERE gate_hash=?", Integer.class, gate));

        // No post carries it, and only the super administrator gives it: a team chief cannot.
        var refusal = assertThrows(AdminException.class, () -> admin.grant(paul.person.token, client, paul.adminToken, bruno.person.account,
                AdminFunction.STATISTICS_RESET, "NOUVELLE_MISSION"));
        assertEquals(AdminException.Code.NOT_AUTHORIZED, refusal.code());
        var grant = admin.grant(founder.person.token, client, founder.adminToken, bruno.person.account, AdminFunction.STATISTICS_RESET, "NOUVELLE_MISSION");

        // Bruno now holds it, but cannot pass it on (escalation), nor give it back to himself.
        refusal = assertThrows(AdminException.class, () -> admin.grant(bruno.person.token, client, bruno.adminToken, amina.person.account,
                AdminFunction.STATISTICS_RESET, "NOUVELLE_MISSION"));
        assertEquals(AdminException.Code.NOT_AUTHORIZED, refusal.code());
        // Nor reset the connection map, which he may not read.
        expect(mvc, reset(bruno, "CONNECTIONS", "reset"), 403, "ACTION_NOT_ALLOWED");
        // Strict input.
        for (String body : List.of("{\"category\":\"RIDE\",\"action\":\"reset\"}", "{\"category\":\"rides\",\"action\":\"reset\"}",
                "{\"category\":\"RIDES\",\"action\":\"delete\"}", "{\"category\":\"RIDES\"}",
                "{\"category\":\"RIDES\",\"action\":\"reset\",\"countFrom\":\"2020-01-01T00:00:00Z\"}",
                "{\"category\":\"RIDES' OR 1=1 --\",\"action\":\"reset\"}")) {
            expect(mvc, as(bruno, post(RESET).contentType("application/json").content(body)), 400, "INVALID_REQUEST", body);
        }

        clock.advance(5);
        JsonNode answer = JSON.readTree(body(expect(mvc, reset(bruno, "RIDES", "reset"), 200, null)));
        assertEquals("RIDES", answer.get("category").asString());
        assertEquals(clock.instant().toString(), answer.get("countFrom").asString());
        // A double click within 10 seconds changes nothing and is written once.
        clock.advance(3);
        assertEquals(answer, JSON.readTree(body(expect(mvc, reset(bruno, "RIDES", "reset"), 200, null))));

        // At once, without waiting for the 60 seconds kept: rides count from the reset; the rides are all still there.
        JsonNode after = statistics(mvc, founder, 7);
        assertEquals(0, after.get("totals").get("ridesFinished").asLong());
        assertEquals(0, after.get("totals").get("ridesCancelled").asLong());
        assertEquals(0, after.get("totals").get("ridesClientAbsent").asLong());
        assertEquals(0, after.get("totals").get("activeClients").asLong());
        assertEquals(before.get("totals").get("newAccounts"), after.get("totals").get("newAccounts"), "the other categories are untouched");
        assertEquals(1, after.get("baselines").size());
        assertEquals("RIDES", after.get("baselines").get(0).get("category").asString());
        assertEquals(3, jdbc.queryForObject("SELECT COUNT(*) FROM ride_reservation WHERE gate_hash=?", Integer.class, gate), "nothing deleted");
        clock.advance(20);
        ride(rider, driver, "finished", clock.instant().minusSeconds(5).toString());
        clock.advance(61);
        assertEquals(1, statistics(mvc, bruno, 7).get("totals").get("ridesFinished").asLong(), "a ride after the reset counts");

        // Restore: the full figures come back.
        JsonNode restored = JSON.readTree(body(expect(mvc, reset(bruno, "RIDES", "restore"), 200, null)));
        assertTrue(restored.get("countFrom").isNull());
        JsonNode full = statistics(mvc, bruno, 7);
        assertEquals(2, full.get("totals").get("ridesFinished").asLong());
        assertEquals(1, full.get("totals").get("ridesCancelled").asLong());
        assertEquals(0, full.get("baselines").size());
        expect(mvc, reset(bruno, "RIDES", "restore"), 200, null);

        // The journal: who, what, when; one reset (the double click is not written) and one restore.
        List<Map<String, Object>> events = jdbc.queryForList("SELECT event_type,actor_ref,object_ref,reason_code FROM audit_event "
                + "WHERE actor_ref=? AND event_type IN ('STATISTICS_RESET','STATISTICS_RESTORE') ORDER BY id", bruno.person.account.toString());
        assertEquals(List.of("STATISTICS_RESET", "STATISTICS_RESTORE"), events.stream().map(e -> e.get("event_type")).toList());
        for (var event : events) assertEquals("RIDES", event.get("object_ref"));

        // Withdrawn by the founder: refused at once.
        admin.revoke(founder.person.token, client, founder.adminToken, grant.grantId(), "FIN_DE_MISSION");
        expect(mvc, reset(bruno, "RIDES", "reset"), 403, "ACTION_NOT_ALLOWED");
        // The founder holds it himself, every category, the map included.
        for (String category : List.of("ACCOUNTS", "DRIVERS", "RIDES", "VOYAGES", "REFERRALS", "OFFERS", "MAPS", "CONNECTIONS")) {
            expect(mvc, reset(founder, category, "reset"), 200, null, category);
        }
        JsonNode cleared = statistics(mvc, founder, 7);
        for (String total : TOTALS) assertEquals(0, cleared.get("totals").get(total).asLong(), total);
        // The map's reset belongs to « Connexions par ville »: the dashboard lists its own seven, so its readers never see
        // (nor stumble on) the map's.
        assertEquals(7, cleared.get("baselines").size());
        for (JsonNode baseline : cleared.get("baselines")) assertNotEquals("CONNECTIONS", baseline.get("category").asString());
    }

    private RequestBuilder reset(Staff who, String category, String action) {
        return as(who, post(RESET).contentType("application/json").content("{\"category\":\"" + category + "\",\"action\":\"" + action + "\"}"));
    }
    private MockMvc statisticsAndResets() {
        var beans = new DefaultListableBeanFactory();
        beans.registerSingleton("statistics", new AdminStatistics(admin));
        beans.registerSingleton("baselines", new StatisticsBaselines(admin));
        return MockMvcBuilders.standaloneSetup(new AdminStatisticsController(beans.getBeanProvider(AdminStatistics.class)),
                        new com.waka.identity.api.StatisticsResetController(beans.getBeanProvider(StatisticsBaselines.class)))
                .setControllerAdvice(new ApiExceptionHandler()).addFilters(new RequestDiagnosticsFilter()).build();
    }

    private void assertCity(JsonNode view, String code, String label, long active7, long active30, long active90, long connected,
            long drivers, long clients) {
        for (JsonNode row : view.get("cities")) {
            if (!code.equals(row.get("city").asString())) continue;
            assertEquals(label, row.get("label").asString());
            assertEquals(List.of(active7, active30, active90, connected, drivers, clients), List.of(row.get("active7").asLong(),
                    row.get("active30").asLong(), row.get("active90").asLong(), row.get("connected").asLong(),
                    row.get("connectedDrivers").asLong(), row.get("connectedClients").asLong()), code);
            return;
        }
        fail("no row for " + code);
    }
    private UUID cityRide(UUID rider, UUID driver, String state, String ended, String city) {
        UUID ride = ride(rider, driver, state, ended);
        jdbc.update("UPDATE quote SET city_code=? WHERE gate_hash=? AND id=(SELECT s.quote_id FROM ride_search s JOIN ride_reservation r "
                + "ON r.gate_hash=s.gate_hash AND r.search_id=s.id WHERE r.gate_hash=? AND r.id=?)", city, gate, gate, ride.toString());
        return ride;
    }
    private void stop(UUID voyage, int index, String place, String planned) {
        jdbc.update("INSERT INTO voyage_stop (gate_hash,voyage_id,stop_index,place,planned_at) VALUES (?,?,?,?,?)", gate, voyage.toString(), index,
                place, sql(Instant.parse(planned)));
    }
    private MockMvc citiesMvc() {
        var beans = new DefaultListableBeanFactory();
        beans.registerSingleton("cities", new AdminActiveByCity(admin));
        return MockMvcBuilders.standaloneSetup(new AdminCitiesController(beans.getBeanProvider(AdminActiveByCity.class)))
                .setControllerAdvice(new ApiExceptionHandler()).addFilters(new RequestDiagnosticsFilter()).build();
    }

    // ---- Rows written as the services would, only the columns the statistics read matter ----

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
    private void decision(UUID application, String action, String decided, UUID agent) {
        jdbc.update("INSERT INTO admission_decision (gate_hash,id,application_id,examined_version,agent_account_id,admin_function,action,reason_code,"
                + "key_id,request_mac,payload_mac,decided_at) VALUES (?,?,?,3,?,'ADMISSION',?,?,'cle-locale',?,?,?)", gate, UUID.randomUUID().toString(),
                application.toString(), agent.toString(), action, "approve".equals(action) ? "DOSSIER_COMPLET" : "PIECE_ILLISIBLE", mac(), mac(),
                sql(Instant.parse(decided)));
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
    private void referral(UUID account, UUID referrer, String linked) {
        jdbc.update("INSERT INTO referral_link (gate_hash,account_id,referrer_account_id,linked_at,source) VALUES (?,?,?,?,'self_service')",
                gate, account.toString(), referrer.toString(), sql(Instant.parse(linked)));
    }
    private UUID promotion(UUID creator) {
        UUID id = UUID.randomUUID();
        LocalDateTime start = sql(Instant.parse("2026-11-01T00:00:00Z"));
        jdbc.update("INSERT INTO promotion (gate_hash,id,kind,code,label,discount_kind,discount_value,max_discount_xaf,rides_per_client,max_uses,"
                + "budget_xaf,spent_xaf,starts_at,ends_at,state,created_by,created_at,updated_at) VALUES (?,?,'first_rides',NULL,'Première course offerte',"
                + "'percent',50,1000,1,NULL,100000,0,?,?,'active',?,?,?)", gate, id.toString(), start, start.plusDays(60), creator.toString(), start, start);
        return id;
    }
    private void offer(UUID ride, UUID promotion, UUID rider, String state, String updated) {
        LocalDateTime at = sql(Instant.parse(updated));
        jdbc.update("INSERT INTO promotion_use (gate_hash,ride_id,promotion_id,account_id,discount_xaf,state,created_at,updated_at) VALUES (?,?,?,?,75,?,?,?)",
                gate, ride.toString(), promotion.toString(), rider.toString(), state, at.minusMinutes(30), at);
    }

    // ---- Helpers ----

    private JsonNode statistics(MockMvc mvc, Staff who, int days) throws Exception {
        JsonNode answer = JSON.readTree(body(expect(mvc, as(who, get(ROUTE + "?days=" + days)), 200, null)));
        assertEquals(days, answer.get("days").asInt());
        LocalDate from = LocalDate.parse(answer.get("from").asString()), to = LocalDate.parse(answer.get("to").asString());
        assertEquals(LocalDate.ofInstant(clock.instant(), ZoneId.of("Africa/Douala")), to, "today in Douala included");
        assertEquals(days - 1L, java.time.temporal.ChronoUnit.DAYS.between(from, to));
        return answer;
    }
    private static Map<String, Long> totals(JsonNode answer) {
        var totals = new java.util.TreeMap<String, Long>();
        answer.get("totals").properties().forEach(entry -> totals.put(entry.getKey(), entry.getValue().asLong()));
        return totals;
    }
    /** Every day of the period, oldest first; the days not listed are zero. Values: accounts, rides, seats, active clients. */
    private static void assertSeries(JsonNode answer, String from, int days, Map<String, List<Long>> expected) {
        JsonNode series = answer.get("series");
        assertEquals(days, series.size());
        LocalDate day = LocalDate.parse(from);
        long accounts = 0, rides = 0, seats = 0;
        for (JsonNode entry : series) {
            assertEquals(day.toString(), entry.get("day").asString());
            List<Long> values = List.of(entry.get("newAccounts").asLong(), entry.get("ridesFinished").asLong(),
                    entry.get("voyageSeatsBoarded").asLong(), entry.get("activeClients").asLong());
            assertEquals(expected.getOrDefault(day.toString(), List.of(0L, 0L, 0L, 0L)), values, day.toString());
            accounts += values.get(0); rides += values.get(1); seats += values.get(2);
            day = day.plusDays(1);
        }
        assertEquals(accounts, answer.get("totals").get("newAccounts").asLong());
        assertEquals(rides, answer.get("totals").get("ridesFinished").asLong());
        assertEquals(seats, answer.get("totals").get("voyageSeatsBoarded").asLong());
    }
    private MockMvc mvc() {
        var beans = new DefaultListableBeanFactory();
        beans.registerSingleton("statistics", new AdminStatistics(admin));
        return MockMvcBuilders.standaloneSetup(new AdminStatisticsController(beans.getBeanProvider(AdminStatistics.class)))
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
    /** Counts the query of the offers used, which every computed answer runs exactly once. */
    private static final class CountingJdbc extends JdbcTemplate {
        final AtomicInteger offersQueries = new AtomicInteger();
        CountingJdbc(DriverManagerDataSource source) { super(source); }
        @Override public <T> T queryForObject(String sql, Class<T> requiredType, Object... args) {
            if (sql.contains("FROM promotion_use")) offersQueries.incrementAndGet();
            return super.queryForObject(sql, requiredType, args);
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
