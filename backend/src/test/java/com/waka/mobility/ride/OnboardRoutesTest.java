package com.waka.mobility.ride;

import static org.junit.jupiter.api.Assertions.assertEquals;
import static org.junit.jupiter.api.Assertions.assertNull;
import static org.junit.jupiter.api.Assertions.assertThrows;
import static org.junit.jupiter.api.Assertions.assertTrue;

import com.waka.geo.GeoPoint;
import com.waka.geo.MapProvider;
import com.waka.geo.MapScreen;
import com.waka.geo.Polylines;
import com.waka.geo.RoutePathProvider;
import com.waka.mobility.ride.PersistentRideService.RideView;
import com.waka.mobility.ride.PersistentRideService.StopView;
import java.math.BigDecimal;
import java.time.Instant;
import java.util.ArrayList;
import java.util.List;
import java.util.Map;
import java.util.UUID;
import org.junit.jupiter.api.Test;

class OnboardRoutesTest {
    private static final Instant START = Instant.parse("2026-12-17T07:00:00Z");
    private static final UUID FIRST = UUID.randomUUID(), LAST = UUID.randomUUID(), NEW = UUID.randomUUID();
    private static final Map<UUID, UUID> ABOARD = Map.of(FIRST, UUID.randomUUID(), LAST, UUID.randomUUID());
    private static final GeoPoint CAR = at(38600, 115100), TURN = at(38700, 115200), PICKUP = at(38710, 115210);
    private static final GeoPoint A = at(38800, 115100), B = at(38900, 115100), PRIVATE = at(39000, 115100);
    private static final StopView ONE = new StopView("dropoff", FIRST, A), TWO = new StopView("dropoff", LAST, B);
    private static final List<StopView> TOUR = List.of(new StopView("pickup", NEW, PICKUP), ONE, TWO);

    private static GeoPoint at(int lat, int lon) {
        return new GeoPoint(BigDecimal.valueOf(lat, 4), BigDecimal.valueOf(lon, 4));
    }

    private static RideView ride(UUID id, String role, String state, Instant fix) {
        return new RideView(id, "shared", 1, 200, 0, state, START, null, role, null, null, CAR,
                id.equals(FIRST) ? A : B, CAR, fix, null, null, null, 0, null, 0, 120);
    }

    private final OnboardRoutes shared = new OnboardRoutes();
    private final List<List<GeoPoint>> calls = new ArrayList<>();
    private final RoutePathProvider maps = points -> { calls.add(points); return Polylines.encode(points); };
    private final DriverRoads ways = new DriverRoads(maps);

    private String way(UUID ride, Instant now) {
        return PersistentRideService.wayOf(ride(ride, "client", "boarded", now), ways, maps, now, shared, () -> false).path();
    }

    private static RoutePathProvider.Tour drawing() {
        // The last leg runs back through A. Never use that later pass as the first passenger's stop.
        return new RoutePathProvider.Tour(Polylines.encode(List.of(CAR, TURN, PICKUP, A, B, A, PRIVATE)),
                List.of(List.of(CAR, TURN, PICKUP), List.of(PICKUP, A), List.of(A, B), List.of(B, A, PRIVATE)));
    }

    @Test void sameRoadFromTheFirstTurnAndNothingPastEachPersonalDropoff() {
        assertEquals(2, shared.publish(START, TOUR, drawing(), ABOARD).size());
        assertEquals(Polylines.encode(List.of(CAR, TURN, PICKUP, A)), way(FIRST, START));
        assertEquals(Polylines.encode(List.of(CAR, TURN, PICKUP, A, B)), way(LAST, START));
        assertTrue(calls.isEmpty(), "no extra map requests on the same screen");
        assertTrue(shared.publish(START.plusSeconds(1), TOUR, drawing(), ABOARD).isEmpty());
        assertNull(shared.forRide(ride(NEW, "client", "boarded", START.plusSeconds(1)), START.plusSeconds(1)));
        assertEquals(1, PersistentRideService.DriverWay.class.getRecordComponents().length);
        assertEquals("path", PersistentRideService.DriverWay.class.getRecordComponents()[0].getName());
    }

    @Test void anotherMapGetsOnlyAuthorizedWaypointsAndNoDriverGeometry() {
        shared.publish(START, TOUR, drawing(), ABOARD);
        String path = MapScreen.showing(MapProvider.GOOGLE, () -> way(FIRST, START));
        assertEquals(Polylines.encode(List.of(CAR, PICKUP, A)), path);
        assertEquals(List.of(List.of(CAR, PICKUP, A)), calls);
    }

    @Test void duringARedrawKeepTheSameAuthorizedRoadUntilTheNextTourIsReady() {
        Instant fix = START.plusNanos(123456000);
        shared.publish(fix, TOUR, drawing(), ABOARD);
        Instant next = fix.plusSeconds(2);
        assertEquals(Polylines.encode(List.of(CAR, TURN, PICKUP, A)), way(FIRST, next));
        assertTrue(calls.isEmpty());
    }

    @Test void staleRequestsCannotRestoreAnOldRouteOrExposeItAfterArrival() {
        Instant next = START.plusSeconds(2);
        shared.publish(START, TOUR, drawing(), ABOARD);
        var direct = new RoutePathProvider.Tour(Polylines.encode(List.of(CAR, A)), List.of(List.of(CAR, A)));
        assertEquals(List.of(ABOARD.get(FIRST)), shared.publish(next, List.of(ONE), direct, ABOARD));
        shared.publish(START, TOUR, drawing(), ABOARD);
        assertEquals(direct.path(), way(FIRST, next));
        assertNull(shared.forRide(ride(FIRST, "client", "boarded", START), next));
        assertNull(shared.forRide(ride(FIRST, "client", "boarded", next), next.plusSeconds(61)));
        assertNull(shared.forRide(ride(FIRST, "client", "finished", next), next));
        assertThrows(RideException.class, () -> PersistentRideService.wayOf(
                ride(FIRST, "driver", "boarded", next), ways, maps, next, shared, () -> false));
    }

    @Test void aRealDeviationWithSomebodyAboardRedrawsOnTheNextFixAndRespectsLimits() {
        ways.road("car", CAR, List.of(ONE), null, START);
        assertEquals(Polylines.encode(List.of(TURN, A)), ways.road("car", TURN, List.of(ONE), null, START.plusSeconds(2)));
        assertEquals(2, calls.size());
        for (int i = 3; i < 100; i++) ways.road("car", i % 2 == 0 ? TURN : CAR, List.of(ONE), null, START.plusSeconds(i));
        assertEquals(DriverRoads.PER_TEN_MINUTES, calls.size());
    }
}
