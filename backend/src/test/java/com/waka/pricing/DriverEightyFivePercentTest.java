package com.waka.pricing;

import com.waka.pricing.domain.FareBand;
import com.waka.pricing.domain.FareCalculation;
import com.waka.pricing.domain.FareSchedule;
import com.waka.pricing.domain.PricingEngine;
import com.waka.pricing.domain.PricingException;
import java.math.BigDecimal;
import java.math.RoundingMode;
import java.util.ArrayList;
import java.util.List;
import org.junit.jupiter.api.Test;
import static org.junit.jupiter.api.Assertions.*;

/**
 * Founder, 25 December 2026: « modifie les parts aussi le chauffeur doit prendre plus de pourcentage encore », then on the 26th
 * « 420 F et 85 % » at 3 km and « 1 000 F au minimum » for the VIP: every seat and VIP plus 20 %, Ouimoon keeps 15 % of the price,
 * and every driver earns more than before at any distance.
 */
class DriverEightyFivePercentTest {
    private final PricingEngine engine = new PricingEngine();
    private final FareSchedule grid = PricingOracle.driverEightyFivePercent();
    private final FareSchedule before = PricingOracle.sharedSeatsPlusTwentyFive();

    @Test void theFoundersExamples() {
        assertEquals(List.of(420L, 63L, 357L), parts(engine.shared(grid, new BigDecimal("3000"), 1, false, false)), "« 3 kilomètres »");
        assertEquals(List.of(1_000L, 150L, 850L), parts(engine.vip(grid, new BigDecimal("3000"), false, false)), "« le VIP à 1000 francs »");
        assertEquals(List.of(580L, 87L, 493L), parts(engine.shared(grid, new BigDecimal("4500"), 1, false, false)), "a seat at 4.5 km");
        assertEquals(List.of(300L, 45L, 255L), parts(engine.shared(grid, new BigDecimal("500"), 1, false, false)), "the shortest seat");
        assertEquals(List.of(1_260L, 189L, 1_071L), parts(engine.vip(grid, new BigDecimal("4500"), false, false)), "a VIP at 4.5 km");
        assertEquals(List.of(1_000L, 150L, 850L), parts(engine.vip(grid, new BigDecimal("500"), false, false)), "the shortest VIP");
        assertEquals(List.of(2_320L, 348L, 1_972L), parts(engine.shared(grid, new BigDecimal("4500"), 4, false, false)), "four seats");
        assertEquals(List.of(11_480L, 1_722L, 9_758L), parts(engine.vip(grid, new BigDecimal("60000"), false, false)), "the longest VIP");
        var referred = engine.shared(grid, new BigDecimal("4500"), 1, true, true);
        assertEquals(List.of(5L, 2L, 80L), List.of(referred.payerReferrerXaf(), referred.driverReferrerXaf(), referred.wakaBeforeCostsXaf()),
                "the bonuses do not move, they come out of Ouimoon's part");
    }

    /** Plus 20 % to the nearest 10 F everywhere; the VIP 1 000 F at least, and never less than two seats. */
    @Test void everySeatAndEveryVipRiseTwentyPercent() {
        assertEquals(58, grid.bands().size());
        for (int i = 0; i < grid.bands().size(); i++) {
            var now = grid.bands().get(i);
            var old = before.bands().get(i);
            assertEquals(List.of(old.id(), old.lowerMetres(), old.upperMetres(), old.upperInclusive(), old.baseUnitPriceXaf(), old.baseVipPriceXaf()),
                    List.of(now.id(), now.lowerMetres(), now.upperMetres(), now.upperInclusive(), now.baseUnitPriceXaf(), now.baseVipPriceXaf()), now.id());
            assertEquals((120 * old.unitPriceXaf() + 500) / 1000 * 10, now.unitPriceXaf(), now.id() + ": a seat");
            int car = (120 * old.vipPriceXaf() + 500) / 1000 * 10;
            assertEquals(Math.max(Math.max(1_000, car), 2 * now.unitPriceXaf()), now.vipPriceXaf(), now.id() + ": the whole car");
            if (i > 0) {
                assertTrue(now.unitPriceXaf() >= grid.bands().get(i - 1).unitPriceXaf(), now.id() + ": never cheaper further");
                assertTrue(now.vipPriceXaf() >= grid.bands().get(i - 1).vipPriceXaf(), now.id() + ": never cheaper further");
            }
        }
    }

