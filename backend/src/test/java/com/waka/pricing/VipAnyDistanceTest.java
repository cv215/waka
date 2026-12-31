package com.waka.pricing;

import com.waka.pricing.domain.PricingEngine;
import com.waka.pricing.domain.PricingException;
import java.math.BigDecimal;
import org.junit.jupiter.api.Test;
import static org.junit.jupiter.api.Assertions.*;

/** K116: the VIP price of a paid return, one way, whatever the distance; the amounts of the grid in force are proven on MySQL. */
class VipAnyDistanceTest {
    private final PricingEngine engine = new PricingEngine();

    @Test void insideTheGridItIsTheVipPriceAndItsParts() {
        var grid = PricingOracle.schedule();
        for (int metres = 0; metres <= grid.lastMetre(); metres += 100) {
            var vip = engine.vip(grid, BigDecimal.valueOf(metres), false, false);
            assertEquals(new PricingEngine.LongVip(metres, vip.priceXaf(), vip.commissionXaf(), vip.driverXaf()), engine.vipAnyDistance(grid, BigDecimal.valueOf(metres)));
        }
    }

    @Test void beyondItThePriceNeverFallsAndTheDriverKeepsTheSamePart() {
        var grid = PricingOracle.schedule();
        var last = engine.vipAnyDistance(grid, BigDecimal.valueOf(grid.lastMetre()));
        long before = last.priceXaf();
        for (int metres = grid.lastMetre() + 1; metres < 400_000; metres += 777) {
            var price = engine.vipAnyDistance(grid, BigDecimal.valueOf(metres));
            assertTrue(price.priceXaf() >= before, metres + " m");
            assertEquals(price.priceXaf(), price.commissionXaf() + price.driverXaf());
            assertEquals((double) last.commissionXaf() / last.priceXaf(), (double) price.commissionXaf() / price.priceXaf(), 0.001);
            before = price.priceXaf();
        }
        assertTrue(before > last.priceXaf());
    }

    @Test void noPriceForADistanceNobodyDrives() {
        for (String metres : new String[] { "-1", "-0.1" }) {
            assertEquals(PricingException.Code.INVALID_DISTANCE, assertThrows(PricingException.class, () -> engine.vipAnyDistance(PricingOracle.schedule(), new BigDecimal(metres))).code());
        }
        assertEquals(PricingException.Code.DISTANCE_OUT_OF_RANGE,
                assertThrows(PricingException.class, () -> engine.vipAnyDistance(PricingOracle.schedule(), new BigDecimal("2000001"))).code());
        assertThrows(PricingException.class, () -> engine.vipAnyDistance(PricingOracle.schedule(), null));
    }
}
