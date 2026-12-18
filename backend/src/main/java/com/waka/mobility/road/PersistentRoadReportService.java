package com.waka.mobility.road;

import com.waka.drivers.DriverAccessService;
import com.waka.geo.GeoPoint;
import com.waka.identity.admin.CameroonCities;
import com.waka.identity.admission.PersistentDriverApplicationService;
import com.waka.identity.session.PersistentSessionService;
import java.math.BigDecimal;
import java.math.RoundingMode;
import java.time.Duration;
import java.time.Instant;
import java.time.LocalDateTime;
import java.time.ZoneOffset;
import java.time.temporal.ChronoUnit;
import java.util.ArrayList;
import java.util.Comparator;
import java.util.List;
import java.util.Map;
import java.util.Objects;
import java.util.Set;
import java.util.UUID;
import org.springframework.jdbc.core.JdbcTemplate;

/**
 * Founder, 10 December 2026: drivers report road events, Waze-style, and only drivers see them. Kinds: traffic jam,
 * accident, road check (police or gendarmerie, shown neutrally), speed camera. A report by one driver is « attention »;
 * it is confirmed once at least {@link #CONFIRMED} distinct drivers reported the same kind within
 * {@link #SAME_PLACE_METRES} m. It disappears by itself after the lifetime of its kind, counted from its latest
 * confirmation, or when {@link #GONE_TO_END} distinct drivers say « Plus là ».
 * <p>
 * A driver counts once per report: reporting again what he already reported changes nothing (no self-confirmation).
 * Nobody ever learns who reported or confirmed: the views carry no account, no vote, and positions rounded to about
 * 11 m. Every operation runs inside the authenticated session's transaction, refusals as values; the time is the
 * server's (the session clock).
 */
public final class PersistentRoadReportService {
    public static final Set<String> KINDS = Set.of("traffic", "accident", "check", "camera");
    public static final Map<String, Duration> LIFETIMES = Map.of("traffic", Duration.ofMinutes(30), "accident", Duration.ofMinutes(60),
            "check", Duration.ofMinutes(60), "camera", Duration.ofMinutes(180));
    public static final double SAME_PLACE_METRES = 500, AROUND_METRES = 15_000;
    public static final int CONFIRMED = 2, GONE_TO_END = 2, LISTED = 100;
    /** Per driver and per rolling hour: reports (new ones and confirmations), and « Plus là ». */
    public static final int REPORTS_PER_HOUR = 12, GONE_PER_HOUR = 30;
    static final Duration WINDOW = Duration.ofHours(1);
    /** Ended or expired reports, and their votes, are erased this long after their end (the hourly limits need them). */
    static final Duration KEPT_AFTER_END = Duration.ofHours(1);
    /** Rows of a box read at most, roughly nearest first, before the exact distance is computed. */
    static final int SCANNED = 2000;
    /**
     * Security review of 10 December 2026: a report, a confirmation or a « Plus là » is accepted only from a driver online
     * whose own position (sent by the app, at most {@link #POSITION_FRESHNESS} old) is within {@link #NEAR_METRES} m of
     * the place; the list only around his own position. Two accounts can no longer forge or erase an alert from afar.
     */
    public static final double NEAR_METRES = 1_000, LISTING_NEAR_METRES = 2_000;
    static final Duration POSITION_FRESHNESS = Duration.ofSeconds(120);

    /** The driver's own fresh position, read with a lock inside the session transaction; null when offline or stale. */
    @FunctionalInterface
    public interface DriverPositions {
        GeoPoint freshLocked(UUID driver, Instant now, Duration freshness);
    }

    /** Driver accesses that may report and read, the same as going online. */
    static final Set<String> DRIVER_ACCESSES = Set.of("active", "provisional");

