package com.waka.notifications;

import java.time.Clock;
import java.time.Duration;
import java.time.Instant;
import java.time.LocalDateTime;
import java.time.ZoneOffset;
import java.time.temporal.ChronoUnit;
import java.util.List;
import java.util.Map;
import java.util.Objects;
import java.util.UUID;
import java.util.function.BiFunction;
import org.springframework.jdbc.core.JdbcTemplate;

/**
 * Founder, 21 December 2026 (« Les trois blocs »): sends his message to everyone by notification, once per person. The
 * person is written down before the notification leaves ({@code cursor_account}): after a restart, or with a second server,
 * nobody gets it twice; at worst one person misses it. « info »: to those who accept notifications, between 8 a.m. and
 * 9 p.m. in Douala; « important » and the subscription's notices: to every phone signed up, at once. A message withdrawn, or
 * not sent a day after it was written, never leaves.
 */
public final class Announcements {
    public static final Duration SENT_WITHIN = Duration.ofHours(24);
    static final int BATCH = 200;
    private static final String DRIVER = "EXISTS (SELECT 1 FROM driver_application d WHERE d.gate_hash=a.gate_hash AND d.account_id=a.id "
            + "AND d.state='approved' AND (d.open_marker=1 OR d.serving_marker=1)";

    /** {@code left}: the round stopped on its time budget, the next one goes on. */
    public record Round(int people, int sent, int failed, boolean left) { }
    private record Waiting(UUID id, String fr, String en, String audience, boolean important, Instant createdAt, String cursor) { }
    private record Person(String id, String language) { }

    private final JdbcTemplate jdbc;
    private final String gate;
    private final BiFunction<UUID, PushSender.Message, NotificationService.Delivery> deliver;
    private final Clock clock;

    public Announcements(JdbcTemplate jdbc, String gate, NotificationService notifications, Clock clock) {
        this(jdbc, gate, (account, message) -> notifications.deliver(account, message, clock.instant()), clock);
    }
    public Announcements(JdbcTemplate jdbc, String gate, BiFunction<UUID, PushSender.Message, NotificationService.Delivery> deliver, Clock clock) {
        this.jdbc = Objects.requireNonNull(jdbc);
        this.gate = Objects.requireNonNull(gate);
        this.deliver = Objects.requireNonNull(deliver);
        this.clock = Objects.requireNonNull(clock);
    }

    /** Sends what waits, « important » first, then the oldest, for {@code budget} at most. Never call it inside a transaction. */
    public synchronized Round run(Duration budget) {
        Instant started = clock.instant(), until = started.plus(budget);
        // Written off: withdrawn, or too old to still be news.
        jdbc.update("UPDATE announcement SET push_done_at=? WHERE gate_hash=? AND push=1 AND push_done_at IS NULL AND (withdrawn_at IS NOT NULL OR created_at<=?)",
                sql(started), gate, sql(started.minus(SENT_WITHIN)));
        int people = 0, sent = 0, failed = 0;
        for (Waiting message : jdbc.query("SELECT id,text_fr,text_en,audience,tone,created_at,cursor_account FROM announcement WHERE gate_hash=? AND push=1 "
                + "AND push_done_at IS NULL AND withdrawn_at IS NULL ORDER BY tone='important' DESC,created_at,id", (rs, n) -> new Waiting(UUID.fromString(rs.getString(1)),
                        rs.getString(2), rs.getString(3), rs.getString(4), "important".equals(rs.getString(5)),
                        rs.getObject(6, LocalDateTime.class).toInstant(ZoneOffset.UTC), rs.getString(7)), gate)) {
            int hour = started.atZone(NotificationService.DOUALA).getHour();
            if (!message.important && (hour < 8 || hour >= 21)) continue;
            String cursor = message.cursor;
            while (true) {
                List<Person> next = people(message, cursor);
                if (next.isEmpty()) {
                    jdbc.update("UPDATE announcement SET push_done_at=? WHERE gate_hash=? AND id=? AND push_done_at IS NULL", sql(clock.instant()), gate,
                            message.id.toString());
                    break;
                }
                for (Person person : next) {
                    if (!clock.instant().isBefore(until)) return new Round(people, sent, failed, true);
                    // Taken by this server alone, before anything leaves; a withdrawal stops it here.
                    if (jdbc.update("UPDATE announcement SET cursor_account=?,push_people=push_people+1 WHERE gate_hash=? AND id=? AND withdrawn_at IS NULL "
                            + "AND push_done_at IS NULL AND cursor_account<=>?", person.id, gate, message.id.toString(), cursor) == 0) {
                        return new Round(people, sent, failed, true);
                    }
                    cursor = person.id;
                    people++;
                    var delivery = send(message, person);
                    if (delivery == NotificationService.Delivery.SENT) {
                        sent++;
                        jdbc.update("UPDATE announcement SET push_sent=push_sent+1 WHERE gate_hash=? AND id=?", gate, message.id.toString());
                    } else if (delivery == NotificationService.Delivery.FAILED) failed++;
                }
            }
        }
        return new Round(people, sent, failed, false);
    }

    private NotificationService.Delivery send(Waiting message, Person person) {
        try {
            return deliver.apply(UUID.fromString(person.id), new PushSender.Message(NotificationService.PUSH_TITLE, "en".equals(person.language) ? message.en
                    : message.fr, "announcement", Map.of("id", message.id.toString()), PushSender.SILENT_CHANNEL, 86_400, message.important));
        } catch (RuntimeException oneFailed) { return NotificationService.Delivery.FAILED; } // the next person still gets it
    }

    private List<Person> people(Waiting message, String cursor) {
        String audience = switch (message.audience) {
            case "passengers" -> " AND NOT " + DRIVER + ")";
            case "drivers" -> " AND " + DRIVER + ")";
            case "private_drivers" -> " AND " + DRIVER + " AND d.requested_category='private')";
            default -> "";
        };
        return jdbc.query("SELECT a.id, COALESCE(p.language,'fr') FROM identity_account a LEFT JOIN notification_preference p "
                + "ON p.gate_hash=a.gate_hash AND p.account_id=a.id WHERE a.gate_hash=? AND a.status='ACTIVE' AND a.id>? AND a.created_at<=?"
                + " AND EXISTS (SELECT 1 FROM push_device v WHERE v.gate_hash=a.gate_hash AND v.account_id=a.id)"
                + (message.important ? "" : " AND p.push_reminders=1") + audience + " ORDER BY a.id LIMIT " + BATCH,
                (rs, n) -> new Person(rs.getString(1), rs.getString(2)), gate, cursor == null ? "" : cursor, sql(message.createdAt));
    }

    private static LocalDateTime sql(Instant value) { return LocalDateTime.ofInstant(value.truncatedTo(ChronoUnit.MICROS), ZoneOffset.UTC); }
    @Override public String toString() { return "Announcements[REDACTED]"; }
}
