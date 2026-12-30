package com.waka.pricing;

import com.waka.pricing.domain.FareCalculation;
import com.waka.pricing.domain.FareSchedule;
import com.waka.pricing.domain.PricingEngine;
import com.waka.pricing.domain.PricingException;
import java.math.BigDecimal;
import java.util.List;
import org.junit.jupiter.api.Test;
import static org.junit.jupiter.api.Assertions.*;

/**
 * Founder, 21 December 2026: « augmenter légèrement les prix des places partagé sans touché aux vip », then in the form
 * « 20% » and « Moitié-moitié »: every shared seat plus 20 % (rounded to 10 F), half of the rise to Ouimoon, half to the
 * driver; the VIP, its commission and the driver's VIP share unchanged to the franc.
 */
class SharedSeatsPlusTwentyGridTest {
    private final PricingEngine engine = new PricingEngine();
    private final FareSchedule grid = PricingOracle.sharedSeatsPlusTwenty();
    private final FareSchedule before = PricingOracle.cityBeyondThirtyKm();

    @Test void theFoundersExample() {
        var seat = engine.shared(grid, new BigDecimal("4500"), 1, false, false);
        assertEquals(List.of("launch-v6", "B06", 380L, 71L, 309L),
                List.of(seat.fareVersion(), seat.band().id(), seat.priceXaf(), seat.commissionXaf(), seat.driverXaf()),
                "4.5 km: 380 F instead of 320 F; Ouimoon 71 F instead of 41 F, the driver 309 F instead of 279 F");
        assertEquals(950L, engine.vip(grid, new BigDecimal("4500"), false, false).priceXaf(), "the VIP stays 950 F");
        assertEquals(List.of(180L, 820L, 1330L, 2330L, 3980L), List.of(
                engine.shared(grid, new BigDecimal("500"), 1, false, false).priceXaf(),
                engine.shared(grid, new BigDecimal("12000"), 1, false, false).priceXaf(),
                engine.shared(grid, new BigDecimal("20000"), 1, false, false).priceXaf(),
                engine.shared(grid, new BigDecimal("35000"), 1, false, false).priceXaf(),
                engine.shared(grid, new BigDecimal("60000"), 1, false, false).priceXaf()));
        assertThrows(PricingException.class, () -> engine.shared(grid, new BigDecimal("60000.5"), 1, false, false));
    }

    @Test void everySeatRisesTwentyPercentAndTheBandsStayTheSame() {
        assertEquals(before.bands().size(), grid.bands().size());
        for (int i = 0; i < grid.bands().size(); i++) {
            var now = grid.bands().get(i);
            var old = before.bands().get(i);
            assertEquals(List.of(old.id(), old.lowerMetres(), old.upperMetres(), old.upperInclusive(), old.vipPriceXaf()),
                    List.of(now.id(), now.lowerMetres(), now.upperMetres(), now.upperInclusive(), now.vipPriceXaf()), now.id());
            // 1.2 x p, to the nearest 10 F, half up: (12 p + 50) / 100, in tens.
            assertEquals((12 * old.unitPriceXaf() + 50) / 100 * 10, now.unitPriceXaf(), now.id());
            assertEquals(old.unitPriceXaf(), now.baseUnitPriceXaf(), now.id() + ": the base is the launch-v5 seat");
        }
    }

    @Test void theVipDoesNotMoveByOneFranc() {
        for (int metres = 0; metres <= 60_000; metres += 100) {
            var distance = BigDecimal.valueOf(metres);
            for (boolean payer : new boolean[] { false, true }) {
                for (boolean driver : new boolean[] { false, true }) {
                    var old = engine.vip(before, distance, payer, driver);
                    var now = engine.vip(grid, distance, payer, driver);
                    assertEquals(money(old), money(now), metres + " m, VIP");
                }
            }
        }
    }

    @Test void halfTheRiseToOuimoonHalfToTheDriver() {
        for (int metres = 0; metres <= 60_000; metres += 100) {
            var distance = BigDecimal.valueOf(metres);
            for (int seats = 1; seats <= 5; seats++) {
                var old = engine.shared(before, distance, seats, true, true);
                var now = engine.shared(grid, distance, seats, true, true);
                long rise = now.priceXaf() - old.priceXaf();
                assertEquals((long) seats * (now.band().unitPriceXaf() - old.band().unitPriceXaf()), rise, metres + " m");
                assertEquals(0, rise % 2, "a rise in tens of francs splits exactly");
                assertEquals(old.commissionXaf() + rise / 2, now.commissionXaf(), metres + " m, " + seats + " seats: Ouimoon");
                assertEquals(old.driverXaf() + rise / 2, now.driverXaf(), metres + " m, " + seats + " seats: the driver");
                assertEquals(List.of(old.payerReferrerXaf(), old.driverReferrerXaf()), List.of(now.payerReferrerXaf(), now.driverReferrerXaf()),
                        "the referrers' 5 F and 2 F a seat do not move");
                PricingEngineTest.assertConservation(now);
                // After SasPay's 3.5 % and the referrers, Ouimoon keeps more than before on every seat.
                long kept = now.wakaBeforeCostsXaf() - (now.priceXaf() * 35 + 999) / 1000;
                long keptBefore = old.wakaBeforeCostsXaf() - (old.priceXaf() * 35 + 999) / 1000;
                assertTrue(kept > keptBefore, metres + " m, " + seats + " seats: " + kept + " > " + keptBefore);
            }
        }
    }

    /** A base is a rise only: positive, at most the seat, with a written VIP, and an even rise that splits to the franc. */
    @Test void aBandRefusesABaseThatIsNotAnEvenRise() {
        for (Integer[] bad : new Integer[][] {
                { 380, 950, 390 },   // the base above the seat
                { 380, 950, 0 },     // no base price
                { 380, 950, -10 },   // a negative base
                { 380, null, 320 },  // no written VIP: the old 25/2 rule would follow the seat
                { 385, 950, 320 },   // an odd rise of 65 F could not be split in two to the franc
        }) {
            var ex = assertThrows(PricingException.class,
                    () -> new com.waka.pricing.domain.FareBand("B06", 4400, 5300, false, bad[0], bad[1], bad[2]), java.util.Arrays.toString(bad));
            assertEquals(PricingException.Code.INVALID_FARE_SCHEDULE, ex.code());
        }
        assertEquals(320, new com.waka.pricing.domain.FareBand("B06", 4400, 5300, false, 380, 950, 320).commissionBaseXaf());
        assertEquals(380, new com.waka.pricing.domain.FareBand("B06", 4400, 5300, false, 380, 950, 380).commissionBaseXaf(), "no rise");
        assertEquals(380, new com.waka.pricing.domain.FareBand("B06", 4400, 5300, false, 380, 950).commissionBaseXaf(), "older grids");
    }

    private static List<Long> money(FareCalculation c) {
        return List.of(c.priceXaf(), c.commissionXaf(), c.driverXaf(), c.payerReferrerXaf(), c.driverReferrerXaf(), c.wakaBeforeCostsXaf());
    }
}
