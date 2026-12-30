package com.waka.identity.session;

import java.time.Duration;
import java.util.ArrayList;
import java.util.Collection;
import java.util.List;
import java.util.Queue;
import java.util.concurrent.CompletableFuture;
import java.util.concurrent.ConcurrentLinkedQueue;
import java.util.concurrent.ExecutionException;
import java.util.concurrent.Semaphore;
import java.util.concurrent.TimeUnit;
import java.util.concurrent.TimeoutException;
import java.util.concurrent.atomic.AtomicInteger;
import java.util.function.Function;

/**
 * Small writes asked for by many people at once, each waiting for his answer. Founder, 16 December 2026 (2 500 people):
 * a few of them write at the same time, each for himself and for those who came while the others were writing. Whoever
 * leaves gives his place to the first one waiting; whoever is written leaves at once. Nobody waits with a connection.
 */
final class Together<T> {
    /** ALONE: it was not done with the others, for him to do it himself. LATE: too many people, or not served in time. */
    enum Answer { KEPT, ALONE, LATE }
    private enum Told { KEPT, ALONE, YOURS }
    private record Waiting<T>(T what, CompletableFuture<Told> told) { }

    private final Queue<Waiting<T>> waiting = new ConcurrentLinkedQueue<>();
    private final AtomicInteger inside = new AtomicInteger();
    private final Semaphore places;
    private final int group, most;
    private final long atMostNanos;
    private final Function<List<T>, Collection<T>> write;

    /**
     * {@code places}: groups written at the same time; {@code group}: how many in one; {@code most}: people inside at
     * once. {@code write} gives those it kept, the same objects; if it fails for several, each does his own alone.
     */
    Together(int places, int group, int most, Duration atMost, Function<List<T>, Collection<T>> write) {
        this.places = new Semaphore(places);
        this.group = group;
        this.most = most;
        atMostNanos = atMost.toNanos();
        this.write = write;
    }
    int inside() { return inside.get(); }

    Answer write(T mine) {
        try {
            if (inside.incrementAndGet() > most) return Answer.LATE;
            if (places.tryAcquire()) return lead(mine);
            var me = new Waiting<>(mine, new CompletableFuture<Told>());
            waiting.add(me);
            // The place may have been given back just before he was there to be seen.
            if (places.tryAcquire()) giveBack();
            return switch (told(me)) {
                case KEPT -> Answer.KEPT;
                case ALONE -> Answer.ALONE;
                case YOURS -> lead(mine);
                case null -> Answer.LATE;
            };
        } finally { inside.decrementAndGet(); }
    }

    /** Null when his time is over: nobody writes his any more, unless it is being written right now. */
    private Told told(Waiting<T> me) {
        try { return me.told.get(atMostNanos, TimeUnit.NANOSECONDS); }
        catch (InterruptedException stopping) { Thread.currentThread().interrupt(); }
        catch (TimeoutException late) { /* told below */ }
        catch (ExecutionException never) { throw new IllegalStateException(never); }
        waiting.remove(me);
        return me.told.complete(Told.ALONE) ? null : me.told.join();
    }

    /** He holds a place: his and those waiting, then the place goes to the next one. */
    private Answer lead(T mine) {
        List<Waiting<T>> others = new ArrayList<>();
        Collection<T> kept = List.of();
        try {
            List<T> together = new ArrayList<>(List.of(mine));
            for (Waiting<T> next; together.size() < group && (next = waiting.poll()) != null; ) {
                if (next.told.isDone()) continue;
                others.add(next);
                together.add(next.what);
            }
            try { kept = write.apply(together); }
            catch (RuntimeException failed) { if (others.isEmpty()) throw failed; }
            return holds(kept, mine) ? Answer.KEPT : Answer.ALONE;
        } finally {
            for (Waiting<T> one : others) one.told.complete(holds(kept, one.what) ? Told.KEPT : Told.ALONE);
            giveBack();
        }
    }
    private static <T> boolean holds(Collection<T> kept, T one) { return kept.stream().anyMatch(each -> each == one); }

    /** To the first one still waiting; looked at again once free, for whoever came in between. */
    private void giveBack() {
        do {
            for (Waiting<T> next; (next = waiting.poll()) != null; ) if (next.told.complete(Told.YOURS)) return;
            places.release();
        } while (!waiting.isEmpty() && places.tryAcquire());
    }
}
