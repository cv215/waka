package com.waka.finance;

import java.util.List;
import org.junit.jupiter.api.Test;

import static org.junit.jupiter.api.Assertions.*;

/** K88: the amount of the monthly offer, without a database. Never more than its share of what the person earned Ouimoon. */
class MonthlyOffersTest {
    @Test void theOfferIsAQuarterOfTheUsualPriceOnAsManyRidesAsItsShareAllows() {
        // Twenty seats at 380 F, 57 F left each: 1 140 F, a fifth is 228 F; a quarter of 380 F is 95 F, so 100 F, twice.
        assertEquals(new MonthlyOffers.Share(100, 2), MonthlyOffers.share(1140, 20 * 380, 20, 20));
        // Forty VIP rides at 1 050 F with 100 F left each: 800 F; a quarter is 262 F, so 250 F, three times.
        assertEquals(new MonthlyOffers.Share(250, 3), MonthlyOffers.share(4000, 40 * 1050, 40, 20));
        // Not enough for a quarter of the usual price: one ride, down to the 50 F below.
        assertEquals(new MonthlyOffers.Share(100, 1), MonthlyOffers.share(745, 7 * 1050, 7, 20));
        assertEquals(new MonthlyOffers.Share(50, 1), MonthlyOffers.share(250, 5 * 380, 5, 20));
        // Ten rides at most, however many were taken.
        assertEquals(new MonthlyOffers.Share(100, 10), MonthlyOffers.share(20_000, 350 * 380, 350, 20));
        // The least a discount can be, and a very dear usual ride.
        assertEquals(new MonthlyOffers.Share(50, 2), MonthlyOffers.share(500, 10 * 120, 10, 20));
        assertEquals(50_000, MonthlyOffers.share(10_000_000, 4_000_000, 10, 20).discountXaf());
    }

    @Test void nothingWithoutAProfitOrUnder50F() {
        assertNull(MonthlyOffers.share(249, 5 * 380, 5, 20));
        assertNull(MonthlyOffers.share(0, 5 * 380, 5, 20));
        assertNull(MonthlyOffers.share(-900, 5 * 380, 5, 20));
        assertNull(MonthlyOffers.share(5000, 0, 0, 20));
        assertNull(MonthlyOffers.share(5000, 5 * 380, 5, 0));
    }

    @Test void neverMoreThanItsShareWhateverTheMonth() {
        for (long earned = 0; earned < 60_000; earned += 37) {
            for (int rides : new int[] { 1, 3, 17, 60, 400 }) {
                for (int price : new int[] { 100, 380, 1050, 7300 }) {
                    var share = MonthlyOffers.share(earned, (long) rides * price, rides, 20);
                    if (share == null) continue;
                    assertTrue(share.discountXaf() * share.rides() * 5 <= earned, earned + " F, " + rides + " x " + price);
                    assertTrue(share.discountXaf() >= 50 && share.discountXaf() % 50 == 0 && share.rides() >= 1 && share.rides() <= 10);
                }
            }
        }
    }

    @Test void theWholeMonthNeverPasses500000F() {
        var one = new MonthlyOffers.Earned("a", 1140, 20 * 380, 20);
        assertEquals(20, MonthlyOffers.percent(List.of(one)));
        assertEquals(20, MonthlyOffers.percent(java.util.Collections.nCopies(2500, one)), "2 500 x 200 F is exactly the most");
        int lower = MonthlyOffers.percent(java.util.Collections.nCopies(2501, one));
        assertTrue(lower < 20);
        var share = MonthlyOffers.share(1140, 20 * 380, 20, lower);
        assertTrue(share == null || 2501L * share.discountXaf() * share.rides() <= 500_000);
        // So many people that nobody gets one: nothing rather than more than the most.
        assertNull(MonthlyOffers.share(1140, 20 * 380, 20, MonthlyOffers.percent(java.util.Collections.nCopies(20_000, one))));
        assertEquals(20, MonthlyOffers.percent(List.of()));
    }

    @Test void whatARideEarnedOuimoon() {
        assertEquals(59, MonthlyOffers.earned(71, 0, 0, 380, ProviderRates.DEFAULT), "71 F less 3 % of 380 F, rounded up");
        assertEquals(52, MonthlyOffers.earned(71, 7, 0, 380, ProviderRates.DEFAULT));
        assertEquals(-41, MonthlyOffers.earned(71, 0, 100, 380, ProviderRates.DEFAULT), "a discount already given is a cost");
        assertEquals(185, MonthlyOffers.earned(360, 0, 0, 2_500, ProviderRates.DEFAULT), "above 2 000 F SasPay also takes 100 F: 75 + 100");
    }
}
