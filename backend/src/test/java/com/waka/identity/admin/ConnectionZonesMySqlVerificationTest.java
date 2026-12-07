package com.waka.identity.admin;

import com.waka.geo.GeoPoint;
import com.waka.identity.otp.OtpCrypto;
import com.waka.identity.otp.OtpPolicy;
import com.waka.identity.otp.PersistentOtpService;
import com.waka.identity.otp.PersistedOtpProofVerifier;
import com.waka.identity.otp.SmsGateway;
import com.waka.identity.otp.SmsMessage;
import com.waka.identity.session.PersistentSessionService;
import com.waka.identity.session.SessionCrypto;
import com.waka.identity.session.SessionException;
import com.waka.identity.session.SessionGrant;
import com.waka.identity.session.SessionPolicy;
import java.io.ByteArrayOutputStream;
import java.math.BigDecimal;
import java.security.SecureRandom;
import java.time.Clock;
import java.time.Duration;
import java.time.Instant;
import java.time.ZoneId;
import java.time.ZoneOffset;
import java.util.ArrayList;
import java.util.Arrays;
import java.util.List;
import java.util.Map;
import java.util.Set;
import java.util.UUID;
import java.util.concurrent.atomic.AtomicReference;
import org.junit.jupiter.api.AfterEach;
import org.junit.jupiter.api.BeforeEach;
import org.junit.jupiter.api.Test;
import org.junit.jupiter.api.condition.EnabledIfEnvironmentVariable;
import org.springframework.jdbc.core.JdbcTemplate;
import org.springframework.jdbc.datasource.DataSourceTransactionManager;
import org.springframework.jdbc.datasource.DriverManagerDataSource;

import static org.junit.jupiter.api.Assertions.*;

/**
 * Real opt-in MySQL/V60: connections by town (founder, 7 December 2026). Security points 1 and 8 (a function of its own,
 * given by the super administrator only), 2 (the phone writes its own town only), 5 (a town not in the list refused),
 * 7 (one write per 10 minutes, four at once write once, a person counted once a day), 14 (counts only, each reading in
 * the journal, the counts by day tied to nobody) and the 30-day erasure.
 */
@EnabledIfEnvironmentVariable(named = "WAKA_VERIFY_MYSQL", matches = "true")
class ConnectionZonesMySqlVerificationTest {
    private record Login(char[] token, UUID account) { }
    private JdbcTemplate jdbc;
    private byte[][] keys;
    private MutableClock clock;
    private CapturingGateway gateway;
    private PersistentOtpService otp;
    private PersistentSessionService sessions;
    private PersistentAdminService admin;
    private ConnectionZones zones;
    private String gate, otpGate;
    private final String client = UUID.randomUUID().toString();
    private int phones = 10;

    @BeforeEach void prepare() {
        String url = required("WAKA_DB_URL");
        if (!url.startsWith("jdbc:mysql://127.0.0.1:3306/waka_test?")
                || !url.contains("sslMode=VERIFY_CA") || url.contains("user=") || url.contains("password=")) {
            throw new IllegalStateException("LOCAL_TEST_DATABASE_REQUIRED");
        }
        DriverManagerDataSource source = new DriverManagerDataSource();
        source.setUrl(url); source.setUsername(required("WAKA_DB_USER")); source.setPassword(required("WAKA_DB_PASSWORD"));
        jdbc = new JdbcTemplate(source); jdbc.setQueryTimeout(10);
        var manager = new DataSourceTransactionManager(source);
        SecureRandom random = new SecureRandom();
        keys = new byte[5][32];
        for (byte[] key : keys) random.nextBytes(key);
        OtpCrypto otpCrypto = new OtpCrypto(keys[0], keys[1], random);
        clock = new MutableClock(); gateway = new CapturingGateway();
        otp = new PersistentOtpService(jdbc, manager, otpCrypto, new OtpPolicy(100), gateway, clock);
        sessions = new PersistentSessionService(jdbc, manager, new PersistedOtpProofVerifier(jdbc, otpCrypto, clock),
                new SessionCrypto(keys[2], random), new SessionPolicy(Duration.ofHours(24), Duration.ofHours(2)), clock);
        gate = sessions.identityGateHash();
        admin = new PersistentAdminService(sessions, jdbc, manager, new AdminCrypto(keys[3], keys[4], "test-key", random),
                new AdminPolicy(Duration.ofSeconds(900), Duration.ofSeconds(3600), 5, Duration.ofSeconds(120), Duration.ofSeconds(300)), clock);
        zones = new ConnectionZones(sessions, admin);
    }

