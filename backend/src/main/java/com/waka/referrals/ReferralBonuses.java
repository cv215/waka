package com.waka.referrals;

import com.waka.finance.Ledger;
import com.waka.finance.MoneySeals;
import java.time.Instant;
import java.time.LocalDateTime;
import java.time.LocalTime;
import java.time.ZoneId;
import java.time.ZoneOffset;
import java.time.ZonedDateTime;
import java.time.temporal.ChronoUnit;
import java.util.ArrayList;
import java.util.Collection;
import java.util.Comparator;
import java.util.LinkedHashMap;
import java.util.List;
import java.util.Map;
import java.util.Objects;
import java.util.Set;
import java.util.TreeMap;
import java.util.TreeSet;
import java.util.UUID;
import org.springframework.jdbc.core.JdbcTemplate;

/**
 * R03/R05/R12: who is owed a referral bonus when a paid city ride ends, decided once inside the ride's transaction,
 * and what a referrer may learn of the bonuses he received (totals only, never the referee's trips or identity).
 *
 * A referrer is owed a part for a referee X when: X has a referral link; the referrer's account is ACTIVE (team choice
 * of 5 December 2026: a closing, deleted or disabled referrer gets nothing, the part stays with Ouimoon); the referrer
 * is not a party to the ride (team choice against fabricated rides); and the ride ends strictly before the end of X's
 * window. The window starts at X's first completed paid service in any role (a finished city ride, as client or driver,
 * or a boarded voyage, as client or as its driver) and lasts twelve calendar months in Douala. Voyages give no bonus
 * (R12), nor does a ride totally free for its client (R05). The amounts themselves come from the pricing engine (R03).
 * A bonus line in the referrer's wallet carries the day only ({@link #day}), never the time the referee's ride ended.
 *
 * Founder, 6 December 2026: the bonuses are held at the ride's end ({@link #hold}) and paid by {@link ReferralPayouts}.
 * Founder, 6 December 2026 (« Tout le jour versé à 4 h »): a day's bonuses are paid all together the next day at 04:00 in
 * Douala ({@link #payoutOf}), when every ride of the day is past its payment-dispute window (at most 4 hours), unless a
 * payment dispute of the ride holds them; a refund of the whole price before that cancels them, after it takes them back
 * within the referrer's earnings ({@link #fullRefund}). So neither the pending total nor the payout tells at what hour of
 * its day a referee's ride ended.
 */
public final class ReferralBonuses {
    /** R05 calendar: months are counted on the Cameroon calendar. */
    public static final ZoneId CALENDAR = ZoneId.of("Africa/Douala");
    public static final int WINDOW_MONTHS = 12;
    /**
     * Founder, 6 December 2026 (« Reprendre si tout remboursé »): the journal that takes back the bonuses paid on a ride
     * refunded in full, followed by the ride's id. One per ride: it can be posted only once. Since V56 it never takes more
     * than the referrer's earnings hold (the rest is Ouimoon's loss).
     */
    public static final String REVERSAL_JOURNAL = "referral-reversal:ride:";

    private ReferralBonuses() { }

    /**
     * The end of a referee's window: twelve calendar months after his first service, on the Douala calendar. A day that
     * does not exist in the arrival month becomes its last valid day (29 February gives 28 February). A ride ending
     * exactly at this instant no longer gives a bonus.
     */
    public static Instant windowEnd(Instant firstService) {
        return Objects.requireNonNull(firstService).atZone(CALENDAR).plusMonths(WINDOW_MONTHS).toInstant();
    }

    /** The day of {@code at} on the Douala calendar (its midnight there): what a bonus line shows instead of the time. */
    public static Instant day(Instant at) {
        return Objects.requireNonNull(at).atZone(CALENDAR).truncatedTo(ChronoUnit.DAYS).toInstant();
    }

