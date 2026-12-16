package com.waka.identity.session;

import java.time.Duration;
import java.util.concurrent.Semaphore;
import java.util.concurrent.TimeUnit;

/**
 * The people waiting to book, pay or sign in, first come first served, without a database connection in hand. Founder,
 * 15 December 2026: {@code ready} of them are let through, and the gate in MySQL serves them one at a time; the second one
 * opens its transaction while the first is served, so the gate never waits for a connection. Beyond {@code most} people
 * waiting, more than can be served in time, the next one is told at once: the server keeps room for everybody who only
 * reads.
 */
final class Turns {
    private final Semaphore places;
    private final int most;
    private final long atMostMillis;

    Turns(int ready, int most, Duration atMost) {
        places = new Semaphore(ready, true);
        this.most = most;
        atMostMillis = atMost.toMillis();
    }

    /** False when there are too many people, or when the turn did not come in time: nothing to leave then. */
    boolean enter() {
        if (places.getQueueLength() >= most) return false;
        try { return places.tryAcquire(atMostMillis, TimeUnit.MILLISECONDS); }
        catch (InterruptedException stopping) {
            Thread.currentThread().interrupt();
            return false;
        }
    }
    void leave() { places.release(); }
    int waiting() { return places.getQueueLength(); }
}
