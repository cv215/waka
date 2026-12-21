package com.waka.identity.session;

import com.waka.identity.admin.AdminCrypto;
import com.waka.identity.admin.AdminException;
import com.waka.identity.admin.AdminFunction;
import com.waka.identity.admin.AdminPolicy;
import com.waka.identity.admin.PersistentAdminService;
import com.waka.identity.email.EmailException;
import com.waka.identity.email.EmailSender;
import com.waka.identity.email.PasswordHasher;
import com.waka.identity.otp.OtpCrypto;
import com.waka.identity.otp.PersistedOtpProofVerifier;
import com.waka.identity.profile.ProfileCrypto;
import java.nio.charset.StandardCharsets;
import java.security.SecureRandom;
import java.time.Clock;
import java.time.Duration;
import java.time.Instant;
import java.time.ZoneId;
import java.time.ZoneOffset;
import java.util.ArrayList;
import java.util.Arrays;
import java.util.HexFormat;
import java.util.List;
import java.util.UUID;
import java.util.concurrent.atomic.AtomicReference;
import java.util.function.Supplier;
import java.util.regex.Pattern;
import org.junit.jupiter.api.AfterEach;
import org.junit.jupiter.api.BeforeEach;
import org.junit.jupiter.api.Test;
import org.junit.jupiter.api.condition.EnabledIfEnvironmentVariable;
import org.springframework.jdbc.core.JdbcTemplate;
import org.springframework.jdbc.datasource.DataSourceTransactionManager;
import org.springframework.jdbc.datasource.DriverManagerDataSource;

import static org.junit.jupiter.api.Assertions.*;

/**
 * K41 on real MySQL (opt-in): accounts by e-mail and password, codes by e-mail, Google linking and the founder-only
 * administration. Random keys give each run its own namespace; e-mails are captured in memory, never sent.
 */
@EnabledIfEnvironmentVariable(named = "WAKA_VERIFY_MYSQL", matches = "true")
class EmailAccountsMySqlVerificationTest {
    private static final Pattern CODE = Pattern.compile("(?m)^([0-9]{6})$");
    private static final String PAUL = "paul.etoa@gmail.com", AMINA = "amina.nkoulou@yahoo.fr";
    private static final String FOUNDER = "fondateur.ouimoon@gmail.com";
    private static final char[] PASSWORD = "Soleil de Kribi 7".toCharArray(), NEW_PASSWORD = "Chutes de la Lobe 9".toCharArray();
    private final String client = UUID.randomUUID().toString(), otherClient = UUID.randomUUID().toString();
    private JdbcTemplate jdbc;
    private DataSourceTransactionManager manager;
    private MutableClock clock;
    private Mailbox mailbox;
    private PersistentSessionService sessions;
    private EmailAccounts emails;
    private SecureRandom random;
    private byte[] adminEnc, adminMac;
    private String gate;

    @BeforeEach void prepare() {
        String url = required("WAKA_DB_URL");
        if (!url.startsWith("jdbc:mysql://127.0.0.1:3306/waka_test?")
                || !url.contains("sslMode=VERIFY_CA") || url.contains("user=") || url.contains("password=")) {
            throw new IllegalStateException("LOCAL_TEST_DATABASE_REQUIRED");
        }
        var source = new DriverManagerDataSource(url, required("WAKA_DB_USER"), required("WAKA_DB_PASSWORD"));
        jdbc = new JdbcTemplate(source); jdbc.setQueryTimeout(5);
        manager = new DataSourceTransactionManager(source);
        random = new SecureRandom();
        byte[] otpMac = new byte[32], otpEnc = new byte[32], lookup = new byte[32], vaultEnc = new byte[32], vaultMac = new byte[32];
        adminEnc = new byte[32]; adminMac = new byte[32];
        for (byte[] key : new byte[][] { otpMac, otpEnc, lookup, vaultEnc, vaultMac, adminEnc, adminMac }) random.nextBytes(key);
        clock = new MutableClock(); mailbox = new Mailbox();
        try {
            var otpCrypto = new OtpCrypto(otpMac, otpEnc, random);
            sessions = new PersistentSessionService(jdbc, manager, new PersistedOtpProofVerifier(jdbc, otpCrypto, clock),
                    new SessionCrypto(lookup, random), new SessionPolicy(Duration.ofHours(24), Duration.ofHours(2)), clock);
            gate = sessions.identityGateHash();
            emails = new EmailAccounts(sessions, new ProfileCrypto(vaultEnc, vaultMac, "email-local", random),
                    new PasswordHasher(1_000, random), mailbox, EmailAccounts.Policy.standard(), random);
        } finally {
            for (byte[] key : new byte[][] { otpMac, otpEnc, lookup, vaultEnc, vaultMac }) Arrays.fill(key, (byte) 0);
        }
    }

