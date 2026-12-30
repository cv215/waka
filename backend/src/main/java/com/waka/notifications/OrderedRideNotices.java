package com.waka.notifications;

import com.waka.identity.admin.CameroonCities;
import com.waka.identity.session.PersistentSessionService;
import java.sql.ResultSet;
import java.sql.SQLException;
import java.time.Duration;
import java.time.Instant;
import java.time.LocalDateTime;
import java.time.ZoneOffset;
import java.time.temporal.ChronoUnit;
import java.util.LinkedHashMap;
import java.util.List;
import java.util.Map;
import java.util.Objects;
import java.util.UUID;
import java.util.function.Predicate;
import java.util.stream.Collectors;
import org.springframework.jdbc.core.JdbcTemplate;

/**
 * K102 (founder, 26 December 2026): « met une notification qui signale à tout les chauffeur qu'une course + lieu(ville) a été
 * commandé ».
 * <ul>
 *   <li>To every approved driver who takes notifications on a phone and left the switch on, wherever he is, online or not.
 *   The call that rings (« course près de moi », the ride offered to him) stays what it is: this one is silent.</li>
 *   <li>The town only: never who ordered, from where, to where, nor for how much.</li>
 *   <li>One message every {@value #SPACING_MINUTES} minutes at most, with all the rides ordered since the last one. Only
 *   real orders, and one per client every {@value #CLIENT_MINUTES} minutes: nobody can make all the phones light up by
 *   ordering again and again.</li>
 * </ul>
 * What was told is written down before anything leaves: neither a restart nor a second server tells it twice.
 */
public final class OrderedRideNotices {
    static final int SPACING_MINUTES = 10, CLIENT_MINUTES = 30, SECOND_THOUGHT_MINUTES = 5, DRIVERS_PER_ROUND = 5000, RIDES_READ = 1000, TOWNS_NAMED = 3;
    /** A little longer than the spacing: a ride ordered just after a message is in the next one. */
    static final Duration SPACING = Duration.ofMinutes(SPACING_MINUTES), RECENT = SPACING.plusMinutes(2), ROUND_BUDGET = Duration.ofSeconds(45);
    static final int STOP_AFTER_FAILURES = 20;
    static final String KIND = "ride_ordered";

    /** {@code stopped}: cut short (failures or time); the next round, a minute later, goes on with the others. */
    public record Round(int sent, int failed, boolean stopped) { }
    /** {@code city}: the code kept with the price of the ride, or null. */
    record Ordered(String client, String city, Instant at) { }
    record Text(String title, String body) { }
    private record Driver(String id, boolean english, Instant toldUntil) { }

    private final PersistentSessionService sessions;
    private final JdbcTemplate jdbc;
    private final NotificationService notifications;
    private final Predicate<UUID> examiner;
    private final String gate;

    /** @param examiner a store's examination account: neither his orders nor his phone count */
    public OrderedRideNotices(PersistentSessionService sessions, JdbcTemplate jdbc, NotificationService notifications, Predicate<UUID> examiner) {
        this.sessions = Objects.requireNonNull(sessions);
        this.jdbc = Objects.requireNonNull(jdbc);
        if (!sessions.usesDataSource(jdbc.getDataSource())) throw new IllegalArgumentException("ORDER_NOTICE_MISMATCH");
        this.notifications = Objects.requireNonNull(notifications);
        this.examiner = Objects.requireNonNull(examiner);
        this.gate = sessions.identityGateHash();
    }

    // ---- The driver's switch ----

    public boolean on(char[] token, String client) {
        return sessions.withAuthenticatedRead(token, client, session -> {
            var rows = jdbc.queryForList("SELECT order_alerts FROM driver_alert_setting WHERE gate_hash=? AND account_id=?", Integer.class,
                    gate, session.accountId().toString());
            return rows.isEmpty() || rows.getFirst() == 1;
        });
    }