    @AfterEach void cleanOnlyRandomNamespacesAndRespectForeignKeys() {
        try {
            if (jdbc != null && gate != null) {
                jdbc.update("DELETE FROM audit_event WHERE correlation_ref IN (SELECT id FROM admin_session WHERE gate_hash=?)", gate);
                jdbc.update("DELETE FROM audit_event WHERE actor_ref IN (SELECT id FROM identity_account WHERE gate_hash=?)", gate);
                for (String table : List.of("connection_city", "connection_city_day", "driver_application", "admin_session", "admin_totp", "admin_grant", "identity_session",
                        "identity_account", "identity_session_gate")) {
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

    @Test void thePhoneSendsItsTownOnlyOnceEveryTenMinutesAndIsCountedOnceADay() {
        Login paul = login();
        assertTrue(zones.report(paul.token, client, "YAOUNDE"));
        assertEquals(List.of("YAOUNDE", "gps"), town(paul));
        assertFalse(zones.report(paul.token, client, "YAOUNDE"), "the same town a minute later writes nothing");
        clock.advance(60);
        assertFalse(zones.report(paul.token, client, "DOUALA"), "another town waits the 10 minutes too");
        assertEquals(List.of("YAOUNDE", "gps"), town(paul));
        clock.advance(Duration.ofMinutes(10).toSeconds());
        assertTrue(zones.report(paul.token, client, "YAOUNDE"), "written again after 10 minutes");
        assertEquals(Map.of("YAOUNDE/passenger", 1), days(), "one person, counted once in the day");
        clock.advance(Duration.ofMinutes(11).toSeconds());
        assertTrue(zones.report(paul.token, client, "DOUALA"));
        assertEquals(Map.of("YAOUNDE/passenger", 1), days(), "review of 7 December: once a day, in the first town of the day");
        clock.advance(Duration.ofMinutes(11).toSeconds());
        assertTrue(zones.report(paul.token, client, "YAOUNDE"));
        assertEquals(Map.of("YAOUNDE/passenger", 1), days(), "going back and forth never swells the counts");
        clock.advance(Duration.ofDays(1).toSeconds());
        // A day later the test session has lapsed (2 hours idle): the same write as the phone's, for the same account.
        assertTrue(ConnectionZones.write(jdbc, gate, paul.account.toString(), "DOUALA", "gps", clock.instant()));
        assertEquals(Map.of("YAOUNDE/passenger", 1, "DOUALA/passenger", 1), days(), "the next day counts again, in that day's town");
        assertThrows(IllegalArgumentException.class, () -> zones.report(paul.token, client, "PARIS"), "a town not in the list is refused");
        assertThrows(IllegalArgumentException.class, () -> zones.report(paul.token, client, CameroonCities.UNKNOWN));
        assertEquals(SessionException.Code.INVALID_SESSION, assertThrows(SessionException.class,
                () -> zones.report("x".repeat(43).toCharArray(), client, "YAOUNDE")).code());
        assertEquals(1, rows(), "one row per account, its latest town");
        assertEquals(0, jdbc.queryForObject("SELECT COUNT(*) FROM information_schema.columns WHERE table_schema=DATABASE() "
                + "AND table_name='connection_city_day' AND column_name LIKE '%account%'", Integer.class), "the counts by day name nobody");
    }

    @Test void aDriverIsCountedBlueAndTwoReportsAtOnceCountOnce() throws Exception {
        Login henri = login();
        approvedDriver(henri);
        var pool = java.util.concurrent.Executors.newFixedThreadPool(4);
        try {
            var go = new java.util.concurrent.CountDownLatch(1);
            List<java.util.concurrent.Future<Boolean>> results = new ArrayList<>();
            for (int i = 0; i < 4; i++) results.add(pool.submit(() -> { go.await(); return zones.report(henri.token, client, "DOUALA"); }));
            go.countDown();
            int written = 0;
            for (var result : results) {
                try { if (result.get(30, java.util.concurrent.TimeUnit.SECONDS)) written++; }
                catch (java.util.concurrent.ExecutionException lost) {
                    // A lost lock under load is the database's answer (503); the phone tries again at the next opening.
                    if (!(lost.getCause() instanceof SessionException refused && refused.code() == SessionException.Code.SERVICE_UNAVAILABLE)
                            && !(lost.getCause() instanceof org.springframework.dao.PessimisticLockingFailureException)) throw lost;
                }
            }
            assertEquals(1, written, "four reports at once write once");
        } finally { pool.shutdownNow(); }
        assertEquals(Map.of("DOUALA/driver", 1), days(), "an approved driver is counted as a driver, once");
    }

    @Test void aRideGivesTheTownOnlyWithoutTheGpsOfTheLast30Days() {
        Login odile = login();
        GeoPoint akwa = new GeoPoint(new BigDecimal("4.0511"), new BigDecimal("9.7085"));
        ConnectionZones.fromRide(jdbc, gate, odile.account.toString(), akwa, clock.instant());
        assertEquals(List.of("DOUALA", "ride"), town(odile), "refused GPS: the ride gives the town");
        clock.advance(Duration.ofMinutes(1).toSeconds());
        zones.report(odile.token, client, "YAOUNDE");
        ConnectionZones.fromRide(jdbc, gate, odile.account.toString(), akwa, clock.instant());
        assertEquals(List.of("YAOUNDE", "gps"), town(odile), "the phone's town is never replaced by a ride");
        clock.advance(Duration.ofDays(31).toSeconds());
        ConnectionZones.fromRide(jdbc, gate, odile.account.toString(), akwa, clock.instant());
        assertEquals(List.of("DOUALA", "ride"), town(odile), "a month later the ride counts again");
        ConnectionZones.fromRide(jdbc, gate, odile.account.toString(), new GeoPoint(new BigDecimal("48.85"), new BigDecimal("2.35")), clock.instant());
        assertEquals(List.of("DOUALA", "ride"), town(odile), "a point outside Cameroon is ignored");
        ConnectionZones.fromRide(jdbc, gate, odile.account.toString(), new GeoPoint(new BigDecimal("4.5"), new BigDecimal("12.5")), clock.instant());
        assertEquals(List.of(CameroonCities.OTHER, "ride"), town(odile), "between towns: elsewhere in Cameroon");
    }

    @Test void countsOnlyUnderTheirOwnFunctionEachReadingInTheJournal() {
        Login founder = login();
        // Three passengers and a driver in Yaoundé, one in Kumbo, one elsewhere, one without any town.
        List<Login> people = new ArrayList<>();
        for (int i = 0; i < 7; i++) people.add(login());
        for (int i = 0; i < 3; i++) zones.report(people.get(i).token, client, "YAOUNDE");
        approvedDriver(people.get(3));
        zones.report(people.get(3).token, client, "YAOUNDE");
        zones.report(people.get(4).token, client, "KUMBO");
        zones.report(people.get(5).token, client, CameroonCities.OTHER);
        // Opened after the logins: an administrative session ends after 15 minutes without use.
        char[] founderAdmin = adminSession(founder, Set.of(AdminFunction.HABILITATIONS));

        var view = zones.view(founder.token, client, founderAdmin);
        assertEquals(30, view.days());
        assertEquals(List.of(new ConnectionZones.CityCount("YAOUNDE", "Yaoundé", 3.848, 11.502, 1, 3),
                new ConnectionZones.CityCount("KUMBO", "Kumbo", 6.2, 10.667, 0, 1)), view.cities(),
                "the busiest first; a small town is shown too, with its exact count");
        assertEquals(new ConnectionZones.Count(0, 1), view.elsewhere());
        assertEquals(new ConnectionZones.Count(0, 2), view.unknown(), "the founder and the one person without a town");
        assertEquals(new ConnectionZones.Count(1, 7), view.total());
        assertEquals(1, journal(founder), "each reading is in the journal");
        assertEquals(AdminException.Code.RATE_LIMITED, assertThrows(AdminException.class,
                () -> zones.view(founder.token, client, founderAdmin)).code(), "one reading every 5 seconds per session");
        assertEquals(1, journal(founder), "a refused reading is written nowhere");
        clock.advance(5);
        zones.view(founder.token, client, founderAdmin);
        assertEquals(2, journal(founder));

        // An account being closed is not counted (the cache is renewed after 60 seconds).
        jdbc.update("UPDATE identity_account SET status='CLOSING',deletion_due_at=NOW(6) WHERE gate_hash=? AND id=?", gate, people.get(0).account.toString());
        clock.advance(5);
        assertEquals(3L, zones.view(founder.token, client, founderAdmin).cities().getFirst().passengers(), "the same counts for 60 seconds");
        clock.advance(61);
        assertEquals(2L, zones.view(founder.token, client, founderAdmin).cities().getFirst().passengers());
        jdbc.update("UPDATE identity_account SET status='ACTIVE',deletion_due_at=NULL WHERE gate_hash=? AND id=?", gate, people.get(0).account.toString());

        // The statistics do not open it: its own function, given by the super administrator only.
        Login marie = people.get(6);
        jdbc.update("INSERT INTO admin_grant (gate_hash,id,account_id,admin_function,granted_at,granted_by,reason_code) VALUES (?,?,?,?,NOW(6),'TEST','TEST')",
                gate, UUID.randomUUID().toString(), marie.account.toString(), "STATISTICS");
        char[] marieAdmin = openSession(marie);
        assertEquals(AdminException.Code.NOT_AUTHORIZED, assertThrows(AdminException.class,
                () -> zones.view(marie.token, client, marieAdmin)).code());
        for (StaffPost post : StaffPost.values()) {
            for (StaffPost.Level level : StaffPost.Level.values()) {
                if (post.accepts(level)) assertFalse(post.functions(level).contains(AdminFunction.CONNECTION_ZONES), post + " " + level);
            }
        }
        assertEquals(AdminException.Code.INVALID_ADMIN_SESSION, assertThrows(AdminException.class,
                () -> zones.view(marie.token, client, founderAdmin)).code(), "another person's administrative session");
    }

    @Test void aTownGoes30DaysAfterItWasLastSeenTheAnonymousCountsStay() {
        Login paul = login();
        zones.report(paul.token, client, "YAOUNDE");
        clock.advance(Duration.ofDays(29).toSeconds());
        assertEquals(0, zones.sweep(clock.instant(), 100));
        clock.advance(Duration.ofDays(1).toSeconds() + 1);
        assertEquals(1, zones.sweep(clock.instant(), 100));
        assertEquals(0, rows());
        assertEquals(Map.of("YAOUNDE/passenger", 1), days(), "kept for ever: tied to nobody");
    }

    private List<Object> town(Login person) {
        Map<String, Object> row = jdbc.queryForMap("SELECT city_code,source FROM connection_city WHERE gate_hash=? AND account_id=?",
                gate, person.account.toString());
        return List.of(row.get("city_code"), row.get("source"));
    }
    private int rows() {
        return jdbc.queryForObject("SELECT COUNT(*) FROM connection_city WHERE gate_hash=?", Integer.class, gate);
    }
    /** The anonymous counts, summed over the days: « town/kind » to people. */
    private Map<String, Integer> days() {
        Map<String, Integer> out = new java.util.HashMap<>();
        jdbc.query("SELECT city_code,kind,SUM(people) FROM connection_city_day WHERE gate_hash=? GROUP BY city_code,kind",
                rs -> { out.put(rs.getString(1) + "/" + rs.getString(2), rs.getInt(3)); }, gate);
        return out;
    }
    private void approvedDriver(Login person) {
        java.time.LocalDateTime now = java.time.LocalDateTime.ofInstant(clock.instant(), ZoneOffset.UTC);
        jdbc.update("INSERT INTO driver_application (gate_hash,id,account_id,requested_category,state,open_marker,serving_marker,replaces_id,version,key_id,"
                + "vehicle_cipher,created_at,updated_at,submitted_at) VALUES (?,?,?,'taxi','approved',NULL,1,NULL,3,'cle-locale',?,?,?,?)",
                gate, UUID.randomUUID().toString(), person.account.toString(), new byte[32], now, now, now);
    }
    private int journal(Login agent) {
        return jdbc.queryForObject("SELECT COUNT(*) FROM audit_event WHERE event_type='CONNECTION_ZONES_READ' AND actor_ref=? "
                + "AND correlation_ref IN (SELECT id FROM admin_session WHERE gate_hash=?)", Integer.class, agent.account.toString(), gate);
    }
    private char[] adminSession(Login agent, Set<AdminFunction> functions) {
        admin.bootstrapFounder(agent.account, functions);
        return openSession(agent);
    }
    private char[] openSession(Login agent) {
        byte[] secret = decode(admin.enroll(agent.token, client).secret());
        admin.confirmEnrollment(agent.token, client, Totp.code(secret, Totp.step(clock.instant()), Totp.DIGITS));
        clock.advance(30);
        try (var grant = admin.open(agent.token, client, Totp.code(secret, Totp.step(clock.instant()), Totp.DIGITS))) {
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
    /** Three minutes apart: one client asks for at most 5 codes in 15 minutes (OtpPolicy). */
    private Login login() {
        clock.advance(181);
        String phone = "+2376" + String.format("%08d", phones++);
        var challenge = otp.request(client, UUID.randomUUID(), phone);
        otpGate = jdbc.queryForObject("SELECT global_gate FROM otp_challenge WHERE id=?", String.class, challenge.id().toString());
        char[] code = gateway.code.clone();
        PersistentOtpService.Proof proof;
        try { proof = otp.verify(challenge.id(), client, UUID.randomUUID(), code); }
        finally { Arrays.fill(code, '\0'); }
        try (SessionGrant grant = sessions.open(proof, client, phone)) { return new Login(grant.token(), grant.accountId()); }
    }
    private static String required(String key) {
        String value = System.getenv(key);
        if (value == null || value.isBlank()) throw new IllegalStateException("LOCAL_TEST_CONFIGURATION_REQUIRED");
        return value;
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
