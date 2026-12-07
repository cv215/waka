package com.waka.identity.admin;

import com.waka.geo.GeoPoint;
import com.waka.identity.session.PersistentSessionService;
import java.math.BigDecimal;
import java.math.RoundingMode;
import java.time.Duration;
import java.time.Instant;
import java.time.LocalDateTime;
import java.time.ZoneOffset;
import java.util.ArrayList;
import java.util.Comparator;
import java.util.List;
import java.util.Map;
import java.util.Objects;
import org.springframework.jdbc.core.JdbcTemplate;

/**
 * Connections by zone (founder, 7 December 2026): « le nombre de personnes par zone, et quelles proportions sont actives
 * et qui sont chauffeurs ». Counts only, never a name nor an identifier.
 * <ul>
 *   <li>A zone is a square of about 1 km (a hundredth of a degree, as the drivers' alert areas). The phone sends its
 *   square only, never its point: when the app opens, with the person's consent (refused, the app works all the same;
 *   for a driver it is mandatory), at most once every 10 minutes, whatever the square. Without it, the departure of the
 *   person's latest ride gives the square; a square from the phone is never replaced by one from a ride for 30 days.</li>
 *   <li>Connected: an open account (ACTIVE, not one being closed) with a session used in the last 30 days, in the square
 *   seen in those 30 days. Active: at least one trip in the last 30 days (a finished city ride as client or driver, a
 *   boarded voyage seat, a voyage driven). Driver: a person whose driver file is approved.</li>
 *   <li>Security review of 7 December 2026: only the zones of 5 people or more are listed, with their square. The others,
 *   and the people without a square, make one group « autres zones » with no square; under 5 it shows « moins de 5 »
 *   and the total leaves it out, so that no difference of totals gives the people hidden.</li>
 *   <li>Its own function, CONNECTION_ZONES, given by the super administrator only; each reading is written to the audit
 *   journal, at most one every 5 seconds per administrative session; the counts are kept 60 seconds, the same for every
 *   holder. A square is removed 30 days after it was last seen, and at once when the account is closed.</li>
 * </ul>
 */
public final class ConnectionZones {
    public static final int CELLS_PER_DEGREE = 100;
    public static final Duration KEPT = Duration.ofDays(30);
    public static final int SMALLEST_SHOWN = 5;
    static final Duration SPACING = Duration.ofMinutes(10);
    static final Duration ANSWER_KEPT = Duration.ofSeconds(60), READING_SPACING = Duration.ofSeconds(5);
    /** Cameroon with a margin (the same bounds as the table's check). */
    public static final int MIN_LAT = 150, MAX_LAT = 1320, MIN_LNG = 830, MAX_LNG = 1630;

    /** A zone listed: always 5 people or more. */
    public record Zone(int cellLat, int cellLng, long connected, int activePercent, int driverPercent) { }
    /** {@code connected}, {@code activePercent} and {@code driverPercent} are null when nobody, or fewer than 5, are there. */
    public record Group(Long connected, Integer activePercent, Integer driverPercent, boolean fewerThanFive) { }
    /** {@code others}: the zones under 5 and the people without a square. {@code total} leaves it out when it is hidden. */
    public record View(String generatedAt, int cellsPerDegree, List<Zone> zones, Group others, Group total) { }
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

    public static boolean inCameroon(int cellLat, int cellLng) {
        return cellLat >= MIN_LAT && cellLat <= MAX_LAT && cellLng >= MIN_LNG && cellLng <= MAX_LNG;
    }

    /** The square of a point, as the phone computes it. */
    public static int cell(BigDecimal degrees) {
        return degrees.multiply(BigDecimal.valueOf(CELLS_PER_DEGREE)).setScale(0, RoundingMode.FLOOR).intValueExact();
    }

    /**
     * The caller's square, sent by their phone when the app opens. Outside Cameroon it is refused before this (400).
     * Returns false when nothing was written: a square from the phone less than 10 minutes ago, whichever it was.
     */
    public boolean report(char[] token, String client, int cellLat, int cellLng) {
        if (!inCameroon(cellLat, cellLng)) throw new IllegalArgumentException("ZONE_OUTSIDE");
        return sessions.withAuthenticatedSession(token, client, session -> {
            String actor = session.accountId().toString();
            Instant now = session.serverTime();
            int changed = jdbc.update("UPDATE connection_zone SET cell_lat=?,cell_lng=?,source='gps',seen_at=? WHERE gate_hash=? AND account_id=? "
                    + "AND NOT (source='gps' AND seen_at>?)", cellLat, cellLng, sql(now), gate, actor, sql(now.minus(SPACING)));
            if (changed > 0) return true;
            return jdbc.update("INSERT IGNORE INTO connection_zone (gate_hash,account_id,cell_lat,cell_lng,source,seen_at) VALUES (?,?,?,?,'gps',?)",
                    gate, actor, cellLat, cellLng, sql(now)) > 0;
        });
    }

    /**
     * Inside the ride service's transaction: the departure of a ride the client asked for gives their square, unless
     * their phone gave one in the last 30 days. A point outside Cameroon is ignored.
     */
    public static void fromRide(JdbcTemplate jdbc, String gate, String account, GeoPoint departure, Instant now) {
        if (departure == null) return;
        int lat = cell(departure.latitude()), lng = cell(departure.longitude());
        if (!inCameroon(lat, lng)) return;
        int changed = jdbc.update("UPDATE connection_zone SET cell_lat=?,cell_lng=?,source='ride',seen_at=? WHERE gate_hash=? AND account_id=? "
                + "AND (source='ride' OR seen_at<?)", lat, lng, sql(now), gate, account, sql(now.minus(KEPT)));
        if (changed == 0) {
            jdbc.update("INSERT IGNORE INTO connection_zone (gate_hash,account_id,cell_lat,cell_lng,source,seen_at) VALUES (?,?,?,?,'ride',?)",
                    gate, account, lat, lng, sql(now));
        }
    }

