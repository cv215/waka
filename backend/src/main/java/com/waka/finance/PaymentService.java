package com.waka.finance;

import com.waka.drivers.SubscriptionService;
import com.waka.identity.application.CameroonMobilePhoneFormat;
import com.waka.identity.profile.ProfileCrypto;
import com.waka.identity.session.PersistentSessionService;
import com.waka.mobility.voyage.VoyageLiveService;
import com.waka.notifications.ScreenSignals;
import java.nio.charset.StandardCharsets;
import java.time.Clock;
import java.time.Instant;
import java.time.LocalDateTime;
import java.time.ZoneOffset;
import java.time.temporal.ChronoUnit;
import java.util.List;
import java.util.Map;
import java.util.Objects;
import java.util.Set;
import java.util.UUID;
import java.util.function.LongSupplier;
import org.springframework.dao.DataAccessException;
import org.springframework.dao.PessimisticLockingFailureException;
import org.springframework.jdbc.core.JdbcTemplate;
import org.springframework.jdbc.datasource.DataSourceTransactionManager;
import org.springframework.transaction.TransactionException;
import org.springframework.transaction.support.TransactionTemplate;

/**
 * R14 money. A client pays a ride, a voyage seat or a subscription period by Mobile Money, with their WAKA
 * credit or with their earnings, or tops the credit up. The money of a service waits in its hold until the
 * service settles it (driver and WAKA at the end or at boarding, the client on a refund). Each person has two
 * pockets: the credit (top-ups, refunds) and the earnings (driver shares, sponsor bonuses); both can be spent
 * or withdrawn to the person's own verified number. A payment is
 * confirmed only by the status read back from the provider, never by a phone or a notification body; a
 * payment that arrives too late for its service stays as credit (R07). Not assembled by default.
 */
public final class PaymentService {
    public static final int TOPUP_MIN = 500, TOPUP_MAX = 200_000, CREDIT_MAX = 300_000;
    /**
     * The smallest withdrawal is the founder's setting ({@link WithdrawalMinimum}). Founder, 15 December 2026: that sum is
     * what leaves the pocket, fee included (the older copies of the app still ask for the sum received).
     */
    public static final int WITHDRAW_MAX = 200_000;
    /**
     * Founder's rule (30 October 2026): WAKA bears the provider's collection fee, so a client never sees it in
     * their credit; the fee is charged at withdrawal. Founder, 3 December 2026: from the earnings, the operator's
     * real payout price plus 1 %, so a withdrawal never costs WAKA money. From the credit, the same evening: a deposit
     * taken back without riding must still leave WAKA 1 %, after the collection already paid on it; hence its higher price.
     * Rule kept on 30 December 2026 (« SasPay + 1 % »), and followed when the provider's rates change once somebody has
     * applied them in the administration (K108, {@link ProviderRates#price}, {@link RatesInForce}).
     */
    public static final int WITHDRAW_MARGIN_PER_MILLE = 10;
    /**
     * Simulation of 5 December 2026 (B1): a service is paid by one payment at a time. While a payment of the same
     * service still waits for the provider, a new request gets that payment back instead of a second debit, whatever
     * its key, method or device. After this long without an answer, a new payment is allowed again (a ride or voyage
     * hold is far shorter; a late success then goes to the credit, R07).
     */
    public static final java.time.Duration ONE_PAYMENT_WINDOW = java.time.Duration.ofMinutes(15);
    /**
     * Functional audit of 21 December 2026 (F2): the payer who gives up a payment still waiting (« Payer autrement »)
     * names it, and a new one starts. At most this many Mobile Money payments of a service wait at the same time in the
     * window, so that a payer cannot ring a row of numbers at once; a refused one frees its place, as before this change.
     * The credit and the earnings ask nobody and stay open.
     */
    static final int WAITING_PER_SERVICE = 3;
    /**
     * Audit of 21 December 2026 (K75): what has waited at the provider for more than a day is looked up at most once an
     * hour. What the follow-up and {@link PaymentPrompts} noted is erased after two days.
     */
    static final java.time.Duration LONG_WAITED = java.time.Duration.ofHours(24), LONG_WAITED_EVERY = java.time.Duration.ofHours(1),
            NOTES_KEPT = java.time.Duration.ofHours(48);
    /** While the provider has not activated the withdrawals, a request goes to it at most this often to see whether it has. */
    static final java.time.Duration NOT_OPEN_ASKED_AGAIN = java.time.Duration.ofMinutes(10);
    /** withdrawal.refusal_code (V86). */
    private static final int REFUSAL_MAX = 64;
    /** How many times a confirmation cancelled by the database is tried; the 30-second follow-up comes after. */
    private static final int SETTLE_ATTEMPTS = 4;
    private static final Set<String> PURPOSES = Set.of("ride", "voyage", "subscription", "topup", "return");
    private static final Set<String> CHANNELS = Set.of("cm.mtn", "cm.orange"), POCKETS = Set.of("credit", "earnings");

    public record PaymentView(UUID paymentId, String purpose, UUID targetId, String method, int chargedXaf, int creditedXaf,
            int feeXaf, String state, boolean applied, Instant createdAt, Instant settledAt, boolean idempotentReplay,
            String checkoutUrl) { }
    public record WithdrawalView(UUID withdrawalId, String pocket, String method, int amountXaf, int feeXaf, String state, Instant createdAt,
            Instant settledAt, boolean idempotentReplay) { }
    public record WalletLine(Instant at, String pocket, long amountXaf, String kind) { }
    public record WalletView(long creditXaf, long earningsXaf, List<WalletLine> lines) { }
    /**
     * Money a client paid that nobody has received yet. {@code kind}: ride, voyage or return (something forgotten, K116); {@code state}: paid (he has not
     * boarded), riding, asked (it waits for « Es-tu bien arrivé ? »), disputed (the assistance or the finance decides),
     * leaving (nothing holds it any more: the driver is paid at the next round, a day after the arrival for a seat).
     */
    public record HeldItem(String kind, UUID reservationId, Instant createdAt, long amountXaf, String state) { }
    public record HeldView(long totalXaf, List<HeldItem> items) { }

    private final PersistentSessionService sessions;
    private final JdbcTemplate jdbc;
    private final PaymentProvider provider;
    private final ProfileCrypto crypto;
    private final PaymentPrompts prompts;
    private final TransactionTemplate transactions;
    private final Clock clock;
    private final String gate;
    /** Tells both phones of a ride that it is paid (founder, 15 December 2026); nobody listens to this one when not assembled. */
    private volatile ScreenSignals signals = new ScreenSignals();
    public void useSignals(ScreenSignals signals) { this.signals = Objects.requireNonNull(signals); }
    /** Told the provider's short code of each withdrawal it did not send; see {@link #onRefusedWithdrawal}. */
    private volatile java.util.function.Consumer<String> refusedWithdrawal = code -> { };

    public PaymentService(PersistentSessionService sessions, JdbcTemplate jdbc, DataSourceTransactionManager manager,
            PaymentProvider provider, ProfileCrypto crypto, Clock clock) {
        this.sessions = Objects.requireNonNull(sessions);
        this.jdbc = Objects.requireNonNull(jdbc);
        this.provider = Objects.requireNonNull(provider);
        this.crypto = Objects.requireNonNull(crypto);
        this.transactions = new TransactionTemplate(Objects.requireNonNull(manager));
        this.clock = Objects.requireNonNull(clock);
        if (!sessions.usesDataSource(jdbc.getDataSource()) || !sessions.usesClock(clock)) throw new IllegalArgumentException("PAYMENT_MISMATCH");
        gate = sessions.identityGateHash();
        prompts = new PaymentPrompts(jdbc, gate, crypto);
    }

    /**
     * 15 December 2026: {@code told} receives the short code of each withdrawal the provider did not send (« unknown »
     * without one, « failed_later » when it had first accepted it), once the money is back. It must only take note.
     */
    public void onRefusedWithdrawal(java.util.function.Consumer<String> told) { refusedWithdrawal = Objects.requireNonNull(told); }

    /** Founder, 16 December 2026: the history of the money, checked before a withdrawal leaves; without it, nothing is checked. */
    private volatile LedgerGuard guard;
    public void guardedBy(LedgerGuard ledgerGuard) { guard = Objects.requireNonNull(ledgerGuard); }

