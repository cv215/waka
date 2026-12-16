package com.waka.referrals;

import com.waka.finance.Ledger;
import com.waka.finance.MoneySeals;
import java.sql.SQLException;
import java.time.Clock;
import java.time.Instant;
import java.time.LocalDateTime;
import java.time.ZoneOffset;
import java.time.temporal.ChronoUnit;
import java.util.List;
import java.util.Objects;
import java.util.Set;
import org.springframework.dao.PessimisticLockingFailureException;
import org.springframework.jdbc.core.JdbcTemplate;
import org.springframework.transaction.PlatformTransactionManager;
import org.springframework.transaction.TransactionDefinition;
import org.springframework.transaction.support.TransactionTemplate;

/**
 * Founder, 6 December 2026 (« sans signalement sur une course, le solde de parrainage est validé après 4 h »), then
 * (« Tout le jour versé à 4 h »): a day's held referral bonuses are paid all together the next day at 04:00 in Douala,
 * once every ride of that day is past its payment-dispute window (at most 4 hours). A run at instant t takes the latest
 * boundary B at or before t ({@link ReferralBonuses#lastPayout}) and pays each held bonus of a ride that ended before the
 * Douala midnight that opened B's day, when:
 * <ul>
 * <li>its ride's payment-dispute deadline (frozen at the ride's end) is over: {@code dispute_until} at or before B, which
 * is always so for those rides;</li>
 * <li>no payment dispute of the ride is open or contested now, and none was decided or settled after B (a decision after
 * the boundary waits for the next one);</li>
 * <li>no refund of the ride waits for FINANCE (only a payment dispute asks one);</li>
 * <li>the ride was not refunded in full: such a refund cancels the held bonus in its own transaction.</li>
 * </ul>
 * So the pending total shows all of a day's bonuses from the next midnight, and the 04:00 payout pays them together: it
 * never tells at what hour of its day a referee's ride ended (review 7, M2).
 *
 * The run is made at start-up and every minute, so a boundary missed while the server was stopped is caught up at the
 * next run, paid on the run's own day. Each bonus is paid in its own transaction, under its referrer's lock and its own,
 * in its own journal ({@link ReferralBonuses#PAYOUT_JOURNAL}): two servers, a retry or a restart pay it once.
 *
 * Review 7, M1 and L2 (6 December 2026): the run is outside the session gate, so it orders itself against the people
 * and agents writing on the same ride. Its transaction reads committed data (READ COMMITTED: no read sees an older
 * snapshot), and it takes the ride's row then the ride's payment disputes with a shared lock, without waiting: a report,
 * a decision or a refund in progress on the ride makes this bonus wait for the next run, and none can start on the ride
 * until the bonus is paid. A report reads the time again once it holds the ride's row, so one that waited for a payout
 * finds its deadline over.
 *
 * Team choice (6 December 2026): a referrer whose account is closing or suspended when his bonus is due keeps it held,
 * paid at the first run after his account is active again; once the account is erased the bonus is cancelled and stays
 * with Ouimoon, as a part with no eligible referrer at the ride's end.
 */
public final class ReferralPayouts {
    /** Bonuses read at a time; a run goes through all of them. */
    private static final int BATCH = 200;
    private static final Set<String> DISPUTE_OPEN = Set.of("open", "contested");

    /**
     * What a run did: the boundary it paid for, the bonuses paid, cancelled (referrer erased) and those that failed. A
     * bonus whose ride was busy is none of these: it is tried again at the next run.
     */
    public record Run(Instant boundary, int paid, int cancelled, int failed) { }
    private enum Outcome { PAID, CANCELLED, WAITING }

    private final JdbcTemplate jdbc;
    private final TransactionTemplate transaction;
    private final String gate;
    private final Clock clock;

