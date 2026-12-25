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
 * Founder, 21 December 2026 (« Les trois blocs »): from the administration, the seats and the VIP go up or down by a
 * percentage. The rise above the price the commission was made for stays half and half; the seats never move the VIP, nor
 * the VIP the seats; a price already given keeps its own grid.
 */
class PricesInPercentTest {
    private static final BigDecimal KM_4_5 = BigDecimal.valueOf(4500);
    private final PricingEngine engine = new PricingEngine();
    /** The three bands around 4.5 km of launch-v7, as sold on 21 December 2026. */
    private final FareSchedule today = new FareSchedule("launch-v7", "XAF", List.of(
            new FareBand("B01", 0, 4400, false, 180, 610, 150, 550),
            new FareBand("B02", 4400, 5300, false, 380, 1050, 320, 950),
            new FareBand("B03", 5300, 60_000, true, 440, 1160, 370, 1050)), 2, 5, 2);

    private FareCalculation seat(FareSchedule grid) { return engine.shared(grid, KM_4_5, 1, false, false); }
    private FareCalculation vip(FareSchedule grid) { return engine.vip(grid, KM_4_5, false, false); }

    @Test void theSeatsGoUpHalfAndHalfAndTheVipDoesNotMove() {
        FareSchedule up = today.adjusted("prix-1", 10, 0, today);
        assertEquals("prix-1", up.version());
        assertEquals(420, seat(up).priceXaf(), "380 F plus 10 %, rounded to 10 F");
        assertEquals(seat(today).commissionXaf() + 20, seat(up).commissionXaf(), "half of the 40 F");
        assertEquals(vip(today).priceXaf(), vip(up).priceXaf());
        assertEquals(vip(today).commissionXaf(), vip(up).commissionXaf());
        assertEquals(today.lastMetre(), up.lastMetre());
        assertEquals(today.vipReferralUnits(), up.vipReferralUnits());
    }

    @Test void theVipGoesUpHalfAndHalfAndTheSeatsDoNotMove() {
        FareSchedule up = today.adjusted("prix-2", 0, 10, today);
        assertEquals(1160, vip(up).priceXaf(), "1 050 F plus 10 %, rounded to 10 F");
        assertEquals(vip(today).commissionXaf() + 55, vip(up).commissionXaf(), "half of the 110 F");
        assertEquals(seat(today), withVersion(seat(up)));
    }

    /** Below the price the rule was made for, the rule applies to the new price; the VIP and its shares still do not move. */
    @Test void theSeatsGoDownBelowTheRulePriceWithoutTouchingTheVip() {
        FareSchedule down = today.adjusted("prix-3", -30, 0, today);
        assertEquals(270, seat(down).priceXaf(), "266 F, rounded to 10 F");
        assertEquals(180, engine.shared(down, BigDecimal.ZERO, 1, false, false).priceXaf(), "never under the cheapest seat of the first grid");
        assertEquals(38, seat(down).commissionXaf(), "(270 + 300) / 15");
        assertEquals(vip(today).priceXaf(), vip(down).priceXaf());
        assertEquals(vip(today).commissionXaf(), vip(down).commissionXaf(), "the VIP keeps its own rule price");
        // Up again from there: the VIP still has its first rule price.
        FareSchedule again = down.adjusted("prix-4", 50, 0, today);
        assertEquals(vip(today).commissionXaf(), vip(again).commissionXaf());
    }

    @Test void theVipGoesDownBelowItsRulePrice() {
        FareSchedule down = today.adjusted("prix-5", 0, -30, today);
        assertEquals(740, vip(down).priceXaf(), "735 F, rounded to 10 F");
        assertTrue(vip(down).commissionXaf() > 0 && vip(down).commissionXaf() < vip(today).commissionXaf());
        assertEquals(seat(today), withVersion(seat(down)));
    }

    /** The shares depend on the price alone: down then up to the same price, nobody has lost anything. */
    @Test void goingDownThenUpGivesTheSameSharesAgain() {
        FareSchedule back = today.adjusted("prix-10", -30, -30, today).adjusted("prix-11", 41, 42, today);
        assertEquals(seat(today), withVersion(seat(back)));
        assertEquals(List.of(1050L, vip(today).commissionXaf()), List.of(vip(back).priceXaf(), vip(back).commissionXaf()));
        FareSchedule steps = today.adjusted("prix-12", 0, -20, today).adjusted("prix-13", 0, -10, today), once = today.adjusted("prix-14", 0, -28, today);
        assertEquals(vip(once).priceXaf(), vip(steps).priceXaf());
        assertEquals(vip(once).commissionXaf(), vip(steps).commissionXaf());
    }

