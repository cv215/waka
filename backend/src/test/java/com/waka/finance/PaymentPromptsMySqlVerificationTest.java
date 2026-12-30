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
import java.util.concurrent.CopyOnWriteArrayList;
import java.util.concurrent.CountDownLatch;
import java.util.concurrent.Executors;
import java.util.concurrent.Future;
import java.util.concurrent.TimeUnit;
import java.util.concurrent.atomic.AtomicInteger;
import java.util.concurrent.atomic.AtomicReference;
import java.util.function.LongSupplier;
import org.junit.jupiter.api.AfterEach;
import org.junit.jupiter.api.BeforeEach;
import org.junit.jupiter.api.Test;
import org.junit.jupiter.api.condition.EnabledIfEnvironmentVariable;
import org.springframework.jdbc.core.JdbcTemplate;
import org.springframework.jdbc.datasource.DataSourceTransactionManager;
import org.springframework.jdbc.datasource.DriverManagerDataSource;

import static org.junit.jupiter.api.Assertions.*;

/**
 * Audit of 21 December 2026 (K75), on the real MySQL. Finding 1: anybody with an account could make any phone ring with
 * Mobile Money requests, without end. Finding 6: fifty payments that never end were read again for ever, and the others
 * never. Nothing here changes a state or a franc: a refusal writes nothing, and the follow-up only reads the provider.
 */