    /**
     * The account's earliest completed paid service in any role, or null: a finished city ride (as client or driver) or
     * a boarded voyage (as client or as the voyage's driver). Also closes the window to attach a referrer (R12).
     */
    public static Instant firstService(JdbcTemplate jdbc, String gate, String account) {
        return jdbc.query("SELECT MIN(ended_at) FROM ride_reservation WHERE gate_hash=? AND client_account_id=? AND state='finished' "
                + "UNION ALL SELECT MIN(ended_at) FROM ride_reservation WHERE gate_hash=? AND driver_account_id=? AND state='finished' "
                + "UNION ALL SELECT MIN(boarded_at) FROM voyage_reservation WHERE gate_hash=? AND client_account_id=? AND state='boarded' "
                + "UNION ALL SELECT MIN(r.boarded_at) FROM voyage_reservation r JOIN voyage v ON v.gate_hash=r.gate_hash AND v.id=r.voyage_id "
                + "WHERE r.gate_hash=? AND v.driver_account_id=? AND r.state='boarded'",
                (rs, n) -> rs.getObject(1, LocalDateTime.class), gate, account, gate, account, gate, account, gate, account)
                .stream().filter(Objects::nonNull).min(Comparator.naturalOrder()).map(at -> at.toInstant(ZoneOffset.UTC)).orElse(null);
    }

    /** The referrers owed a part at the end of a ride: the client's (Bclient) and the driver's (Bchauffeur), or null. */
    public record Referrers(String client, String driver) { }

    /**
     * Inside the transaction of a ride ending at {@code end} (already recorded as finished): the referrers of its client
     * ({@code payer}) and of its {@code driver} owed a part. {@code paidByClientXaf} is what the client paid himself (the
     * price less the launch offer): R05 gives no bonus for a totally free ride, so nothing is owed when it is 0 or less.
     *
     * Lock order, the same for every transaction that pays a referral bonus or attaches a referrer:
     * (1) the session gate and the actor's own account, taken by every authenticated operation;
     * (2) for a finishing ride, the client's account before the ride's row (see the ride service), then the ride's row;
     * (3) the referees, that is the ride's client and driver, in ascending id order ({@link #lockInOrder});
     * (4) the referrers, in ascending id order, before any of their eligibility is read.
     * A referee's link changes only under his account's lock ({@link PersistentReferralService#attach}), so once (3) is
     * held no referrer can be attached during the ride; taking (4) in id order means two finishes whose referrers are
     * crossed never wait on each other. The referrers' rows stay locked, so none can close while money reaches him.
     * (5) Then the bonuses' rows ({@link #bonusesLocked}). The payout run locks one referrer's row, then his bonus's row,
     * then the ride's row and its payment disputes, both shared and without waiting (review 7, M1 and L2): the same order,
     * with nothing taken before, and a ride or a dispute busy at that moment is tried again at the next run.
     */
    public static Referrers eligibleReferrersLocked(JdbcTemplate jdbc, String gate, String payer, String driver, long paidByClientXaf, Instant end) {
        lockInOrder(jdbc, gate, List.of(payer, driver));
        // R05: no bonus for a course totally free for the client; both parts stay with Ouimoon.
        if (paidByClientXaf <= 0) return new Referrers(null, null);
        Set<String> parties = Set.of(payer, driver);
        String clientReferrer = referrer(jdbc, gate, payer, parties), driverReferrer = referrer(jdbc, gate, driver, parties);
        var referrers = new ArrayList<String>();
        if (clientReferrer != null) referrers.add(clientReferrer);
        if (driverReferrer != null) referrers.add(driverReferrer);
        Map<String, String> status = lockInOrder(jdbc, gate, referrers);
        return new Referrers(eligible(jdbc, gate, payer, clientReferrer, status, end), eligible(jdbc, gate, driver, driverReferrer, status, end));
    }