    public boolean change(char[] token, String client, boolean on) {
        return sessions.withAuthenticatedSession(token, client, session -> {
            jdbc.update("INSERT INTO driver_alert_setting (gate_hash,account_id,order_alerts,updated_at) VALUES (?,?,?,?) "
                    + "ON DUPLICATE KEY UPDATE order_alerts=VALUES(order_alerts),updated_at=VALUES(updated_at)", gate, session.accountId().toString(),
                    on ? 1 : 0, sql(session.serverTime()));
            return on;
        });
    }

    // ---- The round ----

    /** One round (every minute). Never call it inside a transaction: it waits for the push services. */
    public synchronized Round run(Instant moment) {
        if (!notifications.pushConfigured()) return new Round(0, 0, false);
        Instant now = moment.truncatedTo(ChronoUnit.MICROS);
        List<Ordered> ordered = ordered(now);
        if (ordered.isEmpty()) return new Round(0, 0, false);
        long until = System.nanoTime() + ROUND_BUDGET.toNanos();
        int sent = 0, failed = 0, inRow = 0;
        for (Driver driver : drivers(now)) {
            if (examiner.test(UUID.fromString(driver.id))) continue;
            // His own order is no news to him.
            List<Ordered> news = ordered.stream().filter(ride -> !ride.client.equals(driver.id)
                    && (driver.toldUntil == null || ride.at.isAfter(driver.toldUntil))).toList();
            if (news.isEmpty()) continue;
            if (inRow >= STOP_AFTER_FAILURES || System.nanoTime() > until) return new Round(sent, failed, true);
            if (!claim(driver.id, now)) continue;
            NotificationService.Delivery delivery;
            try {
                Text text = text(driver.english, news);
                delivery = notifications.deliver(UUID.fromString(driver.id), new PushSender.Message(text.title, text.body, KIND, Map.of(),
                        PushSender.SILENT_CHANNEL, (int) SPACING.toSeconds(), false), now);
            } catch (RuntimeException oneFailed) { delivery = NotificationService.Delivery.FAILED; }
            switch (delivery) {
                case SENT -> { sent++; inRow = 0; }
                case FAILED -> { failed++; inRow++; }
                case NONE -> { }
            }
        }
        return new Round(sent, failed, false);
    }

    /**
     * The rides ordered lately and still wanted, the first of each client in each half hour of the clock. One given up and
     * ordered again within {@value #SECOND_THOUGHT_MINUTES} minutes (another destination) still counts; giving up again and
     * again does not light the phones each time.
     */
    private List<Ordered> ordered(Instant now) {
        return jdbc.query("SELECT s.client_account_id,q.city_code,s.created_at FROM ride_search s JOIN quote q ON q.gate_hash=s.gate_hash AND q.id=s.quote_id "
                + "WHERE s.gate_hash=? AND s.state<>'cancelled' AND s.created_at>? AND s.created_at<=? AND NOT EXISTS (SELECT 1 FROM ride_search e WHERE e.gate_hash=s.gate_hash "
                + "AND e.client_account_id=s.client_account_id AND e.created_at<s.created_at AND (e.state<>'cancelled' "
                + "OR e.created_at<s.created_at - INTERVAL " + SECOND_THOUGHT_MINUTES + " MINUTE) AND e.created_at>s.created_at - INTERVAL " + CLIENT_MINUTES + " MINUTE "
                + "AND FLOOR(TIMESTAMPDIFF(MINUTE,'2026-01-01',e.created_at)/" + CLIENT_MINUTES + ")=FLOOR(TIMESTAMPDIFF(MINUTE,'2026-01-01',s.created_at)/" + CLIENT_MINUTES + ")) "
                + "ORDER BY s.created_at DESC,s.id LIMIT " + RIDES_READ, (rs, n) -> new Ordered(rs.getString(1), rs.getString(2), instant(rs, 3)),
                gate, sql(now.minus(RECENT)), sql(now)).stream().filter(ride -> !examiner.test(UUID.fromString(ride.client))).toList();
    }

