package com.waka.mobility.ride;

import java.time.Duration;
import java.time.Instant;
import java.util.ArrayList;
import java.util.List;
import java.util.concurrent.CountDownLatch;
import java.util.concurrent.Executors;
import java.util.concurrent.Future;
import java.util.concurrent.atomic.AtomicInteger;
import org.junit.jupiter.api.Test;

import static org.junit.jupiter.api.Assertions.*;

/** Founder, 15 December 2026: what hundreds of phones ask for at the same moment is read once for all of them. */
class SharedReadingTest {
    private static final Instant T0 = Instant.parse("2026-12-15T20:00:00Z");
    private final AtomicInteger reads = new AtomicInteger();

    private int count(Instant at) { return reads.incrementAndGet(); }

    @Test void oneReadingIsSharedForItsAgeThenMadeAgain() {
        var shared = new SharedReading<Integer>(Duration.ofSeconds(2));
        assertEquals(1, shared.read(T0, this::count));
        assertEquals(1, shared.read(T0.plusMillis(1999), this::count));
        assertEquals(2, shared.read(T0.plusSeconds(2), this::count));
        assertEquals(2, shared.read(T0.plusMillis(1990), this::count), "a request a little late is given the newer one");
    }

    @Test void withoutAnAgeEachOneReads() {
        var shared = new SharedReading<Integer>(Duration.ZERO);
        assertEquals(1, shared.read(T0, this::count));
        assertEquals(2, shared.read(T0, this::count));
    }

    /** Never an old reading given again after the clock of the machine went back. */
    @Test void aReadingFromFarAheadIsNotKept() {
        var shared = new SharedReading<Integer>(Duration.ofSeconds(2));
        assertEquals(1, shared.read(T0.plusSeconds(60), this::count));
        assertEquals(2, shared.read(T0, this::count));
    }

    @Test void manyAtOnceWaitForOneReading() throws Exception {
        var shared = new SharedReading<Integer>(Duration.ofSeconds(2));
        var ready = new CountDownLatch(16);
        try (var pool = Executors.newFixedThreadPool(16)) {
            List<Future<Integer>> all = new ArrayList<>();
            for (int i = 0; i < 16; i++) all.add(pool.submit(() -> {
                ready.countDown();
                ready.await();
                return shared.read(T0, at -> {
                    try { Thread.sleep(50); } catch (InterruptedException e) { throw new IllegalStateException(e); }
                    return count(at);
                });
            }));
            for (var one : all) assertEquals(1, one.get());
        }
        assertEquals(1, reads.get());
    }

    /** Hundreds of phones never wait for the one who reads again: they are given what was read a moment before. */
    @Test void whileOneReadsAgainTheOthersGoOnWithTheFormerReading() throws Exception {
        var shared = new SharedReading<Integer>(Duration.ofSeconds(2), Duration.ofSeconds(1));
        assertNull(shared.seen(T0), "nothing read yet");
        assertEquals(1, shared.read(T0, this::count));
        assertEquals(1, shared.seen(T0.plusMillis(1999)));
        assertNull(shared.seen(T0.plusMillis(2000)), "the first one reads again");
        assertEquals(1, shared.seen(T0.plusMillis(2000)), "for all the others");
        assertNull(shared.seen(T0.plusMillis(3000)), "never older than that");
        var reading = new CountDownLatch(1);
        var started = new CountDownLatch(1);
        try (var pool = Executors.newFixedThreadPool(2)) {
            Future<Integer> again = pool.submit(() -> shared.read(T0.plusMillis(2500), at -> {
                started.countDown();
                try { reading.await(); } catch (InterruptedException e) { throw new IllegalStateException(e); }
                return count(at);
            }));
            started.await();
            assertEquals(1, pool.submit(() -> shared.read(T0.plusMillis(2500), this::count)).get(2, java.util.concurrent.TimeUnit.SECONDS));
            Future<Integer> tooLate = pool.submit(() -> shared.read(T0.plusMillis(3000), this::count));
            reading.countDown();
            assertEquals(2, again.get());
            assertEquals(2, tooLate.get(), "waits for the new one");
        }
        assertEquals(2, shared.seen(T0.plusMillis(4400)));
    }

