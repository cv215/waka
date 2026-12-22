package com.waka.identity.session;

import com.waka.finance.LedgerGuard;
import com.waka.finance.MoneySeals;
import com.waka.identity.admin.AdminCrypto;
import com.waka.identity.admin.AdminException;
import com.waka.identity.admin.AdminPolicy;
import com.waka.identity.admin.AdminTeam;
import com.waka.identity.admin.PersistentAdminService;
import com.waka.identity.admin.StaffPost;
import com.waka.identity.email.EmailException;
import com.waka.identity.email.EmailSender;
import com.waka.identity.email.PasswordHasher;
import com.waka.identity.otp.OtpCrypto;
import com.waka.identity.otp.PersistedOtpProofVerifier;
import com.waka.identity.profile.ProfileCrypto;
import java.security.SecureRandom;
import java.time.Clock;
import java.time.Duration;
import java.time.Instant;
import java.time.ZoneId;
import java.time.ZoneOffset;
import java.util.ArrayList;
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
 * K81 on real MySQL (opt-in): the address of an account seen, confirmed and changed by the person, and every way somebody
 * else could use it to take the account, its money or its rights. Random keys give each run its own namespace; e-mails are
 * captured in memory, never sent.
 */
@EnabledIfEnvironmentVariable(named = "WAKA_VERIFY_MYSQL", matches = "true")
class AccountEmailMySqlVerificationTest {
    private record Person(char[] token, UUID account, UUID session) { }
    private static final Pattern CODE = Pattern.compile("(?m)^([0-9]{6})$");
    private static final String TYPO = "paul.etoa@gmial.com", PAUL = "paul.etoa@gmail.com", AMINA = "amina.nkoulou@yahoo.fr";
    private static final String FOUNDER = "fondateur.ouimoon@gmail.com", GRACE = "grace.ndongo@gmail.com";
    private static final char[] PASSWORD = "Soleil de Kribi 7".toCharArray(), OTHER = "Chutes de la Lobe 9".toCharArray();
    private static final String PHONE = "+237699999991", THEIRS = "+237699999992";
    private static final AdminPolicy POLICY = new AdminPolicy(Duration.ofMinutes(30), Duration.ofHours(2), 5, Duration.ofMinutes(2), Duration.ofMinutes(5));
    private final String client = UUID.randomUUID().toString(), otherClient = UUID.randomUUID().toString();
    private final SecureRandom random = new SecureRandom();
    private final byte[] sealKey = new byte[32], adminEnc = new byte[32], adminMac = new byte[32];
    private JdbcTemplate jdbc;
    private DataSourceTransactionManager manager;
    private MutableClock clock;
    private Mailbox mailbox;
    private PersistentSessionService sessions;
    private ProfileCrypto vault;
    private EmailBudget budget;
    private EmailAccounts emails;
    private PersistentAdminService admin;
    private AdminTeam team;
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
        byte[] otpMac = new byte[32], otpEnc = new byte[32], lookup = new byte[32], vaultEnc = new byte[32], vaultMac = new byte[32];
        for (byte[] key : new byte[][] { otpMac, otpEnc, lookup, vaultEnc, vaultMac, sealKey, adminEnc, adminMac }) random.nextBytes(key);
        clock = new MutableClock(); mailbox = new Mailbox();
        sessions = new PersistentSessionService(jdbc, manager, new PersistedOtpProofVerifier(jdbc, new OtpCrypto(otpMac, otpEnc, random), clock),
                new SessionCrypto(lookup, random), new SessionPolicy(Duration.ofDays(30), Duration.ofDays(10)), clock);
        gate = sessions.identityGateHash();
        vault = new ProfileCrypto(vaultEnc, vaultMac, "email-local", random);
        budget = EmailBudget.standard(clock::millis);
        emails = accounts(mailbox, budget);
        admin = new PersistentAdminService(sessions, jdbc, manager, new AdminCrypto(adminEnc, adminMac, "cle-locale", random), POLICY, clock, FOUNDER);
        team = new AdminTeam(admin, mailbox);
        // As on the server: every value that opens an account carries its seal.
        LedgerGuard.open(jdbc, manager, gate, sealKey, clock);
    }

    private EmailAccounts accounts(EmailSender sender, EmailBudget sending) {
        return new EmailAccounts(sessions, vault, new PasswordHasher(1_000, random), sender, EmailAccounts.Policy.standard(), random, sending, FOUNDER);
    }

    @AfterEach void cleanOnlyOurRandomNamespace() {
        if (jdbc == null || gate == null) return;
        List<String> refs = new ArrayList<>(jdbc.queryForList("SELECT id FROM identity_account WHERE gate_hash=?", String.class, gate));
        refs.addAll(jdbc.queryForList("SELECT id FROM admin_invitation WHERE gate_hash=?", String.class, gate));
        for (String ref : refs) jdbc.update("DELETE FROM audit_event WHERE object_ref=? OR actor_ref=?", ref, ref);
        for (String table : List.of("ledger_entry", "money_seal", "ledger_alarm", "ledger_checkpoint", "ledger_late_seal", "admin_staff_post", "admin_invitation",
                "admin_session", "admin_totp", "admin_grant", "identity_email_code", "identity_password_failure", "identity_session_recovery",
                "identity_session", "identity_account", "identity_google_token_use", "identity_session_gate")) {
            jdbc.update("DELETE FROM " + table + " WHERE gate_hash=?", gate);
        }
    }

    // ---- Seen and confirmed ----

    @Test void thePersonSeesTheirOwnAddressAndWhetherItIsConfirmed() {
        Person paul = register(TYPO, client), amina = register(AMINA, otherClient);
        assertEquals(new EmailAccounts.OwnAddress(TYPO, false, true, EmailAccounts.Proof.PASSWORD, null), emails.ownAddress(paul.token, client));
        assertEquals(new EmailAccounts.OwnAddress(AMINA, false, true, EmailAccounts.Proof.PASSWORD, null), emails.ownAddress(amina.token, otherClient));
        assertCode(EmailException.Code.INVALID_CREDENTIALS, () -> emails.ownAddress(paul.token, otherClient), "a session copied on another device");
        assertCode(EmailException.Code.INVALID_CREDENTIALS, () -> emails.ownAddress("a".repeat(43).toCharArray(), client));

        Person grace = google("108234567890123456781", GRACE);
        assertEquals(new EmailAccounts.OwnAddress(GRACE, true, true, EmailAccounts.Proof.GOOGLE, null), emails.ownAddress(grace.token, client));
        Person none = google("108234567890123456782", null);
        assertEquals(new EmailAccounts.OwnAddress(null, false, false, null, null), emails.ownAddress(none.token, client));
        assertFalse(emails.ownAddress(paul.token, client).toString().contains("@"), "never in a log");

        // Marked confirmed in the database: it is not.
        jdbc.update("UPDATE identity_account SET email_verified_at=created_at WHERE gate_hash=? AND id=?", gate, paul.account.toString());
        assertFalse(emails.ownAddress(paul.token, client).confirmed());
    }

    @Test void theAddressIsConfirmedByTheCodeItReceives() {
        Person paul = register(PAUL, client), amina = register(AMINA, client);
        UUID id = emails.startAddressConfirmation(paul.token, client, null);
        assertEquals(PAUL, mailbox.last().to());
        assertFalse(mailbox.last().text().contains("http"), "no link in a code e-mail");
        char[] code = mailbox.code();
        assertFalse(jdbc.queryForObject("SELECT code_mac FROM identity_email_code WHERE id=?", String.class, id.toString()).contains(new String(code)));

        assertCode(EmailException.Code.INVALID_CODE, run(() -> emails.confirmAddress(amina.token, client, id, code)), "the code of somebody else");
        assertCode(EmailException.Code.INVALID_CODE, run(() -> emails.confirmAddress(paul.token, client, id, wrong(code))));
        assertCode(EmailException.Code.INVALID_CODE, run(() -> emails.confirmAddressChange(paul.token, client, id, code)), "not the code of a change");
        assertCode(EmailException.Code.INVALID_CODE, run(() -> emails.confirmAddress(paul.token, client, UUID.randomUUID(), code)));
        assertFalse(emails.ownAddress(paul.token, client).confirmed());
        emails.confirmAddress(paul.token, client, id, code);
        assertTrue(emails.ownAddress(paul.token, client).confirmed());
        assertTrue(MoneySeals.genuine(jdbc, gate, MoneySeals.Kind.EMAIL_PROVEN, paul.account.toString()));
        assertCode(EmailException.Code.INVALID_CODE, run(() -> emails.confirmAddress(paul.token, client, id, code)), "a code works once");
        assertCode(EmailException.Code.EMAIL_ALREADY_CONFIRMED, () -> emails.startAddressConfirmation(paul.token, client, null));
        assertCode(EmailException.Code.NO_EMAIL, () -> emails.startAddressConfirmation(google("108234567890123456782", null).token, client, null));

        UUID late = emails.startAddressConfirmation(amina.token, client, null);
        char[] lateCode = mailbox.code();
        clock.advance(15 * 60);
        assertCode(EmailException.Code.INVALID_CODE, run(() -> emails.confirmAddress(amina.token, client, late, lateCode)), "fifteen minutes, not more");
        for (int i = 1; i < 5; i++) emails.startAddressConfirmation(amina.token, client, null);
        assertEquals(45 * 60, retryAfter(() -> emails.startAddressConfirmation(amina.token, client, null)), "five codes an hour");
    }

    // ---- Changed ----

    @Test void anAddressTypedWrongIsReplacedOnceTheCodeOfTheNewOneIsTyped() {
        Person paul = register(TYPO, client);
        int sent = mailbox.sent.size();
        UUID id = emails.startAddressChange(paul.token, client, " Paul.Etoa@Gmail.com ", PASSWORD, null);
        assertEquals(PAUL, mailbox.last().to());
        assertFalse(mailbox.last().text().contains("http"));
        char[] code = mailbox.code();
        assertEquals(TYPO, emails.ownAddress(paul.token, client).email(), "nothing changes before the code");
        assertCode(EmailException.Code.INVALID_CODE, run(() -> emails.confirmAddressChange(paul.token, client, id, wrong(code))));
        assertCode(EmailException.Code.INVALID_CODE, run(() -> emails.confirmAddress(paul.token, client, id, code)), "not the code of a confirmation");
        emails.confirmAddressChange(paul.token, client, id, code);

        var own = emails.ownAddress(paul.token, client);
        assertEquals(PAUL, own.email());
        assertTrue(own.confirmed());
        assertEquals(sent + 1, mailbox.sent.size(), "an address never confirmed may be a stranger's: it is told nothing");
        assertCode(EmailException.Code.INVALID_CODE, run(() -> emails.confirmAddressChange(paul.token, client, id, code)), "a code works once");
        try (SessionGrant grant = emails.signIn(PAUL, PASSWORD, client)) { assertEquals(paul.account, grant.accountId()); }
        assertCode(EmailException.Code.INVALID_CREDENTIALS, () -> emails.signIn(TYPO, PASSWORD, client));
        // The forgotten password, impossible before, now works.
        UUID reset = emails.startReset(PAUL, client);
        try (SessionGrant grant = emails.confirmReset(reset, mailbox.code(), OTHER, client)) { assertEquals(paul.account, grant.accountId()); }
        // The former address is free again.
        assertNotEquals(paul.account, register(TYPO, otherClient).account);
        assertEquals(1, jdbc.queryForObject("SELECT COUNT(*) FROM audit_event WHERE event_type='ACCOUNT_EMAIL_CHANGED' AND object_ref=? AND reason_code='WAS_NOT_CONFIRMED'",
                Integer.class, paul.account.toString()));
    }

    @Test void theFormerConfirmedAddressIsToldAndTheOtherSessionsEnd() {
        Person paul = signUp(PAUL, client), elsewhere = signIn(PAUL, otherClient), amina = signUp(AMINA, otherClient);
        UUID id = emails.startAddressChange(paul.token, client, GRACE, PASSWORD, null);
        emails.confirmAddressChange(paul.token, client, id, mailbox.code());
        assertEquals(PAUL, mailbox.last().to());
        assertEquals("L'adresse de ton compte Ouimoon a changé", mailbox.last().subject());
        String told = mailbox.last().text();
        assertFalse(told.contains("http") || told.contains(GRACE) || CODE.matcher(told).find(), "no link, no code, not the new address");
        assertEquals(paul.account, sessions.authenticate(paul.token, client).accountId(), "signed in here");
        assertThrows(SessionException.class, () -> sessions.authenticate(elsewhere.token, otherClient), "and nowhere else");
        assertEquals(amina.account, sessions.authenticate(amina.token, otherClient).accountId(), "nobody else is concerned");
    }

    @Test void aSessionLeftOpenIsNotEnough() {
        Person paul = signUp(PAUL, client);
        int sent = mailbox.sent.size();
        assertCode(EmailException.Code.WRONG_PROOF, () -> emails.startAddressChange(paul.token, client, AMINA, OTHER, null));
        assertCode(EmailException.Code.INVALID_REQUEST, () -> emails.startAddressChange(paul.token, client, AMINA, new char[0], null));
        // Even the Google account linked to this account is not the proof: it has a password.
        emails.linkGoogle(paul.token, client, PASSWORD, "108234567890123456783", googleToken(), clock.instant().plusSeconds(3_600));
        assertCode(EmailException.Code.PROOF_NEEDED, () -> emails.startAddressChange(paul.token, client, AMINA, "108234567890123456783", googleToken(),
                clock.instant().plusSeconds(3_600), null));
        assertCode(EmailException.Code.INVALID_CREDENTIALS, () -> emails.startAddressChange(paul.token, otherClient, AMINA, PASSWORD, null), "another device");
        assertEquals(sent, mailbox.sent.size(), "nothing leaves without the proof");
        // Ten wrong passwords, then the address is locked, here and at the sign-in.
        for (int i = 0; i < 10; i++) assertCode(EmailException.Code.WRONG_PROOF, () -> emails.startAddressChange(paul.token, client, AMINA, OTHER, null));
        assertEquals(15 * 60, retryAfter(() -> emails.startAddressChange(paul.token, client, AMINA, PASSWORD, null)));
        assertCode(EmailException.Code.RATE_LIMITED, () -> emails.signIn(PAUL, PASSWORD, client));
        clock.advance(15 * 60);
        assertNotNull(emails.startAddressChange(paul.token, client, AMINA, PASSWORD, null));
        assertEquals(PAUL, emails.ownAddress(paul.token, client).email());
    }

    /** Whoever holds the open session could link their own Google account, and keep the account even after a new password. */
    @Test void aGoogleAccountIsLinkedWithThePasswordOfTheAccount() {
        String theirs = "108234567890123456783", his = "108234567890123456784";
        Person paul = signUp(PAUL, client);
        Instant until = clock.instant().plusSeconds(3_600);
        String token = googleToken();
        assertCode(EmailException.Code.PROOF_NEEDED, run(() -> emails.linkGoogle(paul.token, client, null, theirs, token, until)), "an app that does not ask for it");
        assertEquals(0, failures(), "no password was tried");
        assertCode(EmailException.Code.INVALID_CREDENTIALS, run(() -> emails.linkGoogle(paul.token, otherClient, PASSWORD, theirs, token, until)), "another device");
        for (int i = 0; i < 10; i++) assertCode(EmailException.Code.WRONG_PROOF, run(() -> emails.linkGoogle(paul.token, client, OTHER, theirs, token, until)));
        assertEquals(15 * 60, retryAfter(() -> { emails.linkGoogle(paul.token, client, PASSWORD, theirs, token, until); return null; }));
        assertCode(EmailException.Code.RATE_LIMITED, () -> emails.signIn(PAUL, PASSWORD, client), "counted with the failed sign-ins");
        assertCode(EmailException.Code.RATE_LIMITED, () -> emails.startAddressChange(paul.token, client, AMINA, PASSWORD, null));
        assertFalse(sessions.signInMethods(paul.token, client).google());
        assertNotEquals(paul.account, google(theirs, null).account, "their Google account opens their own account");

        clock.advance(15 * 60);
        // A password of theirs, put by hand in the database, is not the one of the account.
        String kept = jdbc.queryForObject("SELECT password_hash FROM identity_account WHERE gate_hash=? AND id=?", String.class, gate, paul.account.toString());
        jdbc.update("UPDATE identity_account SET password_hash=? WHERE gate_hash=? AND id=?", new PasswordHasher(1_000, random).hash(OTHER), gate, paul.account.toString());
        assertCode(EmailException.Code.WRONG_PROOF, run(() -> emails.linkGoogle(paul.token, client, OTHER, his, token, until)));
        jdbc.update("UPDATE identity_account SET password_hash=? WHERE gate_hash=? AND id=?", kept, gate, paul.account.toString());
        // A Google account that opens another account stays there.
        assertEquals(SessionException.Code.GOOGLE_ALREADY_USED,
                assertThrows(SessionException.class, () -> emails.linkGoogle(paul.token, client, PASSWORD, theirs, googleToken(), until)).code());
        // Without EmailAccounts nobody checks the password: nothing is linked.
        assertThrows(SessionException.class, () -> sessions.linkGoogle(paul.token, client, his, googleToken(), until));
        assertFalse(sessions.signInMethods(paul.token, client).google());

        emails.linkGoogle(paul.token, client, PASSWORD, his, token, until);
        assertEquals(0, failures());
        assertEquals(paul.account, google(his, null).account, "both open it");
        assertEquals(paul.account, signIn(PAUL, client).account);
    }

    @Test void anAccountWithoutAPasswordLinksGoogleAsBefore() {
        Person grace = google("108234567890123456781", GRACE);
        Instant until = clock.instant().plusSeconds(3_600);
        emails.linkGoogle(grace.token, client, null, "108234567890123456781", googleToken(), until);
        assertEquals(SessionException.Code.ALREADY_LINKED,
                assertThrows(SessionException.class, () -> emails.linkGoogle(grace.token, client, null, "108234567890123456784", googleToken(), until)).code());
        // An account of the first weeks, opened with a number: neither password nor Google.
        jdbc.update("UPDATE identity_account SET google_lookup_mac=NULL,google_linked_at=NULL WHERE gate_hash=? AND id=?", gate, grace.account.toString());
        emails.linkGoogle(grace.token, client, null, "108234567890123456784", googleToken(), until);
        assertEquals(grace.account, google("108234567890123456784", null).account);
        // The other way round: a password is only ever added with the code sent to the address, and every open session ends.
        UUID reset = emails.startReset(GRACE, client);
        assertEquals(GRACE, mailbox.last().to());
        try (SessionGrant grant = emails.confirmReset(reset, mailbox.code(), PASSWORD, client)) { assertEquals(grace.account, grant.accountId()); }
        assertThrows(SessionException.class, () -> sessions.authenticate(grace.token, client));
    }

    private int failures() { return jdbc.queryForObject("SELECT COUNT(*) FROM identity_password_failure WHERE gate_hash=?", Integer.class, gate); }

    @Test void anAccountWithoutAPasswordGivesItsOwnGoogleAccountOnce() {
        Person grace = google("108234567890123456781", GRACE);
        Instant until = clock.instant().plusSeconds(3_600);
        assertCode(EmailException.Code.PROOF_NEEDED, () -> emails.startAddressChange(grace.token, client, PAUL, PASSWORD, null));
        assertCode(EmailException.Code.WRONG_PROOF, () -> emails.startAddressChange(grace.token, client, PAUL, "108234567890123456784", googleToken(), until, null),
                "another Google account");
        String token = googleToken();
        UUID id = emails.startAddressChange(grace.token, client, PAUL, "108234567890123456781", token, until, null);
        assertEquals(PAUL, mailbox.last().to());
        char[] code = mailbox.code();
        assertCode(EmailException.Code.WRONG_PROOF, () -> emails.startAddressChange(grace.token, client, PAUL, "108234567890123456781", token, until, null),
                "a Google proof works once");
        emails.confirmAddressChange(grace.token, client, id, code);
        assertEquals(PAUL, emails.ownAddress(grace.token, client).email());
        assertEquals(GRACE, mailbox.last().to(), "the former address, confirmed by Google, is told");
        // Google still opens the same account.
        assertEquals(grace.account, google("108234567890123456781", GRACE).account);
        assertEquals(PAUL, emails.ownAddress(google("108234567890123456781", GRACE).token, client).email());
    }

    @Test void aTakenAddressAnswersTheSameAndSaysSoOnlyToItsOwner() {
        Person paul = signUp(PAUL, client), amina = signUp(AMINA, otherClient);
        int sent = mailbox.sent.size();
        UUID id = emails.startAddressChange(paul.token, client, AMINA, PASSWORD, null);
        assertNotNull(id, "the same answer as a free address");
        assertEquals(sent + 1, mailbox.sent.size());
        assertEquals(AMINA, mailbox.last().to());
        assertFalse(CODE.matcher(mailbox.last().text()).find(), "no code leaves");
        assertFalse(mailbox.last().text().contains(PAUL), "nor who asked");
        for (String guess : List.of("000000", "123456")) {
            assertCode(EmailException.Code.INVALID_CODE, run(() -> emails.confirmAddressChange(paul.token, client, id, guess.toCharArray())));
        }
        assertEquals(PAUL, emails.ownAddress(paul.token, client).email());
        assertEquals(AMINA, emails.ownAddress(amina.token, otherClient).email());

        // Free when the code left, taken when it comes back.
        UUID late = emails.startAddressChange(paul.token, client, GRACE, PASSWORD, null);
        char[] code = mailbox.code();
        register(GRACE, otherClient);
        assertCode(EmailException.Code.EMAIL_ALREADY_USED, run(() -> emails.confirmAddressChange(paul.token, client, late, code)));
        assertEquals(PAUL, emails.ownAddress(paul.token, client).email());
        assertEquals(paul.account, signIn(PAUL, client).account);
    }

    @Test void valuesThatAreNotAnAddressAreRefused() {
        Person paul = register(TYPO, client);
        for (String bad : new String[] { null, "", "   ", "paul.etoa", "paul@", "@gmail.com", "paul etoa@gmail.com", "a".repeat(400) + "@gmail.com", "paul.etoa@gmail.com\nBcc: x@y.cm" }) {
            assertCode(EmailException.Code.INVALID_REQUEST, () -> emails.startAddressChange(paul.token, client, bad, PASSWORD, null), "refused: " + bad);
        }
        assertCode(EmailException.Code.EMAIL_UNCHANGED, () -> emails.startAddressChange(paul.token, client, "PAUL.ETOA@gmial.com", PASSWORD, null));
        assertCode(EmailException.Code.NO_EMAIL, () -> emails.startAddressChange(google("108234567890123456782", null).token, client, PAUL, PASSWORD, null));
        assertEquals(0, jdbc.queryForObject("SELECT COUNT(*) FROM identity_email_code WHERE gate_hash=? AND purpose='CHANGE'", Integer.class, gate));
    }

    @Test void theCodesAreFewShortLivedAndForThisAccountOnly() {
        Person paul = signUp(PAUL, client), amina = signUp(AMINA, client);
        UUID id = emails.startAddressChange(paul.token, client, GRACE, PASSWORD, null);
        char[] code = mailbox.code();
        assertCode(EmailException.Code.INVALID_CODE, run(() -> emails.confirmAddressChange(amina.token, client, id, code)), "somebody else's code");
        for (int i = 0; i < 5; i++) {
            assertCode(EmailException.Code.INVALID_CODE, run(() -> emails.confirmAddressChange(paul.token, client, id, wrong(code))));
            jdbc.update("UPDATE identity_email_code SET attempts=0 WHERE gate_hash=?", gate);
        }
        assertCode(EmailException.Code.INVALID_CODE, run(() -> emails.confirmAddressChange(paul.token, client, id, code)), "five tries, not one more");

        UUID late = emails.startAddressChange(paul.token, client, GRACE, PASSWORD, null);
        char[] lateCode = mailbox.code();
        clock.advance(15 * 60);
        assertCode(EmailException.Code.INVALID_CODE, run(() -> emails.confirmAddressChange(paul.token, client, late, lateCode)), "fifteen minutes, not more");
        // Address after address: five e-mails an hour for one account.
        for (int i = 1; i <= 3; i++) emails.startAddressChange(paul.token, client, "paul.etoa" + i + "@gmail.com", PASSWORD, null);
        int sent = mailbox.sent.size();
        assertEquals(45 * 60, retryAfter(() -> emails.startAddressChange(paul.token, client, "paul.etoa4@gmail.com", PASSWORD, null)));
        // And five for one address, whoever asks: grace.ndongo has had two.
        for (int i = 0; i < 3; i++) emails.startAddressChange(amina.token, client, GRACE, PASSWORD, null);
        assertTrue(retryAfter(() -> emails.startAddressChange(amina.token, client, GRACE, PASSWORD, null)) > 0);
        assertEquals(sent + 3, mailbox.sent.size(), "nothing leaves past the limits");
    }

    @Test void theServiceWideBudgetCountsTheseEmailsAndAFailedOneChangesNothing() {
        Person paul = register(TYPO, client);
        var small = new EmailBudget(clock::millis, 2, 3, 20, 1, 1);
        var limited = accounts(mailbox, small);
        assertNotNull(limited.startAddressConfirmation(paul.token, client, null));
        assertEquals(3_600, retryAfter(() -> limited.startAddressChange(paul.token, client, PAUL, PASSWORD, null)), "one kept for the deletions");
        assertEquals(3_600, retryAfter(() -> limited.startAddressConfirmation(paul.token, client, null)));
        var failing = accounts(message -> { throw new IllegalStateException("EMAIL_NOT_SENT"); }, budget);
        assertCode(EmailException.Code.SERVICE_UNAVAILABLE, () -> failing.startAddressChange(paul.token, client, PAUL, PASSWORD, null));
        var none = accounts(null, budget);
        assertCode(EmailException.Code.SERVICE_UNAVAILABLE, () -> none.startAddressChange(paul.token, client, PAUL, PASSWORD, null));
        assertCode(EmailException.Code.SERVICE_UNAVAILABLE, () -> none.startAddressConfirmation(paul.token, client, null));
        assertEquals(TYPO, none.ownAddress(paul.token, client).email(), "seen all the same");
    }

    // ---- The money ----

    /** Somebody holds the telephone, still signed in, of a driver who has money, and even knows the password. */
    @Test void theMoneyOfADriverDoesNotLeaveWithTheirAddress() {
        Person driver = signUp(PAUL, client);
        emails.confirmPayoutNumber(driver.token, client, emails.startPayoutNumber(driver.token, client, PHONE), mailbox.code());
        // Asked before the change: this code went to the driver's address, and would work after it.
        UUID before = emails.startPayoutNumber(driver.token, client, THEIRS);
        char[] beforeCode = mailbox.code();
        UUID deletion = emails.startDeletion(driver.token, client);
        char[] deletionCode = mailbox.code();
        UUID reset = emails.startReset(PAUL, otherClient);
        char[] resetCode = mailbox.code();

        UUID id = emails.startAddressChange(driver.token, client, AMINA, PASSWORD, null);
        emails.confirmAddressChange(driver.token, client, id, mailbox.code());
        assertEquals(PAUL, mailbox.last().to(), "the driver knows at once");
        int sent = mailbox.sent.size();
        assertEquals(48 * 3_600, retryAfter(EmailException.Code.PAYOUT_NUMBER_WAIT, () -> emails.startPayoutNumber(driver.token, client, THEIRS)));
        assertEquals(sent, mailbox.sent.size());
        assertEquals(clock.instant().plus(Duration.ofHours(48)), emails.ownAddress(driver.token, client).payoutNumberFrom());
        assertCode(EmailException.Code.INVALID_CODE, run(() -> emails.confirmPayoutNumber(driver.token, client, before, beforeCode)), "the former codes are over");
        assertCode(EmailException.Code.INVALID_CODE, () -> emails.confirmDeletion(driver.token, client, deletion, deletionCode, 0));
        assertCode(EmailException.Code.INVALID_CODE, () -> emails.confirmReset(reset, resetCode, OTHER, otherClient));
        assertTrue(sessions.isAccountPhone(driver.account, PHONE), "the withdrawals still go to the driver");
        assertTrue(MoneySeals.genuine(jdbc, gate, MoneySeals.Kind.PHONE, driver.account.toString()), "and are still possible");

        clock.advance(48 * 3_600 - 1);
        assertEquals(1, retryAfter(EmailException.Code.PAYOUT_NUMBER_WAIT, () -> emails.startPayoutNumber(driver.token, client, THEIRS)));
        clock.advance(1);
        assertNull(emails.ownAddress(driver.token, client).payoutNumberFrom());
        emails.confirmPayoutNumber(driver.token, client, emails.startPayoutNumber(driver.token, client, THEIRS), mailbox.code());
        assertTrue(sessions.isAccountPhone(driver.account, THEIRS), "an honest person waits two days, then it works");
    }

    @Test void aNewPasswordCancelsAChangeAskedForWithTheFormerOne() {
        Person thief = signUp(PAUL, client);
        UUID id = emails.startAddressChange(thief.token, client, AMINA, PASSWORD, null);
        char[] code = mailbox.code();
        UUID reset = emails.startReset(PAUL, client);
        try (SessionGrant grant = emails.confirmReset(reset, mailbox.code(), OTHER, client)) {
            char[] token = grant.token();
            assertCode(EmailException.Code.INVALID_CODE, run(() -> emails.confirmAddressChange(token, client, id, code)));
            assertEquals(PAUL, emails.ownAddress(token, client).email());
        }
    }

    /**
     * Second reading of 22 December 2026: an address never confirmed is told nothing (a stranger may read it), so whoever has
     * the password could take the account without its owner knowing. The phones of the account are told, once it is done.
     */
    @Test void thePhonesOfTheAccountLearnThatItsAddressChanged() {
        var told = new java.util.ArrayList<UUID>();
        emails.useAddressAlerts(told::add);
        Person paul = register(TYPO, client);
        UUID id = emails.startAddressChange(paul.token, client, PAUL, PASSWORD, null);
        char[] code = mailbox.code();
        assertCode(EmailException.Code.INVALID_CODE, run(() -> emails.confirmAddressChange(paul.token, client, id, wrong(code))));
        assertTrue(told.isEmpty(), "nothing changed yet");
        emails.confirmAddressChange(paul.token, client, id, code);
        assertEquals(List.of(paul.account), told);
        // A phone that cannot be told never undoes the change.
        emails.useAddressAlerts(account -> { throw new IllegalStateException("NO_PUSH"); });
        clock.advance(3_600);
        UUID next = emails.startAddressChange(paul.token, client, GRACE, PASSWORD, null);
        emails.confirmAddressChange(paul.token, client, next, mailbox.code());
        assertEquals(GRACE, emails.ownAddress(paul.token, client).email());
    }

    /**
     * Second reading of 22 December 2026: brought back, the version of before must still open these accounts. It knows no
     * number of change: here they are taken away, as that version reads the seals.
     */
    @Test void theVersionOfBeforeStillOpensAnAccountWhoseAddressChanged() {
        Person paul = register(TYPO, client);
        UUID id = emails.startAddressChange(paul.token, client, PAUL, PASSWORD, null);
        emails.confirmAddressChange(paul.token, client, id, mailbox.code());
        assertTrue(jdbc.update("DELETE FROM money_seal WHERE gate_hash=? AND kind='EMAIL_TURN' AND item_id=?", gate, paul.account.toString()) > 0);
        assertTrue(MoneySeals.genuine(jdbc, gate, MoneySeals.Kind.EMAIL, paul.account.toString()));
        assertTrue(MoneySeals.genuine(jdbc, gate, MoneySeals.Kind.EMAIL_PROVEN, paul.account.toString()));
        assertEquals(paul.account, signIn(PAUL, client).account);
    }

    /** Somebody holds the database: the former address, which they read there, put back on the account. */
    @Test void aFormerAddressPutBackByHandOpensNothing() {
        Person paul = signUp(TYPO, client);
        String formerMac = jdbc.queryForObject("SELECT email_lookup_mac FROM identity_account WHERE gate_hash=? AND id=?", String.class, gate, paul.account.toString());
        byte[] formerCipher = jdbc.queryForObject("SELECT email_cipher FROM identity_account WHERE gate_hash=? AND id=?", byte[].class, gate, paul.account.toString());
        UUID id = emails.startAddressChange(paul.token, client, PAUL, PASSWORD, null);
        emails.confirmAddressChange(paul.token, client, id, mailbox.code());
        assertTrue(MoneySeals.genuine(jdbc, gate, MoneySeals.Kind.EMAIL, paul.account.toString()));
        jdbc.update("UPDATE identity_account SET email_lookup_mac=?,email_cipher=? WHERE gate_hash=? AND id=?", formerMac, formerCipher, gate, paul.account.toString());
        assertFalse(MoneySeals.genuine(jdbc, gate, MoneySeals.Kind.EMAIL, paul.account.toString()));
        assertFalse(MoneySeals.genuine(jdbc, gate, MoneySeals.Kind.EMAIL_PROVEN, paul.account.toString()));
        assertCode(EmailException.Code.INVALID_CREDENTIALS, () -> emails.signIn(TYPO, PASSWORD, client));
        assertCode(EmailException.Code.SERVICE_UNAVAILABLE, () -> emails.ownAddress(paul.token, client));
        int sent = mailbox.sent.size();
        assertCode(EmailException.Code.SERVICE_UNAVAILABLE, () -> emails.startAddressChange(paul.token, client, AMINA, PASSWORD, null));
        emails.startReset(TYPO, client);
        assertEquals(sent + 1, mailbox.sent.size());
        assertFalse(CODE.matcher(mailbox.last().text()).find(), "no code for an address put by hand");

        // Back to it by the person, with a code: it counts again.
        clock.advance(3_600);
        String now = sessions.emailLookupHash(PAUL);
        jdbc.update("UPDATE identity_account SET email_lookup_mac=?,email_cipher=? WHERE gate_hash=? AND id=?", now,
                vault.encrypt(PAUL.getBytes(java.nio.charset.StandardCharsets.UTF_8), ProfileCrypto.aad("waka-email-v1", gate, now)), gate, paul.account.toString());
        UUID back = emails.startAddressChange(paul.token, client, TYPO, PASSWORD, null);
        emails.confirmAddressChange(paul.token, client, back, mailbox.code());
        assertEquals(paul.account, signIn(TYPO, client).account);
    }

    /** The row of a code moved to another address or another account in the database. */
    @Test void aCodeChangedByHandGivesNothing() {
        Person paul = signUp(PAUL, client), amina = signUp(AMINA, client);
        UUID id = emails.startAddressChange(paul.token, client, GRACE, PASSWORD, null);
        char[] code = mailbox.code();
        jdbc.update("UPDATE identity_email_code SET account_id=? WHERE gate_hash=? AND id=?", amina.account.toString(), gate, id.toString());
        assertCode(EmailException.Code.INVALID_CODE, run(() -> emails.confirmAddressChange(amina.token, client, id, code)));
        jdbc.update("UPDATE identity_email_code SET account_id=?,email_mac=? WHERE gate_hash=? AND id=?", paul.account.toString(), sessions.emailLookupHash("marie.ngo@gmail.com"),
                gate, id.toString());
        assertCode(EmailException.Code.INVALID_CODE, run(() -> emails.confirmAddressChange(paul.token, client, id, code)));
        assertEquals(AMINA, emails.ownAddress(amina.token, client).email());
        assertEquals(PAUL, emails.ownAddress(paul.token, client).email());
    }

    // ---- The team ----

    @Test void whoeverHasRightsOrIsAwaitedInTheTeamKeepsTheirAddress() {
        Person founder = signUp(FOUNDER, client);
        assertCode(EmailException.Code.TEAM_ACCOUNT, () -> emails.startAddressChange(founder.token, client, GRACE, PASSWORD, null), "before the first right");
        byte[] secret = decode(admin.enroll(founder.token, client).secret());
        admin.confirmEnrollment(founder.token, client, current(secret));
        assertCode(EmailException.Code.TEAM_ACCOUNT, () -> emails.startAddressChange(founder.token, client, GRACE, PASSWORD, null), "and with them");
        assertFalse(emails.ownAddress(founder.token, client).changeable());

        Person amina = signUp(AMINA, client), paul = signUp(PAUL, client), typed = register("marie.ngo@gmail.com", otherClient);
        UUID started = emails.startAddressChange(amina.token, client, "amina.nkoulou@gmail.com", PASSWORD, null);
        char[] code = mailbox.code();
        invite(founder, secret, AMINA);
        assertCode(EmailException.Code.TEAM_ACCOUNT, run(() -> emails.confirmAddressChange(amina.token, client, started, code)), "invited since the code left");
        assertCode(EmailException.Code.TEAM_ACCOUNT, () -> emails.startAddressChange(amina.token, client, GRACE, PASSWORD, null));
        assertFalse(emails.ownAddress(amina.token, client).changeable());
        assertEquals(AMINA, emails.ownAddress(amina.token, client).email());

        // The address of the founder, or of somebody invited, is not taken by another account; the answer says nothing.
        invite(founder, secret, GRACE);
        for (String awaited : List.of(FOUNDER, GRACE)) {
            assertNotNull(emails.startAddressChange(paul.token, client, awaited, PASSWORD, null));
            assertEquals(awaited, mailbox.last().to());
            assertFalse(CODE.matcher(mailbox.last().text()).find());
        }
        UUID free = emails.startAddressChange(paul.token, client, "paul.etoa@yahoo.fr", PASSWORD, null);
        char[] freeCode = mailbox.code();
        invite(founder, secret, "paul.etoa@yahoo.fr");
        assertCode(EmailException.Code.EMAIL_ALREADY_USED, run(() -> emails.confirmAddressChange(paul.token, client, free, freeCode)), "invited since");
        assertEquals(PAUL, emails.ownAddress(paul.token, client).email());

        // An address typed by somebody who never confirmed it: they do not learn that it was invited, and have no right to it.
        invite(founder, secret, "marie.ngo@gmail.com");
        assertTrue(emails.ownAddress(typed.token, otherClient).changeable());
        UUID corrected = emails.startAddressChange(typed.token, otherClient, "marie.ngo@yahoo.fr", PASSWORD, null);
        emails.confirmAddressChange(typed.token, otherClient, corrected, mailbox.code());
        assertEquals(AdminException.Code.NOT_AUTHORIZED,
                assertThrows(AdminException.class, () -> admin.enroll(typed.token, otherClient)).code(), "the change gave no right");

        // Once in the team, and after leaving it.
        assertNotNull(admin.enroll(amina.token, client).secret(), "the invitation gives her post to the address she kept");
        assertCode(EmailException.Code.TEAM_ACCOUNT, () -> emails.startAddressChange(amina.token, client, "amina.nkoulou@outlook.com", PASSWORD, null));
        jdbc.update("UPDATE admin_grant SET revoked_at=granted_at,revoked_by=?,revoke_reason='DEPART' WHERE gate_hash=? AND account_id=?",
                founder.account.toString(), gate, amina.account.toString());
        assertCode(EmailException.Code.TEAM_ACCOUNT, () -> emails.startAddressChange(amina.token, client, "amina.nkoulou@outlook.com", PASSWORD, null), "a post without rights is still a post");
        jdbc.update("DELETE FROM admin_staff_post WHERE gate_hash=? AND account_id=?", gate, amina.account.toString());
        UUID gone = emails.startAddressChange(amina.token, client, "amina.nkoulou@outlook.com", PASSWORD, null);
        emails.confirmAddressChange(amina.token, client, gone, mailbox.code());
        assertThrows(AdminException.class, () -> admin.enroll(amina.token, client), "and no right comes back with the new address");
    }

    private void invite(Person founder, byte[] secret, String email) {
        clock.advance(31);
        try (var grant = admin.open(founder.token, client, current(secret))) {
            assertNotNull(team.invite(founder.token, client, grant.token(), email, StaffPost.SERVICE_CLIENT, StaffPost.Level.MEMBRE).invitationId());
        }
    }

    // ---- Helpers ----

    private Person register(String email, String device) {
        try (SessionGrant grant = emails.register(email, PASSWORD, device)) { return person(grant); }
    }
    private Person signUp(String email, String device) {
        UUID signup = emails.startSignup(email, PASSWORD, device);
        try (SessionGrant grant = emails.confirmSignup(signup, mailbox.code(), device)) { return person(grant); }
    }
    private Person signIn(String email, String device) {
        try (SessionGrant grant = emails.signIn(email, PASSWORD, device)) { return person(grant); }
    }
    private Person google(String subject, String email) {
        try (SessionGrant grant = emails.openGoogle(subject, email, googleToken(), clock.instant().plusSeconds(3_600), client)) { return person(grant); }
    }
    private static Person person(SessionGrant grant) { return new Person(grant.token().clone(), grant.accountId(), grant.sessionId()); }
    private static String googleToken() { return "jeton-google-" + UUID.randomUUID(); }
    private static char[] wrong(char[] right) {
        char[] wrong = right.clone();
        wrong[0] = wrong[0] == '9' ? '0' : (char) (wrong[0] + 1);
        return wrong;
    }
    /** What the authenticator of the telephone shows: six digits every thirty seconds (RFC 6238). */
    private String current(byte[] secret) {
        try {
            var mac = javax.crypto.Mac.getInstance("HmacSHA1");
            mac.init(new javax.crypto.spec.SecretKeySpec(secret, "HmacSHA1"));
            byte[] hash = mac.doFinal(java.nio.ByteBuffer.allocate(8).putLong(clock.instant().getEpochSecond() / 30).array());
            int number = java.nio.ByteBuffer.wrap(hash, hash[hash.length - 1] & 15, 4).getInt() & 0x7fffffff;
            return String.format("%06d", number % 1_000_000);
        } catch (java.security.GeneralSecurityException impossible) { throw new IllegalStateException(impossible); }
    }
    private static byte[] decode(String base32) {
        String alphabet = "ABCDEFGHIJKLMNOPQRSTUVWXYZ234567";
        var out = new java.io.ByteArrayOutputStream();
        int buffer = 0, bits = 0;
        for (char c : base32.toCharArray()) {
            buffer = buffer << 5 | alphabet.indexOf(c); bits += 5;
            if (bits >= 8) { bits -= 8; out.write(buffer >> bits & 255); }
        }
        return out.toByteArray();
    }
    private static Supplier<?> run(Runnable operation) { return () -> { operation.run(); return null; }; }
    private static long retryAfter(Supplier<?> operation) { return retryAfter(EmailException.Code.RATE_LIMITED, operation); }
    private static long retryAfter(EmailException.Code code, Supplier<?> operation) {
        EmailException refused = assertThrows(EmailException.class, operation::get);
        assertEquals(code, refused.code());
        return refused.retryAfterSeconds();
    }
    private static void assertCode(EmailException.Code code, Supplier<?> operation) { assertCode(code, operation, null); }
    private static void assertCode(EmailException.Code code, Supplier<?> operation, String why) {
        assertEquals(code, assertThrows(EmailException.class, operation::get, why).code(), why);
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
        private final AtomicReference<Instant> time = new AtomicReference<>(Instant.parse("2026-12-22T09:00:00Z"));
        @Override public ZoneId getZone() { return ZoneOffset.UTC; }
        @Override public Clock withZone(ZoneId zone) { if (!ZoneOffset.UTC.equals(zone)) throw new IllegalArgumentException(); return this; }
        @Override public Instant instant() { return time.get(); }
        void advance(long seconds) { time.updateAndGet(value -> value.plusSeconds(seconds)); }
    }
}
