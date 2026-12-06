package com.waka.identity.session;

import java.time.Duration;
import java.util.ArrayList;
import java.util.concurrent.ConcurrentLinkedQueue;
import java.util.concurrent.TimeUnit;
import java.util.concurrent.atomic.AtomicInteger;
import java.util.concurrent.atomic.AtomicLong;
import org.junit.jupiter.api.Test;
import static org.junit.jupiter.api.Assertions.*;

/** Simulation of 5 December 2026 (E8): sliding windows that refuse without counting and say when to try again. */
class RateWindowsTest {
    private final AtomicLong now = new AtomicLong(1_000_000L);
    private final RateWindows windows = new RateWindows(now::get,
            new RateWindows.Window(2, Duration.ofSeconds(10)), new RateWindows.Window(3, Duration.ofMinutes(1)));

    @Test void aRefusalCountsNothingAndGivesTheWholeSecondsUntilASlotFrees() {
        assertEquals(0, windows.acquire("amina"));
        now.addAndGet(1_000);
        assertEquals(0, windows.acquire("amina"));
        now.addAndGet(1_500);
        // The first attempt leaves the 10-second window in 7.5 s: rounded up, never down.
        assertEquals(8, windows.acquire("amina"));
        assertEquals(8, windows.acquire("amina"), "a refused attempt is not counted");
        assertEquals(8, windows.waitSeconds("amina"));
        assertEquals(0, windows.acquire("paul"), "every key has its own windows");
        now.addAndGet(7_500);
        assertEquals(0, windows.acquire("amina"), "the first attempt has left the short window");
        now.addAndGet(1_000);
        // Short window: one attempt left in it. Long window: three in the last minute, the oldest leaves at 60 s.
        assertEquals(49, windows.acquire("amina"));
        now.addAndGet(48_999);
        assertEquals(1, windows.waitSeconds("amina"), "a single millisecond left still waits one whole second");
        now.addAndGet(1);
        assertEquals(0, windows.acquire("amina"));
    }

    @Test void aPeekCountsNothingAndAReleaseGivesTheAttemptBack() {
        assertEquals(0, windows.waitSeconds("blaise"));
        assertEquals(0, windows.waitSeconds("blaise"));
        assertEquals(0, windows.acquire("blaise"));
        RateWindows.Taken second = windows.take("blaise");
        assertTrue(second.counted());
        assertEquals(10, windows.waitSeconds("blaise"));
        windows.release(second);
        assertEquals(0, windows.waitSeconds("blaise"));
        assertEquals(0, windows.acquire("blaise"));
        RateWindows.Taken refused = windows.take("blaise");
        assertFalse(refused.counted());
        assertEquals(10, refused.waitSeconds());
        windows.release(refused);
        assertEquals(10, windows.waitSeconds("blaise"), "a refused attempt has nothing to give back");
        windows.release(null);
        assertEquals("RateWindows.Taken[REDACTED]", second.toString());
    }

    /** Second review L-6 (6 December 2026): a give-back used to drop the latest attempt of the key, maybe another caller's. */
    @Test void aReleaseGivesBackTheCallersOwnAttemptNeverALaterOne() {
        var single = new RateWindows(now::get, new RateWindows.Window(2, Duration.ofSeconds(10)));
        RateWindows.Taken first = single.take("amina");
        now.addAndGet(5_000);
        assertEquals(0, single.acquire("amina"), "another caller, five seconds later");
        single.release(first);
        now.addAndGet(1_000);
        assertEquals(0, single.acquire("amina"));
        // Left: the other caller's attempt (5 s) and this one (6 s); a slot frees when the first of them is 10 s old.
        assertEquals(9, single.acquire("amina"));
    }

    /**
     * Second review L-6: a give-back and a purge change a key in one atomic step with the attempts being counted, so no
     * attempt is lost while others are counted and purged: with a limit of one, never two callers hold the key at once,
     * and once all is given back nothing is left. A flood of new keys (dated a minute earlier, so the key held stays the
     * most recent) makes nearly every attempt purge.
     */
    @Test void aKeyHeldByManyCallersWhileFloodsForcePurgesNeverLetsTwoCallersIn() throws Exception {
        long base = now.get();
        ThreadLocal<Boolean> flooding = ThreadLocal.withInitial(() -> false);
        var held = new RateWindows(() -> flooding.get() ? base - 60_000 : base, 10, new RateWindows.Window(1, Duration.ofSeconds(10)));
        var inside = new AtomicInteger();
        var overlaps = new AtomicInteger();
        var entries = new AtomicLong();
        var failures = new ConcurrentLinkedQueue<Throwable>();
        long deadline = System.nanoTime() + TimeUnit.MILLISECONDS.toNanos(1_500);
        var threads = new ArrayList<Thread>();
        for (int worker = 0; worker < 6; worker++) {
            threads.add(new Thread(() -> {
                try {
                    while (System.nanoTime() < deadline) {
                        RateWindows.Taken taken = held.take("amina");
                        if (!taken.counted()) continue;
                        if (inside.incrementAndGet() > 1) overlaps.incrementAndGet();
                        entries.incrementAndGet();
                        inside.decrementAndGet();
                        held.release(taken);
                    }
                } catch (Throwable failure) { failures.add(failure); }
            }));
        }
        for (int flood = 0; flood < 3; flood++) {
            int thread = flood;
            threads.add(new Thread(() -> {
                flooding.set(true);
                try {
                    for (long i = 0; System.nanoTime() < deadline; i++) {
                        RateWindows.Taken taken = held.take("flood-" + thread + "-" + i);
                        if (i % 2 == 0) held.release(taken);
                    }
                } catch (Throwable failure) { failures.add(failure); }
            }));
        }
        for (Thread thread : threads) thread.start();
        for (Thread thread : threads) thread.join(30_000);
        assertTrue(failures.isEmpty(), () -> "failures: " + failures);
        assertTrue(entries.get() > 100, "callers got in: " + entries.get());
        assertEquals(0, overlaps.get(), "two callers held the key at once");
        assertEquals(0, held.waitSeconds("amina"), "an attempt was left behind after every give-back");
    }

    /** Security review L1: past the ceiling of live keys, a flood of new keys used to clear every count, the held ones too. */
    @Test void aFloodOfNewKeysEvictsTheLightestKeysAndNeverSetsAKeyHeldAtItsLimitFree() {
        var bounded = new RateWindows(now::get, 10, new RateWindows.Window(2, Duration.ofMinutes(1)));
        assertEquals(0, bounded.acquire("amina"));
        now.addAndGet(1);
        assertEquals(0, bounded.acquire("amina"));
        assertTrue(bounded.acquire("amina") > 0);
        for (int i = 0; i < 1_000; i++) {
            now.addAndGet(1);
            assertEquals(0, bounded.acquire("flood-" + i));
        }
        assertTrue(bounded.acquire("amina") > 0, "still at her limit after the flood");
        // Memory stays bounded: at most the ceiling plus the key being added.
        assertTrue(bounded.size() <= 11, "keys kept: " + bounded.size());
        assertThrows(IllegalArgumentException.class, () -> new RateWindows(now::get, 9, new RateWindows.Window(1, Duration.ofSeconds(1))));
    }

    @Test void windowsMustBeMeaningful() {
        assertThrows(IllegalArgumentException.class, () -> new RateWindows.Window(0, Duration.ofSeconds(1)));
        assertThrows(IllegalArgumentException.class, () -> new RateWindows.Window(1, Duration.ZERO));
        assertThrows(IllegalArgumentException.class, () -> new RateWindows(now::get));
        assertEquals("RateWindows[REDACTED]", windows.toString());
    }
}