    /**
     * Founder, 21 December 2026: no new top-up, or no new withdrawal, while he keeps them on hold. Paying a ride, a seat or
     * the subscription always works, and what was already asked is followed to its end.
     */
    private volatile java.util.function.Consumer<com.waka.controls.AppService> open = service -> { };
    public void askingFirst(java.util.function.Consumer<com.waka.controls.AppService> open) { this.open = Objects.requireNonNull(open); }

    // ---- Paying ----

    /**
     * Pays {@code purpose} (ride, voyage, subscription, return: {@code target} required; topup: {@code amountXaf}
     * required) with {@code method} cm.mtn, cm.orange, credit or earnings. The amount of a service is the server's.
     * Same key, same payment; and one payment at a time for a service (see {@link #ONE_PAYMENT_WINDOW}), returned
     * with {@code idempotentReplay} set.
     */
    public PaymentView pay(char[] token, String client, UUID key, String purpose, UUID target, String method, String phone, Integer amountXaf) {
        return pay(token, client, key, purpose, target, method, phone, amountXaf, null);
    }

    /**
     * As above; {@code replaces}: the payment of this service still waiting that the payer gives up (F2). A new payment
     * then starts if it is the newest one waiting and the limit allows it; the one given up, confirmed after all, goes to
     * the credit (R07). Any other value changes nothing: the newest payment waiting comes back.
     */
    public PaymentView pay(char[] token, String client, UUID key, String purpose, UUID target, String method, String phone, Integer amountXaf,
            UUID replaces) {
        return pay(token, client, key, purpose, target, method, phone, amountXaf, replaces, () -> 0);
    }

    /**
     * As above, with the limits of K75: a Mobile Money request past those of {@link PaymentPrompts} is refused with
     * TOO_MANY_PAYMENT_REQUESTS and the seconds to wait; nothing is written and nobody's phone rings. {@code networkWait}
     * is the limit of the caller's network, 0 or the seconds to wait: asked last, once, for a request that would leave.
     * A replay, a payment already waiting that comes back and a payment with the credit or the earnings never count.
     */
    public PaymentView pay(char[] token, String client, UUID key, String purpose, UUID target, String method, String phone, Integer amountXaf,
            UUID replaces, LongSupplier networkWait) {
        if (key == null || !PURPOSES.contains(purpose) || method == null || !(CHANNELS.contains(method) || POCKETS.contains(method))) throw invalid();
        boolean topup = "topup".equals(purpose), internal = POCKETS.contains(method);
        if (topup == (target != null) || topup != (amountXaf != null) || (topup && internal) || (topup && replaces != null)) throw invalid();
        if (topup && (amountXaf < TOPUP_MIN || amountXaf > TOPUP_MAX)) throw invalid();
        String normalized = null;
        if (!internal) normalized = phone(phone);
        else if (phone != null) throw invalid();
        String number = normalized;
        boolean givenUpRead = false;
        for (int attempt = 0; ; attempt++) {
            Object[] first = start(token, client, key, purpose, target, method, number, amountXaf, topup, internal, replaces, givenUpRead, networkWait);
            if (first[0] instanceof TooMany refused) throw new PaymentException(PaymentException.Code.TOO_MANY_PAYMENT_REQUESTS, refused.seconds());
            if (first[1] != null) throw new PaymentException((PaymentException.Code) first[1]);
            if (first[0] instanceof PaymentView done) {
                if (done.applied() && !done.idempotentReplay()) servicePaid(purpose, target);
                return done;
            }
            if (first[0] instanceof Waiting waiting) {
                // Another payment of this service is on its way: it is looked up again, and returned unless the
                // provider has just refused it, in which case this request makes the new payment (once).
                refreshIfPossible(() -> refreshPayment(waiting.id()));
                if (attempt == 0 && "failed".equals(row(waiting.id()).state)) continue;
                return view(waiting.id(), true);
            }
            if (first[0] instanceof GivenUp givenUp && !givenUpRead) {
                // Read once more before asking anyone again: confirmed in the meantime, it is the payment; refused, the
                // service is simply free; still waiting, the new payment starts.
                givenUpRead = true;
                refreshIfPossible(() -> refreshPayment(givenUp.id()));
                if ("succeeded".equals(row(givenUp.id()).state)) return view(givenUp.id(), true);
                continue;
            }
            return collect((String) first[0], purpose, method, number);
        }
    }

    /** A round of the follow-up: how many items could not be read or settled, and the kind of the last failure. */
    public record FollowUp(int failed, String failure) { }

    /** A payment of the same service already waiting for the provider. */
    private record Waiting(String id) { }
    /** The newest payment waiting for this service, which the payer gives up (F2): read again before a new one. */
    private record GivenUp(String id) { }
    /** One Mobile Money request too many (K75): the seconds to wait, never which limit was reached. */
    private record TooMany(long seconds) { }

    /** Phase 1, in one transaction: the payment row, or the payment already made with this key or for this service. */
    private Object[] start(char[] token, String client, UUID key, String purpose, UUID target, String method, String number,
            Integer amountXaf, boolean topup, boolean internal, UUID replaces, boolean givenUpRead, LongSupplier networkWait) {
        var watched = guard;
        List<Long> forged = new java.util.ArrayList<>();
        Object[] started = sessions.withAuthenticatedSession(token, client, session -> {
            String actor = session.accountId().toString();
            String request = crypto.requestMac(actor, "payment-v1", key.toString());
            var previous = jdbc.query("SELECT id FROM payment WHERE gate_hash=? AND request_mac=?", (rs, n) -> rs.getString(1), gate, request);
            if (!previous.isEmpty()) return new Object[] { view(previous.getFirst(), true), null };
            Instant now = micros(session.serverTime());
            lockAccount(actor);
            // The same key sent twice at once: the second one waited for the lock and now finds the first one's payment.
            previous = jdbc.query("SELECT id FROM payment WHERE gate_hash=? AND request_mac=?", (rs, n) -> rs.getString(1), gate, request);
            if (!previous.isEmpty()) return new Object[] { view(previous.getFirst(), true), null };
            long credited;
            int fee = 0;
            if (topup) {
                open.accept(com.waka.controls.AppService.TOP_UPS);
                credited = amountXaf;
                // Deposits still waiting for the provider count too, so several at once cannot pass the cap.
                Long waiting = jdbc.queryForObject("SELECT COALESCE(SUM(credited_xaf),0) FROM payment WHERE gate_hash=? AND account_id=? "
                        + "AND purpose='topup' AND state='pending'", Long.class, gate, actor);
                if (Ledger.balance(jdbc, gate, Ledger.account(actor)) + waiting + credited > CREDIT_MAX) {
                    return new Object[] { null, PaymentException.Code.CREDIT_LIMIT };
                }
            } else {
                Long price = payable(purpose, target.toString(), actor, now);
                if (price == null) return new Object[] { null, PaymentException.Code.NOT_PAYABLE };
                credited = price;
                // B1: the payer's lock serializes their requests, so a second one sees the first's pending row.
                var waiting = jdbc.query("SELECT id FROM payment WHERE gate_hash=? AND target_id=? AND account_id=? AND purpose=? "
                        + "AND state='pending' AND created_at>? ORDER BY created_at DESC, id DESC", (rs, n) -> rs.getString(1),
                        gate, target.toString(), actor, purpose, sql(now.minus(ONE_PAYMENT_WINDOW)));
                if (!waiting.isEmpty()) {
                    // F2: only the newest one, named by the payer, and never a fourth Mobile Money payment waiting at once.
                    boolean givesUp = replaces != null && waiting.getFirst().equals(replaces.toString())
                            && (internal || waiting.size() < WAITING_PER_SERVICE);
                    if (!givesUp) return new Object[] { new Waiting(waiting.getFirst()), null };
                    if (!givenUpRead) return new Object[] { new GivenUp(waiting.getFirst()), null };
                }
            }
            String id = UUID.randomUUID().toString();
            long charged = credited + fee;
            if (internal) {
                String pocket = pocket(method, actor);
                if (watched != null) forged.addAll(watched.forgedLines(pocket));
                if (Ledger.spendable(jdbc, gate, pocket) < credited) return new Object[] { null, PaymentException.Code.INSUFFICIENT_CREDIT };
                insert(id, actor, purpose, target, method, charged, credited, fee, 0, "succeeded", null, request, now);
                apply(id, purpose, target.toString(), pocket, credited, now);
                jdbc.update("UPDATE payment SET applied=1,settled_at=? WHERE gate_hash=? AND id=?", sql(now), gate, id);
                return new Object[] { view(id, false), null };
            }
            long wait = prompts.waitSeconds(actor, number, topup, now);
            if (wait == 0) wait = networkWait.getAsLong();
            if (wait > 0) return new Object[] { new TooMany(wait), null };
            insert(id, actor, purpose, target, method, charged, credited, fee, rates().collectCost(method, charged), "pending", number, request, now);
            prompts.asked(id, actor, number, now);
            return new Object[] { id, null };
        });
        // Money added by hand in this pocket paid nothing (it is never spendable); it is told at once, and the withdrawals stop.
        if (!forged.isEmpty()) watched.alarm(forged);
        return started;
    }

