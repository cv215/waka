package com.waka.pricing;

import com.waka.pricing.domain.FareSchedule;
import com.waka.pricing.domain.PricingEngine;
import com.waka.pricing.domain.PricingException;
import java.math.BigDecimal;
import java.util.List;
import org.junit.jupiter.api.Test;
import static org.junit.jupiter.api.Assertions.*;

/**
 * Founder, 19 December 2026: « tant qu'on reste dans la ville le transport d'un point à un autre reste possible même si ça
 * dépasse la limite de distance fixée », then « La grille continue »: +60 F a seat and +150 F the car every 1 100 m beyond
 * 30 km, up to 60 km of road.
 */
class CityBeyondThirtyKmGridTest {
    private final PricingEngine engine = new PricingEngine();
    private final FareSchedule grid = PricingOracle.cityBeyondThirtyKm();

    @Test void theFoundersExamplesAndTheEdges() {
        assertPrices(30_000, "B30", 1640, 4500, "up to 30 km, launch-v4 as it was");
        assertPrices(30_001, "B31", 1700, 4650, "the first metre beyond");
        assertPrices(35_000, "B35", 1940, 5250, "the founder's example: 35 km");
        assertPrices(45_000, "B44", 2480, 6600, "the founder's example: 45 km");
        assertPrices(60_000, "B58", 3320, 8700, "60 km, the last metre");
        assertThrows(PricingException.class, () -> engine.shared(grid, new BigDecimal("60000.5"), 1, false, false));
        assertEquals(60_000, grid.lastMetre());
        var before = PricingOracle.vipCloseToYango();
        for (int metres = 0; metres <= 30_000; metres += 100) {
            var distance = BigDecimal.valueOf(metres);
            var old = engine.shared(before, distance, 3, true, true);
            var now = engine.shared(grid, distance, 3, true, true);
            assertEquals(List.of(old.band().id(), old.priceXaf(), old.commissionXaf(), old.driverXaf(), old.payerReferrerXaf()),
                    List.of(now.band().id(), now.priceXaf(), now.commissionXaf(), now.driverXaf(), now.payerReferrerXaf()), metres + " m, three seats");
            var oldCar = engine.vip(before, distance, true, true);
            var car = engine.vip(grid, distance, true, true);
            assertEquals(List.of(oldCar.priceXaf(), oldCar.commissionXaf(), oldCar.driverXaf()), List.of(car.priceXaf(), car.commissionXaf(), car.driverXaf()), metres + " m, VIP");
        }
    }

    @Test void everyBandBeyondThirtyKmFollowsTheRuleAndNeverLosesMoney() {
        var bands = grid.bands();
        for (int i = 30; i < bands.size(); i++) {
            var band = bands.get(i);
            assertEquals(1640 + (i - 29) * 60, band.unitPriceXaf(), band.id());
            assertEquals(4500 + (i - 29) * 150, band.vipPriceXaf(), band.id());
            int upper = band.upperInclusive() ? band.upperMetres() : band.upperMetres() - 1;
            for (int metres : new int[] { band.lowerMetres(), upper }) {
                var distance = BigDecimal.valueOf(metres);
                for (int seats = 1; seats <= 5; seats++) {
                    var shared = engine.shared(grid, distance, seats, true, true);
                    PricingEngineTest.assertConservation(shared);
                    long kept = shared.wakaBeforeCostsXaf() - (shared.priceXaf() * 35 + 999) / 1000 - 9;
                    assertTrue(kept > 7L * seats, band.id() + " " + seats + " seats: " + kept);
                }
                var car = engine.vip(grid, distance, true, true);
                PricingEngineTest.assertConservation(car);
                assertTrue(car.wakaBeforeCostsXaf() - (car.priceXaf() * 35 + 999) / 1000 - 9 > car.payerReferrerXaf() + car.driverReferrerXaf(), band.id());
                assertTrue(10L * band.vipPriceXaf() <= 38L * band.unitPriceXaf(), band.id() + " 3.8 seats at most");
                assertTrue(car.driverXaf() * 1000 - 132L * metres > -5_000, band.id() + " the driver's fuel and wear are covered");
            }
        }
    }

    private void assertPrices(int metres, String band, long seat, long vip, String why) {
        var one = engine.shared(grid, BigDecimal.valueOf(metres), 1, false, false);
        assertEquals(band, one.band().id(), why);
        assertEquals(seat, one.priceXaf(), why);
        assertEquals(vip, engine.vip(grid, BigDecimal.valueOf(metres), false, false).priceXaf(), why);
        assertEquals("launch-v5", one.fareVersion());
    }
}
