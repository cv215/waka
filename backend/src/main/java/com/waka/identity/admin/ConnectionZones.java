package com.waka.identity.admin;

import com.waka.geo.GeoPoint;
import com.waka.identity.session.PersistentSessionService;
import java.time.Duration;
import java.time.Instant;
import java.time.LocalDate;
import java.time.LocalDateTime;
import java.time.ZoneId;
import java.time.ZoneOffset;
import java.util.ArrayList;
import java.util.Comparator;
import java.util.List;
import java.util.Map;
import java.util.Objects;
import org.springframework.jdbc.core.JdbcTemplate;

/**
 * Connections by town (founder, 7 December 2026): « juste la localisation (la ville) [...] de ceux qui se connecte et
 * quels comptes ils ont créé [...] bleu pour les chauffeurs et vert pour les passagers », then « les innactifs en rose
 * [...] c'est ceux qui ont creer des compte sans faire de courses » and « enleve toute limite de temps ». Counts only,
 * never a name nor an identifier.
 * <ul>
 *   <li>The phone sends the town it is in ({@link CameroonCities}, or « AUTRE » elsewhere in Cameroon), never its point:
 *   when the app opens, with the person's consent (refused, the app works all the same; for a driver it is mandatory),
 *   at most once every 10 minutes. Without it, the departure of the person's ride gives the town; a town from the phone
 *   is never replaced by one from a ride for 30 days.</li>
 *   <li>The map: every open account (ACTIVE, not one being closed), however long ago it was last used, in its latest
 *   town, or « ville non connue ». Blue: a person whose driver file is approved and who drove a finished city ride or a
 *   voyage with a boarded passenger in the last 30 days; green: anybody else with a finished city ride or a boarded
 *   voyage seat as client in the last 30 days, a driver too; pink: everybody else, drivers and clients, with no trip in
 *   those 30 days.
 *   Exact counts, as the active clients by town (K51): a town is far larger than a person, and the founder wants the
 *   small towns seen too.</li>
 *   <li>Founder: « ne doit pas disparaitre sauf si la personne se deplace et ou supprime son compte »: the person's latest
 *   town has no time limit; it changes when another town is sent and goes at once when the account is closed. Founder:
 *   « pour toujours [...] c'est un tracking annonyme »: each day (Douala time), a person is also counted once in their
 *   first town of the day and their kind in connection_city_day, which is tied to no account and kept for ever.</li>
 *   <li>Its own function, CONNECTION_ZONES (« Connexions par ville »), given by the super administrator only; each
 *   reading is written to the audit journal, at most one line every 5 seconds per administrative session (read again at
 *   once, the page shows the same counts); the counts are kept 60 seconds, the same for every holder.</li>
 * </ul>
 */
public final class ConnectionZones {
    /** A town from the phone is preferred to one from a ride this long; not a retention limit. */
    static final Duration PHONE_FIRST = Duration.ofDays(30);
    /** The trips that make a person blue or green rather than pink. */
    public static final int DAYS = 30;
    static final Duration SPACING = Duration.ofMinutes(10);
    static final Duration ANSWER_KEPT = Duration.ofSeconds(60), READING_SPACING = Duration.ofSeconds(5);
    static final ZoneId DOUALA = ZoneId.of("Africa/Douala");

    /** A town on the map: its centre (degrees), its active drivers, active passengers and inactive people; never empty. */
    public record CityCount(String code, String label, double lat, double lng, long drivers, long passengers, long inactive) { }
    public record Count(long drivers, long passengers, long inactive) { }
    /**
     * {@code elsewhere}: in Cameroon, in none of the towns. {@code unknown}: no town ever sent. {@code countFrom}: null, or
     * the moment the map was reset (13 December 2026, {@link StatisticsBaselines}): then only the people whose town was
     * sent since that moment are counted, and only the trips since it make them active; nothing is deleted. Absent
     * when there is no reset, so the answer is then the same as before.
     */
    public record View(String generatedAt, int days, List<CityCount> cities, Count elsewhere, Count unknown, Count total,
            @com.fasterxml.jackson.annotation.JsonInclude(com.fasterxml.jackson.annotation.JsonInclude.Include.NON_NULL) String countFrom) {
        public View(String generatedAt, int days, List<CityCount> cities, Count elsewhere, Count unknown, Count total) {
            this(generatedAt, days, cities, elsewhere, unknown, total, null);
        }
    }
    private record Allowed(Instant now, AdminException.Code refusal, long retryAfter, Instant countFrom) { }
    private record Kept(Instant at, Instant countFrom, View view) { }

