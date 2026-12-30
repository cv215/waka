package com.waka.pricing;

import com.waka.finance.ProviderRates;
import com.waka.pricing.domain.FareCalculation;
import com.waka.pricing.domain.FareSchedule;
import com.waka.pricing.domain.PricingEngine;
import com.waka.pricing.domain.PricingException;
import java.math.BigDecimal;
import java.math.RoundingMode;
import java.util.List;
import org.junit.jupiter.api.Test;
import static org.junit.jupiter.api.Assertions.*;

/**
 * Founder, 30 December 2026: « il faut ramener le VIP au prix de yango », then « yango + 50f » and « 700 F au minimum ». The
 * seats, the driver's 85 % and the bonuses do not move.
 */
class VipNearYangoGridTest {
    private final PricingEngine engine = new PricingEngine();
    private final FareSchedule grid = PricingOracle.vipNearYango();
    private final FareSchedule before = PricingOracle.foundersSharedTable();

    @Test void theFiguresHeWasShown() {
        assertEquals(List.of(700L, 105L, 595L), parts(vip(grid, 500)), "the shortest VIP");
        assertEquals(700, vip(grid, 3_000).priceXaf());
        assertEquals(List.of(900L, 135L, 765L), parts(vip(grid, 4_500)));
        assertEquals(List.of(1_250L, 188L, 1_062L), parts(vip(grid, 7_000)));
        assertEquals(1_700, vip(grid, 10_000).priceXaf());
        assertEquals("launch-v11", com.waka.controls.AppControls.DEFAULT_FARES, "the grid on sale");
    }

    /** Written again from Yango's own pages (30 December 2026), never from the grid. */
    @Test void everyVipIsYangoPlusFiftyAtTheStartOfItsBand() {
        long yango = 0;
        for (var band : grid.bands()) {
            int metres = band.lowerMetres();
            yango = Math.max(yango, Math.min(yango(metres, 450, 1_300, 4, 88), yango(metres, 430, 1_800, 5, 90)));
            assertEquals(Math.max(700, yango + 50), band.vipPriceXaf().longValue(), band.id() + " at " + metres + " m");
        }
        assertEquals(850, Math.min(yango(4_500, 450, 1_300, 4, 88), yango(4_500, 430, 1_800, 5, 90)), "850 F for 4.5 km in Douala");
    }

    @Test void onlyTheVipMoves() {
        long previous = 0;
        for (int metres = 0; metres <= 60_000; metres += 50) {
            for (int seats = 1; seats <= 3; seats++) {
                var now = engine.shared(grid, BigDecimal.valueOf(metres), seats, true, true);
                var then = engine.shared(before, BigDecimal.valueOf(metres), seats, true, true);
                assertEquals(figures(then), figures(now), seats + " seats at " + metres + " m");
            }
            var car = vip(grid, metres);
            assertTrue(car.priceXaf() <= vip(before, metres).priceXaf(), "never dearer than before: " + metres + " m");
            assertTrue(car.priceXaf() > engine.shared(grid, BigDecimal.valueOf(metres), 1, false, false).priceXaf(), "dearer than one seat: " + metres + " m");
            assertTrue(car.priceXaf() >= previous, "never cheaper further: " + metres + " m");
            previous = car.priceXaf();
        }
    }

    @Test void theDriverKeepsEightyFivePercentAndOuimoonNeverLoses() {
        for (int metres = 0; metres <= 60_000; metres += 100) {
            var fare = engine.vip(grid, BigDecimal.valueOf(metres), true, true);
            assertEquals(fifteen(fare.priceXaf()), fare.commissionXaf(), metres + " m");
            assertTrue(fare.wakaBeforeCostsXaf() - ProviderRates.DEFAULT.collectCost(fare.priceXaf()) > 0, metres + " m: what is left to Ouimoon");
            PricingEngineTest.assertConservation(fare);
        }
    }

    /** Whatever he chooses in the administration: 85 % to the driver, never a VIP under 700 F. */
    @Test void aPercentageFromTheAdministrationKeepsTheDriversPart() {
        for (int one = -30; one <= 50; one += 5) {
            for (var other : List.of(grid.adjusted("prix-1", 0, one, grid), grid.adjusted("prix-1", 0, one, grid).adjusted("prix-2", 0, 20, grid))) {
                for (var band : other.bands()) {
                    var fare = vip(other, band.lowerMetres());
                    assertEquals(fifteen(fare.priceXaf()), fare.commissionXaf(), one + " % at " + band.id());
                    assertTrue(fare.priceXaf() >= 700, one + " % at " + band.id());
                }
            }
        }
    }

    /** 30 % then 20 % less would put the whole car under the price of one seat: refused, nothing goes on sale. */
    @Test void theVipNeverGoesUnderOneSeat() {
        var lower = grid.adjusted("prix-1", 0, -30, grid);
        assertThrows(PricingException.class, () -> lower.adjusted("prix-2", 0, -20, grid));
    }

    /** 44 % more on the seats makes one seat 750 F at 4 km, the price of the whole car: refused too. */
    @Test void oneSeatNeverCostsTheWholeCar() {
        assertThrows(PricingException.class, () -> grid.adjusted("prix-1", 44, 0, grid));
        for (var band : grid.adjusted("prix-1", 40, 0, grid).bands()) assertTrue(band.vipPriceXaf() > band.unitPriceXaf(), band.id());
    }

    /** Its Éco price, rounded up to 50 F as its pages say: 25 F a minute, at 25 km/h up to 10.3 km, then at 30 km/h. */
    private static long yango(int metres, int base, int freeMetres, int freeMinutes, int perKilometre) {
        long tenths = base * 10_000L + Math.max(0, metres - freeMetres) * 10L * perKilometre
                + Math.max(0, metres * (metres < 10_300 ? 24L : 20L) - freeMinutes * 10_000L) * 25;
        return (tenths + 499_999) / 500_000 * 50;
    }
    private static long fifteen(long price) { return BigDecimal.valueOf(price).multiply(new BigDecimal("0.15")).setScale(0, RoundingMode.HALF_UP).longValueExact(); }
    private FareCalculation vip(FareSchedule schedule, int metres) { return engine.vip(schedule, BigDecimal.valueOf(metres), false, false); }
    private static List<Long> parts(FareCalculation fare) { return List.of(fare.priceXaf(), fare.commissionXaf(), fare.driverXaf()); }
    private static List<Long> figures(FareCalculation fare) {
        return List.of(fare.priceXaf(), fare.commissionXaf(), fare.driverXaf(), fare.payerReferrerXaf(), fare.driverReferrerXaf(), fare.wakaBeforeCostsXaf());
    }
}
