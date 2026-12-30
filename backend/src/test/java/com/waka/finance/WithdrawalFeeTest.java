package com.waka.finance;

import org.junit.jupiter.api.Test;

import static org.junit.jupiter.api.Assertions.*;

/**
 * R14 withdrawal fees (founder, 3 December 2026: « SasPay + 1 % », kept on 30 December 2026 with SasPay's new prices).
 * Earnings: the real payout price plus 1 %, so a withdrawal never costs WAKA money. Credit: a deposit taken back without
 * riding still leaves WAKA 1 %, after the collection already paid on it. Prices of WAKA's SasPay account, read in its
 * dashboard and with its fee calculator on 30 December 2026.
 */
class WithdrawalFeeTest {
    @Test void earningsPayTheOperatorPricePlusOnePercent() {
        for (String method : new String[] { "cm.mtn", "cm.orange" }) {
            assertEquals(119, PaymentService.withdrawalFee("earnings", method, 500), "3.7 % of 500 = 18.5, up to 19, + 100");
            assertEquals(285, PaymentService.withdrawalFee("earnings", method, 5000));
            assertEquals(470, PaymentService.withdrawalFee("earnings", method, 10_000));
            assertEquals(7_500, PaymentService.withdrawalFee("earnings", method, 200_000));
            assertEquals(138, PaymentService.withdrawalFee("earnings", method, 1001), "37.037 rounded up once to 38, + 100");
        }
    }

    @Test void theCreditAlsoPaysBackTheCollectionFee() {
        for (String method : new String[] { "cm.mtn", "cm.orange" }) {
            assertEquals(245, PaymentService.withdrawalFee("credit", method, 500), "7 % of 500 = 35, + 210");
            assertEquals(560, PaymentService.withdrawalFee("credit", method, 5000));
            assertEquals(14_210, PaymentService.withdrawalFee("credit", method, 200_000));
        }
        assertThrows(IllegalArgumentException.class, () -> PaymentService.withdrawalFee("credit", "cm.other", 500));
        assertThrows(IllegalArgumentException.class, () -> PaymentService.withdrawalFee("hold", "cm.mtn", 500));
    }

    /** Founder, 15 December 2026: the sum asked leaves the pocket, fee included. */
    @Test void theFeeIsPartOfTheSumWithdrawn() {
        for (String method : new String[] { "cm.mtn", "cm.orange" }) {
            assertEquals(1_672, PaymentService.receivedXaf("credit", method, 2_000), "7 % of 1 672 = 117.04, up to 118, + 210 = 328");
            assertEquals(1_832, PaymentService.receivedXaf("earnings", method, 2_000), "3.7 % of 1 832 = 67.8, up to 68, + 100 = 168");
            assertEquals(9_546, PaymentService.receivedXaf("earnings", method, 10_000));
            assertEquals(9_149, PaymentService.receivedXaf("credit", method, 10_000));
        }
        assertThrows(IllegalArgumentException.class, () -> PaymentService.receivedXaf("hold", "cm.mtn", 2_000));
        assertThrows(IllegalArgumentException.class, () -> PaymentService.receivedXaf("credit", "cm.other", 2_000));
    }

    /** For every sum allowed: nobody could receive 1 F more, the fee covers its price, and Ouimoon never loses. */
    @Test void everySumWithdrawnPaysItsFeeAndNeverCostsWakaMoney() {
        for (String pocket : new String[] { "credit", "earnings" }) {
            for (String method : new String[] { "cm.mtn", "cm.orange" }) {
                for (int total = WithdrawalMinimum.LOWEST_XAF; total <= PaymentService.WITHDRAW_MAX; total++) {
                    int received = PaymentService.receivedXaf(pocket, method, total), fee = total - received;
                    String which = pocket + " " + method + " " + total;
                    assertTrue(received > 0 && received < total, which);
                    int rule = PaymentService.withdrawalFee(pocket, method, received);
                    assertTrue(fee == rule || fee == rule + 1, which);
                    assertTrue(received + 1 + PaymentService.withdrawalFee(pocket, method, received + 1) > total, which);
                    int kept = fee - PaymentService.payoutCost(method, received);
                    // Earnings: the 1 % is in a fee rounded up once, so it is only checked never to become a loss.
                    if ("earnings".equals(pocket)) { assertTrue(kept > 0, which); continue; }
                    kept -= PaymentService.collectCost(total);
                    assertTrue(kept >= PaymentService.perMilleUp(received, PaymentService.WITHDRAW_MARGIN_PER_MILLE), which);
                }
            }
        }
    }

