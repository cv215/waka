package com.waka.finance;

import com.waka.identity.otp.OtpCrypto;
import com.waka.identity.otp.OtpPolicy;
import com.waka.identity.otp.PersistedOtpProofVerifier;
import com.waka.identity.otp.PersistentOtpService;
import com.waka.identity.otp.SmsGateway;
import com.waka.identity.otp.SmsMessage;
import com.waka.identity.profile.ProfileCrypto;
import com.waka.identity.session.PersistentSessionService;
import com.waka.identity.session.SessionCrypto;
import com.waka.identity.session.SessionGrant;
import com.waka.identity.session.SessionPolicy;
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
import java.util.Map;
import java.util.Set;
import java.util.UUID;
import java.util.concurrent.Callable;
import java.util.concurrent.ConcurrentHashMap;
import java.util.concurrent.CountDownLatch;
import java.util.concurrent.Executors;
import java.util.concurrent.Future;
import java.util.concurrent.TimeUnit;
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
 * Founder, 16 December 2026 (« verifie que tu as rendu impossible une trafication des chiffres sur le comptes des
 * personnes », « Alerte, blocage si fraude »), on real MySQL (opt-in): somebody writes in the ledger by hand. Every
 * change is found, no money leaves, nothing is erased, and the rest of the service goes on. Synthetic people only.
 */
@EnabledIfEnvironmentVariable(named = "WAKA_VERIFY_MYSQL", matches = "true")
class LedgerGuardMySqlVerificationTest {
    private record Login(char[] token, UUID account) { }
    private JdbcTemplate jdbc;
    private byte[][] keys;
    private MutableClock clock;
    private CapturingGateway gateway;
    private PersistentOtpService otp;
    private PersistentSessionService sessions;
    private PaymentService payments;
    private FakeProvider provider;
    private LedgerGuard guard;
    private final Map<UUID, String> numbers = new ConcurrentHashMap<>();
    private DataSourceTransactionManager plain, busy;
    private final java.util.concurrent.atomic.AtomicInteger failures = new java.util.concurrent.atomic.AtomicInteger(),
            silentCommits = new java.util.concurrent.atomic.AtomicInteger();
    private String gate, otpGate;
    private final String client = UUID.randomUUID().toString();

    @BeforeEach void prepare() {
        String url = required("WAKA_DB_URL");
        if (!url.startsWith("jdbc:mysql://127.0.0.1:3306/waka_test?")
                || !url.contains("sslMode=VERIFY_CA") || url.contains("user=") || url.contains("password=")) {
            throw new IllegalStateException("LOCAL_TEST_DATABASE_REQUIRED");
        }
        DriverManagerDataSource source = new DriverManagerDataSource();
        source.setUrl(url); source.setUsername(required("WAKA_DB_USER")); source.setPassword(required("WAKA_DB_PASSWORD"));
        jdbc = new JdbcTemplate(source); jdbc.setQueryTimeout(5);
        var manager = new DataSourceTransactionManager(source);
        SecureRandom random = new SecureRandom();
        keys = new byte[6][32];
        for (byte[] key : keys) random.nextBytes(key);
        OtpCrypto otpCrypto = new OtpCrypto(keys[0], keys[1], random);
        clock = new MutableClock(); gateway = new CapturingGateway();
        otp = new PersistentOtpService(jdbc, manager, otpCrypto, new OtpPolicy(100), gateway, clock);
        sessions = new PersistentSessionService(jdbc, manager, new PersistedOtpProofVerifier(jdbc, otpCrypto, clock),
                new SessionCrypto(keys[2], random), new SessionPolicy(Duration.ofSeconds(7200), Duration.ofSeconds(1800)), clock);
        gate = sessions.identityGateHash();
        provider = new FakeProvider();
        // The money transactions only: refused as many times as asked, as when no connection is free.
        var refusing = new DataSourceTransactionManager(source) {
            @Override protected void doBegin(Object transaction, org.springframework.transaction.TransactionDefinition definition) {
                if (failures.getAndUpdate(n -> Math.max(0, n - 1)) > 0) {
                    throw new org.springframework.transaction.CannotCreateTransactionException("NO_CONNECTION");
                }
                super.doBegin(transaction, definition);
            }
            // Written by MySQL, but the connection drops before the server hears about it.
            @Override protected void doCommit(org.springframework.transaction.support.DefaultTransactionStatus status) {
                super.doCommit(status);
                if (silentCommits.getAndUpdate(n -> Math.max(0, n - 1)) > 0) {
                    throw new org.springframework.transaction.TransactionSystemException("COMMIT_UNKNOWN");
                }
            }
        };
        payments = new PaymentService(sessions, jdbc, refusing, provider, new ProfileCrypto(keys[3], keys[4], "test-key", random), clock);
        plain = manager;
        busy = refusing;
    }

