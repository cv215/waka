package com.waka.identity.session;

import java.time.Duration;
import java.util.ArrayList;
import java.util.List;
import java.util.Map;
import java.util.concurrent.CountDownLatch;
import java.util.concurrent.Executors;
import java.util.concurrent.TimeUnit;
import java.util.concurrent.atomic.AtomicInteger;
import java.util.concurrent.atomic.AtomicReference;
import org.junit.jupiter.api.Test;
import static org.junit.jupiter.api.Assertions.*;

/** The small writes nobody waits for: one person writes what the others left, and goes on soon too. */
class LeftToWriteTest {
    @Test void whatTheOthersLeaveMeanwhileIsWrittenTogether() throws Exception {
        List<Map<String, Integer>> written = java.util.Collections.synchronizedList(new ArrayList<>());
        CountDownLatch writing = new CountDownLatch(1), slow = new CountDownLatch(1);
        var left = new LeftToWrite<String, Integer>(10, Integer::sum, together -> {
            written.add(together);
            writing.countDown();
            try { slow.await(5, TimeUnit.SECONDS); } catch (InterruptedException stop) { Thread.currentThread().interrupt(); }
        });
        var first = Executors.newSingleThreadExecutor();
        try {
            var done = first.submit(() -> left.leave("route", 1));
            assertTrue(writing.await(5, TimeUnit.SECONDS));
            long start = System.nanoTime();
            for (int i = 0; i < 4; i++) left.leave("route", 1);
            left.leave("price", 1);
            assertTrue(System.nanoTime() - start < TimeUnit.MILLISECONDS.toNanos(500), "nobody waits for the first one");
            slow.countDown();
            done.get(5, TimeUnit.SECONDS);
        } finally { slow.countDown(); first.shutdownNow(); }
        assertEquals(List.of(Map.of("route", 1), Map.of("route", 4, "price", 1)), written);
    }

    @Test void noMoreThanAFewAreWrittenAtOnce() throws Exception {
        List<Integer> sizes = new ArrayList<>();
        var itself = new AtomicReference<LeftToWrite<Integer, Integer>>();
        var left = new LeftToWrite<Integer, Integer>(2, Integer::sum, together -> {
            // The others, while the first one writes.
            if (sizes.isEmpty()) {
                var others = new Thread(() -> { for (int i = 1; i <= 4; i++) itself.get().leave(i, 1); });
                others.start();
                try { others.join(5_000); } catch (InterruptedException stop) { throw new IllegalStateException(stop); }
            }
            sizes.add(together.size());
        });
        itself.set(left);
        left.leave(0, 1);
        assertEquals(List.of(1, 2, 2), sizes);
    }

    /** On a slow disk, people leave something faster than it is written: whoever writes is not kept for ever. */
    @Test void whoeverWritesForTheOthersGoesOnSoon() throws Exception {
        var times = new AtomicInteger();
        var itself = new AtomicReference<LeftToWrite<Integer, Integer>>();
        var left = new LeftToWrite<Integer, Integer>(10, Integer::sum, together -> {
            int now = times.incrementAndGet();
            if (now > 50) return;
            var another = new Thread(() -> itself.get().leave(now, 1));
            another.start();
            try { another.join(5_000); } catch (InterruptedException stop) { throw new IllegalStateException(stop); }
        });
        itself.set(left);
        left.leave(0, 1);
        assertEquals(3, times.get());
        // What was left then is written by the next one.
        left.leave(100, 1);
        assertEquals(6, times.get());
    }

    @Test void aWriteThatFailsGivesThePlaceBack() {
        var times = new AtomicInteger();
        var left = new LeftToWrite<String, Integer>(10, Integer::sum, together -> {
            if (times.incrementAndGet() == 1) throw new IllegalStateException("DISK");
        });
        assertThrows(IllegalStateException.class, () -> left.leave("route", 1));
        left.leave("route", 1);
        assertEquals(2, times.get());
    }

