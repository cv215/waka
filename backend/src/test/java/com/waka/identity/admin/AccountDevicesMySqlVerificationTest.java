package com.waka.identity.admin;

import com.waka.identity.email.EmailAddress;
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
import java.security.SecureRandom;
import java.time.Clock;
import java.time.Duration;
import java.time.Instant;
import java.time.LocalDateTime;
import java.time.ZoneId;
import java.time.ZoneOffset;
import java.util.Arrays;
import java.util.List;
import java.util.Set;
import java.util.UUID;
import java.util.concurrent.atomic.AtomicReference;
import org.junit.jupiter.api.AfterEach;
import org.junit.jupiter.api.BeforeEach;
import org.junit.jupiter.api.Test;
import org.junit.jupiter.api.condition.EnabledIfEnvironmentVariable;
import org.springframework.dao.DataAccessException;
import org.springframework.jdbc.core.JdbcTemplate;
import org.springframework.jdbc.datasource.DataSourceTransactionManager;
import org.springframework.jdbc.datasource.DriverManagerDataSource;
import static org.junit.jupiter.api.Assertions.*;

/**
 * Real opt-in MySQL/V89: the kind of device each account opens Ouimoon on (founder, 18 December 2026, « Oui, le type
 * seulement » and « Totaux + recherche »). Security points 1 and 8 (the counts under STATISTICS, the search for the super
 * administrator only), 2 (the phone writes its own kind only), 5 (a kind not in the list refused, by the database too),
 * 7 (one write per kind every 10 minutes, a reading every 5 seconds, 30 searches an hour), 14 (no model, number nor
 * point kept; each reading and search in the journal, never the address searched).
 */