    private final PersistentSessionService sessions;
    private final PersistentAdminService admin;
    private final JdbcTemplate jdbc;
    private final String gate;
    private volatile Kept kept;
    private final Object computing = new Object();
    /** The last reading of each administrative session (a few hundred at most: sessions last 15 minutes idle). */
    private final Map<String, Instant> lastReading = new java.util.concurrent.ConcurrentHashMap<>();

    public ConnectionZones(PersistentSessionService sessions, PersistentAdminService admin) {
        this.sessions = Objects.requireNonNull(sessions);
        this.admin = Objects.requireNonNull(admin);
        this.jdbc = admin.jdbc();
        this.gate = admin.gate();
        if (!sessions.identityGateHash().equals(gate)) throw new IllegalArgumentException("ZONES_DEPENDENCIES_MISMATCH");
    }

    /**
     * The caller's town, sent by their phone when the app opens; a code the list does not know is refused before this
     * (400). Returns false when nothing was written: a town from the phone less than 10 minutes ago, whichever it was.
     */
    public boolean report(char[] token, String client, String city) {
        if (!CameroonCities.reportable(city)) throw new IllegalArgumentException("CITY_UNKNOWN");
        return sessions.withAuthenticatedSession(token, client,
                session -> write(jdbc, gate, session.accountId().toString(), city, "gps", session.serverTime()));
    }

    /**
     * Inside the ride service's transaction: the departure of a ride the client asked for gives their town, unless
     * their phone gave one in the last 30 days. A point outside Cameroon is ignored.
     */
    public static void fromRide(JdbcTemplate jdbc, String gate, String account, GeoPoint departure, Instant now) {
        if (departure == null) return;
        String city = CameroonCities.nearest(departure.latitude().doubleValue(), departure.longitude().doubleValue());
        if (city != null) write(jdbc, gate, account, city, "ride", now);
    }

    /**
     * Writes the person's town, then counts them in the anonymous counts of the day if they were not yet counted today,
     * in that town. The row is written (and locked) before it is counted, so that two calls at once count once.
     */
    static boolean write(JdbcTemplate jdbc, String gate, String account, String city, String source, Instant now) {
        // K101 (founder, 26 December 2026): « la ville est prise avec le lieu de connexion et ca reste fixe », for the lots of documents.
        // The departure of a ride may be another person's: only the place given by the phone counts.
        if ("gps".equals(source)) com.waka.identity.admission.FiledDocuments.fix(jdbc, gate, account, city, now);
        // From the phone: not twice within 10 minutes. From a ride: only over another ride's town, or a town from the
        // phone older than 30 days.
        String guard = "gps".equals(source) ? "NOT (source='gps' AND seen_at>?)" : "(source='ride' OR seen_at<?)";
        Instant limit = now.minus("gps".equals(source) ? SPACING : PHONE_FIRST);
        int written = jdbc.update("UPDATE connection_city SET city_code=?,source=?,seen_at=? WHERE gate_hash=? AND account_id=? AND " + guard,
                city, source, sql(now), gate, account, sql(limit));
        if (written == 0) {
            written = jdbc.update("INSERT IGNORE INTO connection_city (gate_hash,account_id,city_code,source,seen_at) VALUES (?,?,?,?,?)",
                    gate, account, city, source, sql(now));
        }
        if (written == 0) return false;
        LocalDate today = LocalDate.ofInstant(now, DOUALA);
        // Once a day, in the first town of the day (security review of 7 December 2026: counting each new town would let
        // one account going back and forth swell the counts kept for ever).
        int counted = jdbc.update("UPDATE connection_city SET counted_on=?,counted_city=? WHERE gate_hash=? AND account_id=? "
                + "AND (counted_on IS NULL OR counted_on<>?)", today, city, gate, account, today);
        if (counted > 0) {
            Integer driver = jdbc.queryForObject("SELECT COUNT(*) FROM driver_application WHERE gate_hash=? AND account_id=? AND state='approved'",
                    Integer.class, gate, account);
            jdbc.update("INSERT INTO connection_city_day (gate_hash,day,city_code,kind,people) VALUES (?,?,?,?,1) "
                    + "ON DUPLICATE KEY UPDATE people=people+1", gate, today, city, driver != null && driver > 0 ? "driver" : "passenger");
        }
        return true;
    }