    /** Founder, 16 December 2026 (2 500 people at once): sixty writings a second for two or three rows, each one kept on the disk. */
    @Test void aPauseIsKeptBetweenTwoWritingsAndNothingIsForgotten() throws Exception {
        List<Map<String, Integer>> written = java.util.Collections.synchronizedList(new ArrayList<>());
        CountDownLatch both = new CountDownLatch(2);
        var left = new LeftToWrite<String, Integer>(10, Duration.ofSeconds(1), Integer::sum, together -> { written.add(together); both.countDown(); });
        long start = System.nanoTime();
        left.leave("route", 1);
        assertEquals(List.of(Map.of("route", 1)), written, "the first one at once: alone, nothing changes");
        for (int i = 0; i < 50; i++) left.leave("route", 1);
        left.leave("price", 1);
        // Nobody comes after them, and theirs is written all the same.
        assertTrue(both.await(10, TimeUnit.SECONDS));
        assertTrue(System.nanoTime() - start >= TimeUnit.MILLISECONDS.toNanos(900), "not before the pause is over");
        assertEquals(List.of(Map.of("route", 1), Map.of("route", 50, "price", 1)), written);
    }

    @Test void aWritingThatFailsAfterThePauseDoesNotStopTheNextOnes() throws Exception {
        var times = new AtomicInteger();
        CountDownLatch failed = new CountDownLatch(1), again = new CountDownLatch(1);
        var left = new LeftToWrite<String, Integer>(10, Duration.ofMillis(50), Integer::sum, together -> {
            int now = times.incrementAndGet();
            if (now == 2) { failed.countDown(); throw new IllegalStateException("DISK"); }
            if (now == 3) again.countDown();
        });
        left.leave("route", 1);
        left.leave("route", 1);
        assertTrue(failed.await(10, TimeUnit.SECONDS));
        left.leave("route", 1);
        assertTrue(again.await(10, TimeUnit.SECONDS));
    }

    /** A slow disk keeps a writing for a second: whoever leaves his meanwhile goes on, and nobody turns round and round behind. */
    @Test void aSlowWritingIsWaitedForOnceInAWhile() throws Exception {
        CountDownLatch started = new CountDownLatch(1), over = new CountDownLatch(1), written = new CountDownLatch(2);
        List<Long> begun = java.util.Collections.synchronizedList(new ArrayList<>());
        var left = new LeftToWrite<String, Integer>(10, Duration.ofMillis(300), Integer::sum, together -> {
            begun.add(System.nanoTime());
            started.countDown();
            try { over.await(10, TimeUnit.SECONDS); } catch (InterruptedException stop) { Thread.currentThread().interrupt(); }
            written.countDown();
        });
        Thread slow = new Thread(() -> left.leave("route", 1));
        slow.start();
        assertTrue(started.await(10, TimeUnit.SECONDS));
        left.leave("price", 1);
        Thread.sleep(50);
        var threads = java.lang.management.ManagementFactory.getThreadMXBean();
        long before = threads.getTotalStartedThreadCount();
        Thread.sleep(1_000);
        long more = threads.getTotalStartedThreadCount() - before, answered = System.nanoTime();
        over.countDown();
        slow.join(10_000);
        assertTrue(written.await(10, TimeUnit.SECONDS), "written once the disk answers again");
        assertTrue(more <= 30, "looked at " + more + " times in one second");
        long apart = TimeUnit.NANOSECONDS.toMillis(begun.get(1) - answered);
        assertTrue(apart >= 250, "the next one after a pause, not " + apart + " ms later");
    }

    /** More people than one writing can hold: the rest is not left for the next pause. */
    @Test void aCrowdIsWrittenAtOnceWhateverThePause() throws Exception {
        CountDownLatch all = new CountDownLatch(5);
        var left = new LeftToWrite<Integer, Integer>(2, Duration.ofMillis(300), Integer::sum, together -> together.forEach((who, times) -> all.countDown()));
        left.leave(0, 1);
        for (int who = 1; who < 5; who++) left.leave(who, 1);
        long start = System.nanoTime();
        assertTrue(all.await(10, TimeUnit.SECONDS));
        assertTrue(System.nanoTime() - start < TimeUnit.MILLISECONDS.toNanos(590), "two writings at the end of one pause");
    }

    /** The disk refuses a writing: those it did not hold are still written after the next pause, even when nobody comes any more. */
    @Test void aRefusedWritingForgetsNobodyElse() throws Exception {
        var times = new AtomicInteger();
        CountDownLatch last = new CountDownLatch(1);
        var left = new LeftToWrite<String, Integer>(1, Duration.ofMillis(50), Integer::sum, together -> {
            int now = times.incrementAndGet();
            if (now == 2) throw new IllegalStateException("DISK");
            if (now == 3) last.countDown();
        });
        for (String one : List.of("first", "second", "third")) left.leave(one, 1);
        assertTrue(last.await(5, TimeUnit.SECONDS), "written without anybody coming");
    }
}