    @AfterEach void cleanOnlyRandomNamespacesAndRespectForeignKeys() {
        try {
            if (jdbc != null && gate != null) {
                for (String table : List.of("money_seal", "ledger_alarm", "ledger_checkpoint", "ledger_late_seal", "ledger_entry", "withdrawal", "payment", "subscription_policy", "subscription_period", "driver_trial",
                        "identity_session", "identity_account", "identity_session_gate")) {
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

    @Test void theMoneyEarnedBeforeTheSealsStaysGoodAndEveryNightAddsACheckpoint() {
        Login person = login("+2376" + "7".repeat(8));
        topUp(person, 20_000);
        assertNull(jdbc.queryForObject("SELECT seal FROM ledger_entry WHERE gate_hash=?", byte[].class, gate), "written before the seals");
        open();
        topUp(person, 5_000);
        assertEquals(1, unsealed(), "every new line is sealed");
        assertEquals(new LedgerGuard.Check(2, 0, null), guard.check(false));
        assertEquals(new LedgerGuard.Check(2, 0, 2), guard.check(true));
        assertEquals("pending", withdraw(person, 2_000).state());
        assertFalse(guard.paused());

        // Only lines settled for ten minutes are covered: one still being written never looks like a fraud.
        assertEquals(1L, covered(2));
        guard.note();
        clock.advance(599);
        assertEquals(1L, covered(guard.check(true).checkpoint()));
        clock.advance(1);
        assertEquals(4L, covered(guard.check(true).checkpoint()));
        assertEquals(4L, guard.state().linesChecked());
        assertEquals(clock.instant(), guard.state().lastCheckedAt());
        // Restarted: nothing starts again from zero.
        open();
        assertEquals(5, guard.check(true).checkpoint());
        assertEquals(1, jdbc.queryForObject("SELECT COUNT(*) FROM ledger_checkpoint WHERE gate_hash=? AND kind='start'", Integer.class, gate));
    }

    @Test void moneyAddedByHandNeverLeavesAndIsUndoneWithoutErasingAnything() {
        open();
        Login thief = login("+2376" + "9".repeat(8)), honest = login("+2376" + "8".repeat(8));
        topUp(thief, 3_000);
        topUp(honest, 10_000);
        long forged = byHand("payment:" + UUID.randomUUID(), "provider:fake", credit(thief), 1_000_000, null);

        // Asked at once, before any night: refused, nothing sent, nothing taken.
        assertEquals(PaymentException.Code.WITHDRAWALS_PAUSED, refused(() -> withdraw(thief, 200_000)));
        assertEquals(PaymentException.Code.WITHDRAWALS_PAUSED, refused(() -> withdraw(thief, 200_000)));
        assertTrue(provider.sent.isEmpty());
        assertEquals(0, jdbc.queryForObject("SELECT COUNT(*) FROM withdrawal WHERE gate_hash=?", Integer.class, gate));
        assertTrue(guard.paused());
        var alarms = guard.state().alarms();
        assertEquals(1, alarms.size(), "one alarm for one line");
        assertEquals(LedgerGuard.Reason.LINE_FORGED, alarms.getFirst().reason());
        assertEquals(forged, alarms.getFirst().entryId());
        assertEquals(1_000_000L, alarms.getFirst().amountXaf());
        assertEquals("credit", alarms.getFirst().pocket());

        // Everybody's withdrawals stop; deposits and payments go on.
        assertEquals(PaymentException.Code.WITHDRAWALS_PAUSED, refused(() -> withdraw(honest, 2_000)));
        var deposit = payments.pay(honest.token, client, UUID.randomUUID(), "topup", null, "cm.mtn", "688888888", 1_000);
        provider.settle(deposit.paymentId(), PaymentProvider.State.SUCCEEDED, 1_000L);
        assertEquals("succeeded", payments.read(honest.token, client, deposit.paymentId()).state());
        assertTrue(payments.pay(honest.token, client, UUID.randomUUID(), "subscription", period(honest), "credit", null, null).applied());
        assertNull(guard.check(true).checkpoint(), "no checkpoint over a doubtful history");

        // Looked at, undone: the million is worth nothing, both lines stay, the withdrawals open again.
        reopened(true, 1);
        assertFalse(guard.paused());
        assertEquals(3_000, Ledger.balance(jdbc, gate, credit(thief)));
        assertEquals(1, jdbc.queryForObject("SELECT COUNT(*) FROM ledger_entry WHERE id=?", Integer.class, forged));
        assertEquals(PaymentException.Code.INSUFFICIENT_CREDIT, refused(() -> withdraw(thief, 200_000)));
        assertEquals("pending", withdraw(thief, 3_000).state());
        assertEquals("pending", withdraw(honest, 2_000).state());
        assertNotNull(guard.check(true).checkpoint());
        assertEquals(LedgerGuard.Reopening.NOTHING_WAITS, guard.reopen(UUID.randomUUID().toString(), true, 0, guard.state().lastAlarm(), count -> fail()), "nothing waits any more");
    }

    /** The same money paid to an accomplice, whose own lines are all genuine: the withdrawals are already stopped. */
    @Test void moneyAddedByHandDoesNotLeaveThroughSomebodyElse() {
        open();
        Login thief = login("+2376" + "9".repeat(8)), accomplice = login("+2376" + "8".repeat(8));
        topUp(accomplice, 10_000);
        byHand("payment:" + UUID.randomUUID(), "provider:fake", credit(thief), 50_000, new byte[32]);
        assertEquals(PaymentException.Code.INSUFFICIENT_CREDIT, refused(() -> payments.pay(thief.token, client, UUID.randomUUID(), "subscription",
                period(thief), "credit", null, null)), "nor does it pay for anything");
        assertEquals(0, payments.wallet(thief.token, client).creditXaf());
        assertTrue(guard.paused());
        assertEquals(PaymentException.Code.WITHDRAWALS_PAUSED, refused(() -> withdraw(accomplice, 2_000)));
    }

    @Test void aLineChangedCopiedOrRemovedIsFound() {
        open();
        Login person = login("+2376" + "9".repeat(8));
        for (int i = 0; i < 3; i++) topUp(person, 1_000 + i);
        night();
        String own = " WHERE gate_hash=? AND amount_xaf=1001";
        long changed = jdbc.queryForObject("SELECT id FROM ledger_entry" + own, Long.class, gate);

        // Each field counts, and the seal of another line is worth nothing.
        for (String change : List.of("amount_xaf=900000", "credit_account='" + credit(person) + "x'", "debit_account='waka:promotions'", "journal='topup:autre'",
                "line_no=2", "created_at=created_at+INTERVAL 1 MICROSECOND", "seal=(SELECT s.seal FROM (SELECT seal FROM ledger_entry WHERE gate_hash='" + gate
                + "' AND amount_xaf=1002) s)", "seal=NULL")) {
            Map<String, Object> before = jdbc.queryForMap("SELECT * FROM ledger_entry WHERE id=?", changed);
            assertEquals(1, jdbc.update("UPDATE ledger_entry SET " + change + " WHERE id=?", changed), change);
            var check = guard.check(true);
            assertTrue(check.suspicions() >= 1 && check.checkpoint() == null, change);
            assertTrue(guard.paused(), change);
            jdbc.update("UPDATE ledger_entry SET amount_xaf=?,credit_account=?,debit_account=?,journal=?,line_no=?,created_at=?,seal=? WHERE id=?",
                    before.get("amount_xaf"), before.get("credit_account"), before.get("debit_account"), before.get("journal"), before.get("line_no"),
                    before.get("created_at"), before.get("seal"), changed);
            assertTrue(guard.paused(), "put back as it was, it still waits for the super administrator");
            guard.check(false);
            reopened(false, 0);
            assertNotNull(guard.check(true).checkpoint(), change);
        }

        // Removed: its place in the history is empty, even though every other line is genuine.
        jdbc.update("DELETE FROM ledger_entry WHERE id=?", changed);
        assertEquals(1, guard.check(true).suspicions());
        assertEquals(LedgerGuard.Reason.HISTORY_CHANGED, guard.state().alarms().getFirst().reason());
        assertEquals(PaymentException.Code.WITHDRAWALS_PAUSED, refused(() -> withdraw(person, 2_000)));
    }

    @Test void theCheckpointsThemselvesCannotBeChangedRemovedOrImitated() {
        open();
        Login person = login("+2376" + "9".repeat(8));
        topUp(person, 5_000);
        night();
        night();
        for (String[] attack : new String[][] {
                { "UPDATE ledger_checkpoint SET line_count=0 WHERE gate_hash=? AND seq=2", "CHECKPOINT_CHANGED" },
                { "DELETE FROM ledger_checkpoint WHERE gate_hash=? ORDER BY seq DESC LIMIT 1", "CHECKPOINT_MISSING" },
                { "INSERT INTO ledger_checkpoint SELECT gate_hash,2147483647,'reviewed',up_to_id,line_count,digest,999999,0,UUID(),created_at,seal "
                        + "FROM ledger_checkpoint c WHERE gate_hash=? AND seq=(SELECT MAX(seq) FROM (SELECT seq FROM ledger_checkpoint WHERE kind<>'start') m)", "CHECKPOINT_CHANGED" } }) {
            assertTrue(jdbc.update(attack[0], gate) >= 1, attack[0]);
            assertTrue(guard.check(true).suspicions() >= 1, attack[0]);
            assertTrue(guard.paused(), attack[0]);
            assertEquals(attack[1], guard.state().alarms().getLast().reason().name(), attack[0]);
            reopened(false, 0);
            night();
            night();
        }
        // The alarm removed by hand: the server still remembers it.
        Login later = login("+2376" + "5".repeat(8));
        byHand("payment:" + UUID.randomUUID(), "provider:fake", credit(later), 70_000, null);
        assertEquals(PaymentException.Code.WITHDRAWALS_PAUSED, refused(() -> withdraw(later, 60_000)));
        jdbc.update("DELETE FROM ledger_alarm WHERE gate_hash=?", gate);
        assertTrue(guard.paused());
        // Every checkpoint removed, then a restart: never taken for a first start.
        jdbc.update("DELETE FROM ledger_checkpoint WHERE gate_hash=?", gate);
        open();
        assertTrue(guard.paused());
        assertEquals(LedgerGuard.Reason.CHECKPOINT_MISSING, guard.state().alarms().getFirst().reason());
        assertTrue(guard.check(true).suspicions() >= 1);
    }

    // ---- The figures the server writes its lines from ----

    /** The deposit of somebody else given to another account, or its amount: the line is written, worth nothing, and told. */
    @Test void aDepositChangedByHandCreditsNobody() {
        open();
        Login thief = login("+2376" + "9".repeat(8)), honest = login("+2376" + "8".repeat(8));
        topUp(thief, 2_000);
        var stolen = payments.pay(honest.token, client, UUID.randomUUID(), "topup", null, "cm.mtn", "688888888", 10_000);
        change("UPDATE payment SET account_id=? WHERE gate_hash=? AND id=?", thief.account.toString(), gate, stolen.paymentId().toString());
        provider.settle(stolen.paymentId(), PaymentProvider.State.SUCCEEDED, 10_000L);
        payments.refreshPayment(stolen.paymentId().toString());
        assertEquals("succeeded", state(stolen.paymentId()));
        assertEquals(12_000, Ledger.balance(jdbc, gate, credit(thief)));
        assertEquals(2_000, payments.wallet(thief.token, client).creditXaf(), "seen as it is worth");
        assertTrue(guard.paused(), "at once, before any check");
        assertEquals(PaymentException.Code.WITHDRAWALS_PAUSED, refused(() -> withdraw(thief, 2_000)));
        assertEquals(1, guard.check(false).suspicions());
        assertEquals(10_000L, guard.state().forgedXaf());
        assertEquals(1, guard.state().forgedPockets());
        clock.advance(200);
        guard.check(false);
        reopened(true, 1);
        assertEquals(2_000, Ledger.balance(jdbc, gate, credit(thief)));
        assertEquals("pending", withdraw(thief, 2_000).state());
    }

    /** One real deposit of 1 000 F, presented again and again. */
    @Test void aDepositCountsOnce() {
        open();
        Login thief = login("+2376" + "9".repeat(8));
        var paid = payments.pay(thief.token, client, UUID.randomUUID(), "topup", null, "cm.mtn", "699999999", 1_000);
        provider.settle(paid.paymentId(), PaymentProvider.State.SUCCEEDED, 1_000L);
        payments.refreshPayment(paid.paymentId().toString());
        // Made to look pending again: its line is already there.
        change("UPDATE payment SET state='pending',settled_at=NULL WHERE gate_hash=? AND id=?", gate, paid.paymentId().toString());
        payments.refreshPayment(paid.paymentId().toString());
        assertEquals(1_000, Ledger.balance(jdbc, gate, credit(thief)));
        // Its reference written on another payment, never paid: the provider is asked about that one, not about the first.
        var never = payments.pay(thief.token, client, UUID.randomUUID(), "topup", null, "cm.mtn", "699999999", 1_000);
        change("UPDATE payment SET provider_reference=NULL WHERE gate_hash=? AND id=?", gate, paid.paymentId().toString());
        change("UPDATE payment SET provider_reference=? WHERE gate_hash=? AND id=?", "fk-" + paid.paymentId(), gate, never.paymentId().toString());
        payments.refreshPayment(never.paymentId().toString());
        assertEquals("pending", state(never.paymentId()));
        assertEquals(1_000, Ledger.balance(jdbc, gate, credit(thief)));
        assertFalse(guard.paused());
    }

    /** What is given back, or leaves for good, is what the ledger says was taken. */
    @Test void aWithdrawalChangedOrAddedByHandGivesBackOnlyWhatWasTaken() {
        open();
        Login thief = login("+2376" + "9".repeat(8)), honest = login("+2376" + "8".repeat(8));
        topUp(thief, 5_000);
        topUp(honest, 5_000);
        var asked = withdraw(thief, 2_000);
        assertEquals(3_000, Ledger.balance(jdbc, gate, credit(thief)));
        change("UPDATE withdrawal SET amount_xaf=900000,fee_xaf=50000,account_id=? WHERE gate_hash=? AND id=?", honest.account.toString(), gate,
                asked.withdrawalId().toString());
        provider.settle(asked.withdrawalId(), PaymentProvider.State.FAILED, null);
        payments.refreshWithdrawal(asked.withdrawalId().toString());
        assertEquals(5_000, Ledger.balance(jdbc, gate, credit(thief)), "to the pocket it came from, and no more");
        assertEquals(5_000, Ledger.balance(jdbc, gate, credit(honest)));

        // A copy of the row under another id, never taken from anybody; then the same refusal presented twice.
        UUID invented = UUID.randomUUID();
        change("INSERT INTO withdrawal (gate_hash,id,account_id,method,pocket,amount_xaf,fee_xaf,expected_provider_cost_xaf,state,provider,provider_reference,"
                + "phone_cipher,key_id,request_mac,created_at) SELECT gate_hash,?,account_id,method,pocket,amount_xaf,fee_xaf,expected_provider_cost_xaf,'sent',"
                + "provider,?,phone_cipher,key_id,REVERSE(request_mac),created_at FROM withdrawal WHERE gate_hash=? AND id=?", invented.toString(), "fk-" + invented, gate,
                asked.withdrawalId().toString());
        for (UUID id : List.of(invented, asked.withdrawalId())) {
            jdbc.update("UPDATE withdrawal SET state='sent',settled_at=NULL WHERE gate_hash=? AND id=?", gate, id.toString());
            provider.settle(id, PaymentProvider.State.FAILED, null);
            payments.refreshWithdrawal(id.toString());
        }
        assertEquals(5_000, Ledger.balance(jdbc, gate, credit(honest)));
        assertEquals(5_000, Ledger.balance(jdbc, gate, credit(thief)));
        assertEquals(0, Ledger.balance(jdbc, gate, Ledger.REVENUE));
        assertEquals(0, guard.check(false).suspicions());
    }

    /** Lines put in advance under the name of those the server is going to write never take their place. */
    @Test void linesPutInAdvanceUnderTheNameOfAJournalBlockNothing() {
        open();
        Login thief = login("+2376" + "9".repeat(8)), honest = login("+2376" + "8".repeat(8));
        var deposit = payments.pay(honest.token, client, UUID.randomUUID(), "topup", null, "cm.mtn", "688888888", 4_000);
        byHand("payment:" + deposit.paymentId(), "provider:fake", credit(thief), 1, null);
        // Every number a journal could take, until this date.
        for (int n = 2; n <= 127; n++) change("INSERT INTO ledger_entry (gate_hash,journal,line_no,debit_account,credit_account,amount_xaf,created_at) "
                + "SELECT gate_hash,journal,?,debit_account,credit_account,amount_xaf,created_at FROM ledger_entry WHERE gate_hash=? AND journal=? AND line_no=1",
                n, gate, "payment:" + deposit.paymentId());
        provider.settle(deposit.paymentId(), PaymentProvider.State.SUCCEEDED, 4_000L);
        payments.refreshPayment(deposit.paymentId().toString());
        assertEquals(4_000, payments.wallet(honest.token, client).creditXaf(), "the real deposit is there all the same");

        // « Annuler » : the correction of the million is written even when a line already has its name.
        long million = byHand("referral-bonus:" + UUID.randomUUID(), Ledger.REVENUE, credit(thief), 1_000_000, null);
        byHand("correction:" + million, Ledger.REVENUE, "acct:personne", 1, null);
        guard.check(false);
        clock.advance(200);
        assertEquals(129, guard.check(false).suspicions());
        assertEquals(1_000_128, guard.state().forgedXaf());
        reopened(true, 129);
        assertEquals(0, Ledger.balance(jdbc, gate, credit(thief)));
        assertEquals(4_000, Ledger.balance(jdbc, gate, credit(honest)));
        night();
        assertFalse(guard.paused());
    }

    /** The amount read before deciding is the amount decided: what was added in between is read first. */
    @Test void whatWasAddedSinceTheAmountWasReadIsNotDecidedWithIt() {
        open();
        Login thief = login("+2376" + "9".repeat(8));
        topUp(thief, 3_000);
        assertEquals(0, guard.check(false).suspicions());
        byHand("payment:" + UUID.randomUUID(), "provider:fake", credit(thief), 500, null);
        assertEquals(PaymentException.Code.WITHDRAWALS_PAUSED, refused(() -> withdraw(thief, 2_000)));
        assertEquals(500, guard.state().forgedXaf());
        byHand("referral-bonus:" + UUID.randomUUID(), Ledger.REVENUE, credit(thief), 1_000_000, null);
        long alarm = guard.state().lastAlarm();
        assertEquals(LedgerGuard.Reopening.CHANGED, guard.reopen(UUID.randomUUID().toString(), false, 500, alarm, count -> fail()));
        assertTrue(guard.paused());
        assertEquals(1_000_500, guard.state().forgedXaf(), "the whole amount, whether each line was already told or not");
        assertEquals(1, guard.state().forgedPockets());
        reopened(true, 2);
        assertEquals(3_000, Ledger.balance(jdbc, gate, credit(thief)));
        assertFalse(guard.paused());
        // No sum can be made too long to read either.
        assertThrows(org.springframework.dao.DataAccessException.class,
                () -> byHand("payment:" + UUID.randomUUID(), "provider:fake", credit(thief), 1_000_000_000_001L, null));
    }

    /** Found while the database answers nobody: the withdrawals stop all the same, and it is written as soon as possible. */
    @Test void anAlarmThatCouldNotBeWrittenIsWrittenAMinuteLater() {
        guard = LedgerGuard.open(jdbc, busy, gate, keys[5], clock);
        payments.guardedBy(guard);
        Login thief = login("+2376" + "9".repeat(8));
        topUp(thief, 3_000);
        byHand("payment:" + UUID.randomUUID(), "provider:fake", credit(thief), 70_000, null);
        failures.set(2);
        assertThrows(org.springframework.transaction.CannotCreateTransactionException.class, () -> guard.check(false));
        assertThrows(org.springframework.transaction.CannotCreateTransactionException.class, () -> guard.note());
        assertTrue(guard.paused());
        assertEquals(0, jdbc.queryForObject("SELECT COUNT(*) FROM ledger_alarm WHERE gate_hash=?", Integer.class, gate));
        guard.note();
        assertEquals(1, guard.state().alarms().size());
        reopened(true, 1);
        guard.note();
        assertFalse(guard.paused(), "and the server does not stay stopped until it starts again");
        assertEquals("pending", withdraw(thief, 3_000).state());
    }

    /** The number of a refused withdrawal, written on another one while the provider was answering. */
    @Test void aReferenceWrittenByHandAtTheSameMomentIsNotTheProviders() {
        open();
        Login thief = login("+2376" + "9".repeat(8));
        topUp(thief, 10_000);
        String refused = withdraw(thief, 2_000).withdrawalId().toString();
        provider.settle(UUID.fromString(refused), PaymentProvider.State.FAILED, null);
        payments.refreshWithdrawal(refused);
        assertEquals(10_000, Ledger.balance(jdbc, gate, credit(thief)));
        change("UPDATE withdrawal SET provider_reference=NULL WHERE gate_hash=? AND id=?", gate, refused);
        provider.afterSend = () -> change("UPDATE withdrawal SET state='sent',provider_reference=? WHERE gate_hash=? AND state='pending'", "fk-" + refused, gate);
        UUID left = withdraw(thief, 2_000).withdrawalId();
        provider.afterSend = null;
        payments.refreshWithdrawal(left.toString());
        assertEquals(8_000, Ledger.balance(jdbc, gate, credit(thief)), "this money has left: it is not given back");
        assertEquals("sent", jdbc.queryForObject("SELECT state FROM withdrawal WHERE gate_hash=? AND id=?", String.class, gate, left.toString()));
        provider.statuses.put(left.toString(), new PaymentProvider.Status(PaymentProvider.State.SUCCEEDED, 2_000L, "XAF"));
        payments.refreshWithdrawal(left.toString());
        assertEquals("succeeded", jdbc.queryForObject("SELECT state FROM withdrawal WHERE gate_hash=? AND id=?", String.class, gate, left.toString()),
                "asked under our own number");
        assertEquals(8_000, Ledger.balance(jdbc, gate, credit(thief)));
    }

    /** The money of somebody sent to the number of another person. */
    @Test void aWithdrawalNumberChangedByHandReceivesNothing() {
        open();
        Login victim = login("+2376" + "8".repeat(8)), thief = login("+2376" + "9".repeat(8));
        topUp(victim, 5_000);
        String mac = jdbc.queryForObject("SELECT phone_lookup_mac FROM identity_account WHERE gate_hash=? AND id=?", String.class, gate, thief.account.toString());
        change("UPDATE identity_account SET phone_lookup_mac=? WHERE gate_hash=? AND id=?", "f".repeat(64), gate, thief.account.toString());
        change("UPDATE identity_account SET phone_lookup_mac=? WHERE gate_hash=? AND id=?", mac, gate, victim.account.toString());
        assertEquals(PaymentException.Code.PHONE_NOT_ACCOUNT, refused(() -> payments.withdrawTotal(victim.token, client, UUID.randomUUID(), "credit", 2_000,
                "cm.mtn", numbers.get(thief.account))));
        assertTrue(provider.sent.isEmpty());
    }

    /** An older version worked for a while, or a backup was put back: the person who holds the server seals again, once. */
    @Test void theServerSealsAgainOnlyWhenAskedInItsOwnSettingsAndOnce() {
        open();
        Login person = login("+2376" + "9".repeat(8));
        topUp(person, 5_000);
        byHand("payment:" + UUID.randomUUID(), "provider:fake", credit(person), 3_000, null); // as the older version wrote them
        assertEquals(1, guard.check(false).suspicions());
        LocalDateTime now = LocalDateTime.ofInstant(clock.instant(), ZoneOffset.UTC);
        var read = guard.look();
        assertEquals("ARGENT lignes=2 sans_sceau=1 montant_xaf=3000 comptes=1", read.told().getFirst());
        guard = LedgerGuard.open(jdbc, plain, gate, keys[5], clock, new LedgerGuard.Reseal(now.minusDays(2), read.mark()));
        assertTrue(guard.paused(), "a date too old is no longer good");
        assertFalse(guard.resealRefused());
        // One more line since it was read: nothing is sealed, it is read again.
        byHand("payment:" + UUID.randomUUID(), "provider:fake", credit(person), 1, null);
        guard = LedgerGuard.open(jdbc, plain, gate, keys[5], clock, new LedgerGuard.Reseal(now, read.mark()));
        assertTrue(guard.paused());
        assertTrue(guard.resealRefused());
        assertEquals(2, guard.check(false).suspicions());
        var asked = new LedgerGuard.Reseal(now, guard.look().mark());
        guard = LedgerGuard.open(jdbc, plain, gate, keys[5], clock, asked);
        assertFalse(guard.resealRefused());
        payments.guardedBy(guard);
        assertFalse(guard.paused());
        assertEquals(0, guard.check(false).suspicions());
        assertEquals(8_001, payments.wallet(person.token, client).creditXaf());
        // The setting left in place: the next start seals nothing.
        byHand("payment:" + UUID.randomUUID(), "provider:fake", credit(person), 9_000, null);
        guard = LedgerGuard.open(jdbc, plain, gate, keys[5], clock, asked);
        assertEquals(1, guard.check(false).suspicions());
        assertTrue(guard.paused());
        for (String wrong : List.of("", "look", "2026-12-20T14:30", "2026-12-20T14:30/", "/" + "a".repeat(32), "2026-12-20T14:30/" + "A".repeat(32))) {
            assertThrows(RuntimeException.class, () -> LedgerGuard.Reseal.parse(wrong), wrong);
        }
        assertEquals(asked, LedgerGuard.Reseal.parse(asked.at() + "/" + asked.mark()));
    }

    /** Added by somebody else once everything was read, and before it is sealed: it is not taken with the rest. */
    @Test void whatArrivesWhileEverythingIsSealedIsNotSealedWithIt() {
        open();
        Login thief = login("+2376" + "9".repeat(8));
        byHand("payment:" + UUID.randomUUID(), "provider:fake", credit(thief), 3_000, null);
        var asked = new LedgerGuard.Reseal(LocalDateTime.ofInstant(clock.instant(), ZoneOffset.UTC), guard.look().mark());
        var readings = new java.util.concurrent.atomic.AtomicInteger();
        var watched = new JdbcTemplate(jdbc.getDataSource()) {
            @Override public <T> T queryForObject(String sql, Class<T> type, Object... arguments) {
                // The first one is for what is read, the second one for what is sealed. Another thread: another connection.
                if (sql.contains("MAX(id),0) FROM ledger_entry") && readings.incrementAndGet() == 2) {
                    java.util.concurrent.CompletableFuture.runAsync(() -> byHand("payment:" + UUID.randomUUID(), "provider:fake", credit(thief), 900_000, null)).join();
                }
                return super.queryForObject(sql, type, arguments);
            }
        };
        guard = LedgerGuard.open(watched, plain, gate, keys[5], clock, asked);
        assertEquals(2, readings.get());
        assertFalse(guard.resealRefused());
        payments.guardedBy(guard);
        assertEquals(1, guard.check(false).suspicions());
        assertEquals(900_000, guard.state().forgedXaf());
        assertEquals(3_000, payments.wallet(thief.token, client).creditXaf());
        assertEquals(PaymentException.Code.WITHDRAWALS_PAUSED, refused(() -> withdraw(thief, 2_000)));
    }

    /**
     * Everything is sealed again: the provider's number of a deposit already counted, or of a withdrawal it refused, written
     * on one still waiting, is not taken for true. The one of an item already settled is.
     */
    /** docs/mise-en-ligne/base_protegee.md, « Remettre une ancienne sauvegarde »: an older base gives back what has left since. */
    @Test void theAlarmPutBeforeAnOlderBaseStartsKeepsTheWithdrawalsShut() {
        Login person = login("+2376" + "5".repeat(8));
        byHand("payment:" + UUID.randomUUID(), "provider:fake", credit(person), 5_000, null);
        String shut = "INSERT INTO ledger_alarm (gate_hash,reason,raised_at) SELECT DISTINCT gate_hash,'CHECKPOINT_MISSING',UTC_TIMESTAMP(6) FROM ledger_entry WHERE gate_hash=?";
        // Older than the seals: the first start seals everything, and the withdrawals stay shut all the same.
        assertEquals(1, jdbc.update(shut, gate));
        open();
        assertTrue(guard.paused());
        assertEquals(PaymentException.Code.WITHDRAWALS_PAUSED, refused(() -> withdraw(person, 2_000)));
        assertEquals(0, guard.check(false).suspicions());
        assertTrue(guard.paused());
        assertEquals(LedgerGuard.Reopening.DONE, guard.reopen(UUID.randomUUID().toString(), false, 0, guard.state().lastAlarm(), count -> { }));
        assertFalse(guard.paused());
        // Already sealed: the same after a new start.
        assertEquals(1, jdbc.update(shut, gate));
        open();
        assertTrue(guard.paused());
        assertEquals(PaymentException.Code.WITHDRAWALS_PAUSED, refused(() -> withdraw(person, 2_000)));
        assertEquals(5_000, payments.wallet(person.token, client).creditXaf());
        assertEquals(LedgerGuard.Reopening.DONE, guard.reopen(UUID.randomUUID().toString(), false, 0, guard.state().lastAlarm(), count -> { }));
        assertNotNull(withdraw(person, 2_000));
    }

    @Test void sealingAgainCountsNoOperationOfTheProviderTwice() {
        open();
        Login thief = login("+2376" + "9".repeat(8));
        topUp(thief, 10_000);
        UUID paid = deposit(thief), kept = deposit(thief);
        for (UUID one : List.of(paid, kept)) {
            provider.settle(one, PaymentProvider.State.SUCCEEDED, 1_000L);
            payments.refreshPayment(one.toString());
        }
        UUID refused = withdraw(thief, 2_000).withdrawalId();
        provider.settle(refused, PaymentProvider.State.FAILED, null);
        payments.refreshWithdrawal(refused.toString());
        assertEquals(12_000, Ledger.balance(jdbc, gate, credit(thief)));
        UUID never = deposit(thief), left = withdraw(thief, 2_000).withdrawalId();
        change("UPDATE payment SET provider_reference=NULL WHERE gate_hash=? AND id=?", gate, paid.toString());
        change("UPDATE payment SET provider_reference=? WHERE gate_hash=? AND id=?", "fk-" + paid, gate, never.toString());
        change("UPDATE withdrawal SET provider_reference=NULL WHERE gate_hash=? AND id=?", gate, refused.toString());
        change("UPDATE withdrawal SET provider_reference=? WHERE gate_hash=? AND id=?", "fk-" + refused, gate, left.toString());
        // Settled while the version without seals was working.
        change("DELETE FROM money_seal WHERE gate_hash=? AND kind='PAYMENT_REFERENCE' AND item_id=?", gate, kept.toString());
        var look = guard.look();
        assertTrue(look.told().containsAll(List.of("PAYMENT_REFERENCE lignes=2 sans_sceau=2 laisses=1", "WITHDRAWAL_REFERENCE lignes=1 sans_sceau=1 laisses=1")),
                look.told()::toString);

        guard = LedgerGuard.open(jdbc, plain, gate, keys[5], clock, new LedgerGuard.Reseal(LocalDateTime.ofInstant(clock.instant(), ZoneOffset.UTC), look.mark()));
        assertFalse(guard.resealRefused());
        payments.guardedBy(guard);
        assertTrue(MoneySeals.genuine(jdbc, gate, MoneySeals.Kind.PAYMENT_REFERENCE, kept.toString()));
        payments.refreshPayment(never.toString());
        payments.refreshWithdrawal(left.toString());
        assertEquals("pending", state(never));
        assertEquals("sent", jdbc.queryForObject("SELECT state FROM withdrawal WHERE gate_hash=? AND id=?", String.class, gate, left.toString()));
        assertEquals(10_000, Ledger.balance(jdbc, gate, credit(thief)));
        // Our own number still works: the provider's answer about these very ones is taken.
        provider.statuses.put(never.toString(), new PaymentProvider.Status(PaymentProvider.State.SUCCEEDED, 1_000L, "XAF"));
        payments.refreshPayment(never.toString());
        assertEquals("succeeded", state(never));
        assertEquals(11_000, Ledger.balance(jdbc, gate, credit(thief)));
        assertEquals(0, guard.check(false).suspicions());
    }

    private UUID deposit(Login person) {
        return payments.pay(person.token, client, UUID.randomUUID(), "topup", null, "cm.mtn", numbers.get(person.account), 1_000).paymentId();
    }
    private void change(String sql, Object... arguments) { assertEquals(1, jdbc.update(sql, arguments), sql); }

    /** Another key (another server, a stolen copy of the database) seals nothing here. */
    @Test void aSealMadeWithAnotherKeyIsWorthNothing() {
        open();
        Login person = login("+2376" + "9".repeat(8));
        byte[] other = new byte[32];
        new SecureRandom().nextBytes(other);
        LocalDateTime at = LocalDateTime.ofInstant(clock.instant(), ZoneOffset.UTC);
        String journal = "payment:" + UUID.randomUUID();
        byHand(journal, "provider:fake", credit(person), 9_000, new LedgerSeal(other, gate).line(journal, 1, "provider:fake", credit(person), 9_000, at));
        assertEquals(1, guard.check(false).suspicions());
        assertEquals(PaymentException.Code.WITHDRAWALS_PAUSED, refused(() -> withdraw(person, 2_000)));
    }

    /** What is erased while the person reads a small alarm is told first: never taken with the decision on the other one. */
    @Test void whatWasErasedSinceTheAlarmWasReadIsNotTakenWithIt() {
        open();
        Login thief = login("+2376" + "9".repeat(8));
        topUp(thief, 3_000);
        withdraw(thief, 2_000);
        night();
        byHand("payment:" + UUID.randomUUID(), "provider:fake", credit(thief), 1, null);
        guard.check(false);
        var read = guard.state();
        assertEquals(List.of(1L, 1), List.of(read.forgedXaf(), read.forgedPockets()));
        // With a full access to the base only: the service's own account may not erase anything here.
        assertTrue(jdbc.update("DELETE FROM ledger_entry WHERE gate_hash=? AND debit_account=?", gate, credit(thief)) > 0);
        assertEquals(LedgerGuard.Reopening.CHANGED, guard.reopen(UUID.randomUUID().toString(), false, 1, read.lastAlarm(), count -> fail()));
        assertTrue(guard.paused());
        assertEquals(Set.of(LedgerGuard.Reason.LINE_FORGED, LedgerGuard.Reason.HISTORY_CHANGED),
                guard.state().alarms().stream().map(LedgerGuard.Alarm::reason).collect(java.util.stream.Collectors.toSet()));
        // The alarm it has just raised was not read either.
        assertEquals(LedgerGuard.Reopening.CHANGED, guard.reopen(UUID.randomUUID().toString(), false, 1, read.lastAlarm(), count -> fail()));
        // Once read, the decision is theirs.
        reopened(true, 1);
        assertFalse(guard.paused());
        night();
        assertFalse(guard.paused());
    }

    private void open() {
        guard = LedgerGuard.open(jdbc, plain, gate, keys[5], clock);
        payments.guardedBy(guard);
    }
    /** The super administrator decides on the amount in front of them; {@code lines}: how many there were. */
    private void reopened(boolean undo, int lines) {
        assertEquals(LedgerGuard.Reopening.DONE, guard.reopen(UUID.randomUUID().toString(), undo, guard.state().forgedXaf(), guard.state().lastAlarm(), count -> assertEquals(lines, count)));
    }
    /** Ten minutes after the last lines, as at 03:30. */
    private void night() {
        guard.note();
        clock.advance(600);
        assertNotNull(guard.check(true).checkpoint());
    }
    private static String credit(Login person) { return Ledger.account(person.account.toString()); }
    private void topUp(Login person, long amount) {
        assertTrue(Ledger.post(jdbc, gate, "topup:" + UUID.randomUUID(), clock.instant(), List.of(new Ledger.Line("provider:fake", credit(person), amount))));
    }
    /** What somebody holding only the access to the database can write. */
    private long byHand(String journal, String debit, String credit, long amount, byte[] seal) {
        jdbc.update("INSERT INTO ledger_entry (gate_hash,journal,line_no,debit_account,credit_account,amount_xaf,created_at,seal) VALUES (?,?,1,?,?,?,?,?)",
                gate, journal, debit, credit, amount, LocalDateTime.ofInstant(clock.instant(), ZoneOffset.UTC), seal);
        return jdbc.queryForObject("SELECT id FROM ledger_entry WHERE gate_hash=? AND journal=?", Long.class, gate, journal);
    }
    private PaymentService.WithdrawalView withdraw(Login person, int total) {
        return payments.withdrawTotal(person.token, client, UUID.randomUUID(), "credit", total, "cm.mtn", numbers.get(person.account));
    }
    private static PaymentException.Code refused(org.junit.jupiter.api.function.Executable action) { return assertThrows(PaymentException.class, action).code(); }
    private int unsealed() { return jdbc.queryForObject("SELECT COUNT(*) FROM ledger_entry WHERE gate_hash=? AND seal IS NULL", Integer.class, gate); }
    private long covered(int seq) { return jdbc.queryForObject("SELECT line_count FROM ledger_checkpoint WHERE gate_hash=? AND seq=?", Long.class, gate, seq); }

    private UUID period(Login driver) {
        com.waka.controls.SubscriptionOn.since(jdbc, gate, clock.instant());
        UUID id = UUID.randomUUID();
        jdbc.update("INSERT INTO subscription_period (gate_hash,id,account_id,state,price_xaf,request_mac,created_at) VALUES (?,?,?,?,?,?,?)",
                gate, id.toString(), driver.account.toString(), "awaiting_payment", 3_000, UUID.randomUUID().toString().replace("-", "")
                        + UUID.randomUUID().toString().replace("-", ""), LocalDateTime.ofInstant(clock.instant(), ZoneOffset.UTC));
        return id;
    }
    private int count(UUID target) {
        return jdbc.queryForObject("SELECT COUNT(*) FROM payment WHERE gate_hash=? AND target_id=?", Integer.class, gate, target.toString());
    }
    private String state(UUID payment) {
        return jdbc.queryForObject("SELECT state FROM payment WHERE gate_hash=? AND id=?", String.class, gate, payment.toString());
    }
    private Login login(String phone) {
        var challenge = otp.request(client, UUID.randomUUID(), phone);
        otpGate = jdbc.queryForObject("SELECT global_gate FROM otp_challenge WHERE id=?", String.class, challenge.id().toString());
        char[] code = gateway.code.clone();
        PersistentOtpService.Proof proof;
        try { proof = otp.verify(challenge.id(), client, UUID.randomUUID(), code); }
        finally { Arrays.fill(code, '\0'); }
        try (SessionGrant grant = sessions.open(proof, client, phone)) {
            numbers.put(grant.accountId(), phone.substring("+237".length()));
            return new Login(grant.token(), grant.accountId());
        }
    }
    private static String required(String key) {
        String value = System.getenv(key);
        if (value == null || value.isBlank()) throw new IllegalStateException("LOCAL_TEST_CONFIGURATION_REQUIRED");
        return value;
    }

    private static final class FakeProvider implements PaymentProvider {
        final Map<String, Long> collected = new ConcurrentHashMap<>();
        final Map<String, Status> statuses = new ConcurrentHashMap<>();
        final Map<String, String> pages = new ConcurrentHashMap<>();
        final Set<String> unreadable = ConcurrentHashMap.newKeySet();
        final List<String> sent = new java.util.concurrent.CopyOnWriteArrayList<>();
        final Map<String, Long> sentXaf = new ConcurrentHashMap<>();
        Runnable afterCollect, afterSend;
        boolean refuseSend;
        String refusal;
        @Override public String name() { return "fake"; }
        @Override public Started collect(String reference, long amountXaf, String channel, String phone, String description) {
            collected.put(reference, amountXaf);
            if (afterCollect != null) afterCollect.run();
            return new Started("fk-" + reference);
        }
        @Override public Status payment(String reference) {
            if (unreadable.contains(reference)) throw new IllegalArgumentException("REFERENCE");
            return statuses.getOrDefault(reference, new Status(State.PENDING, null, null));
        }
        @Override public String foundPage(String reference) { return pages.get(reference); }
        @Override public Started send(String reference, long amountXaf, String channel, String phone, String description) {
            sent.add(reference);
            sentXaf.put(reference, amountXaf);
            if (afterSend != null) afterSend.run();
            return refuseSend ? Started.refused(refusal) : new Started("fk-" + reference);
        }
        @Override public Status transfer(String reference) { return payment(reference); }
        @Override public boolean authentic(byte[] body, java.util.function.UnaryOperator<String> header) { return false; }
        @Override public Set<String> references(byte[] body) { return Set.of(); }
        void settle(UUID id, State state, Long amount) { statuses.put("fk-" + id, new Status(state, amount, "XAF")); }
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