    /**
     * What a driver sees of a report, and nothing more. {@code mine}: the reader already said he saw it (reported or
     * confirmed), so the app hides « Confirmer ».
     */
    public record ReportView(UUID reportId, String kind, double latitude, double longitude, boolean confirmed, int confirmations,
            Instant expiresAt, boolean mine) {
        @Override public String toString() { return "ReportView[REDACTED]"; }
    }
    /** {@code created}: a new report; otherwise the existing one it confirmed (or had already been confirmed by him). */
    public record Reported(ReportView report, boolean created) {
        @Override public String toString() { return "Reported[REDACTED]"; }
    }
    private record Out<T>(T value, RoadReportException.Code refusal, long retryAfterSeconds) {
        Out(T value) { this(value, null, 0); }
        Out(RoadReportException.Code refusal) { this(null, refusal, 0); }
    }
    private record Row(String id, String kind, BigDecimal latitude, BigDecimal longitude, int confirmations, Instant expiresAt,
            Instant createdAt, boolean mine, double metres) { }

    private final PersistentSessionService sessions;
    private final JdbcTemplate jdbc;
    private final PersistentDriverApplicationService applications;
    private final DriverPositions positions;
    private final String gate;

    public PersistentRoadReportService(PersistentSessionService sessions, JdbcTemplate jdbc, PersistentDriverApplicationService applications,
            DriverPositions positions) {
        this.positions = Objects.requireNonNull(positions);
        this.sessions = Objects.requireNonNull(sessions);
        this.jdbc = Objects.requireNonNull(jdbc);
        this.applications = Objects.requireNonNull(applications);
        if (!sessions.usesDataSource(jdbc.getDataSource())) throw new IllegalArgumentException("ROAD_REPORT_DEPENDENCIES_MISMATCH");
        this.gate = sessions.identityGateHash();
    }

    /** Whether a driver may read the reports around: his rights as just read for his position, when shared. */
    private volatile java.util.function.BiPredicate<UUID, Instant> rights = this::driver;
    /** Only for what is shown: a report or a vote always reads his whole file again. */
    public void useRights(java.util.function.BiPredicate<UUID, Instant> rights) { this.rights = Objects.requireNonNull(rights); }

    /**
     * A driver reports {@code kind} at {@code where}. An active report of the same kind within {@link #SAME_PLACE_METRES}
     * m (the nearest) is confirmed instead, if this driver had not said he saw it yet; its lifetime starts again.
     */
    public Reported report(char[] token, String client, String kind, GeoPoint where) {
        if (kind == null || !KINDS.contains(kind)) throw invalid();
        requireServed(where);
        return unwrap(sessions.withAuthenticatedSession(token, client, session -> {
            Instant now = micros(session.serverTime());
            String actor = session.accountId().toString();
            if (!driver(session.accountId(), now)) return new Out<Reported>(RoadReportException.Code.DRIVER_NOT_ALLOWED);
            double lat = where.latitude().doubleValue(), lng = where.longitude().doubleValue();
            if (!near(session.accountId(), now, lat, lng, NEAR_METRES)) return new Out<Reported>(RoadReportException.Code.TOO_FAR_FROM_REPORT);
            Row nearest = rows(kind, lat, lng, SAME_PLACE_METRES, actor, now).stream().findFirst().orElse(null);
            // A lost answer sent again, or the same driver reporting the same thing: nothing changes, nothing is counted.
            if (nearest != null && nearest.mine()) return new Out<>(new Reported(view(nearest), false));
            Out<Reported> limited = limit(actor, "seen", REPORTS_PER_HOUR, now);
            if (limited != null) return limited;
            Instant expires = now.plus(LIFETIMES.get(kind));
            if (nearest != null) {
                jdbc.update("INSERT INTO road_report_vote (gate_hash,report_id,account_id,vote,voted_at) VALUES (?,?,?,'seen',?)",
                        gate, nearest.id(), actor, sql(now));
                jdbc.update("UPDATE road_report SET confirmations=confirmations+1,last_seen_at=?,expires_at=? WHERE gate_hash=? AND id=? AND state='active'",
                        sql(now), sql(expires), gate, nearest.id());
                return new Out<>(new Reported(view(new Row(nearest.id(), kind, nearest.latitude(), nearest.longitude(),
                        nearest.confirmations() + 1, expires, nearest.createdAt(), true, nearest.metres())), false));
            }
            UUID id = UUID.randomUUID();
            BigDecimal latitude = where.latitude().setScale(6, RoundingMode.UNNECESSARY), longitude = where.longitude().setScale(6, RoundingMode.UNNECESSARY);
            jdbc.update("INSERT INTO road_report (gate_hash,id,kind,latitude,longitude,created_at,last_seen_at,expires_at,confirmations,gone_votes,state) "
                    + "VALUES (?,?,?,?,?,?,?,?,1,0,'active')", gate, id.toString(), kind, latitude, longitude, sql(now), sql(now), sql(expires));
            jdbc.update("INSERT INTO road_report_vote (gate_hash,report_id,account_id,vote,voted_at) VALUES (?,?,?,'seen',?)",
                    gate, id.toString(), actor, sql(now));
            return new Out<>(new Reported(view(new Row(id.toString(), kind, latitude, longitude, 1, expires, now, true, 0)), true));
        }));
    }

