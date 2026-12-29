package com.waka.mobility.ride;

import static org.junit.jupiter.api.Assertions.assertEquals;
import static org.junit.jupiter.api.Assertions.assertFalse;
import static org.junit.jupiter.api.Assertions.assertNotNull;
import static org.junit.jupiter.api.Assertions.assertNull;
import static org.junit.jupiter.api.Assertions.assertTrue;

import com.waka.geo.GeoPoint;
import com.waka.geo.Polylines;
import com.waka.geo.RouteDistanceProvider;
import com.waka.geo.RoutePathProvider;
import com.waka.mobility.ride.PersistentRideService.StopView;
import java.math.BigDecimal;
import java.time.Instant;
import java.util.ArrayList;
import java.util.List;
import java.util.UUID;
import org.junit.jupiter.api.Test;

/** Security review of 15 December 2026: one driver's account never empties the maps allowance everyone shares. */
class DriverRoadsTest {
    private static final Instant START = Instant.parse("2026-12-15T07:00:00Z");
    private static final GeoPoint HOME = at(3.8480, 11.5020), BASTOS = at(3.8935, 11.5090);

    private static GeoPoint at(double lat, double lon) {
        return new GeoPoint(BigDecimal.valueOf(lat).setScale(6, java.math.RoundingMode.HALF_UP), BigDecimal.valueOf(lon).setScale(6, java.math.RoundingMode.HALF_UP));
    }

    /** Draws straight lines and counts the calls; can be down, or past the comfort share of the day. */
    private static final class Maps implements RoutePathProvider {
        final List<List<GeoPoint>> calls = new ArrayList<>();
        boolean down, spare = true;
        @Override public String encodedPath(List<GeoPoint> stops) throws RouteDistanceProvider.RouteUnavailableException {
            calls.add(List.copyOf(stops));
            if (down) throw new RouteDistanceProvider.RouteUnavailableException();
            return Polylines.encode(stops);
        }
        @Override public boolean spare() { return spare; }
    }

    private final Maps maps = new Maps();
    private final DriverRoads roads = new DriverRoads(maps);

    @Test void aNewDirectionEverySecondIsStoppedByTheDriversOwnLimit() {
        for (int i = 0; i < 600; i++) {
            roads.road("mallory", HOME, List.of(), at(3.80 + i * 0.0001, 11.50), START.plusSeconds(i));
        }
        assertEquals(DriverRoads.PER_TEN_MINUTES, maps.calls.size(), "ten minutes of one request a second");
        for (int i = 0; i < 24 * 60; i++) roads.road("mallory", HOME, List.of(), at(3.70 + i * 0.0001, 11.50), START.plusSeconds(600 + i * 55L));
        assertTrue(maps.calls.size() <= DriverRoads.PER_DAY, "a whole day: " + maps.calls.size());
        maps.calls.clear();
        assertNotNull(roads.road("serge", HOME, List.of(), BASTOS, START.plusSeconds(10)), "another driver is not punished");
        assertNull(roads.road("mallory", HOME, List.of(), at(3.60, 11.50), START.plusSeconds(82_000)), "no road, and no error");
    }

    @Test void aClientJustTakenGetsHisRoadEvenAfterABusyTenMinutes() {
        for (int i = 0; i < 300; i++) roads.road("paul", at(3.80 + (i % 2) * 0.05, 11.45), List.of(), BASTOS, START.plusSeconds(i));
        for (int i = maps.calls.size(); i < DriverRoads.PER_TEN_MINUTES; i++) roads.road("paul", HOME, List.of(), at(3.70 + i * 0.001, 11.50), START.plusSeconds(300 + i));
        assertEquals(DriverRoads.PER_TEN_MINUTES, maps.calls.size(), "his own limit is reached");
        for (int i = 0; i < DriverRoads.CLIENTS_PER_TEN_MINUTES - DriverRoads.PER_TEN_MINUTES; i++) {
            assertNotNull(roads.road("paul", HOME, List.of(new StopView("dropoff", UUID.randomUUID(), at(3.85 + i * 0.001, 11.51))), null,
                    START.plusSeconds(320 + i)), "client " + i);
        }
        assertNull(roads.road("paul", HOME, List.of(new StopView("dropoff", UUID.randomUUID(), at(3.89, 11.51))), null, START.plusSeconds(400)),
                "clients taken and lost in a loop stay limited");
        assertEquals(DriverRoads.CLIENTS_PER_TEN_MINUTES, maps.calls.size());
    }