    @AfterEach void cleanOnlyOurRandomNamespace() {
        try {
            if (jdbc != null && gate != null) {
                jdbc.update("DELETE FROM audit_event WHERE object_type='admin_grant' AND object_ref IN (SELECT id FROM admin_grant WHERE gate_hash=?)", gate);
                for (String table : List.of("money_seal", "ledger_alarm", "ledger_checkpoint", "ledger_late_seal", "admin_session", "admin_totp", "admin_grant", "identity_email_code", "identity_password_failure",
                        "identity_session_recovery", "identity_session", "identity_account", "identity_google_token_use", "identity_session_gate")) {
                    jdbc.update("DELETE FROM " + table + " WHERE gate_hash=?", gate);
                }
            }
        } finally {
            for (byte[] key : new byte[][] { adminEnc, adminMac }) if (key != null) Arrays.fill(key, (byte) 0);
        }
    }

    @Test void signUpWithACodeThenSignInWithThePassword() {
        UUID signup = emails.startSignup("  Paul.Etoa@Gmail.com ", PASSWORD, client);
        assertEquals(PAUL, mailbox.last().to());
        assertTrue(mailbox.last().subject().startsWith("Ton code Ouimoon"));
        assertFalse(mailbox.last().text().contains("http"), "no link in a code e-mail");
        assertEquals(0, count("identity_account"), "nothing exists before the code");

        assertCode(EmailException.Code.INVALID_CODE, () -> emails.confirmSignup(signup, mailbox.code(), otherClient));
        UUID account;
        try (SessionGrant grant = emails.confirmSignup(signup, mailbox.code(), client)) {
            account = grant.accountId();
            char[] token = grant.token();
            assertEquals(new PersistentSessionService.SignInMethods(false, false, true, true), sessions.signInMethods(token, client));
        }
        assertCode(EmailException.Code.INVALID_CODE, () -> emails.confirmSignup(signup, mailbox.code(), client), "a code works once");

        byte[] cipher = jdbc.queryForObject("SELECT email_cipher FROM identity_account WHERE gate_hash=?", byte[].class, gate);
        String hash = jdbc.queryForObject("SELECT password_hash FROM identity_account WHERE gate_hash=?", String.class, gate);
        assertFalse(new String(cipher, StandardCharsets.ISO_8859_1).contains("paul"), "the address is kept encrypted");
        assertFalse(HexFormat.of().formatHex(cipher).contains(HexFormat.of().formatHex(PAUL.getBytes(StandardCharsets.UTF_8))));
        assertFalse(hash.contains("Soleil"));
        assertEquals(0, jdbc.queryForObject("SELECT COUNT(*) FROM identity_email_code WHERE gate_hash=? AND (code_mac IS NOT NULL OR pending_password IS NOT NULL)",
                Integer.class, gate), "nothing usable stays after use");

        try (SessionGrant grant = emails.signIn("PAUL.ETOA@gmail.com", PASSWORD, otherClient)) { assertEquals(account, grant.accountId()); }
        assertCode(EmailException.Code.INVALID_CREDENTIALS, () -> emails.signIn(PAUL, NEW_PASSWORD, client));
        assertCode(EmailException.Code.INVALID_CREDENTIALS, () -> emails.signIn(AMINA, PASSWORD, client), "same answer for an unknown address");
        assertCode(EmailException.Code.INVALID_CREDENTIALS, () -> emails.signIn("pas une adresse", PASSWORD, client));
        assertTrue(sessions.hasVerifiedEmail(account, PAUL));
        assertFalse(sessions.hasVerifiedEmail(account, AMINA));
    }

