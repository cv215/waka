package com.waka.finance;

import java.time.Instant;
import java.time.LocalDateTime;
import java.time.ZoneOffset;
import java.util.HashSet;
import java.util.LinkedHashMap;
import java.util.List;
import java.util.Map;
import org.springframework.jdbc.core.JdbcTemplate;

/**
 * R14 ledger: every movement is one line debiting one account and crediting another of the same amount,
 * so money is never created or lost. A balance is what an account received minus what it gave. Lines are
 * grouped in a journal whose name makes a repeat impossible (unique journal and line). Called inside the
 * caller's transaction, under the caller's locks.
 *
 * Accounts: {@code acct:<account>} the WAKA credit of a person (top-ups, refunds, late payments);
 * {@code earn:<account>} the earnings of a driver or sponsor (withdrawn at a lower fee);
 * {@code hold:<kind>:<id>} money paid for a service not yet delivered; {@code payout:<id>} a withdrawal
 * on its way; {@code provider:<name>} money held at the payment provider; {@code waka:revenue}.
 *
 * Since 16 December 2026 each line carries a seal only the server can make ({@link LedgerSeal}); {@link LedgerGuard}
 * checks them every night and before each withdrawal. A line without one, added by hand in the database, is never worth
 * anything: it cannot be spent ({@link #spendable}), and it does not stop the server from writing its own.
 */
public final class Ledger {
    public static final String REVENUE = "waka:revenue";
    public record Line(String debit, String credit, long amountXaf) { }

    private Ledger() { }

    public static String account(String accountId) { return "acct:" + accountId; }
    public static String earnings(String accountId) { return "earn:" + accountId; }
    public static String hold(String kind, String id) { return "hold:" + kind + ":" + id; }

    /** Posts the lines once; zero amounts are skipped. A journal already posted is left as it is. */
    public static boolean post(JdbcTemplate jdbc, String gate, String journal, Instant now, List<Line> lines) {
        return post(jdbc, gate, journal, now, lines, true);
    }

    /**
     * {@code genuine}: whether the figures come from rows as the server wrote them ({@link MoneySeals}). When they do not,
     * the lines are written without a seal: the service goes on, but this money can be neither spent nor withdrawn, and the
     * super administrator decides what it is worth ({@link LedgerGuard#reopen}).
     */
    public static boolean post(JdbcTemplate jdbc, String gate, String journal, Instant now, List<Line> lines, boolean genuine) {
        LedgerGuard guard = LedgerGuard.of(gate);
        var taken = new HashSet<Integer>();
        if (guard == null) {
            Integer existing = jdbc.queryForObject("SELECT COUNT(*) FROM ledger_entry WHERE gate_hash=? AND journal=?", Integer.class, gate, journal);
            if (existing != null && existing > 0) return false;
        } else {
            var written = guard.journal(journal);
            if (written.stream().anyMatch(LedgerGuard.Written::genuine) || !genuine && !written.isEmpty()) return false;
            // Lines added by hand under the name of a journal to come: they never take its place.
            written.forEach(line -> taken.add(line.lineNo()));
            if (!genuine || !taken.isEmpty()) guard.doubt();
        }
        int lineNo = 0;
        LedgerSeal seal = guard == null || !genuine ? null : guard.seal();
        // Whole microseconds, as the column keeps them: the seal covers the date exactly as it will be read back.
        LocalDateTime at = LocalDateTime.ofInstant(now.truncatedTo(java.time.temporal.ChronoUnit.MICROS), ZoneOffset.UTC);
        for (Line line : lines) {
            if (line.amountXaf() < 0) throw new IllegalArgumentException("LEDGER_NEGATIVE");
            if (line.amountXaf() == 0) continue;
            do lineNo++; while (taken.contains(lineNo));
            jdbc.update("INSERT INTO ledger_entry (gate_hash,journal,line_no,debit_account,credit_account,amount_xaf,created_at,seal) VALUES (?,?,?,?,?,?,?,?)",
                    gate, journal, lineNo, line.debit(), line.credit(), line.amountXaf(), at,
                    seal == null ? null : seal.line(journal, lineNo, line.debit(), line.credit(), line.amountXaf(), at));
        }
        return true;
    }

    public static long balance(JdbcTemplate jdbc, String gate, String account) {
        Long in = jdbc.queryForObject("SELECT COALESCE(SUM(amount_xaf),0) FROM ledger_entry WHERE gate_hash=? AND credit_account=?", Long.class, gate, account);
        Long out = jdbc.queryForObject("SELECT COALESCE(SUM(amount_xaf),0) FROM ledger_entry WHERE gate_hash=? AND debit_account=?", Long.class, gate, account);
        return in - out;
    }

    /** What may leave an account: only the lines the server wrote count as received, every line counts as given. */
    public static long spendable(JdbcTemplate jdbc, String gate, String account) {
        LedgerGuard guard = LedgerGuard.of(gate);
        if (guard == null) return balance(jdbc, gate, account);
        Long out = jdbc.queryForObject("SELECT COALESCE(SUM(amount_xaf),0) FROM ledger_entry WHERE gate_hash=? AND debit_account=?", Long.class, gate, account);
        return guard.received(account, null) - out;
    }

