package com.waka.mobility.ride;

import com.waka.geo.GeoPoint;
import com.waka.mobility.ride.DriverChoice.Candidate;
import java.math.BigDecimal;
import java.util.ArrayList;
import java.util.List;
import org.junit.jupiter.api.Test;

import static org.junit.jupiter.api.Assertions.*;

class NearbyCarCellsTest {
    private static GeoPoint at(String latitude) {
        return new GeoPoint(new BigDecimal(latitude), new BigDecimal("11.520000"));
    }

    @Test void noIdentityNoPositionHistoryAndOnlyOneMarkerPerCell() {
        List<Candidate> cars = List.of(
                new Candidate("far", at("3.915001"), null),
                new Candidate("no-position", null, null),
                new Candidate("self", at("3.870000"), null),
                new Candidate("full", at("3.873000"), null),
                new Candidate("a", at("3.883100"), null),
                new Candidate("b", at("3.877160"), null),
                new Candidate("c", at("3.876310"), at("3.897000")));
        var cells = PersistentRideService.nearbyCarCells("self", at("3.870000"), cars,
                c -> !c.driver().equals("full"));
        assertEquals(List.of(at("3.876000"), at("3.882000")), cells);
    }

    @Test void nearestTenCellsOnlyAndNoDataWhenNobodyIsEligible() {
        var cars = new ArrayList<Candidate>();
        for (int i = 12; i >= 1; i--) {
            cars.add(new Candidate("d" + i, at(BigDecimal.valueOf(3870000 + 3000L * i, 6).toPlainString()), null));
        }
        var cells = PersistentRideService.nearbyCarCells("me", at("3.870000"), cars, c -> true);
        assertEquals(10, cells.size());
        assertEquals(at("3.873000"), cells.getFirst());
        assertEquals(at("3.900000"), cells.getLast());
        assertTrue(PersistentRideService.nearbyCarCells("me", at("3.870000"), cars, c -> false).isEmpty());
    }
}
