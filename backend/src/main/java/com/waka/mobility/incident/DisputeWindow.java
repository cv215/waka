package com.waka.mobility.incident;

import java.time.Duration;
import java.time.Instant;
import java.util.List;
import java.util.Objects;
import org.springframework.jdbc.core.JdbcTemplate;

/**
 * Founder, 6 December 2026 (« on va passer à 1 h minimum et 4 h maximum », « Réglable de 1 à 4 h »): the time to dispute
 * the payment of a city ride is a setting of the super administrator, whole hours from {@value #MIN_HOURS} to
 * {@value #MAX_HOURS}, {@value #DEFAULT_HOURS} at first. Each ride freezes its own deadline when it ends
 * ({@code ride_reservation.dispute_until}); a later change never moves it. A voyage seat keeps 48 hours after boarding
 * (a shorter time could end before the coach arrives), or after its passenger was declared absent. Every payment dispute is decided within 24 hours of its creation.
 */
public final class DisputeWindow {
    public static final int MIN_HOURS = 1, MAX_HOURS = 4, DEFAULT_HOURS = 4;
    /** The setting's name in {@code platform_setting}. */
    public static final String SETTING = "payment_dispute_window_hours";
    /** A voyage seat: 48 hours after boarding, or after the absence declared by the driver or the assistance. Also the rule of the rides finished before the setting. */
    public static final Duration VOYAGE = Duration.ofHours(48);
    /** Founder, 6 December 2026 (« Alertes, puis toi »): a payment dispute is decided within 24 hours of its creation. */
    public static final Duration DECISION = Duration.ofHours(24);

    private DisputeWindow() { }

    /** The window in force, in hours: the setting, or {@value #DEFAULT_HOURS} until the super administrator changes it. */
    public static int hours(JdbcTemplate jdbc, String gate) {
        List<Integer> values = jdbc.queryForList("SELECT int_value FROM platform_setting WHERE gate_hash=? AND name=?", Integer.class, gate, SETTING);
        if (values.isEmpty()) return DEFAULT_HOURS;
        int hours = values.getFirst();
        // The table's check keeps it in range; a value outside would never shorten or lengthen a ride's deadline.
        return hours < MIN_HOURS || hours > MAX_HOURS ? DEFAULT_HOURS : hours;
    }

    /** A city ride ending at {@code endedAt} may have its payment disputed until this instant, included. */
    public static Instant rideDeadline(JdbcTemplate jdbc, String gate, Instant endedAt) {
        return Objects.requireNonNull(endedAt).plus(Duration.ofHours(hours(jdbc, gate)));
    }

    /** When a payment dispute created at {@code createdAt} must be decided. */
    public static Instant decisionDue(Instant createdAt) { return Objects.requireNonNull(createdAt).plus(DECISION); }
}