    /**
     * « Plus là »: once per driver and per report (the one who reported it may too). At {@link #GONE_TO_END} distinct
     * drivers the report ends. An unknown, ended or expired report is NOT_FOUND.
     */
    public void gone(char[] token, String client, UUID reportId) {
        if (reportId == null) throw invalid();
        unwrap(sessions.withAuthenticatedSession(token, client, session -> {
            Instant now = micros(session.serverTime());
            String actor = session.accountId().toString(), id = reportId.toString();
            if (!driver(session.accountId(), now)) return new Out<Boolean>(RoadReportException.Code.DRIVER_NOT_ALLOWED);
            var found = jdbc.query("SELECT gone_votes,latitude,longitude FROM road_report WHERE gate_hash=? AND id=? AND state='active' AND expires_at>? FOR UPDATE",
                    (rs, n) -> new Object[] {rs.getInt(1), rs.getBigDecimal(2), rs.getBigDecimal(3)}, gate, id, sql(now));
            if (found.isEmpty()) return new Out<Boolean>(RoadReportException.Code.NOT_FOUND);
            if (!near(session.accountId(), now, ((BigDecimal) found.getFirst()[1]).doubleValue(), ((BigDecimal) found.getFirst()[2]).doubleValue(), NEAR_METRES)) {
                return new Out<Boolean>(RoadReportException.Code.TOO_FAR_FROM_REPORT);
            }
            var votes = List.of((Integer) found.getFirst()[0]);
            Integer already = jdbc.queryForObject("SELECT COUNT(*) FROM road_report_vote WHERE gate_hash=? AND report_id=? AND account_id=? AND vote='gone'",
                    Integer.class, gate, id, actor);
            if (already != null && already > 0) return new Out<>(Boolean.FALSE);
            Out<Boolean> limited = limit(actor, "gone", GONE_PER_HOUR, now);
            if (limited != null) return limited;
            jdbc.update("INSERT INTO road_report_vote (gate_hash,report_id,account_id,vote,voted_at) VALUES (?,?,?,'gone',?)", gate, id, actor, sql(now));
            boolean ends = votes.getFirst() + 1 >= GONE_TO_END;
            jdbc.update("UPDATE road_report SET gone_votes=gone_votes+1,state=?,ended_at=? WHERE gate_hash=? AND id=? AND state='active'",
                    ends ? "ended" : "active", ends ? sql(now) : null, gate, id);
            return new Out<>(ends);
        }));
    }

    /** Active reports within {@link #AROUND_METRES} m of {@code centre}, nearest first, {@link #LISTED} at most. */
    public List<ReportView> around(char[] token, String client, GeoPoint centre) {
        requireServed(centre);
        return unwrap(sessions.withAuthenticatedRead(token, client, session -> {
            Instant now = micros(session.serverTime());
            if (!rights.test(session.accountId(), now)) return new Out<List<ReportView>>(RoadReportException.Code.DRIVER_NOT_ALLOWED);
            if (!near(session.accountId(), now, centre.latitude().doubleValue(), centre.longitude().doubleValue(), LISTING_NEAR_METRES)) {
                return new Out<List<ReportView>>(RoadReportException.Code.TOO_FAR_FROM_REPORT);
            }
            var rows = rows(null, centre.latitude().doubleValue(), centre.longitude().doubleValue(), AROUND_METRES,
                    session.accountId().toString(), now);
            return new Out<>(rows.stream().limit(LISTED).map(PersistentRoadReportService::view).toList());
        }));
    }

