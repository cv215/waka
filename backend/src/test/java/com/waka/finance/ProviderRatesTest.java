package com.waka.finance;

import static org.junit.jupiter.api.Assertions.*;

import com.waka.finance.ProviderRates.In;
import com.waka.finance.ProviderRates.Out;
import com.waka.finance.ProviderRates.Tier;
import java.util.List;
import java.util.Random;
import org.junit.jupiter.api.Test;

/** K108 (founder, 30 December 2026): the withdrawal prices follow the provider's rates, and never cost Ouimoon money. */
class ProviderRatesTest {
    private static final String[] METHODS = { "cm.mtn", "cm.orange" };

    @Test void theRatesOfThe30DecemberGiveThePricesOnSale() {
        var now = ProviderRates.DEFAULT;
        for (String method : METHODS) {
            assertEquals(new ProviderRates.Price(37, 100), now.price("earnings", method), "3.7 % + 100 F");
            assertEquals(new ProviderRates.Price(70, 210), now.price("credit", method), "7 % + 210 F");
            assertEquals(5_500, now.payoutCost(method, 200_000));
            assertEquals(60, now.collectCost(method, 2_000));
            assertEquals(161, now.collectCost(method, 2_001));
        }
        assertTrue(now.usable(WithdrawalMinimum.LOWEST_XAF));
        assertEquals(WithdrawalMinimum.LOWEST_XAF, now.leastWithdrawalXaf());
    }

    @Test void theRatesOfThe3DecemberGiveBackThePricesOfThatDay() {
        var before = new ProviderRates(new In(3_500, 0, 0), new In(3_500, 0, 0), new Out(1_500, 100), new Out(3_200, 50));
        assertEquals(new ProviderRates.Price(25, 100), before.price("earnings", "cm.mtn"), "2.5 % + 100 F");
        assertEquals(new ProviderRates.Price(42, 50), before.price("earnings", "cm.orange"), "4.2 % + 50 F");
    }

    @Test void whateverTheRatesAWithdrawalLeavesOnePercent() {
        var random = new Random(30_12_2026);
        int tried = 0;
        for (int i = 0; i < 4_000; i++) {
            var rates = new ProviderRates(in(random), in(random), out(random), out(random));
            if (!rates.usable(WithdrawalMinimum.LOWEST_XAF)) continue;
            tried++;
            for (String method : METHODS) for (int j = 0; j < 40; j++) {
                int total = WithdrawalMinimum.LOWEST_XAF + random.nextInt(PaymentService.WITHDRAW_MAX - WithdrawalMinimum.LOWEST_XAF + 1);
                String which = rates + " " + method + " " + total;
                for (String pocket : new String[] { "credit", "earnings" }) {
                    int received = rates.received(pocket, method, total), fee = total - received;
                    assertTrue(received >= 100 && received < total, which);
                    int rule = rates.fee(pocket, method, received);
                    assertTrue(fee == rule || fee == rule + 1, which);
                    int kept = fee - rates.payoutCost(method, received);
                    // Earnings: a fee rounded up once, one franc under at most.
                    if ("earnings".equals(pocket)) { assertTrue(kept * 100 >= received - 100, which); continue; }
                    for (String paidBy : METHODS) assertTrue((kept - rates.collectCost(paidBy, total)) * 100 >= received, which + " paid by " + paidBy);
                }
            }
        }
        assertTrue(tried > 1_000, "rates tried: " + tried);
    }
    private static In in(Random r) { return new In(r.nextInt(6_001), r.nextInt(151), r.nextInt(4) * 1_000); }
    private static Out out(Random r) { return new Out(r.nextInt(6_001), r.nextInt(151)); }

    @Test void ratesThatWouldEatASmallWithdrawalAskForAHigherMinimum() {
        var dearer = new ProviderRates(new In(3_000, 100, 2_000), new In(3_000, 100, 2_000), new Out(2_700, 500), new Out(2_700, 100));
        assertEquals(new ProviderRates.Price(70, 630), dearer.price("credit", "cm.mtn"));
        assertEquals(800, dearer.leastWithdrawalXaf(), "700 F would bring 65 F, 800 F bring 158 F");
        assertEquals(65, dearer.received("credit", "cm.mtn", 700));
        assertEquals(158, dearer.received("credit", "cm.mtn", 800));
        assertFalse(dearer.usable(700));
        assertTrue(dearer.usable(800));
        // The highest ones known here still fit under the highest minimum: he is never left without an answer.
        var highest = new ProviderRates(new In(15_000, 1_000, 0), new In(15_000, 1_000, 0), new Out(15_000, 1_000), new Out(15_000, 1_000));
        assertTrue(highest.bounded() && highest.leastWithdrawalXaf() <= WithdrawalMinimum.HIGHEST_XAF);
        assertFalse(new ProviderRates(new In(0, 0, 0), new In(0, 0, 0), new Out(0, 1_001), new Out(0, 0)).usable(10_000));
        assertFalse(new ProviderRates(new In(-1, 0, 0), new In(0, 0, 0), new Out(0, 0), new Out(0, 0)).usable(10_000));
        assertFalse(new ProviderRates(new In(15_001, 0, 0), new In(0, 0, 0), new Out(0, 0), new Out(0, 0)).usable(10_000));
        assertFalse(new ProviderRates(new In(0, 0, 200_001), new In(0, 0, 0), new Out(0, 0), new Out(0, 0)).usable(10_000));
        assertThrows(IllegalArgumentException.class, () -> ProviderRates.DEFAULT.price("hold", "cm.mtn"));
        assertThrows(IllegalArgumentException.class, () -> ProviderRates.DEFAULT.price("credit", "cm.other"));
    }