@EnabledIfEnvironmentVariable(named = "WAKA_VERIFY_MYSQL", matches = "true")
class AccountDevicesMySqlVerificationTest {
    private record Login(char[] token, UUID account) { }
    private JdbcTemplate jdbc;
    private byte[][] keys;
    private MutableClock clock;
    private CapturingGateway gateway;
    private PersistentOtpService otp;
    private PersistentSessionService sessions;
    private PersistentAdminService admin;
    private AccountDevices devices;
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
        devices = new AccountDevices(sessions, admin);
    }

    @AfterEach void cleanOnlyRandomNamespacesAndRespectForeignKeys() {
        try {
            if (jdbc != null && gate != null) {
                jdbc.update("DELETE FROM audit_event WHERE correlation_ref IN (SELECT id FROM admin_session WHERE gate_hash=?)", gate);
                jdbc.update("DELETE FROM audit_event WHERE actor_ref IN (SELECT id FROM identity_account WHERE gate_hash=?)", gate);
                for (String table : List.of("account_device", "admin_session", "admin_totp", "admin_grant", "identity_session",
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

    @Test void thePhoneSendsItsKindAtMostOnceEveryTenMinutesAndNothingElse() {
        Login paul = login();
        assertTrue(devices.report(paul.token, client, "iphone_home"));
        Instant first = clock.instant();
        assertFalse(devices.report(paul.token, client, "iphone_home"), "the same kind a moment later writes nothing");
        clock.advance(60);
        assertFalse(devices.report(paul.token, client, "iphone_home"));
        assertEquals(sql(first), seen(paul, "iphone_home"));
        assertTrue(devices.report(paul.token, client, "computer"), "another kind is its own row");
        clock.advance(Duration.ofMinutes(10).toSeconds());
        assertTrue(devices.report(paul.token, client, "iphone_home"), "written again after 10 minutes");
        assertEquals(sql(clock.instant()), seen(paul, "iphone_home"));
        assertEquals(2, jdbc.queryForObject("SELECT COUNT(*) FROM account_device WHERE gate_hash=?", Integer.class, gate));
        // Another person's report writes only that person's row (second review, 18 December 2026).
        Login awa = login();
        LocalDateTime paulsLast = seen(paul, "iphone_home");
        clock.advance(Duration.ofMinutes(10).toSeconds());
        assertTrue(devices.report(awa.token, client, "iphone_home"));
        assertEquals(paulsLast, seen(paul, "iphone_home"), "Awa's opening never touches Paul's row");
        assertEquals(sql(clock.instant()), seen(awa, "iphone_home"));
        assertEquals(3, jdbc.queryForObject("SELECT COUNT(*) FROM account_device WHERE gate_hash=?", Integer.class, gate));
        for (String wrong : new String[] { "iphone_15_pro", "IPHONE_HOME", "", "android" }) {
            assertThrows(IllegalArgumentException.class, () -> devices.report(paul.token, client, wrong), wrong);
        }
        assertThrows(IllegalArgumentException.class, () -> devices.report(paul.token, client, null));
        assertEquals(SessionException.Code.INVALID_SESSION, assertThrows(SessionException.class,
                () -> devices.report("x".repeat(43).toCharArray(), client, "computer")).code());
        assertThrows(DataAccessException.class, () -> jdbc.update("INSERT INTO account_device (gate_hash,account_id,kind,seen_at) VALUES (?,?,?,?)",
                gate, paul.account.toString(), "samsung_s24", sql(clock.instant())), "the database refuses a kind of its own");
        assertEquals(List.of("gate_hash", "account_id", "kind", "seen_at"), jdbc.queryForList("SELECT column_name FROM information_schema.columns "
                + "WHERE table_schema=DATABASE() AND table_name='account_device' ORDER BY ordinal_position", String.class),
                "« le type seulement »: no model, number nor point");
    }

    @Test void theCountsUnderStatisticsEachReadingInTheJournal() {
        Login founder = login(), a = login(), b = login(), c = login(), d = login(), e = login(), marie = login(), henri = login();
        devices.report(a.token, client, "iphone_home");
        devices.report(b.token, client, "iphone_home");
        devices.report(b.token, client, "computer");
        devices.report(c.token, client, "android_store");
        devices.report(d.token, client, "android_browser");
        devices.report(e.token, client, "iphone_browser");
        // d last opened 31 days ago; e is closing its account.
        jdbc.update("UPDATE account_device SET seen_at=? WHERE gate_hash=? AND account_id=?", sql(clock.instant().minus(Duration.ofDays(31))),
                gate, d.account.toString());
        jdbc.update("UPDATE identity_account SET status='CLOSING',deletion_due_at=NOW(6) WHERE gate_hash=? AND id=?", gate, e.account.toString());
        char[] founderAdmin = adminSession(founder, Set.of(AdminFunction.HABILITATIONS));

        var totals = devices.totals(founder.token, client, founderAdmin);
        assertEquals(30, totals.days());
        assertEquals(List.of(new AccountDevices.KindCount("iphone_home", 2), new AccountDevices.KindCount("iphone_browser", 0),
                new AccountDevices.KindCount("android_store", 1), new AccountDevices.KindCount("android_home", 0),
                new AccountDevices.KindCount("android_browser", 0), new AccountDevices.KindCount("computer", 1)), totals.kinds(),
                "every kind, in the same order; 31 days ago and a closing account are not counted");
        assertEquals(3, totals.people(), "b uses two kinds and counts once");
        assertEquals(1, journal("ACCOUNT_DEVICES_READ", founder));
        for (int again = 0; again < 5; again++) assertEquals(totals, devices.totals(founder.token, client, founderAdmin), "a page read again at once shows the same counts");
        assertEquals(1, journal("ACCOUNT_DEVICES_READ", founder), "read again within 5 seconds: the same reading, one line in the journal");

        grant(marie, "STATISTICS");
        char[] marieAdmin = openSession(marie);
        assertEquals(3, devices.totals(marie.token, client, marieAdmin).people(), "the statistics open the counts");
        assertEquals(AdminException.Code.NOT_AUTHORIZED, assertThrows(AdminException.class,
                () -> devices.search(marie.token, client, marieAdmin, "paul.etoa@yahoo.fr")).code(), "but never the search");
        grant(henri, "ASSISTANCE");
        char[] henriAdmin = openSession(henri);
        assertEquals(AdminException.Code.NOT_AUTHORIZED, assertThrows(AdminException.class,
                () -> devices.totals(henri.token, client, henriAdmin)).code());
        assertEquals(AdminException.Code.INVALID_ADMIN_SESSION, assertThrows(AdminException.class,
                () -> devices.totals(marie.token, client, founderAdmin)).code(), "another person's administrative session");
    }

    @Test void theSearchByAddressIsTheSuperAdministratorsAndNeverKeepsTheAddress() {
        Login founder = login(), paul = login(), awa = login();
        address(paul, "paul.etoa@yahoo.fr");
        address(awa, "awa.ndiaye@gmail.com");
        devices.report(paul.token, client, "iphone_browser");
        clock.advance(60);
        devices.report(paul.token, client, "iphone_home");
        Instant last = clock.instant();
        char[] founderAdmin = adminSession(founder, Set.of(AdminFunction.HABILITATIONS));

        var found = devices.search(founder.token, client, founderAdmin, "  Paul.Etoa@Yahoo.fr ");
        assertTrue(found.found());
        assertEquals(List.of("iphone_home", "iphone_browser"), found.devices().stream().map(AccountDevices.Seen::kind).toList(), "newest first");
        assertEquals(last.toString(), found.devices().getFirst().lastOpenedAt());
        assertEquals(new AccountDevices.Found(true, List.of()), devices.search(founder.token, client, founderAdmin, "awa.ndiaye@gmail.com"),
                "an account that never sent its device");
        assertEquals(new AccountDevices.Found(false, List.of()), devices.search(founder.token, client, founderAdmin, "personne@example.org"));
        assertEquals(3, journal("ACCOUNT_DEVICE_SEARCH", founder), "each search in the journal, found or not");
        assertEquals(List.of(paul.account.toString(), awa.account.toString(), "NONE"), jdbc.queryForList("SELECT object_ref FROM audit_event "
                + "WHERE event_type='ACCOUNT_DEVICE_SEARCH' AND actor_ref=? ORDER BY id", String.class, founder.account.toString()));
        assertEquals(0, jdbc.queryForObject("SELECT COUNT(*) FROM audit_event WHERE actor_ref=? AND (object_ref LIKE '%@%' OR reason_code LIKE '%@%' "
                + "OR correlation_ref LIKE '%@%')", Integer.class, founder.account.toString()), "the address searched is kept nowhere");
        assertEquals(AdminException.Code.INVALID_REQUEST, assertThrows(AdminException.class,
                () -> devices.search(founder.token, client, founderAdmin, "pas une adresse")).code());
        assertEquals(3, journal("ACCOUNT_DEVICE_SEARCH", founder), "a refused address is written nowhere");

        jdbc.update("UPDATE identity_account SET status='CLOSING',deletion_due_at=NOW(6) WHERE gate_hash=? AND id=?", gate, paul.account.toString());
        assertFalse(devices.search(founder.token, client, founderAdmin, "paul.etoa@yahoo.fr").found(), "a closing account is not found");

        // K106: whoever the founder gave it to searches too, but never finds the founder; the journal does not name him either.
        address(founder, "serge.fondateur@example.org");
        assertTrue(devices.search(founder.token, client, founderAdmin, "serge.fondateur@example.org").found());
        Login marie = login();
        grant(marie, "DIRECTION");
        char[] marieAdmin = openSession(marie);
        assertTrue(devices.search(marie.token, client, marieAdmin, "awa.ndiaye@gmail.com").found());
        assertEquals(new AccountDevices.Found(false, List.of()), devices.search(marie.token, client, marieAdmin, "serge.fondateur@example.org"));
        assertEquals(List.of("DIRECTION|" + awa.account, "DIRECTION|NONE"), jdbc.queryForList("SELECT CONCAT(actor_scope,'|',object_ref) FROM audit_event "
                + "WHERE event_type='ACCOUNT_DEVICE_SEARCH' AND actor_ref=? ORDER BY id", String.class, marie.account.toString()));

        for (int i = 6; i <= AccountDevices.SEARCHES_AN_HOUR; i++) devices.search(founder.token, client, founderAdmin, "personne@example.org");
        assertEquals(AccountDevices.SEARCHES_AN_HOUR, journal("ACCOUNT_DEVICE_SEARCH", founder));
        assertEquals(AdminException.Code.RATE_LIMITED, assertThrows(AdminException.class,
                () -> devices.search(founder.token, client, founderAdmin, "awa.ndiaye@gmail.com")).code(), "30 searches an hour");
        assertEquals(AccountDevices.SEARCHES_AN_HOUR, journal("ACCOUNT_DEVICE_SEARCH", founder));
        char[] secondAdmin = openSession(founder);
        assertEquals(AdminException.Code.RATE_LIMITED, assertThrows(AdminException.class,
                () -> devices.search(founder.token, client, secondAdmin, "awa.ndiaye@gmail.com")).code(),
                "counted per person, not per administrative session");
        // An administrative session ends after 15 minutes without use: the hour is let pass with a fresh one.
        clock.advance(Duration.ofHours(1).toSeconds());
        char[] later = openSession(founder);
        assertTrue(devices.search(founder.token, client, later, "awa.ndiaye@gmail.com").found(), "the hour is a sliding window");
    }

    private LocalDateTime seen(Login person, String kind) {
        return jdbc.queryForObject("SELECT seen_at FROM account_device WHERE gate_hash=? AND account_id=? AND kind=?", LocalDateTime.class,
                gate, person.account.toString(), kind);
    }
    private void address(Login person, String email) {
        jdbc.update("UPDATE identity_account SET email_lookup_mac=?,email_cipher=?,email_key_id='cle-locale' WHERE gate_hash=? AND id=?",
                sessions.emailLookupHash(EmailAddress.normalize(email)), new byte[32], gate, person.account.toString());
    }
    private void grant(Login person, String function) {
        jdbc.update("INSERT INTO admin_grant (gate_hash,id,account_id,admin_function,granted_at,granted_by,reason_code) VALUES (?,?,?,?,NOW(6),'TEST','TEST')",
                gate, UUID.randomUUID().toString(), person.account.toString(), function);
    }
    private int journal(String event, Login agent) {
        return jdbc.queryForObject("SELECT COUNT(*) FROM audit_event WHERE event_type=? AND actor_ref=? "
                + "AND correlation_ref IN (SELECT id FROM admin_session WHERE gate_hash=?)", Integer.class, event, agent.account.toString(), gate);
    }
    private static LocalDateTime sql(Instant value) { return LocalDateTime.ofInstant(value, ZoneOffset.UTC); }
    private char[] adminSession(Login agent, Set<AdminFunction> functions) {
        admin.bootstrapFounder(agent.account, functions);
        return openSession(agent);
    }
    private final java.util.Map<UUID, byte[]> secrets = new java.util.HashMap<>();
    /** The first time, the authenticator is enrolled; afterwards its next code opens another administrative session. */
    private char[] openSession(Login agent) {
        byte[] secret = secrets.get(agent.account);
        if (secret == null) {
            secret = decode(admin.enroll(agent.token, client).secret());
            admin.confirmEnrollment(agent.token, client, Totp.code(secret, Totp.step(clock.instant()), Totp.DIGITS));
            secrets.put(agent.account, secret);
        }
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
