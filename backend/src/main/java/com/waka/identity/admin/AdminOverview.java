package com.waka.identity.admin;

import com.fasterxml.jackson.annotation.JsonInclude;
import com.waka.finance.Ledger;
import com.waka.finance.PromotionService;
import java.time.Duration;
import java.time.Instant;
import java.time.LocalDate;
import java.time.LocalDateTime;
import java.time.ZoneId;
import java.time.ZoneOffset;
import java.time.ZonedDateTime;
import java.util.ArrayList;
import java.util.EnumMap;
import java.util.HashMap;
import java.util.List;
import java.util.Map;
import java.util.Objects;
import java.util.concurrent.ConcurrentHashMap;
import java.util.function.Predicate;
import java.util.function.Supplier;
import org.springframework.jdbc.core.JdbcTemplate;

/**
 * K103 (founder, 26 December 2026: « la première des choses que l'administrateur doit tomber, c'est les statistiques de la
 * plateforme »): the figures at the top of the administration, over 7 days, 30 days or 12 months of Douala, today included,
 * beside the same length of time just before. Two parts, each with its own right:
 * <ul>
 *   <li>people (STATISTICS): the open accounts, drivers and clients apart; who opened Ouimoon during the period; who has not
 *   for 30 days; accounts created and accounts closed; city rides finished, cancelled or without their client, and voyage seats boarded;</li>
 *   <li>money (FINANCE): what belongs to Ouimoon, what it keeps for the people, their sum at the payment provider; what the
 *   period earned; the Mobile Money really received and the withdrawals really sent.</li>
 * </ul>
 * <p>A part the caller has no right to is absent (null), and a caller with neither right is refused. Only numbers and dates
 * leave this class: never a name, an identifier, a place or a phone number.
 * <p>The rights are checked in the administrative transaction, on every call; the figures are read after it, beside the
 * queue of the bookings, one computation at a time, then kept 60 seconds in memory, the two parts apart: the money kept for
 * one is never within reach of a caller without FINANCE. A new Douala day, or a category reset ({@link StatisticsBaselines}),
 * computes them again.
 * <p>{@code before} is null, never a misleading zero, when the time before is not wholly counted: Ouimoon was not open yet
 * ({@code openedOn}), or the category was reset since.
 */
public final class AdminOverview {
    public enum Period {
        WEEK("7d", 7), MONTH("30d", 30), YEAR("1y", 0);
        public final String code;
        private final int days;
        Period(String code, int days) { this.code = code; this.days = days; }
        /** Twelve bars of a month for the year, the current one included; otherwise one per day. */
        LocalDate from(LocalDate today) { return days == 0 ? today.withDayOfMonth(1).minusMonths(11) : today.minusDays(days - 1L); }
        ZonedDateTime before(ZonedDateTime moment) { return days == 0 ? moment.minusYears(1) : moment.minusDays(days); }
        LocalDate bar(LocalDate day) { return days == 0 ? day.withDayOfMonth(1) : day; }
        LocalDate next(LocalDate bar) { return days == 0 ? bar.plusMonths(1) : bar.plusDays(1); }
    }
    static final Duration KEPT = Duration.ofSeconds(60);
    /** « Pas revenus » : no use of Ouimoon for this long. */
    static final int AWAY_DAYS = 30;

    @JsonInclude(JsonInclude.Include.ALWAYS)
    public record Count(long now, Long before) { }
    @JsonInclude(JsonInclude.Include.ALWAYS)
    public record Flow(long count, long xaf, Long countBefore, Long xafBefore) { }
    public record PeopleBar(String day, long newAccounts, long closedAccounts, long ridesFinished, long voyageSeatsBoarded) { }
    public record MoneyBar(String day, long receivedCount, long receivedXaf) { }
    public record People(long accounts, long clients, long drivers, long openedApp, long away, Count newAccounts, Count closedAccounts,
            Count ridesFinished, Count ridesFailed, Count voyageSeatsBoarded, List<PeopleBar> series, List<StatisticsBaselines.Baseline> baselines) { }
    public record Money(long ownXaf, long keptForPeopleXaf, long expectedAtProviderXaf, Count earnedXaf, Flow received, Flow sent,
            List<MoneyBar> series) { }
    @JsonInclude(JsonInclude.Include.ALWAYS)
    public record View(String period, String from, String to, String beforeFrom, String beforeTo, String openedOn, People people, Money money) { }