    @Test void fifteenPercentToOuimoonAndEveryDriverEarnsMore() {
        for (int metres = 0; metres <= 60_000; metres += 100) {
            var distance = BigDecimal.valueOf(metres);
            for (boolean referred : new boolean[] { false, true }) {
                var now = new ArrayList<FareCalculation>(List.of(engine.vip(grid, distance, referred, referred)));
                var old = new ArrayList<FareCalculation>(List.of(engine.vip(before, distance, referred, referred)));
                for (int seats = 1; seats <= 4; seats++) {
                    now.add(engine.shared(grid, distance, seats, referred, referred));
                    old.add(engine.shared(before, distance, seats, referred, referred));
                }
                for (int i = 0; i < now.size(); i++) {
                    var fare = now.get(i);
                    String where = metres + " m, " + fare.mode() + " " + i;
                    long fifteen = BigDecimal.valueOf(fare.priceXaf()).multiply(new BigDecimal("0.15")).setScale(0, RoundingMode.HALF_UP).longValueExact();
                    assertEquals(fifteen, fare.commissionXaf(), where + ": Ouimoon");
                    assertTrue(fare.driverXaf() > old.get(i).driverXaf(), where + ": the driver earns more");
                    assertEquals(List.of(old.get(i).payerReferrerXaf(), old.get(i).driverReferrerXaf()), List.of(fare.payerReferrerXaf(), fare.driverReferrerXaf()), where);
                    // SasPay takes 3.5 % of what the client pays, rounded up: Ouimoon still has something left.
                    assertTrue(fare.wakaBeforeCostsXaf() - (fare.priceXaf() * 35 + 999) / 1000 > 0, where + ": what is left to Ouimoon");
                    PricingEngineTest.assertConservation(fare);
                }
            }
        }
    }

    /** A percentage from the administration moves the prices, never the driver's 85 %. */
    @Test void thePercentagesOfTheAdministrationKeepTheDriversPart() {
        assertEquals(15, grid.adjusted("prix-1", 10, 5, grid).commissionCeilingPercent());
        for (int seats = -30; seats <= 50; seats += 10) {
            for (int vip = -30; vip <= 50; vip += 10) {
                FareSchedule other;
                try { other = grid.adjusted("prix-2", seats, vip, grid); }
                catch (PricingException refused) { continue; }
                for (int metres = 0; metres <= 60_000; metres += 2_500) {
                    for (FareCalculation fare : List.of(engine.shared(other, BigDecimal.valueOf(metres), 1, true, true),
                            engine.shared(other, BigDecimal.valueOf(metres), 4, true, true), engine.vip(other, BigDecimal.valueOf(metres), true, true))) {
                        assertTrue(fare.commissionXaf() * 100 <= fare.priceXaf() * 15 + 50, seats + " / " + vip + " at " + metres);
                        assertTrue(fare.wakaBeforeCostsXaf() > 0, seats + " / " + vip + " at " + metres);
                        assertEquals(fare.priceXaf(), fare.commissionXaf() + fare.driverXaf());
                    }
                }
            }
        }
    }

    /** The dearest slip the administration allows (two falls in a row, down to half): SasPay and the referrers paid, something is left. */
    @Test void twoFallsInARowStillLeaveSomethingToOuimoon() {
        long least = Long.MAX_VALUE;
        for (int one = -30; one <= 0; one += 5) {
            for (int two = -30; two <= 0; two++) {
                FareSchedule low;
                try { low = grid.adjusted("prix-3", one, one, grid).adjusted("prix-4", two, two, grid); }
                catch (PricingException refused) { continue; }
                for (int i = 0; i < low.bands().size(); i++) {
                    FareBand band = low.bands().get(i), first = grid.bands().get(i);
                    if (band.vipPriceXaf() * 2 < first.vipPriceXaf() || band.unitPriceXaf() * 2 < first.unitPriceXaf()) continue;
                    BigDecimal metres = BigDecimal.valueOf(band.lowerMetres());
                    for (FareCalculation fare : List.of(engine.shared(low, metres, 1, true, true), engine.vip(low, metres, true, true))) {
                        least = Math.min(least, fare.wakaBeforeCostsXaf() - (fare.priceXaf() * 35 + 999) / 1000);
                    }
                }
            }
        }
        assertTrue(least > 0 && least < Long.MAX_VALUE, "the least left to Ouimoon: " + least + " F");
    }

    /** The older grids have no ceiling: a ride already ordered keeps its own parts. */
    @Test void anOlderGridKeepsItsOwnPartsAndAWrongCeilingIsRefused() {
        assertNull(before.commissionCeilingPercent());
        assertEquals(359, engine.shared(before, new BigDecimal("4500"), 1, false, false).driverXaf());
        List<FareBand> bands = before.bands();
        for (int wrong : new int[] { 0, -1, 101 }) {
            assertThrows(PricingException.class, () -> new FareSchedule("launch-v9", "XAF", bands, 2, 5, 2, wrong), "" + wrong);
        }
    }

    private static List<Long> parts(FareCalculation fare) { return List.of(fare.priceXaf(), fare.commissionXaf(), fare.driverXaf()); }
}