    /** What the driver and Ouimoon receive always adds up to the price, and Ouimoon keeps something after the bonuses. */
    @Test void everyPriceIsSharedToTheFrancInEveryBand() {
        for (int seats = -30; seats <= 50; seats += 5) {
            for (int vip = -30; vip <= 50; vip += 5) {
                if (seats == 0 && vip == 0) continue;
                FareSchedule grid;
                try { grid = today.adjusted("prix-6", seats, vip, today); }
                catch (PricingException tooClose) { continue; }
                for (int metres : new int[] { 500, 4500, 20_000 }) {
                    for (FareCalculation fare : List.of(engine.shared(grid, BigDecimal.valueOf(metres), 1, true, true),
                            engine.shared(grid, BigDecimal.valueOf(metres), 5, true, true), engine.vip(grid, BigDecimal.valueOf(metres), true, true))) {
                        assertEquals(fare.priceXaf(), fare.commissionXaf() + fare.driverXaf());
                        assertTrue(fare.wakaBeforeCostsXaf() > 0, seats + " / " + vip + " at " + metres);
                        assertEquals(0, fare.priceXaf() % 10);
                    }
                }
            }
        }
    }

    /** Founder, 25 December 2026: « le prix minimal devra monter à 250 meme pour une courte distance », whatever he lowers later. */
    @Test void noSeatGoesUnderTheFoundersMinimum() {
        FareSchedule first = PricingOracle.sharedSeatsPlusTwentyFive();
        FareSchedule down = first.adjusted("prix-15", -30, 0, first), again = down.adjusted("prix-16", -30, 0, first), up = again.adjusted("prix-17", 10, 0, first);
        for (FareSchedule grid : List.of(down, again)) {
            assertEquals(250, grid.bands().stream().mapToInt(FareBand::unitPriceXaf).min().orElseThrow(), grid.version());
        }
        assertEquals(340, seat(down).priceXaf(), "480 F less 30 %, rounded to 10 F");
        assertEquals(250, seat(again).priceXaf(), "238 F would be under the minimum");
        assertEquals(280, up.bands().getFirst().unitPriceXaf(), "250 F plus 10 %, rounded to 10 F");
        for (FareSchedule grid : List.of(down, again, up)) {
            for (int metres : new int[] { 0, 4500, 60_000 }) {
                FareCalculation fare = engine.shared(grid, BigDecimal.valueOf(metres), 4, true, true);
                assertEquals(fare.priceXaf(), fare.commissionXaf() + fare.driverXaf());
                assertTrue(fare.wakaBeforeCostsXaf() > 0, grid.version() + " at " + metres);
            }
        }
    }

    /** Founder, 26 December 2026: « Mets le VIP en question à 1000 francs », « 1 000 F au minimum », whatever he lowers later. */
    @Test void noVipGoesUnderTheFoundersMinimum() {
        FareSchedule first = PricingOracle.driverEightyFivePercent();
        FareSchedule down = first.adjusted("prix-18", -30, -30, first), again = down.adjusted("prix-19", -30, -30, first);
        for (FareSchedule grid : List.of(down, again)) {
            assertEquals(1000, grid.bands().stream().mapToInt(FareBand::vipPriceXaf).min().orElseThrow(), grid.version());
            for (int metres = 0; metres <= 60_000; metres += 500) {
                FareCalculation fare = engine.vip(grid, BigDecimal.valueOf(metres), true, true);
                assertTrue(fare.priceXaf() >= 1000 && fare.commissionXaf() <= (fare.priceXaf() * 15 + 50) / 100, grid.version() + " at " + metres);
            }
        }
        assertEquals(1390, engine.vip(down, new BigDecimal("8000"), false, false).priceXaf(), "1 980 F less 30 %, rounded to 10 F");
    }

    @Test void aPercentageOutOfBoundsOrAVipCheaperThanASeatIsRefused() {
        assertThrows(PricingException.class, () -> today.adjusted("prix-7", 51, 0, today));
        assertThrows(PricingException.class, () -> today.adjusted("prix-7", 0, -31, today));
        assertThrows(PricingException.class, () -> today.adjusted("launch-v7", 10, 0, today), "never under the name of a published grid");
        var tight = new FareSchedule("serre", "XAF", List.of(new FareBand("B01", 0, 60_000, true, 500, 520, null, null)), 2, 5, 2);
        assertThrows(PricingException.class, () -> tight.adjusted("prix-8", 10, 0, tight));
        var old = new FareSchedule("launch-v1", "XAF", List.of(new FareBand("B01", 0, 17_900, true, 150)));
        assertThrows(PricingException.class, () -> old.adjusted("prix-9", 10, 0, old), "the VIP of the first grids follows the seat");
    }

    /** The same calculation, under today's name and band, to compare the figures alone. */
    private FareCalculation withVersion(FareCalculation other) {
        FareCalculation reference = seat(today);
        assertEquals(reference.priceXaf(), other.priceXaf());
        assertEquals(reference.commissionXaf(), other.commissionXaf());
        return reference;
    }
}
