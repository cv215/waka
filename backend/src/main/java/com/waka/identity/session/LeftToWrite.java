package com.waka.identity.session;

import java.time.Duration;
import java.util.HashMap;
import java.util.Map;
import java.util.Objects;
import java.util.concurrent.CompletableFuture;
import java.util.concurrent.ConcurrentHashMap;
import java.util.concurrent.TimeUnit;
import java.util.concurrent.atomic.AtomicBoolean;
import java.util.concurrent.locks.ReentrantLock;
import java.util.function.BinaryOperator;
import java.util.function.Consumer;

/**
 * Small writes that nobody waits for (a count, a session seen a moment ago). Founder, 16 December 2026, 2 500 people at
 * once: each one wrote his own and, on a slow disk, they held all the connections to the database. Now whoever finds the
 * place free writes what the others left meanwhile, over one connection; the others go on at once.
 *
 * <p>He writes for them {@link #ROUNDS} times at most, then goes on too. What is left at that moment is written by the
 * next one, and lost if the server stops before: only for what can be written a moment later, or never.
 *
 * <p>With a {@code pause}, two writings are that far apart: sixty people a second then make two writings a second on the
 * disk instead of sixty. The first one is still written at once; what is left during the pause is written when it ends,
 * even when nobody comes any more, or when the writing before it was refused. Only a crowd too big for one writing is
 * written in several at once.
 */
public final class LeftToWrite<K, V> {
    static final int ROUNDS = 3;
    private final Map<K, V> left = new ConcurrentHashMap<>();
    private final ReentrantLock place = new ReentrantLock();
    private final int most;
    private final Duration pause;
    /** When the next writing may start ({@link System#nanoTime()}). */
    private volatile long next = System.nanoTime();
    /** Somebody already waits for the end of the pause. */
    private final AtomicBoolean waiting = new AtomicBoolean();
    private final BinaryOperator<V> both;
    private final Consumer<Map<K, V>> write;

    /** {@code most}: how many are written at once; {@code both}: what two of them for the same key become. */
    public LeftToWrite(int most, BinaryOperator<V> both, Consumer<Map<K, V>> write) { this(most, Duration.ZERO, both, write); }
    public LeftToWrite(int most, Duration pause, BinaryOperator<V> both, Consumer<Map<K, V>> write) {
        if (most < 1 || pause.isNegative()) throw new IllegalArgumentException("INVALID_MOST");
        this.most = most;
        this.pause = pause;
        this.both = Objects.requireNonNull(both);
        this.write = Objects.requireNonNull(write);
    }

    public void leave(K key, V value) {
        left.merge(key, value, both);
        writeLeft();
    }

    private void writeLeft() {
        if (!pause.isZero() && next - System.nanoTime() > 0) {
            atTheEndOfThePause();
            return;
        }
        try {
            // Looked at again once the place is free: whoever came meanwhile left his here and went on.
            for (int round = 0; round < ROUNDS && !left.isEmpty() && place.tryLock(); round++) {
                boolean full;
                try {
                    Map<K, V> together = new HashMap<>();
                    for (K one : left.keySet()) {
                        if (together.size() >= most) break;
                        together.put(one, left.remove(one));
                    }
                    full = together.size() >= most;
                    if (!together.isEmpty()) write.accept(together);
                } finally {
                    next = System.nanoTime() + pause.toNanos();
                    place.unlock();
                }
                // With a pause, whoever came meanwhile waits for its end; only a crowd too big for one writing goes on at once.
                if (!pause.isZero() && !full) break;
            }
        } finally {
            if (!pause.isZero() && !left.isEmpty()) atTheEndOfThePause();
        }
    }

    private void atTheEndOfThePause() {
        if (!waiting.compareAndSet(false, true)) return;
        // Somebody still writes (a slow disk): looked at again after a whole pause, never turning round and round behind him.
        long rest = next - System.nanoTime();
        CompletableFuture.delayedExecutor(rest > 0 ? rest : pause.toNanos(), TimeUnit.NANOSECONDS, work -> {
            Thread thread = new Thread(work, "waka-left-to-write");
            thread.setDaemon(true);
            try { thread.start(); } catch (Error none) { waiting.set(false); throw none; }
        }).execute(() -> {
            waiting.set(false);
            try { writeLeft(); } catch (RuntimeException lost) { /* as for whoever writes his own: the next one goes on */ }
        });
    }
}
