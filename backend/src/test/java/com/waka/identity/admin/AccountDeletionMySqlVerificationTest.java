package com.waka.identity.admin;

import com.waka.finance.Ledger;
import com.waka.finance.PaymentProvider;
import com.waka.finance.PaymentService;
import com.waka.finance.WithdrawalMinimum;
import com.waka.identity.email.EmailException;
import com.waka.identity.email.EmailSender;
import com.waka.identity.email.PasswordHasher;
import com.waka.identity.otp.OtpCrypto;
import com.waka.identity.otp.PersistedOtpProofVerifier;
import com.waka.identity.privacy.PersistentPrivacyService;
import com.waka.identity.privacy.PrivacyAdminService;
import com.waka.identity.profile.ProfileCrypto;
import com.waka.identity.session.AccountDeletionException;
import com.waka.identity.session.AccountDeletions;
import com.waka.identity.session.EmailAccounts;
import com.waka.identity.session.EmailBudget;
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
import java.util.EnumSet;
import java.util.List;
import java.util.Map;
import java.util.Set;
import java.util.UUID;
import java.util.concurrent.ConcurrentHashMap;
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
 * Simulation of 5 December 2026, blocker B2, and the founder's decisions of the same day, on the real MySQL: an account
 * is deleted from the app with a code sent to its address; what is under way and any balance of 2 000 F or more come
 * first; a smaller balance is given up in writing; the account is closed at once, erased after 30 days, and signing in
 * again before that cancels the deletion. A PRIVACY agent closing a deletion request closes the account the same way.
 * Random keys give each run its own namespace; e-mails are captured in memory, never sent.
 */
@EnabledIfEnvironmentVariable(named = "WAKA_VERIFY_MYSQL", matches = "true")
class AccountDeletionMySqlVerificationTest {
    private static final Pattern CODE = Pattern.compile("(?m)^([0-9]{6})$");
    private static final String PAUL = "paul.etoa@gmail.com", AMINA = "amina.nkoulou@yahoo.fr", FOUNDER = "fondateur.ouimoon@gmail.com";
    private static final char[] PASSWORD = "Soleil de Kribi 7".toCharArray();
    private static final AdminPolicy POLICY = new AdminPolicy(Duration.ofSeconds(60), Duration.ofSeconds(300), 3,
            Duration.ofSeconds(120), Duration.ofSeconds(300));
    private record Login(char[] token, UUID account) { }

