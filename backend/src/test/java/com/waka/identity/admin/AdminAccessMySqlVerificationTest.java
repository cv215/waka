package com.waka.identity.admin;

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
import java.time.ZoneId;
import java.time.ZoneOffset;
import java.util.Arrays;
import java.util.EnumSet;
import java.util.HexFormat;
import java.util.List;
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

/** Real opt-in MySQL/V8; random keys and TOTP secrets, synthetic accounts only. */
@EnabledIfEnvironmentVariable(named = "WAKA_VERIFY_MYSQL", matches = "true")
class AdminAccessMySqlVerificationTest {
    private record Login(char[] token, UUID account) { }
    private static final AdminPolicy POLICY = new AdminPolicy(Duration.ofSeconds(60), Duration.ofSeconds(300), 3,
            Duration.ofSeconds(120), Duration.ofSeconds(300));
    private JdbcTemplate jdbc;
    private DataSourceTransactionManager manager;
    private OtpCrypto otpCrypto;
    private byte[] lookupKey, enc, mac;
    private MutableClock clock;
    private CapturingGateway gateway;
    private PersistentOtpService otp;
    private PersistentSessionService sessions;
    private PersistentAdminService admin;
    private String gate;
    private String otpGate;
    private final String client = UUID.randomUUID().toString();
    private final String contact = "+2376" + "0".repeat(8);
    private final String otherContact = "+2376" + "0".repeat(7) + "1";

    @BeforeEach void prepare() {
        String url = required("WAKA_DB_URL");
        if (!url.startsWith("jdbc:mysql://127.0.0.1:3306/waka_test?")
                || !url.contains("sslMode=VERIFY_CA") || url.contains("user=") || url.contains("password=")) {
            throw new IllegalStateException("LOCAL_TEST_DATABASE_REQUIRED");
        }
        DriverManagerDataSource source = new DriverManagerDataSource();
        source.setUrl(url); source.setUsername(required("WAKA_DB_USER")); source.setPassword(required("WAKA_DB_PASSWORD"));
        jdbc = new JdbcTemplate(source); jdbc.setQueryTimeout(5);
        manager = new DataSourceTransactionManager(source);
        SecureRandom random = new SecureRandom();
        byte[] otpMac = new byte[32], otpEnc = new byte[32];
        lookupKey = new byte[32]; enc = new byte[32]; mac = new byte[32];
        for (byte[] key : new byte[][] { otpMac, otpEnc, lookupKey, enc, mac }) random.nextBytes(key);
        otpCrypto = new OtpCrypto(otpMac, otpEnc, random);
        Arrays.fill(otpMac, (byte) 0); Arrays.fill(otpEnc, (byte) 0);
        clock = new MutableClock(); gateway = new CapturingGateway();
        otp = new PersistentOtpService(jdbc, manager, otpCrypto, new OtpPolicy(100), gateway, clock);
        sessions = new PersistentSessionService(jdbc, manager, new PersistedOtpProofVerifier(jdbc, otpCrypto, clock),
                new SessionCrypto(lookupKey, random), new SessionPolicy(Duration.ofSeconds(3600), Duration.ofSeconds(600)), clock);
        gate = sessions.identityGateHash();
        admin = new PersistentAdminService(sessions, jdbc, manager, new AdminCrypto(enc, mac, "test-key", random), POLICY, clock);
    }

