package com.waka.identity.admin;

import com.waka.finance.LedgerGuard;
import com.waka.finance.MoneySeals;
import com.waka.identity.email.EmailException;
import com.waka.identity.email.EmailSender;
import com.waka.identity.email.PasswordHasher;
import com.waka.identity.otp.OtpCrypto;
import com.waka.identity.otp.PersistedOtpProofVerifier;
import com.waka.identity.profile.ProfileCrypto;
import com.waka.identity.session.EmailAccounts;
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
import java.util.ArrayList;
import java.util.Arrays;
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
 * Founder, 16 December 2026 (« verifie que tu as rendu impossible une trafication des chiffres sur le comptes des
 * personnes »), on real MySQL (opt-in). Somebody holds the password of the database, and nothing else: they read every
 * table and change what the service itself may change. They also have an ordinary account of their own. Here they try to
 * become somebody else; the tables where the service may only add (money_seal) are never changed, as on the server.
 */
@EnabledIfEnvironmentVariable(named = "WAKA_VERIFY_MYSQL", matches = "true")
class StolenDatabaseMySqlVerificationTest {
    private record Person(char[] token, UUID account, UUID session) { }
    private static final Pattern CODE = Pattern.compile("(?m)^([0-9]{6})$");
    private static final String FOUNDER = "fondateur.ouimoon@gmail.com", PAUL = "paul.etoa@gmail.com", THIEF = "blaise.mvondo@gmail.com";
    private static final String AMINA = "amina.nkoulou@yahoo.fr";
    private static final char[] PASSWORD = "Soleil de Kribi 7".toCharArray(), OTHER = "Chutes de la Lobe 9".toCharArray();
    private static final AdminPolicy POLICY = new AdminPolicy(Duration.ofMinutes(30), Duration.ofHours(2), 5, Duration.ofMinutes(2), Duration.ofMinutes(5));
    private final String client = UUID.randomUUID().toString(), thiefClient = UUID.randomUUID().toString();
    private final SecureRandom random = new SecureRandom();
    private final byte[] sealKey = new byte[32], adminEnc = new byte[32], adminMac = new byte[32];
    private JdbcTemplate jdbc;
    private DataSourceTransactionManager manager;
    private MutableClock clock;
    private Mailbox mailbox;
    private PersistentSessionService sessions;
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
                new SessionCrypto(lookup, random), new SessionPolicy(Duration.ofHours(24), Duration.ofHours(2)), clock);
        gate = sessions.identityGateHash();
        emails = new EmailAccounts(sessions, new ProfileCrypto(vaultEnc, vaultMac, "email-local", random), new PasswordHasher(1_000, random), mailbox,
                EmailAccounts.Policy.standard(), random);
        admin = new PersistentAdminService(sessions, jdbc, manager, new AdminCrypto(adminEnc, adminMac, "cle-locale", random), POLICY, clock, FOUNDER);
        team = new AdminTeam(admin, mailbox);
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

    @Test void aSessionGivenToSomebodyElseOrWrittenByHandOpensNothing() {
        seal();
        Person paul = signUp(PAUL, client), thief = signUp(THIEF, thiefClient);
        assertEquals(thief.account, sessions.authenticate(thief.token, thiefClient).accountId());

        // Their own session, given to the other person's account: they know its token.
        assertEquals(1, jdbc.update("UPDATE identity_session SET account_id=? WHERE gate_hash=? AND id=?", paul.account.toString(), gate, thief.session.toString()));
        assertNoSession(thief.token, thiefClient);
        jdbc.update("UPDATE identity_session SET account_id=? WHERE gate_hash=? AND id=?", thief.account.toString(), gate, thief.session.toString());
        assertEquals(thief.account, sessions.authenticate(thief.token, thiefClient).accountId(), "as the server wrote it");

        // A new row for the other person, with the token they know and the seal of theirs.
        jdbc.update("UPDATE identity_session SET token_hash=REVERSE(token_hash) WHERE gate_hash=? AND id=?", gate, thief.session.toString());
        assertEquals(1, jdbc.update("INSERT INTO identity_session (id,gate_hash,account_id,token_hash,context_hash,source_kind,created_at,last_seen_at,absolute_expires_at,idle_expires_at,idle_timeout_micros,seal) "
                + "SELECT ?,gate_hash,?,REVERSE(token_hash),context_hash,source_kind,created_at,last_seen_at,absolute_expires_at,idle_expires_at,idle_timeout_micros,seal "
                + "FROM identity_session WHERE gate_hash=? AND id=?", UUID.randomUUID().toString(), paul.account.toString(), gate, thief.session.toString()));
        assertNoSession(thief.token, thiefClient);

        // The session the other person has open, with a token they know in its place.
        String known = jdbc.queryForObject("SELECT REVERSE(token_hash) FROM identity_session WHERE gate_hash=? AND id=?", String.class, gate, thief.session.toString());
        jdbc.update("DELETE FROM identity_session WHERE gate_hash=? AND token_hash=?", gate, known);
        String context = jdbc.queryForObject("SELECT context_hash FROM identity_session WHERE gate_hash=? AND id=?", String.class, gate, thief.session.toString());
        assertEquals(1, jdbc.update("UPDATE identity_session SET token_hash=?,context_hash=? WHERE gate_hash=? AND id=?", known, context, gate, paul.session.toString()));
        assertNoSession(thief.token, thiefClient);
    }

    /** A token found on an old telephone: its session is over, and stays over past its day, whatever the row says. */
    @Test void aSessionCannotBeMadeToLastLonger() {
        seal();
        Person paul = signUp(PAUL, client);
        clock.advance(25 * 3_600);
        assertNoSession(paul.token, client);
        assertEquals(1, jdbc.update("UPDATE identity_session SET ended_at=NULL,end_reason=NULL,absolute_expires_at=absolute_expires_at+INTERVAL 30 DAY,"
                + "idle_expires_at=idle_expires_at+INTERVAL 30 DAY WHERE gate_hash=? AND id=?", gate, paul.session.toString()));
        assertNoSession(paul.token, client);
    }

    @Test void aPasswordPutByHandOpensNothing() {
        seal();
        Person paul = signUp(PAUL, client), thief = signUp(THIEF, thiefClient, OTHER);
        String own = column("password_hash", paul.account);
        jdbc.update("UPDATE identity_account SET password_hash=? WHERE gate_hash=? AND id=?", column("password_hash", thief.account), gate, paul.account.toString());
        assertEmail(EmailException.Code.INVALID_CREDENTIALS, () -> emails.signIn(PAUL, OTHER, thiefClient));
        jdbc.update("UPDATE identity_account SET password_hash=? WHERE gate_hash=? AND id=?", own, gate, paul.account.toString());
        try (SessionGrant grant = emails.signIn(PAUL, PASSWORD, client)) { assertEquals(paul.account, grant.accountId()); }

        // Their address and password both put on the other person's account.
        swapAddress(thief.account, paul.account);
        jdbc.update("UPDATE identity_account SET password_hash=? WHERE gate_hash=? AND id=?", column("password_hash", thief.account), gate, paul.account.toString());
        assertEmail(EmailException.Code.INVALID_CREDENTIALS, () -> emails.signIn(THIEF, OTHER, thiefClient));
    }

    @Test void aNewPasswordNeverComesFromAnAddressPutByHand() {
        seal();
        Person paul = signUp(PAUL, client), thief = signUp(THIEF, thiefClient, OTHER);
        Object[] own = address(paul.account);
        swapAddress(thief.account, paul.account);
        UUID reset = emails.startReset(THIEF, thiefClient);
        assertFalse(CODE.matcher(mailbox.last().text()).find(), "no code for an address the account never had");
        putAddress(paul.account, own);

        // The other way: a code for the person's own address, whose account is given the thief's address before the answer.
        UUID right = emails.startReset(PAUL, client);
        char[] code = mailbox.code();
        swapAddress(thief.account, paul.account);
        assertEmail(EmailException.Code.INVALID_CODE, () -> emails.confirmReset(right, code, OTHER, client));
        putAddress(paul.account, own);
        assertEmail(EmailException.Code.INVALID_CODE, () -> emails.confirmReset(reset, "123456".toCharArray(), OTHER, thiefClient));
        try (SessionGrant grant = emails.signIn(PAUL, PASSWORD, client)) { assertEquals(paul.account, grant.accountId()); }
    }

    /** They knew the former password: putting it back in the database does not bring it back. */
    @Test void aFormerPasswordOrNumberPutBackCountsForNothing() {
        seal();
        Person paul = signUp(PAUL, client);
        String former = column("password_hash", paul.account);
        UUID reset = emails.startReset(PAUL, client);
        Person again;
        try (SessionGrant grant = emails.confirmReset(reset, mailbox.code(), OTHER, client)) {
            again = new Person(grant.token().clone(), grant.accountId(), grant.sessionId());
        }
        String now = column("password_hash", paul.account);
        jdbc.update("UPDATE identity_account SET password_hash=? WHERE gate_hash=? AND id=?", former, gate, paul.account.toString());
        assertEmail(EmailException.Code.INVALID_CREDENTIALS, () -> emails.signIn(PAUL, PASSWORD, thiefClient));
        jdbc.update("UPDATE identity_account SET password_hash=? WHERE gate_hash=? AND id=?", now, gate, paul.account.toString());
        try (SessionGrant grant = emails.signIn(PAUL, OTHER, client)) { assertEquals(paul.account, grant.accountId()); }

        String first = "+2376" + "9".repeat(7) + "1", second = "+2376" + "9".repeat(7) + "2";
        emails.confirmPayoutNumber(again.token, client, emails.startPayoutNumber(again.token, client, first), mailbox.code());
        String firstMac = column("phone_lookup_mac", paul.account);
        emails.confirmPayoutNumber(again.token, client, emails.startPayoutNumber(again.token, client, second), mailbox.code());
        assertTrue(MoneySeals.genuine(jdbc, gate, MoneySeals.Kind.PHONE, paul.account.toString()));
        jdbc.update("UPDATE identity_account SET phone_lookup_mac=? WHERE gate_hash=? AND id=?", firstMac, gate, paul.account.toString());
        assertFalse(MoneySeals.genuine(jdbc, gate, MoneySeals.Kind.PHONE, paul.account.toString()), "the number given before");
    }

    /**
     * The code goes to the thief while their address is on the person's account; then the person's own address is put back,
     * so that everything looks right when the code is typed. They even hold the person's telephone, left signed in.
     */
    @Test void aCodeSentElsewhereNeverChangesTheWithdrawalNumberNorProvesTheAddress() {
        Person thief = signUp(THIEF, thiefClient), paul = register(PAUL, client); // Paul never confirmed his address
        seal();
        String theirs = "+2376" + "9".repeat(7) + "2";
        Object[] own = address(paul.account);
        swapAddress(thief.account, paul.account);
        int sent = mailbox.sent.size();
        assertEmail(EmailException.Code.SERVICE_UNAVAILABLE, () -> emails.startPayoutNumber(paul.token, client, theirs));
        assertEquals(sent, mailbox.sent.size(), "nothing leaves for an address put by hand");

        // As if the code had left a moment before the seals were looked at: made for their address, typed with the right one back.
        putAddress(paul.account, own);
        UUID codeId = emails.startPayoutNumber(paul.token, client, theirs);
        char[] code = mailbox.code();
        swapAddress(thief.account, paul.account);
        assertEmail(EmailException.Code.INVALID_CODE, () -> { emails.confirmPayoutNumber(paul.token, client, codeId, code); return null; });
        putAddress(paul.account, own);
        assertNull(column("phone_lookup_mac", paul.account));
        assertFalse(MoneySeals.genuine(jdbc, gate, MoneySeals.Kind.EMAIL_PROVEN, paul.account.toString()));
    }

    @Test void aGoogleAccountPutByHandOpensNothing() {
        seal();
        Person paul = signUp(PAUL, client);
        UUID thief = google("108234567890123456781", null);
        String theirs = column("google_lookup_mac", thief);
        jdbc.update("UPDATE identity_account SET google_lookup_mac=REVERSE(google_lookup_mac) WHERE gate_hash=? AND id=?", gate, thief.toString());
        jdbc.update("UPDATE identity_account SET google_lookup_mac=?,google_linked_at=created_at WHERE gate_hash=? AND id=?", theirs, gate, paul.account.toString());
        assertEmail(EmailException.Code.INVALID_CREDENTIALS, () -> google("108234567890123456781", null));
        jdbc.update("UPDATE identity_account SET google_lookup_mac=NULL,google_linked_at=NULL WHERE gate_hash=? AND id=?", gate, paul.account.toString());

        // The address of their Google account put on the other person's account, which would then be linked to it.
        Person other = signUp(THIEF, thiefClient);
        swapAddress(other.account, paul.account);
        assertEmail(EmailException.Code.INVALID_CREDENTIALS, () -> google("108234567890123456782", THIEF));
    }

    /** They opened an account with somebody's address and a password of theirs, then marked the address as confirmed. */
    @Test void anAddressMarkedConfirmedByHandIsNotConfirmed() {
        seal();
        Person trap = register(AMINA, thiefClient);
        assertEquals(1, jdbc.update("UPDATE identity_account SET email_verified_at=created_at WHERE gate_hash=? AND id=?", gate, trap.account.toString()));
        String password = column("password_hash", trap.account);
        assertEquals(trap.account, google("108234567890123456783", AMINA), "the owner of the address arrives with Google");
        assertNull(column("password_hash", trap.account), "and the password chosen by somebody else is gone");
        assertNoSession(trap.token, thiefClient);
        jdbc.update("UPDATE identity_account SET password_hash=?,password_changed_at=created_at WHERE gate_hash=? AND id=?", password, gate, trap.account.toString());
        assertEmail(EmailException.Code.INVALID_CREDENTIALS, () -> emails.signIn(AMINA, PASSWORD, thiefClient), "for good");
    }

    @Test void thePasswordOfASignUpIsTheOneChosenWithTheCode() {
        seal();
        Person thief = signUp(THIEF, thiefClient, OTHER);
        UUID signup = emails.startSignup(PAUL, PASSWORD, client);
        char[] code = mailbox.code();
        String chosen = jdbc.queryForObject("SELECT pending_password FROM identity_email_code WHERE gate_hash=? AND id=?", String.class, gate, signup.toString());
        jdbc.update("UPDATE identity_email_code SET pending_password=? WHERE gate_hash=? AND id=?", column("password_hash", thief.account), gate, signup.toString());
        assertEmail(EmailException.Code.INVALID_CODE, () -> emails.confirmSignup(signup, code, client));
        jdbc.update("UPDATE identity_email_code SET pending_password=? WHERE gate_hash=? AND id=?", chosen, gate, signup.toString());
        try (SessionGrant grant = emails.confirmSignup(signup, code, client)) { assertNotNull(grant.accountId()); }
        try (SessionGrant grant = emails.signIn(PAUL, PASSWORD, client)) { assertNotNull(grant.accountId()); }
    }

    /** The founder's first rights are given once. Emptying their table, then holding the founder's address, gives nothing. */
    @Test void theFirstDayOfTheAdministrationDoesNotComeBack() {
        Person founder = signUp(FOUNDER, client);
        assertAdmin(AdminException.Code.ENROLLMENT_REQUIRED, () -> admin.open(founder.token, client, "123456"));
        seal();
        Person thief = signUp(THIEF, thiefClient);
        jdbc.update("DELETE FROM admin_grant WHERE gate_hash=?", gate);
        Object[] address = address(founder.account), own = address(thief.account);
        jdbc.update("UPDATE identity_account SET email_lookup_mac=REVERSE(email_lookup_mac) WHERE gate_hash=? AND id=?", gate, founder.account.toString());
        putAddress(thief.account, address);
        assertAdmin(AdminException.Code.NOT_AUTHORIZED, () -> admin.open(thief.token, thiefClient, "123456"));
        assertAdmin(AdminException.Code.NOT_AUTHORIZED, () -> admin.enroll(thief.token, thiefClient));
        assertEquals(0, rights(thief.account));

        // Even in the founder's own account, and for the maintenance call of a developer's computer.
        putAddress(thief.account, own);
        putAddress(founder.account, address);
        assertAdmin(AdminException.Code.NOT_AUTHORIZED, () -> admin.enroll(founder.token, client));
        assertAdmin(AdminException.Code.BOOTSTRAP_ALREADY_DONE, () -> { admin.bootstrapFounder(thief.account, java.util.Set.of(AdminFunction.FINANCE)); return null; });
    }

    /** An invitation waits for somebody: the thief puts that address on their own account, or their address on the invitation. */
    @Test void anInvitationForSomebodyElseGivesNothing() {
        Person founder = signUp(FOUNDER, client);
        byte[] secret = decode(admin.enroll(founder.token, client).secret());
        admin.confirmEnrollment(founder.token, client, current(secret));
        seal();
        clock.advance(31);
        UUID invitation;
        try (var grant = admin.open(founder.token, client, current(secret))) {
            invitation = team.invite(founder.token, client, grant.token(), AMINA, StaffPost.SUPPLEANT, StaffPost.Level.CHEF).invitationId();
        }
        Person thief = signUp(THIEF, thiefClient);
        Object[] own = address(thief.account);
        String invited = jdbc.queryForObject("SELECT email_mac FROM admin_invitation WHERE gate_hash=? AND id=?", String.class, gate, invitation.toString());
        putAddress(thief.account, new Object[] { invited, own[1] });
        assertAdmin(AdminException.Code.NOT_AUTHORIZED, () -> admin.open(thief.token, thiefClient, "123456"));
        assertEmail(EmailException.Code.SERVICE_UNAVAILABLE, () -> emails.startPayoutNumber(thief.token, thiefClient, "+2376" + "9".repeat(7) + "2"));
        putAddress(thief.account, own);
        jdbc.update("UPDATE admin_invitation SET email_mac=? WHERE gate_hash=? AND id=?", (String) own[0], gate, invitation.toString());
        assertAdmin(AdminException.Code.NOT_AUTHORIZED, () -> admin.open(thief.token, thiefClient, "123456"));
        assertEquals(0, rights(thief.account));
        jdbc.update("UPDATE admin_invitation SET email_mac=? WHERE gate_hash=? AND id=?", invited, gate, invitation.toString());
        Person amina = signUp(AMINA, client);
        assertAdmin(AdminException.Code.ENROLLMENT_REQUIRED, () -> admin.open(amina.token, client, "123456"), "the person invited has it");
    }

    /** The day the seals begin nobody signs in again; the day everything is sealed again, only what has no seal does. */
    @Test void theSessionsOpenTheFirstDayStayOpen() {
        Person paul = signUp(PAUL, client), thief = signUp(THIEF, thiefClient);
        seal();
        assertEquals(paul.account, sessions.authenticate(paul.token, client).accountId());
        try (SessionGrant grant = emails.signIn(PAUL, PASSWORD, client)) { assertEquals(paul.account, grant.accountId()); }

        jdbc.update("UPDATE identity_session SET account_id=? WHERE gate_hash=? AND id=?", paul.account.toString(), gate, thief.session.toString());
        assertNoSession(thief.token, thiefClient);
        sealAgain();
        assertNoSession(thief.token, thiefClient);
        assertEquals(paul.account, sessions.authenticate(paul.token, client).accountId());
        try (SessionGrant grant = emails.signIn(PAUL, PASSWORD, client)) { assertEquals(paul.account, grant.accountId()); }
        clock.advance(60);
        LedgerGuard.open(jdbc, manager, gate, sealKey, clock); // an ordinary start changes nothing
        assertEquals(paul.account, sessions.authenticate(paul.token, client).accountId());
    }

    /** The founder's telephone is lost: a date written in the server's settings gives one new authenticator, and seals nothing else. */
    @Test void aLostAuthenticatorIsReplacedFromTheServerOnce() {
        Person founder = signUp(FOUNDER, client), thief = signUp(THIEF, thiefClient);
        admin.confirmEnrollment(founder.token, client, current(decode(admin.enroll(founder.token, client).secret())));
        seal();
        // Erased in the database before the day everything is sealed again: this day does not make it look lost.
        assertEquals(1, jdbc.update("DELETE FROM admin_totp WHERE gate_hash=?", gate));
        clock.advance(60);
        sealAgain();
        assertAdmin(AdminException.Code.ALREADY_ENROLLED, () -> admin.enroll(founder.token, client));

        clock.advance(60);
        LocalDateTime asked = now();
        assertFalse(admin.forgetFounderFactor(null));
        assertFalse(admin.forgetFounderFactor(asked.minusDays(2)), "a date too old is no longer good");
        // Somebody else with the founder's address put by hand receives nothing.
        Object[] real = address(founder.account), own = address(thief.account);
        swapAddress(founder.account, thief.account);
        assertFalse(admin.forgetFounderFactor(asked));
        putAddress(thief.account, own);
        putAddress(founder.account, real);
        assertTrue(admin.forgetFounderFactor(asked));
        byte[] secret = decode(admin.enroll(founder.token, client).secret());
        admin.confirmEnrollment(founder.token, client, current(secret));
        clock.advance(31);
        assertFalse(admin.forgetFounderFactor(asked), "the setting left in place asks nothing more");
        try (var grant = admin.open(founder.token, client, current(secret))) { assertNotNull(grant.token()); }
        assertAdmin(AdminException.Code.ALREADY_ENROLLED, () -> admin.enroll(founder.token, client));
    }

    /** Before everything is sealed again, the person who holds the server reads what would be taken for true. */
    @Test void whatTheServerDidNotWriteIsToldBeforeItIsSealed() {
        Person founder = signUp(FOUNDER, client), thief = signUp(THIEF, thiefClient);
        assertAdmin(AdminException.Code.ENROLLMENT_REQUIRED, () -> admin.open(founder.token, client, "123456"));
        var guard = LedgerGuard.open(jdbc, manager, gate, sealKey, clock);
        var first = guard.beginning().told();
        assertTrue(first.stream().filter(line -> line.startsWith("GRANT sans_sceau ")).anyMatch(line -> line.contains(" HABILITATIONS "
                + founder.account.toString().substring(0, 8))), "what the first day takes for true is told: " + first);
        assertTrue(first.contains("PASSWORD lignes=2 sans_sceau=2"), first::toString);
        assertNull(LedgerGuard.open(jdbc, manager, gate, sealKey, clock).beginning(), "once");
        assertEquals(List.of("ARGENT lignes=0 sans_sceau=0 montant_xaf=0 comptes=0"), guard.look().told());

        String grant = UUID.randomUUID().toString();
        jdbc.update("INSERT INTO admin_grant (gate_hash,id,account_id,admin_function,granted_at,granted_by,reason_code) VALUES (?,?,?,'FINANCE',?,'bootstrap','bootstrap')",
                gate, grant, thief.account.toString(), now());
        jdbc.update("INSERT INTO ledger_entry (gate_hash,journal,line_no,debit_account,credit_account,amount_xaf,created_at) VALUES (?,?,1,'waka:revenue',?,900000,?)",
                gate, "referral-bonus:" + UUID.randomUUID(), "acct:" + thief.account, now());
        jdbc.update("UPDATE identity_account SET password_hash=REVERSE(password_hash) WHERE gate_hash=? AND id=?", gate, founder.account.toString());
        var look = guard.look();
        var told = look.told();
        assertEquals("ARGENT lignes=1 sans_sceau=1 montant_xaf=900000 comptes=1", told.getFirst());
        assertTrue(told.contains("GRANT sans_sceau " + grant.substring(0, 8) + " FINANCE " + thief.account.toString().substring(0, 8) + " bootstrap bootstrap"), told::toString);
        assertTrue(told.contains("PASSWORD lignes=2 sans_sceau=1 laisses=1"), told::toString);
        assertTrue(told.stream().noneMatch(line -> line.contains("@") || line.contains("$") || line.length() > 160), told::toString);
        assertEquals(look, guard.look(), "and nothing was changed");
        // A right added once it has been read: nothing is sealed.
        jdbc.update("INSERT INTO admin_grant (gate_hash,id,account_id,admin_function,granted_at,granted_by,reason_code) VALUES (?,?,?,'HABILITATIONS',?,'bootstrap','bootstrap')",
                gate, UUID.randomUUID().toString(), thief.account.toString(), now());
        guard = LedgerGuard.open(jdbc, manager, gate, sealKey, clock, new LedgerGuard.Reseal(now(), look.mark()));
        assertTrue(guard.resealRefused());
        assertTrue(guard.look().told().contains("GRANT lignes=" + jdbc.queryForObject("SELECT COUNT(*) FROM admin_grant WHERE gate_hash=?", Integer.class, gate)
                + " sans_sceau=2"), () -> "still told, not sealed");
        assertEquals(List.of("ARGENT lignes=1 sans_sceau=0 montant_xaf=0 comptes=0", "PASSWORD lignes=2 sans_sceau=1 laisses=1"), sealAgain().look().told());
    }

    /**
     * Everything is sealed again after a version without seals has worked: what opens the accounts the server already knew is
     * not taken for true. The person changes it with a code by e-mail; an account opened in the meantime works as it is.
     */
    @Test void sealingAgainOpensNobodysAccountToTheThief() {
        Person paul = signUp(PAUL, client), amina = signUp(AMINA, client);
        seal();
        signUp(THIEF, thiefClient);
        // Amina came while the version without seals was working.
        jdbc.update("DELETE FROM money_seal WHERE gate_hash=? AND item_id=?", gate, amina.account.toString());
        jdbc.update("UPDATE identity_account p JOIN identity_account t ON t.gate_hash=p.gate_hash SET p.password_hash=t.password_hash "
                + "WHERE p.gate_hash=? AND p.id=? AND t.id=?", gate, paul.account.toString(), amina.account.toString());
        jdbc.update("UPDATE identity_account SET phone_lookup_mac=?,phone_verified_at=? WHERE gate_hash=? AND id=?", "f".repeat(64), now(), gate, paul.account.toString());
        String address = column("email_lookup_mac", paul.account);
        assertTrue(LedgerGuard.open(jdbc, manager, gate, sealKey, clock).look().told().containsAll(
                List.of("PHONE lignes=1 sans_sceau=1 laisses=1", "PASSWORD lignes=3 sans_sceau=2 laisses=1", "EMAIL lignes=3 sans_sceau=1")));
        sealAgain();
        assertFalse(MoneySeals.genuine(jdbc, gate, MoneySeals.Kind.PASSWORD, paul.account.toString()));
        assertFalse(MoneySeals.genuine(jdbc, gate, MoneySeals.Kind.PHONE, paul.account.toString()), "no withdrawal to that number");
        assertEmail(EmailException.Code.INVALID_CREDENTIALS, () -> emails.signIn(PAUL, PASSWORD, thiefClient));
        try (SessionGrant grant = emails.signIn(AMINA, PASSWORD, client)) { assertEquals(amina.account, grant.accountId()); }
        assertEquals(address, column("email_lookup_mac", paul.account));
        UUID reset = emails.startReset(PAUL, client);
        try (SessionGrant grant = emails.confirmReset(reset, mailbox.code(), OTHER, client)) { assertEquals(paul.account, grant.accountId()); }
        try (SessionGrant grant = emails.signIn(PAUL, OTHER, client)) { assertEquals(paul.account, grant.accountId()); }
    }

    // ---- Helpers ----

    private LocalDateTime now() { return LocalDateTime.ofInstant(clock.instant(), ZoneOffset.UTC); }
    private void seal() { LedgerGuard.open(jdbc, manager, gate, sealKey, clock); }
    /** The person who holds the server reads what has no seal, then has exactly that sealed. */
    private LedgerGuard sealAgain() {
        String mark = LedgerGuard.open(jdbc, manager, gate, sealKey, clock).look().mark();
        var guard = LedgerGuard.open(jdbc, manager, gate, sealKey, clock, new LedgerGuard.Reseal(now(), mark));
        assertFalse(guard.resealRefused());
        return guard;
    }
    private Person signUp(String email, String from) { return signUp(email, from, PASSWORD); }
    private Person signUp(String email, String from, char[] password) {
        UUID signup = emails.startSignup(email, password, from);
        try (SessionGrant grant = emails.confirmSignup(signup, mailbox.code(), from)) { return new Person(grant.token().clone(), grant.accountId(), grant.sessionId()); }
    }
    private Person register(String email, String from) {
        try (SessionGrant grant = emails.register(email, PASSWORD, from)) { return new Person(grant.token().clone(), grant.accountId(), grant.sessionId()); }
    }
    private UUID google(String subject, String email) {
        try (SessionGrant grant = emails.openGoogle(subject, email, "jeton-google-" + UUID.randomUUID(), clock.instant().plusSeconds(600), thiefClient)) {
            return grant.accountId();
        }
    }
    private String column(String name, UUID account) {
        return jdbc.queryForObject("SELECT " + name + " FROM identity_account WHERE gate_hash=? AND id=?", String.class, gate, account.toString());
    }
    private Object[] address(UUID account) {
        return jdbc.queryForObject("SELECT email_lookup_mac,email_cipher FROM identity_account WHERE gate_hash=? AND id=?",
                (rs, n) -> new Object[] { rs.getString(1), rs.getBytes(2) }, gate, account.toString());
    }
    private void putAddress(UUID account, Object[] address) {
        assertEquals(1, jdbc.update("UPDATE identity_account SET email_lookup_mac=?,email_cipher=? WHERE gate_hash=? AND id=?", address[0], address[1], gate, account.toString()));
    }
    /** The address of one account put on the other one (an address is on one account only: the first keeps a made-up value). */
    private void swapAddress(UUID from, UUID to) {
        Object[] address = address(from);
        String unused = new StringBuilder((String) address[0]).reverse().toString();
        jdbc.update("UPDATE identity_account SET email_lookup_mac=? WHERE gate_hash=? AND id=?", unused, gate, from.toString());
        putAddress(to, address);
    }
    private int rights(UUID account) {
        return jdbc.queryForObject("SELECT COUNT(*) FROM admin_grant WHERE gate_hash=? AND account_id=?", Integer.class, gate, account.toString());
    }
    private void assertNoSession(char[] token, String from) {
        assertEquals(SessionException.Code.INVALID_SESSION, assertThrows(SessionException.class, () -> sessions.authenticate(token, from)).code());
        assertEquals(SessionException.Code.INVALID_SESSION, assertThrows(SessionException.class,
                () -> sessions.withAuthenticatedRead(token, from, session -> Boolean.TRUE)).code());
        assertEquals(SessionException.Code.INVALID_SESSION, assertThrows(SessionException.class,
                () -> sessions.withAuthenticatedSession(token, from, session -> Boolean.TRUE)).code());
    }
    private static void assertEmail(EmailException.Code code, Supplier<?> operation) { assertEmail(code, operation, null); }
    private static void assertEmail(EmailException.Code code, Supplier<?> operation, String why) {
        assertEquals(code, assertThrows(EmailException.class, operation::get, why).code(), why);
    }
    private static void assertAdmin(AdminException.Code code, Supplier<?> operation) { assertAdmin(code, operation, null); }
    private static void assertAdmin(AdminException.Code code, Supplier<?> operation, String why) {
        assertEquals(code, assertThrows(AdminException.class, operation::get, why).code(), why);
    }
    private String current(byte[] secret) { return Totp.code(secret, Totp.step(clock.instant()), Totp.DIGITS); }
    private static byte[] decode(String base32) {
        String alphabet = "ABCDEFGHIJKLMNOPQRSTUVWXYZ234567";
        var out = new ByteArrayOutputStream();
        int buffer = 0, bits = 0;
        for (char c : base32.toCharArray()) {
            int value = alphabet.indexOf(c);
            if (value < 0) continue;
            buffer = buffer << 5 | value;
            bits += 5;
            if (bits >= 8) { out.write(buffer >> (bits - 8) & 0xff); bits -= 8; }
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
    private static final class MutableClock extends Clock {
        private final AtomicReference<Instant> time = new AtomicReference<>(Instant.parse("2026-12-16T09:00:00Z"));
        @Override public ZoneId getZone() { return ZoneOffset.UTC; }
        @Override public Clock withZone(ZoneId zone) { if (!ZoneOffset.UTC.equals(zone)) throw new IllegalArgumentException(); return this; }
        @Override public Instant instant() { return time.get(); }
        void advance(long seconds) { time.updateAndGet(value -> value.plusSeconds(seconds)); }
    }
}
