package com.waka.identity.session;

import java.util.HashMap;
import java.util.Map;
import java.util.Objects;
import java.util.concurrent.ConcurrentHashMap;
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
 */
public final class LeftToWrite<K, V> {
    static final int ROUNDS = 3;
    private final Map<K, V> left = new ConcurrentHashMap<>();
    private final ReentrantLock place = new ReentrantLock();
    private final int most;
    private final BinaryOperator<V> both;
    private final Consumer<Map<K, V>> write;

    /** {@code most}: how many are written at once; {@code both}: what two of them for the same key become. */
    public LeftToWrite(int most, BinaryOperator<V> both, Consumer<Map<K, V>> write) {
        if (most < 1) throw new IllegalArgumentException("INVALID_MOST");
        this.most = most;
        this.both = Objects.requireNonNull(both);
        this.write = Objects.requireNonNull(write);
    }

    public void leave(K key, V value) {
        left.merge(key, value, both);
        // Looked at again once the place is free: whoever came meanwhile left his here and went on.
        for (int round = 0; round < ROUNDS && !left.isEmpty() && place.tryLock(); round++) {
            try {
                Map<K, V> together = new HashMap<>();
                for (K one : left.keySet()) {
                    if (together.size() == most) break;
                    together.put(one, left.remove(one));
                }
                if (!together.isEmpty()) write.accept(together);
            } finally { place.unlock(); }
        }
    }
}