    @AfterEach void cleanOnlyRandomNamespacesAndRespectForeignKeys() {
        try {
            if (jdbc != null && gate != null) {
                jdbc.update("DELETE FROM audit_event WHERE object_type='admin_grant' AND object_ref IN (SELECT id FROM admin_grant WHERE gate_hash=?)", gate);
                jdbc.update("DELETE FROM audit_event WHERE object_type='admin_trusted_device' AND object_ref IN (SELECT id FROM admin_trusted_device WHERE gate_hash=?)", gate);
                for (String table : List.of("admin_trusted_device", "admin_session", "admin_totp", "admin_grant", "identity_session", "identity_account", "identity_session_gate")) {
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
            for (byte[] key : new byte[][] { lookupKey, enc, mac }) if (key != null) Arrays.fill(key, (byte) 0);
            if (gateway != null && gateway.code != null) Arrays.fill(gateway.code, '\0');
        }
    }

    @Test void founderBootstrapHappensOnceForAnActiveAccountOnly() {
        Login founder = login(contact);
        assertFailure(AdminException.Code.ACCOUNT_NOT_FOUND, () -> admin.bootstrapFounder(UUID.randomUUID(), Set.of(AdminFunction.ADMISSION)));
        admin.bootstrapFounder(founder.account, EnumSet.allOf(AdminFunction.class));
        assertEquals(AdminFunction.values().length, jdbc.queryForObject("SELECT COUNT(*) FROM admin_grant WHERE gate_hash=? AND granted_by='FOUNDER_BOOTSTRAP'", Integer.class, gate));
        assertFailure(AdminException.Code.BOOTSTRAP_ALREADY_DONE, () -> admin.bootstrapFounder(founder.account, Set.of(AdminFunction.AUDIT)));
        clock.advance(61);
        Login other = login(otherContact);
        assertFailure(AdminException.Code.BOOTSTRAP_ALREADY_DONE, () -> admin.bootstrapFounder(other.account, Set.of(AdminFunction.ADMISSION)));
        assertFailure(AdminException.Code.NOT_AUTHORIZED, () -> admin.enroll(other.token, client));
        assertFailure(AdminException.Code.NOT_AUTHORIZED, () -> admin.open(other.token, client, "123456"));
    }

    @Test void clientSessionAloneNeverOpensAdministration() {
        Login founder = login(contact);
        admin.bootstrapFounder(founder.account, Set.of(AdminFunction.ADMISSION));
        assertFailure(AdminException.Code.ENROLLMENT_REQUIRED, () -> admin.open(founder.token, client, "123456"));
        byte[] secret = decode(admin.enroll(founder.token, client).secret());
        byte[] stored = jdbc.queryForObject("SELECT secret_cipher FROM admin_totp WHERE gate_hash=?", byte[].class, gate);
        assertFalse(HexFormat.of().formatHex(stored).contains(HexFormat.of().formatHex(secret)));
        assertFailure(AdminException.Code.ENROLLMENT_REQUIRED, () -> admin.open(founder.token, client, current(secret)), "pending factor");
        assertFailure(AdminException.Code.INVALID_SECOND_FACTOR, () -> admin.confirmEnrollment(founder.token, client, wrong(secret)));
        admin.confirmEnrollment(founder.token, client, current(secret));
        assertFailure(AdminException.Code.ALREADY_ENROLLED, () -> admin.enroll(founder.token, client));
        assertFailure(AdminException.Code.INVALID_SECOND_FACTOR, () -> admin.open(founder.token, client, current(secret)), "same code twice");
        clock.advance(30);
        try (var grant = admin.open(founder.token, client, current(secret))) {
            char[] adminToken = grant.token();
            assertEquals(List.of(AdminFunction.ADMISSION), grant.context().functions());
            assertEquals(0, jdbc.queryForObject("SELECT COUNT(*) FROM admin_session WHERE gate_hash=? AND token_hash=?",
                    Integer.class, gate, new String(adminToken)), "only an imprint is stored");
            assertTrue(admin.authenticate(founder.token, client, adminToken).allows(AdminFunction.ADMISSION));
            assertFalse(admin.authenticate(founder.token, client, adminToken).allows(AdminFunction.FINANCE));
        }
    }

    @Test void repeatedFailuresLockTemporarily() {
        Login founder = login(contact);
        byte[] secret = enrolled(founder);
        clock.advance(30);
        assertFailure(AdminException.Code.INVALID_SECOND_FACTOR, () -> admin.open(founder.token, client, wrong(secret)));
        assertFailure(AdminException.Code.INVALID_SECOND_FACTOR, () -> admin.open(founder.token, client, wrong(secret)));
        assertFailure(AdminException.Code.LOCKED, () -> admin.open(founder.token, client, wrong(secret)));
        assertFailure(AdminException.Code.LOCKED, () -> admin.open(founder.token, client, current(secret)), "even a right code");
        clock.advance(POLICY.lockDuration().toSeconds());
        admin.open(founder.token, client, current(secret)).close();
    }

    @Test void administrationDiesWithItsClientSessionGrantOrIdleTime() {
        Login founder = login(contact);
        byte[] secret = enrolled(founder);
        clock.advance(30);
        char[] adminToken;
        try (var grant = admin.open(founder.token, client, current(secret))) { adminToken = grant.token(); }
        clock.advance(61);
        assertFailure(AdminException.Code.INVALID_ADMIN_SESSION, () -> admin.authenticate(founder.token, client, adminToken), "idle");
        clock.advance(30);
        char[] second;
        try (var grant = admin.open(founder.token, client, current(secret))) { second = grant.token(); }
        jdbc.update("UPDATE admin_grant SET revoked_at=granted_at,revoked_by='TEST',revoke_reason='TEST' WHERE gate_hash=?", gate);
        assertFailure(AdminException.Code.NOT_AUTHORIZED, () -> admin.authenticate(founder.token, client, second));
        assertEquals("NO_GRANT", jdbc.queryForObject("SELECT end_reason FROM admin_session WHERE gate_hash=? AND ended_at IS NOT NULL ORDER BY created_at DESC LIMIT 1",
                String.class, gate));
    }

    @Test void adminTokenIsBoundToItsClientSessionAndAccount() {
        Login founder = login(contact);
        byte[] secret = enrolled(founder);
        clock.advance(30);
        char[] adminToken;
        try (var grant = admin.open(founder.token, client, current(secret))) { adminToken = grant.token(); }
        clock.advance(31);
        Login other = login(otherContact);
        assertFailure(AdminException.Code.INVALID_ADMIN_SESSION, () -> admin.authenticate(other.token, client, adminToken));
        clock.advance(61);
        Login again = login(contact);
        assertFailure(AdminException.Code.INVALID_ADMIN_SESSION, () -> admin.authenticate(again.token, client, adminToken), "other client session");
        sessions.revoke(founder.token, client);
        assertSessionFailure(SessionException.Code.INVALID_SESSION, () -> admin.authenticate(founder.token, client, adminToken));
    }

    @Test void explicitCloseAndFactorResetEndSessions() {
        Login founder = login(contact);
        byte[] secret = enrolled(founder);
        clock.advance(30);
        char[] first;
        try (var grant = admin.open(founder.token, client, current(secret))) { first = grant.token(); }
        admin.close(founder.token, client, first);
        assertFailure(AdminException.Code.INVALID_ADMIN_SESSION, () -> admin.authenticate(founder.token, client, first));
        assertFailure(AdminException.Code.INVALID_ADMIN_SESSION, () -> admin.close(founder.token, client, first));
        clock.advance(30);
        char[] second;
        try (var grant = admin.open(founder.token, client, current(secret))) { second = grant.token(); }
        admin.resetSecondFactor(founder.account);
        assertFailure(AdminException.Code.INVALID_ADMIN_SESSION, () -> admin.authenticate(founder.token, client, second));
        assertFailure(AdminException.Code.ENROLLMENT_REQUIRED, () -> admin.open(founder.token, client, current(secret)));
        assertNotNull(admin.enroll(founder.token, client).secret());
    }


    @Test void grantsAreDatedReasonedNeverSelfGrantedAndAudited() {
        Login founder = login(contact);
        admin.bootstrapFounder(founder.account, EnumSet.allOf(AdminFunction.class));
        byte[] secret = decode(admin.enroll(founder.token, client).secret());
        admin.confirmEnrollment(founder.token, client, current(secret));
        clock.advance(30);
        char[] adminToken;
        try (var grant = admin.open(founder.token, client, current(secret))) { adminToken = grant.token(); }
        clock.advance(31);
        Login other = login(otherContact);
        assertFailure(AdminException.Code.SELF_GRANT_FORBIDDEN,
                () -> admin.grant(founder.token, client, adminToken, founder.account, AdminFunction.FINANCE, "STAFFING"));
        assertFailure(AdminException.Code.NOT_FOUND,
                () -> admin.grant(founder.token, client, adminToken, UUID.randomUUID(), AdminFunction.ADMISSION, "STAFFING"));
        assertFailure(AdminException.Code.INVALID_REQUEST,
                () -> admin.grant(founder.token, client, adminToken, other.account, AdminFunction.ADMISSION, "free text"));
        assertFailure(AdminException.Code.SUPER_ADMIN_ONLY,
                () -> admin.grant(founder.token, client, adminToken, other.account, AdminFunction.HABILITATIONS, "STAFFING"));
        assertEquals(0, jdbc.queryForObject("SELECT COUNT(*) FROM admin_grant WHERE gate_hash=? AND account_id=?",
                Integer.class, gate, other.account.toString()), "no second super administrator from the administration");
        var granted = admin.grant(founder.token, client, adminToken, other.account, AdminFunction.ADMISSION, "STAFFING");
        assertFalse(granted.idempotentReplay());
        assertEquals(founder.account.toString(), granted.grantedBy());
        var again = admin.grant(founder.token, client, adminToken, other.account, AdminFunction.ADMISSION, "STAFFING");
        assertTrue(again.idempotentReplay());
        assertEquals(granted.grantId(), again.grantId(), "a repeated command has a single effect");
        assertEquals(1, jdbc.queryForObject("SELECT COUNT(*) FROM admin_grant WHERE gate_hash=? AND account_id=?",
                Integer.class, gate, other.account.toString()));
        assertTrue(admin.grants(founder.token, client, adminToken).stream().anyMatch(g -> g.grantId().equals(granted.grantId())));

        UUID own = jdbc.queryForObject("SELECT id FROM admin_grant WHERE gate_hash=? AND account_id=? AND admin_function='HABILITATIONS'",
                (rs, n) -> UUID.fromString(rs.getString(1)), gate, founder.account.toString());
        assertFailure(AdminException.Code.SELF_GRANT_FORBIDDEN, () -> admin.revoke(founder.token, client, adminToken, own, "LEFT"));
        assertFailure(AdminException.Code.NOT_FOUND, () -> admin.revoke(founder.token, client, adminToken, UUID.randomUUID(), "LEFT"));
        clock.advance(5);
        var revoked = admin.revoke(founder.token, client, adminToken, granted.grantId(), "LEFT_TEAM");
        assertEquals("LEFT_TEAM", revoked.revokeReason());
        assertNotNull(revoked.revokedAt());
        var repeated = admin.revoke(founder.token, client, adminToken, granted.grantId(), "OTHER_REASON");
        assertEquals(revoked.revokedAt(), repeated.revokedAt(), "already revoked: unchanged");
        assertEquals("LEFT_TEAM", repeated.revokeReason());

        var entries = admin.audit(founder.token, client, adminToken, "admin_grant", granted.grantId().toString(), null, 10);
        assertEquals(List.of("ADMIN_REVOKE", "ADMIN_GRANT"), entries.stream().map(PersistentAdminService.AuditView::eventType).toList());
        assertTrue(entries.stream().allMatch(e -> founder.account.toString().equals(e.actorRef())));
        var first = admin.audit(founder.token, client, adminToken, "admin_grant", granted.grantId().toString(), null, 1);
        var next = admin.audit(founder.token, client, adminToken, "admin_grant", granted.grantId().toString(), first.getFirst().id(), 1);
        assertEquals("ADMIN_REVOKE", first.getFirst().eventType());
        assertEquals("ADMIN_GRANT", next.getFirst().eventType());
        assertFailure(AdminException.Code.INVALID_REQUEST,
                () -> admin.audit(founder.token, client, adminToken, "admin grant", null, null, 10));
        assertFailure(AdminException.Code.INVALID_REQUEST,
                () -> admin.audit(founder.token, client, adminToken, null, null, null, 101));
    }

    @Test void grantsAndAuditNeedTheirOwnFunction() {
        Login founder = login(contact);
        admin.bootstrapFounder(founder.account, Set.of(AdminFunction.ADMISSION));
        byte[] secret = decode(admin.enroll(founder.token, client).secret());
        admin.confirmEnrollment(founder.token, client, current(secret));
        clock.advance(30);
        char[] adminToken;
        try (var grant = admin.open(founder.token, client, current(secret))) { adminToken = grant.token(); }
        assertFailure(AdminException.Code.NOT_AUTHORIZED, () -> admin.grants(founder.token, client, adminToken));
        assertFailure(AdminException.Code.NOT_AUTHORIZED,
                () -> admin.grant(founder.token, client, adminToken, UUID.randomUUID(), AdminFunction.AUDIT, "STAFFING"));
        assertFailure(AdminException.Code.NOT_AUTHORIZED, () -> admin.audit(founder.token, client, adminToken, null, null, null, 10));
    }

    // ---- Trusted devices (founder, 4 December 2026) ----

    @Test void aTrustedDeviceReopensWithoutPasswordOrCodeAndItsTokenChangesEachTime() {
        Login founder = login(contact);
        byte[] secret = enrolled(founder);
        clock.advance(30);
        char[] device;
        try (var grant = admin.open(founder.token, client, current(secret))) {
            device = admin.trustDevice(founder.token, client, grant.token(), "Mozilla/5.0 (Windows NT 10.0) Chrome/140 Safari/537");
        }
        assertEquals(0, jdbc.queryForObject("SELECT COUNT(*) FROM admin_trusted_device WHERE gate_hash=? AND token_hash=?",
                Integer.class, gate, new String(device)), "only an imprint is stored");
        assertEquals("Chrome · Windows", jdbc.queryForObject("SELECT label FROM admin_trusted_device WHERE gate_hash=?", String.class, gate));
        // Two days later: the sign-in session and the administrative one are long gone; the device opens both again.
        clock.advance(2 * 24 * 3600);
        assertSessionFailure(SessionException.Code.INVALID_SESSION, () -> sessions.authenticate(founder.token, client));
        String otherTab = UUID.randomUUID().toString();
        char[] next;
        try (var resumed = admin.resume(device, otherTab)) {
            next = resumed.deviceToken();
            assertFalse(Arrays.equals(device, next), "a new token at each use");
            var context = admin.authenticate(resumed.client().token(), otherTab, resumed.admin().token());
            assertEquals(founder.account, context.accountId());
            assertTrue(context.allows(AdminFunction.ADMISSION));
            assertEquals("DEVICE", jdbc.queryForObject("SELECT source_kind FROM identity_session WHERE gate_hash=? AND id=?",
                    String.class, gate, resumed.client().sessionId().toString()));
            // A session reopened by a device cannot trust another device: a stolen cookie never extends itself.
            assertFailure(AdminException.Code.NOT_AUTHORIZED,
                    () -> admin.trustDevice(resumed.client().token(), otherTab, resumed.admin().token(), "Firefox/1"));
        }
        // A second tab opened at the same moment presents the token just replaced: accepted for a few seconds.
        clock.advance(5);
        String secondTab = UUID.randomUUID().toString();
        char[] third;
        String tabAdmin, tabClient;
        try (var resumed = admin.resume(device, secondTab)) {
            third = resumed.deviceToken();
            tabAdmin = new String(resumed.admin().token());
            tabClient = new String(resumed.client().token());
        }
        // Whichever answer the browser kept last works: the token of the first tab is still accepted just after.
        clock.advance(5);
        char[] fourth;
        try (var resumed = admin.resume(next, otherTab)) { fourth = resumed.deviceToken(); }
        // Later, a replaced token presented again means a copy exists: the device ends, the newest token stops too,
        // and the sessions the device opened end at once.
        clock.advance(60);
        assertFailure(AdminException.Code.INVALID_ADMIN_SESSION, () -> admin.resume(third, otherTab));
        assertEquals("TOKEN_REUSED", jdbc.queryForObject("SELECT end_reason FROM admin_trusted_device WHERE gate_hash=?", String.class, gate));
        assertEquals(founder.account.toString(), jdbc.queryForObject(
                "SELECT actor_ref FROM audit_event WHERE event_type='ADMIN_DEVICE_REUSED' AND object_ref=(SELECT id FROM admin_trusted_device WHERE gate_hash=?)",
                String.class, gate), "the agent concerned is named");
        assertFailure(AdminException.Code.INVALID_ADMIN_SESSION, () -> admin.resume(fourth, otherTab));
        assertThrows(RuntimeException.class, () -> admin.authenticate(tabClient.toCharArray(), secondTab, tabAdmin.toCharArray()),
                "the sessions the device opened end with it");
        assertEquals(0, jdbc.queryForObject("SELECT COUNT(*) FROM admin_session WHERE gate_hash=? AND trusted_device_id IS NOT NULL AND ended_at IS NULL",
                Integer.class, gate));
        assertEquals(0, jdbc.queryForObject("SELECT COUNT(*) FROM identity_session WHERE gate_hash=? AND source_kind='DEVICE' AND ended_at IS NULL",
                Integer.class, gate));
        assertFailure(AdminException.Code.INVALID_ADMIN_SESSION, () -> admin.resume("x".repeat(43).toCharArray(), otherTab));
    }

    /**
     * Founder, 28 December 2026 (« je n'ai pas boite d'assistance, vérifie que j'ai tout les accès »): a function added
     * after his last sign-in with the code reached him only at the next code, so a device trusted before never showed it.
     */
    @Test void aTrustedDeviceGivesTheSuperAdministratorTheFunctionsAddedSinceAndNobodyElse() {
        // As on the real server: a grant without its seal opens nothing, so those added here must carry theirs.
        com.waka.finance.LedgerGuard.open(jdbc, manager, gate, enc, clock);
        Login founder = login(contact);
        admin.bootstrapFounder(founder.account, Set.of(AdminFunction.HABILITATIONS, AdminFunction.ADMISSION));
        byte[] secret = decode(admin.enroll(founder.token, client).secret());
        admin.confirmEnrollment(founder.token, client, current(secret));
        clock.advance(30);
        char[] device;
        try (var grant = admin.open(founder.token, client, current(secret))) {
            assertEquals(EnumSet.allOf(AdminFunction.class), EnumSet.copyOf(grant.context().functions()));
            device = admin.trustDevice(founder.token, client, grant.token(), "Chrome/140");
        }
        // Two functions created after that day: one nobody has given yet, one a migration wrote by hand (no seal).
        jdbc.update("DELETE FROM admin_grant WHERE gate_hash=? AND admin_function IN ('SUPPORT_MAIL','PROMOTION_APPROVAL')", gate);
        jdbc.update("INSERT INTO admin_grant (gate_hash,id,account_id,admin_function,granted_at,granted_by,reason_code) VALUES (?,?,?,'PROMOTION_APPROVAL',?,'MIGRATION','SUPER_ADMIN_ALL')",
                gate, UUID.randomUUID().toString(), founder.account.toString(), java.time.LocalDateTime.ofInstant(clock.instant(), java.time.ZoneOffset.UTC));
        clock.advance(24 * 3600);
        String tab = UUID.randomUUID().toString();
        try (var resumed = admin.resume(device, tab)) {
            device = resumed.deviceToken();
            assertEquals(EnumSet.allOf(AdminFunction.class), EnumSet.copyOf(resumed.admin().context().functions()), "said to the page at once");
            var context = admin.authenticate(resumed.client().token(), tab, resumed.admin().token());
            assertTrue(context.allows(AdminFunction.SUPPORT_MAIL), "and accepted on each request");
            assertTrue(context.allows(AdminFunction.PROMOTION_APPROVAL));
        }
        String added = "SELECT COUNT(*) FROM audit_event WHERE event_type='ADMIN_SUPER_ADMIN_FUNCTIONS' AND actor_ref=?";
        assertEquals(2, jdbc.queryForObject(added, Integer.class, founder.account.toString()), "written in the journal, as at the sign-in");
        clock.advance(3600);
        try (var again = admin.resume(device, tab)) { device = again.deviceToken(); }
        assertEquals(2, jdbc.queryForObject(added, Integer.class, founder.account.toString()), "nothing is given twice");

        // Someone who is not the super administrator keeps exactly what was given.
        jdbc.update("UPDATE admin_grant SET revoked_at=granted_at,revoked_by='x',revoke_reason='FIN_DE_MISSION' WHERE gate_hash=? AND admin_function NOT IN ('ADMISSION','AUDIT')", gate);
        clock.advance(3600);
        try (var agent = admin.resume(device, tab)) {
            assertEquals(EnumSet.of(AdminFunction.ADMISSION, AdminFunction.AUDIT), EnumSet.copyOf(agent.admin().context().functions()));
        }
        assertEquals(2, jdbc.queryForObject(added, Integer.class, founder.account.toString()));
    }

    /** Founder, 28 December 2026 (« que je peux donner tout les accès possible »): each one, alone and without a post. */
    @Test void theSuperAdministratorGivesEveryAccessExceptHisOwnOneByOne() {
        Login founder = login(contact), other = login(otherContact);
        admin.bootstrapFounder(founder.account, Set.of(AdminFunction.HABILITATIONS));
        byte[] secret = decode(admin.enroll(founder.token, client).secret());
        admin.confirmEnrollment(founder.token, client, current(secret));
        clock.advance(30);
        try (var grant = admin.open(founder.token, client, current(secret))) {
            Set<AdminFunction> given = EnumSet.noneOf(AdminFunction.class);
            for (AdminFunction function : EnumSet.complementOf(EnumSet.of(AdminFunction.HABILITATIONS))) {
                clock.advance(1);
                var view = admin.grant(founder.token, client, grant.token(), other.account, function, "NOUVELLE_MISSION");
                given.add(function);
                assertEquals(given, EnumSet.copyOf(admin.functionsOf(other.account.toString())), function.name());
                assertNull(view.revokedAt());
            }
            assertFailure(AdminException.Code.SUPER_ADMIN_ONLY, () -> admin.grant(founder.token, client, grant.token(), other.account,
                    AdminFunction.HABILITATIONS, "NOUVELLE_MISSION"));
            assertEquals(AdminFunction.values().length - 1, admin.functionsOf(other.account.toString()).size(), "never the last one");
        }
    }

    @Test void aDeviceIsTrustedOnlyRightAfterAFullSignInAndEndsWhenUnusedOrSignedOut() {
        var longer = new PersistentAdminService(sessions, jdbc, manager, new AdminCrypto(enc, mac, "test-key", new SecureRandom()),
                new AdminPolicy(Duration.ofMinutes(20), Duration.ofMinutes(50), 3, Duration.ofSeconds(120), Duration.ofSeconds(300)), clock);
        Login founder = login(contact);
        byte[] secret = enrolled(founder);
        clock.advance(30);
        try (var grant = longer.open(founder.token, client, current(secret))) {
            char[] adminToken = grant.token();
            clock.advance(5 * 60);
            longer.authenticate(founder.token, client, adminToken);
            clock.advance(6 * 60);
            assertFailure(AdminException.Code.NOT_AUTHORIZED, () -> longer.trustDevice(founder.token, client, adminToken, null),
                    "more than 10 minutes after the code");
        }
        clock.advance(30);
        char[] device;
        try (var grant = longer.open(founder.token, client, current(secret))) {
            device = longer.trustDevice(founder.token, client, grant.token(), null);
            var listed = longer.devices(founder.token, client, grant.token(), device);
            assertEquals(1, listed.size());
            assertTrue(listed.getFirst().current());
            assertEquals("Navigateur · appareil", listed.getFirst().label());
        }
        // Unused for 31 days: a full sign-in again.
        clock.advance(31L * 24 * 3600);
        assertFailure(AdminException.Code.INVALID_ADMIN_SESSION, () -> longer.resume(device, client));
        assertEquals("EXPIRED", jdbc.queryForObject("SELECT end_reason FROM admin_trusted_device WHERE gate_hash=?", String.class, gate));
        // « Se déconnecter » on a device: it ends; an unknown token changes nothing.
        Login again = login(contact);
        clock.advance(30);
        char[] second;
        try (var grant = longer.open(again.token, client, current(secret))) { second = longer.trustDevice(again.token, client, grant.token(), null); }
        longer.forgetDevice("y".repeat(43).toCharArray());
        longer.forgetDevice(second);
        assertFailure(AdminException.Code.INVALID_ADMIN_SESSION, () -> longer.resume(second, client));
        // A suspended account: its device ends, and reopening the account does not revive it.
        clock.advance(30);
        char[] suspended;
        try (var grant = longer.open(again.token, client, current(secret))) { suspended = longer.trustDevice(again.token, client, grant.token(), null); }
        jdbc.update("UPDATE identity_account SET status='DISABLED' WHERE gate_hash=? AND id=?", gate, again.account.toString());
        assertFailure(AdminException.Code.INVALID_ADMIN_SESSION, () -> longer.resume(suspended, client));
        jdbc.update("UPDATE identity_account SET status='ACTIVE' WHERE gate_hash=? AND id=?", gate, again.account.toString());
        assertFailure(AdminException.Code.INVALID_ADMIN_SESSION, () -> longer.resume(suspended, client));
        assertEquals(1, jdbc.queryForObject("SELECT COUNT(*) FROM admin_trusted_device WHERE gate_hash=? AND end_reason='NO_ACCOUNT'",
                Integer.class, gate));
        // A lost phone (second factor reset) ends the devices too.
        clock.advance(30);
        char[] third;
        try (var grant = longer.open(again.token, client, current(secret))) { third = longer.trustDevice(again.token, client, grant.token(), null); }
        longer.resetSecondFactor(again.account);
        assertFailure(AdminException.Code.INVALID_ADMIN_SESSION, () -> longer.resume(third, client));
    }

    @Test void anAgentCannotSeeOrEndAnotherAgentsDevice() {
        Login founder = login(contact);
        byte[] secret = enrolled(founder);
        clock.advance(30);
        char[] device;
        UUID deviceId;
        try (var grant = admin.open(founder.token, client, current(secret))) {
            device = admin.trustDevice(founder.token, client, grant.token(), null);
            deviceId = admin.devices(founder.token, client, grant.token(), null).getFirst().deviceId();
        }
        Login other = login(otherContact);
        jdbc.update("INSERT INTO admin_grant (gate_hash,id,account_id,admin_function,granted_at,granted_by,reason_code) VALUES (?,?,?,?,?,?,?)",
                gate, UUID.randomUUID().toString(), other.account.toString(), "ASSISTANCE", java.time.LocalDateTime.ofInstant(clock.instant(), ZoneOffset.UTC),
                founder.account.toString(), "POST_SUPPORT");
        byte[] otherSecret = decode(admin.enroll(other.token, client).secret());
        admin.confirmEnrollment(other.token, client, current(otherSecret));
        clock.advance(30);
        try (var grant = admin.open(other.token, client, current(otherSecret))) {
            assertTrue(admin.devices(other.token, client, grant.token(), device).isEmpty(), "another agent's device is not listed");
            assertFailure(AdminException.Code.NOT_FOUND, () -> admin.untrustDevice(other.token, client, grant.token(), deviceId));
        }
        assertNull(jdbc.queryForObject("SELECT ended_at FROM admin_trusted_device WHERE gate_hash=? AND id=?", Object.class, gate, deviceId.toString()));
        // A device whose agent lost every function ends at its next use.
        jdbc.update("UPDATE admin_grant SET revoked_at=?,revoked_by=?,revoke_reason=? WHERE gate_hash=? AND account_id=?",
                java.time.LocalDateTime.ofInstant(clock.instant(), ZoneOffset.UTC), other.account.toString(), "LEFT_TEAM", gate, founder.account.toString());
        assertFailure(AdminException.Code.INVALID_ADMIN_SESSION, () -> admin.resume(device, client));
        assertEquals("NO_GRANT", jdbc.queryForObject("SELECT end_reason FROM admin_trusted_device WHERE gate_hash=? AND id=?", String.class, gate, deviceId.toString()));
    }

    @Test void theDeviceNameComesFromTheBrowserAndStaysShort() {
        assertEquals("Safari · iPhone", PersistentAdminService.deviceLabel("Mozilla/5.0 (iPhone; CPU iPhone OS 18_0) Version/18.0 Mobile Safari/604.1"));
        assertEquals("Chrome · Android", PersistentAdminService.deviceLabel("Mozilla/5.0 (Linux; Android 14) Chrome/140 Mobile Safari/537.36"));
        assertEquals("Edge · Windows", PersistentAdminService.deviceLabel("Mozilla/5.0 (Windows NT 10.0) Chrome/140 Safari/537.36 Edg/140"));
        assertEquals("Navigateur · appareil", PersistentAdminService.deviceLabel("<script>alert(1)</script>"));
        assertEquals("Navigateur · appareil", PersistentAdminService.deviceLabel(null));
    }

    private byte[] enrolled(Login founder) {
        admin.bootstrapFounder(founder.account, Set.of(AdminFunction.ADMISSION, AdminFunction.AUDIT));
        byte[] secret = decode(admin.enroll(founder.token, client).secret());
        admin.confirmEnrollment(founder.token, client, current(secret));
        return secret;
    }
    private String current(byte[] secret) { return Totp.code(secret, Totp.step(clock.instant()), Totp.DIGITS); }
    private String wrong(byte[] secret) {
        long step = Totp.step(clock.instant());
        for (int candidate = 0; ; candidate++) {
            String code = String.format("%06d", candidate);
            boolean nearby = false;
            for (long s = step - 1; s <= step + 1; s++) nearby |= Totp.code(secret, s, Totp.DIGITS).equals(code);
            if (!nearby) return code;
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
    private Login login(String phone) {
        var challenge = otp.request(client, UUID.randomUUID(), phone);
        otpGate = jdbc.queryForObject("SELECT global_gate FROM otp_challenge WHERE id=?", String.class, challenge.id().toString());
        char[] code = gateway.code.clone();
        PersistentOtpService.Proof proof;
        try { proof = otp.verify(challenge.id(), client, UUID.randomUUID(), code); }
        finally { Arrays.fill(code, '\0'); }
        try (SessionGrant grant = sessions.open(proof, client, phone)) { return new Login(grant.token(), grant.accountId()); }
    }
    private static void assertFailure(AdminException.Code code, Runnable operation) { assertFailure(code, operation, ""); }
    private static void assertFailure(AdminException.Code code, Runnable operation, String reason) {
        assertEquals(code, assertThrows(AdminException.class, operation::run, reason).code(), reason);
    }
    private static void assertSessionFailure(SessionException.Code code, Runnable operation) {
        assertEquals(code, assertThrows(SessionException.class, operation::run).code());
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
        // Aligned on a 30 s step so that advancing by 30 s always reaches a fresh TOTP step.
        private final AtomicReference<Instant> time = new AtomicReference<>(Instant.parse("2026-10-28T10:00:00Z"));
        @Override public ZoneId getZone() { return ZoneOffset.UTC; }
        @Override public Clock withZone(ZoneId zone) {
            if (!ZoneOffset.UTC.equals(zone)) throw new IllegalArgumentException(); return this;
        }
        @Override public Instant instant() { return time.get(); }
        void advance(long seconds) { time.updateAndGet(value -> value.plusSeconds(seconds)); }
    }
}
