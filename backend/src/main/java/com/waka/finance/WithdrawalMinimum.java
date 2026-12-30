package com.waka.finance;

import java.util.List;
import org.springframework.jdbc.core.JdbcTemplate;

/**
 * Founder, 28 December 2026 (« que je peux … mettre le minimum de retrait »): the smallest withdrawal is a setting of the
 * super administrator, from {@value #LOWEST_XAF} to {@value #HIGHEST_XAF} F by steps of {@value #STEP_XAF} F, and
 * {@value #DEFAULT_XAF} F until he changes it (his choice of 3 December 2026, so that the fixed part of the fee stays a
 * small share). For every sum allowed here Ouimoon keeps its margin ({@code WithdrawalFeeTest}). Never higher: a person who
 * deletes their account gives up what they cannot withdraw ({@link #beforeDeletionXaf}).
 */
public final class WithdrawalMinimum {
    public static final int LOWEST_XAF = 500, HIGHEST_XAF = 10_000, STEP_XAF = 100, DEFAULT_XAF = 2_000;
    /** The setting's name in {@code platform_setting}. */
    public static final String SETTING = "withdrawal_minimum_xaf";

    private WithdrawalMinimum() { }

    public static boolean allowed(long xaf) { return xaf >= LOWEST_XAF && xaf <= HIGHEST_XAF && xaf % STEP_XAF == 0; }

    /** The minimum in force: the setting, or {@value #DEFAULT_XAF} F until the super administrator changes it. */
    public static int xaf(JdbcTemplate jdbc, String gate) {
        List<Integer> values = jdbc.queryForList("SELECT int_value FROM platform_setting WHERE gate_hash=? AND name=?", Integer.class, gate, SETTING);
        // The table's check keeps it in range; a value outside would never hold back nor let out anybody's money.
        return values.isEmpty() || !allowed(values.getFirst()) ? DEFAULT_XAF : values.getFirst();
    }

    /**
     * From this much in a pocket, the account is deleted only once it is withdrawn; under it, the person may give it up in
     * writing. Never under {@value #DEFAULT_XAF} F, even with a lower minimum: the Android copies installed before K104, or a
     * provider that refuses a very small payout, would leave a person who can neither withdraw nor delete.
     */
    public static int beforeDeletionXaf(JdbcTemplate jdbc, String gate) { return Math.max(xaf(jdbc, gate), DEFAULT_XAF); }
}