    private static final ZoneId DOUALA = AdminStatistics.DOUALA;
    private static final String OPEN = "('ACTIVE','DISABLED')";
    private static final String ACCOUNTS = "FROM identity_account WHERE gate_hash=? AND created_at>=? AND created_at<?";
    private static final String CLOSED = "FROM account_deletion WHERE gate_hash=? AND state IN ('closing','erased') AND requested_at>=? AND requested_at<?";
    private static final String RIDES = "FROM ride_reservation WHERE gate_hash=? AND state='finished' AND ended_at>=? AND ended_at<?";
    private static final String FAILED = "FROM ride_reservation WHERE gate_hash=? AND state IN ('cancelled_by_client','cancelled_by_driver','client_absent') "
            + "AND ended_at>=? AND ended_at<?";
    private static final String SEATS = "FROM voyage_reservation WHERE gate_hash=? AND state='boarded' AND boarded_at>=? AND boarded_at<?";
    /** Mobile Money in: what the provider really handed over, whatever it paid for. A fee has its own line: one payment, one journal. */
    private static final String RECEIVED = "debit_account LIKE 'provider:%' AND journal LIKE 'payment:%'";
    private static final String SENT = "credit_account LIKE 'provider:%' AND journal LIKE 'payout:%'";
    /** What a line adds to the two accounts of Ouimoon (its commissions and fees, its offers), or takes from them. */
    private static final String OWN = "(CAST(credit_account IN (?,?) AS SIGNED)-CAST(debit_account IN (?,?) AS SIGNED))*amount_xaf";
    private static final String DURING = "created_at>=? AND created_at<?";
    /**
     * The whole ledger, in the order it was written. Left to itself, MySQL may go through a secondary index and fetch every
     * line apart: 34 seconds instead of 2 or 3 for 307 000 lines, measured on 26 December 2026.
     */
    private static final String LEDGER = " FROM ledger_entry FORCE INDEX (PRIMARY) WHERE gate_hash=?";

    private record Outcome<T>(T value, AdminException.Code refusal) { }
    private record Allowed(Instant now, boolean people, boolean money, Map<StatisticsBaselines.Category, Instant> baselines) { }
    /** The times read: the period up to the end of today, and the one before up to the same moment. */
    private record Times(Period period, Instant now, LocalDate from, LocalDate to, LocalDateTime start, LocalDateTime end,
            LocalDateTime beforeStart, LocalDateTime beforeEnd, LocalDate openedOn, int offset) {
        LocalDate beforeFrom() { return beforeStart.plusSeconds(offset).toLocalDate(); }
        LocalDate beforeTo() { return beforeEnd.plusSeconds(offset).toLocalDate(); }
        /** Whether Ouimoon was open during the whole period before. */
        boolean comparable() { return openedOn != null && !openedOn.isAfter(beforeFrom()); }
    }
    private record Kept<T>(Instant at, LocalDate day, T value) { }

    /** One part's answers, by period. Callers arriving together compute it once. */
    private static final class Shelf<T> {
        private final Map<Period, Kept<T>> kept = new ConcurrentHashMap<>();
        private final Object turn;
        Shelf(Object turn) { this.turn = turn; }
        T take(Period period, Instant now, Predicate<T> valid, Supplier<T> compute) {
            T value = young(period, now, valid);
            if (value != null) return value;
            synchronized (turn) {
                value = young(period, now, valid);
                if (value == null) {
                    value = compute.get();
                    kept.put(period, new Kept<>(now, LocalDate.ofInstant(now, DOUALA), value));
                }
                return value;
            }
        }
        private T young(Period period, Instant now, Predicate<T> valid) {
            Kept<T> entry = kept.get(period);
            if (entry == null || now.isBefore(entry.at()) || !now.isBefore(entry.at().plus(KEPT))) return null;
            return entry.day().equals(LocalDate.ofInstant(now, DOUALA)) && valid.test(entry.value()) ? entry.value() : null;
        }
    }

