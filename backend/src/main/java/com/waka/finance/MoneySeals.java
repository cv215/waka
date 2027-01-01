package com.waka.finance;

import java.time.Instant;
import java.time.LocalDateTime;
import java.time.ZoneOffset;
import java.time.temporal.ChronoUnit;
import java.util.ArrayList;
import java.util.Collection;
import java.util.Collections;
import java.util.EnumSet;
import java.util.HashMap;
import java.util.HashSet;
import java.util.List;
import java.util.Map;
import java.util.Set;
import java.util.function.Consumer;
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
        /** The paid return of something forgotten (K116): sealed at each price the server wrote. */
        RETURN("lost_item_return", "id", "price_xaf IS NOT NULL", "client_account_id", "driver_account_id", "price_xaf", "commission_xaf", "driver_xaf"),
        BONUS("referral_bonus", "id", "TRUE", "ride_id", "beneficiary_account_id", "amount_xaf"),
        REFERRER("referral_link", "account_id", "TRUE", "referrer_account_id"),
        /** An offer as it was asked for: what the second person reads is what they accept. */
        OFFER_ASKED("promotion", "id", "TRUE", "kind", "code", "discount_kind", "discount_value", "max_discount_xaf",
                "rides_per_client", "max_uses", "budget_xaf", "CAST(starts_at AS CHAR)", "CAST(ends_at AS CHAR)", "created_by"),
        /** Sealed once the offer may be used: created by the super administrator, or accepted by a second person. */
        OFFER("promotion", "id", "state NOT IN ('pending','refused')", "kind", "code", "discount_kind", "discount_value", "max_discount_xaf",
                "rides_per_client", "max_uses", "budget_xaf", "CAST(starts_at AS CHAR)", "CAST(ends_at AS CHAR)", "created_by"),
        /** What one person may use of the offer of a month (K88). */
        MONTHLY_OFFER("monthly_offer", "id", "TRUE", "promotion_id", "account_id", "discount_xaf", "rides"),
        REFUND("refund_request", "id", "TRUE", "incident_id", "reservation_kind", "voyage_reservation_id", "ride_reservation_id",
                "client_account_id", "driver_account_id", "amount_xaf", "fault", "decided_by"),
        /** Where the withdrawals of a person go, and the address that may change it. Only the last number counts. */
        PHONE("identity_account", "id", "phone_lookup_mac IS NOT NULL", "phone_lookup_mac"), PHONE_TURN(null, null, null),
        /** What opens the account. Only the last password counts: a former one put back by hand opens nothing. */
        PASSWORD("identity_account", "id", "password_hash IS NOT NULL", "password_hash"), PASSWORD_TURN(null, null, null),
        GOOGLE("identity_account", "id", "google_lookup_mac IS NOT NULL", "google_lookup_mac"),
        EMAIL("identity_account", "id", "email_lookup_mac IS NOT NULL", "email_lookup_mac"),
        /** The changes of address made by the person (K81): a former address put back by hand opens nothing. */
        EMAIL_TURN(null, null, null),
        /** The same address, once the person has proven it: it opens the administration to the founder and to somebody invited. */
        EMAIL_PROVEN("identity_account", "id", "email_lookup_mac IS NOT NULL AND email_verified_at IS NOT NULL", "email_lookup_mac"),
        /** The rights of the administration. */
        GRANT("admin_grant", "id", "TRUE", "account_id", "admin_function", "granted_by", "reason_code"),
        GRANT_ENDED("admin_grant", "id", "revoked_at IS NOT NULL"),
        INVITATION("admin_invitation", "id", "TRUE", "email_mac", "post", "post_level", "invited_by", "CAST(expires_at AS CHAR)"),
        INVITATION_CLOSED("admin_invitation", "id", "state<>'pending'"),
        /** K119. The commercial whose code the person invited as a prospector receives: never another one's. */
        PROSPECTOR_INVITED("admin_invitation", "id", "commercial_id IS NOT NULL", "commercial_id"),
        /** Only the last post counts: the one of a former chief, put back by hand, gives nothing. */
        POST("admin_staff_post", "account_id", "TRUE", "post", "post_level", "CAST(assigned_at AS CHAR)"), POST_TURN(null, null, null),
        /** K119. What the founder changed in what a post opens: a former setting put back by hand opens nothing. */
        POST_SETTING("admin_post_setting", "id", "TRUE", "added", "removed", "CAST(changed_at AS CHAR)"), POST_SETTING_TURN(null, null, null),
        /** K119. The rights a member on a break gets back, and who paused him: only the ones of his last break. */
        PAUSE("admin_staff_post", "account_id", "paused_at IS NOT NULL", "CAST(paused_at AS CHAR)", "COALESCE(paused_grants,'')", "COALESCE(paused_by,'')"), PAUSE_TURN(null, null, null),
        /** K119. Whose code it is: a prospector reads the names of the people who came with the code of his account only. */
        PROSPECTOR("commercial", "id", "account_id IS NOT NULL", "account_id"),
        /** With their tokens: one person's token moved to somebody else's row opens nothing. */
        DEVICE("admin_trusted_device", "id", "TRUE", "account_id", "token_hash", "previous_token_hash"),
        ADMIN_SESSION("admin_session", "id", "TRUE", "account_id", "base_session_id", "token_hash"),
        /** The results of the comparison with the provider. */
        COMPARISON("provider_check", "id", "TRUE", "provider", "CAST(from_at AS CHAR)", "CAST(to_at AS CHAR)", "state", "operations",
                "CAST(finished_at AS CHAR)"),
        GAP_CLOSED("provider_gap", "id", "closed_at IS NOT NULL", "closed_by", "close_reason"),
        /** The provider's rates somebody applied (K108): what a withdrawal costs. */
        PROVIDER_RATES("provider_rates", "id", "TRUE", "provider", "rates", "COALESCE(listed,'')", "applied_by", "CAST(applied_at AS CHAR)"),
        /** The authenticators of an account, counted (see {@link #factorAllowed}); no table of their own. */
        FACTOR(null, null, null), FACTOR_RESET(null, null, null),
        /** What the person who holds the server asked for in its settings, each request good once. */
        ROOT_ASKED(null, null, null);

        private final String table, key, when;
        private final List<String> figures;
        /** The figures told to the person who holds the server ({@link #look}); null: counted only. */
        private final int[] shown;
        /** The one of them that is money, added up; -1: none. */
        private final int money;
        Kind(String table, String key, String when, String... figures) {
            this.table = table;
            this.key = key;
            this.when = when;
            this.figures = List.of(figures);
            this.shown = switch (table == null ? "" : name()) {
                case "GRANT" -> new int[] { 1, 0, 2, 3 };
                case "POST" -> new int[] { 0, 1, 2 };
                case "INVITATION" -> new int[] { 1, 2, 3, 4 };
                case "OFFER" -> new int[] { 0, 2, 3, 7, 9 };
                case "MONTHLY_OFFER" -> new int[] { 0, 2, 3 };
                case "PAYMENT" -> new int[] { 1, 4 };
                case "REFUND" -> new int[] { 6 };
                case "BONUS" -> new int[] { 1, 2 };
                default -> null;
            };
            this.money = switch (name()) { case "PAYMENT" -> 5; case "REFUND" -> 6; case "BONUS" -> 2; default -> -1; };
        }
        /**
         * What may be sealed again after the first day. A reference, only once the money of its item has moved: on an item
         * still waiting it could be the one of another operation, and count its money a second time or give back money that
         * has left. The others of this kind are settled by FINANCE. An account is told apart by {@link #met}.
         */
        private String again() {
            return switch (this) {
                case PAYMENT_REFERENCE -> "EXISTS (SELECT 1 FROM ledger_entry l WHERE l.gate_hash=payment.gate_hash AND l.journal=CONCAT('payment:',payment.id))";
                case WITHDRAWAL_REFERENCE -> "(SELECT COALESCE(SUM(l.amount_xaf),0) FROM ledger_entry l WHERE l.gate_hash=withdrawal.gate_hash "
                        + "AND l.credit_account=CONCAT('payout:',withdrawal.id))<=(SELECT COALESCE(SUM(l.amount_xaf),0) FROM ledger_entry l "
                        + "WHERE l.gate_hash=withdrawal.gate_hash AND l.debit_account=CONCAT('payout:',withdrawal.id))";
                default -> null;
            };
        }
        /** The kind that counts the changes of this one, when only the last one counts. */
        private Kind turns() {
            return switch (this) { case PHONE -> PHONE_TURN; case PASSWORD -> PASSWORD_TURN; case POST -> POST_TURN;
                case POST_SETTING -> POST_SETTING_TURN; case PAUSE -> PAUSE_TURN; default -> null; };
        }
        /**
         * The address of an account keeps the seal it always had until the person changes it (K81): only then does its seal
         * carry the number of the change, so the accounts of before stay as they are.
         */
        private Kind changes() {
            return switch (this) { case EMAIL, EMAIL_PROVEN -> EMAIL_TURN; default -> null; };
        }
        private String select(String condition) {
            return "SELECT " + key + (figures.isEmpty() ? "" : "," + String.join(",", figures)) + " FROM " + table + " WHERE gate_hash=? AND " + condition;
        }
    }

    /** What opens an account, or says where its money goes. */
    private static final Set<Kind> OPENING = EnumSet.of(Kind.PHONE, Kind.PASSWORD, Kind.GOOGLE, Kind.EMAIL, Kind.EMAIL_PROVEN);
    private static final int PAGE = 500, LOOKED = 20;
    private record Row(String id, Object[] figures) {
        Row with(int turn) {
            Object[] all = java.util.Arrays.copyOf(figures, figures.length + 1);
            all[figures.length] = turn;
            return new Row(id, all);
        }
    }

    private MoneySeals() { }

    /** Seals the row as it has just been written, in the transaction that wrote it. */
    public static void seal(JdbcTemplate jdbc, String gate, Kind kind, String id) {
        LedgerGuard guard = LedgerGuard.of(gate);
        if (guard != null) insert(jdbc, gate, guard, kind, inTurn(jdbc, gate, guard, kind, rows(jdbc, gate, kind, List.of(id))));
    }

    /**
     * Seals what the server holds, without reading the row again: whatever somebody writes there at the same moment never
     * gets the seal.
     */
    public static void sealValues(JdbcTemplate jdbc, String gate, Kind kind, String id, String... figures) {
        LedgerGuard guard = LedgerGuard.of(gate);
        if (guard == null) return;
        if (figures.length != kind.figures.size()) throw new IllegalArgumentException("SEAL_FIGURES");
        insert(jdbc, gate, guard, kind, inTurn(jdbc, gate, guard, kind, List.of(new Row(id, java.util.Arrays.copyOf(figures, figures.length, Object[].class)))));
    }

    /** This account has none any more (a password or a post taken away): the last one, put back by hand, counts for nothing. */
    public static void sealNone(JdbcTemplate jdbc, String gate, Kind kind, String id) {
        LedgerGuard guard = LedgerGuard.of(gate);
        if (guard != null) mark(jdbc, gate, guard, kind.turns(), id, count(jdbc, gate, guard, kind.turns(), id));
    }

    /** Whether the server ever sealed, or somebody ever wrote, a seal of this kind: it has been used once. */
    public static boolean any(JdbcTemplate jdbc, String gate, Kind kind) {
        return LedgerGuard.of(gate) != null && !jdbc.queryForList("SELECT 1 FROM money_seal WHERE gate_hash=? AND kind=? LIMIT 1",
                Integer.class, gate, kind.name()).isEmpty();
    }

    /** Where only the last one counts, each new one takes the next number. */
    private static List<Row> inTurn(JdbcTemplate jdbc, String gate, LedgerGuard guard, Kind kind, List<Row> rows) {
        if (kind.changes() != null) return changed(jdbc, gate, guard, kind, rows);
        if (kind.turns() == null) return rows;
        var numbered = new ArrayList<Row>();
        for (Row row : rows) {
            int turn = count(jdbc, gate, guard, kind.turns(), row.id);
            mark(jdbc, gate, guard, kind.turns(), row.id, turn);
            numbered.add(row.with(turn + 1));
        }
        return numbered;
    }

    /** The rows as their seal is made: with the number of the last change of address, once there was one. */
    private static List<Row> changed(JdbcTemplate jdbc, String gate, LedgerGuard guard, Kind kind, List<Row> rows) {
        if (rows.isEmpty()) return rows;
        var changes = seals(jdbc, gate, kind.changes(), rows.stream().map(Row::id).toList(), !reading());
        return rows.stream().map(row -> asSealed(guard, kind, row, changes)).toList();
    }
    private static Row asSealed(LedgerGuard guard, Kind kind, Row row, Map<String, List<byte[]>> changes) {
        int change = count(guard, kind.changes(), row.id, changes.getOrDefault(row.id, List.of()));
        return change == 0 ? row : row.with(change);
    }

    /**
     * The person has just changed the address of their account, and proven the new one (K81): the seals of the former
     * address are worth nothing from now on, whoever puts it back.
     */
    public static void sealChangedAddress(JdbcTemplate jdbc, String gate, String account, String emailMac) {
        LedgerGuard guard = LedgerGuard.of(gate);
        if (guard == null) return;
        mark(jdbc, gate, guard, Kind.EMAIL_TURN, account, count(jdbc, gate, guard, Kind.EMAIL_TURN, account));
        sealValues(jdbc, gate, Kind.EMAIL, account, emailMac);
        sealValues(jdbc, gate, Kind.EMAIL_PROVEN, account, emailMac);
        // The version of before knows no number of change: without these two, brought back, it would refuse the account. Here
        // they count for nothing: an address that changed needs the seal with its number.
        List<Row> withoutNumber = List.of(new Row(account, new Object[] { emailMac }));
        insert(jdbc, gate, guard, Kind.EMAIL, withoutNumber);
        insert(jdbc, gate, guard, Kind.EMAIL_PROVEN, withoutNumber);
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
            if (kind.changes() != null) rows = changed(jdbc, gate, guard, kind, rows);
            if (kind.turns() != null) rows = rows.stream().map(row -> row.with(count(jdbc, gate, guard, kind.turns(), row.id))).toList();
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

    // ---- The sessions: their seal is on their own row, so that a request reads nothing more ----

    /** The seal of a session as the server opens it; null while nothing is sealed. */
    public static byte[] session(String gate, String id, String account, String tokenHash, String contextHash, String source, LocalDateTime until) {
        LedgerGuard guard = LedgerGuard.of(gate);
        return guard == null ? null : session(guard, id, account, tokenHash, contextHash, source, until);
    }
    /** Whether the server opened this session, for this account. */
    public static boolean sessionGenuine(String gate, byte[] seal, String id, String account, String tokenHash, String contextHash, String source,
            LocalDateTime until) {
        LedgerGuard guard = LedgerGuard.of(gate);
        return guard == null || LedgerSeal.same(session(guard, id, account, tokenHash, contextHash, source, until), seal);
    }
    private static byte[] session(LedgerGuard guard, String id, String account, String tokenHash, String contextHash, String source, LocalDateTime until) {
        return guard.seal().row("SESSION", id, account, tokenHash, contextHash, source, until.truncatedTo(ChronoUnit.MICROS));
    }
    /** The sessions open on the day the seals begin: nobody has to sign in again. */
    private static void sessions(JdbcTemplate jdbc, String gate, LedgerGuard guard) {
        record Open(String id, byte[] seal) { }
        String after = "";
        while (true) {
            var page = jdbc.query("SELECT id,account_id,token_hash,context_hash,source_kind,absolute_expires_at FROM identity_session "
                    + "WHERE gate_hash=? AND ended_at IS NULL AND id>? ORDER BY id LIMIT " + PAGE, (rs, n) -> new Open(rs.getString(1),
                    session(guard, rs.getString(1), rs.getString(2), rs.getString(3), rs.getString(4), rs.getString(5),
                            rs.getObject(6, LocalDateTime.class))), gate, after);
            jdbc.batchUpdate("UPDATE identity_session SET seal=? WHERE gate_hash=? AND id=?", page, PAGE, (statement, one) -> {
                statement.setBytes(1, one.seal);
                statement.setString(2, gate);
                statement.setString(3, one.id);
            });
            if (page.size() < PAGE) return;
            after = page.getLast().id;
        }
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
        if (guard == null) return;
        int used = count(jdbc, gate, guard, Kind.FACTOR, account);
        for (int n = count(jdbc, gate, guard, Kind.FACTOR_RESET, account); n < used; n++) mark(jdbc, gate, guard, Kind.FACTOR_RESET, account, n);
    }
    /** True the first time only: what was asked at that moment for this account is done once, however often the server starts. */
    public static boolean firstAsked(JdbcTemplate jdbc, String gate, String account, LocalDateTime asked) {
        LedgerGuard guard = LedgerGuard.of(gate);
        if (guard == null) return false;
        Row row = new Row(account, new Object[] { asked.truncatedTo(ChronoUnit.MINUTES).toString() });
        if (sealed(guard, Kind.ROOT_ASKED, row, seals(jdbc, gate, Kind.ROOT_ASKED, List.of(account), true))) return false;
        insert(jdbc, gate, guard, Kind.ROOT_ASKED, List.of(row));
        return true;
    }
    private static void mark(JdbcTemplate jdbc, String gate, LedgerGuard guard, Kind kind, String account, int n) {
        insert(jdbc, gate, guard, kind, List.of(new Row(account, new Object[] { n })));
    }
    private static int count(JdbcTemplate jdbc, String gate, LedgerGuard guard, Kind kind, String account) {
        return count(guard, kind, account, seals(jdbc, gate, kind, List.of(account), !reading()).getOrDefault(account, List.of()));
    }
    private static int count(LedgerGuard guard, Kind kind, String account, List<byte[]> seals) {
        int n = 0;
        while (true) {
            byte[] expected = guard.seal().row(kind.name(), account, n);
            if (seals.stream().noneMatch(one -> LedgerSeal.same(expected, one))) return n;
            n++;
        }
    }

    // ---- First start ----

    /**
     * Seals every row as it stands: the very first time the server starts with seals ({@code first}), or when the person
     * who holds the server itself asks for it ({@link LedgerGuard#open}). The second time, the sessions without a seal stay
     * without one: the people concerned sign in again. So do the accounts the server already knew: a password, a number or
     * an address changed since without it stays worth nothing, and the person asks for a new code by e-mail. So do the
     * provider's references of the payments and withdrawals still waiting. Inside the caller's transaction.
     */
    static void everything(JdbcTemplate jdbc, String gate, LedgerGuard guard, boolean first) {
        if (first) sessions(jdbc, gate, guard);
        accounts(jdbc, gate, guard);
        for (Kind kind : Kind.values()) {
            if (kind.table == null || OPENING.contains(kind)) continue;
            String which = first || kind.again() == null ? kind.when : kind.when + " AND " + kind.again(), after = "";
            while (true) {
                var page = jdbc.query(kind.select(which + " AND " + kind.key + ">? ORDER BY " + kind.key + " LIMIT " + PAGE),
                        (rs, n) -> row(rs, kind), gate, after);
                if (kind.turns() == null) insert(jdbc, gate, guard, kind, page); else lastOnes(jdbc, gate, guard, kind, page);
                if (page.size() < PAGE) break;
                after = page.getLast().id;
            }
        }
        // An authenticator in the database is taken as set up. One missing stays missing: it may have been erased by somebody who
        // wants to set up their own (a lost one has its own way, PersistentAdminService.forgetFounderFactor).
        for (String account : newFactors(jdbc, gate, guard)) mark(jdbc, gate, guard, Kind.FACTOR, account, count(jdbc, gate, guard, Kind.FACTOR, account));
    }
    private static List<String> newFactors(JdbcTemplate jdbc, String gate, LedgerGuard guard) {
        return jdbc.queryForList("SELECT account_id FROM admin_totp WHERE gate_hash=? AND state='active' ORDER BY account_id", String.class, gate).stream()
                .filter(account -> count(jdbc, gate, guard, Kind.FACTOR, account) == count(jdbc, gate, guard, Kind.FACTOR_RESET, account)).toList();
    }

    /** The accounts the server never sealed anything for, account by account. */
    private static void accounts(JdbcTemplate jdbc, String gate, LedgerGuard guard) {
        String after = "";
        while (true) {
            var page = jdbc.queryForList("SELECT id FROM identity_account WHERE gate_hash=? AND id>? ORDER BY id LIMIT " + PAGE, String.class, gate, after);
            var met = met(jdbc, gate, page);
            var unknown = page.stream().filter(id -> !met.contains(id)).toList();
            for (Kind kind : unknown.isEmpty() ? Set.<Kind>of() : OPENING) {
                var rows = jdbc.query(kind.select(kind.when + " AND " + kind.key + " IN (" + marks(unknown.size()) + ")"), (rs, n) -> row(rs, kind),
                        arguments(gate, unknown));
                if (kind.turns() == null) insert(jdbc, gate, guard, kind, rows); else lastOnes(jdbc, gate, guard, kind, rows);
            }
            if (page.size() < PAGE) return;
            after = page.getLast();
        }
    }
    /** Of these accounts, those that have any seal, even one put by hand: at worst the person asks for a new code. */
    private static Set<String> met(JdbcTemplate jdbc, String gate, List<String> accounts) {
        return accounts.isEmpty() ? Set.of() : new HashSet<>(jdbc.queryForList("SELECT DISTINCT item_id FROM money_seal WHERE gate_hash=? AND kind IN "
                + "('PHONE','PHONE_TURN','PASSWORD','PASSWORD_TURN','GOOGLE','EMAIL','EMAIL_TURN','EMAIL_PROVEN') AND item_id IN (" + marks(accounts.size()) + ")",
                String.class, arguments(gate, accounts)));
    }

    /**
     * What {@link #everything} would take for true although the server did not write it: for the person who holds the server,
     * before they decide. Counts, and for what gives rights or money the rows themselves; never a name nor an address.
     * {@code each} receives every row that would be sealed, shown or not: a second reading must find the very same ones.
     */
    static List<String> look(JdbcTemplate jdbc, String gate, LedgerGuard guard, boolean first, Consumer<byte[]> each) {
        var told = new ArrayList<String>();
        for (Kind kind : Kind.values()) {
            if (kind.table == null) continue;
            String after = "";
            int all = 0, without = 0, left = 0;
            long money = 0;
            while (true) {
                var page = jdbc.query(kind.select(kind.when + " AND " + kind.key + ">? ORDER BY " + kind.key + " LIMIT " + PAGE),
                        (rs, n) -> row(rs, kind), gate, after);
                var ids = page.stream().map(Row::id).toList();
                var known = ids.isEmpty() ? Map.<String, List<byte[]>>of() : seals(jdbc, gate, kind, ids, false);
                Kind counted = kind.changes() != null ? kind.changes() : kind.turns();
                var turns = ids.isEmpty() || counted == null ? Map.<String, List<byte[]>>of() : seals(jdbc, gate, counted, ids, false);
                var stays = OPENING.contains(kind) ? met(jdbc, gate, ids) : new HashSet<String>();
                if (!first && kind.again() != null && !ids.isEmpty()) {
                    stays.addAll(ids);
                    jdbc.query(kind.select(kind.key + " IN (" + marks(ids.size()) + ") AND " + kind.again()), (rs, n) -> rs.getString(1),
                            arguments(gate, ids)).forEach(stays::remove);
                }
                for (Row row : page) {
                    all++;
                    Row asSealed = kind.changes() != null ? asSealed(guard, kind, row, turns)
                            : kind.turns() == null ? row : row.with(count(guard, kind.turns(), row.id, turns.getOrDefault(row.id, List.of())));
                    if (sealed(guard, kind, asSealed, known)) continue;
                    without++;
                    if (stays.contains(row.id)) left++; else each.accept(guard.seal().row(kind.name(), row.id, row.figures));
                    if (kind.money >= 0) money += Long.parseLong((String) row.figures[kind.money]);
                    if (without <= LOOKED && kind.shown != null) told.add(kind.name() + " sans_sceau " + shown(kind, row));
                }
                if (page.size() < PAGE) break;
                after = page.getLast().id;
            }
            if (without > 0) told.add(kind.name() + " lignes=" + all + " sans_sceau=" + without + (left > 0 ? " laisses=" + left : "")
                    + (kind.money >= 0 ? " montant_xaf=" + money : ""));
        }
        for (String account : newFactors(jdbc, gate, guard)) {
            told.add("FACTOR sans_sceau " + account.substring(0, 8));
            each.accept(guard.seal().row("FACTOR", account));
        }
        return told;
    }
    private static String shown(Kind kind, Row row) {
        var text = new StringBuilder(row.id.substring(0, Math.min(8, row.id.length())));
        for (int i : kind.shown) {
            String value = String.valueOf(row.figures[i]);
            // Only words, numbers and dates of ours: what somebody wrote there by hand is not repeated in the journal.
            text.append(' ').append(!value.matches("[A-Za-z0-9_:. -]{1,40}") ? "?" : value.length() == 36 ? value.substring(0, 8) : value);
        }
        return text.toString();
    }

    /** The rows that already are the last ones stay so; the others take the next number. */
    private static void lastOnes(JdbcTemplate jdbc, String gate, LedgerGuard guard, Kind kind, List<Row> page) {
        if (page.isEmpty()) return;
        var ids = page.stream().map(Row::id).toList();
        var turns = seals(jdbc, gate, kind.turns(), ids, false);
        var known = seals(jdbc, gate, kind, ids, false);
        var marks = new ArrayList<Row>();
        var next = new ArrayList<Row>();
        for (Row row : page) {
            int turn = count(guard, kind.turns(), row.id, turns.getOrDefault(row.id, List.of()));
            if (turn > 0 && sealed(guard, kind, row.with(turn), known)) continue;
            marks.add(new Row(row.id, new Object[] { turn }));
            next.add(row.with(turn + 1));
        }
        insert(jdbc, gate, guard, kind.turns(), marks);
        insert(jdbc, gate, guard, kind, next);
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