    /**
     * CONNECTION_ZONES: the towns with their counts. The reading is written to the audit journal first, in the same
     * transaction as the check of the rights. A second reading of the same administrative session within 5 seconds is the
     * same reading: the kept counts, no second line, never a refusal (founder, 26 December 2026: « il faut que ca arrete
     * de faire ca à la moindre recharge »: the home page said « Trop d'essais » when it was reloaded).
     */
    public View view(char[] token, String client, char[] adminToken) {
        Allowed allowed = admin.withAdmin(token, client, adminToken, AdminFunction.CONNECTION_ZONES, (session, context) -> {
            Instant now = context.serverTime();
            String adminSession = context.adminSessionId().toString();
            Instant last = lastReading.get(adminSession);
            if (last == null || !now.isBefore(last.plus(READING_SPACING))) {
                lastReading.put(adminSession, now);
                if (lastReading.size() > 1_000) lastReading.values().removeIf(at -> at.isBefore(now.minus(Duration.ofHours(1))));
                admin.auditEvent(now, "CONNECTION_ZONES_READ", context.accountId().toString(), AdminFunction.CONNECTION_ZONES.name(),
                        "connection_city", "ALL", "COUNTS_ONLY", adminSession);
            }
            Instant countFrom = StatisticsBaselines.read(jdbc, gate).get(StatisticsBaselines.Category.CONNECTIONS);
            return new Allowed(now, null, 0, countFrom);
        }, code -> new Allowed(null, code, 0, null));
        if (allowed.refusal() != null) throw new AdminException(allowed.refusal(), allowed.retryAfter());
        Instant now = allowed.now(), countFrom = allowed.countFrom();
        Kept entry = kept;
        if (fresh(entry, now, countFrom)) return entry.view();
        synchronized (computing) {
            entry = kept;
            if (fresh(entry, now, countFrom)) return entry.view();
            View view = compute(now, countFrom);
            kept = new Kept(now, countFrom, view);
            return view;
        }
    }

    /** A kept answer serves 60 seconds, and only while the reset is unchanged: a reset or a restore shows at once. */
    private static boolean fresh(Kept entry, Instant now, Instant countFrom) {
        return entry != null && !now.isBefore(entry.at()) && now.isBefore(entry.at().plus(ANSWER_KEPT))
                && Objects.equals(entry.countFrom(), countFrom);
    }

    /** The people who drove a trip in the window: a finished city ride, or a voyage with a boarded passenger. */
    private static final String DROVE = "SELECT driver_account_id AS id FROM ride_reservation WHERE gate_hash=? AND state='finished' "
            + "AND ended_at>=? AND ended_at<=? UNION SELECT v.driver_account_id FROM voyage v JOIN voyage_reservation vr "
            + "ON vr.gate_hash=v.gate_hash AND vr.voyage_id=v.id WHERE v.gate_hash=? AND vr.state='boarded' AND vr.boarded_at>=? AND vr.boarded_at<=?";
    /** The people who travelled as client in the window: a finished city ride, or a boarded voyage seat. */
    private static final String TRAVELLED = "SELECT client_account_id AS id FROM ride_reservation WHERE gate_hash=? AND state='finished' "
            + "AND ended_at>=? AND ended_at<=? UNION SELECT client_account_id FROM voyage_reservation WHERE gate_hash=? AND state='boarded' "
            + "AND boarded_at>=? AND boarded_at<=?";

