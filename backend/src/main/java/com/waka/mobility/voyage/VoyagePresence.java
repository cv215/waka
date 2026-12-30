package com.waka.mobility.voyage;

import java.time.Duration;
import java.time.Instant;

/**
 * Audit of 21 December 2026: from when to when the server saw the car at a boarding stop, by the positions of the driver's
 * phone. A driver who declares a paid passenger absent must have waited for him there: seen at the stop {@link #WAIT} after
 * the planned time (after his own arrival when he came late), without having been seen elsewhere meanwhile. Both null: never
 * seen there. Only times are kept, never where the car was.
 */
record VoyagePresence(Instant from, Instant until) {
    static final VoyagePresence NEVER = new VoyagePresence(null, null);
    /** A car that comes sooner than this before the time does not wait for these passengers yet. */
    static final Duration SOONEST = Duration.ofHours(3);
    /** A car that comes later than this proves nothing: its passengers had every reason to be gone. */
    static final Duration LATEST = Duration.ofMinutes(30);
    /** A phone silent for longer (locked, without network) starts the wait again. */
    static final Duration SILENCE = Duration.ofMinutes(30);
    static final Duration WAIT = VoyageRules.ABSENCE_WAIT;

    /** What is known after one more position, {@code here} or elsewhere. A proof once made stays. */
    VoyagePresence seen(boolean here, Instant planned, Instant now) {
        if (proves(planned)) return this;
        if (!here) return NEVER;
        if (from != null && !now.isAfter(until.plus(SILENCE))) return new VoyagePresence(from, now);
        return now.isBefore(planned.minus(SOONEST)) || now.isAfter(planned.plus(LATEST)) ? NEVER : new VoyagePresence(now, now);
    }

    /** The driver waited there long enough for a passenger who was to board at {@code planned}. */
    boolean proves(Instant planned) {
        return from != null && !until.isBefore((from.isAfter(planned) ? from : planned).plus(WAIT));
    }
}