    /** Phase 2, outside any transaction: ask the provider to push the confirmation to the payer's phone. */
    private PaymentView collect(String id, String purpose, String method, String number) {
        var row = row(id);
        PaymentProvider.Started started;
        try {
            started = provider.collect(id, row.charged, method, number, description(purpose));
        } catch (PaymentProvider.ProviderUnavailable unknown) {
            // Nothing is known: the payment stays pending and is looked up again by its own reference.
            started = new PaymentProvider.Started(id);
        }
        String reference = started.reference(), page = started.checkoutUrl();
        record(() -> {
            if (reference == null) {
                jdbc.update("UPDATE payment SET state='failed',settled_at=? WHERE gate_hash=? AND id=? AND state='pending'", sql(now()), gate, id);
            } else {
                jdbc.update("UPDATE payment SET provider=?,provider_reference=?,checkout_url=? WHERE gate_hash=? AND id=?",
                        provider.name(), reference, page, gate, id);
                // The reference just received, never the one the row holds by now: somebody may have written another there.
                MoneySeals.sealValues(jdbc, gate, MoneySeals.Kind.PAYMENT_REFERENCE, id, reference);
            }
        });
        return view(id, false);
    }

    /** The payer reads their payment; a pending one is looked up again at the provider first. */
    public PaymentView read(char[] token, String client, UUID paymentId) {
        if (paymentId == null) throw invalid();
        String owner = sessions.withAuthenticatedRead(token, client, session -> {
            var rows = jdbc.query("SELECT account_id FROM payment WHERE gate_hash=? AND id=?", (rs, n) -> rs.getString(1), gate, paymentId.toString());
            return rows.isEmpty() || !rows.getFirst().equals(session.accountId().toString()) ? null : rows.getFirst();
        });
        if (owner == null) throw new PaymentException(PaymentException.Code.NOT_FOUND);
        refreshIfPossible(() -> refreshPayment(paymentId.toString()));
        return view(paymentId.toString(), false);
    }

    /**
     * 15 December 2026: when the database could not confirm this time, nothing was written. The person reads it as still
     * waiting, never as an error about money already sent; their next check or the follow-up, which counts it, confirms it.
     */
    private static void refreshIfPossible(Runnable refresh) {
        try { refresh.run(); } catch (DataAccessException | TransactionException busy) { /* still waiting */ }
    }

    /** Looks the payment up at the provider and settles it once. Safe to repeat. */
    public void refreshPayment(String id) {
        Row r = row(id);
        if (r == null || !"pending".equals(r.state) || r.reference == null) return;
        PaymentProvider.Status status;
        // A reference the provider did not give for this very payment may be the one of another deposit, already counted:
        // it is then looked up by our own reference, which the provider received from us.
        String reference = reference(jdbc, gate, MoneySeals.Kind.PAYMENT_REFERENCE, id, r.reference);
        try { status = provider.payment(reference); }
        catch (PaymentProvider.ProviderUnavailable unknown) { return; }
        // A payment whose first answer was lost and found since: its page, opened by the payer's next check, and the
        // provider's own reference, by which the nightly comparison recognises it.
        String page = status.state() == PaymentProvider.State.PENDING && r.checkoutUrl == null ? provider.foundPage(reference) : null;
        String real = provider.foundReference(reference);
        if (page != null || real != null) {
            jdbc.update("UPDATE payment SET checkout_url=COALESCE(checkout_url,?),provider_reference=COALESCE(?,provider_reference) "
                    + "WHERE gate_hash=? AND id=? AND state='pending'", page, real, gate, id);
            if (real != null) MoneySeals.sealValues(jdbc, gate, MoneySeals.Kind.PAYMENT_REFERENCE, id, real);
        }
        if (status.state() == PaymentProvider.State.PENDING) return;
        // Told once this transaction is over, and only when it is the one that paid for the service.
        boolean[] paid = new boolean[1];
        settle(() -> {
            paid[0] = false;
            lockAccount(r.account);
            Row locked = jdbc.query("SELECT * FROM payment WHERE gate_hash=? AND id=? FOR UPDATE", this::map, gate, id).getFirst();
            if (!"pending".equals(locked.state)) return;
            Instant now = now();
            if (status.state() == PaymentProvider.State.FAILED) {
                jdbc.update("UPDATE payment SET state='failed',settled_at=? WHERE gate_hash=? AND id=?", sql(now), gate, id);
                return;
            }
            // R07: operator, reference, currency, amount and status must all be established by the provider.
            if (status.amountXaf() == null || status.amountXaf() != locked.charged || !"XAF".equalsIgnoreCase(status.currency())) {
                jdbc.update("UPDATE payment SET state='review',settled_at=? WHERE gate_hash=? AND id=?", sql(now), gate, id);
                return;
            }
            String from = "provider:" + provider.name();
            boolean genuine = MoneySeals.genuine(jdbc, gate, MoneySeals.Kind.PAYMENT, id);
            boolean posted = Ledger.post(jdbc, gate, "payment:" + id, now, List.of(
                    new Ledger.Line(from, Ledger.account(locked.account), locked.credited),
                    new Ledger.Line(from, Ledger.REVENUE, locked.fee)), genuine);
            boolean applied = false;
            // Only money received just now pays a service: never a payment made to look pending again.
            // And only at the price it was asked for: a return priced again meanwhile is not paid with the former amount (K116).
            Long due = genuine && posted && !"topup".equals(locked.purpose) ? payable(locked.purpose, locked.target, locked.account, now) : null;
            if (due != null && due == locked.credited) {
                apply(id, locked.purpose, locked.target, Ledger.account(locked.account), locked.credited, now);
                applied = true;
            }
            jdbc.update("UPDATE payment SET state='succeeded',applied=?,settled_at=? WHERE gate_hash=? AND id=?", applied ? 1 : 0, sql(now), gate, id);
            paid[0] = applied;
        });
        if (paid[0]) servicePaid(r.purpose, UUID.fromString(r.target));
    }

    /** Called once a ride, a voyage booking or a subscription is paid (its purpose, its id), outside the transaction. */
    private volatile java.util.function.BiConsumer<String, UUID> paidListener;
    public void useServicePaid(java.util.function.BiConsumer<String, UUID> listener) { paidListener = listener; }
    private void servicePaid(String purpose, UUID target) {
        var listener = paidListener;
        if (listener == null || target == null) return;
        try { listener.accept(purpose, target); } catch (RuntimeException ignored) { /* paid; only the alert is lost */ }
    }

    /**
     * Load test of 15 December 2026: a confirmation and a request sweeping the unpaid rides may wait for each other;
     * MySQL then cancels one whole transaction. Nothing of it was written, so it starts again from the beginning, its
     * rows read and checked again, instead of an error shown to someone who has just paid.
     */
    private void settle(Runnable work) {
        for (int attempt = 1; ; attempt++) {
            try {
                transactions.executeWithoutResult(tx -> work.run());
                return;
            } catch (PessimisticLockingFailureException cancelled) {
                if (attempt == SETTLE_ATTEMPTS) throw cancelled;
                try { Thread.sleep(java.util.concurrent.ThreadLocalRandom.current().nextLong(10, 50L * attempt)); }
                catch (InterruptedException stop) { Thread.currentThread().interrupt(); throw cancelled; }
            }
        }
    }

