package com.waka.finance;

import java.time.Instant;
import java.time.LocalDateTime;
import java.time.ZoneOffset;
import java.time.temporal.ChronoUnit;
import java.util.ArrayList;
import java.util.Collection;
import java.util.Collections;
import java.util.HashMap;
import java.util.HashSet;
import java.util.List;
import java.util.Map;
import java.util.Set;
import org.springframework.jdbc.core.JdbcTemplate;
import org.springframework.transaction.support.TransactionSynchronizationManager;

/**
 * Founder, 16 December 2026 (« verifie que tu as rendu impossible une trafication des chiffres »). The ledger alone is not
 * enough: the server writes its lines from figures kept in other tables (the price of a ride, the amount of a bonus, the
 * right to reopen the withdrawals), which the service's database account may change. So each of those rows gets a seal when
 * the server writes it, made with the same key as {@link LedgerSeal} and kept in {@code money_seal}, where that account may
 * only add. Before money moves, or a right is used, the row is read again and must carry its seal.
 *
 * Only columns that never change once written are sealed, or columns sealed again by the code that changes them. Until a
 * {@link LedgerGuard} is opened for the namespace nothing is sealed and every row is accepted.
 */
public final class MoneySeals {
    /** What is sealed: a table, the column that names the row, and the figures read from it. */
    public enum Kind {
        PAYMENT("payment", "id", "TRUE", "account_id", "purpose", "target_id", "method", "charged_xaf", "credited_xaf", "fee_xaf"),
        /** What the provider answered for this very item; otherwise the item is looked up by our own id. */
        PAYMENT_REFERENCE("payment", "id", "provider_reference IS NOT NULL", "provider_reference"),
        WITHDRAWAL_REFERENCE("withdrawal", "id", "provider_reference IS NOT NULL", "provider_reference"),
        RIDE("ride_reservation", "id", "TRUE", "client_account_id", "driver_account_id", "price_xaf", "commission_xaf", "driver_xaf", "discount_xaf"),
        SEAT("voyage_reservation", "id", "TRUE", "voyage_id", "client_account_id", "seats", "total_xaf"),
        VOYAGE("voyage", "id", "TRUE", "driver_account_id"),
        BONUS("referral_bonus", "id", "TRUE", "ride_id", "beneficiary_account_id", "amount_xaf"),
        REFERRER("referral_link", "account_id", "TRUE", "referrer_account_id"),
        /** Sealed once the offer may be used: created by the super administrator, or accepted by a second person. */
        OFFER("promotion", "id", "state NOT IN ('pending','refused')", "kind", "code", "discount_kind", "discount_value", "max_discount_xaf",
                "rides_per_client", "max_uses", "budget_xaf", "CAST(starts_at AS CHAR)", "CAST(ends_at AS CHAR)", "created_by"),
        REFUND("refund_request", "id", "TRUE", "incident_id", "reservation_kind", "voyage_reservation_id", "ride_reservation_id",
                "client_account_id", "driver_account_id", "amount_xaf", "fault", "decided_by"),
        /** Where the withdrawals of a person go, and the address that may change it. */
        PHONE("identity_account", "id", "phone_lookup_mac IS NOT NULL", "phone_lookup_mac"),
        EMAIL("identity_account", "id", "email_lookup_mac IS NOT NULL", "email_lookup_mac"),
        /** The same address, once the person has proven it: it opens the administration to the founder and to somebody invited. */
        EMAIL_PROVEN("identity_account", "id", "email_lookup_mac IS NOT NULL AND email_verified_at IS NOT NULL", "email_lookup_mac"),
        /** The rights of the administration. */
        GRANT("admin_grant", "id", "TRUE", "account_id", "admin_function", "granted_by", "reason_code"),
        GRANT_ENDED("admin_grant", "id", "revoked_at IS NOT NULL"),
        INVITATION("admin_invitation", "id", "TRUE", "email_mac", "post", "post_level", "invited_by", "CAST(expires_at AS CHAR)"),
        INVITATION_CLOSED("admin_invitation", "id", "state<>'pending'"),
        POST("admin_staff_post", "account_id", "TRUE", "post", "post_level", "CAST(assigned_at AS CHAR)"),
        /** With their tokens: one person's token moved to somebody else's row opens nothing. */
        DEVICE("admin_trusted_device", "id", "TRUE", "account_id", "token_hash", "previous_token_hash"),
        ADMIN_SESSION("admin_session", "id", "TRUE", "account_id", "base_session_id", "token_hash"),
        /** The results of the comparison with the provider. */
        COMPARISON("provider_check", "id", "TRUE", "provider", "CAST(from_at AS CHAR)", "CAST(to_at AS CHAR)", "state", "operations",
                "CAST(finished_at AS CHAR)"),
        GAP_CLOSED("provider_gap", "id", "closed_at IS NOT NULL", "closed_by", "close_reason"),
        /** The authenticators of an account, counted (see {@link #factorAllowed}); no table of their own. */
        FACTOR(null, null, null), FACTOR_RESET(null, null, null);