    /** Reports ended or expired more than {@link #KEPT_AFTER_END} ago are erased with their votes. Returns how many. */
    public int sweep(Instant now, int limit) {
        LocalDateTime before = sql(micros(now).minus(KEPT_AFTER_END));
        var ids = jdbc.queryForList("SELECT id FROM road_report WHERE gate_hash=? AND (expires_at<=? OR (state='ended' AND ended_at<=?)) "
                + "ORDER BY expires_at LIMIT " + Math.max(1, Math.min(limit, 5000)), String.class, gate, before, before);
        int erased = 0;
        for (String id : ids) {
            jdbc.update("DELETE FROM road_report_vote WHERE gate_hash=? AND report_id=?", gate, id);
            erased += jdbc.update("DELETE FROM road_report WHERE gate_hash=? AND id=?", gate, id);
        }
        return erased;
    }

    // ---- Internals ----

    /** The driver is online with a fresh position within {@code metres} of the point (his presence row stays locked). */
    private boolean near(UUID account, Instant now, double lat, double lng, double metres) {
        GeoPoint at = positions.freshLocked(account, now, POSITION_FRESHNESS);
        return at != null && metres(at.latitude().doubleValue(), at.longitude().doubleValue(), lat, lng) <= metres;
    }

    /** An approved driver allowed to go online now (inside the session's transaction). */
    private boolean driver(UUID account, Instant now) {
        return DRIVER_ACCESSES.contains(DriverAccessService.evaluate(applications.accessBasisLocked(account, now), now).access());
    }

    /** Null within the limit; otherwise the refusal with the wait until the oldest counted vote leaves the hour. */
    private <T> Out<T> limit(String actor, String vote, int max, Instant now) {
        LocalDateTime since = sql(now.minus(WINDOW));
        Integer count = jdbc.queryForObject("SELECT COUNT(*) FROM road_report_vote WHERE gate_hash=? AND account_id=? AND vote=? AND voted_at>?",
                Integer.class, gate, actor, vote, since);
        if (count == null || count < max) return null;
        LocalDateTime oldest = jdbc.queryForObject("SELECT MIN(voted_at) FROM road_report_vote WHERE gate_hash=? AND account_id=? AND vote=? AND voted_at>?",
                LocalDateTime.class, gate, actor, vote, since);
        long wait = oldest == null ? WINDOW.toSeconds() : retryAfter(instant(oldest).plus(WINDOW), now);
        return new Out<>(null, RoadReportException.Code.TOO_MANY_REQUESTS, wait);
    }

    /** Active reports (of {@code kind}, or all) within {@code metres}, nearest first; {@code mine} for {@code reader}. */
    private List<Row> rows(String kind, double lat, double lng, double metres, String reader, Instant now) {
        double[] box = box(lat, lng, metres);
        List<Object> args = new ArrayList<>(List.of(reader, gate, sql(now), degrees(box[0], RoundingMode.FLOOR), degrees(box[1], RoundingMode.CEILING),
                degrees(box[2], RoundingMode.FLOOR), degrees(box[3], RoundingMode.CEILING)));
        if (kind != null) args.add(kind);
        args.add(BigDecimal.valueOf(lat));
        args.add(BigDecimal.valueOf(lng));
        List<Row> found = new ArrayList<>(jdbc.query("SELECT r.id,r.kind,r.latitude,r.longitude,r.confirmations,r.expires_at,r.created_at,v.account_id "
                + "FROM road_report r LEFT JOIN road_report_vote v ON v.gate_hash=r.gate_hash AND v.report_id=r.id AND v.account_id=? AND v.vote='seen' "
                + "WHERE r.gate_hash=? AND r.state='active' AND r.expires_at>? AND r.latitude BETWEEN ? AND ? AND r.longitude BETWEEN ? AND ?"
                + (kind != null ? " AND r.kind=?" : "") + " ORDER BY ABS(r.latitude-?)+ABS(r.longitude-?) LIMIT " + SCANNED,
                (rs, n) -> {
                    BigDecimal rowLat = rs.getBigDecimal(3), rowLng = rs.getBigDecimal(4);
                    return new Row(rs.getString(1), rs.getString(2), rowLat, rowLng, rs.getInt(5), instant(rs.getObject(6, LocalDateTime.class)),
                            instant(rs.getObject(7, LocalDateTime.class)), rs.getString(8) != null,
                            metres(lat, lng, rowLat.doubleValue(), rowLng.doubleValue()));
                }, args.toArray()));
        found.removeIf(row -> row.metres() > metres);
        found.sort(Comparator.comparingDouble(Row::metres).thenComparing(Row::createdAt).thenComparing(Row::id));
        return found;
    }

