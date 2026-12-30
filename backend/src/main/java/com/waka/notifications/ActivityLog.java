package com.waka.notifications;

import java.time.Duration;
import java.time.Instant;
import java.time.LocalDate;
import java.time.LocalDateTime;
import java.time.ZoneOffset;
import java.util.List;
import java.util.UUID;
import org.springframework.jdbc.core.JdbcTemplate;

/**
 * Founder, 13 December 2026 (« voir ce qui marche »): someone stopped receiving the activity notifications, by the switch
 * in Compte or because their phone or browser no longer takes them. Counted under the kind of the last one they received
 * in the 48 hours before (« none » otherwise), once a day per person and per cause at most (security review of 13 December
 * 2026: switching again and again, or phones signed up and lost one after the other, never inflate the counts).
 * <p>Founder, 14 December 2026 (« Oui, corrige-les »): the count itself names nobody, not even through a keyed hash: a
 * kind, a cause and a day. The « once a day » rule uses the short register {@code activity_optout_day}, emptied after two
 * days and at the closing and the erasure of the account; an account being closed or erased is never written there.
 */
final class ActivityLog {
    static final Duration BLAME = Duration.ofHours(48);
    private ActivityLog() { }

    static void optedOut(JdbcTemplate jdbc, String gate, String account, String cause, Instant now) {
        LocalDate day = LocalDate.ofInstant(now, NotificationService.DOUALA);
        boolean marked = false;
        try {
            marked = jdbc.update("INSERT IGNORE INTO activity_optout_day (gate_hash,account_id,slot_day,cause) SELECT ?,?,?,? FROM identity_account "
                    + "WHERE gate_hash=? AND id=? AND status IN ('ACTIVE','DISABLED')", gate, account, day, cause, gate, account) == 1;
            if (!marked) return; // already counted today for this cause, or an account being closed
            List<String> last = jdbc.queryForList("SELECT kind FROM activity_notification_sent WHERE gate_hash=? AND account_id=? AND state='sent' "
                    + "AND created_at>? AND created_at<=? ORDER BY created_at DESC LIMIT 1", String.class, gate, account,
                    sql(now.minus(BLAME)), sql(now));
            // The day only (midnight in Douala): the moment itself could be matched with the person's other traces.
            jdbc.update("INSERT INTO activity_notification_optout (gate_hash,id,kind,cause,created_at) VALUES (?,?,?,?,?)",
                    gate, UUID.randomUUID().toString(), last.isEmpty() ? "none" : last.getFirst(), cause,
                    sql(day.atStartOfDay(NotificationService.DOUALA).toInstant()));
        } catch (RuntimeException uncounted) {
            // A count never stops the change itself (turning off, forgetting a phone); without its count, the mark goes too.
            if (marked) {
                try {
                    jdbc.update("DELETE FROM activity_optout_day WHERE gate_hash=? AND account_id=? AND slot_day=? AND cause=?", gate, account, day, cause);
                } catch (RuntimeException ignored) { /* kept two days at most */ }
            }
        }
    }

    private static LocalDateTime sql(Instant value) { return LocalDateTime.ofInstant(value, ZoneOffset.UTC); }
}
