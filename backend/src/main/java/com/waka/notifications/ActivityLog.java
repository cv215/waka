package com.waka.notifications;

import java.time.Duration;
import java.time.Instant;
import java.time.LocalDateTime;
import java.time.ZoneOffset;
import java.util.List;
import java.util.UUID;
import org.springframework.jdbc.core.JdbcTemplate;

/**
 * Founder, 13 December 2026 (« voir ce qui marche »): someone stopped receiving the activity notifications, by the switch
 * in Compte or because their phone or browser no longer takes them. Counted under the kind of the last one they received
 * in the 48 hours before (« none » otherwise). The row names nobody: a kind, a cause, a moment, and a keyed hash of the
 * person and the day so that one person counts once a day at most (security review of 13 December 2026).
 */
final class ActivityLog {
    static final Duration BLAME = Duration.ofHours(48);
    private ActivityLog() { }

    static void optedOut(JdbcTemplate jdbc, String gate, String account, String cause, Instant now, String dayMac) {
        try {
            List<String> last = jdbc.queryForList("SELECT kind FROM activity_notification_sent WHERE gate_hash=? AND account_id=? AND state='sent' "
                    + "AND created_at>? AND created_at<=? ORDER BY created_at DESC LIMIT 1", String.class, gate, account,
                    sql(now.minus(BLAME)), sql(now));
            jdbc.update("INSERT IGNORE INTO activity_notification_optout (gate_hash,id,kind,cause,created_at,day_mac) VALUES (?,?,?,?,?,?)",
                    gate, UUID.randomUUID().toString(), last.isEmpty() ? "none" : last.getFirst(), cause, sql(now), dayMac);
        } catch (RuntimeException uncounted) {
            // A count never stops the change itself (turning off, forgetting a phone).
        }
    }
    private static LocalDateTime sql(Instant value) { return LocalDateTime.ofInstant(value, ZoneOffset.UTC); }
}
