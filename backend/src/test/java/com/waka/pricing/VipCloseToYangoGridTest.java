package com.waka.pricing;

import com.waka.pricing.domain.FareSchedule;
import com.waka.pricing.domain.PricingEngine;
import com.waka.pricing.domain.PricingException;
import java.math.BigDecimal;
import java.util.List;
import org.junit.jupiter.api.Test;
import org.junit.jupiter.params.ParameterizedTest;
import org.junit.jupiter.params.provider.CsvFileSource;
import static org.junit.jupiter.api.Assertions.*;

/** R03/R04, decision du fondateur du 16 decembre 2026 : VIP a Yango plus 100 F, 300 F au plus, 3,8 places au plus. */
class VipCloseToYangoGridTest {
    private final PricingEngine engine = new PricingEngine();
    private final FareSchedule grid = PricingOracle.vipCloseToYango();

    @ParameterizedTest(name = "{0}")
    @CsvFileSource(resources = "/pricing/10_grille_vip_proche_yango.csv", numLinesToSkip = 1)
    void everyBandGivesTheAdoptedPricesAndNeverLosesMoney(String band, int lower, int upper, boolean inclusive,
            int seat, long c1, long vip, long vipCommission) {
        for (int metres : new int[] { lower, inclusive ? upper : upper - 1 }) {
            var distance = BigDecimal.valueOf(metres);
            var one = engine.shared(grid, distance, 1, true, true);
            assertEquals(band, one.band().id());
            assertEquals(seat, one.priceXaf());
            assertEquals(c1, one.commissionXaf());
            for (int seats = 1; seats <= 5; seats++) {
                var shared = engine.shared(grid, distance, seats, true, true);
                assertEquals(5L * seats, shared.payerReferrerXaf());
                assertEquals(2L * seats, shared.driverReferrerXaf());
                assertEquals(0, engine.shared(grid, distance, seats, false, true).payerReferrerXaf());
                assertEquals(0, engine.shared(grid, distance, seats, true, false).driverReferrerXaf());
                PricingEngineTest.assertConservation(shared);
                // Founder, 16 December 2026: after SasPay and the maps (about 9 F), Ouimoon earns more than both referrers.
                long kept = shared.wakaBeforeCostsXaf() - (shared.priceXaf() * 35 + 999) / 1000 - 9;
                assertTrue(kept > 7L * seats, band + " " + seats + " seats: " + kept);
            }
            var car = engine.vip(grid, distance, true, true);
            assertEquals(vip, car.priceXaf(), band + " VIP price, as written in the grid");
            assertEquals(vipCommission, car.commissionXaf(), band + " VIP commission");
            assertEquals(20, car.payerReferrerXaf());
            assertEquals(10, car.driverReferrerXaf());
            PricingEngineTest.assertConservation(one);
            PricingEngineTest.assertConservation(car);
            for (var fare : List.of(one, car)) {
                long provider = (fare.priceXaf() * 35 + 999) / 1000;
                assertTrue(fare.wakaBeforeCostsXaf() - provider - 9 > fare.payerReferrerXaf() + fare.driverReferrerXaf(),
                        band + " " + fare.mode());
            }
            assertEquals(0, vip % 50, band);
            assertTrue(10 * vip <= 38L * seat, band + " 3.8 seats at most");
            // Yango Eco as read on 15 December 2026, cheaper of the two towns, rounded up to 50 F.
            long above = vip - yango(metres);
            assertTrue(above >= -50 && above <= 300, band + " " + above + " F above Yango");
            // Fuel, upkeep and wear of the car (132 F a kilometre, audit of 11 December) are covered, to 5 F.
            assertTrue(car.driverXaf() * 1000 - 132L * metres > -5_000, band + " driver");
        }
    }

    private static long yango(int metres) {
        double km = metres / 1000.0, minutes = km * (metres < 10_300 ? 2.4 : 2.0);
        double yaounde = 450 + Math.max(0, km - 1.3) * 88 + Math.max(0, minutes - 4) * 25;
        double douala = 430 + Math.max(0, km - 1.8) * 90 + Math.max(0, minutes - 5) * 25;
        return 50 * (long) Math.ceil((Math.min(yaounde, douala) - 1e-6) / 50);
    }

    @Test void seatBonusesOutsideTheAdoptedRangeAreRefused() {
        for (int[] pair : new int[][] { { -1, 2 }, { 11, 2 }, { 5, -1 }, { 5, 6 } }) {
            assertThrows(PricingException.class, () -> new FareSchedule("launch-v4", "XAF", grid.bands(), 2, pair[0], pair[1]));
        }
        var old = engine.shared(PricingOracle.belowYangoSchedule(), new BigDecimal("4500"), 3, true, true);
        assertEquals(30, old.payerReferrerXaf(), "a ride of the grid before keeps its bonuses");
        assertEquals(15, old.driverReferrerXaf());
    }

    /** Only the VIP price changes: same bands, same seats as the grid it replaces, and a dearer car everywhere. */
    @Test void theSeatsOfTheGridBeforeAreKept() {
        var before = PricingOracle.belowYangoSchedule();
        assertEquals(before.bands().size(), grid.bands().size());
        for (int i = 0; i < grid.bands().size(); i++) {
            var old = before.bands().get(i);
            var now = grid.bands().get(i);
            assertEquals(old.id(), now.id());
            assertEquals(old.lowerMetres(), now.lowerMetres());
            assertEquals(old.upperMetres(), now.upperMetres());
            assertEquals(old.upperInclusive(), now.upperInclusive());
            assertEquals(old.unitPriceXaf(), now.unitPriceXaf());
            assertTrue(now.vipPriceXaf() > old.vipPriceXaf(), now.id());
        }
    }

    @Test void theFoundersTripOfFourAndAHalfKilometres() {
        var car = engine.vip(grid, new BigDecimal("4500"), false, false);
        assertEquals(950, car.priceXaf());
        assertEquals(827, car.driverXaf());
        assertEquals("launch-v4", car.fareVersion());
    }
}