    private static ReportView view(Row row) {
        return new ReportView(UUID.fromString(row.id()), row.kind(), rounded(row.latitude()), rounded(row.longitude()),
                row.confirmations() >= CONFIRMED, row.confirmations(), row.expiresAt(), row.mine());
    }

    /** Returned positions are rounded to 4 decimals (about 11 m). */
    static double rounded(BigDecimal degrees) { return degrees.setScale(4, RoundingMode.HALF_UP).doubleValue(); }

    /** Great-circle distance in metres. */
    static double metres(double lat1, double lng1, double lat2, double lng2) {
        double a1 = Math.toRadians(lat1), a2 = Math.toRadians(lat2), dLat = a2 - a1, dLng = Math.toRadians(lng2 - lng1);
        double h = Math.sin(dLat / 2) * Math.sin(dLat / 2) + Math.cos(a1) * Math.cos(a2) * Math.sin(dLng / 2) * Math.sin(dLng / 2);
        return 2 * 6_371_000.0 * Math.asin(Math.min(1, Math.sqrt(h)));
    }

    /** {minLat, maxLat, minLng, maxLng} containing every point within {@code metres} (a little wider, never narrower). */
    static double[] box(double lat, double lng, double metres) {
        double dLat = metres / 110_000.0;
        double widest = Math.min(89, Math.abs(lat) + dLat);
        double dLng = metres / (110_000.0 * Math.cos(Math.toRadians(widest)));
        return new double[] { lat - dLat, lat + dLat, lng - dLng, lng + dLng };
    }

    /**
     * A point given by the phone: finite, at most six decimals (GeoPoint), and inside Cameroon or, since the founder's
     * 18 December 2026 request (« en tout cas dans ma région du nord »), inside the Nord in France.
     */
    static void requireServed(GeoPoint point) {
        if (point == null) throw invalid();
        double lat = point.latitude().doubleValue(), lng = point.longitude().doubleValue();
        if (!Double.isFinite(lat) || !Double.isFinite(lng)
                || !(CameroonCities.inCameroon(lat, lng) || com.waka.geo.ServedAreas.NORD.covers(point))) throw invalid();
    }

    static long retryAfter(Instant free, Instant now) {
        long millis = Duration.between(now, free).toMillis();
        return Math.max(1, (millis + 999) / 1000);
    }

    private static BigDecimal degrees(double value, RoundingMode mode) { return BigDecimal.valueOf(value).setScale(6, mode); }
    private static RoadReportException invalid() { return new RoadReportException(RoadReportException.Code.INVALID_REQUEST); }
    private static Instant micros(Instant instant) { return instant.truncatedTo(ChronoUnit.MICROS); }
    private static Instant instant(LocalDateTime value) { return value.toInstant(ZoneOffset.UTC); }
    private static LocalDateTime sql(Instant value) { return LocalDateTime.ofInstant(value, ZoneOffset.UTC); }

    private static <T> T unwrap(Out<T> outcome) {
        if (outcome.refusal() != null) throw new RoadReportException(outcome.refusal(), outcome.retryAfterSeconds());
        return outcome.value();
    }

    @Override public String toString() { return "PersistentRoadReportService[REDACTED]"; }
}