    /**
     * Locks the given accounts' rows in ascending id order (each one once) and returns their status, null for an account
     * that does not exist. The order is what keeps two transactions locking the same accounts from waiting on each other.
     */
    static Map<String, String> lockInOrder(JdbcTemplate jdbc, String gate, Collection<String> accounts) {
        var status = new LinkedHashMap<String, String>();
        for (String account : new TreeSet<>(accounts)) {
            var rows = jdbc.queryForList("SELECT status FROM identity_account WHERE gate_hash=? AND id=? FOR UPDATE", String.class, gate, account);
            status.put(account, rows.isEmpty() ? null : rows.getFirst());
        }
        return status;
    }

    /** The referee's referrer, or null; team choice: never a party to this ride (no part for one's own ride). */
    private static String referrer(JdbcTemplate jdbc, String gate, String referee, Set<String> parties) {
        var links = jdbc.queryForList("SELECT referrer_account_id FROM referral_link WHERE gate_hash=? AND account_id=?", String.class, gate, referee);
        // A link put by hand in the database gives no bonus.
        return links.isEmpty() || parties.contains(links.getFirst()) || !MoneySeals.genuine(jdbc, gate, MoneySeals.Kind.REFERRER, referee) ? null
                : links.getFirst();
    }

    /** The referrer when his account is ACTIVE and the ride ends strictly before the end of the referee's window. */
    private static String eligible(JdbcTemplate jdbc, String gate, String referee, String referrer, Map<String, String> status, Instant end) {
        if (referrer == null || !"ACTIVE".equals(status.get(referrer))) return null;
        Instant first = firstService(jdbc, gate, referee);
        return first == null || !end.isBefore(windowEnd(first)) ? null : referrer;
    }

    /** What a referrer sees: the total received and the number of rides that paid him a bonus (one each). */
    public record Received(long bonusesXaf, int bonusCount) { }

    /**
     * Founder, 6 December 2026: the journal that pays one held bonus, followed by the bonus's id. One per bonus, from
     * Ouimoon's revenue (where the whole commission went at the ride's end) to the referrer's earnings.
     */
    public static final String PAYOUT_JOURNAL = "referral-bonus:";

    /**
     * Founder, 6 December 2026 (« sans signalement sur une course, le solde de parrainage est validé après 4 h », « Versé
     * le mardi à 0 h »): inside the transaction of a ride just finished, under the referrers' locks, each bonus owed is
     * held, nothing is posted. One row per referrer, both parts together when he referred both the client and the driver
     * of the ride; a part of 0 is nothing owed. The ride's end and its payment-dispute deadline are copied on the row and
     * never change. {@link ReferralPayouts} pays it with the other bonuses of its day, the next day at 04:00 in Douala
     * (« Tout le jour versé à 4 h »).
     */
    public static void hold(JdbcTemplate jdbc, String gate, String rideId, String clientReferrer, long clientPartXaf, String driverReferrer,
            long driverPartXaf, Instant endedAt, Instant disputeUntil) {
        Map<String, Long> owed = new TreeMap<>();
        if (clientReferrer != null && clientPartXaf > 0) owed.merge(clientReferrer, clientPartXaf, Long::sum);
        if (driverReferrer != null && driverPartXaf > 0) owed.merge(driverReferrer, driverPartXaf, Long::sum);
        if (owed.isEmpty()) return;
        boolean genuine = MoneySeals.genuine(jdbc, gate, MoneySeals.Kind.RIDE, rideId);
        for (var bonus : owed.entrySet()) {
            String id = UUID.randomUUID().toString();
            jdbc.update("INSERT INTO referral_bonus (gate_hash,id,ride_id,beneficiary_account_id,amount_xaf,state,ride_ended_at,dispute_until,held_at) "
                    + "VALUES (?,?,?,?,?,'HELD',?,?,?)", gate, id, rideId, bonus.getKey(), bonus.getValue(),
                    sql(endedAt), sql(disputeUntil), sql(endedAt));
            if (genuine) MoneySeals.seal(jdbc, gate, MoneySeals.Kind.BONUS, id);
        }
    }