    /** Founder, 4 December 2026: no code at sign-up; the address is verified later, by a code it really receives. */
    @Test void anAccountOpensAtOnceAndItsAddressIsVerifiedLater() {
        int mails = mailbox.sent.size();
        UUID account;
        char[] first;
        try (SessionGrant grant = emails.register("  Paul.Etoa@Gmail.com ", PASSWORD, client)) {
            account = grant.accountId(); first = grant.token().clone();
        }
        assertEquals(mails, mailbox.sent.size(), "nothing is sent at sign-up");
        assertEquals(account, sessions.authenticate(first, client).accountId(), "the first session works at once");
        assertFalse(sessions.hasVerifiedEmail(account, PAUL), "the address is not verified yet");
        try (SessionGrant grant = emails.signIn(PAUL, PASSWORD, otherClient)) { assertEquals(account, grant.accountId()); }
        assertCode(EmailException.Code.EMAIL_ALREADY_USED, () -> emails.register(PAUL, NEW_PASSWORD, client), "one account per address");
        assertCode(EmailException.Code.WEAK_PASSWORD, () -> emails.register(AMINA, "1234".toCharArray(), client));
        assertCode(EmailException.Code.INVALID_REQUEST, () -> emails.register("pas une adresse", PASSWORD, client));
        assertEquals(1, count("identity_account"));

        // An unverified address never opens the administration.
        var policy = new AdminPolicy(Duration.ofSeconds(60), Duration.ofSeconds(300), 3, Duration.ofSeconds(120), Duration.ofSeconds(300));
        var admin = new PersistentAdminService(sessions, jdbc, manager, new AdminCrypto(adminEnc, adminMac, "cle-locale", random), policy, clock, PAUL);
        // Founder, 12 December 2026: its owner is told to confirm it (instead of « no right »); nothing is given before.
        assertAdmin(AdminException.Code.EMAIL_NOT_VERIFIED, () -> admin.enroll(first, client), "an unproven address is not the founder's");
        assertEquals(0, jdbc.queryForObject("SELECT COUNT(*) FROM admin_grant WHERE gate_hash=?", Integer.class, gate),
                "no grant for an unproven address");

        // The forgotten-password code reaches the address: it is verified from then on.
        UUID reset = emails.startReset(PAUL, client);
        try (SessionGrant grant = emails.confirmReset(reset, mailbox.code(), NEW_PASSWORD, client)) { assertEquals(account, grant.accountId()); }
        assertTrue(sessions.hasVerifiedEmail(account, PAUL));

        // Five openings per address per hour, counted even when they are refused.
        for (int i = 0; i < 4; i++) {
            try (SessionGrant ignored = emails.register("client" + i + ".douala@gmail.com", PASSWORD, client)) { /* other addresses: allowed */ }
        }
        for (int i = 0; i < 3; i++) assertCode(EmailException.Code.EMAIL_ALREADY_USED, () -> emails.register(PAUL, PASSWORD, client));
        assertCode(EmailException.Code.RATE_LIMITED, () -> emails.register(PAUL, PASSWORD, client));
    }

    /** Someone opened an account under Amina's address without proof: Google proves it is hers and takes it back. */
    /** Founder, 21 December 2026: the sign-ups on hold open no new account, by any of the three ways; everyone else still signs in. */
    @Test void theSignUpsOnHoldOpenNoNewAccountByAnyWay() {
        var held = new java.util.concurrent.atomic.AtomicBoolean();
        sessions.askingFirst(service -> {
            if (held.get()) throw new com.waka.controls.ServicePausedException(service);
        });
        UUID account;
        try (SessionGrant grant = emails.register(PAUL, PASSWORD, client)) { account = grant.accountId(); }
        UUID sent = emails.startSignup(AMINA, PASSWORD, client);
        String code = String.valueOf(mailbox.code());
        held.set(true);
        for (org.junit.jupiter.api.function.Executable way : List.<org.junit.jupiter.api.function.Executable>of(
                () -> emails.register("brice.douala@gmail.com", PASSWORD, client),
                () -> emails.register(PAUL, PASSWORD, client),
                () -> emails.startSignup("brice.douala@gmail.com", PASSWORD, client),
                () -> emails.openGoogle("108234567890123456780", "brice.douala@gmail.com", "eyJhbGciOi.eyJzdWIiOi.brice", clock.instant().plusSeconds(3600), client))) {
            assertEquals(com.waka.controls.AppService.SIGN_UPS,
                    assertThrows(com.waka.controls.ServicePausedException.class, way).service());
        }
        assertEquals(1, count("identity_account"), "nobody new");
        try (SessionGrant grant = emails.signIn(PAUL, PASSWORD, client)) { assertEquals(account, grant.accountId()); }
        try (SessionGrant grant = emails.confirmSignup(sent, code.toCharArray(), client)) { assertNotNull(grant.accountId(), "a code already sent keeps its word"); }
    }

    @Test void googleTakesBackAnAccountOpenedUnderTheAddressWithoutProof() {
        UUID account;
        char[] intruder;
        try (SessionGrant grant = emails.register(AMINA, PASSWORD, otherClient)) { account = grant.accountId(); intruder = grant.token().clone(); }
        try (SessionGrant grant = emails.openGoogle("108234567890123456785", AMINA, googleToken(), clock.instant().plusSeconds(600), client)) {
            assertEquals(account, grant.accountId());
            assertEquals(account, sessions.authenticate(grant.token(), client).accountId());
        }
        assertTrue(sessions.hasVerifiedEmail(account, AMINA));
        assertThrows(RuntimeException.class, () -> sessions.authenticate(intruder, otherClient), "the earlier session ended");
        assertCode(EmailException.Code.INVALID_CREDENTIALS, () -> emails.signIn(AMINA, PASSWORD, otherClient), "the earlier password no longer works");

        // A verified account keeps its password when Google is linked.
        char[] paul = open(PAUL);
        try (SessionGrant ignored = emails.openGoogle("108234567890123456786", PAUL, googleToken(), clock.instant().plusSeconds(600), client)) { }
        assertNotNull(sessions.authenticate(paul, client));
        try (SessionGrant ignored = emails.signIn(PAUL, PASSWORD, client)) { }
    }

