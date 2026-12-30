package com.waka.identity.admin;

import java.time.Duration;
import java.time.Instant;
import java.time.LocalDate;
import java.time.LocalDateTime;
import java.time.ZoneId;
import java.time.ZoneOffset;
import java.util.ArrayList;
import java.util.HashMap;
import java.util.List;
import java.util.Map;
import java.util.Objects;
import java.util.concurrent.ConcurrentHashMap;
import org.springframework.jdbc.core.JdbcTemplate;

/**
 * E6 (founder, 5 December 2026), STATISTICS: aggregate counts over the last 7, 30 or 90 calendar days of Douala, today
 * included. Only numbers and dates leave this class: never a name, an identifier, a place, an amount of money or a phone
 * number. Each measure is one query over the period, grouped by day when the page draws it, never one query per day.
 * <ul>
 *   <li>newAccounts: accounts created; ridesFinished: city rides finished; voyageSeatsBoarded: seats of voyage passengers
 *   who boarded; activeClients: distinct clients with a finished ride or a boarded seat (per day in the series, over the
 *   period in the totals).</li>
 *   <li>newDriverApplications: driver files sent to examination (a category change of an existing driver left out);
 *   approvedDrivers: distinct people whose driver file was approved; referralLinks: referral links made; offersUsed:
 *   launch offers and promo codes used on a finished ride.</li>
 * </ul>
 * <p>maps (cost audit of 11 December 2026, founder: « Réduire les appels »): the paid Google calls of the period by kind
 * ({@link MapsCalls}), and the calls refused because a day's allowance was spent; with ridesFinished, the cost of a ride.
 * The rights are checked in the administrative transaction; the counts are read after it, outside the gate lock, so
 * a 90-day period never holds the other requests. The answer of each period is then kept 60 seconds in memory, the same
 * for every holder of STATISTICS since it holds only counts: the rights are still checked on every call, before it is
 * given back, and a new Douala day computes it again.
 * <p>Founder, 13 December 2026: ridesCancelled (cancelled by the client or by the driver) and ridesClientAbsent, so that
 * the dashboard shows the rides that failed, not only those that succeeded. A category reset by the founder or a member
 * he chose ({@link StatisticsBaselines}) counts only from its moment: each measure starts at the later of the period's
 * first day and that moment (the Google calls, counted per day, from the day after it). {@code baselines} lists these
 * moments; a kept answer serves only while they are unchanged, so a reset or a restore shows at once.
 */
public final class AdminStatistics {
    public static final List<Integer> PERIODS = List.of(7, 30, 90);
    static final Duration KEPT = Duration.ofSeconds(60);
    public record Totals(long newAccounts, long newDriverApplications, long approvedDrivers, long ridesFinished,
            long voyageSeatsBoarded, long activeClients, long referralLinks, long offersUsed, long ridesCancelled, long ridesClientAbsent) {
        public Totals(long newAccounts, long newDriverApplications, long approvedDrivers, long ridesFinished, long voyageSeatsBoarded,
                long activeClients, long referralLinks, long offersUsed) {
            this(newAccounts, newDriverApplications, approvedDrivers, ridesFinished, voyageSeatsBoarded, activeClients, referralLinks, offersUsed, 0, 0);
        }
    }
    public record Day(String day, long newAccounts, long ridesFinished, long voyageSeatsBoarded, long activeClients) { }
    /** Paid Google calls of the period, by kind, and those refused for a day's allowance (no call left). */
    public record MapsTotals(long placeSuggest, long placeDetails, long placeRefused, long routeQuote, long routeTime, long routePath,
            long routeRefused) {
        public static final MapsTotals NONE = new MapsTotals(0, 0, 0, 0, 0, 0, 0);
    }
    public record StatisticsView(int days, String from, String to, Totals totals, List<Day> series, MapsTotals maps,
            List<StatisticsBaselines.Baseline> baselines) {
        public StatisticsView(int days, String from, String to, Totals totals, List<Day> series) {
            this(days, from, to, totals, series, MapsTotals.NONE, List.of());
        }
    }
    static final ZoneId DOUALA = ZoneId.of("Africa/Douala");
    private record Outcome<T>(T value, AdminException.Code refusal) { }
    private record Kept(Instant at, Map<StatisticsBaselines.Category, Instant> baselines, StatisticsView view) { }
    private record Allowed(Instant now, Map<StatisticsBaselines.Category, Instant> baselines) { }

    private static final String RIDES = "FROM ride_reservation WHERE gate_hash=? AND state='finished' AND ended_at>=? AND ended_at<?";
    private static final String FAILED = "SELECT state,COUNT(*) FROM ride_reservation WHERE gate_hash=? "
            + "AND state IN ('cancelled_by_client','cancelled_by_driver','client_absent') AND ended_at>=? AND ended_at<? GROUP BY state";
    private static final String SEATS = "FROM voyage_reservation WHERE gate_hash=? AND state='boarded' AND boarded_at>=? AND boarded_at<?";

