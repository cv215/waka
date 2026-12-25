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
 * Founder, 25 December 2026: « modifie les parts aussi le chauffeur doit prendre plus de pourcentage encore », then in the form
 * « 85 % partout » for the seats and « Au moins comme les places » for the VIP: the client pays the same, Ouimoon keeps 15 % of
 * the price at most, and no driver earns less than before at any distance.
 */
class DriverEightyFivePercentTest {
    private final PricingEngine engine = new PricingEngine();
    private final FareSchedule grid = PricingOracle.driverEightyFivePercent();
    private final FareSchedule before = PricingOracle.sharedSeatsPlusTwentyFive();

    @Test void theFoundersExamples() {
        assertEquals(List.of(480L, 72L, 408L), parts(engine.shared(grid, new BigDecimal("4500"), 1, false, false)), "a seat at 4.5 km");
        assertEquals(List.of(250L, 38L, 212L), parts(engine.shared(grid, new BigDecimal("500"), 1, false, false)), "the shortest seat");
        assertEquals(List.of(1_050L, 158L, 892L), parts(engine.vip(grid, new BigDecimal("4500"), false, false)), "a VIP at 4.5 km");
        assertEquals(List.of(610L, 92L, 518L), parts(engine.vip(grid, new BigDecimal("500"), false, false)), "the shortest VIP");
        assertEquals(List.of(1_920L, 288L, 1_632L), parts(engine.shared(grid, new BigDecimal("4500"), 4, false, false)), "four seats");
        assertEquals(List.of(9_570L, 1_067L, 8_503L), parts(engine.vip(grid, new BigDecimal("60000"), false, false)), "a long VIP was already above");
        var referred = engine.shared(grid, new BigDecimal("4500"), 1, true, true);
        assertEquals(List.of(5L, 2L, 65L), List.of(referred.payerReferrerXaf(), referred.driverReferrerXaf(), referred.wakaBeforeCostsXaf()),
                "the bonuses do not move, they come out of Ouimoon's part");
    }

    @Test void theClientPaysTheSameAndNoDriverEverEarnsLess() {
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
                    assertEquals(old.get(i).priceXaf(), fare.priceXaf(), where + ": the client");
                    long fifteen = BigDecimal.valueOf(fare.priceXaf()).multiply(new BigDecimal("0.15")).setScale(0, RoundingMode.HALF_UP).longValueExact();
                    assertEquals(Math.min(fifteen, old.get(i).commissionXaf()), fare.commissionXaf(), where + ": Ouimoon");
                    assertTrue(fare.driverXaf() >= old.get(i).driverXaf(), where + ": the driver");
                    if (i > 0) assertTrue(fare.driverXaf() > old.get(i).driverXaf(), where + ": every seat earns him more");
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
