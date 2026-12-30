package com.waka.identity.admin;

import com.waka.notifications.ActivityNotifications;
import java.time.Duration;
import java.time.Instant;
import java.time.LocalDateTime;
import java.time.ZoneOffset;
import java.time.temporal.ChronoUnit;
import java.util.ArrayList;
import java.util.LinkedHashMap;
import java.util.List;
import java.util.Map;
import java.util.Objects;
import java.util.UUID;
import org.springframework.jdbc.core.JdbcTemplate;

/**
 * Founder, 13 December 2026 (notifications that make clients open Ouimoon, « 5 notifications minimum par jour »): the
 * setting (how many a day per person, between which hours of Douala, from how many rides a week a town's figure is
 * told) is read and changed with SETTINGS only (the founder's, and whoever he gave it to, K106), each change kept with its author and
 * audited; the same Idempotency-Key with the same values is the same change, with other values IDEMPOTENCY_KEY_REUSED.
 * The counts by kind (sent, opened, turned off, over 7 and 30 days) are read with the statistics (STATISTICS). Counts
 * only: nobody is named.
 */
public final class ActivityNotificationsAdmin {
    /** {@code updatedBy}: a post label (« Fondateur »...), never an address; null with {@code updatedAt} until a change. */
    public record SettingsView(int perDay, int startHour, int endHour, int weeklyRidesMin, int maxPerDay, int earliestHour, int latestHour,
            Instant updatedAt, String updatedBy) { }
    public record ChangeOutcome(SettingsView settings, boolean idempotentReplay) { }
    /** One kind over a period: notifications that reached a phone or browser, those opened, people who turned them off. */
    public record KindCount(String kind, int sent, int opened, int turnedOff) { }
    public record MetricsView(List<KindCount> lastSevenDays, List<KindCount> lastThirtyDays, Instant countedAt) { }
    private record Outcome<T>(T value, AdminException.Code refusal) { }
    static final List<String> KINDS = List.of("first_ride", "voyage_seats", "drivers_nearby", "city_moment", "weekly_rides", "ride_wish", "none");

    private final PersistentAdminService admin;
    private final AdminTeam team;
    private final JdbcTemplate jdbc;
    private final String gate;

    public ActivityNotificationsAdmin(PersistentAdminService admin, AdminTeam team) {
        this.admin = Objects.requireNonNull(admin);
        this.team = Objects.requireNonNull(team);
        this.jdbc = admin.jdbc();
        this.gate = admin.gate();
    }

    public SettingsView settings(char[] token, String client, char[] adminToken) {
        return unwrap(admin.withAdmin(token, client, adminToken, AdminFunction.SETTINGS,
                (session, context) -> new Outcome<>(view(), null), code -> new Outcome<SettingsView>(null, code)));
    }

    /**
     * Sets the four values. A value null: present but not a whole number. Out of range (0 to 10 a day; start 7 to 19;
     * end 9 to 21; two hours at least; 1 to 1 000 000 rides): SETTING_OUT_OF_RANGE, after the rights (a caller without
     * SETTINGS always gets NOT_AUTHORIZED first).
     */
    public ChangeOutcome change(char[] token, String client, char[] adminToken, UUID key, Long perDay, Long startHour, Long endHour,
            Long weeklyRidesMin) {
        if (key == null) throw new AdminException(AdminException.Code.INVALID_REQUEST);
        boolean[] replay = new boolean[1];
        SettingsView view = unwrap(admin.withAdmin(token, client, adminToken, AdminFunction.SETTINGS, (session, context) -> {
            if (!whole(perDay) || !whole(startHour) || !whole(endHour) || !whole(weeklyRidesMin)
                    || !ActivityNotifications.Settings.valid(perDay.intValue(), startHour.intValue(), endHour.intValue(), weeklyRidesMin.intValue())) {
                return new Outcome<SettingsView>(null, AdminException.Code.SETTING_OUT_OF_RANGE);
            }
            int day = perDay.intValue(), start = startHour.intValue(), end = endHour.intValue(), rides = weeklyRidesMin.intValue();
            String actor = context.accountId().toString();
            String request = admin.crypto().requestHash("waka-activity-setting-v1", gate, actor, key.toString());
            String payload = admin.crypto().requestHash("waka-activity-setting-payload-v1", gate, actor, day + "|" + start + "|" + end + "|" + rides);
            List<String> previous = jdbc.query("SELECT payload_mac FROM activity_notification_setting_change WHERE gate_hash=? AND request_mac=? FOR UPDATE",
                    (rs, n) -> rs.getString(1), gate, request);
            if (!previous.isEmpty()) {
                if (!AdminCrypto.equal(previous.getFirst(), payload)) return new Outcome<SettingsView>(null, AdminException.Code.IDEMPOTENCY_KEY_REUSED);
                replay[0] = true;
                return new Outcome<>(view(), null);
            }
            Instant now = session.serverTime().truncatedTo(ChronoUnit.MICROS);
            jdbc.update("INSERT INTO activity_notification_setting (gate_hash,per_day,start_hour,end_hour,weekly_rides_min,updated_at,updated_by) "
                    + "VALUES (?,?,?,?,?,?,?) ON DUPLICATE KEY UPDATE per_day=VALUES(per_day),start_hour=VALUES(start_hour),end_hour=VALUES(end_hour),"
                    + "weekly_rides_min=VALUES(weekly_rides_min),updated_at=VALUES(updated_at),updated_by=VALUES(updated_by)",
                    gate, day, start, end, rides, sql(now), actor);
            jdbc.update("INSERT INTO activity_notification_setting_change (gate_hash,id,per_day,start_hour,end_hour,weekly_rides_min,changed_at,"
                    + "changed_by,request_mac,payload_mac) VALUES (?,?,?,?,?,?,?,?,?,?)",
                    gate, UUID.randomUUID().toString(), day, start, end, rides, sql(now), actor, request, payload);
            admin.auditEvent(now, "ACTIVITY_NOTIFICATIONS_CHANGED", actor, context.scope(AdminFunction.SETTINGS), "activity_notification_setting",
                    "activity", "PER_DAY_" + day + "_HOURS_" + start + "_" + end + "_RIDES_" + rides, context.adminSessionId().toString());
            return new Outcome<>(view(), null);
        }, code -> new Outcome<SettingsView>(null, code)));
        return new ChangeOutcome(view, replay[0]);
    }