    private final PersistentAdminService admin;
    private final JdbcTemplate jdbc;
    private final String gate;
    /** One turn for the whole page: it never holds more than one of the connections everybody shares. */
    private final Object turn = new Object();
    private final Shelf<People> people = new Shelf<>(turn);
    private final Shelf<Money> money = new Shelf<>(turn);
    /** The day the first account was made: it never changes once read. */
    private volatile LocalDate openedOn;

    public AdminOverview(PersistentAdminService admin) {
        this.admin = Objects.requireNonNull(admin);
        this.jdbc = admin.jdbc();
        this.gate = admin.gate();
    }

    public View overview(char[] token, String client, char[] adminToken, Period period) {
        if (period == null) throw new AdminException(AdminException.Code.INVALID_REQUEST);
        // The rights first, on every call: a kept part is only ever given to who holds its own right.
        Outcome<Allowed> allowed = admin.withAdmin(token, client, adminToken, null, (session, context) -> {
            boolean seesPeople = context.allows(AdminFunction.STATISTICS), seesMoney = context.allows(AdminFunction.FINANCE);
            if (!seesPeople && !seesMoney) return new Outcome<Allowed>(null, AdminException.Code.NOT_AUTHORIZED);
            return new Outcome<>(new Allowed(context.serverTime(), seesPeople, seesMoney,
                    seesPeople ? StatisticsBaselines.read(jdbc, gate) : Map.of()), null);
        }, code -> new Outcome<Allowed>(null, code));
        if (allowed.refusal() != null) throw new AdminException(allowed.refusal());
        Allowed who = allowed.value();
        Times times = times(period, who.now());
        List<StatisticsBaselines.Baseline> resets = resets(who.baselines());
        People seenPeople = !who.people() ? null : people.take(period, who.now(), one -> one.baselines().equals(resets),
                () -> admin.sessions().afterwards(() -> people(times, who.baselines(), resets)));
        Money seenMoney = !who.money() ? null : money.take(period, who.now(), one -> true,
                () -> admin.sessions().afterwards(() -> money(times)));
        return new View(period.code, times.from().toString(), times.to().toString(), times.beforeFrom().toString(), times.beforeTo().toString(),
                times.openedOn() == null ? null : times.openedOn().toString(), seenPeople, seenMoney);
    }

    private Times times(Period period, Instant now) {
        ZonedDateTime moment = now.atZone(DOUALA);
        LocalDate to = moment.toLocalDate(), from = period.from(to);
        ZonedDateTime start = from.atStartOfDay(DOUALA);
        if (openedOn == null) {
            LocalDateTime first = jdbc.queryForObject("SELECT MIN(created_at) FROM identity_account WHERE gate_hash=?", LocalDateTime.class, gate);
            if (first != null) openedOn = LocalDate.ofInstant(first.toInstant(ZoneOffset.UTC), DOUALA);
        }
        return new Times(period, now, from, to, sql(start.toInstant()), sql(to.plusDays(1).atStartOfDay(DOUALA).toInstant()),
                sql(period.before(start).toInstant()), sql(period.before(moment).toInstant()), openedOn,
                // Douala keeps UTC+1 all year: the day of a UTC instant is the date of the instant moved by this offset.
                DOUALA.getRules().getOffset(now).getTotalSeconds());
    }

    /** The resets of the figures shown here, and only those: the others belong to the pages that show them. */
    private static List<StatisticsBaselines.Baseline> resets(Map<StatisticsBaselines.Category, Instant> moments) {
        Map<StatisticsBaselines.Category, Instant> own = new EnumMap<>(StatisticsBaselines.Category.class);
        for (var category : List.of(StatisticsBaselines.Category.ACCOUNTS, StatisticsBaselines.Category.RIDES, StatisticsBaselines.Category.VOYAGES)) {
            if (moments.get(category) != null) own.put(category, moments.get(category));
        }
        return StatisticsBaselines.view(own);
    }