    /** Asked before knowing who asks: says whether there is something to show, without taking the turn to read again. */
    @Test void askingWhetherItIsKnownTakesNobodysTurn() {
        var shared = new SharedReading<Integer>(Duration.ofSeconds(2), Duration.ofSeconds(1));
        assertFalse(shared.known(T0));
        shared.read(T0, this::count);
        for (int i = 0; i < 3; i++) assertTrue(shared.known(T0.plusMillis(2500)));
        assertNull(shared.seen(T0.plusMillis(2500)), "still this one's turn");
        assertFalse(shared.known(T0.plusSeconds(3)));
    }

    /** The database fails while one reads: those behind him give up in time, with their connection, instead of queuing. */
    @Test void nobodyWaitsForAReadingThatNeverEnds() throws Exception {
        var shared = new SharedReading<Integer>(Duration.ofSeconds(2));
        var never = new CountDownLatch(1);
        var started = new CountDownLatch(1);
        var pool = Executors.newFixedThreadPool(2);
        try {
            pool.submit(() -> shared.read(T0, at -> {
                started.countDown();
                try { never.await(); } catch (InterruptedException e) { throw new IllegalStateException(e); }
                return count(at);
            }));
            started.await();
            var behind = pool.submit(() -> shared.read(T0, this::count));
            assertInstanceOf(IllegalStateException.class, assertThrows(java.util.concurrent.ExecutionException.class,
                    () -> behind.get(5, java.util.concurrent.TimeUnit.SECONDS)).getCause());
        } finally {
            never.countDown();
            pool.shutdownNow();
        }
    }

    /** Names, plates and places never stay in memory once they are no longer shown. */
    @Test void whatIsTooOldIsForgotten() {
        var names = new SharedReading.Each<String, Integer>(Duration.ofSeconds(30), 10);
        names.read("jean", T0, this::count);
        names.read("paul", T0.plusSeconds(20), this::count);
        names.forget(T0.plusSeconds(29));
        assertEquals(2, names.size());
        names.forget(T0.plusSeconds(31));
        assertEquals(1, names.size());
        assertEquals(2, names.seen("paul", T0.plusSeconds(31)));
        names.forget(T0.plusSeconds(60));
        assertEquals(0, names.size());
    }

    /** A right just given counts at once; only a right already seen is not read again each time. */
    @Test void aRefusalIsReadAgainEachTime() {
        var rights = new SharedReading.Each<String, Integer>(Duration.ofSeconds(30), 10, n -> n > 1);
        assertEquals(1, rights.read("jean", T0, this::count), "refused");
        assertNull(rights.seen("jean", T0));
        assertEquals(2, rights.read("jean", T0, this::count), "allowed now");
        assertEquals(2, rights.read("jean", T0.plusSeconds(29), this::count));
        assertEquals(2, rights.seen("jean", T0.plusSeconds(29)));
        assertEquals(3, rights.read("jean", T0.plusSeconds(30), this::count));
        assertEquals(1, rights.size());
    }

    @Test void eachOneHasItsOwnReadingAndTheOldOnesAreForgotten() {
        var rights = new SharedReading.Each<String, Integer>(Duration.ofSeconds(5), 3);
        assertEquals(1, rights.read("jean", T0, this::count));
        assertEquals(2, rights.read("paul", T0, this::count));
        assertEquals(1, rights.read("jean", T0.plusSeconds(4), this::count));
        assertNull(rights.read("luc", T0.plusSeconds(4), at -> null));
        assertNull(rights.read("luc", T0.plusSeconds(5), this::count), "« no » is an answer, kept like the others");
        assertEquals(3, rights.read("marie", T0.plusSeconds(6), this::count));
        assertEquals(2, rights.size(), "luc and marie");
        assertEquals(4, rights.read("jean", T0.plusSeconds(6), this::count));
    }

    @Test void aFailureIsToldToItsCallerAndNeverKept() {
        var shared = new SharedReading<Integer>(Duration.ofSeconds(2));
        assertThrows(IllegalStateException.class, () -> shared.read(T0, at -> { throw new IllegalStateException("no database"); }));
        assertEquals(1, shared.read(T0, this::count));
    }
}
