package com.waka.identity.session;

import java.time.Duration;
import java.util.ArrayDeque;
import java.util.ArrayList;
import java.util.Comparator;
import java.util.Iterator;
import java.util.List;
import java.util.Map;
import java.util.Objects;
import java.util.concurrent.ConcurrentHashMap;
import java.util.function.LongSupplier;

/**
 * In-memory sliding windows per key: at most {@code limit} attempts in each window. A refused attempt is not counted and
 * comes with the whole seconds until a slot frees in every window (at least 1), for a Retry-After header. Memory only:
 * a restart forgets the counts; the persistent limits still apply. Past 50 000 live keys the expired ones are dropped,
 * then, if that is not enough, the keys holding the fewest attempts (oldest first) down to 90 % of that ceiling: memory
 * stays bounded, and a flood of new keys (one attempt each) never resets a key held at its limit (no global reset).
 * <p>Review L-6 (6 December 2026): every change to a key (an attempt, a give-back, a purge) happens inside one atomic
 * step of the map for that key, so a purge never drops an attempt being counted; a give-back removes the caller's own
 * attempt, never another caller's later one.
 */
public final class RateWindows {
    /** At most {@code limit} attempts in any {@code length}. */
    public record Window(int limit, Duration length) {
        public Window {
            if (limit < 1 || length == null || length.isNegative() || length.isZero()) throw new IllegalArgumentException("RATE_WINDOW");
        }
    }

    /**
     * One attempt for {@code key}: counted at {@code at} ({@code waitSeconds} 0), or refused with the whole seconds to wait
     * and nothing counted. Only a counted attempt can be given back, by {@link #release(Taken)}.
     */
    public record Taken(String key, long at, long waitSeconds) {
        public boolean counted() { return waitSeconds == 0; }
        @Override public String toString() { return "RateWindows.Taken[REDACTED]"; }
    }

    private static final int MAX_KEYS = 50_000;
    private final int maxKeys;
    private final List<Window> windows;
    /**
     * The limit of each window, in their order: the windows' own at first, changed only by {@link #limits(int...)}
     * (the e-mail budget raised from the administration, 6 December 2026). Read once per attempt.
     */
    private volatile int[] limits;
    private final long longest;
    private final LongSupplier millis;
    /** Each key's attempts, oldest first; read and changed only inside an atomic step of the map for that key. */
    private final Map<String, ArrayDeque<Long>> seen = new ConcurrentHashMap<>();

    /** @param millis the current time in milliseconds (a clock injected by tests) */
    public RateWindows(LongSupplier millis, Window... windows) { this(millis, MAX_KEYS, windows); }

    /** @param maxKeys the live keys kept at most (a smaller ceiling for tests) */
    RateWindows(LongSupplier millis, int maxKeys, Window... windows) {
        if (millis == null || windows == null || windows.length == 0 || maxKeys < 10) throw new IllegalArgumentException("RATE_WINDOW");
        this.millis = millis;
        this.maxKeys = maxKeys;
        this.windows = List.of(windows);
        this.limits = this.windows.stream().mapToInt(Window::limit).toArray();
        this.longest = this.windows.stream().mapToLong(window -> window.length().toMillis()).max().orElseThrow();
    }

    /** Counts one attempt for {@code key}: 0 when counted, otherwise the seconds to wait, and nothing is counted. */
    public long acquire(String key) { return take(key).waitSeconds(); }

    /** Counts one attempt for {@code key}, to be given back by {@link #release(Taken)} if a later check refuses the request. */
    public Taken take(String key) {
        Objects.requireNonNull(key);
        if (seen.size() > maxKeys) purge(millis.getAsLong());
        long[] outcome = new long[2];
        seen.compute(key, (any, times) -> {
            long now = millis.getAsLong();
            ArrayDeque<Long> held = times == null ? new ArrayDeque<>() : times;
            trim(held, now);
            long wait = wait(held, now);
            if (wait == 0) held.addLast(now);
            outcome[0] = wait;
            outcome[1] = now;
            return held.isEmpty() ? null : held;
        });
        return new Taken(key, outcome[1], outcome[0]);
    }

    /** The seconds {@code key} would have to wait now (0 when an attempt would be counted), counting nothing. */
    public long waitSeconds(String key) {
        long[] outcome = new long[1];
        seen.computeIfPresent(key, (any, times) -> {
            long now = millis.getAsLong();
            trim(times, now);
            outcome[0] = wait(times, now);
            return times.isEmpty() ? null : times;
        });
        return outcome[0];
    }

