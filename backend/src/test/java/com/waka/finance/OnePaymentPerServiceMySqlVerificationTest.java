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
 * Simulation of 5 December 2026, blocker B1: the same service was paid twice when the payment window was closed and
 * opened again (a new key each time) or when two requests left at once. On the real MySQL: whatever the key, the
 * method or the moment, a service has one payment waiting for the provider at a time; a refused payment lets the
 * payer try again; a paid service cannot be paid again.
 */
@EnabledIfEnvironmentVariable(named = "WAKA_VERIFY_MYSQL", matches = "true")
class OnePaymentPerServiceMySqlVerificationTest {
    private record Login(char[] token, UUID account) { }
    private JdbcTemplate jdbc;
    private byte[][] keys;
    private MutableClock clock;
    private CapturingGateway gateway;
    private PersistentOtpService otp;
    private PersistentSessionService sessions;
    private PaymentService payments;
    private FakeProvider provider;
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
        keys = new byte[5][32];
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
        payments.countRefusalsFrom(Instant.parse("2026-10-01T00:00:00Z")); // this clock is older than SasPay's activation
    }

    @AfterEach void cleanOnlyRandomNamespacesAndRespectForeignKeys() {
        try {
            if (jdbc != null && gate != null) {
                for (String table : List.of("provider_rates", "platform_setting", "ledger_entry", "withdrawal", "payment", "subscription_policy", "subscription_period", "driver_trial",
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

    @Test void aServiceHasOnePaymentAtATimeWhateverTheKeyTheMethodOrTheMoment() throws Exception {
        Login driver = login("+2376" + "7".repeat(8));
        UUID period = period(driver);
        // Some credit, to show that paying with it while a Mobile Money payment waits takes nothing.
        Ledger.post(jdbc, gate, "topup:" + driver.account, clock.instant(),
                List.of(new Ledger.Line("provider:fake", Ledger.account(driver.account.toString()), 5_000)));

        var first = payments.pay(driver.token, client, UUID.randomUUID(), "subscription", period, "cm.mtn", "677777777", null);
        assertEquals("pending", first.state());
        assertFalse(first.idempotentReplay());

        // The window closed and opened again: a new key, another operator, another number. Same payment, no new debit.
        var again = payments.pay(driver.token, client, UUID.randomUUID(), "subscription", period, "cm.orange", "699999999", null);
        assertEquals(first.paymentId(), again.paymentId());
        assertTrue(again.idempotentReplay(), "the payer learns that a payment was already on its way");
        assertEquals("cm.mtn", again.method());
        var withCredit = payments.pay(driver.token, client, UUID.randomUUID(), "subscription", period, "credit", null, null);
        assertEquals(first.paymentId(), withCredit.paymentId());
        assertEquals(5_000, payments.wallet(driver.token, client).creditXaf(), "the credit is not touched while Mobile Money waits");

        // Six requests at the same moment, each with its own key: still the same payment.
        var pool = Executors.newFixedThreadPool(6);
        try {
            var start = new CountDownLatch(1);
            var calls = new ArrayList<Callable<UUID>>();
            for (int i = 0; i < 6; i++) {
                String method = i % 2 == 0 ? "cm.mtn" : "cm.orange";
                calls.add(() -> {
                    start.await();
                    return payments.pay(driver.token, client, UUID.randomUUID(), "subscription", period, method, "677777777", null).paymentId();
                });
            }
            var futures = new ArrayList<Future<UUID>>();
            for (var call : calls) futures.add(pool.submit(call));
            start.countDown();
            for (var future : futures) assertEquals(first.paymentId(), future.get(30, TimeUnit.SECONDS));
        } finally {
            pool.shutdownNow();
        }
        assertEquals(1, count(period), "one payment row for the service");
        assertEquals(1, provider.collected.size(), "the provider was asked once");

        // Refused on the phone: nothing was taken, the payer may try again, with a new payment.
        provider.settle(first.paymentId(), PaymentProvider.State.FAILED, null);
        var retry = payments.pay(driver.token, client, UUID.randomUUID(), "subscription", period, "cm.orange", "699999999", null);
        assertNotEquals(first.paymentId(), retry.paymentId());
        assertEquals("pending", retry.state());
        assertFalse(retry.idempotentReplay());
        assertEquals("failed", state(first.paymentId()));
        assertEquals(2, provider.collected.size());

        // The second one succeeds at the provider before Ouimoon has read it: a new request reads it and returns it.
        provider.settle(retry.paymentId(), PaymentProvider.State.SUCCEEDED, 3_000L);
        var read = payments.pay(driver.token, client, UUID.randomUUID(), "subscription", period, "cm.mtn", "677777777", null);
        assertEquals(retry.paymentId(), read.paymentId());
        assertEquals("succeeded", read.state());
        assertTrue(read.applied());
        assertEquals("paid", jdbc.queryForObject("SELECT state FROM subscription_period WHERE gate_hash=? AND id=?", String.class, gate, period.toString()));

        // Paid: no new payment, whatever the key or the method.
        for (String method : List.of("cm.mtn", "credit")) {
            var refused = assertThrows(PaymentException.class, () -> payments.pay(driver.token, client, UUID.randomUUID(), "subscription",
                    period, method, "cm.mtn".equals(method) ? "677777777" : null, null));
            assertEquals(PaymentException.Code.NOT_PAYABLE, refused.code());
        }
        assertEquals(2, count(period));
        assertEquals(2, provider.collected.size());
        assertEquals(5_000, payments.wallet(driver.token, client).creditXaf());
        assertEquals(3_000, Ledger.balance(jdbc, gate, Ledger.REVENUE), "the period is paid once");
    }

    /**
     * Functional audit of 21 December 2026 (F2): a Mobile Money payment left waiting (a wrong digit in the number, a
     * confirmation that never comes) kept the service for 15 minutes while a ride is held 3. The payer who saw it waiting
     * and chose « Payer autrement » names it: a new payment starts, by another operator, another number or the credit.
     * Without that name, B1 as before. The payment left behind, if it is confirmed after all, goes to the credit (R07):
     * the service is paid once.
     */
    @Test void aPayerWhoAbandonsAStuckPaymentPaysAnotherWayAndTheServiceIsPaidOnce() {
        Login driver = login("+2376" + "6".repeat(8));
        UUID period = period(driver);
        var stuck = payments.pay(driver.token, client, UUID.randomUUID(), "subscription", period, "cm.mtn", "676666660", null);
        assertEquals("pending", stuck.state());
        var again = payments.pay(driver.token, client, UUID.randomUUID(), "subscription", period, "cm.orange", "696666666", null);
        assertEquals(stuck.paymentId(), again.paymentId(), "without naming the payment it gives up, the window gets it back (B1)");
        assertTrue(again.idempotentReplay());

        clock.advance(20);
        var orange = payments.pay(driver.token, client, UUID.randomUUID(), "subscription", period, "cm.orange", "696666666", null, stuck.paymentId());
        assertNotEquals(stuck.paymentId(), orange.paymentId());
        assertFalse(orange.idempotentReplay());
        assertEquals("pending", orange.state());
        assertEquals("cm.orange", orange.method());
        assertEquals(2, provider.collected.size());
        assertEquals("pending", state(stuck.paymentId()), "the first one is not refused here: only the provider knows its end");

        // Another copy of the window, still naming the first payment, gets the newest one and asks nobody.
        clock.advance(5);
        var stale = payments.pay(driver.token, client, UUID.randomUUID(), "subscription", period, "cm.mtn", "676666661", null, stuck.paymentId());
        assertEquals(orange.paymentId(), stale.paymentId());
        assertTrue(stale.idempotentReplay());
        assertEquals(2, provider.collected.size());
        // A top-up has no service to give up.
        var topup = assertThrows(PaymentException.class, () -> payments.pay(driver.token, client, UUID.randomUUID(), "topup", null,
                "cm.mtn", "676666660", 1_000, stuck.paymentId()));
        assertEquals(PaymentException.Code.INVALID_REQUEST, topup.code());

        provider.settle(orange.paymentId(), PaymentProvider.State.SUCCEEDED, 3_000L);
        assertTrue(payments.read(driver.token, client, orange.paymentId()).applied());
        assertEquals("paid", jdbc.queryForObject("SELECT state FROM subscription_period WHERE gate_hash=? AND id=?", String.class, gate, period.toString()));
        // The first one is confirmed after all: its money stays in the credit, the period is not paid twice.
        provider.settle(stuck.paymentId(), PaymentProvider.State.SUCCEEDED, 3_000L);
        var late = payments.read(driver.token, client, stuck.paymentId());
        assertEquals("succeeded", late.state());
        assertFalse(late.applied());
        assertEquals(3_000, payments.wallet(driver.token, client).creditXaf());
        assertEquals(3_000, Ledger.balance(jdbc, gate, Ledger.REVENUE), "the period is paid once");
    }

    /** F2: giving up asks Mobile Money for this service at most three times in the window; the credit asks nobody and stays open. */
    @Test void givingUpAsksThreeNumbersAtMostButTheCreditStaysOpen() {
        Login driver = login("+2376" + "5".repeat(8));
        UUID period = period(driver);
        Ledger.post(jdbc, gate, "topup:" + driver.account, clock.instant(),
                List.of(new Ledger.Line("provider:fake", Ledger.account(driver.account.toString()), 5_000)));
        var last = payments.pay(driver.token, client, UUID.randomUUID(), "subscription", period, "cm.mtn", "675555550", null);
        for (int i = 1; i < PaymentService.WAITING_PER_SERVICE; i++) {
            clock.advance(10);
            var next = payments.pay(driver.token, client, UUID.randomUUID(), "subscription", period, "cm.mtn", "67555555" + i, null, last.paymentId());
            assertNotEquals(last.paymentId(), next.paymentId());
            last = next;
        }
        assertEquals(3, PaymentService.WAITING_PER_SERVICE);
        assertEquals(3, provider.collected.size());
        var fourth = payments.pay(driver.token, client, UUID.randomUUID(), "subscription", period, "cm.orange", "695555555", null, last.paymentId());
        assertEquals(last.paymentId(), fourth.paymentId(), "nobody else is asked to pay for this service before the window ends");
        assertTrue(fourth.idempotentReplay());
        assertEquals(3, provider.collected.size());

        var credit = payments.pay(driver.token, client, UUID.randomUUID(), "subscription", period, "credit", null, null, last.paymentId());
        assertEquals("succeeded", credit.state());
        assertTrue(credit.applied());
        assertEquals(2_000, payments.wallet(driver.token, client).creditXaf());
        assertEquals("paid", jdbc.queryForObject("SELECT state FROM subscription_period WHERE gate_hash=? AND id=?", String.class, gate, period.toString()));
        assertEquals(4, count(period));
    }

    /** F2, second review: the payment given up is read once more first; it may have been confirmed or refused meanwhile. */
    @Test void thePaymentGivenUpIsReadFirstConfirmedItIsThePaymentRefusedTheServiceIsFree() {
        Login driver = login("+2376" + "4".repeat(8));
        UUID period = period(driver);
        var stuck = payments.pay(driver.token, client, UUID.randomUUID(), "subscription", period, "cm.mtn", "674444440", null);
        // Confirmed at the provider while the payer was choosing another way: that payment comes back, nobody else is asked.
        provider.settle(stuck.paymentId(), PaymentProvider.State.SUCCEEDED, 3_000L);
        clock.advance(10);
        var back = payments.pay(driver.token, client, UUID.randomUUID(), "subscription", period, "cm.orange", "694444444", null, stuck.paymentId());
        assertEquals(stuck.paymentId(), back.paymentId());
        assertEquals("succeeded", back.state());
        assertTrue(back.applied());
        assertEquals(1, provider.collected.size());
        assertEquals(1, count(period));

        Login other = login("+2376" + "3".repeat(8));
        UUID second = period(other);
        var refused = payments.pay(other.token, client, UUID.randomUUID(), "subscription", second, "cm.mtn", "673333330", null);
        provider.settle(refused.paymentId(), PaymentProvider.State.FAILED, null);
        clock.advance(10);
        var next = payments.pay(other.token, client, UUID.randomUUID(), "subscription", second, "cm.orange", "693333333", null, refused.paymentId());
        assertNotEquals(refused.paymentId(), next.paymentId());
        assertFalse(next.idempotentReplay(), "refused meanwhile: a plain new payment");
        assertEquals("failed", state(refused.paymentId()));
        assertEquals(3, provider.collected.size());
    }

    /** F2, second review: a request naming somebody else's payment, or one of another service, unlocks nothing. */
    @Test void namingAPaymentOfSomebodyElseOrOfAnotherServiceUnlocksNothing() {
        Login first = login("+2376" + "2".repeat(8)), second = login("+2376" + "1".repeat(8));
        UUID mine = period(first), theirs = period(second);
        var waiting = payments.pay(first.token, client, UUID.randomUUID(), "subscription", mine, "cm.mtn", "672222220", null);
        var foreign = payments.pay(second.token, client, UUID.randomUUID(), "subscription", theirs, "cm.mtn", "671111110", null);
        clock.advance(10);
        var answer = payments.pay(first.token, client, UUID.randomUUID(), "subscription", mine, "cm.orange", "692222222", null, foreign.paymentId());
        assertEquals(waiting.paymentId(), answer.paymentId(), "the payer's own payment waiting, as without the name");
        assertTrue(answer.idempotentReplay());
        assertEquals(2, provider.collected.size());
        assertEquals(1, count(mine));
        assertEquals("pending", state(foreign.paymentId()));
        // The payer's own payment, but of another service: the same.
        UUID another = period(first);
        var elsewhere = payments.pay(first.token, client, UUID.randomUUID(), "subscription", another, "cm.mtn", "672222221", null);
        clock.advance(10);
        var crossed = payments.pay(first.token, client, UUID.randomUUID(), "subscription", another, "cm.orange", "692222223", null, waiting.paymentId());
        assertEquals(elsewhere.paymentId(), crossed.paymentId());
        assertEquals(3, provider.collected.size());
    }

    @Test void aPaymentLeftWithoutAnswerStopsBlockingAfterTheWindow() {
        Login driver = login("+2376" + "8".repeat(8));
        UUID period = period(driver);
        var first = payments.pay(driver.token, client, UUID.randomUUID(), "subscription", period, "cm.mtn", "688888888", null);
        clock.advance(PaymentService.ONE_PAYMENT_WINDOW.toSeconds() - 1);
        assertEquals(first.paymentId(), payments.pay(driver.token, client, UUID.randomUUID(), "subscription", period, "cm.mtn", "688888888", null).paymentId());
        clock.advance(2);
        var next = payments.pay(driver.token, client, UUID.randomUUID(), "subscription", period, "cm.mtn", "688888888", null);
        assertNotEquals(first.paymentId(), next.paymentId(), "the provider never answered: the payer is not stuck");
        assertEquals(2, count(period));
    }

    @Test void theSameKeyStillReturnsItsOwnPaymentEvenAfterItFailed() {
        Login driver = login("+2376" + "9".repeat(8));
        UUID period = period(driver);
        UUID key = UUID.randomUUID();
        var first = payments.pay(driver.token, client, key, "subscription", period, "cm.mtn", "699999999", null);
        provider.settle(first.paymentId(), PaymentProvider.State.FAILED, null);
        payments.read(driver.token, client, first.paymentId());
        var replay = payments.pay(driver.token, client, key, "subscription", period, "cm.mtn", "699999999", null);
        assertEquals(first.paymentId(), replay.paymentId());
        assertEquals("failed", replay.state(), "a lost answer is answered again, never paid twice");
        assertEquals(1, provider.collected.size());
    }

    /**
     * Load test of 15 December 2026: a payment being confirmed while another request sweeps the same rows. MySQL then
     * cancels one of the two (a deadlock); the confirmation starts again by itself, instead of an error shown to
     * someone who has just paid. A real deadlock here, always lost by the confirmation: the other side has written more.
     */
    @Test void aConfirmationCancelledByADeadlockStartsAgainAndIsCountedOnce() throws Exception {
        Login driver = login("+2376" + "4".repeat(8));
        UUID period = period(driver);
        var first = payments.pay(driver.token, client, UUID.randomUUID(), "subscription", period, "cm.mtn", "644444444", null);
        provider.settle(first.paymentId(), PaymentProvider.State.SUCCEEDED, 3_000L);
        String id = first.paymentId().toString();
        var pool = Executors.newSingleThreadExecutor();
        try {
            var other = new org.springframework.transaction.support.TransactionTemplate(new DataSourceTransactionManager(jdbc.getDataSource()));
            Future<PaymentService.PaymentView> read = other.execute(tx -> {
                jdbc.queryForList("SELECT id FROM subscription_period WHERE gate_hash=? AND id=? FOR UPDATE", gate, period.toString());
                for (int i = 0; i < 30; i++) {
                    Ledger.post(jdbc, gate, "topup:" + UUID.randomUUID(), clock.instant(),
                            List.of(new Ledger.Line("provider:fake", "weight", 1)));
                }
                var reading = pool.submit(() -> payments.read(driver.token, client, first.paymentId()));
                awaitLocked(id);
                // Each now waits for the other: MySQL cancels the confirmation, and this row is free.
                jdbc.queryForList("SELECT id FROM payment WHERE gate_hash=? AND id=? FOR UPDATE", gate, id);
                tx.setRollbackOnly();
                return reading;
            });
            var settled = read.get(20, TimeUnit.SECONDS);
            assertEquals("succeeded", settled.state());
            assertTrue(settled.applied());
        } finally {
            pool.shutdownNow();
        }
        assertEquals("paid", jdbc.queryForObject("SELECT state FROM subscription_period WHERE gate_hash=? AND id=?", String.class, gate, period.toString()));
        assertEquals(3_000, Ledger.balance(jdbc, gate, Ledger.REVENUE), "counted once");
    }

    /**
     * Review of 15 December 2026: the provider has already asked the payer's phone when the database stops answering.
     * The payment keeps its provider and its reference, so that it is confirmed like any other.
     */
    @Test void aPaymentAskedWhileTheDatabaseStopsAnsweringKeepsItsReference() {
        Login driver = login("+2376" + "3".repeat(8));
        UUID period = period(driver);
        provider.afterCollect = () -> failures.set(2);
        var asked = payments.pay(driver.token, client, UUID.randomUUID(), "subscription", period, "cm.mtn", "633333333", null);
        assertEquals(0, failures.get(), "the database did refuse twice");
        assertEquals(List.of("fake", "fk-" + asked.paymentId()), reference(asked.paymentId()));
        provider.settle(asked.paymentId(), PaymentProvider.State.SUCCEEDED, 3_000L);
        assertTrue(payments.read(driver.token, client, asked.paymentId()).applied());
        assertEquals(1, provider.collected.size(), "the payer is asked once");
    }

    /** The database never comes back in time: finance must still be able to credit what the provider received. */
    @Test void thePageOfALostAnswerReachesThePayerAtTheNextCheck() {
        Login driver = login("+2376" + "8".repeat(8));
        var asked = payments.pay(driver.token, client, UUID.randomUUID(), "subscription", period(driver), "cm.orange", "699999999", null);
        assertNull(payments.read(driver.token, client, asked.paymentId()).checkoutUrl());
        provider.pages.put("fk-" + asked.paymentId(), "https://pay.saspay.me/checkout/abc");
        var checked = payments.read(driver.token, client, asked.paymentId());
        assertEquals("pending", checked.state());
        assertEquals("https://pay.saspay.me/checkout/abc", checked.checkoutUrl());
        provider.pages.put("fk-" + asked.paymentId(), "https://pay.saspay.me/checkout/other");
        assertEquals("https://pay.saspay.me/checkout/abc", payments.read(driver.token, client, asked.paymentId()).checkoutUrl(), "the first page stays");
        assertEquals(1, provider.collected.size());
    }

    @Test void aPaymentWhoseReferenceIsLostStillNamesItsProvider() {
        Login driver = login("+2376" + "2".repeat(8));
        UUID period = period(driver);
        provider.afterCollect = () -> failures.set(1_000);
        assertThrows(RuntimeException.class, () -> payments.pay(driver.token, client, UUID.randomUUID(), "subscription", period,
                "cm.mtn", "622222222", null));
        failures.set(0);
        UUID id = UUID.fromString(provider.collected.keySet().iterator().next());
        assertEquals("pending", state(id));
        assertEquals("fake", reference(id).getFirst(), "FinanceAdminService credits only a payment whose provider is known");
        assertEquals(1, count(period));
    }

    /** Someone who has just paid reads his payment while the database is busy: still waiting, never an error. */
    @Test void aPaymentReadWhileItCannotBeConfirmedIsStillWaiting() {
        Login driver = login("+2376" + "1".repeat(8));
        UUID period = period(driver);
        var asked = payments.pay(driver.token, client, UUID.randomUUID(), "subscription", period, "cm.mtn", "611111111", null);
        provider.settle(asked.paymentId(), PaymentProvider.State.SUCCEEDED, 3_000L);
        failures.set(1_000);
        assertEquals("pending", payments.read(driver.token, client, asked.paymentId()).state());
        failures.set(0);
        assertEquals("succeeded", payments.read(driver.token, client, asked.paymentId()).state());
        assertEquals(3_000, Ledger.balance(jdbc, gate, Ledger.REVENUE));
    }

    /** The 30-second follow-up: one payment the provider cannot read never stops the others. */
    @Test void aPaymentThatCannotBeReadNeverStopsTheFollowUpOfTheOthers() {
        Login first = login("+23765" + "1".repeat(7)), second = login("+23765" + "2".repeat(7));
        UUID broken = period(first), paid = period(second);
        var unreadable = payments.pay(first.token, client, UUID.randomUUID(), "subscription", broken, "cm.mtn", "651111111", null);
        clock.advance(1);
        var good = payments.pay(second.token, client, UUID.randomUUID(), "subscription", paid, "cm.mtn", "652222222", null);
        provider.unreadable.add("fk-" + unreadable.paymentId());
        provider.settle(good.paymentId(), PaymentProvider.State.SUCCEEDED, 3_000L);
        clock.advance(61);
        assertEquals(new PaymentService.FollowUp(1, "IllegalArgumentException"), payments.refreshPending(50));
        assertEquals("succeeded", state(good.paymentId()));
        assertEquals("pending", state(unreadable.paymentId()));
    }

    /**
     * The money leaves once and comes back once, even when MySQL wrote the provider's answer without saying so and the
     * server writes it again.
     */
    @Test void aWithdrawalWhoseAnswerIsWrittenTwiceMovesItsMoneyOnce() {
        Login person = login("+2376" + "9".repeat(8));
        String credit = Ledger.account(person.account.toString());
        Ledger.post(jdbc, gate, "topup:" + person.account, clock.instant(), List.of(new Ledger.Line("provider:fake", credit, 20_000)));

        provider.refuseSend = true;
        silentCommits.set(1);
        var refused = payments.withdraw(person.token, client, UUID.randomUUID(), "credit", 5_000, "cm.mtn", "699999999");
        assertEquals(0, silentCommits.get(), "the first write did end in doubt");
        assertEquals("failed", refused.state());
        assertEquals(20_000, Ledger.balance(jdbc, gate, credit), "given back once, with its fee");
        assertEquals(0, Ledger.balance(jdbc, gate, "payout:" + refused.withdrawalId()));
        assertEquals(0, Ledger.balance(jdbc, gate, Ledger.REVENUE));

        provider.refuseSend = false;
        silentCommits.set(1);
        var accepted = payments.withdraw(person.token, client, UUID.randomUUID(), "credit", 5_000, "cm.mtn", "699999999");
        assertEquals("pending", accepted.state());
        assertEquals(20_000 - 5_000 - accepted.feeXaf(), Ledger.balance(jdbc, gate, credit), "on its way: nothing comes back");

        // The provider pays it while the database is busy: still waiting for the person, then settled once.
        provider.settle(accepted.withdrawalId(), PaymentProvider.State.SUCCEEDED, 5_000L);
        failures.set(1_000);
        assertEquals("pending", payments.readWithdrawal(person.token, client, accepted.withdrawalId()).state());
        failures.set(0);
        silentCommits.set(1);
        assertEquals("succeeded", payments.readWithdrawal(person.token, client, accepted.withdrawalId()).state(),
                "written in doubt: read back as it is, never shown as an error");
        assertEquals(0, Ledger.balance(jdbc, gate, "payout:" + accepted.withdrawalId()));
        assertEquals(2, provider.sent.size(), "each withdrawal is sent once");
    }

    /**
     * Founder, 15 December 2026 (« ca n'est pas passé donc il y'a vraiment un problème sur les retraits »): each withdrawal
     * the provider does not send is told once, with its reason, after the money is back; one that leaves is not.
     */
    @Test void eachWithdrawalNotSentIsToldOnceWithItsReason() {
        Login person = login("+2376" + "7".repeat(8));
        String credit = Ledger.account(person.account.toString());
        Ledger.post(jdbc, gate, "topup:" + person.account, clock.instant(), List.of(new Ledger.Line("provider:fake", credit, 10_000)));
        List<String> told = new java.util.concurrent.CopyOnWriteArrayList<>();
        payments.onRefusedWithdrawal(code -> told.add(code + ":" + Ledger.balance(jdbc, gate, credit)));

        provider.refuseSend = true;
        provider.refusal = "ip_not_whitelisted";
        UUID key = UUID.randomUUID();
        assertEquals("failed", payments.withdrawTotal(person.token, client, key, "credit", 2_000, "cm.orange", "677777777").state());
        assertEquals("failed", payments.withdrawTotal(person.token, client, key, "credit", 2_000, "cm.orange", "677777777").state(), "the same request again");
        provider.refusal = null;
        silentCommits.set(1);
        payments.withdrawTotal(person.token, client, UUID.randomUUID(), "credit", 2_000, "cm.orange", "677777777");
        assertEquals(List.of("ip_not_whitelisted:10000", "unknown:10000"), told);

        // Accepted, then cancelled by the operator: told when the money comes back, once.
        provider.refuseSend = false;
        var later = payments.withdrawTotal(person.token, client, UUID.randomUUID(), "credit", 2_000, "cm.orange", "677777777");
        assertEquals(2, told.size());
        provider.settle(later.withdrawalId(), PaymentProvider.State.FAILED, null);
        assertEquals("failed", payments.readWithdrawal(person.token, client, later.withdrawalId()).state());
        assertEquals("failed", payments.readWithdrawal(person.token, client, later.withdrawalId()).state());
        assertEquals(List.of("ip_not_whitelisted:10000", "unknown:10000", "failed_later:10000"), told);
        var paid = payments.withdrawTotal(person.token, client, UUID.randomUUID(), "credit", 2_000, "cm.orange", "677777777");
        provider.settle(paid.withdrawalId(), PaymentProvider.State.SUCCEEDED, 1_800L);
        assertEquals("succeeded", payments.readWithdrawal(person.token, client, paid.withdrawalId()).state());
        assertEquals(3, told.size(), "a withdrawal that arrives is not a problem");
    }

    /**
     * Founder, 18 December 2026 (« Oublier les anciens refus »): the refusals from before the provider activated the withdrawals
     * no longer say « Retraits en maintenance », and the next withdrawal goes to the provider. A new refusal brings it back.
     */
    @Test void theRefusalsFromBeforeTheActivationAreForgotten() {
        Login person = login("+2376" + "7".repeat(8));
        String credit = Ledger.account(person.account.toString());
        Ledger.post(jdbc, gate, "topup:" + person.account, clock.instant(), List.of(new Ledger.Line("provider:fake", credit, 10_000)));
        provider.refuseSend = true;
        provider.refusal = "payout_not_enabled";
        assertSoon(() -> payments.withdrawTotal(person.token, client, UUID.randomUUID(), "credit", 2_000, "cm.orange", "677777777"));
        assertEquals("soon", payments.withdrawalOpening(person.token, client).state());
        int sent = provider.sent.size();

        clock.advance(60);
        payments.countRefusalsFrom(clock.instant());
        assertEquals("open", payments.withdrawalOpening(person.token, client).state(), "the old refusal is forgotten");
        provider.refuseSend = false;
        assertEquals("pending", payments.withdrawTotal(person.token, client, UUID.randomUUID(), "credit", 2_000, "cm.orange", "677777777").state(),
                "straight to the provider, without the ten-minute wait");
        assertEquals(sent + 1, provider.sent.size());

        provider.refuseSend = true;
        clock.advance(1);
        assertSoon(() -> payments.withdrawTotal(person.token, client, UUID.randomUUID(), "credit", 2_000, "cm.orange", "677777777"));
        assertEquals("soon", payments.withdrawalOpening(person.token, client).state(), "a new refusal brings it back");
        assertEquals(10_000 - 2_000, Ledger.balance(jdbc, gate, credit), "only the pending one has left the balance");
    }

    /**
     * Founder, 16 December 2026 (« oui affiche le »): while the provider has not activated the withdrawals, nothing leaves the
     * pocket and everybody is told; one request every ten minutes asks the provider again, and the first it takes opens them
     * for everybody, with nothing to press. Kept in the database: a restart changes nothing.
     */
    @Test void whileTheProviderHasNotActivatedTheWithdrawalsTheyAreSaidToOpenSoon() {
        Login person = login("+2376" + "7".repeat(8)), other = login("+2376" + "5".repeat(8));
        String credit = Ledger.account(person.account.toString()), earnings = Ledger.earnings(other.account.toString());
        Ledger.post(jdbc, gate, "topup:" + person.account, clock.instant(), List.of(new Ledger.Line("provider:fake", credit, 10_000)));
        Ledger.post(jdbc, gate, "gain:" + other.account, clock.instant(), List.of(new Ledger.Line("provider:fake", earnings, 10_000)));
        List<String> told = new java.util.concurrent.CopyOnWriteArrayList<>();
        payments.onRefusedWithdrawal(told::add);
        assertEquals("open", payments.withdrawalOpening(person.token, client).state(), "nobody has tried yet");

        provider.refuseSend = true;
        provider.refusal = "payout_not_enabled";
        UUID key = UUID.randomUUID();
        Runnable ask = () -> payments.withdrawTotal(person.token, client, key, "credit", 2_000, "cm.orange", "677777777");
        assertSoon(ask);
        assertEquals(10_000, Ledger.balance(jdbc, gate, credit), "all back");
        long lines = lines();
        assertSoon(ask);
        assertEquals("soon", payments.withdrawalOpening(other.token, client).state(), "told to everybody");
        clock.advance(PaymentService.NOT_OPEN_ASKED_AGAIN.toSeconds() - 1);
        assertSoon(() -> payments.withdrawTotal(other.token, client, UUID.randomUUID(), "earnings", 2_000, "cm.mtn", "655555555"));
        assertEquals(lines, lines(), "nothing moved for a request that would be refused");
        assertEquals(1, provider.sent.size());
        assertEquals(List.of("payout_not_enabled"), told);
        // What the person did wrong is still said first.
        assertEquals(PaymentException.Code.INSUFFICIENT_CREDIT, assertThrows(PaymentException.class,
                () -> payments.withdrawTotal(other.token, client, UUID.randomUUID(), "earnings", 50_000, "cm.mtn", "655555555")).code());
        assertEquals(PaymentException.Code.PHONE_NOT_ACCOUNT, assertThrows(PaymentException.class,
                () -> payments.withdrawTotal(other.token, client, UUID.randomUUID(), "earnings", 2_000, "cm.mtn", "677777777")).code());

        // Ten minutes later the provider is asked again, once.
        clock.advance(2);
        assertSoon(() -> payments.withdrawTotal(other.token, client, UUID.randomUUID(), "earnings", 2_000, "cm.mtn", "655555555"));
        assertEquals(2, provider.sent.size());
        assertEquals(10_000, Ledger.balance(jdbc, gate, earnings));
        assertSoon(() -> payments.withdrawTotal(person.token, client, UUID.randomUUID(), "credit", 2_000, "cm.orange", "677777777"));
        assertEquals(2, provider.sent.size());

        // Another refusal, or no answer at all, says nothing about it: still soon, and still one request every ten minutes.
        provider.refusal = "rate_limited";
        clock.advance(PaymentService.NOT_OPEN_ASKED_AGAIN.toSeconds());
        assertEquals("failed", payments.withdrawTotal(person.token, client, UUID.randomUUID(), "credit", 2_000, "cm.orange", "677777777").state());
        assertSoon(() -> payments.withdrawTotal(other.token, client, UUID.randomUUID(), "earnings", 2_000, "cm.mtn", "655555555"));
        provider.silent = true;
        clock.advance(PaymentService.NOT_OPEN_ASKED_AGAIN.toSeconds());
        var unknown = payments.withdrawTotal(person.token, client, UUID.randomUUID(), "credit", 2_000, "cm.orange", "677777777");
        assertEquals("pending", unknown.state(), "no answer: never given back before the provider says so");
        assertEquals("soon", payments.withdrawalOpening(other.token, client).state());
        assertSoon(() -> payments.withdrawTotal(other.token, client, UUID.randomUUID(), "earnings", 2_000, "cm.mtn", "655555555"));
        assertEquals(4, provider.sent.size());
        // The assistance read at the provider's that this one was paid: the withdrawals are open.
        jdbc.update("UPDATE withdrawal SET state='succeeded' WHERE id=?", unknown.withdrawalId().toString());
        assertEquals("open", payments.withdrawalOpening(other.token, client).state());
        jdbc.update("UPDATE withdrawal SET state='sent' WHERE id=?", unknown.withdrawalId().toString());
        assertEquals("soon", payments.withdrawalOpening(other.token, client).state());
        provider.silent = false;

        // Activated: the next one that goes to the provider opens them for everybody.
        provider.refuseSend = false;
        clock.advance(PaymentService.NOT_OPEN_ASKED_AGAIN.toSeconds());
        assertEquals("soon", payments.withdrawalOpening(person.token, client).state());
        assertEquals("pending", payments.withdrawTotal(person.token, client, UUID.randomUUID(), "credit", 2_000, "cm.orange", "677777777").state());
        assertEquals("open", payments.withdrawalOpening(other.token, client).state());
        clock.advance(1);
        assertEquals("pending", payments.withdrawTotal(other.token, client, UUID.randomUUID(), "earnings", 2_000, "cm.mtn", "655555555").state());
        var before = payments.withdrawTotal(person.token, client, key, "credit", 2_000, "cm.orange", "677777777");
        assertTrue(before.idempotentReplay());
        assertEquals("failed", before.state(), "the request refused before: said as it is, so that the next one is a new one");
        assertEquals(6, provider.sent.size(), "and never sent again");

        // Any other refusal is a failure of that withdrawal, not a closed door.
        provider.refuseSend = true;
        provider.refusal = "insufficient_balance";
        clock.advance(1);
        assertEquals("failed", payments.withdrawTotal(person.token, client, UUID.randomUUID(), "credit", 2_000, "cm.orange", "677777777").state());
        assertEquals("open", payments.withdrawalOpening(person.token, client).state());
        // A refusal that names every field is longer than what is kept: the money comes back all the same.
        long pocket = Ledger.balance(jdbc, gate, credit);
        provider.refusal = "invalid:amount+country+currency+customer+fee_charge_mode+recipient";
        clock.advance(1);
        assertEquals("failed", payments.withdrawTotal(person.token, client, UUID.randomUUID(), "credit", 2_000, "cm.orange", "677777777").state());
        assertEquals(pocket, Ledger.balance(jdbc, gate, credit));
        char[] nobody = "Z".repeat(43).toCharArray();
        assertThrows(com.waka.identity.session.SessionException.class, () -> payments.withdrawalOpening(nobody, client));
    }
    private void assertSoon(Runnable request) {
        assertEquals(PaymentException.Code.WITHDRAWALS_SOON, assertThrows(PaymentException.class, request::run).code());
    }
    private long lines() { return jdbc.queryForObject("SELECT COUNT(*) FROM ledger_entry WHERE gate_hash=?", Long.class, gate); }

    /** Founder, 15 December 2026: the fee is part of the sum withdrawn; the pocket loses that sum, not one franc more. */
    @Test void aWithdrawalTakesExactlyTheSumAskedFeeIncluded() {
        Login person = login("+2376" + "8".repeat(8));
        String credit = Ledger.account(person.account.toString());
        Ledger.post(jdbc, gate, "topup:" + person.account, clock.instant(), List.of(new Ledger.Line("provider:fake", credit, 2_000)));

        for (int wrong : new int[] { -2_000, 0, 200_001, Integer.MAX_VALUE }) {
            assertEquals(PaymentException.Code.INVALID_REQUEST, assertThrows(PaymentException.class, () -> payments.withdrawTotal(person.token, client,
                    UUID.randomUUID(), "credit", wrong, "cm.orange", "688888888")).code(), "" + wrong);
        }
        for (int small : new int[] { 1, 104, 499, 500, 1_999 }) {
            assertEquals(PaymentException.Code.WITHDRAWAL_TOO_SMALL, assertThrows(PaymentException.class, () -> payments.withdrawTotal(person.token, client,
                    UUID.randomUUID(), "credit", small, "cm.orange", "688888888")).code(), "" + small);
        }
        assertEquals(PaymentException.Code.INSUFFICIENT_CREDIT, assertThrows(PaymentException.class, () -> payments.withdrawTotal(person.token, client,
                UUID.randomUUID(), "credit", 2_001, "cm.orange", "688888888")).code());
        assertEquals(PaymentException.Code.PHONE_NOT_ACCOUNT, assertThrows(PaymentException.class, () -> payments.withdrawTotal(person.token, client,
                UUID.randomUUID(), "credit", 2_000, "cm.orange", "699999999")).code(), "never to somebody else's number");
        assertEquals(2_000, Ledger.balance(jdbc, gate, credit));
        assertTrue(provider.sent.isEmpty());

        // Refused by the operator: the whole sum comes back, fee included.
        provider.refuseSend = true;
        var refused = payments.withdrawTotal(person.token, client, UUID.randomUUID(), "credit", 2_000, "cm.orange", "688888888");
        assertEquals("failed", refused.state());
        assertEquals(2_000, Ledger.balance(jdbc, gate, credit));

        provider.refuseSend = false;
        UUID key = UUID.randomUUID();
        var done = payments.withdrawTotal(person.token, client, key, "credit", 2_000, "cm.orange", "688888888");
        assertEquals(1_672, done.amountXaf());
        assertEquals(328, done.feeXaf());
        assertEquals(1_672L, provider.sentXaf.get(done.withdrawalId().toString()), "what the operator is asked to send");
        assertEquals(0, Ledger.balance(jdbc, gate, credit), "the pocket is emptied to the franc");
        assertEquals(1_672, Ledger.balance(jdbc, gate, "payout:" + done.withdrawalId()));
        assertEquals(328, Ledger.balance(jdbc, gate, Ledger.REVENUE));
        // The same request again, even with another sum: the same withdrawal, nothing sent twice.
        assertEquals(done.withdrawalId(), payments.withdrawTotal(person.token, client, key, "credit", 5_000, "cm.orange", "688888888").withdrawalId());
        assertEquals(2, provider.sent.size());
    }

    /**
     * K104 (founder, 28 December 2026, « mettre le minimum de retrait »): 2 000 F until he changes it, then his figure at
     * once, for the newer apps and the older ones alike. A withdrawal already sent keeps its answer when the minimum rises.
     */
    @Test void theSmallestWithdrawalIsTheOneTheFounderSet() {
        Login person = login("+2376" + "8".repeat(8)), founder = login("+2376" + "5".repeat(8));
        String credit = Ledger.account(person.account.toString());
        Ledger.post(jdbc, gate, "topup:" + person.account, clock.instant(), List.of(new Ledger.Line("provider:fake", credit, 9_000)));
        assertEquals(2_000, payments.withdrawalMinimum(person.token, client).minimumXaf());

        minimum(founder, 600);
        assertEquals(600, payments.withdrawalMinimum(person.token, client).minimumXaf());
        assertTooSmall(() -> payments.withdrawTotal(person.token, client, UUID.randomUUID(), "credit", 599, "cm.orange", "688888888"));
        assertTooSmall(() -> payments.withdraw(person.token, client, UUID.randomUUID(), "credit", 599, "cm.orange", "688888888"));
        assertEquals(9_000, Ledger.balance(jdbc, gate, credit), "nothing left the pocket");
        UUID key = UUID.randomUUID();
        var small = payments.withdrawTotal(person.token, client, key, "credit", 600, "cm.orange", "688888888");
        assertEquals("pending", small.state());
        assertEquals(364, small.amountXaf(), "7 % of 364 = 25.5, up to 26, + 210 = 236");
        assertEquals(8_400, Ledger.balance(jdbc, gate, credit));

        minimum(founder, 5_000);
        assertTooSmall(() -> payments.withdrawTotal(person.token, client, UUID.randomUUID(), "credit", 4_999, "cm.orange", "688888888"));
        var again = payments.withdrawTotal(person.token, client, key, "credit", 600, "cm.orange", "688888888");
        assertTrue(again.idempotentReplay(), "the same request again: the withdrawal that left, never « too small »");
        assertEquals(small.withdrawalId(), again.withdrawalId());
        assertEquals("pending", payments.withdrawTotal(person.token, client, UUID.randomUUID(), "credit", 5_000, "cm.orange", "688888888").state());
        assertEquals(3_400, Ledger.balance(jdbc, gate, credit));
        assertEquals(2, provider.sent.size());

        // The database itself refuses what he may not set, and nobody reads the minimum without a session.
        for (int wrong : new int[] { 0, 400, 550, 10_100 }) {
            assertThrows(org.springframework.dao.DataAccessException.class, () -> minimum(founder, wrong), "" + wrong);
        }
        assertEquals(5_000, payments.withdrawalMinimum(person.token, client).minimumXaf());
        char[] nobody = "Z".repeat(43).toCharArray();
        assertThrows(com.waka.identity.session.SessionException.class, () -> payments.withdrawalMinimum(nobody, client));
    }
    private void minimum(Login founder, int xaf) {
        jdbc.update("INSERT INTO platform_setting (gate_hash,name,int_value,updated_at,updated_by) VALUES (?,?,?,UTC_TIMESTAMP(6),?) ON DUPLICATE KEY UPDATE int_value=?",
                gate, WithdrawalMinimum.SETTING, xaf, founder.account.toString(), xaf);
    }
    private static void assertTooSmall(Runnable request) {
        assertEquals(PaymentException.Code.WITHDRAWAL_TOO_SMALL, assertThrows(PaymentException.class, request::run).code());
    }

    /**
     * K108 (founder, 30 December 2026, « Les retraits seulement »): once other rates are applied, the next withdrawal costs what they
     * say; one already asked keeps its fee; and nobody pays more than the fee they have read.
     */
    @Test void aWithdrawalFollowsTheRatesAppliedAndNeverCostsMoreThanTheFeeRead() {
        Login person = login("+2376" + "8".repeat(8));
        String credit = Ledger.account(person.account.toString());
        Ledger.post(jdbc, gate, "topup:" + person.account, clock.instant(), List.of(new Ledger.Line("provider:fake", credit, 20_000)));
        var fees = payments.withdrawalFees(person.token, client).pockets();
        assertEquals(java.util.Map.of("cm.mtn", new ProviderRates.Price(70, 210), "cm.orange", new ProviderRates.Price(70, 210)), fees.get("credit"));
        assertEquals(new ProviderRates.Price(37, 100), fees.get("earnings").get("cm.orange"));
        UUID first = UUID.randomUUID();
        var before = payments.withdrawTotal(person.token, client, first, "credit", 2_000, "cm.orange", "688888888", 328);
        assertEquals(328, before.feeXaf());

        RatesInForce.apply(jdbc, gate, "fake", ProviderRates.parse("3000+100>2000 3000+100>2000 2700+100 3700+200"), null, clock.instant(), person.account.toString());
        var now = payments.withdrawalFees(person.token, client).pockets();
        assertEquals(new ProviderRates.Price(70, 210), now.get("credit").get("cm.mtn"), "the other operator did not move");
        assertEquals(new ProviderRates.Price(47, 200), now.get("earnings").get("cm.orange"));
        assertEquals(new ProviderRates.Price(80, 320), now.get("credit").get("cm.orange"));

        // The page was opened before the change: nothing leaves, the person reads the new fee first.
        long pocket = Ledger.balance(jdbc, gate, credit);
        assertEquals(PaymentException.Code.WITHDRAWAL_FEE_CHANGED, assertThrows(PaymentException.class, () -> payments.withdrawTotal(person.token, client,
                UUID.randomUUID(), "credit", 2_000, "cm.orange", "688888888", 328)).code());
        assertEquals(pocket, Ledger.balance(jdbc, gate, credit));
        // The one asked before keeps its answer, whatever the rates are now.
        assertEquals(before.withdrawalId(), payments.withdrawTotal(person.token, client, first, "credit", 2_000, "cm.orange", "688888888", 328).withdrawalId());
        var dearer = payments.withdrawTotal(person.token, client, UUID.randomUUID(), "credit", 2_000, "cm.orange", "688888888", 445);
        assertEquals(List.of(1_555, 445), List.of(dearer.amountXaf(), dearer.feeXaf()), "8 % of 1 555 = 124.4, up to 125, + 320");
        assertEquals(258L, jdbc.queryForObject("SELECT expected_provider_cost_xaf FROM withdrawal WHERE gate_hash=? AND id=?", Long.class, gate, dearer.withdrawalId().toString()),
                "3.7 % of 1 555 = 57.5, up to 58, + 200");
        // A copy of the app that says nothing of the fee can only show those of 30 December: a dearer withdrawal does not leave without a word.
        pocket = Ledger.balance(jdbc, gate, credit);
        for (Runnable old : List.<Runnable>of(() -> payments.withdrawTotal(person.token, client, UUID.randomUUID(), "credit", 2_000, "cm.orange", "688888888"),
                () -> payments.withdraw(person.token, client, UUID.randomUUID(), "credit", 2_000, "cm.orange", "688888888"))) {
            assertEquals(PaymentException.Code.WITHDRAWAL_FEE_CHANGED, assertThrows(PaymentException.class, old::run).code());
        }
        assertEquals(pocket, Ledger.balance(jdbc, gate, credit));
        assertEquals(328, payments.withdrawTotal(person.token, client, UUID.randomUUID(), "credit", 2_000, "cm.mtn", "688888888").feeXaf(), "the operator that did not move");
        // One that read a higher fee: the server's.
        assertEquals(445, payments.withdrawTotal(person.token, client, UUID.randomUUID(), "credit", 2_000, "cm.orange", "688888888", 900).feeXaf());
        char[] nobody = "Z".repeat(43).toCharArray();
        assertThrows(com.waka.identity.session.SessionException.class, () -> payments.withdrawalFees(nobody, client));

        // A fixed part so high that the smallest sum would bring nothing: nothing leaves, whatever the minimum says.
        minimum(person, 500);
        RatesInForce.apply(jdbc, gate, "fake", ProviderRates.parse("3000+100>2000 3000+100>2000 2700+100 3700+900"), null, clock.instant(), person.account.toString());
        assertTooSmall(() -> payments.withdrawTotal(person.token, client, UUID.randomUUID(), "credit", 1_000, "cm.orange", "688888888", 5_000));
        assertTooSmall(() -> payments.withdrawTotal(person.token, client, UUID.randomUUID(), "credit", 500, "cm.orange", "688888888", 5_000));
    }

    /** Six withdrawals of the whole pocket at the same moment: one leaves, the pocket never goes below zero. */
    @Test void aPocketWithdrawnFromSeveralPhonesAtOnceIsEmptiedOnce() throws Exception {
        Login person = login("+2376" + "3".repeat(8));
        String credit = Ledger.account(person.account.toString());
        Ledger.post(jdbc, gate, "topup:" + person.account, clock.instant(), List.of(new Ledger.Line("provider:fake", credit, 3_000)));
        var pool = Executors.newFixedThreadPool(6);
        int done = 0;
        try {
            var start = new CountDownLatch(1);
            var futures = new ArrayList<Future<Boolean>>();
            for (int i = 0; i < 6; i++) {
                futures.add(pool.submit(() -> {
                    start.await();
                    try {
                        payments.withdrawTotal(person.token, client, UUID.randomUUID(), "credit", 3_000, "cm.mtn", "633333333");
                        return true;
                    } catch (PaymentException refused) {
                        assertEquals(PaymentException.Code.INSUFFICIENT_CREDIT, refused.code());
                        return false;
                    }
                }));
            }
            start.countDown();
            for (var future : futures) if (future.get(30, TimeUnit.SECONDS)) done++;
        } finally {
            pool.shutdownNow();
        }
        assertEquals(1, done);
        assertEquals(1, provider.sent.size());
        assertEquals(0, Ledger.balance(jdbc, gate, credit));
    }

    private List<String> reference(UUID payment) {
        return jdbc.queryForObject("SELECT provider,provider_reference FROM payment WHERE gate_hash=? AND id=?",
                (rs, n) -> java.util.Arrays.asList(rs.getString(1), rs.getString(2)), gate, payment.toString());
    }

    /** Until the confirmation holds the payment's row. */
    private void awaitLocked(String id) {
        var look = new JdbcTemplate(jdbc.getDataSource());
        for (int i = 0; i < 400; i++) {
            boolean locked;
            try (var connection = look.getDataSource().getConnection(); var statement = connection.prepareStatement(
                    "SELECT id FROM payment WHERE gate_hash=? AND id=? FOR UPDATE NOWAIT")) {
                statement.setString(1, gate); statement.setString(2, id);
                statement.executeQuery().close();
                locked = false;
            } catch (java.sql.SQLException busy) {
                locked = busy.getErrorCode() == 3572;
            }
            if (locked) return;
            try { Thread.sleep(10); } catch (InterruptedException e) { Thread.currentThread().interrupt(); break; }
        }
        fail("the confirmation never started");
    }

    /** Review of 5 December 2026: a phone sending the same request several times at once gets its one payment back each time. */
    @Test void theSameKeySentSeveralTimesAtOnceGetsItsOwnPaymentBack() throws Exception {
        Login driver = login("+2376" + "5".repeat(8));
        UUID period = period(driver);
        Ledger.post(jdbc, gate, "topup:" + driver.account, clock.instant(),
                List.of(new Ledger.Line("provider:fake", Ledger.account(driver.account.toString()), 5_000)));
        UUID key = UUID.randomUUID();
        var pool = Executors.newFixedThreadPool(6);
        var ids = new ArrayList<UUID>();
        try {
            var start = new CountDownLatch(1);
            var futures = new ArrayList<Future<UUID>>();
            for (int i = 0; i < 6; i++) {
                futures.add(pool.submit(() -> {
                    start.await();
                    // Paid with credit, the payment succeeds at once: a late copy must not be told the service is already paid.
                    return payments.pay(driver.token, client, key, "subscription", period, "credit", null, null).paymentId();
                }));
            }
            start.countDown();
            for (var future : futures) ids.add(future.get(30, TimeUnit.SECONDS));
        } finally {
            pool.shutdownNow();
        }
        assertEquals(1, ids.stream().distinct().count(), "every copy returns the same payment");
        assertEquals(1, count(period));
        assertEquals(2_000, payments.wallet(driver.token, client).creditXaf(), "the credit is taken once");
    }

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
        try (SessionGrant grant = sessions.open(proof, client, phone)) { return new Login(grant.token(), grant.accountId()); }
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
        Runnable afterCollect;
        boolean refuseSend, silent;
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
        @Override public Started send(String reference, long amountXaf, String channel, String phone, String description) throws ProviderUnavailable {
            sent.add(reference);
            sentXaf.put(reference, amountXaf);
            if (silent) throw new ProviderUnavailable("silent");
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