    /** What is still kept for a ride or a seat, as the server wrote it: a line added by hand does not make it look shared out. */
    public static long held(JdbcTemplate jdbc, String gate, String account) {
        LedgerGuard guard = LedgerGuard.of(gate);
        return guard == null ? balance(jdbc, gate, account) : guard.held(account);
    }

    /** What an account received since the beginning, without what came from {@code except}. */
    public static long entered(JdbcTemplate jdbc, String gate, String account, String except) {
        LedgerGuard guard = LedgerGuard.of(gate);
        if (guard != null) return guard.received(account, except);
        Long in = jdbc.queryForObject("SELECT COALESCE(SUM(amount_xaf),0) FROM ledger_entry WHERE gate_hash=? AND credit_account=? AND debit_account<>?",
                Long.class, gate, account, except);
        return in == null ? 0 : in;
    }

    /** One line an account took part in, with the journal it belongs to. */
    public record Movement(String journal, String debit, String credit, long amountXaf) { }

    /** Every line of one account as the server wrote it, oldest first, for a summary to read: nothing is decided from it. */
    public static List<Movement> movements(JdbcTemplate jdbc, String gate, String account) {
        LedgerGuard guard = LedgerGuard.of(gate);
        if (guard != null) return guard.movements(account);
        return jdbc.query("SELECT id,journal,debit_account,credit_account,amount_xaf FROM ledger_entry WHERE gate_hash=? AND credit_account=? UNION ALL "
                + "SELECT id,journal,debit_account,credit_account,amount_xaf FROM ledger_entry WHERE gate_hash=? AND debit_account=? ORDER BY id",
                (rs, n) -> new Movement(rs.getString(2), rs.getString(3), rs.getString(4), rs.getLong(5)), gate, account, gate, account);
    }

    /** The lines of a journal as the server wrote them; empty when it wrote none. */
    public static List<Line> lines(JdbcTemplate jdbc, String gate, String journal) {
        LedgerGuard guard = LedgerGuard.of(gate);
        if (guard != null) return guard.journal(journal).stream().filter(LedgerGuard.Written::genuine).map(LedgerGuard.Written::line).toList();
        return jdbc.query("SELECT debit_account,credit_account,amount_xaf FROM ledger_entry WHERE gate_hash=? AND journal=? ORDER BY line_no",
                (rs, n) -> new Line(rs.getString(1), rs.getString(2), rs.getLong(3)), gate, journal);
    }

    /** What {@code journal} took out of {@code from}, every line counted as {@link #spendable} counts what an account gave. */
    public static long given(JdbcTemplate jdbc, String gate, String journal, String from) {
        Long given = jdbc.queryForObject("SELECT COALESCE(SUM(amount_xaf),0) FROM ledger_entry WHERE gate_hash=? AND journal=? AND debit_account=?",
                Long.class, gate, journal, from);
        return given == null ? 0 : given;
    }
    /** The part of a seat paid to its driver at boarding, and the same taken back when the passenger is refunded. */
    public static String advance(String hold) { return "advance:" + hold; }
    public static String advanceBack(String hold) { return "advance-back:" + hold; }

    /** The lines the server wrote in all the journals whose name begins so ({@code refund:ride:<id>:}). */
    public static List<Line> linesUnder(JdbcTemplate jdbc, String gate, String beginning) {
        return jdbc.queryForList("SELECT DISTINCT journal FROM ledger_entry WHERE gate_hash=? AND journal LIKE CONCAT(?,'%')", String.class, gate, beginning)
                .stream().flatMap(journal -> lines(jdbc, gate, journal).stream()).toList();
    }

    /**
     * Ends the hold of a service: its whole balance goes to the given accounts (refund, driver, WAKA).
     * Without a hold (never paid) nothing moves. The parts must add up to the hold exactly; anything else
     * is a programming error and aborts the caller's transaction.
     */
    public static void release(JdbcTemplate jdbc, String gate, String hold, Instant now, Map<String, Long> parts) {
        release(jdbc, gate, hold, now, parts, true);
    }

    /** {@code genuine} as for {@link #post}; a hold filled by hand gives nothing that can be spent either. */
    public static void release(JdbcTemplate jdbc, String gate, String hold, Instant now, Map<String, Long> parts, boolean genuine) {
        long held = balance(jdbc, gate, hold);
        if (held == 0) return;
        long worth = spendable(jdbc, gate, hold);
        long total = parts.values().stream().mapToLong(Long::longValue).sum();
        if (total != held && total != worth) throw new IllegalStateException("LEDGER_RELEASE_MISMATCH");
        post(jdbc, gate, "release:" + hold, now, parts.entrySet().stream().map(e -> new Line(hold, e.getKey(), e.getValue())).toList(),
                genuine && total == worth);
    }

    /** Ordered parts, for {@link #release}. */
    public static Map<String, Long> parts(Object... accountAndAmount) {
        Map<String, Long> parts = new LinkedHashMap<>();
        for (int i = 0; i < accountAndAmount.length; i += 2) {
            parts.merge((String) accountAndAmount[i], ((Number) accountAndAmount[i + 1]).longValue(), Long::sum);
        }
        return parts;
    }
}
