package com.waka.mobility.ride;

import java.time.Duration;
import java.time.Instant;
import java.util.Map;
import java.util.Objects;
import java.util.concurrent.ConcurrentHashMap;
import java.util.concurrent.TimeUnit;
import java.util.concurrent.atomic.AtomicReference;
import java.util.concurrent.locks.ReentrantLock;
import java.util.function.Function;
import java.util.function.Predicate;

/**
 * What hundreds of phones ask for at the same moment (the open searches, the drivers online), read from the database once
 * and shared for a second or two (founder, 15 December 2026). Only for what is shown or weighed: a decision always reads
 * its own rows again. An age of zero: each caller reads, as before.
 *
 * <p>Once older than {@code age}, the first caller reads again; the others go on with the former reading for {@code late}
 * more at most, instead of waiting with a database connection in hand (founder, 16 December 2026: 2 500 people at once).
 */
final class SharedReading<T> {
    /** Somebody else is reading, with a connection in hand; those behind him hold one too. Past this, they give theirs back. */
    private static final long WAIT_SECONDS = 3;
    private record Kept<T>(T value, Instant at) { }
    private final Duration age, atMost;
    private final ReentrantLock one = new ReentrantLock();
    private volatile Kept<T> kept;
    /** The reading somebody has already been asked to make again. */
    private final AtomicReference<Kept<T>> asked = new AtomicReference<>();

    SharedReading(Duration age) { this(age, Duration.ZERO); }
    SharedReading(Duration age, Duration late) {
        this.age = Objects.requireNonNull(age);
        atMost = age.plus(late);
    }

    /** @param now the server's time of this request; {@code reading} is given it when it is this request's turn to read. */
    T read(Instant now, Function<Instant, T> reading) {
        if (age.isZero()) return reading.apply(now);
        Kept<T> seen = kept;
        if (within(age, seen, now)) return seen.value();
        if (!one.tryLock()) {
            if (within(atMost, seen, now)) return seen.value();
            await();
        }
        try {
            seen = kept;
            if (!within(age, seen, now)) {
                seen = new Kept<>(reading.apply(now), now);
                kept = seen;
            }
            return seen.value();
        } finally {
            one.unlock();
        }
    }

    /**
     * What was read a moment ago, or null when this caller is to read it again ({@link #read}): asks the database nothing,
     * waits for nobody.
     */
    T seen(Instant now) {
        Kept<T> seen = kept;
        if (within(age, seen, now)) return seen.value();
        return within(atMost, seen, now) && asked.getAndSet(seen) == seen ? seen.value() : null;
    }
    /** Whether there is something to show. Takes nobody's turn: to ask before knowing who asks. */
    boolean known(Instant now) { return within(atMost, kept, now); }
    /** Out of memory once it can no longer be shown. */
    void forget(Instant now) {
        Kept<T> seen = kept;
        if (within(atMost, seen, now) || !one.tryLock()) return;
        try { if (kept == seen) { kept = null; asked.set(null); } }
        finally { one.unlock(); }
    }
    private void await() {
        boolean mine;
        try { mine = one.tryLock(WAIT_SECONDS, TimeUnit.SECONDS); }
        catch (InterruptedException stopping) { Thread.currentThread().interrupt(); mine = false; }
        if (!mine) throw new IllegalStateException("SHARED_READING_TOO_LONG");
    }
    /** Reads again for the others when it is time; nothing when nothing is shared. */
    void keep(Instant now, Function<Instant, T> reading) { if (!age.isZero()) read(now, reading); }

    private static boolean within(Duration age, Kept<?> seen, Instant now) {
        return seen != null && seen.at().isAfter(now.minus(age)) && seen.at().isBefore(now.plus(age));
    }

    /**
     * The same, with one reading for each key (the rights of each driver). The old ones are forgotten past {@code most};
     * what is not worth keeping (a refusal, which may have just ended) is read again each time.
     */
    static final class Each<K, T> {
        private final Duration age;
        private final int most;
        private final Predicate<T> worthKeeping;
        private final Map<K, SharedReading<T>> all = new ConcurrentHashMap<>();

        Each(Duration age, int most) { this(age, most, value -> true); }
        Each(Duration age, int most, Predicate<T> worthKeeping) {
            this.age = Objects.requireNonNull(age);
            this.most = most;
            this.worthKeeping = Objects.requireNonNull(worthKeeping);
        }

        T read(K key, Instant now, Function<Instant, T> reading) {
            if (age.isZero()) return reading.apply(now);
            if (all.size() >= most && !all.containsKey(key)) forget(now);
            SharedReading<T> own = all.computeIfAbsent(key, k -> new SharedReading<>(age));
            T value = own.read(now, reading);
            if (!worthKeeping.test(value)) all.remove(key, own);
            return value;
        }

        T seen(K key, Instant now) {
            SharedReading<T> one = all.get(key);
            return one == null ? null : one.seen(now);
        }
        void forget(Instant now) { all.values().removeIf(one -> !within(age, one.kept, now)); }
        int size() { return all.size(); }
    }
}