    /**
     * Founder, 6 December 2026 (« Tout le jour versé à 4 h »): the payout boundary, each day at 04:00 in Douala (03:00
     * UTC, no summer time there). It is the longest payment-dispute window ({@code DisputeWindow.MAX_HOURS}) after
     * midnight, so every ride of the day before is past its window by then.
     */
    public static final LocalTime PAYOUT_TIME = LocalTime.of(4, 0);

    /** The latest payout boundary at or before {@code at}: the payout that a run at {@code at} makes. */
    public static Instant lastPayout(Instant at) {
        ZonedDateTime boundary = Objects.requireNonNull(at).atZone(CALENDAR).toLocalDate().atTime(PAYOUT_TIME).atZone(CALENDAR);
        return (boundary.toInstant().isAfter(at) ? boundary.minusDays(1) : boundary).toInstant();
    }

    /** The next payout boundary strictly after {@code at}: what {@code nextPayoutAt} shows. */
    public static Instant nextPayout(Instant at) { return lastPayout(at).atZone(CALENDAR).plusDays(1).toInstant(); }

    /** The boundary that pays a bonus of a ride ended at {@code rideEnd} when nothing holds it: 04:00 the next day in Douala. */
    public static Instant payoutOf(Instant rideEnd) {
        return Objects.requireNonNull(rideEnd).atZone(CALENDAR).toLocalDate().plusDays(1).atTime(PAYOUT_TIME).atZone(CALENDAR).toInstant();
    }

    /**
     * The referral bonuses the account received: those paid, less what was taken back after a full refund of their ride
     * (review 7, L6: a take-back within what his earnings held leaves him the rest, which still counts). One per ride,
     * both parts together when he referred both its client and its driver, counted while any part of it remains. A bonus
     * still held is not counted.
     */
    public static Received received(JdbcTemplate jdbc, String gate, String account) {
        return jdbc.queryForObject("SELECT COUNT(*),COALESCE(SUM(amount_xaf-COALESCE(taken_back_xaf,0)),0) FROM referral_bonus WHERE gate_hash=? "
                + "AND beneficiary_account_id=? AND state='PAID' AND amount_xaf>COALESCE(taken_back_xaf,0)",
                (rs, n) -> new Received(rs.getLong(2), rs.getInt(1)), gate, account);
    }

    /**
     * Founder, 6 December 2026 (« ses paiements en attente sont visibles tous ensemble à partir de 00 h »): the bonuses
     * still held for the account, of the rides that ended before today's Douala midnight. Today's rides are not shown, so
     * the total never tells when a referee's ride ended. From 00:00 to 04:00 it holds all of yesterday's bonuses; after
     * the 04:00 payout, only those a payment dispute still holds (« Tout le jour versé à 4 h »).
     */
    public static long pending(JdbcTemplate jdbc, String gate, String account, Instant now) {
        Long held = jdbc.queryForObject("SELECT COALESCE(SUM(amount_xaf),0) FROM referral_bonus WHERE gate_hash=? AND beneficiary_account_id=? "
                + "AND state='HELD' AND ride_ended_at<?", Long.class, gate, account, sql(day(now)));
        return held == null ? 0 : held;
    }

    /** A bonus of a ride, as the refund that gives back its whole price finds it. */
    public record Bonus(String id, String beneficiary, long amountXaf, String state, boolean takenBack) { }

    /**
     * The bonuses of a ride, held or paid, after their referrers' rows are locked in ascending id order (after the
     * referees', the lock order above), then the bonuses' rows. Empty when the ride owes no bonus.
     */
    public static List<Bonus> bonusesLocked(JdbcTemplate jdbc, String gate, String rideId) {
        lockInOrder(jdbc, gate, jdbc.queryForList("SELECT beneficiary_account_id FROM referral_bonus WHERE gate_hash=? AND ride_id=?",
                String.class, gate, rideId));
        return jdbc.query("SELECT id,beneficiary_account_id,amount_xaf,state,taken_back_at FROM referral_bonus WHERE gate_hash=? AND ride_id=? "
                + "ORDER BY id FOR UPDATE", (rs, n) -> new Bonus(rs.getString(1), rs.getString(2), rs.getLong(3), rs.getString(4),
                rs.getObject(5) != null), gate, rideId);
    }