    /**
     * Gives back the attempt {@code taken} counted: a later check refused the request, or the request succeeded and must
     * not count. Removes that attempt (its own time), never another one; nothing happens for a refused or unknown attempt.
     */
    public void release(Taken taken) {
        if (taken == null || !taken.counted()) return;
        seen.computeIfPresent(taken.key(), (any, times) -> {
            times.removeLastOccurrence(taken.at());
            return times.isEmpty() ? null : times;
        });
    }

    /**
     * Changes the limit of each window, in the order of the constructor; the lengths and the attempts already counted stay.
     * A lower limit refuses the next attempts until enough of the counted ones leave their window.
     */
    public void limits(int... values) {
        if (values == null || values.length != windows.size()) throw new IllegalArgumentException("RATE_WINDOW");
        for (int value : values) if (value < 1) throw new IllegalArgumentException("RATE_WINDOW");
        limits = values.clone();
    }

    /** The limit of each window now, in the order of the constructor. */
    public int[] limits() { return limits.clone(); }

    /**
     * Forgets every attempt of every key at once (review 5, M2: the end of a raised e-mail budget starts the default
     * afresh). An attempt counted at the same moment may stay or go; giving back an attempt counted before finds nothing
     * to remove (at worst an attempt of the same key counted again in the same millisecond: one count less).
     */
    public void clear() { seen.clear(); }

    /** The attempts {@code key} holds now in each window, in the order of the constructor; counts nothing. */
    public int[] counts(String key) {
        int[] counts = new int[windows.size()];
        seen.computeIfPresent(key, (any, times) -> {
            long now = millis.getAsLong();
            trim(times, now);
            for (int i = 0; i < windows.size(); i++) {
                long length = windows.get(i).length().toMillis();
                for (long time : times) if (time > now - length) counts[i]++;
            }
            return times.isEmpty() ? null : times;
        });
        return counts;
    }

    /** The live keys held now (for the tests of the ceiling). */
    int size() { return seen.size(); }

    /** Drops the attempts older than the longest window (the oldest come first). */
    private void trim(ArrayDeque<Long> times, long now) {
        while (!times.isEmpty() && times.peekFirst() <= now - longest) times.pollFirst();
    }

    /** 0 when one more attempt fits in every window, otherwise the whole seconds until it does (at least 1). */
    private long wait(ArrayDeque<Long> times, long now) {
        long wait = 0;
        int[] current = limits;
        for (int i = 0; i < windows.size(); i++) {
            long length = windows.get(i).length().toMillis();
            int limit = current[i], inside = 0;
            for (long time : times) if (time > now - length) inside++;
            if (inside < limit) continue;
            // Oldest first: a slot frees when the attempt at (size - limit) leaves this window (also after a lower limit,
            // when more attempts than the limit are held inside it).
            wait = Math.max(wait, at(times, times.size() - limit) + length - now);
        }
        return wait > 0 ? Math.max(1, (wait + 999) / 1000) : 0;
    }

    private static long at(ArrayDeque<Long> times, int index) {
        Iterator<Long> each = times.iterator();
        for (int i = 0; i < index; i++) each.next();
        return each.next();
    }

    private void purge(long now) {
        // Each key in its own atomic step: an attempt counted meanwhile on that key is never lost.
        for (String key : seen.keySet()) {
            seen.computeIfPresent(key, (any, times) -> {
                trim(times, now);
                return times.isEmpty() ? null : times;
            });
        }
        if (seen.size() <= maxKeys) return;
        // Still too many live keys: those holding the fewest attempts leave first, the oldest among equals, down to 90 % of
        // the ceiling (room for the next ones before another sort). Forgetting them loses the least: a key held at its
        // limit keeps its counts, so a flood of new keys cannot set it free.
        record Held(String key, int attempts, long last) { }
        List<Held> held = new ArrayList<>();
        for (String key : seen.keySet()) {
            seen.computeIfPresent(key, (any, times) -> {
                held.add(new Held(key, times.size(), times.isEmpty() ? Long.MIN_VALUE : times.peekLast()));
                return times;
            });
        }
        // Counted on the keys weighed: a key added meanwhile was not weighed and is not a reason to drop one more.
        int excess = held.size() - maxKeys / 10 * 9;
        held.stream().sorted(Comparator.comparingInt(Held::attempts).thenComparingLong(Held::last)).limit(Math.max(0, excess))
                // Dropped only if unchanged since it was weighed: a key that gained an attempt meanwhile stays.
                .forEach(evicted -> seen.computeIfPresent(evicted.key(), (any, times) ->
                        times.size() == evicted.attempts() && !times.isEmpty() && times.peekLast() == evicted.last() ? null : times));
    }

    @Override public String toString() { return "RateWindows[REDACTED]"; }
}