    /**
     * What the provider answered, written right after the call. The person has already been asked for the money, so a
     * database without a free connection or too slow is tried again as well: without its reference, a payment is never
     * confirmed by itself. {@code work} must be safe to repeat, even when an earlier try was written without saying so.
     */
    private void record(Runnable work) {
        for (int attempt = 1; ; attempt++) {
            try {
                settle(work);
                return;
            } catch (DataAccessException | TransactionException busy) {
                if (attempt == SETTLE_ATTEMPTS) throw busy;
                try { Thread.sleep(200L * attempt); }
                catch (InterruptedException stop) { Thread.currentThread().interrupt(); throw busy; }
            }
        }
    }

    // ---- Credit and withdrawals ----

    /**
     * The two pockets and their 50 latest lines: date, pocket, amount and kind only. A referral bonus (R05) is a line of
     * a ride's release into the earnings of someone who is not that ride's driver: it reads {@code referral_bonus}, with
     * nothing about the referee's ride, and its date is the day only (midnight in Douala), never the time. Since the
     * founder's decision of 6 December 2026 a bonus is paid the next day at 04:00 Douala in its own journal
     * ({@code referral-bonus:<id>}, from Ouimoon's revenue): it reads {@code referral_bonus} too, dated by the payout day.
     * A bonus taken back after a full refund reads {@code referral_bonus_reversal}, a debit of the earnings, dated by the
     * day only in the same way.
     */
    public WalletView wallet(char[] token, String client) {
        return sessions.withAuthenticatedRead(token, client, session -> {
            String me = session.accountId().toString();
            String credit = Ledger.account(me), earnings = Ledger.earnings(me);
            String rideHold = Ledger.hold("ride", "");
            var lines = jdbc.query("SELECT e.journal,e.debit_account,e.credit_account,e.amount_xaf,e.created_at,r.driver_account_id FROM ledger_entry e "
                    + "LEFT JOIN ride_reservation r ON e.debit_account LIKE '" + rideHold + "%' AND r.gate_hash=e.gate_hash "
                    + "AND r.id=SUBSTRING(e.debit_account," + (rideHold.length() + 1) + ") "
                    + "WHERE e.gate_hash=? AND (e.debit_account IN (?,?) OR e.credit_account IN (?,?)) ORDER BY e.id DESC LIMIT 50", (rs, n) -> {
                boolean in = credit.equals(rs.getString("credit_account")) || earnings.equals(rs.getString("credit_account"));
                String mine = in ? rs.getString("credit_account") : rs.getString("debit_account");
                String rideDriver = rs.getString("driver_account_id");
                boolean bonus = in && earnings.equals(mine) && (rideDriver != null && !rideDriver.equals(me)
                        || rs.getString("journal").startsWith(com.waka.referrals.ReferralBonuses.PAYOUT_JOURNAL));
                boolean takenBack = !in && earnings.equals(mine)
                        && rs.getString("journal").startsWith(com.waka.referrals.ReferralBonuses.REVERSAL_JOURNAL);
                Instant at = rs.getObject("created_at", LocalDateTime.class).toInstant(ZoneOffset.UTC);
                // R05: a bonus line gives the day only, so the referrer cannot learn when the referee's ride ended; so does
                // the line that takes it back, which would otherwise date the client's refund.
                return new WalletLine(bonus || takenBack ? com.waka.referrals.ReferralBonuses.day(at) : at,
                        mine.startsWith("earn:") ? "earnings" : "credit", in ? rs.getLong("amount_xaf") : -rs.getLong("amount_xaf"),
                        bonus ? "referral_bonus" : takenBack ? "referral_bonus_reversal" : kind(rs.getString("journal"), in));
            }, gate, credit, earnings, credit, earnings);
            // What can really be spent: an amount added by hand in the database is not shown as a balance.
            return new WalletView(Ledger.spendable(jdbc, gate, credit), Ledger.spendable(jdbc, gate, earnings), lines);
        });
    }

    /**
     * Founder, 16 December 2026 (« un espace visible par le client mais pas sur son solde »): what this account paid for
     * its own rides and seats and that nobody has received yet, newest first. Each sum is what the ledger received from
     * the client, never Ouimoon's part of a launch offer, and never more than the price. Nothing here can be spent.
     */
    public HeldView held(char[] token, String client) {
        return sessions.withAuthenticatedRead(token, client, session -> {
            var items = kept(session.accountId().toString(), sql(session.serverTime()));
            items.sort(java.util.Comparator.comparing(HeldItem::createdAt).reversed().thenComparing(item -> item.reservationId().toString()));
            return new HeldView(items.stream().mapToLong(HeldItem::amountXaf).sum(), items.stream().limit(50).toList());
        });
    }
    private List<HeldItem> kept(String me, LocalDateTime now) {
        var items = new java.util.ArrayList<HeldItem>();
        jdbc.query(com.waka.mobility.ride.PersistentRideService.KEPT_FOR_CLIENT, (java.sql.ResultSet rs) -> { keep(items, "ride", rs); }, now, gate, me);
        jdbc.query(com.waka.mobility.voyage.PersistentVoyageService.KEPT_FOR_CLIENT, (java.sql.ResultSet rs) -> { keep(items, "voyage", rs); }, now, now, gate, me);
        jdbc.query(com.waka.mobility.incident.LostItemReturns.KEPT_FOR_CLIENT, (java.sql.ResultSet rs) -> { keep(items, "return", rs); }, gate, me);
        return items;
    }
    private void keep(List<HeldItem> items, String kind, java.sql.ResultSet row) throws java.sql.SQLException {
        String hold = Ledger.hold(kind, row.getString(1));
        long paid = Math.min(row.getLong(3), Ledger.entered(jdbc, gate, hold, PromotionService.ACCOUNT));
        if (paid > 0 && Ledger.held(jdbc, gate, hold) > 0) items.add(new HeldItem(kind, UUID.fromString(row.getString(1)),
                row.getObject(2, LocalDateTime.class).toInstant(ZoneOffset.UTC), paid, row.getString(4)));
    }

    /**
     * Founder, 21 December 2026 (« Personnes » of the administration): what the ledger says of one person. {@code spentXaf}:
     * paid for rides and seats, less what came back and what is still kept; {@code earnedXaf}: received as a driver or a
     * sponsor, less what was taken back; {@code withdrawnXaf}: taken out of the earnings by withdrawals, fees included, less
     * the ones that came back.
     */
    public record PersonMoney(long creditXaf, long earningsXaf, long heldXaf, long spentXaf, long earnedXaf, long withdrawnXaf) { }

    /** Reads only, inside the caller's read transaction; nothing is decided from it. Who may read it: PeopleDirectory. */
    public PersonMoney moneyOf(UUID accountId, Instant at) {
        String me = accountId.toString(), credit = Ledger.account(me), earnings = Ledger.earnings(me);
        long held = kept(me, sql(at)).stream().mapToLong(HeldItem::amountXaf).sum();
        long paid = 0, back = 0, earned = 0, withdrawn = 0;
        for (var line : Ledger.movements(jdbc, gate, credit)) {
            if (credit.equals(line.debit())) paid += line.credit().startsWith("hold:") ? line.amountXaf() : 0;
            else if (line.debit().startsWith("hold:") || line.journal().startsWith("refund:") || line.journal().startsWith("advance-back:")) back += line.amountXaf();
        }
        for (var line : Ledger.movements(jdbc, gate, earnings)) {
            boolean in = earnings.equals(line.credit());
            if (in && line.journal().startsWith("reversal:")) withdrawn -= line.amountXaf();
            else if (in) earned += line.amountXaf();
            else if (line.journal().startsWith("withdrawal:")) withdrawn += line.amountXaf();
            else if (!line.journal().startsWith("apply:")) earned -= line.amountXaf();
            else if (line.credit().startsWith("hold:")) paid += line.amountXaf();
        }
        return new PersonMoney(Ledger.spendable(jdbc, gate, credit), Ledger.spendable(jdbc, gate, earnings), held,
                Math.max(0, paid - back - held), earned, withdrawn);
    }

    /**
     * The last two digits of the account's own verified number, the only one withdrawals go to; null when it cannot be told.
     * The account keeps a fingerprint of that number only: it is read from the latest withdrawals or deposits, where it was
     * written encrypted, and only when it still is the account's number.
     */
    public String payoutNumberEnd(UUID accountId) {
        for (String kind : List.of("withdrawal", "payment")) {
            for (Object[] row : jdbc.query("SELECT id,phone_cipher FROM " + kind + " WHERE gate_hash=? AND account_id=? AND phone_cipher IS NOT NULL "
                    + "AND key_id=? ORDER BY created_at DESC LIMIT 5", (rs, n) -> new Object[] { rs.getString(1), rs.getBytes(2) },
                    gate, accountId.toString(), crypto.keyId())) {
                String number;
                try { number = new String(crypto.decrypt((byte[]) row[1], phoneAad(kind, (String) row[0])), StandardCharsets.US_ASCII); }
                catch (RuntimeException unreadable) { continue; }
                if (sessions.isAccountPhone(accountId, number)) return number.substring(number.length() - 2);
            }
        }
        return null;
    }