    @Test void jumpingPositionsAreStoppedToo() {
        for (int i = 0; i < 1_200; i++) roads.road("mallory", at(3.80 + (i % 2) * 0.05, 11.45), List.of(), BASTOS, START.plusSeconds(i));
        assertTrue(maps.calls.size() <= 2 * DriverRoads.PER_TEN_MINUTES, "twenty minutes: " + maps.calls.size());
    }

    @Test void aDownProviderIsNotAskedAtEveryPosition() {
        maps.down = true;
        for (int i = 0; i < 300; i += 5) assertNull(roads.road("paul", HOME, List.of(), BASTOS, START.plusSeconds(i)));
        assertEquals(DriverRoads.PER_TEN_MINUTES, maps.calls.size());
    }

    @Test void pastTheComfortShareOnlyADriverWithClientsGetsANewRoad() {
        maps.spare = false;
        assertNull(roads.road("paul", HOME, List.of(), BASTOS, START), "the rest of the day is for the prices");
        assertEquals(0, maps.calls.size());
        var aline = UUID.randomUUID();
        assertNotNull(roads.road("paul", HOME, List.of(new StopView("pickup", aline, at(3.86, 11.503)), new StopView("dropoff", aline, at(3.87, 11.51))), BASTOS, START));
    }

    @Test void aClientGettingInThenOutCostsNoNewRoad() {
        var aline = UUID.randomUUID();
        GeoPoint home = at(3.86, 11.503), post = at(3.87, 11.51);
        var pickup = new StopView("pickup", aline, home);
        var dropoff = new StopView("dropoff", aline, post);
        String tour = roads.road("paul", HOME, List.of(pickup, dropoff), BASTOS, START);
        assertEquals(List.of(HOME, home, post, BASTOS), maps.calls.getFirst());
        assertEquals(tour, roads.road("paul", at(3.8601, 11.503), List.of(dropoff), BASTOS, START.plusSeconds(300)), "she got in: the same road goes on");
        assertEquals(tour, roads.road("paul", at(3.865, 11.5065), List.of(dropoff), BASTOS, START.plusSeconds(400)));
        assertEquals(tour, roads.road("paul", post, List.of(), BASTOS, START.plusSeconds(600)), "she got out: on to his direction");
        assertEquals(1, maps.calls.size());
    }

    @Test void aClientWhoCancelsFarFromTheCarGivesANewRoad() {
        var aline = UUID.randomUUID();
        var boris = UUID.randomUUID();
        var dropoff = new StopView("dropoff", boris, at(3.89, 11.52));
        String both = roads.road("paul", HOME, List.of(new StopView("pickup", aline, at(3.86, 11.53)), new StopView("dropoff", aline, at(3.87, 11.53)), dropoff), null, START);
        String alone = roads.road("paul", at(3.849, 11.503), List.of(dropoff), null, START.plusSeconds(20));
        assertEquals(2, maps.calls.size(), "never sent past a client who is no longer there");
        assertFalse(both.equals(alone));
    }

    @Test void goingOfflineHasNoPositionAndForgetsTheRoad() {
        assertNotNull(roads.road("paul", HOME, List.of(), BASTOS, START));
        assertNull(roads.road("paul", null, List.of(), null, START.plusSeconds(60)));
        assertEquals(1, maps.calls.size());
        assertEquals(1, roads.size(), "only his limit is kept");
    }

    @Test void driversWhoLeftAreForgottenAndTheLimitStays() {
        for (int i = 0; i < 50; i++) roads.road("d" + i, HOME, List.of(), BASTOS, START);
        assertEquals(100, roads.size());
        roads.road("paul", HOME, List.of(), BASTOS, START.plusSeconds(3 * 3600));
        assertEquals(52, roads.size(), "their roads are gone, their limits stay a day");
        roads.road("paul", HOME, List.of(), BASTOS, START.plusSeconds(30 * 3600));
        assertTrue(roads.size() <= 3, "a day later nothing is left: " + roads.size());
        assertNull(roads.road("paul", HOME, List.of(), null, START.plusSeconds(30 * 3600)), "no client, no direction: no road");
    }
}