    /** A paid bonus taken back: what came back from the referrer's earnings, and what Ouimoon lost (never below zero). */
    public record TakenBack(String bonusId, String beneficiary, long takenXaf, long unrecoveredXaf) { }

    /**
     * Founder, 6 December 2026, in the transaction of the refund that gives back everything the client paid for a ride:
     * its held bonuses are cancelled (nothing was posted). A bonus already paid is taken back from its referrer's
     * earnings to Ouimoon's revenue, where it came from, but never below zero: at most what his earnings hold now. What
     * they cannot cover is Ouimoon's loss, recorded on the bonus (and audited by the caller); the referrer owes nothing.
     * One journal per ride ({@link #REVERSAL_JOURNAL}), so it is taken back once. {@code bonuses} comes from
     * {@link #bonusesLocked}. Voyages give no bonus (R12): there is nothing to do on a seat.
     */
    public static List<TakenBack> fullRefund(JdbcTemplate jdbc, String gate, String rideId, List<Bonus> bonuses, Instant now) {
        var lines = new ArrayList<Ledger.Line>();
        var taken = new ArrayList<TakenBack>();
        for (Bonus bonus : bonuses) {
            if ("HELD".equals(bonus.state())) {
                jdbc.update("UPDATE referral_bonus SET state='CANCELLED',cancelled_at=?,cancel_reason='FULL_REFUND' WHERE gate_hash=? AND id=? "
                        + "AND state='HELD'", sql(now), gate, bonus.id());
            } else if ("PAID".equals(bonus.state()) && !bonus.takenBack() && MoneySeals.genuine(jdbc, gate, MoneySeals.Kind.BONUS, bonus.id())) {
                long balance = earningsLocked(jdbc, gate, bonus.beneficiary());
                long back = Math.min(bonus.amountXaf(), Math.max(0, balance));
                lines.add(new Ledger.Line(Ledger.earnings(bonus.beneficiary()), Ledger.REVENUE, back));
                taken.add(new TakenBack(bonus.id(), bonus.beneficiary(), back, bonus.amountXaf() - back));
            }
        }
        if (taken.isEmpty() || !Ledger.post(jdbc, gate, REVERSAL_JOURNAL + rideId, now, lines)) return List.of();
        for (TakenBack back : taken) {
            jdbc.update("UPDATE referral_bonus SET taken_back_at=?,taken_back_xaf=?,unrecovered_xaf=? WHERE gate_hash=? AND id=? AND state='PAID' "
                    + "AND taken_back_at IS NULL", sql(now), back.takenXaf(), back.unrecoveredXaf(), gate, back.bonusId());
        }
        return List.copyOf(taken);
    }

    /**
     * Review 7, L1: the referrer's earnings as they are now, read with a shared lock on their lines, so the read is
     * current whatever the transaction's isolation. A plain read in repeatable read would see the transaction's first
     * snapshot, taken before his account's lock: an erasure committed in between (outside the session gate, under that
     * lock) would be missed and the take-back would leave his earnings below zero.
     */
    static long earningsLocked(JdbcTemplate jdbc, String gate, String account) {
        String pocket = Ledger.earnings(account);
        Long in = jdbc.queryForObject("SELECT COALESCE(SUM(amount_xaf),0) FROM ledger_entry WHERE gate_hash=? AND credit_account=? FOR SHARE",
                Long.class, gate, pocket);
        Long out = jdbc.queryForObject("SELECT COALESCE(SUM(amount_xaf),0) FROM ledger_entry WHERE gate_hash=? AND debit_account=? FOR SHARE",
                Long.class, gate, pocket);
        return in - out;
    }

    private static LocalDateTime sql(Instant value) { return LocalDateTime.ofInstant(value, ZoneOffset.UTC); }
}