    /**
     * Founder, 15 December 2026 (« il faut aussi que les frais soit compris dans la sommes à retiré et non ajouté »): takes
     * exactly {@code totalXaf} from a pocket and sends what is left of it once the fee is paid to the account's own
     * verified number. Same key, same withdrawal.
     */
    public WithdrawalView withdrawTotal(char[] token, String client, UUID key, String pocketName, int totalXaf, String method, String phone) {
        return withdrawTotal(token, client, key, pocketName, totalXaf, method, phone, null);
    }

    /**
     * {@code seenFeeXaf}: the fee the person read before asking. A higher one since (K108) sends nothing: WITHDRAWAL_FEE_CHANGED.
     * Null from a copy of the app that does not say it: it is held to the fees of 30 December 2026.
     * A copy older than those shows less: such a version has to be closed (« Interrupteurs », obligatory version).
     */
    public WithdrawalView withdrawTotal(char[] token, String client, UUID key, String pocketName, int totalXaf, String method, String phone,
            Integer seenFeeXaf) {
        checkWithdrawal(key, pocketName, totalXaf, method);
        ProviderRates rates = rates();
        int amount = rates.received(pocketName, method, totalXaf);
        if (seenFeeXaf == null) seenFeeXaf = totalXaf - ProviderRates.DEFAULT.received(pocketName, method, totalXaf);
        return withdraw(token, client, key, pocketName, totalXaf, amount, totalXaf - amount, rates.payoutCost(method, amount), seenFeeXaf, method, phone);
    }

    /**
     * The same from a copy of the app installed before 15 December 2026: {@code amountXaf} is what the person receives,
     * and the fee it showed them is taken from the same pocket on top of it.
     */
    public WithdrawalView withdraw(char[] token, String client, UUID key, String pocketName, int amountXaf, String method, String phone) {
        checkWithdrawal(key, pocketName, amountXaf, method);
        ProviderRates rates = rates();
        return withdraw(token, client, key, pocketName, amountXaf, amountXaf, rates.fee(pocketName, method, amountXaf), rates.payoutCost(method, amountXaf),
                ProviderRates.DEFAULT.fee(pocketName, method, amountXaf), method, phone);
    }

    private static void checkWithdrawal(UUID key, String pocketName, int xaf, String method) {
        if (key == null || !POCKETS.contains(pocketName) || !CHANNELS.contains(method) || xaf <= 0 || xaf > WITHDRAW_MAX) throw invalid();
        if (xaf < WithdrawalMinimum.LOWEST_XAF) throw new PaymentException(PaymentException.Code.WITHDRAWAL_TOO_SMALL);
    }

    /** {@code asked}: the sum the person wrote, held to the minimum of the moment. */
    private WithdrawalView withdraw(char[] token, String client, UUID key, String pocketName, int asked, int amountXaf, int fee, int cost, int seenFee,
            String method, String phone) {
        String number = phone(phone);
        var watched = guard;
        List<Long> forged = new java.util.ArrayList<>();
        Object[] first = sessions.withAuthenticatedSession(token, client, session -> {
            String actor = session.accountId().toString();
            String request = crypto.requestMac(actor, "withdrawal-v1", key.toString());
            var previous = jdbc.query("SELECT id FROM withdrawal WHERE gate_hash=? AND request_mac=?", (rs, n) -> rs.getString(1), gate, request);
            if (!previous.isEmpty()) return sameWithdrawal(previous.getFirst());
            open.accept(com.waka.controls.AppService.WITHDRAWALS);
            // After the request already answered: a minimum raised since never hides a withdrawal that left.
            if (asked < WithdrawalMinimum.xaf(jdbc, gate) || amountXaf < ProviderRates.LEAST_RECEIVED_XAF) return new Object[] { null, PaymentException.Code.WITHDRAWAL_TOO_SMALL };
            if (fee > seenFee) return new Object[] { null, PaymentException.Code.WITHDRAWAL_FEE_CHANGED };
            if (!sessions.isAccountPhone(session.accountId(), number)
                    || !MoneySeals.genuine(jdbc, gate, MoneySeals.Kind.PHONE, actor)) return new Object[] { null, PaymentException.Code.PHONE_NOT_ACCOUNT };
            Instant now = micros(session.serverTime());
            lockAccount(actor);
            // The same request at the same moment: the second one finds the first once the account is free.
            previous = jdbc.query("SELECT id FROM withdrawal WHERE gate_hash=? AND request_mac=? FOR UPDATE", (rs, n) -> rs.getString(1), gate, request);
            if (!previous.isEmpty()) return sameWithdrawal(previous.getFirst());
            String pocket = pocket(pocketName, actor);
            if (watched != null) forged.addAll(watched.forgedLines(pocket));
            if (!forged.isEmpty()) return new Object[] { null, PaymentException.Code.WITHDRAWALS_PAUSED };
            if (Ledger.spendable(jdbc, gate, pocket) < (long) amountXaf + fee) return new Object[] { null, PaymentException.Code.INSUFFICIENT_CREDIT };
            if (watched != null && watched.paused()) return new Object[] { null, PaymentException.Code.WITHDRAWALS_PAUSED };
            // Nothing leaves the pocket for a request the provider would refuse like the one before it.
            if (notOpen() && askedSince(now.minus(NOT_OPEN_ASKED_AGAIN))) return new Object[] { null, PaymentException.Code.WITHDRAWALS_SOON };
            String id = UUID.randomUUID().toString();
            jdbc.update("INSERT INTO withdrawal (gate_hash,id,account_id,method,pocket,amount_xaf,fee_xaf,expected_provider_cost_xaf,state,provider,"
                    + "phone_cipher,key_id,request_mac,created_at) VALUES (?,?,?,?,?,?,?,?,'pending',?,?,?,?,?)",
                    gate, id, actor, method, pocketName, amountXaf, fee, cost, provider.name(),
                    crypto.encrypt(number.getBytes(StandardCharsets.US_ASCII), phoneAad("withdrawal", id)), crypto.keyId(), request, sql(now));
            Ledger.post(jdbc, gate, "withdrawal:" + id, now, List.of(
                    new Ledger.Line(pocket, "payout:" + id, amountXaf),
                    new Ledger.Line(pocket, Ledger.REVENUE, fee)));
            return new Object[] { id, null };
        });
        if (!forged.isEmpty()) watched.alarm(forged);
        if (first[1] != null) throw new PaymentException((PaymentException.Code) first[1]);
        if (first[0] instanceof WithdrawalView done) return done;
        String id = (String) first[0];
        PaymentProvider.Started started;
        try {
            started = provider.send(id, amountXaf, method, number, "Retrait Ouimoon");
        } catch (PaymentProvider.ProviderUnavailable unknown) {
            // Unknown outcome: never refunded before the provider gives a final status.
            started = new PaymentProvider.Started(id);
        }
        String reference = started.reference(), refusal = started.refusal();
        record(() -> {
            // Locked and read again: an earlier try may have been written without saying so.
            String state = jdbc.queryForObject("SELECT state FROM withdrawal WHERE gate_hash=? AND id=? FOR UPDATE", String.class, gate, id);
            if (!"pending".equals(state)) return;
            if (reference == null) {
                reverse(id, now());
                // Some refusals name every field: what does not fit is left out, the money always comes back.
                if (refusal != null && refusal.length() <= REFUSAL_MAX) {
                    jdbc.update("UPDATE withdrawal SET refusal_code=? WHERE gate_hash=? AND id=?", refusal, gate, id);
                }
            } else {
                jdbc.update("UPDATE withdrawal SET state='sent',provider_reference=? WHERE gate_hash=? AND id=? AND state='pending'", reference, gate, id);
                MoneySeals.sealValues(jdbc, gate, MoneySeals.Kind.WITHDRAWAL_REFERENCE, id, reference);
            }
        });
        if (reference == null) refusedWithdrawal.accept(refusal == null ? "unknown" : refusal);
        if (reference == null && PaymentProvider.PAYOUTS_NOT_OPEN.equals(refusal)) throw new PaymentException(PaymentException.Code.WITHDRAWALS_SOON);
        return withdrawalView(id, false);
    }

