package com.waka.identity.session;

import com.waka.identity.session.Together.Answer;
import java.time.Duration;
import java.util.ArrayList;
import java.util.Collection;
import java.util.List;
import java.util.Map;
import java.util.concurrent.ConcurrentHashMap;
import java.util.concurrent.CopyOnWriteArrayList;
import java.util.concurrent.CountDownLatch;
import java.util.concurrent.ExecutionException;
import java.util.concurrent.ExecutorService;
import java.util.concurrent.Executors;
import java.util.concurrent.Future;
import java.util.concurrent.TimeUnit;
import java.util.concurrent.atomic.AtomicInteger;
import org.junit.jupiter.api.AfterEach;
import org.junit.jupiter.api.Test;
import static org.junit.jupiter.api.Assertions.*;

/** The drivers' positions: a few people write, for themselves and for those who came meanwhile; each has his own answer. */
class TogetherTest {
    private final ExecutorService people = Executors.newCachedThreadPool();
    private final List<List<String>> written = new CopyOnWriteArrayList<>();
    private final Map<String, CountDownLatch> disk = new ConcurrentHashMap<>();
    @AfterEach void everybodyLeaves() { disk.values().forEach(CountDownLatch::countDown); people.shutdownNow(); }

    /** The disk answers each group when the latch of its first one is opened; at once when he has none. */
    private Collection<String> write(List<String> together) {
        written.add(together);
        var slow = disk.get(together.getFirst());
        try { if (slow != null) assertTrue(slow.await(10, TimeUnit.SECONDS)); } catch (InterruptedException stop) { Thread.currentThread().interrupt(); }
        return together;
    }
    private static void until(java.util.function.BooleanSupplier ready) throws InterruptedException {
        long end = System.nanoTime() + TimeUnit.SECONDS.toNanos(10);
        while (!ready.getAsBoolean() && System.nanoTime() < end) Thread.sleep(2);
        assertTrue(ready.getAsBoolean());
    }
    private Future<Answer> comes(Together<String> all, String who, int inside) throws InterruptedException {
        Future<Answer> one = people.submit(() -> all.write(who));
        until(() -> all.inside() >= inside);
        return one;
    }

    @Test void thoseWhoComeWhileOthersAreWrittenAreWrittenTogether() throws Exception {
        for (String slow : List.of("Jean", "Paul")) disk.put(slow, new CountDownLatch(1));
        var all = new Together<String>(2, 10, 100, Duration.ofSeconds(10), this::write);
        List<Future<Answer>> sent = new ArrayList<>();
        int inside = 0;
        for (String who : List.of("Jean", "Paul", "Awa", "Brice", "Chantal")) sent.add(comes(all, who, ++inside));
        until(() -> written.size() == 2);
        disk.get("Jean").countDown();
        for (int i : new int[] { 0, 2, 3, 4 }) assertEquals(Answer.KEPT, sent.get(i).get(5, TimeUnit.SECONDS));
        assertFalse(sent.get(1).isDone());
        disk.get("Paul").countDown();
        assertEquals(Answer.KEPT, sent.get(1).get(5, TimeUnit.SECONDS));
        assertEquals(List.of(List.of("Jean"), List.of("Paul"), List.of("Awa", "Brice", "Chantal")), written);
        assertEquals(0, all.inside());
    }

    /** His is written: he leaves at once, even when both places are taken again by slow ones, and writes for nobody else. */
    @Test void whoeverIsWrittenLeavesAtOnce() throws Exception {
        for (String slow : List.of("Jean", "Paul", "Awa", "Diane")) disk.put(slow, new CountDownLatch(1));
        var all = new Together<String>(2, 10, 100, Duration.ofSeconds(10), this::write);
        Future<Answer> jean = comes(all, "Jean", 1);
        comes(all, "Paul", 2);
        until(() -> written.size() == 2);
        Future<Answer> awa = comes(all, "Awa", 3), brice = comes(all, "Brice", 4), chantal = comes(all, "Chantal", 5);
        disk.get("Jean").countDown();
        jean.get(5, TimeUnit.SECONDS);
        until(() -> written.size() == 3);
        Future<Answer> diane = comes(all, "Diane", 5), emile = comes(all, "Emile", 6);
        disk.get("Awa").countDown();
        for (var one : List.of(awa, brice, chantal)) assertEquals(Answer.KEPT, one.get(2, TimeUnit.SECONDS));
        until(() -> written.size() == 4);
        assertEquals(List.of("Diane", "Emile"), written.getLast());
        assertFalse(diane.isDone());
        assertFalse(emile.isDone());
    }