    public ReferralPayouts(JdbcTemplate jdbc, PlatformTransactionManager transactions, String gate, Clock clock) {
        this.jdbc = Objects.requireNonNull(jdbc);
        this.transaction = new TransactionTemplate(Objects.requireNonNull(transactions));
        this.transaction.setIsolationLevel(TransactionDefinition.ISOLATION_READ_COMMITTED);
        this.gate = Objects.requireNonNull(gate);
        this.clock = Objects.requireNonNull(clock);
    }

    /** Pays every held bonus due at the latest 04:00 boundary; a bonus that fails is tried again at the next run. */
    public Run payDue() {
        Instant now = clock.instant().truncatedTo(ChronoUnit.MICROS);
        Instant boundary = ReferralBonuses.lastPayout(now);
        // The rides of the day before the boundary's day, all together.
        Instant dayStart = ReferralBonuses.day(boundary);
        int paid = 0, cancelled = 0, failed = 0;
        LocalDateTime afterDeadline = null;
        String afterId = "";
        while (true) {
            // Every held bonus of those rides whose deadline is over and whose referrer is active or erased, in a stable
            // order (deadline, id), a batch at a time: one that must wait never hides the ones after it.
            var due = jdbc.query("SELECT b.id,b.dispute_until FROM referral_bonus b JOIN identity_account a ON a.gate_hash=b.gate_hash "
                    + "AND a.id=b.beneficiary_account_id WHERE b.gate_hash=? AND b.state='HELD' AND b.dispute_until<=? AND b.ride_ended_at<? "
                    + "AND a.status IN ('ACTIVE','DELETED') "
                    + (afterDeadline == null ? "" : "AND (b.dispute_until>? OR (b.dispute_until=? AND b.id>?)) ")
                    + "ORDER BY b.dispute_until,b.id LIMIT " + BATCH,
                    (rs, n) -> new Object[] { rs.getString(1), rs.getObject(2, LocalDateTime.class) },
                    afterDeadline == null ? new Object[] { gate, sql(boundary), sql(dayStart) }
                            : new Object[] { gate, sql(boundary), sql(dayStart), afterDeadline, afterDeadline, afterId });
            for (Object[] bonus : due) {
                try {
                    Outcome outcome = transaction.execute(status -> pay((String) bonus[0], boundary, dayStart, now));
                    if (outcome == Outcome.PAID) paid++;
                    else if (outcome == Outcome.CANCELLED) cancelled++;
                } catch (RuntimeException failure) {
                    // Its ride or one of its disputes is being written right now: tried again at the next run.
                    if (!busy(failure)) failed++;
                }
            }
            if (due.size() < BATCH) break;
            afterDeadline = (LocalDateTime) due.getLast()[1];
            afterId = (String) due.getLast()[0];
        }
        return new Run(boundary, paid, cancelled, failed);
    }