    /**
     * The same request again gets the same answer, nothing is sent twice. Once the withdrawals are open, one refused before is a
     * withdrawal that failed: an older copy of the app then asks with a new key.
     */
    private Object[] sameWithdrawal(String id) {
        String refusal = first(jdbc.query("SELECT COALESCE(refusal_code,'') FROM withdrawal WHERE gate_hash=? AND id=?", (rs, n) -> rs.getString(1), gate, id));
        return PaymentProvider.PAYOUTS_NOT_OPEN.equals(refusal) && notOpen() ? new Object[] { null, PaymentException.Code.WITHDRAWALS_SOON }
                : new Object[] { withdrawalView(id, true), null };
    }

    /** {@code open}, or {@code soon} while the provider has not activated the withdrawals of Ouimoon. Nothing else is said. */
    public record WithdrawalOpening(String state) { }

    /**
     * Founder, 16 December 2026 (« oui affiche le »): « Mon argent » says it before anybody tries. Said until the provider takes
     * a withdrawal, which opens them for everybody without anything to press.
     */
    public WithdrawalOpening withdrawalOpening(char[] token, String client) {
        return sessions.withAuthenticatedRead(token, client, session -> new WithdrawalOpening(notOpen() ? "soon" : "open"));
    }

    /** The smallest withdrawal, beside the wallet, whose older copies of the app accept no new field. */
    public record WithdrawalMinimumView(int minimumXaf) { }
    public WithdrawalMinimumView withdrawalMinimum(char[] token, String client) {
        return sessions.withAuthenticatedRead(token, client, session -> new WithdrawalMinimumView(WithdrawalMinimum.xaf(jdbc, gate)));
    }

    /** What a withdrawal costs today (K108), by pocket and by operator. Beside the wallet for the same reason. */
    public record WithdrawalFeesView(Map<String, Map<String, ProviderRates.Price>> pockets) { }
    public WithdrawalFeesView withdrawalFees(char[] token, String client) {
        return sessions.withAuthenticatedRead(token, client, session -> {
            ProviderRates rates = rates();
            var pockets = new java.util.TreeMap<String, Map<String, ProviderRates.Price>>();
            for (String pocket : POCKETS) {
                var methods = new java.util.TreeMap<String, ProviderRates.Price>();
                for (String method : CHANNELS) methods.put(method, rates.price(pocket, method));
                pockets.put(pocket, methods);
            }
            return new WithdrawalFeesView(pockets);
        });
    }

    /**
     * The provider said that the withdrawals are not activated, and has taken none since. One it took carries its own reference, or
     * was paid; our own identifier there means that it did not answer, which like any other refusal says nothing about it.
     */
    private boolean notOpen() {
        return PaymentProvider.PAYOUTS_NOT_OPEN.equals(first(jdbc.query("SELECT COALESCE(refusal_code,'') FROM withdrawal WHERE gate_hash=? AND provider=? "
                + "AND created_at>=? AND (refusal_code=? OR provider_reference<>id OR state='succeeded') ORDER BY created_at DESC LIMIT 1",
                (rs, n) -> rs.getString(1), gate, provider.name(), sql(refusalsCountFrom), PaymentProvider.PAYOUTS_NOT_OPEN)));
    }

    /**
     * SasPay activated the withdrawals on 17 December 2026 around 10:30 (Douala). Founder, 18 December 2026 (« Oublier les
     * anciens refus »): the refusals from before no longer keep « Retraits en maintenance »; a new one brings it back.
     */
    static final Instant PAYOUTS_ACTIVATED = Instant.parse("2026-12-17T09:30:00Z");
    private volatile Instant refusalsCountFrom = PAYOUTS_ACTIVATED;

    /** Tests whose clock is older than {@link #PAYOUTS_ACTIVATED}. */
    void countRefusalsFrom(Instant from) { refusalsCountFrom = from; }
    private boolean askedSince(Instant time) {
        return !jdbc.query("SELECT 1 FROM withdrawal WHERE gate_hash=? AND provider=? AND created_at>? LIMIT 1", (rs, n) -> 1,
                gate, provider.name(), sql(time)).isEmpty();
    }

    public WithdrawalView readWithdrawal(char[] token, String client, UUID withdrawalId) {
        if (withdrawalId == null) throw invalid();
        boolean mine = sessions.withAuthenticatedRead(token, client, session -> !jdbc.query(
                "SELECT id FROM withdrawal WHERE gate_hash=? AND id=? AND account_id=?", (rs, n) -> rs.getString(1),
                gate, withdrawalId.toString(), session.accountId().toString()).isEmpty());
        if (!mine) throw new PaymentException(PaymentException.Code.NOT_FOUND);
        refreshIfPossible(() -> refreshWithdrawal(withdrawalId.toString()));
        return withdrawalView(withdrawalId.toString(), false);
    }

    public void refreshWithdrawal(String id) {
        var rows = jdbc.query("SELECT state,provider_reference FROM withdrawal WHERE gate_hash=? AND id=?",
                (rs, n) -> new String[] { rs.getString(1), rs.getString(2) }, gate, id);
        if (rows.isEmpty() || !"sent".equals(rows.getFirst()[0])) return;
        PaymentProvider.Status status;
        String reference = reference(jdbc, gate, MoneySeals.Kind.WITHDRAWAL_REFERENCE, id, rows.getFirst()[1]);
        try { status = provider.transfer(reference); }
        catch (PaymentProvider.ProviderUnavailable unknown) { return; }
        String real = provider.foundReference(reference);
        if (real != null) {
            jdbc.update("UPDATE withdrawal SET provider_reference=? WHERE gate_hash=? AND id=? AND state='sent'", real, gate, id);
            MoneySeals.sealValues(jdbc, gate, MoneySeals.Kind.WITHDRAWAL_REFERENCE, id, real);
        }
        if (status.state() == PaymentProvider.State.PENDING) return;
        boolean[] givenBack = { false };
        settle(() -> {
            givenBack[0] = false;
            String state = jdbc.queryForObject("SELECT state FROM withdrawal WHERE gate_hash=? AND id=? FOR UPDATE", String.class, gate, id);
            if (!"sent".equals(state)) return;
            Instant now = now();
            if (status.state() == PaymentProvider.State.FAILED) {
                reverse(id, now);
                givenBack[0] = true;
            } else {
                sent(jdbc, gate, id, provider.name(), now);
                jdbc.update("UPDATE withdrawal SET state='succeeded',settled_at=? WHERE gate_hash=? AND id=?", sql(now), gate, id);
            }
        });
        if (givenBack[0]) refusedWithdrawal.accept("failed_later");
    }

    // ---- Provider notifications ----

    /** A signed notification is only a reason to look again at the payments and withdrawals it mentions. */
    public void notification(byte[] body, java.util.function.UnaryOperator<String> header) {
        if (!provider.authentic(body, header)) throw new PaymentException(PaymentException.Code.NOT_AUTHENTIC);
        for (String reference : provider.references(body)) {
            for (String id : jdbc.query("SELECT id FROM payment WHERE gate_hash=? AND (provider_reference=? OR id=?)",
                    (rs, n) -> rs.getString(1), gate, reference, reference)) refreshPayment(id);
            for (String id : jdbc.query("SELECT id FROM withdrawal WHERE gate_hash=? AND (provider_reference=? OR id=?)",
                    (rs, n) -> rs.getString(1), gate, reference, reference)) refreshWithdrawal(id);
        }
    }

    // ---- Services ----