@EnabledIfEnvironmentVariable(named = "WAKA_VERIFY_MYSQL", matches = "true")
class PaymentPromptsMySqlVerificationTest {
    private record Login(char[] token, UUID account, String client) { }
    private JdbcTemplate jdbc;
    private byte[][] keys;
    private MutableClock clock;
    private CapturingGateway gateway;
    private PersistentOtpService otp;
    private PersistentSessionService sessions;
    private PaymentService payments;
    private FakeProvider provider;
    private DataSourceTransactionManager manager;
    private OtpCrypto otpCrypto;
    private String gate, otpGate;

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
        keys = new byte[5][32];
        for (byte[] key : keys) random.nextBytes(key);
        otpCrypto = new OtpCrypto(keys[0], keys[1], random);
        clock = new MutableClock(); gateway = new CapturingGateway();
        otp = new PersistentOtpService(jdbc, manager, otpCrypto, new OtpPolicy(100), gateway, clock);
        sessions = server();
        gate = sessions.identityGateHash();
        provider = new FakeProvider();
        payments = paymentsOf(sessions);
    }

    /** A server of its own on the same database and with the same keys: its queue in memory protects nobody else. */
    private PersistentSessionService server() {
        return new PersistentSessionService(jdbc, manager, new PersistedOtpProofVerifier(jdbc, otpCrypto, clock),
                new SessionCrypto(keys[2], new SecureRandom()), new SessionPolicy(Duration.ofDays(30), Duration.ofDays(20)), clock);
    }
    private PaymentService paymentsOf(PersistentSessionService server) {
        return new PaymentService(server, jdbc, manager, provider, crypto(), clock);
    }
    private ProfileCrypto crypto() { return new ProfileCrypto(keys[3], keys[4], "cle-locale", new SecureRandom()); }

    @AfterEach void cleanOnlyRandomNamespacesAndRespectForeignKeys() {
        try {
            if (jdbc != null && gate != null) {
                for (String table : List.of("payment_prompt", "payment_follow_up", "ledger_entry", "withdrawal", "payment",
                        "subscription_period", "subscription_policy", "driver_trial", "identity_session", "identity_account", "identity_session_gate")) {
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

    // ---- A. How many requests ----

    /** Six in ten minutes for an account, refused ones included, on any numbers; its credit and its replays stay open. */
    @Test void anAccountAsksMobileMoneySixTimesInTenMinutes() {
        Login paul = login(1);
        credit(paul, 5_000);
        provider.refuseCollect = true; // each one is refused at once: they count all the same
        UUID firstKey = UUID.randomUUID();
        for (int i = 0; i < 6; i++) {
            assertEquals("failed", topup(paul, i == 0 ? firstKey : UUID.randomUUID(), number(i % 2)).state());
            clock.advance(30);
        }
        assertEquals(6, asked());

        assertEquals(600 - 180, refused(() -> topup(paul, UUID.randomUUID(), number(2))), "until the first of the six is ten minutes old");
        assertEquals(6, rows("payment"), "nothing is written");
        assertEquals(6, asked());
        assertEquals(6, provider.collected.size(), "and nobody's phone rings");

        // The same key again is the same payment, never refused and never counted; the credit asks nobody.
        var replay = topup(paul, firstKey, number(0));
        assertTrue(replay.idempotentReplay());
        assertEquals(6, asked());
        assertTrue(pay(payments, paul, UUID.randomUUID(), "subscription", period(paul), "credit", null, null, null).applied());
        assertEquals(6, asked(), "a payment with the credit is not a request");
        assertEquals(600 - 180, refused(() -> pay(payments, paul, UUID.randomUUID(), "subscription", period(paul), "cm.orange", number(3), null, null)),
                "a service counts like a top-up");

        // Exactly what was announced, and one place only.
        clock.advance(600 - 180 - 1);
        assertEquals(1, refused(() -> topup(paul, UUID.randomUUID(), number(2))));
        clock.advance(1);
        assertEquals("failed", topup(paul, UUID.randomUUID(), number(2)).state());
        assertEquals(30, refused(() -> topup(paul, UUID.randomUUID(), number(2))));
        // Somebody else is not concerned.
        Login amina = login(2);
        assertEquals("failed", topup(amina, UUID.randomUUID(), number(4)).state());
    }

    @Test void anAccountAsksThirtyTimesInADay() {
        Login paul = login(1);
        provider.refuseCollect = true;
        for (int wave = 0; wave < 5; wave++) {
            for (int i = 0; i < 6; i++) topup(paul, UUID.randomUUID(), number(i));
            clock.advance(600);
        }
        assertEquals(30, asked());
        assertEquals(86_400 - 5 * 600, refused(() -> topup(paul, UUID.randomUUID(), number(9))));
        clock.advance(86_400 - 5 * 600);
        for (int i = 0; i < 6; i++) topup(paul, UUID.randomUUID(), number(9 + i));
        assertEquals(36, provider.collected.size());
        assertEquals(600, refused(() -> topup(paul, UUID.randomUUID(), number(20))));
    }

    /** Three top-ups waiting at the same time; one that ends frees its place, and one stuck for a day blocks nobody. */
    @Test void threeTopUpsWaitAtMost() {
        Login paul = login(1);
        var first = topup(paul, UUID.randomUUID(), number(0));
        clock.advance(100);
        topup(paul, UUID.randomUUID(), number(0));
        topup(paul, UUID.randomUUID(), number(1));
        assertEquals(15 * 60 - 100, refused(() -> topup(paul, UUID.randomUUID(), number(1))), "the time a payment is normally waited for");
        assertEquals(3, provider.collected.size());
        assertEquals("pending", pay(payments, paul, UUID.randomUUID(), "subscription", period(paul), "cm.mtn", number(1), null, null).state(),
                "a service is not a top-up");
        clock.advance(3_600);
        assertEquals(60, refused(() -> topup(paul, UUID.randomUUID(), number(1))), "still waiting: the follow-up looks again within a minute");

        provider.settle(first.paymentId(), PaymentProvider.State.FAILED, null);
        assertEquals("failed", payments.read(paul.token, paul.client, first.paymentId()).state());
        assertEquals("pending", topup(paul, UUID.randomUUID(), number(1)).state());
        assertEquals(60, refused(() -> topup(paul, UUID.randomUUID(), number(1))));
        // Never answered by the provider: a day later they no longer hold the place, and nobody ended them.
        clock.advance(86_400);
        assertEquals("pending", topup(paul, UUID.randomUUID(), number(1)).state());
        assertEquals(4, jdbc.queryForObject("SELECT COUNT(*) FROM payment WHERE gate_hash=? AND purpose='topup' AND state='pending'", Integer.class, gate));
    }

    /** A phone rings five times in ten minutes and twenty times in a day, whoever asks and however the number is written. */
    @Test void aNumberIsAskedFiveTimesInTenMinutesAndTwentyADayWhoeverAsks() {
        Login[] people = new Login[6];
        for (int i = 0; i < people.length; i++) people[i] = login(i + 1);
        provider.refuseCollect = true;
        String[] written = { "670000001", "+237670000001", "00237 6 70 00 00 01", "+237 670-000-001", "(670) 000 001" };
        for (int i = 0; i < 5; i++) topup(people[i], UUID.randomUUID(), written[i]);
        assertEquals(600, refused(() -> topup(people[5], UUID.randomUUID(), "670000001")), "even for who never asked for anything");
        assertEquals(600, refused(() -> topup(people[0], UUID.randomUUID(), "670000001")), "the same words for everybody");
        assertEquals(5, provider.collected.size());
        assertEquals(5, rows("payment"));

        // Kept as a fingerprint made with the server's key, the same for every account.
        assertEquals(5, jdbc.queryForObject("SELECT COUNT(*) FROM payment_prompt WHERE gate_hash=? AND phone_mac=?", Integer.class, gate,
                crypto().requestMac(gate, PaymentPrompts.PHONE, "+237670000001")));
        String otherKey = new ProfileCrypto(keys[1], keys[0], "autre-cle", new SecureRandom()).requestMac(gate, PaymentPrompts.PHONE, "+237670000001");
        assertEquals(0, jdbc.queryForObject("SELECT COUNT(*) FROM payment_prompt WHERE gate_hash=? AND phone_mac=?", Integer.class, gate, otherKey));
        topup(people[5], UUID.randomUUID(), "670000002"); // another number is asked normally

        for (int wave = 1; wave < 4; wave++) {
            clock.advance(600);
            for (int i = 0; i < 5; i++) topup(people[i], UUID.randomUUID(), "670000001");
        }
        clock.advance(600);
        assertEquals(86_400 - 4 * 600, refused(() -> topup(people[5], UUID.randomUUID(), "670000001")));
        clock.advance(86_400 - 4 * 600);
        assertEquals("failed", topup(people[5], UUID.randomUUID(), "670000001").state());
    }

    /** « Payer autrement » (K73): its three requests fit, and past the account's six the payment already there stays. */
    @Test void payingAnotherWayStaysInsideTheLimits() {
        Login paul = login(1);
        UUID period = period(paul);
        PaymentService.PaymentView last = null;
        for (int i = 0; i < 3; i++) {
            last = pay(payments, paul, UUID.randomUUID(), "subscription", period, "cm.mtn", number(i), null, last == null ? null : last.paymentId());
            assertFalse(last.idempotentReplay());
            clock.advance(20);
        }
        assertEquals(3, asked());
        // The fourth gets the newest back (K73): nobody is asked, nothing is counted.
        assertEquals(last.paymentId(), pay(payments, paul, UUID.randomUUID(), "subscription", period, "cm.orange", number(3), null, last.paymentId()).paymentId());
        assertEquals(3, asked());

        UUID other = period(paul), third = period(paul);
        var fourth = pay(payments, paul, UUID.randomUUID(), "subscription", other, "cm.mtn", number(4), null, null);
        assertFalse(pay(payments, paul, UUID.randomUUID(), "subscription", other, "cm.mtn", number(5), null, fourth.paymentId()).idempotentReplay());
        var sixth = pay(payments, paul, UUID.randomUUID(), "subscription", third, "cm.mtn", number(6), null, null);
        assertEquals(6, asked());
        assertEquals(600 - 60, refused(() -> pay(payments, paul, UUID.randomUUID(), "subscription", third, "cm.orange", number(7), null, sixth.paymentId())));
        assertEquals("pending", state(sixth.paymentId()), "the payment he wanted to give up is still there");
        var again = pay(payments, paul, UUID.randomUUID(), "subscription", third, "cm.orange", number(7), null, null);
        assertEquals(sixth.paymentId(), again.paymentId(), "and comes back to who asks for it (B1), even past the limit");
        assertEquals(6, provider.collected.size());
        assertEquals(6, asked());
    }

    /** The network's limit comes last: never asked for a replay, a payment with the credit or a request already refused. */
    @Test void theNetworkIsAskedLastAndItsRefusalWritesNothing() {
        Login paul = login(1);
        credit(paul, 5_000);
        var times = new AtomicInteger();
        LongSupplier open = () -> { times.incrementAndGet(); return 0; }, closed = () -> { times.incrementAndGet(); return 77; };
        UUID key = UUID.randomUUID();
        assertEquals("pending", payments.pay(paul.token, paul.client, key, "topup", null, "cm.mtn", number(0), 500, null, open).state());
        assertEquals(1, times.get());
        assertTrue(payments.pay(paul.token, paul.client, key, "topup", null, "cm.mtn", number(0), 500, null, closed).idempotentReplay());
        assertTrue(payments.pay(paul.token, paul.client, UUID.randomUUID(), "subscription", period(paul), "credit", null, null, null, closed).applied());
        assertEquals(1, times.get());
        assertEquals(77, refused(() -> payments.pay(paul.token, paul.client, UUID.randomUUID(), "topup", null, "cm.mtn", number(0), 500, null, closed)));
        assertEquals(2, times.get());
        assertEquals(2, rows("payment"));
        assertEquals(1, asked());
        assertEquals(1, provider.collected.size());

        topup(paul, UUID.randomUUID(), number(1));
        topup(paul, UUID.randomUUID(), number(1));
        assertEquals(900, refused(() -> payments.pay(paul.token, paul.client, UUID.randomUUID(), "topup", null, "cm.mtn", number(1), 500, null, closed)));
        assertEquals(2, times.get(), "three top-ups wait already: the network is not counted for it");
    }

    /** Ten services paid at the same moment by one account with three requests behind it: three more leave, not one over. */
    @Test void requestsOfOneAccountAtTheSameMomentNeverPassTheLimitTogether() throws Exception {
        Login paul = login(1);
        for (int i = 0; i < 3; i++) pay(payments, paul, UUID.randomUUID(), "subscription", period(paul), "cm.mtn", number(i), null, null);
        var second = paymentsOf(server());
        var calls = new ArrayList<Callable<Boolean>>();
        for (int i = 0; i < 10; i++) {
            UUID period = period(paul);
            String phone = number(10 + i);
            var here = i % 2 == 0 ? payments : second;
            calls.add(() -> passes(() -> pay(here, paul, UUID.randomUUID(), "subscription", period, "cm.mtn", phone, null, null)));
        }
        assertEquals(3, together(calls));
        assertEquals(6, asked());
        assertEquals(6, rows("payment"));
        assertEquals(6, provider.collected.size());
    }

    /** Eight accounts on two servers ask the same number at the same moment: it rings five times. */
    @Test void requestsOfSeveralAccountsForOneNumberNeverPassTheLimitTogether() throws Exception {
        var second = paymentsOf(server());
        var calls = new ArrayList<Callable<Boolean>>();
        for (int i = 0; i < 8; i++) {
            Login person = login(i + 1);
            var here = i % 2 == 0 ? payments : second;
            calls.add(() -> passes(() -> pay(here, person, UUID.randomUUID(), "topup", null, "cm.mtn", "670000001", 500, null)));
        }
        assertEquals(5, together(calls));
        assertEquals(5, asked());
        assertEquals(5, rows("payment"));
        assertEquals(5, provider.collected.size());
    }

    /** One key sent six times at once on the last place: one payment, one request, and each copy gets it back. */
    @Test void theSameKeyAtTheSameMomentTakesOnePlace() throws Exception {
        Login paul = login(1);
        for (int i = 0; i < 5; i++) pay(payments, paul, UUID.randomUUID(), "subscription", period(paul), "cm.mtn", number(i), null, null);
        UUID key = UUID.randomUUID(), period = period(paul);
        Set<UUID> ids = ConcurrentHashMap.newKeySet();
        var calls = new ArrayList<Callable<Boolean>>();
        for (int i = 0; i < 6; i++) {
            calls.add(() -> passes(() -> ids.add(pay(payments, paul, key, "subscription", period, "cm.mtn", number(5), null, null).paymentId())));
        }
        assertEquals(6, together(calls));
        assertEquals(1, ids.size());
        assertEquals(6, asked());
        assertEquals(6, provider.collected.size());
    }

    /** What was counted is erased after 48 hours, a bounded number at a time; the payments themselves stay. */
    @Test void whatWasCountedIsErasedAfterTwoDays() {
        Login paul = login(1);
        for (int i = 0; i < 3; i++) topup(paul, UUID.randomUUID(), number(0));
        clock.advance(61);
        payments.refreshPending(50);
        assertEquals(3, rows("payment_follow_up"));
        clock.advance(48 * 3_600 - 61);
        assertEquals(0, payments.sweep(100));
        assertEquals(3, asked(), "48 hours old, not more");
        topup(paul, UUID.randomUUID(), number(1));
        clock.advance(1);
        assertEquals(2, payments.sweep(2));
        assertEquals(2, asked());
        assertEquals(1, payments.sweep(100));
        assertEquals(1, asked(), "the one of a moment ago");
        assertEquals(3, rows("payment_follow_up"), "looked at less than 48 hours ago");
        clock.advance(120);
        assertEquals(3, payments.sweep(100));
        assertEquals(0, rows("payment_follow_up"));
        assertEquals(0, payments.sweep(100));
        assertEquals(4, rows("payment"));
    }

    // ---- B. The follow-up ----

    /** Fifty payments that never end, older than another one: it is read at the second round, not never. */
    @Test void fiftyStuckPaymentsNeverKeepTheOthersWaiting() {
        Login paul = login(1);
        var stuck = new ArrayList<UUID>();
        for (int i = 0; i < 50; i++) stuck.add(written("payment", paul, clock.instant().minusSeconds(7_200 - i)));
        UUID good = written("payment", paul, clock.instant().minusSeconds(600));
        provider.settle(good, PaymentProvider.State.SUCCEEDED, 500L);
        payments.refreshPending(50);
        assertEquals(stuck, provider.looked, "never looked at yet: the oldest first");
        provider.looked.clear();
        clock.advance(30);
        assertEquals(new PaymentService.FollowUp(0, null), payments.refreshPending(50));
        assertEquals(good, provider.looked.getFirst());
        assertEquals("succeeded", state(good));
        assertEquals(500, payments.wallet(paul.token, paul.client).creditXaf());
        assertEquals(stuck.subList(0, 49), provider.looked.subList(1, 50), "then the least recently looked at");
        provider.looked.clear();
        clock.advance(30);
        payments.refreshPending(50);
        assertEquals(stuck.get(49), provider.looked.getFirst());
        // Nobody ended them, no money moved for them.
        assertEquals(50, jdbc.queryForObject("SELECT COUNT(*) FROM payment WHERE gate_hash=? AND state='pending' AND settled_at IS NULL", Integer.class, gate));
        assertEquals(0, jdbc.queryForObject("SELECT COUNT(*) FROM ledger_entry WHERE gate_hash=? AND journal NOT LIKE ?", Integer.class, gate, "%" + good));
    }

    @Test void fiftyStuckWithdrawalsNeverKeepTheOthersWaiting() {
        Login paul = login(1);
        var stuck = new ArrayList<UUID>();
        for (int i = 0; i < 50; i++) stuck.add(written("withdrawal", paul, clock.instant().minusSeconds(7_200 - i)));
        UUID other = written("withdrawal", paul, clock.instant().minusSeconds(600));
        payments.refreshPending(50);
        assertEquals(stuck, provider.looked);
        provider.looked.clear();
        clock.advance(30);
        payments.refreshPending(50);
        assertEquals(other, provider.looked.getFirst());
        assertEquals(stuck.subList(0, 49), provider.looked.subList(1, 50));
        assertEquals(51, jdbc.queryForObject("SELECT COUNT(*) FROM withdrawal WHERE gate_hash=? AND state='sent'", Integer.class, gate));
        assertEquals(0, rows("ledger_entry"));
    }

    /** Waiting for more than a day: read once an hour, still settled the day the provider answers. */
    @Test void whatHasWaitedForADayIsReadOnceAnHour() {
        Login paul = login(1);
        UUID late = topup(paul, UUID.randomUUID(), number(0)).paymentId();
        UUID sent = written("withdrawal", paul, clock.instant());
        clock.advance(24 * 3_600 - 30);
        for (int round = 1; round <= 2; round++) {
            payments.refreshPending(50);
            assertEquals(2 * round, provider.looked.size(), "less than a day: at each round");
            clock.advance(15);
        }
        provider.looked.clear();
        for (int minute = 0; minute < 59; minute++) {
            payments.refreshPending(50);
            clock.advance(60);
        }
        assertEquals(List.of(), provider.looked, "less than an hour since the last time");
        clock.advance(60);
        payments.refreshPending(50);
        assertEquals(List.of(late, sent), provider.looked);
        payments.refreshPending(50);
        assertEquals(2, provider.looked.size());
        assertEquals("pending", state(late), "never ended by the server");

        // The payer himself is not held to the hour.
        assertEquals("pending", payments.read(paul.token, paul.client, late).state());
        assertEquals(3, provider.looked.size());
        provider.settle(late, PaymentProvider.State.SUCCEEDED, 500L);
        clock.advance(3_600);
        payments.refreshPending(50);
        assertEquals("succeeded", state(late));
        assertEquals(500, payments.wallet(paul.token, paul.client).creditXaf());
    }

    /** One that cannot even be read goes behind the others like the rest. */
    @Test void onePaymentThatCannotBeReadGoesToTheBackOfTheLine() {
        Login paul = login(1);
        UUID broken = topup(paul, UUID.randomUUID(), number(0)).paymentId();
        clock.advance(1);
        UUID good = topup(paul, UUID.randomUUID(), number(0)).paymentId();
        provider.unreadable.add(broken);
        provider.settle(good, PaymentProvider.State.SUCCEEDED, 500L);
        clock.advance(61);
        assertEquals(new PaymentService.FollowUp(1, "IllegalArgumentException"), payments.refreshPending(1));
        clock.advance(30);
        assertEquals(new PaymentService.FollowUp(0, null), payments.refreshPending(1));
        assertEquals("succeeded", state(good));
        assertEquals("pending", state(broken));
    }

    // ---- Helpers ----

    private PaymentService.PaymentView topup(Login person, UUID key, String phone) {
        return pay(payments, person, key, "topup", null, "cm.mtn", phone, 500, null);
    }
    private static PaymentService.PaymentView pay(PaymentService server, Login person, UUID key, String purpose, UUID target, String method, String phone,
            Integer amount, UUID replaces) {
        return server.pay(person.token, person.client, key, purpose, target, method, phone, amount, replaces, () -> 0);
    }
    /** The seconds to wait of a request refused for being one too many. */
    private static long refused(Runnable request) {
        var refusal = assertThrows(PaymentException.class, request::run);
        assertEquals(PaymentException.Code.TOO_MANY_PAYMENT_REQUESTS, refusal.code());
        return refusal.retryAfterSeconds();
    }
    private static boolean passes(Runnable request) {
        try { request.run(); return true; }
        catch (PaymentException refusal) {
            assertEquals(PaymentException.Code.TOO_MANY_PAYMENT_REQUESTS, refusal.code());
            assertTrue(refusal.retryAfterSeconds() >= 1);
            return false;
        }
    }
    /** How many of the calls, started together, passed. */
    private static int together(List<Callable<Boolean>> calls) throws Exception {
        var pool = Executors.newFixedThreadPool(calls.size());
        try {
            var start = new CountDownLatch(1);
            var futures = new ArrayList<Future<Boolean>>();
            for (var call : calls) futures.add(pool.submit(() -> { start.await(); return call.call(); }));
            start.countDown();
            int passed = 0;
            for (var future : futures) if (future.get(60, TimeUnit.SECONDS)) passed++;
            return passed;
        } finally {
            pool.shutdownNow();
        }
    }
    private static String number(int i) { return "6700001" + (i < 10 ? "0" : "") + i; }
    private int asked() { return rows("payment_prompt"); }
    private int rows(String table) { return jdbc.queryForObject("SELECT COUNT(*) FROM " + table + " WHERE gate_hash=?", Integer.class, gate); }
    private String state(UUID payment) {
        return jdbc.queryForObject("SELECT state FROM payment WHERE gate_hash=? AND id=?", String.class, gate, payment.toString());
    }
    private void credit(Login person, long amount) {
        Ledger.post(jdbc, gate, "topup:" + person.account, clock.instant(), List.of(new Ledger.Line("provider:fake", Ledger.account(person.account.toString()), amount)));
    }
    private UUID period(Login driver) {
        UUID id = UUID.randomUUID();
        com.waka.controls.SubscriptionOn.since(jdbc, gate, clock.instant());
        jdbc.update("INSERT INTO subscription_period (gate_hash,id,account_id,state,price_xaf,request_mac,created_at) VALUES (?,?,?,?,?,?,?)",
                gate, id.toString(), driver.account.toString(), "awaiting_payment", 3_000, mac(), LocalDateTime.ofInstant(clock.instant(), ZoneOffset.UTC));
        return id;
    }
    /** A top-up or a withdrawal left waiting at the provider since {@code at}, written straight into the table. */
    private UUID written(String table, Login person, Instant at) {
        UUID id = UUID.randomUUID();
        var since = LocalDateTime.ofInstant(at, ZoneOffset.UTC);
        if ("payment".equals(table)) {
            jdbc.update("INSERT INTO payment (gate_hash,id,account_id,purpose,method,charged_xaf,credited_xaf,fee_xaf,expected_provider_cost_xaf,state,provider,"
                    + "provider_reference,request_mac,created_at) VALUES (?,?,?,'topup','cm.mtn',500,500,0,18,'pending','fake',?,?,?)",
                    gate, id.toString(), person.account.toString(), "fk-" + id, mac(), since);
            MoneySeals.seal(jdbc, gate, MoneySeals.Kind.PAYMENT, id.toString());
        } else {
            jdbc.update("INSERT INTO withdrawal (gate_hash,id,account_id,method,pocket,amount_xaf,fee_xaf,state,provider,provider_reference,phone_cipher,key_id,"
                    + "request_mac,created_at) VALUES (?,?,?,'cm.mtn','credit',1800,200,'sent','fake',?,?,'cle-locale',?,?)",
                    gate, id.toString(), person.account.toString(), "fk-" + id, new byte[32], mac(), since);
        }
        return id;
    }
    private static String mac() { return (UUID.randomUUID() + "" + UUID.randomUUID()).replace("-", ""); }
    private Login login(int person) {
        String client = UUID.randomUUID().toString(), phone = "+23765550000" + person;
        var challenge = otp.request(client, UUID.randomUUID(), phone);
        otpGate = jdbc.queryForObject("SELECT global_gate FROM otp_challenge WHERE id=?", String.class, challenge.id().toString());
        char[] code = gateway.code.clone();
        PersistentOtpService.Proof proof;
        try { proof = otp.verify(challenge.id(), client, UUID.randomUUID(), code); }
        finally { Arrays.fill(code, '\0'); }
        try (SessionGrant grant = sessions.open(proof, client, phone)) { return new Login(grant.token(), grant.accountId(), client); }
    }
    private static String required(String key) {
        String value = System.getenv(key);
        if (value == null || value.isBlank()) throw new IllegalStateException("LOCAL_TEST_CONFIGURATION_REQUIRED");
        return value;
    }

    private static final class FakeProvider implements PaymentProvider {
        final Map<String, Long> collected = new ConcurrentHashMap<>();
        final Map<UUID, Status> statuses = new ConcurrentHashMap<>();
        final Set<UUID> unreadable = ConcurrentHashMap.newKeySet();
        /** The items whose status was asked, in order. */
        final List<UUID> looked = new CopyOnWriteArrayList<>();
        volatile boolean refuseCollect;
        @Override public String name() { return "fake"; }
        @Override public Started collect(String reference, long amountXaf, String channel, String phone, String description) {
            collected.put(reference, amountXaf);
            return refuseCollect ? Started.refused("declined") : new Started("fk-" + reference);
        }
        @Override public Status payment(String reference) {
            UUID id = UUID.fromString(reference.replace("fk-", ""));
            looked.add(id);
            if (unreadable.contains(id)) throw new IllegalArgumentException("REFERENCE");
            return statuses.getOrDefault(id, new Status(State.PENDING, null, null));
        }
        @Override public Started send(String reference, long amountXaf, String channel, String phone, String description) { return new Started("fk-" + reference); }
        @Override public Status transfer(String reference) { return payment(reference); }
        @Override public boolean authentic(byte[] body, java.util.function.UnaryOperator<String> header) { return false; }
        @Override public Set<String> references(byte[] body) { return Set.of(); }
        void settle(UUID id, State state, Long amount) { statuses.put(id, new Status(state, amount, "XAF")); }
    }
    private static final class CapturingGateway implements SmsGateway {
        private char[] code;
        @Override public Submission send(SmsMessage message) {
            if (code != null) Arrays.fill(code, '\0');
            code = message.code(); return Submission.ACCEPTED;
        }
    }
    private static final class MutableClock extends Clock {
        private final AtomicReference<Instant> time = new AtomicReference<>(Instant.parse("2026-12-21T10:00:00Z"));
        @Override public ZoneId getZone() { return ZoneOffset.UTC; }
        @Override public Clock withZone(ZoneId zone) {
            if (!ZoneOffset.UTC.equals(zone)) throw new IllegalArgumentException(); return this;
        }
        @Override public Instant instant() { return time.get(); }
        void advance(long seconds) { time.updateAndGet(value -> value.plusSeconds(seconds)); }
    }
}
