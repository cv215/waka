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
 * the journal, the counts by day tied to nobody). Blue, green and pink (« les innactifs en rose »): a trip in the last
 * 30 days or none; every registered account, and no time limit on its town (« enleve toute limite de temps »).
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
                for (String table : List.of("admin_statistics_baseline", "voyage_reservation", "voyage", "ride_message", "ride_reservation", "ride_search", "quote",
                        "filing_city", "connection_city", "connection_city_day", "driver_application", "admin_session", "admin_totp", "admin_grant", "identity_session",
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
        // Yaoundé: two passengers with a trip in the last 30 days, one whose ride is older, a driver who drove; Kumbo:
        // a person not seen for a year; elsewhere: a driver who only travelled as client; no town: the founder and Marie.
        List<Login> people = new ArrayList<>();
        for (int i = 0; i < 7; i++) people.add(login());
        for (int i = 0; i < 3; i++) zones.report(people.get(i).token, client, "YAOUNDE");
        UUID henri = approvedDriver(people.get(3));
        zones.report(people.get(3).token, client, "YAOUNDE");
        zones.report(people.get(4).token, client, "KUMBO");
        approvedDriver(people.get(5));
        zones.report(people.get(5).token, client, CameroonCities.OTHER);
        Instant now = clock.instant();
        ride(people.get(0), people.get(3), now.minus(Duration.ofDays(2)));
        seat(voyage(people.get(3), henri), people.get(1), now.minus(Duration.ofDays(29)));
        ride(people.get(2), people.get(3), now.minus(Duration.ofDays(31)));
        ride(people.get(5), people.get(3), now.minus(Duration.ofDays(1)));
        // Kumbo: no session left at all and a town sent a year ago; still a registered account in its town.
        jdbc.update("DELETE FROM identity_session WHERE gate_hash=? AND account_id=?", gate, people.get(4).account.toString());
        jdbc.update("UPDATE connection_city SET seen_at=? WHERE gate_hash=? AND account_id=?",
                java.time.LocalDateTime.ofInstant(now.minus(Duration.ofDays(365)), ZoneOffset.UTC), gate, people.get(4).account.toString());
        // Opened after the logins: an administrative session ends after 15 minutes without use.
        char[] founderAdmin = adminSession(founder, Set.of(AdminFunction.HABILITATIONS));

        var view = zones.view(founder.token, client, founderAdmin);
        assertEquals(30, view.days());
        assertEquals(List.of(new ConnectionZones.CityCount("YAOUNDE", "Yaoundé", 3.848, 11.502, 1, 2, 1),
                new ConnectionZones.CityCount("KUMBO", "Kumbo", 6.2, 10.667, 0, 0, 1)), view.cities(),
                "blue: drove in the 30 days; green: travelled in them; pink: a ride 31 days ago, or none; a year away still counts");
        assertEquals(new ConnectionZones.Count(0, 1, 0), view.elsewhere(), "a driver who only travelled as client is green: he made a trip");
        assertEquals(new ConnectionZones.Count(0, 0, 2), view.unknown(), "the founder and Marie, who never sent a town");
        assertEquals(new ConnectionZones.Count(1, 3, 4), view.total(), "every registered account");
        assertEquals(1, journal(founder), "each reading is in the journal");
        // Founder, 26 December 2026: « il faut que ca arrete de faire ca à la moindre recharge ». Reading again is never refused.
        for (int again = 0; again < 5; again++) assertEquals(view, zones.view(founder.token, client, founderAdmin), "a page read again at once shows the same counts");
        assertEquals(1, journal(founder), "read again within 5 seconds: the same reading, one line in the journal");
        clock.advance(5);
        zones.view(founder.token, client, founderAdmin);
        assertEquals(2, journal(founder));

        // An account being closed is not counted (the cache is renewed after 60 seconds).
        jdbc.update("UPDATE identity_account SET status='CLOSING',deletion_due_at=NOW(6) WHERE gate_hash=? AND id=?", gate, people.get(0).account.toString());
        clock.advance(5);
        assertEquals(2L, zones.view(founder.token, client, founderAdmin).cities().getFirst().passengers(), "the same counts for 60 seconds");
        clock.advance(61);
        assertEquals(1L, zones.view(founder.token, client, founderAdmin).cities().getFirst().passengers());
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
                if (post.accepts(level)) assertEquals(post == StaffPost.SUPPLEANT, post.functions(level).contains(AdminFunction.CONNECTION_ZONES), post + " " + level);
            }
        }
        assertEquals(AdminException.Code.INVALID_ADMIN_SESSION, assertThrows(AdminException.class,
                () -> zones.view(marie.token, client, founderAdmin)).code(), "another person's administrative session");
    }

    /**
     * Founder, 13 December 2026: the map reset (CONNECTIONS) counts only the people whose town was sent since the reset,
     * active by their trips since it; no row is deleted, and the restore gives the full counts back at once.
     */
    @Test void theMapResetCountsOnlyThePeopleSeenSinceAndTheRestoreGivesEverythingBack() {
        Login founder = login(), aline = login(), joseph = login();
        zones.report(aline.token, client, "YAOUNDE");
        zones.report(joseph.token, client, "DOUALA");
        ride(aline, joseph, clock.instant().minus(Duration.ofDays(2)));
        char[] founderAdmin = adminSession(founder, Set.of(AdminFunction.HABILITATIONS));
        var baselines = new StatisticsBaselines(admin);
        var full = zones.view(founder.token, client, founderAdmin);
        assertNull(full.countFrom());
        assertEquals(new ConnectionZones.Count(0, 1, 2), full.total());

        clock.advance(5);
        var reset = baselines.reset(founder.token, client, founderAdmin, "CONNECTIONS");
        assertEquals(clock.instant().toString(), reset.countFrom());
        clock.advance(5);
        var cleared = zones.view(founder.token, client, founderAdmin);
        assertEquals(reset.countFrom(), cleared.countFrom(), "at once, without the 60 seconds kept");
        assertEquals(new ConnectionZones.Count(0, 0, 0), cleared.total());
        assertTrue(cleared.cities().isEmpty());
        assertEquals(2, rows(), "no town deleted");

        // Aline opens the app again and travels: she counts, as a passenger.
        clock.advance(Duration.ofMinutes(11).toSeconds());
        zones.report(aline.token, client, "YAOUNDE");
        ride(aline, joseph, clock.instant().minusSeconds(30));
        clock.advance(61);
        var since = zones.view(founder.token, client, founderAdmin);
        assertEquals(List.of(new ConnectionZones.CityCount("YAOUNDE", "Yaoundé", 3.848, 11.502, 0, 1, 0)), since.cities());

        clock.advance(5);
        assertNull(baselines.restore(founder.token, client, founderAdmin, "CONNECTIONS").countFrom());
        var back = zones.view(founder.token, client, founderAdmin);
        assertNull(back.countFrom());
        assertEquals(new ConnectionZones.Count(0, 1, 2), back.total());
        assertEquals(1, jdbc.queryForObject("SELECT COUNT(*) FROM audit_event WHERE event_type='STATISTICS_RESET' AND actor_ref=? AND object_ref='CONNECTIONS'",
                Integer.class, founder.account.toString()));
        assertEquals(1, jdbc.queryForObject("SELECT COUNT(*) FROM audit_event WHERE event_type='STATISTICS_RESTORE' AND actor_ref=? AND object_ref='CONNECTIONS'",
                Integer.class, founder.account.toString()));
    }

    @Test void aTownHasNoTimeLimitItChangesWhenThePersonMoves() {
        Login paul = login();
        zones.report(paul.token, client, "YAOUNDE");
        clock.advance(Duration.ofDays(400).toSeconds());
        assertEquals(List.of("YAOUNDE", "gps"), town(paul), "« enleve toute limite de temps »: still there a year later");
        assertThrows(NoSuchMethodException.class, () -> ConnectionZones.class.getMethod("sweep", Instant.class, int.class),
                "nothing erases it with time");
        // The test session has lapsed (2 hours idle): the same write as the phone's, for the same account.
        assertTrue(ConnectionZones.write(jdbc, gate, paul.account.toString(), "DOUALA", "gps", clock.instant()));
        assertEquals(List.of("DOUALA", "gps"), town(paul), "it changes when the person moves");
        assertEquals(1, rows(), "one town per account, the latest");
        assertEquals(Map.of("YAOUNDE/passenger", 1, "DOUALA/passenger", 1), days(), "the anonymous counts of each day stay");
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
    private UUID approvedDriver(Login person) {
        java.time.LocalDateTime now = java.time.LocalDateTime.ofInstant(clock.instant(), ZoneOffset.UTC);
        UUID id = UUID.randomUUID();
        jdbc.update("INSERT INTO driver_application (gate_hash,id,account_id,requested_category,state,open_marker,serving_marker,replaces_id,version,key_id,"
                + "vehicle_cipher,created_at,updated_at,submitted_at) VALUES (?,?,?,'taxi','approved',NULL,1,NULL,3,'cle-locale',?,?,?,?)",
                gate, id.toString(), person.account.toString(), new byte[32], now, now, now);
        return id;
    }
    // ---- Trips written as the services would; only the columns the counts read matter ----
    private void ride(Login rider, Login driver, Instant ended) {
        UUID quote = UUID.randomUUID(), search = UUID.randomUUID(), ride = UUID.randomUUID();
        java.time.LocalDateTime at = sql(ended.minus(Duration.ofMinutes(40)));
        jdbc.update("INSERT INTO quote (gate_hash,id,account_id,request_mac,payload_mac,mode,passenger_count,distance_metres,fare_version,"
                + "band_code,place_price_xaf,total_xaf,key_id,points_cipher,created_at,expires_at) VALUES (?,?,?,?,?,'shared',1,500,'launch-v1','B01',150,150,'cle-locale',?,?,?)",
                gate, quote.toString(), rider.account.toString(), mac(), mac(), new byte[32], at, at.plusMinutes(5));
        jdbc.update("INSERT INTO ride_search (gate_hash,id,quote_id,client_account_id,state,reservation_id,request_mac,created_at,expires_at) "
                + "VALUES (?,?,?,?,'matched',?,?,?,?)", gate, search.toString(), quote.toString(), rider.account.toString(), ride.toString(), mac(), at, at.plusMinutes(5));
        jdbc.update("INSERT INTO ride_reservation (gate_hash,id,search_id,client_account_id,driver_account_id,mode,seats,price_xaf,commission_xaf,driver_xaf,"
                + "fare_version,state,active_marker,hold_expires_at,ended_at,key_id,boarding_code_mac,boarding_code_cipher,created_at) "
                + "VALUES (?,?,?,?,?,'shared',1,150,15,135,'launch-v1','finished',NULL,?,?,'cle-locale',?,?,?)", gate, ride.toString(), search.toString(),
                rider.account.toString(), driver.account.toString(), at.plusMinutes(3), sql(ended), mac(), new byte[16], at);
    }
    private UUID voyage(Login driver, UUID application) {
        UUID id = UUID.randomUUID();
        java.time.LocalDateTime created = sql(clock.instant().minus(Duration.ofDays(40)));
        jdbc.update("INSERT INTO voyage (gate_hash,id,driver_account_id,application_id,category,seats,state,departure_at,request_mac,payload_mac,created_at) "
                + "VALUES (?,?,?,?,'taxi',4,'published',?,?,?,?)", gate, id.toString(), driver.account.toString(), application.toString(),
                created.plusDays(10), mac(), mac(), created);
        return id;
    }
    private void seat(UUID voyage, Login rider, Instant boarded) {
        java.time.LocalDateTime created = sql(boarded.minus(Duration.ofDays(1)));
        jdbc.update("INSERT INTO voyage_reservation (gate_hash,id,voyage_id,client_account_id,from_index,to_index,seats,seat_price_xaf,total_xaf,state,"
                + "request_mac,payload_mac,created_at,hold_expires_at,boarded_at) VALUES (?,?,?,?,0,1,1,5000,5000,'boarded',?,?,?,?,?)", gate,
                UUID.randomUUID().toString(), voyage.toString(), rider.account.toString(), mac(), mac(), created, created.plusMinutes(3), sql(boarded));
    }
    private static java.time.LocalDateTime sql(Instant value) { return java.time.LocalDateTime.ofInstant(value, ZoneOffset.UTC); }
    private static String mac() {
        byte[] bytes = new byte[32];
        new SecureRandom().nextBytes(bytes);
        return java.util.HexFormat.of().formatHex(bytes);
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