    @Test void aTakenAddressAnswersTheSameAndCreatesNothing() {
        open(PAUL);
        int sent = mailbox.sent.size();
        UUID second = emails.startSignup(PAUL, NEW_PASSWORD, otherClient);
        assertNotNull(second);
        assertEquals(sent + 1, mailbox.sent.size());
        assertEquals("Tu as déjà un compte Ouimoon", mailbox.last().subject());
        assertFalse(CODE.matcher(mailbox.last().text()).find(), "no code for a taken address");
        assertCode(EmailException.Code.INVALID_CODE, () -> emails.confirmSignup(second, "123456".toCharArray(), otherClient));
        assertEquals(1, count("identity_account"));
        assertCode(EmailException.Code.WEAK_PASSWORD, () -> emails.startSignup(AMINA, "amina.nkoulou".toCharArray(), client));
        assertCode(EmailException.Code.INVALID_REQUEST, () -> emails.startSignup("amina@", PASSWORD, client));
    }

    @Test void wrongCodesExpiryAndCodesPerHourAreLimited() {
        UUID signup = emails.startSignup(PAUL, PASSWORD, client);
        char[] right = mailbox.code();
        char[] wrong = right.clone();
        wrong[0] = wrong[0] == '9' ? '0' : (char) (wrong[0] + 1);
        for (int i = 0; i < 5; i++) assertCode(EmailException.Code.INVALID_CODE, () -> emails.confirmSignup(signup, wrong, client));
        assertCode(EmailException.Code.INVALID_CODE, () -> emails.confirmSignup(signup, right, client), "locked after 5 tries");
        assertCode(EmailException.Code.INVALID_CODE, () -> emails.confirmSignup(signup, "12a456".toCharArray(), client));

        UUID late = emails.startSignup(PAUL, PASSWORD, client);
        char[] lateCode = mailbox.code();
        clock.advance(15 * 60);
        assertCode(EmailException.Code.INVALID_CODE, () -> emails.confirmSignup(late, lateCode, client), "15 minutes only");

        for (int i = 0; i < 3; i++) emails.startSignup(PAUL, PASSWORD, client);
        assertCode(EmailException.Code.RATE_LIMITED, () -> emails.startSignup(PAUL, PASSWORD, client), "5 codes per hour");
        clock.advance(61 * 60);
        assertNotNull(emails.startSignup(PAUL, PASSWORD, client));
        assertEquals(0, count("identity_account"));
    }

    @Test void tenWrongPasswordsLockTheAddressForAWhile() {
        open(PAUL);
        for (int i = 0; i < 10; i++) assertCode(EmailException.Code.INVALID_CREDENTIALS, () -> emails.signIn(PAUL, NEW_PASSWORD, client));
        assertCode(EmailException.Code.RATE_LIMITED, () -> emails.signIn(PAUL, PASSWORD, client), "even the right password waits");
        clock.advance(16 * 60);
        try (SessionGrant grant = emails.signIn(PAUL, PASSWORD, client)) { assertNotNull(grant.accountId()); }
        assertEquals(0, jdbc.queryForObject("SELECT COUNT(*) FROM identity_password_failure WHERE gate_hash=?", Integer.class, gate),
                "a success clears the failures");
    }

    @Test void aNewPasswordEndsEveryOtherSession() {
        char[] first = open(PAUL), second;
        try (SessionGrant grant = emails.signIn(PAUL, PASSWORD, otherClient)) { second = grant.token().clone(); }
        int sent = mailbox.sent.size();
        UUID unknown = emails.startReset(AMINA, client);
        assertNotNull(unknown);
        assertEquals(sent + 1, mailbox.sent.size(), "an unknown address gets an e-mail too, so the answer looks the same");
        assertEquals("Ta demande sur Ouimoon", mailbox.last().subject());
        assertFalse(CODE.matcher(mailbox.last().text()).find(), "without any code");
        assertCode(EmailException.Code.INVALID_CODE, () -> emails.confirmReset(unknown, "123456".toCharArray(), NEW_PASSWORD, client));

        UUID older = emails.startReset(PAUL, client);
        char[] olderCode = mailbox.code();
        UUID reset = emails.startReset(PAUL, client);
        char[] code = mailbox.code();
        assertCode(EmailException.Code.WEAK_PASSWORD, () -> emails.confirmReset(reset, code, "paul.etoa-nouveau".toCharArray(), client));
        assertCode(EmailException.Code.INVALID_CODE, () -> emails.confirmReset(reset, code, NEW_PASSWORD, otherClient), "same device only");
        try (SessionGrant grant = emails.confirmReset(reset, code, NEW_PASSWORD, client)) {
            assertNotNull(sessions.authenticate(grant.token(), client));
        }
        assertThrows(SessionException.class, () -> sessions.authenticate(first, client));
        assertThrows(SessionException.class, () -> sessions.authenticate(second, otherClient));
        assertCode(EmailException.Code.INVALID_CREDENTIALS, () -> emails.signIn(PAUL, PASSWORD, client));
        try (SessionGrant grant = emails.signIn(PAUL, NEW_PASSWORD, client)) { assertNotNull(grant.accountId()); }
        assertCode(EmailException.Code.INVALID_CODE, () -> emails.confirmReset(reset, code, NEW_PASSWORD, client), "used once");
        assertCode(EmailException.Code.INVALID_CODE, () -> emails.confirmReset(older, olderCode, PASSWORD, client), "older codes end too");
        for (int i = 0; i < 3; i++) emails.startReset(PAUL, client);
        assertCode(EmailException.Code.RATE_LIMITED, () -> emails.startReset(PAUL, client), "5 reset codes per hour");
        assertNotNull(emails.startSignup(PAUL, PASSWORD, client), "reset requests do not use up the sign-up codes");
        Arrays.fill(second, '\0');
    }

