package com.waka.geo;

import java.time.Clock;
import java.time.Duration;
import java.time.Instant;
import java.util.Objects;
import java.util.function.BooleanSupplier;

/**
 * Founder, 20 December 2026 (« Notre moteur »): whether our route engine answers, asked at most once a minute (each answer
 * is kept {@value #KEPT_SECONDS} seconds), for the public health page the outside monitoring reads.
 */
public final class RouteEngineWatch {
    public static final int KEPT_SECONDS = 60;
    private final BooleanSupplier answers;
    private final Clock clock;
    private Instant checkedAt;
    private boolean last;

    /** {@code answers}: our engine measures the witness trip now (false without an engine). */
    public RouteEngineWatch(BooleanSupplier answers, Clock clock) {
        this.answers = Objects.requireNonNull(answers);
        this.clock = Objects.requireNonNull(clock);
    }

    public synchronized boolean answers() {
        Instant now = clock.instant();
        if (checkedAt == null || !now.isBefore(checkedAt.plus(Duration.ofSeconds(KEPT_SECONDS)))) {
            boolean answered;
            try { answered = answers.getAsBoolean(); } catch (RuntimeException failed) { answered = false; }
            last = answered;
            checkedAt = now;
        }
        return last;
    }

    @Override public String toString() { return "RouteEngineWatch[REDACTED]"; }
}