    private final String client = UUID.randomUUID().toString();
    private JdbcTemplate jdbc;
    private DataSourceTransactionManager manager;
    private MutableClock clock;
    private Mailbox mailbox;
    private PersistentSessionService sessions;
    private EmailAccounts emails;
    private PaymentService payments;
    private FakeProvider provider;
    private ProfileCrypto privacyCrypto;
    private SecureRandom random;
    private byte[][] keys;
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
        keys = new byte[11][32];
        for (byte[] key : keys) random.nextBytes(key);
        clock = new MutableClock(); mailbox = new Mailbox(); provider = new FakeProvider();
        var otpCrypto = new OtpCrypto(keys[0], keys[1], random);
        sessions = new PersistentSessionService(jdbc, manager, new PersistedOtpProofVerifier(jdbc, otpCrypto, clock),
                new SessionCrypto(keys[2], random), new SessionPolicy(Duration.ofHours(24), Duration.ofHours(2)), clock);
        gate = sessions.identityGateHash();
        emails = new EmailAccounts(sessions, new ProfileCrypto(keys[3], keys[4], "email-local", random),
                new PasswordHasher(1_000, random), mailbox, EmailAccounts.Policy.standard(), random);
        payments = new PaymentService(sessions, jdbc, manager, provider, new ProfileCrypto(keys[5], keys[6], "cle-paiement", random), clock);
        privacyCrypto = new ProfileCrypto(keys[7], keys[8], "cle-donnees", random);
    }

    @AfterEach void cleanOnlyOurRandomNamespace() {
        try {
            if (jdbc != null && gate != null) {
                jdbc.update("DELETE FROM audit_event WHERE object_type='admin_grant' AND object_ref IN (SELECT id FROM admin_grant WHERE gate_hash=?)", gate);
                jdbc.update("DELETE FROM audit_event WHERE correlation_ref IN (SELECT id FROM admin_session WHERE gate_hash=?)", gate);
                jdbc.update("DELETE FROM audit_event WHERE object_type='identity_account' AND object_ref IN (SELECT id FROM identity_account WHERE gate_hash=?)", gate);
                for (String table : List.of("platform_setting", "contact_number", "driver_order_notice", "driver_file_reminder", "car_paper_reminder", "driver_piece_review", "vehicle_photo", "activity_notification_optout", "activity_notification_sent", "activity_optout_day", "voyage_route_interest",
                        "push_device", "notification_preference", "identity_nickname", "commercial_link", "commercial", "account_welcome", "sponsor_question", "voyage_vehicle_seats", "vehicle_condition", "driver_alert_sent", "ride_alert_round", "voyage_request_match", "voyage_request",
                        "driver_alert_setting", "driver_alert_area", "privacy_email_deletion", "ledger_entry", "payment", "subscription_policy", "subscription_period", "account_deletion",
                        "refund_request", "incident_message", "incident", "voyage_reservation", "voyage",
                        "driver_application", "privacy_request_command",
                        "privacy_request", "admin_session", "admin_totp", "admin_grant", "identity_email_code", "identity_password_failure",
                        "identity_session_recovery", "identity_session", "identity_video", "filing_city", "connection_city", "connection_city_day", "account_device", "monthly_offer", "personal_offer_consent",
                        "promotion", "identity_account", "identity_session_gate")) {
                    jdbc.update("DELETE FROM " + table + " WHERE gate_hash=?", gate);
                }
            }
        } finally {
            if (keys != null) for (byte[] key : keys) Arrays.fill(key, (byte) 0);
        }
    }

    @Test void aBalanceToWithdrawOrAPaymentUnderWayComesFirstThenTheAccountIsClosedAndErasedAfter30Days() {
        Login paul = register(PAUL);
        Login amina = register(AMINA);
        String account = paul.account.toString();
        Ledger.post(jdbc, gate, "topup:" + account, clock.instant(),
                List.of(new Ledger.Line("provider:fake", Ledger.account(account), 2_500)));

        // 2 500 F can be withdrawn (2 000 F plus the fee): it is withdrawn first, nothing is sent.
        var check = emails.deletionCheck(paul.token, client);
        assertEquals(AccountDeletions.Blocker.MONEY_TO_WITHDRAW, check.blocker());
        assertEquals(2_500, check.creditXaf());
        int mails = mailbox.sent.size();
        assertBlocked(AccountDeletions.Blocker.MONEY_TO_WITHDRAW, () -> emails.startDeletion(paul.token, client));
        assertEquals(mails, mailbox.sent.size(), "no code while something must be done first");

        // 1 500 F of credit and 400 F of earnings left: too little to withdraw, the person may give it up.
        Ledger.post(jdbc, gate, "spent:" + account, clock.instant(), List.of(new Ledger.Line(Ledger.account(account), Ledger.REVENUE, 1_000)));
        Ledger.post(jdbc, gate, "earned:" + account, clock.instant(), List.of(new Ledger.Line("provider:fake", Ledger.earnings(account), 400)));
        check = emails.deletionCheck(paul.token, client);
        assertNull(check.blocker());
        assertTrue(check.renounceNeeded());
        assertEquals(1_500, check.creditXaf());
        assertEquals(400, check.earningsXaf());

        // A Mobile Money payment waiting for the phone: it comes first.
        UUID period = period(paul.account);
        var pending = payments.pay(paul.token, client, UUID.randomUUID(), "subscription", period, "cm.mtn", "677777777", null);
        assertEquals("pending", pending.state());
        assertEquals(AccountDeletions.Blocker.PAYMENT_IN_PROGRESS, emails.deletionCheck(paul.token, client).blocker());
        assertBlocked(AccountDeletions.Blocker.PAYMENT_IN_PROGRESS, () -> emails.startDeletion(paul.token, client));
        provider.settle(pending.paymentId(), PaymentProvider.State.FAILED);
        assertEquals("failed", payments.read(paul.token, client, pending.paymentId()).state());

        // K88 (founder, 22 December 2026): Paul agreed to « Mes offres sur mesure » and has this month's offer.
        var agreedAt = java.time.LocalDateTime.ofInstant(clock.instant(), java.time.ZoneOffset.UTC);
        String month = UUID.randomUUID().toString();
        jdbc.update("INSERT INTO personal_offer_consent (gate_hash,account_id,active,notice,agreed_at) VALUES (?,?,1,'2026-12-22',?)", gate, account, agreedAt);
        jdbc.update("INSERT INTO promotion (gate_hash,id,kind,code,label,discount_kind,discount_value,max_discount_xaf,rides_per_client,max_uses,budget_xaf,"
                + "spent_xaf,starts_at,ends_at,state,created_by,created_at,updated_at) VALUES (?,?,'monthly',NULL,'Remise du mois','amount',100,100,2,0,1000,0,?,?,"
                + "'active',?,?,?)", gate, month, agreedAt, agreedAt.plusDays(60), new UUID(0, 0).toString(), agreedAt, agreedAt);
        jdbc.update("INSERT INTO monthly_offer (gate_hash,id,promotion_id,account_id,discount_xaf,rides,created_at) VALUES (?,?,?,?,100,2,?)",
                gate, UUID.randomUUID().toString(), month, account, agreedAt);

        // K92: how the person heard about Ouimoon goes at the closing itself, not a month later.
        jdbc.update("INSERT INTO account_welcome (gate_hash,account_id,source,answered_at) VALUES (?,?,'FRIEND',?)", gate, account, agreedAt);
        jdbc.update("INSERT INTO sponsor_question (gate_hash,account_id,answer,answered_at) VALUES (?,?,'LATER',?)", gate, account, agreedAt);

        // The code goes to the account's own address.
        UUID codeId = emails.startDeletion(paul.token, client);
        assertEquals(PAUL, mailbox.last().to());
        char[] code = mailbox.code();
        assertCode(EmailException.Code.INVALID_CODE, () -> emails.confirmDeletion(amina.token, client, codeId, code, 1_900),
                "another account cannot use Paul's code");
        assertCode(EmailException.Code.INVALID_CODE, () -> emails.confirmDeletion(paul.token, client, codeId, wrong(code), 1_900));
        assertBlocked(AccountDeletions.Blocker.RENOUNCE_REQUIRED, () -> emails.confirmDeletion(paul.token, client, codeId, code, 0));
        assertEquals("ACTIVE", status(paul.account), "nothing changes without the written renouncement");
        // A refund arrived after the amount was shown: the person must see and accept the new amount.
        Ledger.post(jdbc, gate, "refund:" + account, clock.instant(), List.of(new Ledger.Line("provider:fake", Ledger.account(account), 100)));
        assertBlocked(AccountDeletions.Blocker.RENOUNCE_REQUIRED, () -> emails.confirmDeletion(paul.token, client, codeId, code, 1_900),
                "never more than the amount shown");
        Ledger.post(jdbc, gate, "spent2:" + account, clock.instant(), List.of(new Ledger.Line(Ledger.account(account), Ledger.REVENUE, 100)));

        Instant closedAt = clock.instant();
        var closing = emails.confirmDeletion(paul.token, client, codeId, code, 1_900);
        assertEquals(closedAt.plus(AccountDeletions.DELAY), closing.dueAt());
        assertEquals("CLOSING", status(paul.account));
        assertEquals(0, jdbc.queryForObject("SELECT COUNT(*) FROM sponsor_question WHERE gate_hash=? AND account_id=?", Integer.class, gate, account));
        assertEquals(0, jdbc.queryForObject("SELECT COUNT(*) FROM account_welcome WHERE gate_hash=? AND account_id=?", Integer.class, gate, account));
        assertEquals(PAUL, mailbox.last().to());
        assertTrue(mailbox.last().subject().startsWith("Ton compte Ouimoon sera supprimé le"), "the address learns the date and how to cancel");
        assertThrows(SessionException.class, () -> sessions.signInMethods(paul.token, client), "every session ended");
        assertEquals(1, jdbc.queryForObject("SELECT COUNT(*) FROM account_deletion WHERE gate_hash=? AND account_id=? AND state='closing' "
                + "AND origin='APP' AND renounce_accepted=1 AND renounced_xaf=1900", Integer.class, gate, account));
        assertEquals(1, audits("ACCOUNT_CLOSING", account), "the closure is in the audit journal");
        assertEquals(0, jdbc.queryForObject("SELECT COUNT(*) FROM personal_offer_consent WHERE gate_hash=? AND account_id=?", Integer.class, gate, account),
                "the agreement to « Mes offres sur mesure » goes at the closing");
        assertEquals(1, jdbc.queryForObject("SELECT COUNT(*) FROM monthly_offer WHERE gate_hash=? AND account_id=? AND withdrawn_at IS NOT NULL",
                Integer.class, gate, account), "and the month's offer is over");

        // Not before the 30 days.
        clock.advance(AccountDeletions.DELAY.toSeconds() - 60);
        assertEquals(nothing(), emails.deletions().eraseDue(100));
        assertEquals("CLOSING", status(paul.account));

        clock.advance(120);
        // Founder, 11 December 2026: the condition Paul declared for his car (and its decision) goes with his account.
        var declaredAt = java.time.LocalDateTime.ofInstant(clock.instant(), java.time.ZoneOffset.UTC);
        jdbc.update("INSERT INTO vehicle_condition (gate_hash,id,account_id,level,state,pending_marker,declared_at) VALUES (?,?,?,2,'pending',1,?)",
                gate, UUID.randomUUID().toString(), account, declaredAt);
        jdbc.update("INSERT INTO vehicle_condition (gate_hash,id,account_id,level,state,declared_at,decided_at,decided_by,decision_key,vehicle_key) "
                + "VALUES (?,?,?,3,'validated',?,?,?,?,?)", gate, UUID.randomUUID().toString(), account, declaredAt, declaredAt,
                amina.account.toString(), UUID.randomUUID().toString(), "a".repeat(64));
        jdbc.update("INSERT INTO voyage_vehicle_seats (gate_hash,account_id,vehicle_key,seats,set_by,set_at) VALUES (?,?,?,15,?,?)",
                gate, account, "b".repeat(64), amina.account.toString(), declaredAt);
        // Founder, 16 December 2026: a photo Paul sent after his approval, still waiting, and an older one already judged.
        String file = UUID.randomUUID().toString();
        jdbc.update("INSERT INTO driver_application (gate_hash,id,account_id,requested_category,state,open_marker,version,key_id,vehicle_cipher,created_at,updated_at,submitted_at) "
                + "VALUES (?,?,?,'taxi','withdrawn',NULL,3,'cle-locale',?,?,?,?)", gate, file, account, new byte[32], declaredAt, declaredAt, declaredAt);
        for (boolean waiting : new boolean[] { true, false }) {
            String photo = UUID.randomUUID().toString();
            jdbc.update("INSERT INTO vehicle_photo (gate_hash,id,account_id,application_id,photo_view,current_marker,content_type,byte_size,width,height,key_id,request_mac,payload_mac,created_at,superseded_at) "
                    + "VALUES (?,?,?,?,'PH01',?,'image/jpeg',10,640,480,'cle-locale',?,?,?,?)", gate, photo, account, file, waiting ? 1 : null,
                    photo.replace("-", "").repeat(2), "c".repeat(64), declaredAt, waiting ? null : declaredAt);
            if (waiting) jdbc.update("INSERT INTO driver_piece_review (gate_hash,id,account_id,application_id,piece_code,photo_id,state,waiting_marker,sent_at) "
                    + "VALUES (?,?,?,?,'PH01',?,'waiting',1,?)", gate, UUID.randomUUID().toString(), account, file, photo, declaredAt);
            else jdbc.update("INSERT INTO driver_piece_review (gate_hash,id,account_id,application_id,piece_code,photo_id,state,sent_at,decided_at,decided_by,reason_code,decision_key) "
                    + "VALUES (?,?,?,?,'PH01',?,'to_correct',?,?,?,'PLATE_UNREADABLE',?)", gate, UUID.randomUUID().toString(), account, file, photo,
                    declaredAt, declaredAt, amina.account.toString(), UUID.randomUUID().toString());
        }
        // Founder, 12 December 2026: the nickname a driver called him by goes with his account too.
        jdbc.update("INSERT INTO identity_nickname (gate_hash,account_id,key_id,nickname_cipher,updated_at,window_start,changes) VALUES (?,?,?,?,?,?,1)",
                gate, account, "test-key", new byte[] { 1, 2, 3 }, declaredAt, declaredAt);
        // K92: how the person heard about Ouimoon goes; the commercial who signed him up keeps his count, without a name.
        String commercial = UUID.randomUUID().toString();
        jdbc.update("INSERT INTO account_welcome (gate_hash,account_id,source,answered_at) VALUES (?,?,'FRIEND',?)", gate, account, declaredAt);
        jdbc.update("INSERT INTO sponsor_question (gate_hash,account_id,answer,answered_at) VALUES (?,?,'LATER',?)", gate, account, declaredAt);
        jdbc.update("INSERT INTO commercial (gate_hash,id,key_id,name_cipher,city,code,active,created_by,created_at,updated_at) VALUES (?,?,'test-key',?,'DOUALA','ABCDEF',1,?,?,?)",
                gate, commercial, new byte[] { 1, 2, 3 }, account, declaredAt, declaredAt);
        jdbc.update("INSERT INTO commercial_link (gate_hash,account_id,commercial_id,linked_at) VALUES (?,?,?,?)", gate, account, commercial, declaredAt);
        long revenue = Ledger.balance(jdbc, gate, Ledger.REVENUE);
        assertEquals(new AccountDeletions.Round(1, 0, 0, List.of()), emails.deletions().eraseDue(100));
        assertEquals(0, jdbc.queryForObject("SELECT COUNT(*) FROM identity_nickname WHERE gate_hash=? AND account_id=?", Integer.class, gate, account),
                "no nickname remains");
        assertEquals(0, jdbc.queryForObject("SELECT COUNT(*) FROM sponsor_question WHERE gate_hash=? AND account_id=?", Integer.class, gate, account));
        assertEquals(0, jdbc.queryForObject("SELECT COUNT(*) FROM account_welcome WHERE gate_hash=? AND account_id=?", Integer.class, gate, account),
                "nor how he heard about Ouimoon");
        assertEquals(1, jdbc.queryForObject("SELECT COUNT(*) FROM commercial_link WHERE gate_hash=? AND account_id=?", Integer.class, gate, account));
        assertEquals(0, jdbc.queryForObject("SELECT COUNT(*) FROM monthly_offer WHERE gate_hash=? AND account_id=?", Integer.class, gate, account),
                "nor what he was offered");
        assertEquals("DELETED", status(paul.account));
        assertEquals(0, jdbc.queryForObject("SELECT COUNT(*) FROM vehicle_condition WHERE gate_hash=? AND account_id=?", Integer.class, gate, account),
                "no condition of his car remains");
        assertEquals(0, jdbc.queryForObject("SELECT COUNT(*) FROM voyage_vehicle_seats WHERE gate_hash=? AND account_id=?", Integer.class, gate, account),
                "no voyage seats of his car remain");
        assertEquals(0, jdbc.queryForObject("SELECT COUNT(*) FROM driver_piece_review WHERE gate_hash=? AND account_id=?", Integer.class, gate, account),
                "no piece sent after the approval waits, and no decision about one remains");
        assertEquals(1, audits("ACCOUNT_ERASED", account));
        assertEquals(0, jdbc.queryForObject("SELECT COUNT(*) FROM identity_account WHERE gate_hash=? AND id=? AND (email_lookup_mac IS NOT NULL "
                + "OR email_cipher IS NOT NULL OR password_hash IS NOT NULL OR phone_lookup_mac IS NOT NULL OR google_lookup_mac IS NOT NULL)",
                Integer.class, gate, account), "no way to sign in remains");
        assertEquals(0, jdbc.queryForObject("SELECT COUNT(*) FROM identity_email_code WHERE gate_hash=? AND account_id=?", Integer.class, gate, account));
        assertEquals(0, Ledger.balance(jdbc, gate, Ledger.account(account)));
        assertEquals(0, Ledger.balance(jdbc, gate, Ledger.earnings(account)));
        assertEquals(revenue + 1_900, Ledger.balance(jdbc, gate, Ledger.REVENUE), "the balance given up stays in the accounts");
        assertEquals(1_900, jdbc.queryForObject("SELECT renounced_xaf FROM account_deletion WHERE gate_hash=? AND account_id=? AND state='erased'",
                Integer.class, gate, account));
        assertEquals(1, jdbc.queryForObject("SELECT COUNT(*) FROM payment WHERE gate_hash=? AND account_id=?", Integer.class, gate, account),
                "the payment stays, under the bare account id");

        assertCode(EmailException.Code.INVALID_CREDENTIALS, () -> emails.signIn(PAUL, PASSWORD, client));
        try (SessionGrant again = emails.register(PAUL, PASSWORD, client)) {
            assertNotEquals(paul.account, again.accountId(), "the address is free again, for a new account");
        }
        assertEquals(nothing(), emails.deletions().eraseDue(100), "nothing twice");
    }

    /** Review of 5 December 2026: money arriving after the closure is never given up without the person. */
    /** The e-mail of the closure leaves once the next person's turn has come: a slow e-mail service stops nobody. */
    @Test void aSlowEmailServiceStopsNobodyWhileAnAccountIsClosed() throws Exception {
        Login paul = register(PAUL), amina = register(AMINA);
        UUID codeId = emails.startDeletion(paul.token, client);
        char[] code = mailbox.code();
        var sending = new java.util.concurrent.CountDownLatch(1);
        var answered = new java.util.concurrent.CountDownLatch(1);
        mailbox.answering = () -> {
            sending.countDown();
            try { answered.await(15, java.util.concurrent.TimeUnit.SECONDS); } catch (InterruptedException stop) { Thread.currentThread().interrupt(); }
        };
        var phone = java.util.concurrent.Executors.newSingleThreadExecutor();
        try {
            var closing = phone.submit(() -> emails.confirmDeletion(paul.token, client, codeId, code, 0));
            assertTrue(sending.await(10, java.util.concurrent.TimeUnit.SECONDS));
            assertEquals("CLOSING", status(paul.account), "kept before the e-mail leaves");
            assertEquals(amina.account, sessions.withAuthenticatedSession(amina.token, client, s -> s.accountId()), "Amina books meanwhile");
            answered.countDown();
            assertEquals(clock.instant().plus(AccountDeletions.DELAY), closing.get(10, java.util.concurrent.TimeUnit.SECONDS).dueAt());
        } finally { answered.countDown(); phone.shutdownNow(); }
        assertTrue(mailbox.last().subject().startsWith("Ton compte Ouimoon sera supprimé le"));
    }

    @Test void moneyArrivingAfterTheClosurePostponesTheErasureAndIsNamedForAnAgent() {
        Login amina = register(AMINA);
        String account = amina.account.toString();
        Ledger.post(jdbc, gate, "topup:" + account, clock.instant(), List.of(new Ledger.Line("provider:fake", Ledger.account(account), 300)));
        UUID codeId = emails.startDeletion(amina.token, client);
        emails.confirmDeletion(amina.token, client, codeId, mailbox.code(), 300);
        // A late Mobile Money success (R07) reaches the closed account.
        Ledger.post(jdbc, gate, "late:" + account, clock.instant(), List.of(new Ledger.Line("provider:fake", Ledger.account(account), 1_000)));
        clock.advance(AccountDeletions.DELAY.toSeconds() + 60);
        var round = emails.deletions().eraseDue(100);
        assertEquals(0, round.erased());
        assertEquals(1, round.postponed());
        assertEquals("MONEY_ADDED", round.waiting().getFirst().reason());
        assertNotNull(round.waiting().getFirst().deletionId(), "the register id lets an agent find it, without a name");
        assertEquals("CLOSING", status(amina.account));
        assertEquals(1_300, Ledger.balance(jdbc, gate, Ledger.account(account)), "nothing was taken");
        // Signing in again cancels the deletion: the person finds the whole balance.
        try (SessionGrant back = emails.signIn(AMINA, PASSWORD, client)) { assertEquals(amina.account, back.accountId()); }
        assertEquals("ACTIVE", status(amina.account));
        assertEquals(1, audits("ACCOUNT_DELETION_CANCELLED", account));
    }

    /**
     * Second review of E1/E5 (6 December 2026, R2): a debt (earnings taken back for a refund after they were withdrawn)
     * is settled before the account goes; it is never netted against the other pocket nor dropped by the erasure.
     */
    @Test void aDebtIsSettledBeforeTheAccountIsClosedAndHoldsTheErasure() {
        Login amina = register(AMINA);
        String account = amina.account.toString();
        Ledger.post(jdbc, gate, "taken:" + account, clock.instant(), List.of(new Ledger.Line(Ledger.earnings(account), Ledger.REVENUE, 300)));
        var check = emails.deletionCheck(amina.token, client);
        assertEquals(AccountDeletions.Blocker.DEBT_TO_SETTLE, check.blocker());
        assertEquals(0, check.earningsXaf(), "a debt is not shown as money to give up");
        assertFalse(check.renounceNeeded());
        int mails = mailbox.sent.size();
        assertBlocked(AccountDeletions.Blocker.DEBT_TO_SETTLE, () -> emails.startDeletion(amina.token, client));
        assertEquals(mails, mailbox.sent.size(), "no code while the debt is there");
        // 500 F of credit do not settle 300 F owed on the earnings.
        Ledger.post(jdbc, gate, "topup:" + account, clock.instant(), List.of(new Ledger.Line("provider:fake", Ledger.account(account), 500)));
        assertEquals(AccountDeletions.Blocker.DEBT_TO_SETTLE, emails.deletionCheck(amina.token, client).blocker());
        // A ride fills the hole: the account can be closed, giving up the 500 F of credit.
        Ledger.post(jdbc, gate, "ride:" + account, clock.instant(), List.of(new Ledger.Line("provider:fake", Ledger.earnings(account), 300)));
        assertNull(emails.deletionCheck(amina.token, client).blocker());
        UUID codeId = emails.startDeletion(amina.token, client);
        emails.confirmDeletion(amina.token, client, codeId, mailbox.code(), 500);
        assertEquals("CLOSING", status(amina.account));

        // A debt that appears after the closure holds the erasure, named for an agent; nothing is posted.
        Ledger.post(jdbc, gate, "taken2:" + account, clock.instant(), List.of(new Ledger.Line(Ledger.earnings(account), Ledger.REVENUE, 100)));
        clock.advance(AccountDeletions.DELAY.toSeconds() + 60);
        var round = emails.deletions().eraseDue(100);
        assertEquals(0, round.erased());
        assertEquals("DEBT_TO_SETTLE", round.waiting().getFirst().reason());
        assertEquals("CLOSING", status(amina.account));
        assertEquals(500, Ledger.balance(jdbc, gate, Ledger.account(account)));
        assertEquals(-100, Ledger.balance(jdbc, gate, Ledger.earnings(account)));
    }

    /** Second review of 5 December 2026: a payment still waiting at the operator, however old, holds the erasure. */
    @Test void anOldPaymentStillWaitingAtTheOperatorHoldsTheErasureUntilItIsSettled() {
        Login paul = register(PAUL);
        UUID period = period(paul.account);
        var pending = payments.pay(paul.token, client, UUID.randomUUID(), "subscription", period, "cm.mtn", "677777777", null);
        clock.advance(Duration.ofDays(2).toSeconds());
        Login back = signIn(PAUL);
        assertNull(emails.deletionCheck(back.token, client).blocker(), "two days without an answer: the person can close the account");
        UUID codeId = emails.startDeletion(back.token, client);
        char[] code = mailbox.code();
        assertBlocked(AccountDeletions.Blocker.RENOUNCE_REQUIRED, () -> emails.confirmDeletion(back.token, client, codeId, code, 500),
                "nothing is left: no amount is accepted but 0");
        emails.confirmDeletion(back.token, client, codeId, code, 0);

        clock.advance(AccountDeletions.DELAY.toSeconds() + 60);
        var round = emails.deletions().eraseDue(100);
        assertEquals(0, round.erased());
        assertEquals("PAYMENT_PENDING", round.waiting().getFirst().reason(), "its money could arrive after the erasure");
        assertEquals("CLOSING", status(paul.account));

        // The operator answers (or an agent settles the finance case): the erasure goes on at the next round.
        provider.settle(pending.paymentId(), PaymentProvider.State.FAILED);
        payments.refreshPending(10);
        assertEquals(new AccountDeletions.Round(1, 0, 0, List.of()), emails.deletions().eraseDue(100));
        assertEquals("DELETED", status(paul.account));
    }

    private void minimum(int xaf, UUID by) {
        jdbc.update("INSERT INTO platform_setting (gate_hash,name,int_value,updated_at,updated_by) VALUES (?,?,?,UTC_TIMESTAMP(6),?) ON DUPLICATE KEY UPDATE int_value=?",
                gate, WithdrawalMinimum.SETTING, xaf, by.toString(), xaf);
    }

    /** K104: what was given up in writing stays given up when the minimum is lowered before the day of the erasure. */
    @Test void aLowerMinimumNeverHoldsBackADeletionAlreadyAcceptedAndNewMoneyStillDoes() {
        Login paul = register(PAUL), amina = register(AMINA);
        minimum(5_000, amina.account);
        for (Login person : List.of(paul, amina)) {
            Ledger.post(jdbc, gate, "topup:" + person.account, clock.instant(),
                    List.of(new Ledger.Line("provider:fake", Ledger.account(person.account.toString()), 4_000)));
            UUID codeId = emails.startDeletion(person.token, client);
            emails.confirmDeletion(person.token, client, codeId, mailbox.code(), 4_000);
            clock.advance(61);
        }
        minimum(1_000, amina.account);
        Ledger.post(jdbc, gate, "late:" + amina.account, clock.instant(),
                List.of(new Ledger.Line("provider:fake", Ledger.account(amina.account.toString()), 1)));
        clock.advance(AccountDeletions.DELAY.toSeconds() + 60);
        var round = emails.deletions().eraseDue(100);
        assertEquals(1, round.erased(), "4 000 F given up, and nothing came since");
        assertEquals("DELETED", status(paul.account));
        assertEquals(1, round.postponed());
        assertEquals("CLOSING", status(amina.account), "one more franc: never taken without her");
        assertEquals("MONEY_TO_WITHDRAW", round.waiting().getFirst().reason());
    }

    /** Review of 5 December 2026: what still blocks, and what no longer traps the person. */
    @Test void aPaymentUnderReviewAVoyageJustDepartedBlockButABalanceTooSmallToWithdrawCanBeGivenUp() {
        Login paul = register(PAUL);
        Login amina = register(AMINA);
        String account = paul.account.toString();

        // 1 999 F cannot be withdrawn: it can be given up, the person is not stuck. From 2 000 F, fee included, it can leave.
        long smallest = WithdrawalMinimum.DEFAULT_XAF;
        assertEquals(2_000, smallest);
        Ledger.post(jdbc, gate, "topup:" + account, clock.instant(), List.of(new Ledger.Line("provider:fake", Ledger.account(account), smallest - 1)));
        var check = emails.deletionCheck(paul.token, client);
        assertNull(check.blocker());
        assertTrue(check.renounceNeeded());
        Ledger.post(jdbc, gate, "topup2:" + account, clock.instant(), List.of(new Ledger.Line("provider:fake", Ledger.account(account), 1)));
        assertEquals(AccountDeletions.Blocker.MONEY_TO_WITHDRAW, emails.deletionCheck(paul.token, client).blocker(), "this one can be withdrawn");
        assertEquals(2_000, emails.deletionCheck(paul.token, client).withdrawFirstXaf());
        // K104: a higher minimum of the founder's lets the same 2 000 F be given up; a lower one changes nothing here, so that
        // nobody whose copy of the app still asks for 2 000 F is left unable both to withdraw and to delete.
        for (int minimum : new int[] { 2_100, 500 }) {
            minimum(minimum, amina.account);
            var under = emails.deletionCheck(paul.token, client);
            assertEquals(Math.max(minimum, 2_000), under.withdrawFirstXaf());
            assertEquals(minimum > 2_000 ? null : AccountDeletions.Blocker.MONEY_TO_WITHDRAW, under.blocker());
            assertEquals(minimum > 2_000, under.renounceNeeded());
            assertEquals(minimum > 2_000 ? Long.valueOf(2_000) : Long.valueOf(0), new org.springframework.transaction.support.TransactionTemplate(
                    new DataSourceTransactionManager(jdbc.getDataSource())).execute(s -> emails.deletions().renounceOffer(paul.account)));
        }
        jdbc.update("DELETE FROM platform_setting WHERE gate_hash=?", gate);
        Ledger.post(jdbc, gate, "spent:" + account, clock.instant(), List.of(new Ledger.Line(Ledger.account(account), Ledger.REVENUE, smallest)));

        // A payment under review (amount different at the operator) waits for an agent: it blocks.
        UUID period = period(paul.account);
        var pending = payments.pay(paul.token, client, UUID.randomUUID(), "subscription", period, "cm.mtn", "677777777", null);
        jdbc.update("UPDATE payment SET state='review' WHERE gate_hash=? AND id=?", gate, pending.paymentId().toString());
        assertEquals(AccountDeletions.Blocker.PAYMENT_IN_PROGRESS, emails.deletionCheck(paul.token, client).blocker());
        jdbc.update("UPDATE payment SET state='failed' WHERE gate_hash=? AND id=?", gate, pending.paymentId().toString());
        assertNull(emails.deletionCheck(paul.token, client).blocker());

        // A voyage that left an hour ago, not yet settled: the passenger and the driver wait for it.
        UUID voyage = voyage(amina.account, clock.instant().minusSeconds(3_600));
        UUID seat = reservation(voyage, paul.account, "confirmed");
        assertEquals(AccountDeletions.Blocker.VOYAGE_AHEAD, emails.deletionCheck(paul.token, client).blocker());
        assertEquals(AccountDeletions.Blocker.VOYAGE_AHEAD, emails.deletionCheck(amina.token, client).blocker());
        clock.advance(Duration.ofDays(3).toSeconds());
        Login paulAgain = signIn(PAUL);
        assertEquals(AccountDeletions.Blocker.VOYAGE_AHEAD, emails.deletionCheck(paulAgain.token, client).blocker(),
                "his money is still held: the assistance may give it back to him");
        Login aminaAgain = signIn(AMINA);
        assertEquals(AccountDeletions.Blocker.VOYAGE_AHEAD, emails.deletionCheck(aminaAgain.token, client).blocker(),
                "the driver settles their passengers first");
        jdbc.update("UPDATE voyage_reservation SET state='no_show',ended_at=? WHERE gate_hash=? AND id=?",
                LocalDateTime.ofInstant(clock.instant(), ZoneOffset.UTC), gate, seat.toString());
        assertNull(emails.deletionCheck(aminaAgain.token, client).blocker());
    }

    /**
     * E5: a refund waiting for FINANCE will credit the client and, when the driver is at fault, take from his earnings:
     * both wait for it before closing their account; a driver not at fault does not.
     */
    @Test void aRefundWaitingForFinanceHoldsTheClientAndTheDriverAtFault() {
        Login paul = register(PAUL);
        Login amina = register(AMINA);
        UUID voyage = voyage(amina.account, clock.instant().minus(Duration.ofDays(3)));
        UUID seat = reservation(voyage, paul.account, "confirmed");
        var at = LocalDateTime.ofInstant(clock.instant().minus(Duration.ofDays(3)), ZoneOffset.UTC);
        jdbc.update("UPDATE voyage_reservation SET state='boarded',boarded_at=?,ended_at=?,refund_xaf=0,driver_xaf=4500,waka_xaf=500,fee_percent=0 "
                + "WHERE gate_hash=? AND id=?", at, at, gate, seat.toString());
        assertNull(emails.deletionCheck(paul.token, client).blocker());
        assertNull(emails.deletionCheck(amina.token, client).blocker());
        UUID incident = UUID.randomUUID(), decision = UUID.randomUUID(), refund = UUID.randomUUID();
        var now = LocalDateTime.ofInstant(clock.instant(), ZoneOffset.UTC);
        jdbc.update("INSERT INTO incident (gate_hash,id,reservation_kind,voyage_reservation_id,reporter_account_id,reporter_role,client_account_id,"
                + "driver_account_id,category,state,open_marker,version,request_mac,payload_mac,created_at,updated_at) "
                + "VALUES (?,?,'voyage',?,?,'client',?,?,'payment','decided',1,2,?,?,?,?)", gate, incident.toString(), seat.toString(),
                paul.account.toString(), paul.account.toString(), amina.account.toString(), "d".repeat(64), "e".repeat(64), now, now);
        jdbc.update("INSERT INTO incident_message (gate_hash,id,incident_id,author_account_id,author_role,kind,decision,reason_code,key_id,"
                + "request_mac,payload_mac,created_at,position) VALUES (?,?,?,?,'assistance','decision','refund_review','LATE_DEPARTURE','cle-locale',?,?,?,1)",
                gate, decision.toString(), incident.toString(), UUID.randomUUID().toString(), "f".repeat(64), "e".repeat(64), now);
        jdbc.update("INSERT INTO refund_request (gate_hash,id,incident_id,reservation_kind,voyage_reservation_id,client_account_id,driver_account_id,"
                + "amount_xaf,fault,state,pending_marker,version,decision_message_id,decided_by,decided_reason_code,decided_at) "
                + "VALUES (?,?,?,'voyage',?,?,?,1500,'driver','pending',1,1,?,?,'LATE_DEPARTURE',?)", gate, refund.toString(), incident.toString(),
                seat.toString(), paul.account.toString(), amina.account.toString(), decision.toString(), UUID.randomUUID().toString(), now);
        assertEquals(AccountDeletions.Blocker.PAYMENT_IN_PROGRESS, emails.deletionCheck(paul.token, client).blocker(), "the client waits for his refund");
        assertEquals(AccountDeletions.Blocker.PAYMENT_IN_PROGRESS, emails.deletionCheck(amina.token, client).blocker(), "the driver at fault too");
        assertBlocked(AccountDeletions.Blocker.PAYMENT_IN_PROGRESS, () -> emails.startDeletion(paul.token, client));
        jdbc.update("UPDATE refund_request SET fault='none' WHERE gate_hash=? AND id=?", gate, refund.toString());
        assertNull(emails.deletionCheck(amina.token, client).blocker(), "nothing is taken from a driver who is not at fault");
        assertEquals(AccountDeletions.Blocker.PAYMENT_IN_PROGRESS, emails.deletionCheck(paul.token, client).blocker());
        jdbc.update("UPDATE refund_request SET state='rejected',pending_marker=NULL,version=2,settled_by=?,settled_at=?,settled_reason_code='NO_EVIDENCE' "
                + "WHERE gate_hash=? AND id=?", UUID.randomUUID().toString(), now, gate, refund.toString());
        assertNull(emails.deletionCheck(paul.token, client).blocker(), "a refused refund holds nothing");
    }

    /**
     * Second review M-2 (6 December 2026): a driver whose payment is disputed could close his account before ASSISTANCE
     * decided, and the refund then found nobody to take it from. He waits for the decision (open, or contested again),
     * and so does the erasure; a problem report holds nothing, and the client who disputes is not held.
     */
    @Test void anOpenPaymentDisputeHoldsTheDriverButNeitherTheClientNorAProblemReport() {
        Login paul = register(PAUL);
        Login amina = register(AMINA);
        UUID seat = boardedSeat(paul, amina);
        incident(seat, paul, amina, "behaviour", "open");
        assertNull(emails.deletionCheck(amina.token, client).blocker(), "a problem report decides no money");
        UUID dispute = incident(seat, paul, amina, "payment", "open");
        var check = emails.deletionCheck(amina.token, client);
        assertEquals(AccountDeletions.Blocker.PAYMENT_DISPUTE_OPEN, check.blocker());
        assertFalse(check.renounceNeeded());
        int mails = mailbox.sent.size();
        assertBlocked(AccountDeletions.Blocker.PAYMENT_DISPUTE_OPEN, () -> emails.startDeletion(amina.token, client));
        assertEquals(mails, mailbox.sent.size(), "no code while the dispute is examined");
        assertNull(emails.deletionCheck(paul.token, client).blocker(), "the client is not held: deleting gives the dispute up");
        incidentState(dispute, "decided");
        assertNull(emails.deletionCheck(amina.token, client).blocker(), "decided: nothing more can be taken without a refund request");
        incidentState(dispute, "contested");
        assertEquals(AccountDeletions.Blocker.PAYMENT_DISPUTE_OPEN, emails.deletionCheck(amina.token, client).blocker(), "a contest reopens it");
        incidentState(dispute, "decided");
        UUID codeId = emails.startDeletion(amina.token, client);
        char[] code = mailbox.code();
        // Contested again after the code was sent: the code waits while it is examined.
        incidentState(dispute, "contested");
        assertBlocked(AccountDeletions.Blocker.PAYMENT_DISPUTE_OPEN, () -> emails.confirmDeletion(amina.token, client, codeId, code, 0));
        incidentState(dispute, "decided");
        emails.confirmDeletion(amina.token, client, codeId, code, 0);
        assertEquals("CLOSING", status(amina.account));

        // Contested after the closure: the erasure waits, named for an agent, and goes on once it is decided.
        incidentState(dispute, "contested");
        clock.advance(AccountDeletions.DELAY.toSeconds() + 60);
        var round = emails.deletions().eraseDue(100);
        assertEquals(0, round.erased());
        assertEquals("PAYMENT_DISPUTE_OPEN", round.waiting().getFirst().reason());
        assertEquals("CLOSING", status(amina.account));
        incidentState(dispute, "decided");
        assertEquals(1, emails.deletions().eraseDue(100).erased());
        assertEquals("DELETED", status(amina.account));
    }

    /**
     * Second review M-1 (6 December 2026): the reserve of the e-mail budget is for deletion codes sent to a verified
     * address. A code for an address never verified is an ordinary e-mail: it stops where the other e-mails stop, and
     * the reserve is still there for a verified account. Here 3 ordinary e-mails an hour, 4 in all.
     */
    @Test void aDeletionCodeForAnAddressNeverVerifiedLeavesTheReserveToTheVerifiedAccounts() {
        var budgeted = new EmailAccounts(sessions, new ProfileCrypto(keys[3], keys[4], "email-local", random),
                new PasswordHasher(1_000, random), mailbox, EmailAccounts.Policy.standard(), random,
                new EmailBudget(clock::millis, 4, 40, 20, 1, 1));
        Login paul = register(PAUL);
        Login amina = register(AMINA);
        jdbc.update("UPDATE identity_account SET email_verified_at=? WHERE gate_hash=? AND id=?",
                LocalDateTime.ofInstant(clock.instant(), ZoneOffset.UTC), gate, amina.account.toString());
        for (int i = 0; i < 3; i++) assertNotNull(budgeted.startDeletion(paul.token, client, "v4:cb007107"), "ordinary e-mail " + (i + 1));
        var refused = assertThrows(EmailException.class, () -> budgeted.startDeletion(paul.token, client, "v4:cb007107"));
        assertEquals(EmailException.Code.RATE_LIMITED, refused.code());
        assertEquals(3_600, refused.retryAfterSeconds(), "an address never verified stops with the ordinary e-mails");
        int mails = mailbox.sent.size();
        assertNotNull(budgeted.startDeletion(amina.token, client, "v4:c6336404"), "the reserve is still there for a verified address");
        assertEquals(mails + 1, mailbox.sent.size());
        assertEquals(3_600, assertThrows(EmailException.class, () -> budgeted.startDeletion(amina.token, client, "v4:c6336404"))
                .retryAfterSeconds(), "past the whole budget nothing leaves");
    }

    @Test void signingInAgainWithinThe30DaysCancelsTheDeletion() {
        Login amina = register(AMINA);
        UUID codeId = emails.startDeletion(amina.token, client);
        emails.confirmDeletion(amina.token, client, codeId, mailbox.code(), 0);
        assertEquals("CLOSING", status(amina.account));
        assertCode(EmailException.Code.INVALID_CREDENTIALS, () -> emails.deletionCheck(amina.token, client));

        clock.advance(Duration.ofDays(10).toSeconds());
        try (SessionGrant back = emails.signIn(AMINA, PASSWORD, client)) {
            assertEquals(amina.account, back.accountId());
        }
        assertEquals("ACTIVE", status(amina.account));
        assertNull(jdbc.queryForObject("SELECT deletion_due_at FROM identity_account WHERE gate_hash=? AND id=?", LocalDateTime.class,
                gate, amina.account.toString()));
        assertEquals("cancelled", jdbc.queryForObject("SELECT state FROM account_deletion WHERE gate_hash=? AND account_id=?", String.class,
                gate, amina.account.toString()));

        clock.advance(Duration.ofDays(25).toSeconds());
        assertEquals(nothing(), emails.deletions().eraseDue(100));
        assertEquals("ACTIVE", status(amina.account));
    }

    @Test void aTeamMemberCannotDeleteTheirAccountAndAnAgentClosesARequestOnlyWhenNothingIsLeft() {
        Login founder = register(FOUNDER);
        var admin = new PersistentAdminService(sessions, jdbc, manager, new AdminCrypto(keys[9], keys[10], "cle-admin", random), POLICY, clock);
        char[] adminToken = openAll(admin, founder);
        assertEquals(AccountDeletions.Blocker.STAFF, emails.deletionCheck(founder.token, client).blocker(), "the founder removes the functions first");
        assertBlocked(AccountDeletions.Blocker.STAFF, () -> emails.startDeletion(founder.token, client));

        Login paul = register(PAUL);
        Login amina = register(AMINA);
        var requests = new PersistentPrivacyService(sessions, jdbc, privacyCrypto, clock);
        var handling = new PrivacyAdminService(sessions, admin, jdbc, privacyCrypto, emails.deletions());
        var paulRequest = requests.request(paul.token, client, UUID.randomUUID(), PersistentPrivacyService.Kind.DELETION, "Merci de fermer mon compte");
        var aminaRequest = requests.request(amina.token, client, UUID.randomUUID(), PersistentPrivacyService.Kind.DELETION, null);

        // 500 F left: only Paul can give it up, from the app.
        String account = paul.account.toString();
        Ledger.post(jdbc, gate, "topup:" + account, clock.instant(), List.of(new Ledger.Line("provider:fake", Ledger.account(account), 500)));
        assertAdmin(AdminException.Code.ACCOUNT_BUSY,
                () -> handling.close(founder.token, client, adminToken, paulRequest.requestId(), "completed", "ACCOUNT_CLOSED_BY_PROCEDURE"));
        assertEquals("ACTIVE", status(paul.account));
        assertEquals("received", requestState(paulRequest.requestId()), "the request stays open");
        assertEquals("MONEY_LEFT", jdbc.queryForObject("SELECT reason_code FROM audit_event WHERE event_type='PRIVACY_REQUEST_CLOSE_REFUSED' AND object_ref=?",
                String.class, paulRequest.requestId().toString()));

        Ledger.post(jdbc, gate, "spent:" + account, clock.instant(), List.of(new Ledger.Line(Ledger.account(account), Ledger.REVENUE, 500)));
        var closed = handling.close(founder.token, client, adminToken, paulRequest.requestId(), "completed", "ACCOUNT_CLOSED_BY_PROCEDURE");
        assertEquals("completed", closed.outcome());
        assertEquals("CLOSING", status(paul.account), "« Traitée » now closes the account");
        assertEquals(PAUL, mailbox.last().to());
        assertThrows(SessionException.class, () -> sessions.signInMethods(paul.token, client));
        assertEquals(1, jdbc.queryForObject("SELECT COUNT(*) FROM account_deletion WHERE gate_hash=? AND account_id=? AND origin='PRIVACY' "
                + "AND renounce_accepted=0 AND state='closing'", Integer.class, gate, account));

        // A suspended account: the agent looks at why first; refusing the request changes nothing.
        jdbc.update("UPDATE identity_account SET status='DISABLED' WHERE gate_hash=? AND id=?", gate, amina.account.toString());
        assertAdmin(AdminException.Code.ACCOUNT_BUSY,
                () -> handling.close(founder.token, client, adminToken, aminaRequest.requestId(), "completed", "ACCOUNT_CLOSED_BY_PROCEDURE"));
        assertEquals("refused", handling.close(founder.token, client, adminToken, aminaRequest.requestId(), "refused", "ACCOUNT_SUSPENDED").outcome());
        assertEquals("DISABLED", status(amina.account));
        assertEquals(0, jdbc.queryForObject("SELECT COUNT(*) FROM account_deletion WHERE gate_hash=? AND account_id=?", Integer.class,
                gate, amina.account.toString()));
    }

    /** Founder, 22 December 2026 (« que tout ce qui est sur l'application ait de vrais rôles »): « Ouimoon te répondra » is true. */
    @Test void aRequestOfDataCanBeAnsweredTheAddressIsReadOnlyWhileItIsOpenAndThePersonIsToldOnce() {
        Login founder = register(FOUNDER);
        var admin = new PersistentAdminService(sessions, jdbc, manager, new AdminCrypto(keys[9], keys[10], "cle-admin", random), POLICY, clock);
        char[] adminToken = openAll(admin, founder);
        Login paul = register(PAUL), amina = register(AMINA);
        jdbc.update("UPDATE identity_account SET email_verified_at=created_at WHERE gate_hash=? AND id=?", gate, paul.account.toString());
        var requests = new PersistentPrivacyService(sessions, jdbc, privacyCrypto, clock);
        var handling = new PrivacyAdminService(sessions, admin, jdbc, privacyCrypto, emails);
        UUID access = requests.request(paul.token, client, UUID.randomUUID(), PersistentPrivacyService.Kind.ACCESS, "Toutes mes courses").requestId();
        UUID unproven = requests.request(amina.token, client, UUID.randomUUID(), PersistentPrivacyService.Kind.ACCESS, null).requestId();
        UUID own = requests.request(founder.token, client, UUID.randomUUID(), PersistentPrivacyService.Kind.ACCESS, null).requestId();

        assertEquals(PAUL, handling.contact(founder.token, client, adminToken, access).email());
        assertEquals(1, jdbc.queryForObject("SELECT COUNT(*) FROM audit_event WHERE event_type='PRIVACY_CONTACT_READ' AND object_ref=?",
                Integer.class, access.toString()), "each reading of an address is in the journal");
        assertAdmin(AdminException.Code.NOT_FOUND, () -> handling.contact(founder.token, client, adminToken, own));
        assertAdmin(AdminException.Code.NOT_FOUND, () -> handling.contact(founder.token, client, adminToken, UUID.randomUUID()));

        int before = mailbox.sent.size();
        handling.close(founder.token, client, adminToken, access, "completed", "DEMANDE_TRAITEE");
        assertEquals(before + 1, mailbox.sent.size(), "the person is told");
        assertEquals(PAUL, mailbox.last().to());
        assertTrue(mailbox.last().text().contains("traitée") && !mailbox.last().text().contains("DEMANDE_TRAITEE"), "plain words, never the team's code");
        handling.close(founder.token, client, adminToken, access, "completed", "DEMANDE_TRAITEE");
        assertEquals(before + 1, mailbox.sent.size(), "asked again, told once");
        assertAdmin(AdminException.Code.NOT_FOUND, () -> handling.contact(founder.token, client, adminToken, access));

        handling.close(founder.token, client, adminToken, unproven, "refused", "DEMANDE_ABUSIVE");
        assertEquals(before + 1, mailbox.sent.size(), "an address never confirmed may be someone else's: nothing about a request goes to it");
    }

    /** K46, founder's decision of 5 December 2026 (« Code envoyé au compte »): the code proves the address, then the app's rules. */
    @Test void aDeletionAskedByEmailIsProvedByTheCodeSentToTheAccountThenClosedWithTheRulesOfTheApp() {
        Login founder = register(FOUNDER);
        var admin = new PersistentAdminService(sessions, jdbc, manager, new AdminCrypto(keys[9], keys[10], "cle-admin", random), POLICY, clock);
        char[] adminToken = openAll(admin, founder);
        var handling = new PrivacyAdminService(sessions, admin, jdbc, privacyCrypto, emails);
        Login paul = register(PAUL);
        String account = paul.account.toString();
        Ledger.post(jdbc, gate, "topup:" + account, clock.instant(), List.of(new Ledger.Line("provider:fake", Ledger.account(account), 700)));

        // The agent types the address of the e-mail received; the code goes to that address, never to the agent, with the
        // small balance left: sending the code back gives it up (the person's own proof, never the agent's word).
        int before = mailbox.sent.size();
        var first = handling.startEmailDeletion(founder.token, client, adminToken, " Paul.Etoa@gmail.com ");
        assertEquals(before + 1, mailbox.sent.size());
        assertEquals(PAUL, mailbox.last().to());
        assertTrue(mailbox.last().text().contains("Il te reste 700 F sur ton compte, trop peu pour un retrait. En renvoyant ce code, "
                + "tu renonces à ces 700 F"), mailbox.last().text());
        char[] firstCode = mailbox.code();
        assertEquals(clock.instant().plus(Duration.ofDays(3)), first.expiresAt());
        assertEquals(1, jdbc.queryForObject("SELECT COUNT(*) FROM privacy_email_deletion WHERE gate_hash=? AND id=? AND email_mac=? AND code_mac=? "
                + "AND account_id=? AND offered_xaf=700", Integer.class, gate, first.requestId().toString(), emails.addressMac(PAUL),
                emails.requestCodeMac(first.requestId(), new String(firstCode)), account), "only keyed hashes of the address and of the code");
        assertEquals(0, jdbc.queryForObject("SELECT COUNT(*) FROM privacy_email_deletion WHERE gate_hash=? AND (email_mac LIKE '%@%' OR code_mac=?)",
                Integer.class, gate, new String(firstCode)), "neither the address nor the code is kept");

        assertAdmin(AdminException.Code.WRONG_CODE,
                () -> handling.confirmEmailDeletion(founder.token, client, adminToken, first.requestId(), wrong(firstCode)));
        assertEquals("ACTIVE", status(paul.account));

        // 100 F more arrived since: the e-mail no longer says what is left, and nothing is given up that the person did not see.
        Ledger.post(jdbc, gate, "topup2:" + account, clock.instant(), List.of(new Ledger.Line("provider:fake", Ledger.account(account), 100)));
        var waiting = handling.confirmEmailDeletion(founder.token, client, adminToken, first.requestId(), firstCode);
        assertEquals("WAITING", waiting.state());
        assertEquals("RENOUNCE_REQUIRED", waiting.blocker());
        assertEquals(800L, waiting.leftXaf());
        assertEquals("ACTIVE", status(paul.account));

        // A new code states the 800 F; sending it back gives them up and closes the account.
        var started = handling.startEmailDeletion(founder.token, client, adminToken, PAUL);
        assertTrue(mailbox.last().text().contains("tu renonces à ces 800 F"), mailbox.last().text());
        char[] code = mailbox.code();
        var closed = handling.confirmEmailDeletion(founder.token, client, adminToken, started.requestId(), code);
        assertEquals("CLOSED", closed.state());
        assertEquals(clock.instant().plus(AccountDeletions.DELAY), closed.dueAt());
        assertEquals("CLOSING", status(paul.account));
        assertThrows(SessionException.class, () -> sessions.signInMethods(paul.token, client), "every session of the account ended");
        assertEquals(PAUL, mailbox.last().to());
        assertTrue(mailbox.last().subject().startsWith("Ton compte Ouimoon sera supprimé le"));
        assertEquals(1, jdbc.queryForObject("SELECT COUNT(*) FROM account_deletion WHERE gate_hash=? AND account_id=? AND origin='EMAIL' "
                + "AND renounce_accepted=1 AND renounced_xaf=800", Integer.class, gate, account));
        assertEquals(1, jdbc.queryForObject("SELECT COUNT(*) FROM privacy_request WHERE gate_hash=? AND account_id=? AND kind='deletion' "
                + "AND state='closed' AND outcome='completed' AND outcome_reason='EMAIL_CODE' AND closed_by=?", Integer.class, gate, account,
                founder.account.toString()), "the proof of handling, as for a request from the app");
        assertEquals(1, jdbc.queryForObject("SELECT COUNT(*) FROM audit_event WHERE event_type='PRIVACY_EMAIL_DELETION_STARTED' AND object_ref=?",
                Integer.class, started.requestId().toString()));

        // A lost answer: typing the code again tells the same, and never closes twice.
        var again = handling.confirmEmailDeletion(founder.token, client, adminToken, started.requestId(), code);
        assertEquals("ALREADY_CLOSING", again.state());
        assertEquals(closed.dueAt(), again.dueAt());
        assertEquals(1, jdbc.queryForObject("SELECT COUNT(*) FROM account_deletion WHERE gate_hash=? AND account_id=?", Integer.class, gate, account));

        // After the 30 days the requests by e-mail go with the account; the closed privacy request stays as proof.
        clock.advance(AccountDeletions.DELAY.toSeconds() + 60);
        long revenue = Ledger.balance(jdbc, gate, Ledger.REVENUE);
        assertEquals(new AccountDeletions.Round(1, 0, 0, List.of()), emails.deletions().eraseDue(100));
        assertEquals("DELETED", status(paul.account));
        assertEquals(0, jdbc.queryForObject("SELECT COUNT(*) FROM privacy_email_deletion WHERE gate_hash=?", Integer.class, gate));
        assertEquals(revenue + 800, Ledger.balance(jdbc, gate, Ledger.REVENUE), "the 800 F given up by sending the code back");
    }

    /** K46: before the right code the agent learns nothing; another agent, the agent's own account and the team are out of reach. */
    @Test void anAgentLearnsNothingWithoutTheCodeAndCannotReachAnotherAgentsRequestTheirOwnAccountOrTheTeam() {
        Login founder = register(FOUNDER);
        var admin = new PersistentAdminService(sessions, jdbc, manager, new AdminCrypto(keys[9], keys[10], "cle-admin", random), POLICY, clock);
        char[] adminToken = openAll(admin, founder);
        var handling = new PrivacyAdminService(sessions, admin, jdbc, privacyCrypto, emails);
        Login amina = register(AMINA);
        Login paul = register(PAUL);

        // An address no account uses: the same answer for the agent; only that address learns there is nothing to delete.
        String nobody = "marie.ngono@gmail.com";
        var unknown = handling.startEmailDeletion(founder.token, client, adminToken, nobody);
        assertEquals(nobody, mailbox.last().to());
        assertFalse(CODE.matcher(mailbox.last().text()).find(), "no code exists for an address without account");
        for (int i = 0; i < 6; i++) {
            String tried = String.format("%06d", 123_450 + i);
            assertAdmin(AdminException.Code.WRONG_CODE,
                    () -> handling.confirmEmailDeletion(founder.token, client, adminToken, unknown.requestId(), tried.toCharArray()));
        }
        assertEquals(5, jdbc.queryForObject("SELECT attempts FROM privacy_email_deletion WHERE gate_hash=? AND id=?", Integer.class, gate,
                unknown.requestId().toString()), "5 tries, then nothing more is even compared");

        // 3 a day for an address: its owner is not flooded.
        handling.startEmailDeletion(founder.token, client, adminToken, nobody);
        handling.startEmailDeletion(founder.token, client, adminToken, nobody);
        assertAdmin(AdminException.Code.TOO_MANY_REQUESTS, () -> handling.startEmailDeletion(founder.token, client, adminToken, nobody));

        // Five wrong codes end a request, even before the right one.
        var paulRequest = handling.startEmailDeletion(founder.token, client, adminToken, PAUL);
        char[] paulCode = mailbox.code();
        for (int i = 0; i < 5; i++) {
            assertAdmin(AdminException.Code.WRONG_CODE,
                    () -> handling.confirmEmailDeletion(founder.token, client, adminToken, paulRequest.requestId(), wrong(paulCode)));
        }
        assertAdmin(AdminException.Code.WRONG_CODE,
                () -> handling.confirmEmailDeletion(founder.token, client, adminToken, paulRequest.requestId(), paulCode));
        assertEquals("ACTIVE", status(paul.account));

        // Amina, without PRIVACY: refused. With PRIVACY: she still cannot finish the founder's request, even with its code.
        admin.grant(founder.token, client, adminToken, amina.account, AdminFunction.ASSISTANCE, "STAFFING");
        char[] aminaAdmin = openAgent(admin, amina);
        assertAdmin(AdminException.Code.NOT_AUTHORIZED, () -> handling.startEmailDeletion(amina.token, client, aminaAdmin, PAUL));
        admin.grant(founder.token, client, adminToken, amina.account, AdminFunction.PRIVACY, "STAFFING");
        var other = handling.startEmailDeletion(founder.token, client, adminToken, PAUL);
        char[] otherCode = mailbox.code();
        assertAdmin(AdminException.Code.NOT_FOUND,
                () -> handling.confirmEmailDeletion(amina.token, client, aminaAdmin, other.requestId(), otherCode));
        assertAdmin(AdminException.Code.NOT_FOUND,
                () -> handling.confirmEmailDeletion(amina.token, client, aminaAdmin, UUID.randomUUID(), otherCode));

        // A team member's account (Amina) waits for her functions to be removed; the founder never closes his own this way.
        var aminaRequest = handling.startEmailDeletion(founder.token, client, adminToken, AMINA);
        var staff = handling.confirmEmailDeletion(founder.token, client, adminToken, aminaRequest.requestId(), mailbox.code());
        assertEquals("WAITING", staff.state());
        assertEquals("STAFF", staff.blocker());
        assertNull(staff.leftXaf(), "no amount for a blocker that is not about money");
        var own = handling.startEmailDeletion(founder.token, client, adminToken, FOUNDER);
        char[] ownCode = mailbox.code();
        assertAdmin(AdminException.Code.NOT_FOUND,
                () -> handling.confirmEmailDeletion(founder.token, client, adminToken, own.requestId(), ownCode));
        assertEquals("ACTIVE", status(founder.account));
        assertEquals("ACTIVE", status(amina.account));

        // After 3 days a code no longer works.
        var late = handling.startEmailDeletion(founder.token, client, adminToken, "paul.etoa@gmail.com");
        char[] lateCode = mailbox.code();
        jdbc.update("UPDATE privacy_email_deletion SET created_at=?,expires_at=? WHERE gate_hash=? AND id=?",
                LocalDateTime.ofInstant(clock.instant().minus(Duration.ofDays(3)), ZoneOffset.UTC), LocalDateTime.ofInstant(clock.instant(), ZoneOffset.UTC),
                gate, late.requestId().toString());
        assertAdmin(AdminException.Code.WRONG_CODE,
                () -> handling.confirmEmailDeletion(founder.token, client, adminToken, late.requestId(), lateCode));
        assertEquals("ACTIVE", status(paul.account));
    }

    /** K46, after the second review: the code proves the address the account uses now; ten wrong codes end every request of an address. */
    @Test void theCodeProvesTheAddressTheAccountUsesNowAndTenWrongCodesEndEveryRequestOfTheAddress() {
        Login founder = register(FOUNDER);
        var admin = new PersistentAdminService(sessions, jdbc, manager, new AdminCrypto(keys[9], keys[10], "cle-admin", random), POLICY, clock);
        char[] adminToken = openAll(admin, founder);
        var handling = new PrivacyAdminService(sessions, admin, jdbc, privacyCrypto, emails);
        Login paul = register(PAUL);
        Login amina = register(AMINA);
        Login jean = register("jean.mbarga@gmail.com");

        // Paul moved to another address after the code left: the old mailbox no longer closes his account.
        var moved = handling.startEmailDeletion(founder.token, client, adminToken, PAUL);
        char[] movedCode = mailbox.code();
        jdbc.update("UPDATE identity_account SET email_lookup_mac=? WHERE gate_hash=? AND id=?", emails.addressMac("paul.etoa@yahoo.fr"), gate,
                paul.account.toString());
        assertAdmin(AdminException.Code.WRONG_CODE,
                () -> handling.confirmEmailDeletion(founder.token, client, adminToken, moved.requestId(), movedCode));
        assertEquals("ACTIVE", status(paul.account));
        assertEquals(1, jdbc.queryForObject("SELECT COUNT(*) FROM audit_event WHERE event_type='PRIVACY_EMAIL_DELETION_CODE' AND object_ref=? "
                + "AND reason_code='ADDRESS_CHANGED'", Integer.class, moved.requestId().toString()));

        // Ten wrong codes over the live requests of an address end them all, even the right code of a new one.
        for (int round = 0; round < 2; round++) {
            var request = handling.startEmailDeletion(founder.token, client, adminToken, AMINA);
            char[] right = mailbox.code();
            for (int i = 0; i < 5; i++) {
                assertAdmin(AdminException.Code.WRONG_CODE,
                        () -> handling.confirmEmailDeletion(founder.token, client, adminToken, request.requestId(), wrong(right)));
            }
        }
        var last = handling.startEmailDeletion(founder.token, client, adminToken, AMINA);
        char[] lastCode = mailbox.code();
        assertAdmin(AdminException.Code.WRONG_CODE,
                () -> handling.confirmEmailDeletion(founder.token, client, adminToken, last.requestId(), lastCode));
        assertEquals("ACTIVE", status(amina.account));
        assertEquals(0, jdbc.queryForObject("SELECT attempts FROM privacy_email_deletion WHERE gate_hash=? AND id=?", Integer.class, gate,
                last.requestId().toString()), "nothing more is even compared");

        // A suspended account waits for an agent to look at why.
        jdbc.update("UPDATE identity_account SET status='DISABLED' WHERE gate_hash=? AND id=?", gate, jean.account.toString());
        var suspendedRequest = handling.startEmailDeletion(founder.token, client, adminToken, "jean.mbarga@gmail.com");
        var suspended = handling.confirmEmailDeletion(founder.token, client, adminToken, suspendedRequest.requestId(), mailbox.code());
        assertEquals("WAITING", suspended.state());
        assertEquals("SUSPENDED", suspended.blocker());
        assertNull(suspended.leftXaf());
        assertEquals("DISABLED", status(jean.account));
    }

    /** Driver alerts (V45): closing stops them at once, the erasure removes what they kept of the person; the account row stays, emptied. */
    @Test void closingStopsTheDriverAlertsAndTheErasureRemovesWhatTheyKeptOfThePerson() {
        Login paul = register(PAUL);
        String account = paul.account.toString();
        var now = LocalDateTime.ofInstant(clock.instant(), ZoneOffset.UTC);
        jdbc.update("INSERT INTO driver_alert_setting (gate_hash,account_id,nearby_alerts,updated_at) VALUES (?,?,1,?)", gate, account, now);
        jdbc.update("INSERT INTO driver_alert_area (gate_hash,account_id,cell_lat,cell_lng,kept_until) VALUES (?,?,405,970,?)", gate, account,
                now.plusHours(12));
        UUID request = UUID.randomUUID();
        jdbc.update("INSERT INTO voyage_request (gate_hash,id,client_account_id,from_place,to_place,from_key,to_key,travel_day,seats,state,request_mac,"
                + "created_at,updated_at) VALUES (?,?,?,'Douala','Yaoundé','douala','yaounde',?,2,'open',?,?,?)", gate, request.toString(), account,
                now.toLocalDate().plusDays(3), "d".repeat(64), now, now);
        jdbc.update("INSERT INTO voyage_request_match (gate_hash,request_id,voyage_id,created_at) VALUES (?,?,?,?)", gate, request.toString(),
                UUID.randomUUID().toString(), now);
        jdbc.update("INSERT INTO driver_alert_sent (gate_hash,id,driver_account_id,kind,ref_id,sent_at) VALUES (?,?,?,'nearby',?,?)", gate,
                UUID.randomUUID().toString(), account, UUID.randomUUID().toString(), now);
        jdbc.update("INSERT INTO ride_alert_round (gate_hash,search_id,client_account_id,drivers,created_at) VALUES (?,?,?,3,?)", gate,
                UUID.randomUUID().toString(), account, now);
        // Founder, 6 December 2026: an identity video still waiting for an examiner.
        UUID video = UUID.randomUUID();
        jdbc.update("INSERT INTO identity_video (gate_hash,id,account_id,current_marker,state,container,byte_size,duration_ms,width,height,"
                + "consent_version,key_id,request_mac,payload_mac,created_at) VALUES (?,?,?,1,'received','mp4',4096,8000,1280,720,"
                + "'identity-video-v1','fixture',?,?,?)", gate, video.toString(), account, "e".repeat(64), "f".repeat(64), now);
        // Founder, 7 December 2026: the person's town of connection, and an anonymous count of the day.
        jdbc.update("INSERT INTO connection_city (gate_hash,account_id,city_code,source,seen_at,counted_on,counted_city) "
                + "VALUES (?,?,'YAOUNDE','gps',?,'2026-12-07','YAOUNDE')", gate, account, now);
        jdbc.update("INSERT INTO connection_city_day (gate_hash,day,city_code,kind,people) VALUES (?,'2026-12-07','YAOUNDE','passenger',1)", gate);
        // Founder, 18 December 2026 (« Oui, le type seulement »): the kinds of device the person opened Ouimoon on.
        jdbc.update("INSERT INTO account_device (gate_hash,account_id,kind,seen_at) VALUES (?,?,'iphone_home',?),(?,?,'computer',?)",
                gate, account, now, gate, account, now);
        // K119 (founder, 1 January 2027): he was a prospector; he left the post before asking for the deletion.
        jdbc.update("INSERT INTO commercial (gate_hash,id,key_id,name_cipher,city,code,active,account_id,created_by,created_at,updated_at) "
                + "VALUES (?,?,'cle-locale',?,'DOUALA','KRTWPQ',0,?,?,?,?)", gate, UUID.randomUUID().toString(), new byte[40], account, account, now, now);

        UUID codeId = emails.startDeletion(paul.token, client);
        emails.confirmDeletion(paul.token, client, codeId, mailbox.code(), 0);
        assertEquals("CLOSING", status(paul.account));
        assertEquals(0, rows("driver_alert_area", "account_id", account), "no more alert about rides near the person");
        assertEquals("cancelled", jdbc.queryForObject("SELECT state FROM voyage_request WHERE gate_hash=? AND id=?", String.class, gate,
                request.toString()), "no more driver told about the person's request");
        // Security review of 7 December (point 3): the video leaves the examiners' list and is due for erasure at the
        // closing itself, not 30 days later.
        var closed = jdbc.queryForMap("SELECT current_marker,superseded_at,erase_after FROM identity_video WHERE gate_hash=? AND id=?",
                gate, video.toString());
        assertEquals(0, rows("connection_city", "account_id", account), "the town of connection goes with the closing");
        assertEquals(0, rows("account_device", "account_id", account), "the kinds of device go with the closing");
        assertEquals(1, jdbc.queryForObject("SELECT COUNT(*) FROM connection_city_day WHERE gate_hash=?", Integer.class, gate),
                "the anonymous count stays: it leads to nobody");
        assertNull(closed.get("current_marker"), "no longer waiting for an examiner");
        assertNotNull(closed.get("superseded_at"));
        assertNotNull(closed.get("erase_after"), "due for erasure from the closing");
        assertFalse(((LocalDateTime) closed.get("erase_after")).isAfter(LocalDateTime.ofInstant(clock.instant(), ZoneOffset.UTC)));

        clock.advance(AccountDeletions.DELAY.toSeconds() + 60);
        assertEquals(new AccountDeletions.Round(1, 0, 0, List.of()), emails.deletions().eraseDue(100));
        assertEquals("DELETED", status(paul.account), "the account row stays, emptied: the tables that point to it never block the erasure");
        assertEquals(0, jdbc.queryForObject("SELECT OCTET_LENGTH(name_cipher)+active FROM commercial WHERE gate_hash=? AND account_id=?", Integer.class, gate, account),
                "the prospector's name is gone; whom he brought stays counted");
        assertEquals(0, rows("driver_alert_setting", "account_id", account));
        assertEquals(0, rows("driver_alert_area", "account_id", account));
        assertEquals(0, rows("voyage_request", "client_account_id", account), "the towns the person typed");
        assertEquals(0, jdbc.queryForObject("SELECT COUNT(*) FROM voyage_request_match WHERE gate_hash=? AND request_id=?", Integer.class, gate,
                request.toString()));
        // Kept for the ceilings, with no place, name or address: how long is the founder's to decide (A04).
        assertEquals(1, rows("driver_alert_sent", "driver_account_id", account));
        assertEquals(1, rows("ride_alert_round", "client_account_id", account));
        // The video's content is due for erasure at once (the hourly sweep removes the file); the row keeps no content.
        var due = jdbc.queryForObject("SELECT erase_after FROM identity_video WHERE gate_hash=? AND id=?", LocalDateTime.class, gate, video.toString());
        assertNotNull(due, "the identity video is due for erasure");
        assertFalse(due.isAfter(LocalDateTime.ofInstant(clock.instant(), ZoneOffset.UTC)));
    }

    /**
     * Founder, 14 December 2026 (« Oui, corrige-les »): from the closing, nothing the notifications kept of the person is
     * left (phones and browsers, the ones received and opened, the routes looked for, the once-a-day mark of a turn-off),
     * and after the erasure no notification table holds a single row of the account: only the counts by kind remain, which
     * name nobody.
     */
    @Test void theNotificationsKeepNothingOfAnErasedAccountOnlyCountsByKind() {
        Login paul = register(PAUL);
        String account = paul.account.toString();
        var now = LocalDateTime.ofInstant(clock.instant(), ZoneOffset.UTC);
        jdbc.update("INSERT INTO push_device (gate_hash,id,account_id,token_mac,token_cipher,key_id,platform,created_at,last_seen_at,refused_since,refusals) "
                + "VALUES (?,?,?,?,?,'fixture','android',?,?,?,1)", gate, UUID.randomUUID().toString(), account, "a".repeat(64), new byte[] { 1, 2, 3 },
                now, now, now);
        jdbc.update("INSERT INTO push_device (gate_hash,id,account_id,token_mac,token_cipher,key_id,platform,created_at,last_seen_at) "
                + "VALUES (?,?,?,?,?,'fixture','web',?,?)", gate, UUID.randomUUID().toString(), account, "b".repeat(64), new byte[] { 4, 5, 6 }, now, now);
        jdbc.update("INSERT INTO notification_preference (gate_hash,account_id,push_reminders,email_reminders,unsubscribe_mac,updated_at) "
                + "VALUES (?,?,1,1,?,?)", gate, account, "c".repeat(64), now);
        jdbc.update("INSERT INTO activity_notification_sent (gate_hash,id,account_id,slot_day,slot_index,kind,variant,state,created_at,opened_at) "
                + "VALUES (?,?,?,?,0,'ride_wish','v1','sent',?,?)", gate, UUID.randomUUID().toString(), account, now.toLocalDate(), now, now);
        jdbc.update("INSERT INTO activity_notification_sent (gate_hash,id,account_id,slot_day,slot_index,kind,variant,state,created_at) "
                + "VALUES (?,?,?,?,1,'city_moment','v2','claimed',?)", gate, UUID.randomUUID().toString(), account, now.toLocalDate(), now);
        jdbc.update("INSERT INTO activity_optout_day (gate_hash,account_id,slot_day,cause) VALUES (?,?,?,'switch')", gate, account, now.toLocalDate());
        jdbc.update("INSERT INTO activity_optout_day (gate_hash,account_id,slot_day,cause) VALUES (?,?,?,'device')", gate, account, now.toLocalDate());
        jdbc.update("INSERT INTO driver_file_reminder (gate_hash,account_id,pushed_on,emailed_on) VALUES (?,?,?,?)", gate, account, now.toLocalDate(), now.toLocalDate());
        jdbc.update("INSERT INTO car_paper_reminder (gate_hash,document_id,account_id,pushed_on) VALUES (?,?,?,?)", gate, UUID.randomUUID().toString(), account, now.toLocalDate());
        jdbc.update("INSERT INTO contact_number (gate_hash,account_id,key_id,number_cipher,whatsapp,given_at,changed_on,changes) VALUES (?,?,'fixture',?,1,?,?,1)",
                gate, account, new byte[] { 7, 8, 9 }, now, now.toLocalDate());
        jdbc.update("INSERT INTO filing_city (gate_hash,account_id,city_code,fixed_at) VALUES (?,?,'DOUALA',?)", gate, account, now);
        jdbc.update("INSERT INTO driver_order_notice (gate_hash,account_id,told_until) VALUES (?,?,?)", gate, account, now);
        jdbc.update("INSERT INTO voyage_route_interest (gate_hash,account_id,from_city,to_city,searched_at) VALUES (?,?,'DOUALA','YAOUNDE',?)",
                gate, account, now);
        jdbc.update("INSERT INTO activity_notification_optout (gate_hash,id,kind,cause,created_at) VALUES (?,?,'ride_wish','switch',?)",
                gate, UUID.randomUUID().toString(), now.toLocalDate().atStartOfDay());

        UUID codeId = emails.startDeletion(paul.token, client);
        emails.confirmDeletion(paul.token, client, codeId, mailbox.code(), 0);
        assertEquals("CLOSING", status(paul.account));
        for (String table : List.of("push_device", "activity_notification_sent", "activity_optout_day", "voyage_route_interest", "driver_file_reminder", "car_paper_reminder",
                "contact_number", "filing_city", "driver_order_notice")) {
            assertEquals(0, rows(table, "account_id", account), table + " goes with the closing, without waiting");
        }

        clock.advance(AccountDeletions.DELAY.toSeconds() + 60);
        assertEquals(new AccountDeletions.Round(1, 0, 0, List.of()), emails.deletions().eraseDue(100));
        assertEquals("DELETED", status(paul.account));
        // Every notification table that names an account, the ones to come included: not one row of Paul's.
        List<String> tables = jdbc.queryForList("SELECT DISTINCT TABLE_NAME FROM information_schema.COLUMNS WHERE TABLE_SCHEMA=DATABASE() "
                + "AND COLUMN_NAME='account_id' AND (TABLE_NAME LIKE 'activity\\_%' OR TABLE_NAME LIKE '%notification%' OR TABLE_NAME LIKE 'push\\_%' "
                + "OR TABLE_NAME LIKE 'staff\\_%' OR TABLE_NAME IN ('voyage_route_interest','driver_file_reminder','car_paper_reminder','contact_number','filing_city','driver_order_notice')) ORDER BY TABLE_NAME", String.class);
        assertTrue(tables.containsAll(List.of("activity_notification_sent", "activity_optout_day", "notification_preference", "push_device",
                "staff_notice_mute", "staff_notice_recipient", "staff_push_device", "voyage_route_interest")), tables.toString());
        for (String table : tables) assertEquals(0, rows(table, "account_id", account), table + " keeps nothing of the erased account");
        assertEquals(1, jdbc.queryForObject("SELECT COUNT(*) FROM activity_notification_optout WHERE gate_hash=?", Integer.class, gate),
                "the count by kind stays: it leads to nobody");
        assertEquals(List.of("cause", "created_at", "gate_hash", "id", "kind"), jdbc.queryForList("SELECT COLUMN_NAME FROM information_schema.COLUMNS "
                + "WHERE TABLE_SCHEMA=DATABASE() AND TABLE_NAME='activity_notification_optout' ORDER BY COLUMN_NAME", String.class));
    }

    // ---- Helpers ----

    private static AccountDeletions.Round nothing() { return new AccountDeletions.Round(0, 0, 0, List.of()); }
    private int audits(String event, String account) {
        return jdbc.queryForObject("SELECT COUNT(*) FROM audit_event WHERE event_type=? AND object_type='identity_account' AND object_ref=?",
                Integer.class, event, account);
    }
    private Login signIn(String email) {
        try (SessionGrant grant = emails.signIn(email, PASSWORD, client)) { return new Login(grant.token().clone(), grant.accountId()); }
    }
    private UUID voyage(UUID driver, Instant departure) {
        UUID application = UUID.randomUUID(), voyage = UUID.randomUUID();
        var now = LocalDateTime.ofInstant(clock.instant(), ZoneOffset.UTC);
        jdbc.update("INSERT INTO driver_application (gate_hash,id,account_id,requested_category,state,open_marker,version,key_id,vehicle_cipher,created_at,updated_at,submitted_at) "
                + "VALUES (?,?,?,'taxi','approved',1,3,'cle-locale',?,?,?,?)", gate, application.toString(), driver.toString(), new byte[32], now, now, now);
        jdbc.update("INSERT INTO voyage (gate_hash,id,driver_account_id,application_id,category,seats,state,departure_at,request_mac,payload_mac,created_at) "
                + "VALUES (?,?,?,?,'taxi',4,'published',?,?,?,?)", gate, voyage.toString(), driver.toString(), application.toString(),
                LocalDateTime.ofInstant(departure, ZoneOffset.UTC), voyage.toString().replace("-", "").repeat(2), "b".repeat(64), now);
        return voyage;
    }
    private UUID reservation(UUID voyage, UUID passenger, String state) {
        UUID id = UUID.randomUUID();
        var now = LocalDateTime.ofInstant(clock.instant(), ZoneOffset.UTC);
        jdbc.update("INSERT INTO voyage_reservation (gate_hash,id,voyage_id,client_account_id,from_index,to_index,seats,seat_price_xaf,total_xaf,state,"
                + "request_mac,payload_mac,created_at,hold_expires_at) VALUES (?,?,?,?,0,1,1,5000,5000,?,?,?,?,?)", gate, id.toString(), voyage.toString(),
                passenger.toString(), state, id.toString().replace("-", "").repeat(2), "c".repeat(64), now, now);
        return id;
    }
    /** A voyage seat of {@code client} with {@code driver}, boarded three days ago and settled. */
    private UUID boardedSeat(Login client, Login driver) {
        UUID voyage = voyage(driver.account, clock.instant().minus(Duration.ofDays(3)));
        UUID seat = reservation(voyage, client.account, "confirmed");
        var at = LocalDateTime.ofInstant(clock.instant().minus(Duration.ofDays(3)), ZoneOffset.UTC);
        jdbc.update("UPDATE voyage_reservation SET state='boarded',boarded_at=?,ended_at=?,refund_xaf=0,driver_xaf=4500,waka_xaf=500,fee_percent=0 "
                + "WHERE gate_hash=? AND id=?", at, at, gate, seat.toString());
        return seat;
    }
    /** An incident reported by the client on {@code seat}. */
    private UUID incident(UUID seat, Login client, Login driver, String category, String state) {
        UUID id = UUID.randomUUID();
        var now = LocalDateTime.ofInstant(clock.instant(), ZoneOffset.UTC);
        jdbc.update("INSERT INTO incident (gate_hash,id,reservation_kind,voyage_reservation_id,reporter_account_id,reporter_role,client_account_id,"
                + "driver_account_id,category,state,open_marker,version,request_mac,payload_mac,created_at,updated_at) "
                + "VALUES (?,?,'voyage',?,?,'client',?,?,?,?,1,1,?,?,?,?)", gate, id.toString(), seat.toString(), client.account.toString(),
                client.account.toString(), driver.account.toString(), category, state, id.toString().replace("-", "").repeat(2), "e".repeat(64), now, now);
        return id;
    }
    private void incidentState(UUID incident, String state) {
        jdbc.update("UPDATE incident SET state=?,version=version+1 WHERE gate_hash=? AND id=?", state, gate, incident.toString());
    }
    private Login register(String email) {
        try (SessionGrant grant = emails.register(email, PASSWORD, client)) { return new Login(grant.token().clone(), grant.accountId()); }
    }
    private char[] openAll(PersistentAdminService admin, Login founder) {
        admin.bootstrapFounder(founder.account, EnumSet.allOf(AdminFunction.class));
        byte[] secret = decode(admin.enroll(founder.token, client).secret());
        admin.confirmEnrollment(founder.token, client, Totp.code(secret, Totp.step(clock.instant()), Totp.DIGITS));
        clock.advance(30);
        try (var grant = admin.open(founder.token, client, Totp.code(secret, Totp.step(clock.instant()), Totp.DIGITS))) {
            return grant.token().clone();
        }
    }
    /** A team member already granted a function: their own authenticator, then an administration session. */
    private char[] openAgent(PersistentAdminService admin, Login agent) {
        byte[] secret = decode(admin.enroll(agent.token, client).secret());
        admin.confirmEnrollment(agent.token, client, Totp.code(secret, Totp.step(clock.instant()), Totp.DIGITS));
        clock.advance(30);
        try (var grant = admin.open(agent.token, client, Totp.code(secret, Totp.step(clock.instant()), Totp.DIGITS))) {
            return grant.token().clone();
        }
    }
    private UUID period(UUID account) {
        com.waka.controls.SubscriptionOn.since(jdbc, gate, clock.instant());
        UUID id = UUID.randomUUID();
        jdbc.update("INSERT INTO subscription_period (gate_hash,id,account_id,state,price_xaf,request_mac,created_at) VALUES (?,?,?,?,?,?,?)",
                gate, id.toString(), account.toString(), "awaiting_payment", 3_000, UUID.randomUUID().toString().replace("-", "")
                        + UUID.randomUUID().toString().replace("-", ""), LocalDateTime.ofInstant(clock.instant(), ZoneOffset.UTC));
        return id;
    }
    private int rows(String table, String column, String account) {
        return jdbc.queryForObject("SELECT COUNT(*) FROM " + table + " WHERE gate_hash=? AND " + column + "=?", Integer.class, gate, account);
    }
    private String status(UUID account) {
        return jdbc.queryForObject("SELECT status FROM identity_account WHERE gate_hash=? AND id=?", String.class, gate, account.toString());
    }
    private String requestState(UUID request) {
        return jdbc.queryForObject("SELECT state FROM privacy_request WHERE gate_hash=? AND id=?", String.class, gate, request.toString());
    }
    private static char[] wrong(char[] code) {
        char[] other = code.clone();
        other[0] = other[0] == '9' ? '0' : (char) (other[0] + 1);
        return other;
    }
    private static byte[] decode(String base32) {
        String alphabet = "ABCDEFGHIJKLMNOPQRSTUVWXYZ234567";
        var out = new ByteArrayOutputStream();
        int buffer = 0, bits = 0;
        for (char c : base32.toCharArray()) {
            buffer = (buffer << 5) | alphabet.indexOf(c);
            bits += 5;
            if (bits >= 8) { out.write((buffer >> (bits - 8)) & 0xff); bits -= 8; }
        }
        return out.toByteArray();
    }
    private static void assertBlocked(AccountDeletions.Blocker blocker, Supplier<?> operation) { assertBlocked(blocker, operation, null); }
    private static void assertBlocked(AccountDeletions.Blocker blocker, Supplier<?> operation, String why) {
        assertEquals(blocker, assertThrows(AccountDeletionException.class, operation::get, why).blocker(), why);
    }
    private static void assertCode(EmailException.Code code, Supplier<?> operation) { assertCode(code, operation, null); }
    private static void assertCode(EmailException.Code code, Supplier<?> operation, String why) {
        assertEquals(code, assertThrows(EmailException.class, operation::get, why).code(), why);
    }
    private static void assertAdmin(AdminException.Code code, Supplier<?> operation) {
        assertEquals(code, assertThrows(AdminException.class, operation::get).code());
    }
    private static String required(String key) {
        String value = System.getenv(key);
        if (value == null || value.isBlank()) throw new IllegalStateException("LOCAL_TEST_CONFIGURATION_REQUIRED");
        return value;
    }

    private static final class Mailbox implements EmailSender {
        final List<Message> sent = new ArrayList<>();
        /** What the e-mail service does before it answers: nothing, unless a test makes it slow. */
        volatile Runnable answering = () -> { };
        @Override public void send(Message message) { answering.run(); synchronized (this) { sent.add(message); } }
        synchronized Message last() { return sent.getLast(); }
        synchronized char[] code() {
            var matcher = CODE.matcher(last().text());
            if (!matcher.find()) throw new AssertionError("NO_CODE_IN_LAST_EMAIL");
            return matcher.group(1).toCharArray();
        }
    }
    private static final class FakeProvider implements PaymentProvider {
        final Map<String, Status> statuses = new ConcurrentHashMap<>();
        @Override public String name() { return "fake"; }
        @Override public Started collect(String reference, long amountXaf, String channel, String phone, String description) {
            return new Started("fk-" + reference);
        }
        @Override public Status payment(String reference) { return statuses.getOrDefault(reference, new Status(State.PENDING, null, null)); }
        @Override public Started send(String reference, long amountXaf, String channel, String phone, String description) {
            return new Started("fk-" + reference);
        }
        @Override public Status transfer(String reference) { return payment(reference); }
        @Override public boolean authentic(byte[] body, java.util.function.UnaryOperator<String> header) { return false; }
        @Override public Set<String> references(byte[] body) { return Set.of(); }
        void settle(UUID id, State state) { statuses.put("fk-" + id, new Status(state, null, "XAF")); }
    }
    private static final class MutableClock extends Clock {
        private final AtomicReference<Instant> time = new AtomicReference<>(Instant.parse("2026-12-05T09:00:00Z"));
        @Override public ZoneId getZone() { return ZoneOffset.UTC; }
        @Override public Clock withZone(ZoneId zone) { if (!ZoneOffset.UTC.equals(zone)) throw new IllegalArgumentException(); return this; }
        @Override public Instant instant() { return time.get(); }
        void advance(long seconds) { time.updateAndGet(value -> value.plusSeconds(seconds)); }
    }
}