    @Test void theWithdrawalNumberIsSetWithACodeSentToTheAccountAddress() {
        char[] paul = open(PAUL);
        UUID paulAccount = sessions.authenticate(paul, client).accountId();
        String phone = "+2376" + "9".repeat(7) + "1";
        UUID codeId = emails.startPayoutNumber(paul, client, phone);
        assertEquals(PAUL, mailbox.last().to());
        assertFalse(mailbox.last().text().contains(phone), "the number is masked in the e-mail");
        assertTrue(mailbox.last().text().contains("9991"));
        char[] code = mailbox.code();

        char[] amina = open(AMINA);
        assertCode(EmailException.Code.INVALID_CODE, () -> { emails.confirmPayoutNumber(amina, client, codeId, code); return null; }, "another account's code");
        emails.confirmPayoutNumber(paul, client, codeId, code);
        assertTrue(sessions.isAccountPhone(paulAccount, phone));
        assertEquals(EmailAccounts.Mails.SUBJECT_PAYOUT_DONE,mailbox.last().subject(), "the owner is warned");
        assertCode(EmailException.Code.INVALID_CODE, () -> { emails.confirmPayoutNumber(paul, client, codeId, code); return null; }, "used once");

        assertCode(EmailException.Code.PHONE_ALREADY_USED, () -> emails.startPayoutNumber(amina, client, phone));
        assertCode(EmailException.Code.INVALID_REQUEST, () -> emails.startPayoutNumber(amina, client, "+33612345678"));
        assertCode(EmailException.Code.INVALID_CREDENTIALS, () -> emails.startPayoutNumber("a".repeat(43).toCharArray(), client, phone));
    }

    /**
     * Founder, 16 December 2026 (« verifie que tu as rendu impossible une trafication des chiffres ») : somebody who holds
     * the access to the database, and nothing else, wants a person's withdrawals on their own telephone.
     */
    @Test void aCodeWrittenOrCopiedByHandNeverChangesAWithdrawalNumber() {
        byte[] key = new byte[32];
        random.nextBytes(key);
        com.waka.finance.LedgerGuard.open(jdbc, manager, gate, key, clock);
        char[] paul = open(PAUL), thief = open(AMINA);
        UUID paulAccount = sessions.authenticate(paul, client).accountId(), thiefAccount = sessions.authenticate(thief, client).accountId();
        String mine = "+2376" + "9".repeat(7) + "1", theirs = "+2376" + "9".repeat(7) + "2";
        emails.confirmPayoutNumber(paul, client, emails.startPayoutNumber(paul, client, mine), mailbox.code());
        assertTrue(com.waka.finance.MoneySeals.genuine(jdbc, gate, com.waka.finance.MoneySeals.Kind.PHONE, paulAccount.toString()));

        // They know their own code; its row is given to the other account, with their number.
        UUID own = emails.startPayoutNumber(thief, client, theirs);
        char[] known = mailbox.code();
        assertEquals(1, jdbc.update("UPDATE identity_email_code SET account_id=?,email_mac=(SELECT email_lookup_mac FROM identity_account WHERE gate_hash=? AND id=?) "
                + "WHERE gate_hash=? AND id=?", paulAccount.toString(), gate, paulAccount.toString(), gate, own.toString()));
        assertCode(EmailException.Code.INVALID_CODE, () -> { emails.confirmPayoutNumber(paul, client, own, known); return null; }, "made for another account");
        assertTrue(sessions.isAccountPhone(paulAccount, mine));

        // The known code copied on a code of the other account: same refusal.
        UUID next = emails.startPayoutNumber(paul, client, theirs);
        assertEquals(1, jdbc.update("UPDATE identity_email_code c JOIN identity_email_code k ON k.id=? SET c.code_mac=k.code_mac WHERE c.id=?",
                own.toString(), next.toString()));
        assertCode(EmailException.Code.INVALID_CODE, () -> { emails.confirmPayoutNumber(paul, client, next, known); return null; });

        // The address of the account replaced by theirs, so that the code comes to them.
        clock.advance(61 * 60);
        String address = jdbc.queryForObject("SELECT email_lookup_mac FROM identity_account WHERE gate_hash=? AND id=?", String.class, gate, thiefAccount.toString());
        byte[] cipher = jdbc.queryForObject("SELECT email_cipher FROM identity_account WHERE gate_hash=? AND id=?", byte[].class, gate, thiefAccount.toString());
        jdbc.update("UPDATE identity_account SET email_lookup_mac=REVERSE(email_lookup_mac) WHERE gate_hash=? AND id=?", gate, thiefAccount.toString());
        assertEquals(1, jdbc.update("UPDATE identity_account SET email_lookup_mac=?,email_cipher=? WHERE gate_hash=? AND id=?", address, cipher, gate, paulAccount.toString()));
        int sent = mailbox.sent.size();
        assertCode(EmailException.Code.SERVICE_UNAVAILABLE, () -> emails.startPayoutNumber(paul, client, theirs));
        assertEquals(sent, mailbox.sent.size(), "no code leaves for an address put by hand");
        assertTrue(sessions.isAccountPhone(paulAccount, mine), "the withdrawals still go to the person");
    }

