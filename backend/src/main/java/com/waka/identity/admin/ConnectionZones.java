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
 * quels comptes ils ont créé [...] bleu pour les chauffeurs et vert pour les passagers ». Counts only, never a name nor an
 * identifier.
 * <ul>
 *   <li>The phone sends the town it is in ({@link CameroonCities}, or « AUTRE » elsewhere in Cameroon), never its point:
 *   when the app opens, with the person's consent (refused, the app works all the same; for a driver it is mandatory),
 *   at most once every 10 minutes. Without it, the departure of the person's ride gives the town; a town from the phone
 *   is never replaced by one from a ride for 30 days.</li>
 *   <li>The map: the open accounts (ACTIVE, not one being closed) with a session used in the last 30 days, each in the
 *   latest town seen in those 30 days, or « ville non connue ». Driver: a person whose driver file is approved; passenger:
 *   everybody else. Exact counts, as the active clients by town (K51): a town is far larger than a person, and the
 *   founder wants the small towns seen too.</li>
 *   <li>The person's latest town is kept 30 days after it was last seen and goes at once when the account is closed.
 *   Founder: « pour toujours [...] c'est un tracking annonyme »: each day (Douala time), a person is also counted once in
 *   their first town of the day and their kind in connection_city_day, which is tied to no account and kept for ever.</li>
 *   <li>Its own function, CONNECTION_ZONES (« Connexions par ville »), given by the super administrator only; each
 *   reading is written to the audit journal, at most one every 5 seconds per administrative session; the counts are kept
 *   60 seconds, the same for every holder.</li>
 * </ul>
 */
public final class ConnectionZones {
    public static final Duration KEPT = Duration.ofDays(30);
    public static final int DAYS = 30;
    static final Duration SPACING = Duration.ofMinutes(10);
    static final Duration ANSWER_KEPT = Duration.ofSeconds(60), READING_SPACING = Duration.ofSeconds(5);
    static final ZoneId DOUALA = ZoneId.of("Africa/Douala");

    /** A town on the map: its centre (degrees) and how many drivers and passengers are there; never empty. */
    public record CityCount(String code, String label, double lat, double lng, long drivers, long passengers) { }
    public record Count(long drivers, long passengers) { }
    /** {@code elsewhere}: in Cameroon, in none of the towns. {@code unknown}: no town in the last 30 days. */
    public record View(String generatedAt, int days, List<CityCount> cities, Count elsewhere, Count unknown, Count total) { }
    private record Allowed(Instant now, AdminException.Code refusal, long retryAfter) { }
    private record Kept(Instant at, View view) { }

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
        // From the phone: not twice within 10 minutes. From a ride: only over another ride's town, or a town from the
        // phone older than 30 days.
        String guard = "gps".equals(source) ? "NOT (source='gps' AND seen_at>?)" : "(source='ride' OR seen_at<?)";
        Instant limit = now.minus("gps".equals(source) ? SPACING : KEPT);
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
     * transaction as the check of the rights; a second reading of the same administrative session within 5 seconds is
     * refused (RATE_LIMITED) and written nowhere.
     */
    public View view(char[] token, String client, char[] adminToken) {
        Allowed allowed = admin.withAdmin(token, client, adminToken, AdminFunction.CONNECTION_ZONES, (session, context) -> {
            Instant now = context.serverTime();
            String adminSession = context.adminSessionId().toString();
            Instant last = lastReading.get(adminSession);
            if (last != null && now.isBefore(last.plus(READING_SPACING))) {
                long wait = Math.max(1, Duration.between(now, last.plus(READING_SPACING)).toMillis() / 1000 + 1);
                return new Allowed(null, AdminException.Code.RATE_LIMITED, wait);
            }
            lastReading.put(adminSession, now);
            if (lastReading.size() > 1_000) lastReading.values().removeIf(at -> at.isBefore(now.minus(Duration.ofHours(1))));
            admin.auditEvent(now, "CONNECTION_ZONES_READ", context.accountId().toString(), AdminFunction.CONNECTION_ZONES.name(),
                    "connection_city", "ALL", "COUNTS_ONLY", adminSession);
            return new Allowed(now, null, 0);
        }, code -> new Allowed(null, code, 0));
        if (allowed.refusal() != null) throw new AdminException(allowed.refusal(), allowed.retryAfter());
        Instant now = allowed.now();
        Kept entry = kept;
        if (fresh(entry, now)) return entry.view();
        synchronized (computing) {
            entry = kept;
            if (fresh(entry, now)) return entry.view();
            View view = compute(now);
            kept = new Kept(now, view);
            return view;
        }
    }