    /** The price still to pay for a service of this payer, or null when it cannot be paid now. Locks the row. */
    private Long payable(String purpose, String target, String payer, Instant now) {
        return switch (purpose) {
            // K43: the client pays the price less his launch offer; Ouimoon pays the rest when it is applied.
            // Nothing is paid for a ride, a seat or an offer that is not as the server wrote it: the money stays in the credit.
            case "ride" -> {
                long[] ride = first(jdbc.query("SELECT price_xaf-discount_xaf,discount_xaf FROM ride_reservation WHERE gate_hash=? AND id=? AND client_account_id=? "
                        + "AND state='awaiting_payment' AND hold_expires_at>? FOR UPDATE", (rs, n) -> new long[] { rs.getLong(1), rs.getLong(2) },
                        gate, target, payer, sql(now)));
                yield ride == null || !MoneySeals.genuine(jdbc, gate, MoneySeals.Kind.RIDE, target)
                        || !PromotionService.covers(jdbc, gate, payer, ride[1]) ? null : ride[0];
            }
            case "voyage" -> seatPayable(target, payer, now);
            // K116: the return of something forgotten, at the price the server froze, for its ten minutes, an active driver who does not
            // already bring something back to somebody else.
            case "return" -> {
                Long price = first(jdbc.query("SELECT r.price_xaf FROM lost_item_return r JOIN identity_account d ON d.gate_hash=r.gate_hash "
                        + "AND d.id=r.driver_account_id AND d.status='ACTIVE' WHERE r.gate_hash=? AND r.id=? AND r.client_account_id=? "
                        + "AND r.state='priced' AND r.price_expires_at>? AND NOT EXISTS (SELECT 1 FROM lost_item_return o WHERE o.gate_hash=r.gate_hash "
                        + "AND o.driver_account_id=r.driver_account_id AND o.id<>r.id AND o.state IN ('paid','on_way','arrived')) FOR UPDATE OF r", (rs, n) -> rs.getLong(1), gate, target, payer, sql(now)));
                yield price == null || !MoneySeals.genuine(jdbc, gate, MoneySeals.Kind.RETURN, target) ? null : price;
            }
            // The price is the one the founder asks for now (21 December 2026), never the figure of the row alone: a purchase left
            // unpaid before a new price, or before the switching off, is not payable any more; the money then stays in the credit.
            case "subscription" -> {
                Long asked = first(jdbc.query("SELECT price_xaf FROM subscription_period WHERE gate_hash=? AND id=? AND account_id=? "
                        + "AND state='awaiting_payment' FOR UPDATE", (rs, n) -> rs.getLong(1), gate, target, payer));
                var policy = com.waka.controls.SubscriptionPolicy.read(jdbc, gate);
                yield asked != null && policy.started(now) && asked == policy.priceXaf() ? asked : null;
            }
            default -> null;
        };
    }

    /**
     * Founder, 13 December 2026: a seat held with a driver withdrawn since is no longer paid; a payment arriving then stays
     * in the client's credit. The same once the car has left his stop or the voyage is ended (15 December 2026): a seat
     * paid after that could be neither taken nor cancelled.
     */
    private Long seatPayable(String target, String payer, Instant now) {
        record Seat(long price, String voyage, int from) { }
        // The voyage before the seat, as a departure or a cancellation by the driver does: one waits for the other.
        jdbc.query("SELECT id FROM voyage WHERE gate_hash=? AND id=(SELECT voyage_id FROM voyage_reservation WHERE gate_hash=? AND id=? "
                + "AND client_account_id=?) FOR UPDATE", (rs, n) -> rs.getString(1), gate, gate, target, payer);
        Seat seat = first(jdbc.query("SELECT r.total_xaf,r.voyage_id,r.from_index FROM voyage_reservation r JOIN voyage v ON v.gate_hash=r.gate_hash AND v.id=r.voyage_id "
                + "WHERE r.gate_hash=? AND r.id=? AND r.client_account_id=? AND r.state='awaiting_payment' AND r.hold_expires_at>? "
                + "AND EXISTS (SELECT 1 FROM driver_application a WHERE a.gate_hash=v.gate_hash AND a.account_id=v.driver_account_id "
                + "AND a.state='approved' AND (a.open_marker=1 OR a.serving_marker=1)) FOR UPDATE OF r",
                (rs, n) -> new Seat(rs.getLong(1), rs.getString(2), rs.getInt(3)), gate, target, payer, sql(now)));
        return seat == null || VoyageLiveService.closed(jdbc, gate, seat.voyage, seat.from, now)
                || !MoneySeals.genuine(jdbc, gate, MoneySeals.Kind.SEAT, target) ? null : seat.price;
    }

    /** Moves money from the payer's pocket to the service and confirms it, with the row locked by {@link #payable}. */
    private void apply(String paymentId, String purpose, String target, String fromPocket, long amount, Instant now) {
        String to = "subscription".equals(purpose) ? Ledger.REVENUE : Ledger.hold(purpose, target);
        // K43: a ride's launch offer completes the hold up to the full price, so the driver's share is unchanged.
        long offer = "ride".equals(purpose) ? jdbc.queryForObject("SELECT discount_xaf FROM ride_reservation WHERE gate_hash=? AND id=?",
                Long.class, gate, target) : 0;
        Ledger.post(jdbc, gate, "apply:" + paymentId, now, List.of(new Ledger.Line(fromPocket, to, amount),
                new Ledger.Line(PromotionService.ACCOUNT, to, offer)));
        switch (purpose) {
            case "ride" -> {
                jdbc.update("UPDATE ride_reservation SET state='confirmed' WHERE gate_hash=? AND id=? AND state='awaiting_payment'", gate, target);
                signals.rideOnceKept(jdbc, gate, target);
            }
            case "voyage" -> jdbc.update("UPDATE voyage_reservation SET state='confirmed' WHERE gate_hash=? AND id=? AND state='awaiting_payment'", gate, target);
            case "return" -> {
                jdbc.update("UPDATE lost_item_return SET state='paid',paid_at=?,changed_at=? WHERE gate_hash=? AND id=? AND state='priced'",
                        sql(now), sql(now), gate, target);
                jdbc.query("SELECT client_account_id,driver_account_id FROM lost_item_return WHERE gate_hash=? AND id=?", (java.sql.ResultSet rs) ->
                        signals.rideOnceKept(UUID.fromString(rs.getString(1)), UUID.fromString(rs.getString(2))), gate, target);
            }
            default -> SubscriptionService.markPaidLocked(jdbc, gate, target, now);
        }
    }

    // ---- Helpers ----

    private void reverse(String id, Instant now) {
        giveBack(jdbc, gate, id, now);
        jdbc.update("UPDATE withdrawal SET state='failed',settled_at=? WHERE gate_hash=? AND id=?", sql(now), gate, id);
    }

    /**
     * What a withdrawal moves comes from the ledger, where it was taken from the pocket, never from the withdrawal's own row:
     * one added or changed by hand gives nothing back. Both do nothing once the money has left or come back.
     */
    static long giveBack(JdbcTemplate jdbc, String gate, String id, Instant now) {
        var taken = onItsWay(jdbc, gate, id);
        return Ledger.post(jdbc, gate, "reversal:" + id, now, taken.stream().map(line -> new Ledger.Line(line.credit(), line.debit(), line.amountXaf())).toList())
                ? taken.stream().mapToLong(Ledger.Line::amountXaf).sum() : 0;
    }
    static long sent(JdbcTemplate jdbc, String gate, String id, String provider, Instant now) {
        String payout = "payout:" + id;
        long amount = onItsWay(jdbc, gate, id).stream().filter(line -> payout.equals(line.credit())).mapToLong(Ledger.Line::amountXaf).sum();
        return Ledger.post(jdbc, gate, payout, now, List.of(new Ledger.Line(payout, "provider:" + provider, amount))) ? amount : 0;
    }
    private static List<Ledger.Line> onItsWay(JdbcTemplate jdbc, String gate, String id) {
        var taken = Ledger.lines(jdbc, gate, "withdrawal:" + id);
        long amount = taken.stream().filter(line -> ("payout:" + id).equals(line.credit())).mapToLong(Ledger.Line::amountXaf).sum();
        return amount > 0 && Ledger.spendable(jdbc, gate, "payout:" + id) >= amount ? taken : List.of();
    }

    /** The provider's reference when the provider gave it for this item, otherwise our own. */
    static String reference(JdbcTemplate jdbc, String gate, MoneySeals.Kind kind, String id, String written) {
        return written == null || MoneySeals.genuine(jdbc, gate, kind, id) ? written : id;
    }

    private static String pocket(String name, String account) {
        return "earnings".equals(name) ? Ledger.earnings(account) : Ledger.account(account);
    }