    /** The count of wrong codes erased after each try: the server keeps its own. */
    @Test void aCodeCannotBeGuessedByErasingItsCount() {
        char[] paul = open(PAUL);
        UUID codeId = emails.startPayoutNumber(paul, client, "+2376" + "9".repeat(7) + "1");
        char[] right = mailbox.code(), wrong = right.clone();
        wrong[0] = wrong[0] == '9' ? '0' : (char) (wrong[0] + 1);
        for (int i = 0; i < 5; i++) {
            assertCode(EmailException.Code.INVALID_CODE, () -> { emails.confirmPayoutNumber(paul, client, codeId, wrong); return null; });
            jdbc.update("UPDATE identity_email_code SET attempts=0 WHERE gate_hash=?", gate);
        }
        assertCode(EmailException.Code.INVALID_CODE, () -> { emails.confirmPayoutNumber(paul, client, codeId, right); return null; }, "five tries, not one more");
    }

    @Test void googleOpensTheAccountOfTheSameVerifiedAddress() {
        char[] paul = open(PAUL);
        UUID account = sessions.authenticate(paul, client).accountId();
        try (SessionGrant grant = emails.openGoogle("108234567890123456781", "Paul.Etoa@gmail.com", googleToken(), clock.instant().plusSeconds(600), client)) {
            assertEquals(account, grant.accountId(), "one account, two ways in");
            assertEquals(new PersistentSessionService.SignInMethods(false, true, true, true), sessions.signInMethods(grant.token(), client));
        }
        assertCode(EmailException.Code.EMAIL_ALREADY_USED, () -> emails.openGoogle("108234567890123456782", PAUL, googleToken(),
                clock.instant().plusSeconds(600), client), "another Google account cannot take the address");

        UUID fresh;
        try (SessionGrant grant = emails.openGoogle("108234567890123456783", AMINA, googleToken(), clock.instant().plusSeconds(600), client)) {
            fresh = grant.accountId();
        }
        assertNotEquals(account, fresh);
        assertTrue(sessions.hasVerifiedEmail(fresh, AMINA), "the Google address is kept to send codes");
        assertCode(EmailException.Code.INVALID_CREDENTIALS, () -> emails.signIn(AMINA, PASSWORD, client), "no password until one is chosen");
        String token = googleToken();
        try (SessionGrant ignored = emails.openGoogle("108234567890123456783", AMINA, token, clock.instant().plusSeconds(600), client)) {
            assertCode(EmailException.Code.INVALID_CREDENTIALS, () -> emails.openGoogle("108234567890123456783", AMINA, token,
                    clock.instant().plusSeconds(600), client), "a Google token works once");
        }
        try (SessionGrant grant = emails.openGoogle("108234567890123456784", null, googleToken(), clock.instant().plusSeconds(600), client)) {
            assertFalse(sessions.hasVerifiedEmail(grant.accountId(), AMINA));
        }
    }

