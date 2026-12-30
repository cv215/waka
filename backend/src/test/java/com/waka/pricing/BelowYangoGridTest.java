package com.waka.pricing;

import com.waka.pricing.domain.FareBand;
import com.waka.pricing.domain.FareSchedule;
import com.waka.pricing.domain.PricingEngine;
import com.waka.pricing.domain.PricingException;
import java.math.BigDecimal;
import java.util.List;
import org.junit.jupiter.api.Test;
import org.junit.jupiter.params.ParameterizedTest;
import org.junit.jupiter.params.provider.CsvFileSource;
import static org.junit.jupiter.api.Assertions.*;

/** R03/R04, decision du fondateur du 15 decembre 2026 : partage plus bas, VIP sous Yango Eco, bonus VIP 20/10 F. */
class BelowYangoGridTest {
    private final PricingEngine engine = new PricingEngine();
    private final FareSchedule grid = PricingOracle.belowYangoSchedule();

    @ParameterizedTest(name = "{0}")
    @CsvFileSource(resources = "/pricing/09_grille_sous_yango.csv", numLinesToSkip = 1)
    void everyBandGivesTheAdoptedPricesAndNeverLosesMoney(String band, int lower, int upper, boolean inclusive,
            int seat, long c1, long vip, long vipCommission) {
        for (int metres : new int[] { lower, inclusive ? upper : upper - 1 }) {
            var distance = BigDecimal.valueOf(metres);
            var one = engine.shared(grid, distance, 1, true, true);
            assertEquals(band, one.band().id());
            assertEquals(seat, one.priceXaf());
            assertEquals(c1, one.commissionXaf());
            var car = engine.vip(grid, distance, true, true);
            assertEquals(vip, car.priceXaf(), band + " VIP price, as written in the grid");
            assertEquals(vipCommission, car.commissionXaf(), band + " VIP commission");
            assertEquals(20, car.payerReferrerXaf());
            assertEquals(10, car.driverReferrerXaf());
            PricingEngineTest.assertConservation(one);
            PricingEngineTest.assertConservation(car);
            // What is left after both bonuses and the 3.5 % of the payment provider (rounded up) stays positive.
            for (var fare : List.of(one, car)) {
                long provider = (fare.priceXaf() * 35 + 999) / 1000;
                assertTrue(fare.wakaBeforeCostsXaf() - provider > 0, band + " " + fare.mode());
            }
            // Adopted rule: 3.5 seats at most.
            assertTrue(2 * vip <= 7L * seat, band);
        }
    }

    /**
     * Yango Eco, official maximum rates read on 15 December 2026 (yango.com/yaounde/tariff, yango.com/douala/tariff),
     * rounded up to 50 F like Yango. The VIP is at least 50 F below in both cities at each metre of the grid, at 25 km/h
     * up to 10.3 km (end of band B12) and 30 km/h beyond (surge, which only raises Yango's price, left out).
     */
    @Test void theWholeCarIsAlwaysAtLeastFiftyFrancsBelowYangoEco() {
        for (int metres = 0; metres <= 30_000; metres += 10) {
            double km = metres / 1000.0, minutes = km * (metres < 10_300 ? 2.4 : 2.0);
            long yaounde = upToFifty(450 + Math.max(0, km - 1.3) * 88 + Math.max(0, minutes - 4) * 25);
            long douala = upToFifty(430 + Math.max(0, km - 1.8) * 90 + Math.max(0, minutes - 5) * 25);
            long vip = engine.vip(grid, BigDecimal.valueOf(metres), false, false).priceXaf();
            assertTrue(vip <= Math.min(yaounde, douala) - 50, metres + " m: " + vip + " / " + yaounde + " / " + douala);
        }
    }

    private static long upToFifty(double francs) { return (long) Math.ceil((francs - 1e-6) / 50) * 50; }

    @Test void theFoundersTripOfFourAndAHalfKilometres() {
        var seat = engine.shared(grid, new BigDecimal("4500"), 1, false, false);
        assertEquals(320, seat.priceXaf());
        assertEquals(279, seat.driverXaf());
        var car = engine.vip(grid, new BigDecimal("4500"), false, false);
        assertEquals(800, car.priceXaf());
        assertEquals(697, car.driverXaf());
        assertEquals("launch-v3", car.fareVersion());
    }

    /** No seat costs more than in launch-v2; the first band alone keeps its price. */
    @Test void everySeatIsCheaperThanBeforeExceptTheFirstBand() {
        var before = PricingOracle.thirtyKmSchedule();
        assertEquals(before.bands().size(), grid.bands().size());
        for (int i = 0; i < grid.bands().size(); i++) {
            var old = before.bands().get(i);
            var now = grid.bands().get(i);
            assertEquals(old.lowerMetres(), now.lowerMetres());
            assertEquals(old.upperMetres(), now.upperMetres());
            if (i == 0) assertEquals(old.unitPriceXaf(), now.unitPriceXaf());
            else assertTrue(now.unitPriceXaf() < old.unitPriceXaf(), now.id());
        }
    }

    /** A ride ordered on an older grid keeps 12.5 seats and its 100/50 F bonuses to the end. */
    @Test void olderGridsKeepTheirOwnVipRule() {
        var old = engine.vip(PricingOracle.thirtyKmSchedule(), new BigDecimal("4500"), true, true);
        assertEquals(5375, old.priceXaf());
        assertEquals(608, old.commissionXaf());
        assertEquals(100, old.payerReferrerXaf());
        assertEquals(50, old.driverReferrerXaf());
    }

    @Test void aGridNeverMixesTheTwoVipRulesNorSellsTheCarBelowOneSeat() {
        assertInvalid(() -> new FareSchedule("launch-v3", "XAF", List.of(new FareBand("B01", 0, 1000, false, 150, 400),
                new FareBand("B02", 1000, 30_000, true, 170)), 2));
        assertInvalid(() -> new FareBand("B01", 0, 1000, false, 150, 149));
        assertInvalid(() -> new FareBand("B01", 0, 1000, false, 150, -400));
        assertInvalid(() -> new FareSchedule("launch-v3", "XAF", grid.bands(), -1));
        assertInvalid(() -> new FareSchedule("launch-v3", "XAF", grid.bands(), 11));
    }

    private static void assertInvalid(org.junit.jupiter.api.function.Executable wrong) {
        assertEquals(PricingException.Code.INVALID_FARE_SCHEDULE, assertThrows(PricingException.class, wrong).code());
    }
}