    // ---- People and rides ----

    private People people(Times t, Map<StatisticsBaselines.Category, Instant> resets, List<StatisticsBaselines.Baseline> shown) {
        long accounts = one("SELECT COUNT(*) FROM identity_account WHERE gate_hash=? AND status IN " + OPEN, gate);
        // The same drivers as « Personnes »: a file accepted and still in force.
        long drivers = one("SELECT COUNT(DISTINCT a.id) FROM driver_application d JOIN identity_account a ON a.gate_hash=d.gate_hash AND a.id=d.account_id "
                + "WHERE d.gate_hash=? AND d.state='approved' AND (d.open_marker=1 OR d.serving_marker=1) AND a.status IN " + OPEN, gate);
        long opened = one("SELECT COUNT(DISTINCT s.account_id) FROM identity_session s JOIN identity_account a ON a.gate_hash=s.gate_hash AND a.id=s.account_id "
                + "WHERE s.gate_hash=? AND s.last_seen_at>=? AND a.status IN " + OPEN, gate, t.start());
        LocalDateTime gone = sql(t.now().minus(Duration.ofDays(AWAY_DAYS)));
        long away = one("SELECT COUNT(*) FROM identity_account a WHERE a.gate_hash=? AND a.status='ACTIVE' AND a.created_at<? AND NOT EXISTS "
                + "(SELECT 1 FROM identity_session s WHERE s.gate_hash=a.gate_hash AND s.account_id=a.id AND s.last_seen_at>=?)", gate, gone, gone);

        Measure made = measure("COUNT(*)", "created_at", ACCOUNTS, t, resets.get(StatisticsBaselines.Category.ACCOUNTS));
        Measure closed = measure("COUNT(*)", "requested_at", CLOSED, t, null);
        Measure rides = measure("COUNT(*)", "ended_at", RIDES, t, resets.get(StatisticsBaselines.Category.RIDES));
        Measure failed = measure("COUNT(*)", "ended_at", FAILED, t, resets.get(StatisticsBaselines.Category.RIDES));
        Measure seats = measure("SUM(seats)", "boarded_at", SEATS, t, resets.get(StatisticsBaselines.Category.VOYAGES));
        List<PeopleBar> series = new ArrayList<>();
        for (LocalDate bar : bars(t)) series.add(new PeopleBar(bar.toString(), made.at(bar), closed.at(bar), rides.at(bar), seats.at(bar)));
        return new People(accounts, accounts - drivers, drivers, opened, away, made.count(), closed.count(), rides.count(), failed.count(), seats.count(),
                List.copyOf(series), shown);
    }

    /** What a measure gives per bar and before; {@code before} is null when the time before is not wholly counted. */
    private record Measure(Map<LocalDate, Long> bars, Long before) {
        long at(LocalDate bar) { return bars.getOrDefault(bar, 0L); }
        Count count() { return new Count(bars.values().stream().mapToLong(Long::longValue).sum(), before); }
    }

    private Measure measure(String what, String column, String from, Times t, Instant reset) {
        LocalDateTime since = reset == null ? null : sql(reset);
        LocalDateTime start = since != null && since.isAfter(t.start()) ? since : t.start();
        boolean whole = t.comparable() && (since == null || !since.isAfter(t.beforeStart()));
        Long before = whole ? (Long) one("SELECT " + what + " " + from, gate, t.beforeStart(), t.beforeEnd()) : null;
        Map<LocalDate, Long> bars = new HashMap<>();
        jdbc.query("SELECT DATE(TIMESTAMPADD(SECOND,?," + column + ")) AS d," + what + " " + from + " GROUP BY d",
                rs -> { bars.merge(t.period().bar(rs.getObject(1, LocalDate.class)), rs.getLong(2), Long::sum); }, t.offset(), gate, start, t.end());
        return new Measure(bars, before);
    }

    // ---- Money ----

