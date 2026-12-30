package com.waka.controls;

import java.time.Duration;
import java.time.Instant;
import java.time.LocalDateTime;
import java.time.ZoneOffset;
import org.springframework.jdbc.core.JdbcTemplate;

/**
 * The subscription as it was before the founder could switch it off (21 December 2026): asked for since a month at 3 000 F,
 * with seven days of trial, and everybody's first trial over. For the checks written before that day.
 */
public final class SubscriptionOn {
    private SubscriptionOn() { }

    public static void since(JdbcTemplate jdbc, String gate, Instant now) {
        LocalDateTime start = LocalDateTime.ofInstant(now.minus(Duration.ofDays(30)), ZoneOffset.UTC);
        jdbc.update("INSERT IGNORE INTO subscription_policy (gate_hash,active,price_xaf,trial_days,starts_at,trial_until,changed_at,changed_by) "
                + "VALUES (?,1,3000,7,?,?,?,?)", gate, start, start.plusDays(7), start, "00000000-0000-0000-0000-000000000000");
    }
}