    /**
     * Fapshi never repeats a lost notification: payments and withdrawals still open after a minute are looked
     * up again. To be called periodically once the service is assembled. One that cannot be read or settled never stops
     * the others: it is tried again at the next round. A provider that does not answer is no failure: the item just waits.
     * Audit of 21 December 2026 (K75): the oldest first, for ever, let fifty stuck payments keep all the others waiting. The
     * ones never looked up, then the least recently looked up, come first. Nothing is ever ended here for having waited.
     */
    public FollowUp refreshPending(int limit) {
        int failed = 0;
        String failure = null;
        for (String id : waiting("payment", "i.state='pending' AND i.provider_reference IS NOT NULL", limit)) {
            try { looked("payment", id); refreshPayment(id); } catch (RuntimeException next) { failed++; failure = next.getClass().getSimpleName(); }
        }
        for (String id : waiting("withdrawal", "i.state='sent'", limit)) {
            try { looked("withdrawal", id); refreshWithdrawal(id); } catch (RuntimeException next) { failed++; failure = next.getClass().getSimpleName(); }
        }
        return new FollowUp(failed, failure);
    }

    private List<String> waiting(String kind, String open, int limit) {
        Instant now = now();
        return jdbc.query("SELECT i.id FROM " + kind + " i LEFT JOIN payment_follow_up f ON f.gate_hash=i.gate_hash AND f.kind=? AND f.item_id=i.id "
                + "WHERE i.gate_hash=? AND " + open + " AND i.created_at<=? AND (i.created_at>? OR f.checked_at IS NULL OR f.checked_at<=?) "
                // MySQL sorts the ones without a line (NULL) first.
                + "ORDER BY f.checked_at,i.created_at,i.id LIMIT ?", (rs, n) -> rs.getString(1),
                kind, gate, sql(now.minusSeconds(60)), sql(now.minus(LONG_WAITED)), sql(now.minus(LONG_WAITED_EVERY)), limit);
    }

    /** Noted before the look-up: one that fails, or stops the server, goes behind the others all the same. */
    private void looked(String kind, String id) {
        var at = sql(now());
        jdbc.update("INSERT INTO payment_follow_up (gate_hash,kind,item_id,checked_at) VALUES (?,?,?,?) ON DUPLICATE KEY UPDATE checked_at=?",
                gate, kind, id, at, at);
    }

    /**
     * Erases the requests counted and the look-ups noted more than two days ago, at most {@code limit} of each; how many.
     * Something still waiting is noted every hour: only the notes of what has ended get that old.
     */
    public int sweep(int limit) {
        var before = sql(now().minus(NOTES_KEPT));
        return jdbc.update("DELETE FROM payment_prompt WHERE gate_hash=? AND asked_at<? LIMIT ?", gate, before, limit)
                + jdbc.update("DELETE FROM payment_follow_up WHERE gate_hash=? AND checked_at<? LIMIT ?", gate, before, limit);
    }

    /** Serializes the money operations of one person. */
    private void lockAccount(String account) {
        jdbc.query("SELECT id FROM identity_account WHERE gate_hash=? AND id=? FOR UPDATE", (rs, n) -> rs.getString(1), gate, account);
    }

    /** A payment asked to the provider names it from the start: finance can credit it even if its reference is lost. */
    private void insert(String id, String actor, String purpose, UUID target, String method, long charged, long credited, int fee,
            int providerCost, String state, String phone, String request, Instant now) {
        jdbc.update("INSERT INTO payment (gate_hash,id,account_id,purpose,target_id,method,charged_xaf,credited_xaf,fee_xaf,expected_provider_cost_xaf,"
                + "state,provider,phone_cipher,key_id,request_mac,created_at,settled_at) VALUES (?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?)",
                gate, id, actor, purpose, target == null ? null : target.toString(), method, charged, credited, fee, providerCost, state,
                "pending".equals(state) ? provider.name() : null, phone == null ? null : crypto.encrypt(phone.getBytes(StandardCharsets.US_ASCII), phoneAad("payment", id)),
                phone == null ? null : crypto.keyId(), request, sql(now), "succeeded".equals(state) ? sql(now) : null);
        MoneySeals.seal(jdbc, gate, MoneySeals.Kind.PAYMENT, id);
    }

    private record Row(String id, String account, String purpose, String target, long charged, long credited, long fee,
            String state, boolean applied, String method, String reference, Instant createdAt, Instant settledAt, String checkoutUrl) { }
    private Row map(java.sql.ResultSet rs, int n) throws java.sql.SQLException {
        return new Row(rs.getString("id"), rs.getString("account_id"), rs.getString("purpose"), rs.getString("target_id"),
                rs.getLong("charged_xaf"), rs.getLong("credited_xaf"), rs.getLong("fee_xaf"), rs.getString("state"), rs.getInt("applied") == 1,
                rs.getString("method"), rs.getString("provider_reference"), instant(rs.getObject("created_at", LocalDateTime.class)),
                instant(rs.getObject("settled_at", LocalDateTime.class)), rs.getString("checkout_url"));
    }
    private Row row(String id) { return first(jdbc.query("SELECT * FROM payment WHERE gate_hash=? AND id=?", this::map, gate, id)); }
    private PaymentView view(String id, boolean replay) {
        Row r = row(id);
        return new PaymentView(UUID.fromString(r.id), r.purpose, r.target == null ? null : UUID.fromString(r.target), r.method,
                (int) r.charged, (int) r.credited, (int) r.fee, r.state, r.applied, r.createdAt, r.settledAt, replay,
                // The provider's page is only useful while the payment waits for the payer.
                "pending".equals(r.state) ? r.checkoutUrl : null);
    }
    private WithdrawalView withdrawalView(String id, boolean replay) {
        return jdbc.query("SELECT * FROM withdrawal WHERE gate_hash=? AND id=?", (rs, n) -> new WithdrawalView(UUID.fromString(id),
                rs.getString("pocket"), rs.getString("method"), rs.getInt("amount_xaf"), rs.getInt("fee_xaf"),
                // "sent" is an internal detail: for the person the withdrawal is still pending.
                "sent".equals(rs.getString("state")) ? "pending" : rs.getString("state"),
                instant(rs.getObject("created_at", LocalDateTime.class)), instant(rs.getObject("settled_at", LocalDateTime.class)), replay),
                gate, id).getFirst();
    }
    private static String kind(String journal, boolean in) {
        String prefix = journal.substring(0, journal.indexOf(':'));
        return switch (prefix) {
            case "payment" -> "deposit";
            case "apply" -> "service_payment";
            // A seat's money: part of it at boarding, given back when its passenger is refunded (22 December 2026).
            case "advance", "advance-back" -> in ? "settlement" : "other";
            case "release" -> in ? "settlement" : "service_payment";
            case "withdrawal" -> "withdrawal";
            case "reversal" -> "withdrawal_reversed";
            default -> "other";
        };
    }
    private static String phone(String phone) {
        try { return CameroonMobilePhoneFormat.normalize(phone); }
        catch (IllegalArgumentException invalid) { throw invalid(); }
    }
    private byte[] phoneAad(String kind, String id) { return ProfileCrypto.aad("waka-" + kind + "-phone-v1", gate, id, crypto.keyId()); }
    private static String description(String purpose) {
        return switch (purpose) {
            case "ride" -> "Course Ouimoon";
            case "voyage" -> "Voyage Ouimoon";
            case "return" -> "Retour objet Ouimoon";
            case "subscription" -> "Abonnement chauffeur Ouimoon";
            default -> "Credit Ouimoon";
        };
    }
    /** Ceiling of thousandths of amount, in whole francs. */
    static int perMilleUp(long amount, int perMille) { return (int) ((amount * perMille + 999) / 1000); }

    /** What the provider takes, as Ouimoon counts it today (K108). */
    private ProviderRates rates() { return RatesInForce.of(jdbc, gate, provider.name()); }
    private static <T> T first(List<T> rows) { return rows.isEmpty() ? null : rows.getFirst(); }
    private Instant now() { return micros(clock.instant()); }
    private static Instant micros(Instant value) { return value.truncatedTo(ChronoUnit.MICROS); }
    private static Instant instant(LocalDateTime value) { return value == null ? null : value.toInstant(ZoneOffset.UTC); }
    private static LocalDateTime sql(Instant value) { return LocalDateTime.ofInstant(value, ZoneOffset.UTC); }
    private static PaymentException invalid() { return new PaymentException(PaymentException.Code.INVALID_REQUEST); }
    @Override public String toString() { return "PaymentService[REDACTED]"; }
}