    /** One row per town (and one for the people without a town), counted by the database. */
    View compute(Instant now) { return compute(now, null); }

    /** {@code countFrom} null: everyone; else the people whose town was sent since then, active by their trips since then. */
    View compute(Instant now, Instant countFrom) {
        Instant window = now.minus(Duration.ofDays(DAYS));
        LocalDateTime since = sql(countFrom != null && countFrom.isAfter(window) ? countFrom : window), until = sql(now);
        String seen = countFrom == null ? "" : " AND c.seen_at>=?";
        List<Row> rows = new ArrayList<>();
        jdbc.query("SELECT c.city_code,SUM(CASE WHEN drv.id IS NOT NULL AND drove.id IS NOT NULL THEN 1 ELSE 0 END),"
                + "SUM(CASE WHEN travelled.id IS NOT NULL AND NOT (drv.id IS NOT NULL AND drove.id IS NOT NULL) THEN 1 ELSE 0 END),COUNT(*) "
                + "FROM identity_account a LEFT JOIN connection_city c ON c.gate_hash=a.gate_hash AND c.account_id=a.id "
                + "LEFT JOIN (SELECT DISTINCT account_id AS id FROM driver_application WHERE gate_hash=? AND state='approved') drv ON drv.id=a.id "
                + "LEFT JOIN (" + DROVE + ") drove ON drove.id=a.id LEFT JOIN (" + TRAVELLED + ") travelled ON travelled.id=a.id "
                + "WHERE a.gate_hash=? AND a.status='ACTIVE'" + seen + " GROUP BY c.city_code",
                rs -> { rows.add(new Row(rs.getString(1), rs.getLong(2), rs.getLong(3), rs.getLong(4) - rs.getLong(2) - rs.getLong(3))); },
                countFrom == null
                        ? new Object[] { gate, gate, since, until, gate, since, until, gate, since, until, gate, since, until, gate }
                        : new Object[] { gate, gate, since, until, gate, since, until, gate, since, until, gate, since, until, gate, sql(countFrom) });
        View view = assemble(now, rows);
        return countFrom == null ? view : new View(view.generatedAt(), view.days(), view.cities(), view.elsewhere(), view.unknown(), view.total(),
                countFrom.toString());
    }

    /** A town's counts as the database gives them; no town ({@code city} null) for the people without one. */
    record Row(String city, long drivers, long passengers, long inactive) { }

    static View assemble(Instant now, List<Row> rows) {
        List<CityCount> cities = new ArrayList<>();
        long[] elsewhere = new long[3], unknown = new long[3], total = new long[3];
        for (Row row : rows) {
            long[] counts = {row.drivers(), row.passengers(), row.inactive()};
            CameroonCities.City city = CameroonCities.city(row.city());
            if (city != null) {
                cities.add(new CityCount(city.code(), city.label(), city.lat(), city.lng(), counts[0], counts[1], counts[2]));
            } else {
                // A code the list no longer knows counts as elsewhere in Cameroon.
                long[] into = row.city() == null ? unknown : elsewhere;
                for (int i = 0; i < 3; i++) into[i] += counts[i];
            }
            for (int i = 0; i < 3; i++) total[i] += counts[i];
        }
        // The busiest first, then by name.
        cities.sort(Comparator.comparingLong((CityCount c) -> c.drivers() + c.passengers() + c.inactive()).reversed()
                .thenComparing(CityCount::label));
        return new View(now.toString(), DAYS, List.copyOf(cities), count(elsewhere), count(unknown), count(total));
    }

    private static Count count(long[] values) { return new Count(values[0], values[1], values[2]); }

    private static LocalDateTime sql(Instant value) { return LocalDateTime.ofInstant(value, ZoneOffset.UTC); }
    @Override public String toString() { return "ConnectionZones[REDACTED]"; }
}