    @Test void onlyTheFounderAddressCanOpenTheAdministration() {
        var policy = new AdminPolicy(Duration.ofSeconds(60), Duration.ofSeconds(300), 3, Duration.ofSeconds(120), Duration.ofSeconds(300));
        var admin = new PersistentAdminService(sessions, jdbc, manager, new AdminCrypto(adminEnc, adminMac, "cle-locale", random), policy, clock,
                " Fondateur.Ouimoon@Gmail.com ");
        char[] amina = open(AMINA);
        assertAdmin(AdminException.Code.NOT_AUTHORIZED, () -> admin.open(amina, client, "123456"));
        assertAdmin(AdminException.Code.NOT_AUTHORIZED, () -> admin.enroll(amina, client));
        assertEquals(0, jdbc.queryForObject("SELECT COUNT(*) FROM admin_grant WHERE gate_hash=?", Integer.class, gate));

        // Same order as the administration app: the code first, then the enrollment it asks for (4 December 2026).
        char[] founder = open(FOUNDER);
        assertAdmin(AdminException.Code.ENROLLMENT_REQUIRED, () -> admin.open(founder, client, "123456"));
        assertNotNull(admin.enroll(founder, client).secret(), "the second factor is still required");
        assertEquals(AdminFunction.values().length, jdbc.queryForObject(
                "SELECT COUNT(*) FROM admin_grant WHERE gate_hash=? AND granted_by='FOUNDER_BOOTSTRAP'", Integer.class, gate));
        assertAdmin(AdminException.Code.NOT_AUTHORIZED, () -> admin.enroll(amina, client), "still nobody else");

        var withoutFounder = new PersistentAdminService(sessions, jdbc, manager, new AdminCrypto(adminEnc, adminMac, "cle-locale", random), policy, clock, null);
        assertAdmin(AdminException.Code.NOT_AUTHORIZED, () -> withoutFounder.enroll(amina, client));
    }

    @Test void withoutAnEmailServiceCodesAnswerUnavailable() {
        byte[] enc = new byte[32], mac = new byte[32];
        random.nextBytes(enc); random.nextBytes(mac);
        var silent = new EmailAccounts(sessions, new ProfileCrypto(enc, mac, "email-local", random), new PasswordHasher(1_000, random),
                null, EmailAccounts.Policy.standard(), random);
        assertFalse(silent.sending());
        assertCode(EmailException.Code.SERVICE_UNAVAILABLE, () -> silent.startSignup(PAUL, PASSWORD, client));
        assertCode(EmailException.Code.SERVICE_UNAVAILABLE, () -> silent.startReset(PAUL, client));
        var broken = new EmailAccounts(sessions, new ProfileCrypto(enc, mac, "email-local", random), new PasswordHasher(1_000, random),
                message -> { throw new IllegalStateException("EMAIL_NOT_SENT"); }, EmailAccounts.Policy.standard(), random);
        assertCode(EmailException.Code.SERVICE_UNAVAILABLE, () -> broken.startSignup(PAUL, PASSWORD, client));
        Arrays.fill(enc, (byte) 0); Arrays.fill(mac, (byte) 0);
    }

    /** Simulation of 5 December 2026 (E8): every limit on codes says when to try again, in whole seconds. */
    @Test void theLimitOfAnAddressSaysWhenItsOldestCodeLeavesTheHour() {
        for (int i = 0; i < 5; i++) {
            emails.startSignup(PAUL, PASSWORD, client);
            clock.advance(60);
        }
        // Five codes at 0, 1, 2, 3 and 4 minutes; now 5 minutes: the first leaves the hour in 55 minutes.
        assertEquals(3_300, retryAfter(() -> emails.startSignup(PAUL, PASSWORD, client)));
        assertEquals(3_300, retryAfter(() -> emails.register(PAUL, PASSWORD, otherClient)), "the same limit for an opening");
        for (int i = 0; i < 5; i++) emails.startReset(AMINA, client);
        assertEquals(3_600, retryAfter(() -> emails.startReset(AMINA, client)));
        clock.advance(3_300);
        assertNotNull(emails.startSignup(PAUL, PASSWORD, client), "free again at the time it said");
    }