    @Test void theProvidersTiersAreWrittenInOneLineNeverUnderWhatItTakes() {
        // As SasPay shows them on 30 December 2026: 3 % up to 2 000 F, 3 % + 100 F above.
        assertEquals(new In(3_000, 100, 2_000), ProviderRates.in(List.of(new Tier(0, 2_000, 3_000, 0, 0), new Tier(2_001, 5_000_000, 3_000, 100, 0))));
        assertEquals(new In(3_500, 0, 0), ProviderRates.in(List.of(new Tier(0, 5_000_000, 3_500, 0, 0))));
        assertEquals(new Out(2_700, 100), ProviderRates.out(List.of(new Tier(0, 5_000_000, 2_700, 100, 0))));
        // Several prices: the dearest, so that no sum ever costs more than the line says; a least fee counts as a fixed part.
        var tiers = List.of(new Tier(0, 1_000, 1_000, 0, 50), new Tier(1_001, 50_000, 2_000, 0, 0), new Tier(50_001, 5_000_000, 1_500, 200, 0));
        In one = ProviderRates.in(tiers);
        for (int amount = 1; amount <= 200_000; amount += 7) {
            int sum = amount;
            Tier tier = tiers.stream().filter(t -> sum >= t.minXaf() && sum <= t.maxXaf()).findFirst().orElseThrow();
            long theirs = Math.max(tier.leastXaf(), (long) Math.ceil(amount * (double) tier.rate() / 100_000) + tier.fixedXaf());
            assertTrue(new ProviderRates(one, one, new Out(0, 0), new Out(0, 0)).collectCost("cm.mtn", amount) >= theirs, "" + amount);
        }
        // What only concerns sums nobody pays on Ouimoon changes nothing.
        assertEquals(new In(3_000, 0, 0), ProviderRates.in(List.of(new Tier(0, 1_000_000, 3_000, 0, 0), new Tier(1_000_001, 5_000_000, 9_000, 900, 0))));
        assertNull(ProviderRates.in(List.of()));
        // A tier that begins inside another one, and two that touch: the fixed part is never forgotten.
        assertEquals(new In(3_000, 100, 2_000), ProviderRates.in(List.of(new Tier(0, 200_000, 3_000, 0, 0), new Tier(2_001, 5_000_000, 3_000, 100, 0))));
        assertEquals(new In(3_000, 100, 2_000), ProviderRates.in(List.of(new Tier(0, 2_000, 3_000, 0, 0), new Tier(2_000, 5_000_000, 3_000, 100, 0))));
        // Two that begin at nothing: from the first franc, and still a line that can be written.
        assertEquals(new In(3_000, 100, 0), ProviderRates.in(List.of(new Tier(0, 2_000, 3_000, 0, 0), new Tier(0, 5_000_000, 3_000, 100, 0))));
        assertEquals(new In(3_000, 100, 0), ProviderRates.in(List.of(new Tier(100, 2_000, 3_000, 100, 0), new Tier(2_001, 5_000_000, 3_000, 0, 0))));
        // A hole in the tiers says nothing sure: not read at all.
        assertNull(ProviderRates.in(List.of(new Tier(0, 1_000, 3_000, 0, 0), new Tier(5_000, 5_000_000, 3_000, 0, 0))));
    }

    /** Only when the line says each price may a lower one be news: otherwise it is a cheaper tier. */
    @Test void aLineIsExactOnlyWhenItSaysEachPrice() {
        Tier free = new Tier(0, 2_000, 3_000, 0, 0), paid = new Tier(2_001, 5_000_000, 3_000, 100, 0);
        assertTrue(ProviderRates.exactIn(List.of(free, paid)) && ProviderRates.exactIn(List.of(free, new Tier(2_000, 5_000_000, 3_000, 100, 0))));
        assertTrue(ProviderRates.exactOut(List.of(new Tier(100, 5_000_000, 2_700, 100, 0))));
        for (var several : List.of(List.of(free), List.of(free, new Tier(2_001, 5_000_000, 2_000, 100, 0)), List.of(paid, free, new Tier(1, 100, 3_000, 100, 0)),
                List.of(free, new Tier(2_001, 50_000, 3_000, 100, 0), new Tier(50_001, 5_000_000, 3_000, 200, 0)), List.of(new Tier(0, 5_000_000, 3_000, 0, 50)),
                List.of(new Tier(0, 5_000_000, 3_000, 0, 0, true)), List.of(new Tier(0, 200_000, 3_000, 0, 0), paid))) assertFalse(ProviderRates.exactIn(several), several.toString());
        assertFalse(ProviderRates.exactOut(List.of(free, paid)));
    }
}
