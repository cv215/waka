package com.waka.finance;

import org.junit.jupiter.api.Test;

import static org.junit.jupiter.api.Assertions.*;

/**
 * R14 withdrawal fees (founder, 3 December 2026): from the credit and from earnings alike, the operator's real
 * payout price plus 1 %, so a withdrawal never costs WAKA money. Prices of WAKA's SasPay account on that day.
 */
class WithdrawalFeeTest {
    @Test void withdrawalsPayTheOperatorPricePlusOnePercent() {
        assertEquals(113, PaymentService.withdrawalFee("cm.mtn", 500), "2.5 % of 500 = 12.5, up to 13, + 100");
        assertEquals(225, PaymentService.withdrawalFee("cm.mtn", 5000));
        assertEquals(350, PaymentService.withdrawalFee("cm.mtn", 10_000));
        assertEquals(5100, PaymentService.withdrawalFee("cm.mtn", 200_000));
        assertEquals(71, PaymentService.withdrawalFee("cm.orange", 500), "4.2 % of 500 = 21, + 50");
        assertEquals(260, PaymentService.withdrawalFee("cm.orange", 5000));
        assertEquals(8450, PaymentService.withdrawalFee("cm.orange", 200_000));
        assertEquals(126, PaymentService.withdrawalFee("cm.mtn", 1001), "25.025 rounded up once to 26, + 100");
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

    @Test void aWithdrawalNeverCostsWakaMoney() {
        for (String method : new String[] { "cm.mtn", "cm.orange" }) {
            for (int amount = PaymentService.WITHDRAW_MIN; amount <= PaymentService.WITHDRAW_MAX; amount++) {
                int fee = PaymentService.withdrawalFee(method, amount), cost = PaymentService.payoutCost(method, amount);
                assertTrue(fee >= cost, method + " " + amount);
            }
        }
    }
}