    /** One bonus, in its own transaction: its referrer's row, its own row, then the ride's row and payment disputes. */
    private Outcome pay(String id, Instant boundary, Instant dayStart, Instant now) {
        var owner = jdbc.queryForList("SELECT beneficiary_account_id FROM referral_bonus WHERE gate_hash=? AND id=?", String.class, gate, id);
        if (owner.isEmpty()) return Outcome.WAITING;
        String referrer = owner.getFirst();
        String status = ReferralBonuses.lockInOrder(jdbc, gate, List.of(referrer)).get(referrer);
        var rows = jdbc.query("SELECT ride_id,amount_xaf,state,dispute_until,ride_ended_at FROM referral_bonus WHERE gate_hash=? AND id=? FOR UPDATE",
                (rs, n) -> new Object[] { rs.getString(1), rs.getLong(2), rs.getString(3), rs.getObject(4, LocalDateTime.class),
                        rs.getObject(5, LocalDateTime.class) }, gate, id);
        if (rows.isEmpty() || !"HELD".equals(rows.getFirst()[2])) return Outcome.WAITING;
        if (((LocalDateTime) rows.getFirst()[3]).toInstant(ZoneOffset.UTC).isAfter(boundary)) return Outcome.WAITING;
        if (!((LocalDateTime) rows.getFirst()[4]).toInstant(ZoneOffset.UTC).isBefore(dayStart)) return Outcome.WAITING;
        String ride = (String) rows.getFirst()[0];
        long amount = (Long) rows.getFirst()[1];
        if (status == null || "DELETED".equals(status)) {
            jdbc.update("UPDATE referral_bonus SET state='CANCELLED',cancelled_at=?,cancel_reason='REFERRER_GONE' WHERE gate_hash=? AND id=? AND state='HELD'",
                    sql(now), gate, id);
            return Outcome.CANCELLED;
        }
        if (!"ACTIVE".equals(status)) return Outcome.WAITING;
        // Review 7, M1 and L2: the ride's row, then its payment disputes, with a shared lock taken without waiting. A
        // report holds the ride's row, a decision or a refund the dispute's: one in progress makes this bonus wait for the
        // next run (the lock is refused at once), and none can start on the ride before this transaction ends. Waiting
        // here could cross a decision, which locks the dispute before the ride.
        jdbc.queryForList("SELECT id FROM ride_reservation WHERE gate_hash=? AND id=? FOR SHARE NOWAIT", String.class, gate, ride);
        var disputes = jdbc.queryForList("SELECT state FROM incident WHERE gate_hash=? AND ride_reservation_id=? AND category='payment' FOR SHARE NOWAIT",
                String.class, gate, ride);
        if (disputes.stream().anyMatch(DISPUTE_OPEN::contains)) return Outcome.WAITING;
        if (!disputes.isEmpty()) {
            // Read committed: what every decision and refund committed before the locks above wrote is seen.
            Integer waiting = jdbc.queryForObject("SELECT COUNT(*) FROM refund_request WHERE gate_hash=? AND ride_reservation_id=? AND state='pending'",
                    Integer.class, gate, ride);
            if (waiting != null && waiting > 0) return Outcome.WAITING;
            Integer late = jdbc.queryForObject("SELECT COUNT(*) FROM incident_message m JOIN incident i ON i.gate_hash=m.gate_hash AND i.id=m.incident_id "
                    + "WHERE i.gate_hash=? AND i.ride_reservation_id=? AND i.category='payment' "
                    + "AND m.kind IN ('decision','refund_granted','refund_charged','refund_refused') AND m.created_at>?",
                    Integer.class, gate, ride, sql(boundary));
            if (late != null && late > 0) return Outcome.WAITING;
        }
        // A bonus added or changed by hand in the database is written without a seal: never spent, never withdrawn.
        if (!Ledger.post(jdbc, gate, ReferralBonuses.PAYOUT_JOURNAL + id, now,
                List.of(new Ledger.Line(Ledger.REVENUE, Ledger.earnings(referrer), amount)), MoneySeals.genuine(jdbc, gate, MoneySeals.Kind.BONUS, id))) {
            throw new IllegalStateException("REFERRAL_PAYOUT_EXISTS");
        }
        // payout_midnight (V56) holds the boundary the bonus was paid for.
        jdbc.update("UPDATE referral_bonus SET state='PAID',paid_at=?,payout_midnight=? WHERE gate_hash=? AND id=? AND state='HELD'",
                sql(now), sql(boundary), gate, id);
        return Outcome.PAID;
    }

    /**
     * A lock refused at once (MySQL 3572, which the driver reports as a plain SQLException) or not acquired: the row is
     * being written by someone else, which is no failure of the run.
     */
    public static boolean busy(Throwable failure) {
        for (Throwable cause = failure; cause != null; cause = cause.getCause()) {
            if (cause instanceof PessimisticLockingFailureException) return true;
            if (cause instanceof SQLException refused && refused.getErrorCode() == LOCK_REFUSED_AT_ONCE) return true;
        }
        return false;
    }
    private static final int LOCK_REFUSED_AT_ONCE = 3572;

    private static LocalDateTime sql(Instant value) { return LocalDateTime.ofInstant(value, ZoneOffset.UTC); }
    @Override public String toString() { return "ReferralPayouts[REDACTED]"; }
}
