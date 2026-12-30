package com.waka.pricing;

import com.waka.pricing.domain.FareBand;
import com.waka.pricing.domain.FareSchedule;
import com.waka.pricing.domain.PricingEngine;
import com.waka.pricing.domain.PricingException;
import java.math.BigDecimal;
import java.util.ArrayList;
import java.util.List;
import org.junit.jupiter.api.Test;
import org.junit.jupiter.params.ParameterizedTest;
import org.junit.jupiter.params.provider.CsvFileSource;
import static org.junit.jupiter.api.Assertions.*;

/** R04, grille validee par le fondateur le 6 decembre 2026 : jusqu'a 30 000 m, recalculee par les formules R03. */
class CityGridThirtyKmTest {
    private final PricingEngine engine = new PricingEngine();
    private final FareSchedule grid = PricingOracle.thirtyKmSchedule();

    /** Each figure of the founder's table is recomputed by the engine, at both ends of its band. */
    @ParameterizedTest(name = "{0}")
    @CsvFileSource(resources = "/pricing/08_grille_30km_fondateur.csv", numLinesToSkip = 1)
    void everyFigureOfTheFoundersTableIsWhatTheFormulasGive(String band, int lower, int upper, boolean inclusive,
            int seat, long c1, long vip, long vipCommission) {
        int lastInside = inclusive ? upper : upper - 1;
        for (int metres : new int[] { lower, lastInside }) {
            var one = engine.shared(grid, BigDecimal.valueOf(metres), 1, true, true);
            assertEquals(band, one.band().id(), band + " at " + metres);
            assertEquals(seat, one.priceXaf(), band + " seat price");
            assertEquals(c1, one.commissionXaf(), band + " commission of one seat");
            var vipFare = engine.vip(grid, BigDecimal.valueOf(metres), true, true);
            assertEquals(vip, vipFare.priceXaf(), band + " VIP price");
            assertEquals(vipCommission, vipFare.commissionXaf(), band + " VIP commission");
            assertEquals(100, vipFare.payerReferrerXaf());
            assertEquals(50, vipFare.driverReferrerXaf());
            PricingEngineTest.assertConservation(one);
            PricingEngineTest.assertConservation(vipFare);
            for (int seats = 2; seats <= 5; seats++) {
                PricingEngineTest.assertConservation(engine.shared(grid, BigDecimal.valueOf(metres), seats, true, false));
            }
        }
    }

    @Test void aRideOfTwentyFiveKilometresIsPricedAsTheTableSays() {
        var seat = engine.shared(grid, new BigDecimal("25000"), 1, false, false);
        assertEquals("B26", seat.band().id());
        assertEquals(1655, seat.priceXaf());
        assertEquals(130, seat.commissionXaf());
        assertEquals(4965, engine.shared(grid, new BigDecimal("25000"), 3, false, false).priceXaf());
        var vip = engine.vip(grid, new BigDecimal("25000"), false, false);
        assertEquals(20688, vip.priceXaf(), "25 x 1655 / 2 = 20 687.5, rounded once at the end");
        assertEquals(1629, vip.commissionXaf());
        assertEquals("launch-v2", vip.fareVersion());
    }

    @Test void thirtyThousandMetresIsTheLastDistanceAndOneMoreIsRefused() {
        assertEquals(30_000, grid.lastMetre());
        assertEquals(1915, engine.shared(grid, new BigDecimal("30000"), 1, false, false).priceXaf());
        assertEquals("B30", engine.shared(grid, new BigDecimal("30000.49"), 1, false, false).band().id());
        for (String refused : List.of("30000.5", "30001", "1000000000000000000000")) {
            assertEquals(PricingException.Code.DISTANCE_OUT_OF_RANGE, assertThrows(PricingException.class,
                    () -> engine.shared(grid, new BigDecimal(refused), 1, false, false)).code(), refused);
            assertEquals(PricingException.Code.DISTANCE_OUT_OF_RANGE, assertThrows(PricingException.class,
                    () -> engine.vip(grid, new BigDecimal(refused), false, false)).code(), refused);
        }
        assertEquals(PricingException.Code.DISTANCE_OUT_OF_RANGE,
                assertThrows(PricingException.class, () -> grid.bandAt(30_001)).code());
    }

    /** 17 900 m was the last metre of launch-v1 (1 200 F); in launch-v2 it opens the new band (1 265 F). */
    @Test void seventeenNineHundredOpensTheNewBandWhileTheOldGridIsUnchanged() {
        assertEquals("B20", engine.shared(grid, new BigDecimal("17900"), 1, false, false).band().id());
        assertEquals("B19", engine.shared(grid, new BigDecimal("17899"), 1, false, false).band().id());
        var old = PricingOracle.schedule();
        assertEquals(17_900, old.lastMetre());
        assertEquals(1200, engine.shared(old, new BigDecimal("17900"), 1, false, false).priceXaf());
        assertEquals(PricingException.Code.DISTANCE_OUT_OF_RANGE, assertThrows(PricingException.class,
                () -> engine.shared(old, new BigDecimal("17900.5"), 1, false, false)).code(), "an old quote keeps its own limit");
    }

    /** Only the two adopted ends are accepted: a grid cannot stop elsewhere nor go past 30 000 m. */
    @Test void aGridEndsOnlyAtAnAdoptedLastMetre() {
        var bands = new ArrayList<>(grid.bands());
        bands.set(bands.size() - 1, new FareBand("B30", 28_900, 30_001, true, 1915));
        assertInvalid(bands);
        bands.set(bands.size() - 1, new FareBand("B30", 28_900, 29_999, true, 1915));
        assertInvalid(bands);
        bands.set(bands.size() - 1, new FareBand("B30", 28_900, 30_000, false, 1915));
        assertInvalid(bands);
        assertInvalid(List.of(new FareBand("B01", 0, 25_000, true, 150)));
        assertEquals(30_000, new FareSchedule("launch-v2", "XAF", List.of(new FareBand("B01", 0, 30_000, true, 150))).lastMetre());
    }

    private static void assertInvalid(List<FareBand> bands) {
        assertEquals(PricingException.Code.INVALID_FARE_SCHEDULE,
                assertThrows(PricingException.class, () -> new FareSchedule("launch-v2", "XAF", bands)).code());
    }
}
