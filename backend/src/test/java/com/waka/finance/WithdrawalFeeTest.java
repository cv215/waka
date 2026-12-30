package com.waka.finance;

import org.junit.jupiter.api.Test;

import static org.junit.jupiter.api.Assertions.*;

/**
 * R14 withdrawal fees (founder, 3 December 2026). Earnings: the operator's real payout price plus 1 %, so a
 * withdrawal never costs WAKA money. Credit: a deposit taken back without riding still leaves WAKA 1 %, after the
 * 3.5 % collection already paid on it. Prices of WAKA's SasPay account on that day.
 */
class WithdrawalFeeTest {
    @Test void earningsPayTheOperatorPricePlusOnePercent() {
        assertEquals(113, PaymentService.withdrawalFee("earnings", "cm.mtn", 500), "2.5 % of 500 = 12.5, up to 13, + 100");
        assertEquals(225, PaymentService.withdrawalFee("earnings", "cm.mtn", 5000));
        assertEquals(350, PaymentService.withdrawalFee("earnings", "cm.mtn", 10_000));
        assertEquals(5100, PaymentService.withdrawalFee("earnings", "cm.mtn", 200_000));
        assertEquals(71, PaymentService.withdrawalFee("earnings", "cm.orange", 500), "4.2 % of 500 = 21, + 50");
        assertEquals(260, PaymentService.withdrawalFee("earnings", "cm.orange", 5000));
        assertEquals(8450, PaymentService.withdrawalFee("earnings", "cm.orange", 200_000));
        assertEquals(126, PaymentService.withdrawalFee("earnings", "cm.mtn", 1001), "25.025 rounded up once to 26, + 100");
    }

    @Test void theCreditAlsoPaysBackTheCollectionFee() {
        assertEquals(138, PaymentService.withdrawalFee("credit", "cm.mtn", 500), "6.5 % of 500 = 32.5, up to 33, + 105");
        assertEquals(430, PaymentService.withdrawalFee("credit", "cm.mtn", 5000));
        assertEquals(13_105, PaymentService.withdrawalFee("credit", "cm.mtn", 200_000));
        assertEquals(95, PaymentService.withdrawalFee("credit", "cm.orange", 500), "8 % of 500 = 40, + 55");
        assertEquals(455, PaymentService.withdrawalFee("credit", "cm.orange", 5000));
        assertThrows(IllegalArgumentException.class, () -> PaymentService.withdrawalFee("credit", "cm.other", 500));
        assertThrows(IllegalArgumentException.class, () -> PaymentService.withdrawalFee("hold", "cm.mtn", 500));
    }

    /** Founder, 15 December 2026: the sum asked leaves the pocket, fee included. */
    @Test void theFeeIsPartOfTheSumWithdrawn() {
        assertEquals(1_800, PaymentService.receivedXaf("credit", "cm.orange", 2_000), "8 % of 1 800 = 144, + 55 = 199: 1 F left for the fee");
        assertEquals(1_779, PaymentService.receivedXaf("credit", "cm.mtn", 2_000));
        assertEquals(1_871, PaymentService.receivedXaf("earnings", "cm.orange", 2_000));
        assertEquals(1_853, PaymentService.receivedXaf("earnings", "cm.mtn", 2_000));
        assertEquals(9_208, PaymentService.receivedXaf("credit", "cm.orange", 10_000));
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
                    kept -= PaymentService.perMilleUp(total, PaymentService.PROVIDER_COLLECT_PER_MILLE);
                    assertTrue(kept >= PaymentService.perMilleUp(received, PaymentService.WITHDRAW_MARGIN_PER_MILLE), which);
                }
            }
        }
    }

    @Test void providerCostsAreTheSasPayPricesRoundedUp() {
        assertEquals(108, PaymentService.payoutCost("cm.mtn", 500));
        assertEquals(66, PaymentService.payoutCost("cm.orange", 500));
        assertEquals(3100, PaymentService.payoutCost("cm.mtn", 200_000));
        assertEquals(6450, PaymentService.payoutCost("cm.orange", 200_000));
        assertEquals(21, PaymentService.perMilleUp(600, PaymentService.PROVIDER_COLLECT_PER_MILLE), "3.5 % of a 600 F ride");
        assertEquals(1, PaymentService.perMilleUp(1, PaymentService.PROVIDER_COLLECT_PER_MILLE));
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
                        - PaymentService.perMilleUp((long) amount + fee, PaymentService.PROVIDER_COLLECT_PER_MILLE);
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