    private final PersistentAdminService admin;
    private final JdbcTemplate jdbc;
    private final String gate;
    /** The last answer of each period; one lock per period, so that callers arriving together compute it once. */
    private final Map<Integer, Kept> kept = new ConcurrentHashMap<>();
    private final Map<Integer, Object> computing = Map.of(7, new Object(), 30, new Object(), 90, new Object());

    public AdminStatistics(PersistentAdminService admin) {
        this.admin = Objects.requireNonNull(admin);
        this.jdbc = admin.jdbc();
        this.gate = admin.gate();
    }

    public StatisticsView statistics(char[] token, String client, char[] adminToken, int days) {
        if (!PERIODS.contains(days)) throw new AdminException(AdminException.Code.INVALID_REQUEST);
        // The rights first, on every call: a kept answer is never given to a caller without STATISTICS.
        Outcome<Allowed> allowed = admin.withAdmin(token, client, adminToken, AdminFunction.STATISTICS,
                (session, context) -> new Outcome<>(new Allowed(context.serverTime(), dashboardBaselines(jdbc, gate)), null),
                code -> new Outcome<Allowed>(null, code));
        if (allowed.refusal() != null) throw new AdminException(allowed.refusal());
        Instant now = allowed.value().now();
        Map<StatisticsBaselines.Category, Instant> baselines = allowed.value().baselines();
        StatisticsView view = keptView(days, now, baselines);
        if (view != null) return view;
        synchronized (computing.get(days)) {
            view = keptView(days, now, baselines);
            if (view == null) {
                view = compute(days, now, baselines);
                kept.put(days, new Kept(now, baselines, view));
            }
            return view;
        }
    }

    /** The answer kept for {@code days}, while younger than 60 seconds and of the same Douala day; otherwise null. */
    /**
     * The resets of the dashboard's own categories: the map's (CONNECTIONS) belongs to « Connexions par ville », read with
     * CONNECTION_ZONES, and is neither shown here nor part of the kept answer's key.
     */
    private static Map<StatisticsBaselines.Category, Instant> dashboardBaselines(JdbcTemplate jdbc, String gate) {
        Map<StatisticsBaselines.Category, Instant> moments = StatisticsBaselines.read(jdbc, gate);
        moments.remove(StatisticsBaselines.Category.CONNECTIONS);
        return moments;
    }

    private StatisticsView keptView(int days, Instant now, Map<StatisticsBaselines.Category, Instant> baselines) {
        Kept entry = kept.get(days);
        if (entry == null || now.isBefore(entry.at()) || !now.isBefore(entry.at().plus(KEPT))) return null;
        if (!entry.baselines().equals(baselines)) return null;
        return entry.view().to().equals(LocalDate.ofInstant(now, DOUALA).toString()) ? entry.view() : null;
    }