    /**
     * E8: whatever the devices and network addresses, the service sends at most so many code e-mails. Review M1: the
     * last part of the budget is kept for deletion codes (here 3 ordinary e-mails an hour and 5 a day, 4 and 6 in all).
     */
    @Test void theServiceWideBudgetCapsCodeEmailsKeepsAReserveForDeletionsAndGivesBackWhatNeverLeft() {
        byte[] enc = new byte[32], mac = new byte[32];
        random.nextBytes(enc); random.nextBytes(mac);
        var budget = new EmailBudget(clock::millis, 4, 6, 20, 1, 1);
        var vault = new ProfileCrypto(enc, mac, "email-local", random);
        var budgeted = new EmailAccounts(sessions, vault, new PasswordHasher(1_000, random), mailbox, EmailAccounts.Policy.standard(), random, budget);
        var failing = new EmailAccounts(sessions, vault, new PasswordHasher(1_000, random),
                message -> { throw new IllegalStateException("EMAIL_NOT_SENT"); }, EmailAccounts.Policy.standard(), random, budget);
        // The deletion code is sent to the account's address, which only this vault can read: open it with the same vault.
        var opener = new EmailAccounts(sessions, vault, new PasswordHasher(1_000, random), mailbox, EmailAccounts.Policy.standard(), random);
        char[] grace;
        try (SessionGrant grant = opener.confirmSignup(opener.startSignup("grace.ndongo@gmail.com", PASSWORD, client), mailbox.code(), client)) {
            grace = grant.token().clone();
        }
        try {
            int sent = mailbox.sent.size();
            assertNotNull(budgeted.startSignup(PAUL, PASSWORD, client));
            assertCode(EmailException.Code.SERVICE_UNAVAILABLE, () -> failing.startSignup(AMINA, PASSWORD, client));
            assertNotNull(budgeted.startReset(AMINA, client), "an e-mail that never left does not use the budget");
            assertNotNull(budgeted.startSignup("blaise.mvondo@gmail.com", PASSWORD, otherClient));
            assertEquals(3_600, retryAfter(() -> budgeted.startSignup("estelle.abena@gmail.com", PASSWORD, client)));
            assertEquals(3_600, retryAfter(() -> budgeted.startReset(PAUL, otherClient)));
            assertNotNull(budgeted.startDeletion(grace, client), "a deletion code uses the reserve the other e-mails cannot reach");
            int codes = jdbc.queryForObject("SELECT COUNT(*) FROM identity_email_code WHERE gate_hash=?", Integer.class, gate);
            assertFalse(budgeted.sendRequestNoAccount("yannick.essomba@gmail.com"), "the agents' request e-mails count too");
            assertEquals(3_600, retryAfter(() -> budgeted.startDeletion(grace, client)), "past the whole budget nothing leaves");
            assertEquals(sent + 4, mailbox.sent.size(), "nothing left past the budget");
            assertEquals(codes, jdbc.queryForObject("SELECT COUNT(*) FROM identity_email_code WHERE gate_hash=?", Integer.class, gate),
                    "and no code was kept for it");
            clock.advance(3_600);
            assertTrue(budgeted.sendRequestNoAccount("yannick.essomba@gmail.com"));
            assertNotNull(budgeted.startReset(PAUL, otherClient));
            // Six in the day: the first leaves the day 23 hours from now.
            assertEquals(82_800, retryAfter(() -> budgeted.startSignup("estelle.abena@gmail.com", PASSWORD, client)));
            assertEquals(sent + 6, mailbox.sent.size());
        } finally { Arrays.fill(enc, (byte) 0); Arrays.fill(mac, (byte) 0); Arrays.fill(grace, (char) 0); }
    }

    // ---- Helpers ----

    private static long retryAfter(Supplier<?> operation) {
        EmailException refused = assertThrows(EmailException.class, operation::get);
        assertEquals(EmailException.Code.RATE_LIMITED, refused.code());
        return refused.retryAfterSeconds();
    }

    /** A confirmed account and the token of its first session. */
    private char[] open(String email) {
        UUID signup = emails.startSignup(email, PASSWORD, client);
        try (SessionGrant grant = emails.confirmSignup(signup, mailbox.code(), client)) { return grant.token().clone(); }
    }
    private String googleToken() { return "jeton-google-" + UUID.randomUUID(); }
    private int count(String table) {
        if (!table.equals("identity_account")) throw new IllegalArgumentException();
        return jdbc.queryForObject("SELECT COUNT(*) FROM identity_account WHERE gate_hash=?", Integer.class, gate);
    }
    private static void assertCode(EmailException.Code code, Supplier<?> operation) { assertCode(code, operation, null); }
    private static void assertCode(EmailException.Code code, Supplier<?> operation, String why) {
        assertEquals(code, assertThrows(EmailException.class, operation::get, why).code(), why);
    }
    private static void assertAdmin(AdminException.Code code, Supplier<?> operation) { assertAdmin(code, operation, null); }
    private static void assertAdmin(AdminException.Code code, Supplier<?> operation, String why) {
        assertEquals(code, assertThrows(AdminException.class, operation::get, why).code(), why);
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
    private static final class MutableClock extends Clock {
        private final AtomicReference<Instant> time = new AtomicReference<>(Instant.parse("2026-12-04T09:00:00Z"));
        @Override public ZoneId getZone() { return ZoneOffset.UTC; }
        @Override public Clock withZone(ZoneId zone) { if (!ZoneOffset.UTC.equals(zone)) throw new IllegalArgumentException(); return this; }
        @Override public Instant instant() { return time.get(); }
        void advance(long seconds) { time.updateAndGet(value -> value.plusSeconds(seconds)); }
    }
}
