package com.waka.pricing;

import com.waka.pricing.domain.FareCalculation;
import com.waka.pricing.domain.FareSchedule;
import com.waka.pricing.domain.PricingEngine;
import java.math.BigDecimal;
import java.math.RoundingMode;
import java.util.List;
import org.junit.jupiter.api.Test;
import static org.junit.jupiter.api.Assertions.*;

/**
 * Founder, 26 December 2026: « on refais le calcul sur cette base pour le partagé », with his table of the price of a seat, then
 * « Continuer ton rythme » from 36 to 60 km. The VIP and the driver's 85 % do not move.
 */
class FoundersSharedTableTest {
    /** His table, line by line: from, to (whole kilometres), a seat. The last five lines are the rhythm he chose. */
    private static final int[][] TABLE = { { 7, 9, 800 }, { 10, 14, 900 }, { 15, 20, 998 }, { 21, 24, 1_100 }, { 25, 29, 1_180 }, { 30, 35, 1_250 },
            { 36, 40, 1_320 }, { 41, 45, 1_390 }, { 46, 50, 1_460 }, { 51, 55, 1_530 }, { 56, 59, 1_600 } };
    private final PricingEngine engine = new PricingEngine();
    private final FareSchedule grid = PricingOracle.foundersSharedTable();
    private final FareSchedule before = PricingOracle.driverEightyFivePercent();

    @Test void aSeatCostsWhatHisTableSaysWithNoHoleBetweenTwoLines() {
        for (int[] line : TABLE) {
            for (int metres = line[0] * 1_000; metres < (line[1] + 1) * 1_000; metres += 50) assertEquals(line[2], seat(grid, metres).priceXaf(), metres + " m");
            assertEquals(line[2], seat(grid, (line[1] + 1) * 1_000 - 1).priceXaf(), "up to the last metre of " + line[1] + " km");
        }
        assertEquals(1_600, seat(grid, 60_000).priceXaf());
        assertEquals(60_000, grid.lastMetre());
        assertEquals(3_600, engine.shared(grid, new BigDecimal("12000"), 4, false, false).priceXaf(), "four seats");
    }

    @Test void nothingChangesUnderSevenKilometresNorForAnyVip() {
        long previous = 0;
        for (int metres = 0; metres <= 60_000; metres += 50) {
            for (boolean referred : new boolean[] { false, true }) {
                assertEquals(figures(engine.vip(before, BigDecimal.valueOf(metres), referred, referred)),
                        figures(engine.vip(grid, BigDecimal.valueOf(metres), referred, referred)), "VIP at " + metres + " m");
                if (metres < 7_000) assertEquals(figures(engine.shared(before, BigDecimal.valueOf(metres), 1, referred, referred)),
                        figures(engine.shared(grid, BigDecimal.valueOf(metres), 1, referred, referred)), "a seat at " + metres + " m");
            }
            long now = seat(grid, metres).priceXaf();
            assertTrue(now >= previous, "never cheaper further: " + metres + " m");
            previous = now;
        }
    }

    @Test void theDriverKeepsEightyFivePercentAndOuimoonNeverLoses() {
        assertEquals(List.of(998L, 150L, 848L), List.of(seat(grid, 18_000).priceXaf(), seat(grid, 18_000).commissionXaf(), seat(grid, 18_000).driverXaf()));
        for (int metres = 0; metres <= 60_000; metres += 100) {
            for (int seats = 1; seats <= 4; seats++) {
                var fare = engine.shared(grid, BigDecimal.valueOf(metres), seats, true, true);
                String where = metres + " m, " + seats;
                assertEquals(BigDecimal.valueOf(fare.priceXaf()).multiply(new BigDecimal("0.15")).setScale(0, RoundingMode.HALF_UP).longValueExact(), fare.commissionXaf(), where);
                // SasPay takes 3 % of what the client pays, rounded up, and 100 F more above 2 000 F (30 December 2026).
                assertTrue(fare.wakaBeforeCostsXaf() - com.waka.finance.ProviderRates.DEFAULT.collectCost(fare.priceXaf()) > 0, where + ": what is left to Ouimoon");
                PricingEngineTest.assertConservation(fare);
            }
        }
    }

    /** From the administration, any fall allowed: the driver keeps his part, and what is left to Ouimoon stays above zero. */
    @Test void aPercentageFromTheAdministrationKeepsTheDriversPart() {
        for (int one = -30; one <= 50; one += 10) {
            FareSchedule other = grid.adjusted("prix-1", one, 0, grid);
            for (var band : other.bands()) {
                var fare = engine.shared(other, BigDecimal.valueOf(band.lowerMetres()), 1, true, true);
                assertTrue(fare.commissionXaf() * 100 <= fare.priceXaf() * 15 + 50, one + " % at " + band.id());
                assertTrue(fare.wakaBeforeCostsXaf() - com.waka.finance.ProviderRates.DEFAULT.collectCost(fare.priceXaf()) > 0, one + " % at " + band.id());
                assertEquals(engine.vip(grid, BigDecimal.valueOf(band.lowerMetres()), false, false).driverXaf(),
                        engine.vip(other, BigDecimal.valueOf(band.lowerMetres()), false, false).driverXaf(), "moving the seats leaves the VIP: " + band.id());
            }
        }
    }

    private FareCalculation seat(FareSchedule schedule, int metres) { return engine.shared(schedule, BigDecimal.valueOf(metres), 1, false, false); }
    private static List<Long> figures(FareCalculation fare) {
        return List.of(fare.priceXaf(), fare.commissionXaf(), fare.driverXaf(), fare.payerReferrerXaf(), fare.driverReferrerXaf(), fare.wakaBeforeCostsXaf());
    }
}