    @Test void providerCostsAreTheSasPayPricesRoundedUp() {
        for (String method : new String[] { "cm.mtn", "cm.orange" }) {
            assertEquals(114, PaymentService.payoutCost(method, 500), "2.7 % of 500 = 13.5, up to 14, + 100");
            assertEquals(5_500, PaymentService.payoutCost(method, 200_000));
        }
        // SasPay's own calculator, 30 December 2026: 3 % up to 2 000 F, 3 % + 100 F above.
        int[][] said = { { 500, 15 }, { 1_999, 60 }, { 2_000, 60 }, { 2_001, 161 }, { 5_000, 250 }, { 20_000, 700 }, { 200_000, 6_100 } };
        for (int[] one : said) assertEquals(one[1], PaymentService.collectCost(one[0]), "collection of " + one[0] + " F");
        assertEquals(1, PaymentService.collectCost(1));
        assertEquals(0, PaymentService.collectCost(0));
        assertThrows(IllegalArgumentException.class, () -> PaymentService.payoutCost("cm.other", 500));
    }

    /** The least that ever arrives on a number: what is left of the lowest minimum the founder may set (K104). */
    private static int smallest(String pocket, String method) {
        return PaymentService.receivedXaf(pocket, method, WithdrawalMinimum.LOWEST_XAF);
    }

    @Test void aWithdrawalNeverCostsWakaMoney() {
        for (String method : new String[] { "cm.mtn", "cm.orange" }) {
            for (int amount = smallest("earnings", method); amount <= PaymentService.WITHDRAW_MAX; amount++) {
                int fee = PaymentService.withdrawalFee("earnings", method, amount), cost = PaymentService.payoutCost(method, amount);
                assertTrue(fee >= cost, method + " " + amount);
            }
        }
    }

    /** Deposit X + F, take X back without riding: after collection and payout, WAKA keeps at least 1 % of X. */
    @Test void aDepositTakenBackWithoutRidingLeavesWakaOnePercent() {
        for (String method : new String[] { "cm.mtn", "cm.orange" }) {
            for (int amount = smallest("credit", method); amount <= PaymentService.WITHDRAW_MAX; amount++) {
                int fee = PaymentService.withdrawalFee("credit", method, amount);
                int kept = fee - PaymentService.payoutCost(method, amount)
                        - PaymentService.collectCost((long) amount + fee);
                assertTrue(kept >= PaymentService.perMilleUp(amount, PaymentService.WITHDRAW_MARGIN_PER_MILLE), method + " " + amount);
            }
        }
    }

    /** K104 (founder, 28 December 2026): what he may set, and what everybody has until he does. */
    @Test void theMinimumGoesFrom500To10000ByHundreds() {
        for (long yes : new long[] { 500, 600, 2_000, 2_500, 10_000 }) assertTrue(WithdrawalMinimum.allowed(yes), "" + yes);
        for (long no : new long[] { Long.MIN_VALUE, -2_000, 0, 1, 400, 499, 501, 1_050, 1_999, 10_001, 10_100, 200_000, Long.MAX_VALUE }) {
            assertFalse(WithdrawalMinimum.allowed(no), "" + no);
        }
        assertEquals(2_000, WithdrawalMinimum.DEFAULT_XAF, "his choice of 3 December 2026");
    }
}