    private StatisticsView compute(int days, Instant now, Map<StatisticsBaselines.Category, Instant> baselines) {
        LocalDate to = LocalDate.ofInstant(now, DOUALA), from = to.minusDays(days - 1L);
        Instant first = from.atStartOfDay(DOUALA).toInstant();
        LocalDateTime end = sql(to.plusDays(1).atStartOfDay(DOUALA).toInstant());
        // Each category from the later of the period's first instant and its reset.
        Map<StatisticsBaselines.Category, LocalDateTime> starts = new java.util.EnumMap<>(StatisticsBaselines.Category.class);
        for (StatisticsBaselines.Category category : StatisticsBaselines.Category.values()) {
            Instant reset = baselines.get(category);
            starts.put(category, sql(reset != null && reset.isAfter(first) ? reset : first));
        }
        LocalDateTime accountsFrom = starts.get(StatisticsBaselines.Category.ACCOUNTS), ridesFrom = starts.get(StatisticsBaselines.Category.RIDES);
        LocalDateTime seatsFrom = starts.get(StatisticsBaselines.Category.VOYAGES), driversFrom = starts.get(StatisticsBaselines.Category.DRIVERS);
        LocalDateTime referralsFrom = starts.get(StatisticsBaselines.Category.REFERRALS), offersFrom = starts.get(StatisticsBaselines.Category.OFFERS);
        // The Google calls are counted per day: after a reset, from the next Douala day.
        Instant mapsReset = baselines.get(StatisticsBaselines.Category.MAPS);
        LocalDate mapsFrom = mapsReset == null ? from : java.util.Collections.max(List.of(from, LocalDate.ofInstant(mapsReset, DOUALA).plusDays(1)));
        // Douala keeps UTC+1 all year: the day of a UTC instant is the date of the instant moved by this offset.
        int offset = DOUALA.getRules().getOffset(now).getTotalSeconds();

        Map<LocalDate, Long> accounts = perDay("SELECT DATE(TIMESTAMPADD(SECOND,?,created_at)) AS d,COUNT(*) FROM identity_account "
                + "WHERE gate_hash=? AND created_at>=? AND created_at<? GROUP BY d", offset, gate, accountsFrom, end);
        Map<LocalDate, Long> rides = perDay("SELECT DATE(TIMESTAMPADD(SECOND,?,ended_at)) AS d,COUNT(*) " + RIDES + " GROUP BY d",
                offset, gate, ridesFrom, end);
        Map<LocalDate, Long> seats = perDay("SELECT DATE(TIMESTAMPADD(SECOND,?,boarded_at)) AS d,SUM(seats) " + SEATS + " GROUP BY d",
                offset, gate, seatsFrom, end);
        Map<LocalDate, Long> active = perDay("SELECT d,COUNT(DISTINCT client) FROM ("
                + "SELECT DATE(TIMESTAMPADD(SECOND,?,ended_at)) AS d,client_account_id AS client " + RIDES
                + " UNION ALL SELECT DATE(TIMESTAMPADD(SECOND,?,boarded_at)),client_account_id " + SEATS + ") active GROUP BY d",
                offset, gate, ridesFrom, end, offset, gate, seatsFrom, end);
        long activeInPeriod = count("SELECT COUNT(DISTINCT client) FROM (SELECT client_account_id AS client " + RIDES
                + " UNION ALL SELECT client_account_id " + SEATS + ") active", gate, ridesFrom, end, gate, seatsFrom, end);
        long applications = count("SELECT COUNT(*) FROM driver_application WHERE gate_hash=? AND replaces_id IS NULL AND state<>'draft' "
                + "AND submitted_at>=? AND submitted_at<?", gate, driversFrom, end);
        long approved = count("SELECT COUNT(DISTINCT a.account_id) FROM admission_decision d JOIN driver_application a "
                + "ON a.gate_hash=d.gate_hash AND a.id=d.application_id WHERE d.gate_hash=? AND d.action='approve' "
                + "AND a.replaces_id IS NULL AND d.decided_at>=? AND d.decided_at<?", gate, driversFrom, end);
        long referrals = count("SELECT COUNT(*) FROM referral_link WHERE gate_hash=? AND linked_at>=? AND linked_at<?", gate, referralsFrom, end);
        long offers = count("SELECT COUNT(*) FROM promotion_use WHERE gate_hash=? AND state='used' AND updated_at>=? AND updated_at<?",
                gate, offersFrom, end);
        Map<String, Long> failed = new HashMap<>();
        jdbc.query(FAILED, rs -> { failed.put(rs.getString(1), rs.getLong(2)); }, gate, ridesFrom, end);

        Map<String, Long> maps = new HashMap<>();
        jdbc.query("SELECT kind,SUM(calls) FROM maps_usage WHERE gate_hash=? AND day>=? AND day<=? GROUP BY kind",
                rs -> { maps.put(rs.getString(1), rs.getLong(2)); }, gate, mapsFrom, to);

        List<Day> series = new ArrayList<>(days);
        long accountsTotal = 0, ridesTotal = 0, seatsTotal = 0;
        for (int i = 0; i < days; i++) {
            LocalDate day = from.plusDays(i);
            Day entry = new Day(day.toString(), accounts.getOrDefault(day, 0L), rides.getOrDefault(day, 0L),
                    seats.getOrDefault(day, 0L), active.getOrDefault(day, 0L));
            series.add(entry);
            accountsTotal += entry.newAccounts();
            ridesTotal += entry.ridesFinished();
            seatsTotal += entry.voyageSeatsBoarded();
        }
        return new StatisticsView(days, from.toString(), to.toString(), new Totals(accountsTotal, applications, approved, ridesTotal,
                seatsTotal, activeInPeriod, referrals, offers, failed.getOrDefault("cancelled_by_client", 0L) + failed.getOrDefault("cancelled_by_driver", 0L),
                failed.getOrDefault("client_absent", 0L)), List.copyOf(series), new MapsTotals(maps.getOrDefault("place_suggest", 0L),
                maps.getOrDefault("place_details", 0L), maps.getOrDefault("place_refused", 0L), maps.getOrDefault("route_quote", 0L),
                maps.getOrDefault("route_time", 0L), maps.getOrDefault("route_path", 0L), maps.getOrDefault("route_refused", 0L)),
                StatisticsBaselines.view(baselines));
    }

    private Map<LocalDate, Long> perDay(String query, Object... arguments) {
        Map<LocalDate, Long> counts = new HashMap<>();
        jdbc.query(query, rs -> { counts.put(rs.getObject(1, LocalDate.class), rs.getLong(2)); }, arguments);
        return counts;
    }
    private long count(String query, Object... arguments) {
        Long value = jdbc.queryForObject(query, Long.class, arguments);
        return value == null ? 0 : value;
    }
    private static LocalDateTime sql(Instant value) { return LocalDateTime.ofInstant(value, ZoneOffset.UTC); }
    @Override public String toString() { return "AdminStatistics[REDACTED]"; }
}
