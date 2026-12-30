package com.waka.controls;

import java.time.Duration;
import java.time.Instant;
import java.time.LocalDateTime;
import java.time.ZoneOffset;
import org.springframework.jdbc.core.JdbcTemplate;

/**
 * Founder, 21 December 2026: « pour l'activation du mode abonnement pour les particuliers laisse moi la main pour decider
 * depuis cet espace quand l'activer et à combien », then « Éteint au départ » and « Essai pour tous ». Off, a private driver
 * drives without a limit of time. Switched on, everyone gets a whole trial counted from the day it starts
 * ({@link #trialUntil}, decided once at the switching on and never shortened by a later change); a period already paid keeps
 * its price and its length, and no paid day is ever used up while everyone drives for free: {@link #frozenAt} is the moment
 * the paid periods stopped counting, null while it is switched on. A taxi never pays. No row means off, with the price and
 * the trial of the adopted rules (R06).
 */
public record SubscriptionPolicy(boolean active, int priceXaf, int trialDays, Instant startsAt, Instant trialUntil, Instant frozenAt) {
    public static final int MIN_PRICE_XAF = 500, MAX_PRICE_XAF = 20_000, MAX_TRIAL_DAYS = 90;
    /** How far ahead the start may be planned. */
    public static final Duration MAX_AHEAD = Duration.ofDays(365);
    public static final SubscriptionPolicy OFF = new SubscriptionPolicy(false, 3000, 7, null, null);
    /** Off: the end of a trial that nobody reaches, far enough from any calculation. */
    private static final Instant NEVER = Instant.parse("9000-01-01T00:00:00Z");

    public SubscriptionPolicy(boolean active, int priceXaf, int trialDays, Instant startsAt, Instant trialUntil) {
        this(active, priceXaf, trialDays, startsAt, trialUntil, null);
    }

    public SubscriptionPolicy {
        if (!valid(priceXaf, trialDays) || (active && (startsAt == null || trialUntil == null || !trialUntil.isAfter(startsAt) || frozenAt != null))) {
            throw new IllegalArgumentException("SUBSCRIPTION_POLICY");
        }
    }

    public static boolean valid(long priceXaf, long trialDays) {
        return priceXaf >= MIN_PRICE_XAF && priceXaf <= MAX_PRICE_XAF && trialDays >= 1 && trialDays <= MAX_TRIAL_DAYS;
    }

    /** Read in the caller's transaction, never from a cache: it decides who may drive and what is paid. */
    public static SubscriptionPolicy read(JdbcTemplate jdbc, String gate) {
        var rows = jdbc.query("SELECT active,price_xaf,trial_days,starts_at,trial_until,frozen_at FROM subscription_policy WHERE gate_hash=?",
                (rs, n) -> new SubscriptionPolicy(rs.getBoolean(1), rs.getInt(2), rs.getInt(3), instant(rs.getObject(4, LocalDateTime.class)),
                        instant(rs.getObject(5, LocalDateTime.class)), instant(rs.getObject(6, LocalDateTime.class))), gate);
        return rows.isEmpty() ? OFF : rows.getFirst();
    }

    public Duration trial() { return Duration.ofHours(24L * trialDays); }

    /** Asked for now: switched on, and its day has come. */
    public boolean started(Instant now) { return active && !now.isBefore(startsAt); }

    /** When this driver's trial really ends, from the end written at their first paid service (null: not started, it stays null). */
    public Instant trialEnd(Instant written) {
        if (written == null) return null;
        if (!active) return NEVER;
        return written.isAfter(trialUntil) ? written : trialUntil;
    }

    /**
     * Up to when the paid days are used up: now, or where they stopped while everyone drives for free. During the trial of
     * a switching on, none is used before its end.
     */
    public Instant paidUsedUntil(Instant now) {
        if (active) return now.isAfter(trialUntil) ? now : trialUntil;
        return frozenAt == null ? now : frozenAt;
    }

    private static Instant instant(LocalDateTime value) { return value == null ? null : value.toInstant(ZoneOffset.UTC); }
}
