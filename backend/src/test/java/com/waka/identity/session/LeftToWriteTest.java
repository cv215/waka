package com.waka.identity.session;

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
}