    private static boolean fresh(Kept entry, Instant now) {
        return entry != null && !now.isBefore(entry.at()) && now.isBefore(entry.at().plus(ANSWER_KEPT));
    }

    /** One row per town (and one for the people without a town), counted by the database. */
    View compute(Instant now) {
        LocalDateTime since = sql(now.minus(KEPT));
        List<Row> rows = new ArrayList<>();
        jdbc.query("SELECT c.city_code,"
                + "SUM(CASE WHEN EXISTS(SELECT 1 FROM driver_application d WHERE d.gate_hash=a.gate_hash AND d.account_id=a.id "
                + "AND d.state='approved') THEN 1 ELSE 0 END),COUNT(*) "
                + "FROM identity_account a LEFT JOIN connection_city c ON c.gate_hash=a.gate_hash AND c.account_id=a.id AND c.seen_at>=? "
                + "WHERE a.gate_hash=? AND a.status='ACTIVE' AND EXISTS(SELECT 1 FROM identity_session s WHERE s.gate_hash=a.gate_hash "
                + "AND s.account_id=a.id AND s.last_seen_at>=?) GROUP BY c.city_code",
                rs -> { rows.add(new Row(rs.getString(1), rs.getLong(2), rs.getLong(3) - rs.getLong(2))); },
                since, gate, since);
        return assemble(now, rows);
    }

    /** A town's counts as the database gives them; no town ({@code city} null) for the people without one. */
    record Row(String city, long drivers, long passengers) { }

    static View assemble(Instant now, List<Row> rows) {
        List<CityCount> cities = new ArrayList<>();
        long[] elsewhere = new long[2], unknown = new long[2], total = new long[2];
        for (Row row : rows) {
            CameroonCities.City city = CameroonCities.city(row.city());
            if (city != null) {
                cities.add(new CityCount(city.code(), city.label(), city.lat(), city.lng(), row.drivers(), row.passengers()));
            } else {
                // A code the list no longer knows counts as elsewhere in Cameroon.
                long[] into = row.city() == null ? unknown : elsewhere;
                into[0] += row.drivers();
                into[1] += row.passengers();
            }
            total[0] += row.drivers();
            total[1] += row.passengers();
        }
        // The busiest first, then by name.
        cities.sort(Comparator.comparingLong((CityCount c) -> c.drivers() + c.passengers()).reversed().thenComparing(CityCount::label));
        return new View(now.toString(), DAYS, List.copyOf(cities), new Count(elsewhere[0], elsewhere[1]), new Count(unknown[0], unknown[1]),
                new Count(total[0], total[1]));
    }

    /** Towns last seen more than 30 days ago go; returns how many. The anonymous counts stay. */
    public int sweep(Instant now, int limit) {
        return jdbc.update("DELETE FROM connection_city WHERE gate_hash=? AND seen_at<? LIMIT " + Math.max(1, Math.min(limit, 10_000)),
                gate, sql(now.minus(KEPT)));
    }

    private static LocalDateTime sql(Instant value) { return LocalDateTime.ofInstant(value, ZoneOffset.UTC); }
    @Override public String toString() { return "ConnectionZones[REDACTED]"; }
}
