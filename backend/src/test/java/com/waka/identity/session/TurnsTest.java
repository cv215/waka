package com.waka.identity.session;

import java.time.Duration;
import java.util.ArrayList;
import java.util.List;
import java.util.concurrent.ExecutorService;
import java.util.concurrent.Executors;
import java.util.concurrent.Future;
import java.util.concurrent.TimeUnit;
import org.junit.jupiter.api.AfterEach;
import org.junit.jupiter.api.Test;
import static org.junit.jupiter.api.Assertions.*;

/** The people waiting to book, pay or sign in: the first ones get ready, the others wait in order, too many are told at once. */
class TurnsTest {
    private final ExecutorService people = Executors.newCachedThreadPool();
    @AfterEach void everybodyLeaves() { people.shutdownNow(); }

    private static void until(java.util.function.BooleanSupplier ready) throws InterruptedException {
        long end = System.nanoTime() + TimeUnit.SECONDS.toNanos(5);
        while (!ready.getAsBoolean() && System.nanoTime() < end) Thread.sleep(2);
        assertTrue(ready.getAsBoolean());
    }

    @Test void twoGetReadyAndTheOthersWaitInTheirOrder() throws Exception {
        Turns turns = new Turns(2, 10, Duration.ofSeconds(5));
        assertTrue(turns.enter());
        assertTrue(turns.enter());
        List<Integer> order = java.util.Collections.synchronizedList(new ArrayList<>());
        for (int i = 0; i < 4; i++) {
            int person = i, before = i;
            people.submit(() -> { assertTrue(turns.enter()); order.add(person); return null; });
            until(() -> turns.waiting() == before + 1);
        }
        for (int i = 1; i <= 4; i++) { int served = i; turns.leave(); until(() -> order.size() == served); }
        assertEquals(List.of(0, 1, 2, 3), order);
    }

    @Test void somebodyTooManyIsToldAtOnceAndTheOthersAreStillServed() throws Exception {
        Turns turns = new Turns(1, 2, Duration.ofSeconds(5));
        assertTrue(turns.enter());
        List<Future<Boolean>> waiting = List.of(people.submit(turns::enter), people.submit(turns::enter));
        until(() -> turns.waiting() == 2);
        long start = System.nanoTime();
        assertFalse(turns.enter());
        assertTrue(System.nanoTime() - start < TimeUnit.MILLISECONDS.toNanos(500));
        turns.leave(); turns.leave();
        for (Future<Boolean> one : waiting) assertTrue(one.get(5, TimeUnit.SECONDS));
        assertEquals(0, turns.waiting());
    }

    @Test void aTurnThatDoesNotComeIsGivenUp() {
        Turns turns = new Turns(1, 2, Duration.ofMillis(50));
        assertTrue(turns.enter());
        assertFalse(turns.enter());
        turns.leave();
        assertTrue(turns.enter(), "giving up took nobody's place");
    }

    @Test void aServerStoppingWaitsForNobody() throws Exception {
        Turns turns = new Turns(1, 2, Duration.ofSeconds(5));
        assertTrue(turns.enter());
        boolean[] kept = new boolean[2];
        Thread person = new Thread(() -> { kept[0] = turns.enter(); kept[1] = Thread.currentThread().isInterrupted(); });
        person.start();
        until(() -> turns.waiting() == 1);
        person.interrupt();
        person.join(5000);
        assertFalse(kept[0]);
        assertTrue(kept[1], "the stop is not forgotten");
    }
}