    /** Two readings of the ledger, whatever the figures: it only grows, and one reading per figure would cost ten. */
    private Money money(Times t) {
        boolean whole = t.comparable();
        List<Object> arguments = new ArrayList<>();
        Object[] accounts = { Ledger.REVENUE, PromotionService.ACCOUNT, Ledger.REVENUE, PromotionService.ACCOUNT };
        arguments.addAll(List.of(accounts));
        for (var span : List.of(List.of(t.start(), t.end()), List.of(t.beforeStart(), t.beforeEnd()))) {
            arguments.addAll(span);
            arguments.addAll(List.of(accounts));
            for (int part = 0; part < 4; part++) arguments.addAll(span);
        }
        arguments.add(gate);
        // Every line moves an amount from one account to another: what the provider holds is somebody's, Ouimoon's or the people's.
        long[] sums = jdbc.queryForObject("SELECT SUM(" + OWN + "),SUM((CAST(debit_account LIKE 'provider:%' AS SIGNED)"
                + "-CAST(credit_account LIKE 'provider:%' AS SIGNED))*amount_xaf)," + SPAN + "," + SPAN + LEDGER,
                (rs, n) -> { long[] all = new long[12]; for (int at = 0; at < all.length; at++) all[at] = rs.getLong(at + 1); return all; }, arguments.toArray());
        long own = sums[0], expected = sums[1];
        Map<LocalDate, long[]> bars = new HashMap<>();
        jdbc.query("SELECT DATE(TIMESTAMPADD(SECOND,?,created_at)) AS d,COUNT(DISTINCT journal),SUM(amount_xaf)" + LEDGER + " AND "
                + RECEIVED + " AND " + DURING + " GROUP BY d", rs -> {
            long[] bar = bars.computeIfAbsent(t.period().bar(rs.getObject(1, LocalDate.class)), day -> new long[2]);
            bar[0] += rs.getLong(2); bar[1] += rs.getLong(3);
        }, t.offset(), gate, t.start(), t.end());
        List<MoneyBar> series = new ArrayList<>();
        long[] none = new long[2];
        for (LocalDate bar : bars(t)) {
            long[] value = bars.getOrDefault(bar, none);
            series.add(new MoneyBar(bar.toString(), value[0], value[1]));
        }
        // A span gives, in this order: what Ouimoon earned, received (count, amount), sent (count, amount).
        return new Money(own, expected - own, expected, new Count(sums[2], whole ? (Long) sums[7] : null), flow(sums, 3, whole), flow(sums, 5, whole),
                List.copyOf(series));
    }

    /**
     * What one span of time gives. « Earned » is what Ouimoon kept for itself, less the offers and the sponsors' bonuses it
     * paid: below zero when it gave more.
     */
    private static final String SPAN = "SUM(IF(" + DURING + "," + OWN + ",0))"
            + ",COUNT(DISTINCT IF(" + DURING + " AND " + RECEIVED + ",journal,NULL)),SUM(IF(" + DURING + " AND " + RECEIVED + ",amount_xaf,0))"
            + ",COUNT(DISTINCT IF(" + DURING + " AND " + SENT + ",journal,NULL)),SUM(IF(" + DURING + " AND " + SENT + ",amount_xaf,0))";

    private static Flow flow(long[] sums, int at, boolean whole) {
        return new Flow(sums[at], sums[at + 1], whole ? (Long) sums[at + 5] : null, whole ? (Long) sums[at + 6] : null);
    }

    // ---- Helpers ----

    /** Every bar of the period, the oldest first, with no gap. */
    private static List<LocalDate> bars(Times t) {
        List<LocalDate> bars = new ArrayList<>();
        for (LocalDate bar = t.from(); !bar.isAfter(t.to()); bar = t.period().next(bar)) bars.add(bar);
        return bars;
    }
    private long one(String query, Object... arguments) {
        Long value = jdbc.queryForObject(query, Long.class, arguments);
        return value == null ? 0 : value;
    }
    private static LocalDateTime sql(Instant value) { return LocalDateTime.ofInstant(value, ZoneOffset.UTC); }
    @Override public String toString() { return "AdminOverview[REDACTED]"; }
}
