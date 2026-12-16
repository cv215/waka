package com.waka.mobility.ride;

import static org.junit.jupiter.api.Assertions.assertEquals;
import static org.junit.jupiter.api.Assertions.assertNull;
import static org.junit.jupiter.api.Assertions.assertTrue;

import com.waka.geo.GeoPoint;
import com.waka.geo.RouteDistanceProvider;
import com.waka.geo.RoutePathProvider;
import java.math.BigDecimal;
import java.time.Instant;
import java.util.List;
import java.util.concurrent.CountDownLatch;
import java.util.concurrent.atomic.AtomicInteger;
import org.junit.jupiter.api.Test;

class DriverTripsTest {
    private static final GeoPoint BASTOS = new GeoPoint(new BigDecimal("3.894"), new BigDecimal("11.5109"));
    private static final GeoPoint MOKOLO = new GeoPoint(new BigDecimal("3.8741"), new BigDecimal("11.5008"));
    private static final Instant NOW = Instant.parse("2026-12-16T08:00:00Z");

    private final AtomicInteger calls = new AtomicInteger();
    private volatile boolean down;
    private volatile CountDownLatch slow = new CountDownLatch(0);
    private final DriverTrips trips = new DriverTrips(new RoutePathProvider() {
        @Override public String encodedPath(List<GeoPoint> stops) throws RouteDistanceProvider.RouteUnavailableException {
            assertEquals(List.of(BASTOS, MOKOLO), stops);
            calls.incrementAndGet();
            try { slow.await(); } catch (InterruptedException stopped) { throw new IllegalStateException(stopped); }
            if (down) throw new RouteDistanceProvider.RouteUnavailableException();
            return "abc";
        }
        @Override public Road road(GeoPoint from, GeoPoint to) { throw new AssertionError("only the shape is asked"); }
    });

    @Test void oneCallPerQuoteForEveryDriver() {
        for (int i = 0; i < 20; i++) assertEquals("abc", trips.of("q1", BASTOS, MOKOLO, NOW.plusSeconds(i * 30L)));
        assertEquals(1, calls.get());
        assertEquals("abc", trips.of("q2", BASTOS, MOKOLO, NOW));
        assertEquals(2, calls.get());
    }

    @Test void aSlowServiceNeverHoldsTheProposalBack() throws Exception {
        slow = new CountDownLatch(1);
        long start = System.nanoTime();
        assertNull(trips.of("q1", BASTOS, MOKOLO, NOW));
        assertTrue(System.nanoTime() - start < 5_000_000_000L);
        assertNull(trips.of("q1", BASTOS, MOKOLO, NOW.plusSeconds(3)), "still drawing: not asked twice");
        slow.countDown();
        String line = null;
        for (int i = 0; i < 200 && line == null; i++) { Thread.sleep(10); line = trips.of("q1", BASTOS, MOKOLO, NOW.plusSeconds(6)); }
        assertEquals("abc", line);
        assertEquals(1, calls.get());
    }

    @Test void withoutAnswerTheProposalGoesOutWithoutItsLineAndWaitsAMinute() {
        down = true;
        for (int i = 0; i < 59; i++) assertNull(trips.of("q1", BASTOS, MOKOLO, NOW.plusSeconds(i)));
        assertEquals(1, calls.get());
        down = false;
        assertEquals("abc", trips.of("q1", BASTOS, MOKOLO, NOW.plusSeconds(60)));
        assertEquals(2, calls.get());
    }
}