    @Test void whoeverIsNotServedInTimeIsToldAndNeverWrittenLater() throws Exception {
        for (String slow : List.of("Jean", "Paul")) disk.put(slow, new CountDownLatch(1));
        var all = new Together<String>(2, 10, 100, Duration.ofMillis(300), this::write);
        Future<Answer> jean = comes(all, "Jean", 1), paul = comes(all, "Paul", 2);
        until(() -> written.size() == 2);
        assertEquals(Answer.LATE, all.write("Awa"));
        disk.values().forEach(CountDownLatch::countDown);
        assertEquals(Answer.KEPT, jean.get(5, TimeUnit.SECONDS));
        assertEquals(Answer.KEPT, paul.get(5, TimeUnit.SECONDS));
        assertEquals(Answer.KEPT, all.write("Brice"));
        assertEquals(List.of(List.of("Jean"), List.of("Paul"), List.of("Brice")), written);
    }

    @Test void somebodyTooManyIsToldAtOnce() throws Exception {
        disk.put("Jean", new CountDownLatch(1));
        var all = new Together<String>(1, 10, 2, Duration.ofSeconds(10), this::write);
        Future<Answer> jean = comes(all, "Jean", 1), awa = comes(all, "Awa", 2);
        long start = System.nanoTime();
        assertEquals(Answer.LATE, all.write("Brice"));
        assertTrue(System.nanoTime() - start < TimeUnit.SECONDS.toNanos(2));
        disk.get("Jean").countDown();
        assertEquals(Answer.KEPT, jean.get(5, TimeUnit.SECONDS));
        assertEquals(Answer.KEPT, awa.get(5, TimeUnit.SECONDS));
        assertEquals(Answer.KEPT, all.write("Brice"));
    }

    /** Those not kept with the others do it themselves; when the whole group fails, everybody does. */
    @Test void whoeverWasNotKeptIsToldToWriteAlone() throws Exception {
        disk.put("Jean", new CountDownLatch(1));
        var fails = new AtomicInteger();
        var all = new Together<String>(1, 10, 100, Duration.ofSeconds(10), together -> {
            write(together);
            if (together.size() > 1 && fails.getAndIncrement() > 0) throw new IllegalStateException("DISK");
            return together.stream().filter(one -> !one.equals("Brice")).toList();
        });
        Future<Answer> jean = comes(all, "Jean", 1), awa = comes(all, "Awa", 2), brice = comes(all, "Brice", 3);
        disk.get("Jean").countDown();
        jean.get(5, TimeUnit.SECONDS);
        assertEquals(Answer.KEPT, awa.get(5, TimeUnit.SECONDS));
        assertEquals(Answer.ALONE, brice.get(5, TimeUnit.SECONDS));
        disk.put("Jean", new CountDownLatch(1));
        jean = comes(all, "Jean", 1); awa = comes(all, "Awa", 2); var chantal = comes(all, "Chantal", 3);
        disk.get("Jean").countDown();
        assertEquals(Answer.KEPT, jean.get(5, TimeUnit.SECONDS));
        assertEquals(Answer.ALONE, awa.get(5, TimeUnit.SECONDS));
        assertEquals(Answer.ALONE, chantal.get(5, TimeUnit.SECONDS));
    }

    /** Alone in his group, a failure is his own; the place is given back. */
    @Test void aFailureAloneIsHisOwn() {
        var all = new Together<String>(1, 10, 100, Duration.ofSeconds(1), together -> {
            if (together.getFirst().equals("Jean")) throw new IllegalStateException("REFUSED");
            return together;
        });
        assertEquals("REFUSED", assertThrows(IllegalStateException.class, () -> all.write("Jean")).getMessage());
        assertEquals(Answer.KEPT, all.write("Awa"));
        assertEquals(0, all.inside());
    }

    /** Many people for a long time: each is written exactly once, everybody is answered, and never more groups than places. */
    @Test void nobodyIsForgotten() throws Exception {
        var atOnce = new AtomicInteger();
        var most = new AtomicInteger();
        Map<String, Integer> times = new ConcurrentHashMap<>();
        var all = new Together<String>(2, 8, 1_000, Duration.ofSeconds(20), together -> {
            most.accumulateAndGet(atOnce.incrementAndGet(), Math::max);
            for (String one : together) times.merge(one, 1, Integer::sum);
            if (together.size() > 8) throw new IllegalStateException("TOO_MANY");
            java.util.concurrent.locks.LockSupport.parkNanos(java.util.concurrent.ThreadLocalRandom.current().nextInt(200_000));
            atOnce.decrementAndGet();
            return together;
        });
        List<Future<Void>> sent = new ArrayList<>();
        for (int i = 0; i < 40; i++) {
            int person = i;
            sent.add(people.submit(() -> {
                for (int n = 0; n < 200; n++) assertEquals(Answer.KEPT, all.write(person + ":" + n));
                return null;
            }));
        }
        for (Future<Void> one : sent) {
            try { one.get(60, TimeUnit.SECONDS); } catch (ExecutionException failed) { fail(failed.getCause()); }
        }
        assertEquals(8_000, times.size());
        assertTrue(times.values().stream().allMatch(n -> n == 1));
        assertTrue(most.get() <= 2);
        assertEquals(0, all.inside());
    }
}