    /** The counts by kind over the last 7 and 30 days (STATISTICS). */
    public MetricsView metrics(char[] token, String client, char[] adminToken) {
        return unwrap(admin.withAdmin(token, client, adminToken, AdminFunction.STATISTICS, (session, context) -> {
            Instant now = session.serverTime().truncatedTo(ChronoUnit.MICROS);
            return new Outcome<>(new MetricsView(counts(now.minus(Duration.ofDays(7))), counts(now.minus(Duration.ofDays(30))), now), null);
        }, code -> new Outcome<MetricsView>(null, code)));
    }

    private List<KindCount> counts(Instant from) {
        Map<String, int[]> counts = new LinkedHashMap<>();
        for (String kind : KINDS) counts.put(kind, new int[3]);
        jdbc.query("SELECT kind,SUM(state='sent'),SUM(opened_at IS NOT NULL) FROM activity_notification_sent WHERE gate_hash=? AND created_at>=? GROUP BY kind",
                rs -> {
                    int[] c = counts.get(rs.getString(1));
                    if (c != null) { c[0] = rs.getInt(2); c[1] = rs.getInt(3); }
                }, gate, sql(from));
        jdbc.query("SELECT kind,COUNT(*) FROM activity_notification_optout WHERE gate_hash=? AND created_at>=? GROUP BY kind",
                rs -> {
                    int[] c = counts.get(rs.getString(1));
                    if (c != null) c[2] = rs.getInt(2);
                }, gate, sql(from));
        List<KindCount> out = new ArrayList<>();
        counts.forEach((kind, c) -> out.add(new KindCount(kind, c[0], c[1], c[2])));
        return List.copyOf(out);
    }

    private SettingsView view() {
        var rows = jdbc.query("SELECT per_day,start_hour,end_hour,weekly_rides_min,updated_at,updated_by FROM activity_notification_setting WHERE gate_hash=?",
                (rs, n) -> new Object[] { rs.getInt(1), rs.getInt(2), rs.getInt(3), rs.getInt(4),
                        rs.getObject(5, LocalDateTime.class).toInstant(ZoneOffset.UTC), rs.getString(6) }, gate);
        ActivityNotifications.Settings d = ActivityNotifications.Settings.DEFAULT;
        if (rows.isEmpty()) return new SettingsView(d.perDay(), d.startHour(), d.endHour(), d.weeklyRidesMin(), 10, 7, 21, null, null);
        Object[] r = rows.getFirst();
        String by = (String) r[5];
        return new SettingsView((int) r[0], (int) r[1], (int) r[2], (int) r[3], 10, 7, 21, (Instant) r[4],
                team.postLabels(List.of(by)).getOrDefault(by, "Ancien membre"));
    }

    private static boolean whole(Long value) { return value != null && value >= 0 && value <= 1_000_000; }
    private static <T> T unwrap(Outcome<T> outcome) {
        if (outcome.refusal() != null) throw new AdminException(outcome.refusal());
        return outcome.value();
    }
    private static LocalDateTime sql(Instant value) { return LocalDateTime.ofInstant(value, ZoneOffset.UTC); }
    @Override public String toString() { return "ActivityNotificationsAdmin[REDACTED]"; }
}
