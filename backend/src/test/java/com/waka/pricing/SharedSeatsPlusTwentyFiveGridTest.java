package com.waka.pricing;

import com.waka.pricing.domain.FareCalculation;
import com.waka.pricing.domain.FareSchedule;
import com.waka.pricing.domain.PricingEngine;
import java.math.BigDecimal;
import java.util.List;
import org.junit.jupiter.api.Test;
import static org.junit.jupiter.api.Assertions.*;

/**
 * Founder, 25 December 2026: « il faut encore augmenter les prix du transport en commun […] le prix minimal devra monter à
 * 250 meme pour une courte distance », then « +25 % » in the form: every shared seat plus 25 % (rounded to 10 F), 250 F at
 * least, two seats never dearer than the whole car; half of the rise to the driver, half to Ouimoon; the VIP unchanged.
 */
class SharedSeatsPlusTwentyFiveGridTest {
    private final PricingEngine engine = new PricingEngine();
    private final FareSchedule grid = PricingOracle.sharedSeatsPlusTwentyFive();
    private final FareSchedule before = PricingOracle.vipPlusTen();

    @Test void theFoundersExamples() {
        assertEquals(List.of(250L, 250L, 480L, 760L, 1_300L, 2_460L), List.of(seat("500"), seat("1500"), seat("4500"), seat("8000"),
                seat("15000"), seat("30000")), "the prices he read in the form");
        var one = engine.shared(grid, new BigDecimal("4500"), 1, false, false);
        assertEquals(List.of("launch-v8", "B06", 480L, 121L, 359L),
                List.of(one.fareVersion(), one.band().id(), one.priceXaf(), one.commissionXaf(), one.driverXaf()),
                "4.5 km: 480 F instead of 380 F; the driver 359 F instead of 309 F, Ouimoon 121 F instead of 71 F");
        var referred = engine.shared(grid, new BigDecimal("4500"), 1, true, true);
        assertEquals(List.of(5L, 2L, 114L), List.of(referred.payerReferrerXaf(), referred.driverReferrerXaf(), referred.wakaBeforeCostsXaf()));
        var shortest = engine.shared(grid, BigDecimal.ZERO, 1, false, false);
        assertEquals(List.of(250L, 80L, 170L), List.of(shortest.priceXaf(), shortest.commissionXaf(), shortest.driverXaf()));
    }

    @Test void everySeatRisesTwentyFivePercentAndNothingElseMoves() {
        assertEquals(before.bands().size(), grid.bands().size());
        int cheapest = Integer.MAX_VALUE, last = 0;
        for (int i = 0; i < grid.bands().size(); i++) {
            var now = grid.bands().get(i);
            var old = before.bands().get(i);
            assertEquals(List.of(old.id(), old.lowerMetres(), old.upperMetres(), old.upperInclusive(), old.vipPriceXaf(), old.baseUnitPriceXaf(),
                    old.baseVipPriceXaf()), List.of(now.id(), now.lowerMetres(), now.upperMetres(), now.upperInclusive(), now.vipPriceXaf(),
                    now.baseUnitPriceXaf(), now.baseVipPriceXaf()), now.id());
            // 1.25 x p to the nearest 10 F, half up; 250 F at least; half of the VIP at most, in tens.
            int risen = (125 * old.unitPriceXaf() + 500) / 1000 * 10;
            assertEquals(Math.min(Math.max(250, risen), old.vipPriceXaf() / 20 * 10), now.unitPriceXaf(), now.id());
            assertTrue(now.unitPriceXaf() > old.unitPriceXaf(), now.id() + ": every seat rises");
            assertTrue(now.unitPriceXaf() >= last, now.id() + ": never cheaper further");
            last = now.unitPriceXaf();
            cheapest = Math.min(cheapest, now.unitPriceXaf());
        }
        assertEquals(250, cheapest);
    }

    /** Two people never pay more by the seat than for the whole car; from three, the app advises the whole car everywhere. */
    @Test void twoSeatsNeverCostMoreThanTheWholeCar() {
        for (int metres = 0; metres <= 60_000; metres += 100) {
            var distance = BigDecimal.valueOf(metres);
            long car = engine.vip(grid, distance, false, false).priceXaf();
            assertTrue(engine.shared(grid, distance, 2, false, false).priceXaf() <= car, metres + " m");
            assertTrue(engine.shared(grid, distance, 3, false, false).priceXaf() > car, metres + " m");
        }
    }

    @Test void halfTheRiseToOuimoonHalfToTheDriverAndTheVipDoesNotMove() {
        for (int metres = 0; metres <= 60_000; metres += 100) {
            var distance = BigDecimal.valueOf(metres);
            for (boolean payer : new boolean[] { false, true }) {
                for (boolean driver : new boolean[] { false, true }) {
                    assertEquals(money(engine.vip(before, distance, payer, driver)), money(engine.vip(grid, distance, payer, driver)), metres + " m");
                    for (int seats = 1; seats <= 4; seats++) {
                        var old = engine.shared(before, distance, seats, payer, driver);
                        var now = engine.shared(grid, distance, seats, payer, driver);
                        long rise = now.priceXaf() - old.priceXaf();
                        assertTrue(rise > 0 && rise % 2 == 0, metres + " m, " + seats + " seats");
                        assertEquals(old.commissionXaf() + rise / 2, now.commissionXaf(), metres + " m, " + seats + " seats: Ouimoon");
                        assertEquals(old.driverXaf() + rise / 2, now.driverXaf(), metres + " m, " + seats + " seats: the driver");
                        assertEquals(List.of(old.payerReferrerXaf(), old.driverReferrerXaf()), List.of(now.payerReferrerXaf(), now.driverReferrerXaf()));
                        PricingEngineTest.assertConservation(now);
                    }
                }
            }
        }
    }

    private long seat(String metres) { return engine.shared(grid, new BigDecimal(metres), 1, false, false).priceXaf(); }
    private static List<Long> money(FareCalculation c) {
        return List.of(c.priceXaf(), c.commissionXaf(), c.driverXaf(), c.payerReferrerXaf(), c.driverReferrerXaf(), c.wakaBeforeCostsXaf());
    }
}
