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
 * Real opt-in MySQL/V59: connections by zone (founder, 7 December 2026). Security points 1 and 8 (a function of its own,
 * given by the super administrator only), 2 (the phone writes its own square only), 5 (squares outside Cameroon
 * refused), 7 (one write per 10 minutes for the same square), 14 (counts only, under 5 hidden, each reading in the
 * journal) and the 30-day erasure.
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
                for (String table : List.of("connection_zone", "admin_session", "admin_totp", "admin_grant", "identity_session",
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

    @Test void thePhoneSendsItsSquareOnlyOnceEveryTenMinutesInsideCameroon() {
        Login paul = login();
        assertTrue(zones.report(paul.token, client, 386, 1151), "Yaoundé, around the Hippodrome");
        assertEquals(List.of(386, 1151, "gps"), square(paul));
        assertFalse(zones.report(paul.token, client, 386, 1151), "the same square a minute later writes nothing");
        clock.advance(60);
        assertFalse(zones.report(paul.token, client, 387, 1151), "review of 7 December (F2): another square waits too");
        assertEquals(List.of(386, 1151, "gps"), square(paul));
        clock.advance(Duration.ofMinutes(10).toSeconds());
        assertTrue(zones.report(paul.token, client, 387, 1151), "written again after 10 minutes");
        assertFalse(zones.report(paul.token, client, 386, 1151));
        assertEquals(List.of(387, 1151, "gps"), square(paul));
        assertThrows(IllegalArgumentException.class, () -> zones.report(paul.token, client, 4885, 235), "Paris is refused");
        assertThrows(IllegalArgumentException.class, () -> zones.report(paul.token, client, 386, 2000));
        assertEquals(SessionException.Code.INVALID_SESSION, assertThrows(SessionException.class,
                () -> zones.report("x".repeat(43).toCharArray(), client, 386, 1151)).code());
        assertEquals(1, rows(), "one row per account, its latest square");
    }

    @Test void aRideGivesTheSquareOnlyWithoutTheGpsOfTheLast30Days() {
        Login odile = login();
        GeoPoint akwa = new GeoPoint(new BigDecimal("4.0511"), new BigDecimal("9.7085"));
        ConnectionZones.fromRide(jdbc, gate, odile.account.toString(), akwa, clock.instant());
        assertEquals(List.of(405, 970, "ride"), square(odile), "refused GPS: the first ride gives the zone");
        zones.report(odile.token, client, 386, 1151);
        ConnectionZones.fromRide(jdbc, gate, odile.account.toString(), akwa, clock.instant());
        assertEquals(List.of(386, 1151, "gps"), square(odile), "the phone's square is never replaced by a ride");
        clock.advance(Duration.ofDays(31).toSeconds());
        ConnectionZones.fromRide(jdbc, gate, odile.account.toString(), akwa, clock.instant());
        assertEquals(List.of(405, 970, "ride"), square(odile), "a month later the ride counts again");
        ConnectionZones.fromRide(jdbc, gate, odile.account.toString(), new GeoPoint(new BigDecimal("48.85"), new BigDecimal("2.35")), clock.instant());
        assertEquals(List.of(405, 970, "ride"), square(odile), "a point outside Cameroon is ignored");
    }

    @Test void countsOnlyUnderTheirOwnFunctionUnderFiveHiddenEachReadingInTheJournal() {
        Login founder = login();
        // Six people in Bastos, two in Akwa, one without any square.
        List<Login> people = new ArrayList<>();
        for (int i = 0; i < 9; i++) people.add(login());
        for (int i = 0; i < 6; i++) zones.report(people.get(i).token, client, 389, 1151);
        zones.report(people.get(6).token, client, 405, 970);
        zones.report(people.get(7).token, client, 405, 970);
        zones.report(founder.token, client, 389, 1151);
        // Opened after the logins: an administrative session ends after 15 minutes without use.
        char[] founderAdmin = adminSession(founder, Set.of(AdminFunction.HABILITATIONS));

        var view = zones.view(founder.token, client, founderAdmin);
        assertEquals(ConnectionZones.CELLS_PER_DEGREE, view.cellsPerDegree());
        assertEquals(1, view.zones().size(), "review of 7 December (M1): a zone under 5 is never listed, nor its square");
        var bastos = view.zones().getFirst();
        assertEquals(List.of(389, 1151), List.of(bastos.cellLat(), bastos.cellLng()));
        assertEquals(7L, bastos.connected(), "six people and the founder");
        assertEquals(0, bastos.activePercent(), "nobody travelled in these 30 days");
        assertEquals(0, bastos.driverPercent());
        assertEquals(new ConnectionZones.Group(null, null, null, true), view.others(), "Akwa's two and one without a square");
        assertEquals(7L, view.total().connected(), "review of 7 December (M2): the hidden three are left out of the total");
        assertEquals(1, journal(founder), "each reading is in the journal");
        assertEquals(AdminException.Code.RATE_LIMITED, assertThrows(AdminException.class,
                () -> zones.view(founder.token, client, founderAdmin)).code(), "one reading every 5 seconds per session");
        assertEquals(1, journal(founder), "a refused reading is written nowhere");
        clock.advance(5);
        zones.view(founder.token, client, founderAdmin);
        assertEquals(2, journal(founder));

        // Review of 7 December (F1): an account being closed is not counted (the cache is renewed after 60 seconds).
        jdbc.update("UPDATE identity_account SET status='CLOSING',deletion_due_at=NOW(6) WHERE gate_hash=? AND id=?", gate, people.get(0).account.toString());
        clock.advance(5);
        assertEquals(7L, zones.view(founder.token, client, founderAdmin).total().connected(), "the same counts for 60 seconds");
        clock.advance(61);
        var after = zones.view(founder.token, client, founderAdmin);
        assertEquals(6L, after.zones().getFirst().connected());
        jdbc.update("UPDATE identity_account SET status='ACTIVE',deletion_due_at=NULL WHERE gate_hash=? AND id=?", gate, people.get(0).account.toString());

        // The statistics do not open it: its own function, given by the super administrator only.
        Login marie = people.get(8);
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

    @Test void aSquareGoes30DaysAfterItWasLastSeen() {
        Login paul = login();
        zones.report(paul.token, client, 386, 1151);
        clock.advance(Duration.ofDays(29).toSeconds());
        assertEquals(0, zones.sweep(clock.instant(), 100));
        clock.advance(Duration.ofDays(1).toSeconds() + 1);
        assertEquals(1, zones.sweep(clock.instant(), 100));
        assertEquals(0, rows());
    }

    @Test void sharesAreExactThenRoundedOnce() {
        assertEquals(33, ConnectionZones.percent(1, 3));
        assertEquals(67, ConnectionZones.percent(2, 3));
        assertEquals(50, ConnectionZones.percent(5, 10));
        assertEquals(new ConnectionZones.Group(null, null, null, false), ConnectionZones.group(new long[3]));
        assertEquals(new ConnectionZones.Group(null, null, null, true), ConnectionZones.group(new long[] { 4, 4, 4 }));
        assertEquals(new ConnectionZones.Group(5L, 40, 20, false), ConnectionZones.group(new long[] { 5, 2, 1 }));
        assertEquals(386, ConnectionZones.cell(new BigDecimal("3.8667")));
        assertEquals(1151, ConnectionZones.cell(new BigDecimal("11.5167")));
    }

    private List<Object> square(Login person) {
        Map<String, Object> row = jdbc.queryForMap("SELECT cell_lat,cell_lng,source FROM connection_zone WHERE gate_hash=? AND account_id=?",
                gate, person.account.toString());
        return List.of(((Number) row.get("cell_lat")).intValue(), ((Number) row.get("cell_lng")).intValue(), row.get("source"));
    }
    private int rows() {
        return jdbc.queryForObject("SELECT COUNT(*) FROM connection_zone WHERE gate_hash=?", Integer.class, gate);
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
