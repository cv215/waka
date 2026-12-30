package com.waka.pricing;

import com.waka.pricing.domain.FareBand;
import com.waka.pricing.domain.FareCalculation;
import com.waka.pricing.domain.FareSchedule;
import com.waka.pricing.domain.PricingEngine;
import com.waka.pricing.domain.PricingException;
import java.math.BigDecimal;
import java.util.List;
import org.junit.jupiter.api.Test;
import static org.junit.jupiter.api.Assertions.*;

/**
 * Founder, 21 December 2026, after the shared seats rose 20 %: « reajuste encore que le prix du vip soit plus grand »,
 * then in the form « VIP + 10% » and « Moitié-moitié »: every VIP plus 10 % (rounded to 10 F), half of the rise to
 * Ouimoon, half to the driver; the shared seats unchanged to the franc.
 */
class VipPlusTenGridTest {
    private final PricingEngine engine = new PricingEngine();
    private final FareSchedule grid = PricingOracle.vipPlusTen();
    private final FareSchedule before = PricingOracle.sharedSeatsPlusTwenty();

    @Test void theFoundersExample() {
        var vip = engine.vip(grid, new BigDecimal("4500"), false, false);
        assertEquals(List.of("launch-v7", "B06", 1_050L, 173L, 877L),
                List.of(vip.fareVersion(), vip.band().id(), vip.priceXaf(), vip.commissionXaf(), vip.driverXaf()),
                "4.5 km: 1 050 F instead of 950 F; Ouimoon 173 F instead of 123 F, the driver 877 F instead of 827 F");
        var referred = engine.vip(grid, new BigDecimal("4500"), true, true);
        assertEquals(List.of(20L, 10L, 143L), List.of(referred.payerReferrerXaf(), referred.driverReferrerXaf(), referred.wakaBeforeCostsXaf()),
                "the table of the adopted rules: both referrers 20 F and 10 F, Ouimoon keeps 143 F before costs");
        var seat = engine.shared(grid, new BigDecimal("4500"), 1, false, false);
        assertEquals(List.of(380L, 71L, 309L), List.of(seat.priceXaf(), seat.commissionXaf(), seat.driverXaf()), "the seat stays 380 F");
        assertEquals(List.of(610L, 1_930L, 3_470L, 9_570L), List.of(
                engine.vip(grid, new BigDecimal("500"), false, false).priceXaf(),
                engine.vip(grid, new BigDecimal("10000"), false, false).priceXaf(),
                engine.vip(grid, new BigDecimal("20000"), false, false).priceXaf(),
                engine.vip(grid, new BigDecimal("60000"), false, false).priceXaf()));
    }

    @Test void everyVipRisesTenPercentAndNothingElseMoves() {
        assertEquals(before.bands().size(), grid.bands().size());
        for (int i = 0; i < grid.bands().size(); i++) {
            var now = grid.bands().get(i);
            var old = before.bands().get(i);
            assertEquals(List.of(old.id(), old.lowerMetres(), old.upperMetres(), old.upperInclusive(), old.unitPriceXaf(), old.baseUnitPriceXaf()),
                    List.of(now.id(), now.lowerMetres(), now.upperMetres(), now.upperInclusive(), now.unitPriceXaf(), now.baseUnitPriceXaf()), now.id());
            // 1.1 x V, to the nearest 10 F, half up: (11 V + 50) / 100, in tens.
            assertEquals((11 * old.vipPriceXaf() + 50) / 100 * 10, now.vipPriceXaf(), now.id());
            assertEquals(old.vipPriceXaf(), now.baseVipPriceXaf(), now.id() + ": the VIP base is the launch-v6 VIP");
        }
    }

    @Test void theSharedSeatsDoNotMoveByOneFranc() {
        for (int metres = 0; metres <= 60_000; metres += 100) {
            var distance = BigDecimal.valueOf(metres);
            for (int seats = 1; seats <= 5; seats++) {
                assertEquals(money(engine.shared(before, distance, seats, true, true)), money(engine.shared(grid, distance, seats, true, true)),
                        metres + " m, " + seats + " seats");
            }
        }
    }

    @Test void halfTheVipRiseToOuimoonHalfToTheDriver() {
        for (int metres = 0; metres <= 60_000; metres += 100) {
            var distance = BigDecimal.valueOf(metres);
            for (boolean payer : new boolean[] { false, true }) {
                for (boolean driver : new boolean[] { false, true }) {
                    var old = engine.vip(before, distance, payer, driver);
                    var now = engine.vip(grid, distance, payer, driver);
                    long rise = now.priceXaf() - old.priceXaf();
                    assertEquals(now.band().vipPriceXaf() - old.band().vipPriceXaf(), rise, metres + " m");
                    assertTrue(rise > 0, metres + " m: the VIP rises");
                    assertEquals(0, rise % 2, "a rise in tens of francs splits exactly");
                    assertEquals(old.commissionXaf() + rise / 2, now.commissionXaf(), metres + " m: Ouimoon");
                    assertEquals(old.driverXaf() + rise / 2, now.driverXaf(), metres + " m: the driver");
                    assertEquals(List.of(old.payerReferrerXaf(), old.driverReferrerXaf()), List.of(now.payerReferrerXaf(), now.driverReferrerXaf()),
                            "the referrers' VIP bonuses do not move");
                    PricingEngineTest.assertConservation(now);
                }
            }
        }
    }

    /** A VIP base is a rise only: positive, at most the VIP, with a written VIP, and an even rise that splits to the franc. */
    @Test void aBandRefusesAVipBaseThatIsNotAnEvenRise() {
        for (Integer[] bad : new Integer[][] {
                { 950, 1060 },   // the base above the VIP
                { 950, 0 },      // no base price
                { 950, -50 },    // a negative base
                { null, 950 },   // no written VIP
                { 1055, 950 },   // an odd rise of 105 F could not be split in two to the franc
        }) {
            var ex = assertThrows(PricingException.class,
                    () -> new FareBand("B06", 4400, 5300, false, 380, bad[0], 320, bad[1]), java.util.Arrays.toString(bad));
            assertEquals(PricingException.Code.INVALID_FARE_SCHEDULE, ex.code());
        }
        assertEquals(950, new FareBand("B06", 4400, 5300, false, 380, 1_050, 320, 950).vipBaseXaf());
        assertEquals(1_050, new FareBand("B06", 4400, 5300, false, 380, 1_050, 320, 1_050).vipBaseXaf(), "no rise");
        assertEquals(950, new FareBand("B06", 4400, 5300, false, 380, 950, 320).vipBaseXaf(), "older grids");
    }

    private static List<Long> money(FareCalculation c) {
        return List.of(c.priceXaf(), c.commissionXaf(), c.driverXaf(), c.payerReferrerXaf(), c.driverReferrerXaf(), c.wakaBeforeCostsXaf());
    }
}
