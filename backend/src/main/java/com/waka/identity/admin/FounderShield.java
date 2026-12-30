package com.waka.identity.admin;

import org.springframework.jdbc.core.JdbcTemplate;

/**
 * Founder, 30 December 2026, about his deputy who now gives and takes back accesses: « juste qu'il peut pas me toucher ».
 * The founder is also a driver: his file, his pieces, his car, his seats and his video are seen and decided by him alone. For
 * everybody else they do not exist. Any row of the right counts, sealed or not: a doubt protects the account.
 */
public final class FounderShield {
    private static final String ROW = "admin_function='HABILITATIONS' AND revoked_at IS NULL";
    private FounderShield() { }

    /** A condition to add to a list read by somebody else: the rows of the founder are left out. */
    public static String outside(String gateColumn, String accountColumn) {
        return " AND NOT EXISTS (SELECT 1 FROM admin_grant shield WHERE shield.gate_hash=" + gateColumn + " AND shield.account_id=" + accountColumn
                + " AND shield.admin_function='HABILITATIONS' AND shield.revoked_at IS NULL)";
    }
    static boolean holds(JdbcTemplate jdbc, String gate, String account) {
        Integer found = jdbc.queryForObject("SELECT COUNT(*) FROM admin_grant WHERE gate_hash=? AND account_id=? AND " + ROW, Integer.class, gate, account);
        return found == null || found > 0;
    }
    /** Whether this account is the founder's while the reader is somebody else. */
    public static boolean covers(JdbcTemplate jdbc, String gate, String account, PersistentAdminService.AdminContext reader) {
        return !reader.allows(AdminFunction.HABILITATIONS) && holds(jdbc, gate, account);
    }
}