    /** Whoever was told the longest ago first, so that a round cut short leaves nobody out twice. */
    private List<Driver> drivers(Instant now) {
        return jdbc.query("SELECT a.id,COALESCE(p.language,'fr'),t.told_until FROM identity_account a "
                + "LEFT JOIN notification_preference p ON p.gate_hash=a.gate_hash AND p.account_id=a.id "
                + "LEFT JOIN driver_order_notice t ON t.gate_hash=a.gate_hash AND t.account_id=a.id "
                + "LEFT JOIN driver_alert_setting s ON s.gate_hash=a.gate_hash AND s.account_id=a.id "
                + "WHERE a.gate_hash=? AND a.status='ACTIVE' AND COALESCE(s.order_alerts,1)=1 AND (t.told_until IS NULL OR t.told_until<=?) "
                + "AND EXISTS (SELECT 1 FROM driver_application d WHERE d.gate_hash=a.gate_hash AND d.account_id=a.id AND d.state='approved' "
                + "AND (d.open_marker=1 OR d.serving_marker=1)) "
                + "AND EXISTS (SELECT 1 FROM push_device v WHERE v.gate_hash=a.gate_hash AND v.account_id=a.id) ORDER BY t.told_until,a.id LIMIT " + DRIVERS_PER_ROUND,
                (rs, n) -> new Driver(rs.getString(1), "en".equals(rs.getString(2)), instant(rs, 3)), gate, sql(now.minus(SPACING)));
    }

    private boolean claim(String driver, Instant now) {
        return jdbc.update("UPDATE driver_order_notice SET told_until=? WHERE gate_hash=? AND account_id=? AND told_until<=?", sql(now), gate, driver,
                    sql(now.minus(SPACING))) == 1
                || jdbc.update("INSERT IGNORE INTO driver_order_notice (gate_hash,account_id,told_until) VALUES (?,?,?)", gate, driver, sql(now)) == 1;
    }

    /** « Une course vient d’être commandée à Douala »; several: how many, and in which towns, the busiest first. */
    static Text text(boolean english, List<Ordered> rides) {
        Map<String, Long> towns = rides.stream().collect(Collectors.groupingBy(ride -> town(english, ride.city), LinkedHashMap::new, Collectors.counting()));
        int count = rides.size();
        String open = english ? "Go online in Ouimoon to receive the rides near you." : "Mets-toi en ligne sur Ouimoon pour recevoir les courses près de toi.";
        if (towns.size() == 1) {
            String town = towns.keySet().iterator().next();
            return new Text(english ? (count == 1 ? "A ride was just ordered " : count + " rides were just ordered ") + town
                    : (count == 1 ? "Une course vient d’être commandée " : count + " courses viennent d’être commandées ") + town, open);
        }
        var busiest = towns.entrySet().stream().sorted(Map.Entry.<String, Long>comparingByValue().reversed().thenComparing(Map.Entry.comparingByKey())).toList();
        String named = busiest.stream().limit(TOWNS_NAMED).map(town -> town.getValue() + " " + town.getKey()).collect(Collectors.joining(", "));
        long others = busiest.stream().skip(TOWNS_NAMED).mapToLong(Map.Entry::getValue).sum();
        if (others > 0) named += english ? ", " + others + " elsewhere" : ", " + others + " ailleurs";
        return new Text(english ? count + " rides were just ordered" : count + " courses viennent d’être commandées", named + ". " + open);
    }

    private static String town(boolean english, String code) {
        if (code == null || CameroonCities.UNKNOWN.equals(code) || CameroonCities.OTHER.equals(code)) return english ? "in another town" : "dans une autre ville";
        String label = CameroonCities.label(code);
        if ("FRANCE".equals(code)) return english ? "in France" : "en France";
        return (english ? "in " : "à ") + label;
    }

    private static Instant instant(ResultSet rs, int column) throws SQLException {
        LocalDateTime value = rs.getObject(column, LocalDateTime.class);
        return value == null ? null : value.toInstant(ZoneOffset.UTC);
    }
    private static LocalDateTime sql(Instant value) { return LocalDateTime.ofInstant(value.truncatedTo(ChronoUnit.MICROS), ZoneOffset.UTC); }
    @Override public String toString() { return "OrderedRideNotices[REDACTED]"; }
}