        private final String table, key, when;
        private final List<String> figures;
        Kind(String table, String key, String when, String... figures) {
            this.table = table;
            this.key = key;
            this.when = when;
            this.figures = List.of(figures);
        }
        private String select(String condition) {
            return "SELECT " + key + (figures.isEmpty() ? "" : "," + String.join(",", figures)) + " FROM " + table + " WHERE gate_hash=? AND " + condition;
        }
    }

    private static final int PAGE = 500;
    private record Row(String id, Object[] figures) { }

    private MoneySeals() { }

    /** Seals the row as it has just been written, in the transaction that wrote it. */
    public static void seal(JdbcTemplate jdbc, String gate, Kind kind, String id) {
        LedgerGuard guard = LedgerGuard.of(gate);
        if (guard != null) insert(jdbc, gate, guard, kind, rows(jdbc, gate, kind, List.of(id)));
    }

    /** Whether the row is as the server wrote it: read now, under a shared lock unless nothing can be written. */
    public static boolean genuine(JdbcTemplate jdbc, String gate, Kind kind, String id) {
        return LedgerGuard.of(gate) == null || id != null && !genuine(jdbc, gate, kind, List.of(id)).isEmpty();
    }

    /** Of these rows, those that are as the server wrote them. */
    public static Set<String> genuine(JdbcTemplate jdbc, String gate, Kind kind, Collection<String> ids) {
        LedgerGuard guard = LedgerGuard.of(gate);
        if (guard == null) return new HashSet<>(ids);
        var found = new HashSet<String>();
        var all = List.copyOf(new HashSet<>(ids));
        for (int from = 0; from < all.size(); from += PAGE) {
            var page = all.subList(from, Math.min(all.size(), from + PAGE));
            var rows = rows(jdbc, gate, kind, page);
            var seals = seals(jdbc, gate, kind, page, false);
            rows.stream().filter(row -> sealed(guard, kind, row, seals)).map(Row::id).forEach(found::add);
            if (found.size() == rows.size() || reading()) continue;
            // A transaction begun before the seal was written does not see it: looked at again as it is now.
            var now = seals(jdbc, gate, kind, page, true);
            rows.stream().filter(row -> sealed(guard, kind, row, now)).map(Row::id).forEach(found::add);
        }
        return found;
    }
    /** Of these rows, those the server made and has not ended since, whatever the row itself says. */
    public static Set<String> standing(JdbcTemplate jdbc, String gate, Kind made, Kind ended, Collection<String> ids) {
        if (LedgerGuard.of(gate) == null || ids.isEmpty()) return new HashSet<>(ids);
        var standing = genuine(jdbc, gate, made, ids);
        if (!standing.isEmpty()) standing.removeAll(genuine(jdbc, gate, ended, List.copyOf(standing)));
        return standing;
    }

    /** Seals the row unless this account already had one: an address emptied by hand does not let another one take its place. */
    public static void sealFirst(JdbcTemplate jdbc, String gate, Kind kind, String id) {
        if (LedgerGuard.of(gate) != null && seals(jdbc, gate, kind, List.of(id), true).isEmpty()) seal(jdbc, gate, kind, id);
    }
    private static boolean sealed(LedgerGuard guard, Kind kind, Row row, Map<String, List<byte[]>> seals) {
        byte[] expected = guard.seal().row(kind.name(), row.id, row.figures);
        return seals.getOrDefault(row.id, List.of()).stream().anyMatch(one -> LedgerSeal.same(expected, one));
    }

    // ---- The authenticator of the administration ----

    /**
     * Whether this account may set up an authenticator: it never had one, or the last one was taken away by the server
     * (lost phone, removal from the team). Deleting the row in the database is not enough to set up another one.
     */
    public static boolean factorAllowed(JdbcTemplate jdbc, String gate, String account) {
        LedgerGuard guard = LedgerGuard.of(gate);
        if (guard == null) return true;
        int used = count(jdbc, gate, guard, Kind.FACTOR, account);
        return used == 0 || used == count(jdbc, gate, guard, Kind.FACTOR_RESET, account);
    }
    /** An authenticator has just been confirmed. */
    public static void factorConfirmed(JdbcTemplate jdbc, String gate, String account) {
        LedgerGuard guard = LedgerGuard.of(gate);
        if (guard != null) mark(jdbc, gate, guard, Kind.FACTOR, account, count(jdbc, gate, guard, Kind.FACTOR, account));
    }
    /** The authenticator was taken away by somebody allowed to: the next one may be set up. Safe to repeat. */
    public static void factorTaken(JdbcTemplate jdbc, String gate, String account) {
        LedgerGuard guard = LedgerGuard.of(gate);
        if (guard != null) factorTaken(jdbc, gate, guard, account);
    }
    private static void factorTaken(JdbcTemplate jdbc, String gate, LedgerGuard guard, String account) {
        int used = count(jdbc, gate, guard, Kind.FACTOR, account);
        for (int n = count(jdbc, gate, guard, Kind.FACTOR_RESET, account); n < used; n++) mark(jdbc, gate, guard, Kind.FACTOR_RESET, account, n);
    }
    private static void mark(JdbcTemplate jdbc, String gate, LedgerGuard guard, Kind kind, String account, int n) {
        insert(jdbc, gate, guard, kind, List.of(new Row(account, new Object[] { n })));
    }
    private static int count(JdbcTemplate jdbc, String gate, LedgerGuard guard, Kind kind, String account) {
        var seals = seals(jdbc, gate, kind, List.of(account), !reading()).getOrDefault(account, List.of());
        int n = 0;
        while (true) {
            byte[] expected = guard.seal().row(kind.name(), account, n);
            if (seals.stream().noneMatch(one -> LedgerSeal.same(expected, one))) return n;
            n++;
        }
    }