    /**
     * CONNECTION_ZONES: the zones with their counts. The reading is written to the audit journal first, in the same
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
                    "connection_zone", "ALL", "COUNTS_ONLY", adminSession);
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

    /** One row per square (and one for the people without a square), counted by the database. */
    View compute(Instant now) {
        LocalDateTime since = sql(now.minus(KEPT)), until = sql(now);
        List<Cell> rows = new ArrayList<>();
        jdbc.query("SELECT z.cell_lat,z.cell_lng,COUNT(*),"
                + "SUM(CASE WHEN EXISTS(SELECT 1 FROM ride_reservation r WHERE r.gate_hash=a.gate_hash AND r.client_account_id=a.id "
                + "AND r.state='finished' AND r.ended_at>=? AND r.ended_at<=?) "
                + "OR EXISTS(SELECT 1 FROM ride_reservation r WHERE r.gate_hash=a.gate_hash AND r.driver_account_id=a.id "
                + "AND r.state='finished' AND r.ended_at>=? AND r.ended_at<=?) "
                + "OR EXISTS(SELECT 1 FROM voyage_reservation vr WHERE vr.gate_hash=a.gate_hash AND vr.client_account_id=a.id "
                + "AND vr.state='boarded' AND vr.boarded_at>=? AND vr.boarded_at<=?) "
                + "OR EXISTS(SELECT 1 FROM voyage v WHERE v.gate_hash=a.gate_hash AND v.driver_account_id=a.id "
                + "AND v.state='published' AND v.departure_at>=? AND v.departure_at<=?) THEN 1 ELSE 0 END),"
                + "SUM(CASE WHEN EXISTS(SELECT 1 FROM driver_application d WHERE d.gate_hash=a.gate_hash AND d.account_id=a.id "
                + "AND d.state='approved') THEN 1 ELSE 0 END) "
                + "FROM identity_account a LEFT JOIN connection_zone z ON z.gate_hash=a.gate_hash AND z.account_id=a.id AND z.seen_at>=? "
                + "WHERE a.gate_hash=? AND a.status='ACTIVE' AND EXISTS(SELECT 1 FROM identity_session s WHERE s.gate_hash=a.gate_hash "
                + "AND s.account_id=a.id AND s.last_seen_at>=?) GROUP BY z.cell_lat,z.cell_lng",
                rs -> {
                    rows.add(new Cell(rs.getObject(1, Integer.class), rs.getObject(2, Integer.class), rs.getLong(3), rs.getLong(4), rs.getLong(5)));
                },
                since, until, since, until, since, until, since, until, since, gate, since);
        return assemble(now, rows);
    }

    /** A square's counts as the database gives them; no square ({@code lat} null) for the people without one. */
    record Cell(Integer lat, Integer lng, long connected, long active, long drivers) { }

    static View assemble(Instant now, List<Cell> rows) {
        List<Zone> zones = new ArrayList<>();
        long[] others = new long[3], shown = new long[3];
        for (Cell row : rows) {
            long[] c = { row.connected(), row.active(), row.drivers() };
            boolean listed = row.lat() != null && c[0] >= SMALLEST_SHOWN;
            if (listed) zones.add(new Zone(row.lat(), row.lng(), c[0], percent(c[1], c[0]), percent(c[2], c[0])));
            long[] into = listed ? shown : others;
            for (int i = 0; i < 3; i++) into[i] += c[i];
        }
        Group othersGroup = group(others);
        // Hidden under 5, the others are left out of the total too: total minus the zones never gives them.
        if (!othersGroup.fewerThanFive()) for (int i = 0; i < 3; i++) shown[i] += others[i];
        // The busiest first, then from north-west to south-east.
        zones.sort(Comparator.comparingLong(Zone::connected).reversed()
                .thenComparing(Comparator.comparingInt(Zone::cellLat).reversed()).thenComparingInt(Zone::cellLng));
        return new View(now.toString(), CELLS_PER_DEGREE, List.copyOf(zones), othersGroup, group(shown));
    }

    /** Counts and shares (exact, rounded once at the end), hidden under 5 people. */
    static Group group(long[] c) {
        if (c[0] < SMALLEST_SHOWN) return new Group(null, null, null, c[0] > 0);
        return new Group(c[0], percent(c[1], c[0]), percent(c[2], c[0]), false);
    }
    static int percent(long part, long whole) {
        return BigDecimal.valueOf(part).multiply(BigDecimal.valueOf(100)).divide(BigDecimal.valueOf(whole), 0, RoundingMode.HALF_UP).intValueExact();
    }

    /** Squares last seen more than 30 days ago go; returns how many. */
    public int sweep(Instant now, int limit) {
        return jdbc.update("DELETE FROM connection_zone WHERE gate_hash=? AND seen_at<? LIMIT " + Math.max(1, Math.min(limit, 10_000)),
                gate, sql(now.minus(KEPT)));
    }

    private static LocalDateTime sql(Instant value) { return LocalDateTime.ofInstant(value, ZoneOffset.UTC); }
    @Override public String toString() { return "ConnectionZones[REDACTED]"; }
}
