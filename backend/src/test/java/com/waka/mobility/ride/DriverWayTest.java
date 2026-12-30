package com.waka.mobility.ride;

import static org.junit.jupiter.api.Assertions.assertEquals;
import static org.junit.jupiter.api.Assertions.assertNotNull;
import static org.junit.jupiter.api.Assertions.assertNull;
import static org.junit.jupiter.api.Assertions.assertThrows;
import static org.junit.jupiter.api.Assertions.assertTrue;

import com.waka.geo.GeoPoint;
import com.waka.geo.Polylines;
import com.waka.geo.RoutePathProvider;
import com.waka.mobility.ride.PersistentRideService.RideView;
import java.math.BigDecimal;
import java.math.RoundingMode;
import java.time.Instant;
import java.util.ArrayList;
import java.util.List;
import java.util.UUID;
import org.junit.jupiter.api.Test;

/** Founder, 17 December 2026: the yellow line from the car to the client who waits for it, and the maps calls it costs. */
class DriverWayTest {
    private static final Instant START = Instant.parse("2026-12-17T07:00:00Z");
    private static final GeoPoint CAR = at(4.0600, 9.7400), CLIENT = at(4.0500, 9.7400), ELSEWHERE = at(4.0500, 9.7440);
    private static final UUID RIDE = UUID.randomUUID();

    private static GeoPoint at(double lat, double lon) {
        return new GeoPoint(BigDecimal.valueOf(lat).setScale(6, RoundingMode.HALF_UP), BigDecimal.valueOf(lon).setScale(6, RoundingMode.HALF_UP));
    }

    private static final class Maps implements RoutePathProvider {
        final List<List<GeoPoint>> calls = new ArrayList<>();
        boolean spare = true;
        @Override public String encodedPath(List<GeoPoint> stops) { calls.add(List.copyOf(stops)); return Polylines.encode(stops); }
        @Override public boolean spare() { return spare; }
    }

    private final Maps maps = new Maps();
    private final DriverRoads ways = new DriverRoads(maps);

    private String way(String role, String state, GeoPoint car, GeoPoint pickup, int seconds) {
        var ride = new RideView(RIDE, "shared", 1, 230, 0, state, START, null, role, null, null, pickup, at(4.03, 9.70),
                car, car == null ? null : START, null, null, null, 0, null, 0, 120);
        return PersistentRideService.wayOf(ride, ways, maps, START.plusSeconds(seconds)).path();
    }

    @Test void theClientOfAPaidRideGetsTheRoadFromTheCarToTheMeetingPoint() {
        assertEquals(Polylines.encode(List.of(CAR, CLIENT)), way("client", "confirmed", CAR, CLIENT, 0));
        for (int s = 3; s <= 120; s += 3) assertNotNull(way("client", "confirmed", at(4.0600 - s * 0.00008, 9.7401), CLIENT, s));
        assertEquals(1, maps.calls.size(), "the car follows it: one call for the whole way");
    }

    @Test void neverForTheDriverNorAtAnotherMoment() {
        assertEquals(RideException.Code.NOT_FOUND, assertThrows(RideException.class, () -> way("driver", "confirmed", CAR, CLIENT, 0)).code());
        for (String state : List.of("awaiting_payment", "driver_arrived", "finished", "cancelled_by_client")) assertNull(way("client", state, CAR, CLIENT, 0), state);
        assertEquals(RideException.Code.NOT_FOUND, assertThrows(RideException.class, () -> way("driver", "boarded", CAR, CLIENT, 0)).code());
        assertNull(way("client", "confirmed", null, CLIENT, 0), "his position is too old");
        assertEquals(0, maps.calls.size());
    }

    /** Founder, 19 December 2026: on board, the client follows the car's real road to his destination. */
    @Test void onBoardTheRoadGoesFromTheCarToTheDestinationAndFollowsTheCar() {
        GeoPoint destination = at(4.03, 9.70);
        assertEquals(Polylines.encode(List.of(CAR, destination)), way("client", "boarded", CAR, CLIENT, 0));
        for (int s = 3; s <= 60; s += 3) assertNotNull(way("client", "boarded", at(4.0600 - s * 0.00008, 9.7400 - s * 0.00008), CLIENT, s));
        assertEquals(1, maps.calls.size(), "the car follows it: one call");
        GeoPoint detour = at(4.0700, 9.7600);
        way("client", "boarded", detour, CLIENT, 120);
        assertEquals(List.of(detour, destination), maps.calls.getLast(), "the car left it: drawn again from where it is");
    }

    @Test void anotherRoadOrAnotherMeetingPointGivesANewWayWithinLimits() {
        way("client", "confirmed", CAR, CLIENT, 0);
        way("client", "confirmed", CAR, ELSEWHERE, 5);
        assertEquals(List.of(CAR, ELSEWHERE), maps.calls.getLast());
        way("client", "confirmed", at(4.0600, 9.7500), ELSEWHERE, 90);
        assertEquals(3, maps.calls.size(), "the car left the road drawn");
        for (int s = 91; s < 600; s++) way("client", "confirmed", at(4.0600, 9.7500 + (s % 7) * 0.01), ELSEWHERE, s);
        assertTrue(maps.calls.size() <= DriverRoads.PER_TEN_MINUTES, "calls: " + maps.calls.size());
    }

    @Test void pastTheComfortShareOfTheDayTheRestIsKeptForThePrices() {
        maps.spare = false;
        assertNull(way("client", "confirmed", CAR, CLIENT, 0));
        assertEquals(0, maps.calls.size());
    }
}