    // ---- First start ----

    /**
     * Seals every row as it stands: the very first time the server starts with seals, or when the person who holds the
     * server itself asks for it ({@link LedgerGuard#open}). Inside the caller's transaction.
     */
    static void everything(JdbcTemplate jdbc, String gate, LedgerGuard guard) {
        for (Kind kind : Kind.values()) {
            if (kind.table == null) continue;
            String after = "";
            while (true) {
                var page = jdbc.query(kind.select(kind.when + " AND " + kind.key + ">? ORDER BY " + kind.key + " LIMIT " + PAGE),
                        (rs, n) -> row(rs, kind), gate, after);
                insert(jdbc, gate, guard, kind, page);
                if (page.size() < PAGE) break;
                after = page.getLast().id;
            }
        }
        var active = new HashSet<>(jdbc.queryForList("SELECT account_id FROM admin_totp WHERE gate_hash=? AND state='active'", String.class, gate));
        var accounts = new HashSet<>(active);
        accounts.addAll(jdbc.queryForList("SELECT DISTINCT account_id FROM admin_grant WHERE gate_hash=?", String.class, gate));
        for (String account : accounts) {
            // An authenticator in the database is taken as set up; none, as taken away: so does the person who holds the
            // server give a new start to somebody whose phone is lost.
            if (!active.contains(account)) factorTaken(jdbc, gate, guard, account);
            else if (count(jdbc, gate, guard, Kind.FACTOR, account) == count(jdbc, gate, guard, Kind.FACTOR_RESET, account)) {
                mark(jdbc, gate, guard, Kind.FACTOR, account, count(jdbc, gate, guard, Kind.FACTOR, account));
            }
        }
    }

    // ---- Reading and writing ----

    private static List<Row> rows(JdbcTemplate jdbc, String gate, Kind kind, List<String> ids) {
        // The figures used by the caller were read under a lock: these must be the same ones, not an older picture of the row.
        return jdbc.query(kind.select(kind.key + " IN (" + marks(ids.size()) + ")" + (reading() ? "" : " FOR SHARE")), (rs, n) -> row(rs, kind),
                arguments(gate, ids));
    }
    private static boolean reading() {
        return !TransactionSynchronizationManager.isActualTransactionActive() || TransactionSynchronizationManager.isCurrentTransactionReadOnly();
    }
    private static Row row(java.sql.ResultSet rs, Kind kind) throws java.sql.SQLException {
        Object[] figures = new Object[kind.figures.size()];
        for (int i = 0; i < figures.length; i++) figures[i] = rs.getString(i + 2);
        return new Row(rs.getString(1), figures);
    }
    private static Map<String, List<byte[]>> seals(JdbcTemplate jdbc, String gate, Kind kind, List<String> ids, boolean locked) {
        var seals = new HashMap<String, List<byte[]>>();
        Object[] arguments = new Object[ids.size() + 2];
        arguments[0] = gate;
        arguments[1] = kind.name();
        for (int i = 0; i < ids.size(); i++) arguments[i + 2] = ids.get(i);
        jdbc.query("SELECT item_id,seal FROM money_seal WHERE gate_hash=? AND kind=? AND item_id IN (" + marks(ids.size()) + ")" + (locked ? " FOR SHARE" : ""),
                rs -> { seals.computeIfAbsent(rs.getString(1), id -> new ArrayList<>()).add(rs.getBytes(2)); }, arguments);
        return seals;
    }
    private static void insert(JdbcTemplate jdbc, String gate, LedgerGuard guard, Kind kind, List<Row> rows) {
        LocalDateTime now = LocalDateTime.ofInstant(Instant.now().truncatedTo(ChronoUnit.MICROS), ZoneOffset.UTC);
        jdbc.batchUpdate("INSERT IGNORE INTO money_seal (gate_hash,kind,item_id,seal,created_at) VALUES (?,?,?,?,?)", rows, PAGE, (statement, row) -> {
            statement.setString(1, gate);
            statement.setString(2, kind.name());
            statement.setString(3, row.id);
            statement.setBytes(4, guard.seal().row(kind.name(), row.id, row.figures));
            statement.setObject(5, now);
        });
    }
    private static String marks(int count) { return String.join(",", Collections.nCopies(count, "?")); }
    private static Object[] arguments(String gate, List<String> ids) {
        Object[] arguments = new Object[ids.size() + 1];
        arguments[0] = gate;
        for (int i = 0; i < ids.size(); i++) arguments[i + 1] = ids.get(i);
        return arguments;
    }
}
