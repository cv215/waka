package com.waka.finance;

import com.waka.finance.PaymentProvider.Operation;
import com.waka.finance.PaymentProvider.ProviderUnavailable;
import com.waka.finance.PaymentProvider.State;
import com.waka.finance.PaymentProvider.Status;
import java.time.Clock;
import java.time.Duration;
import java.time.Instant;
import java.time.LocalDateTime;
import java.time.ZoneOffset;
import java.time.temporal.ChronoUnit;
import java.util.ArrayList;
import java.util.HashMap;
import java.util.HashSet;
import java.util.LinkedHashMap;
import java.util.List;
import java.util.Map;
import java.util.Objects;
import java.util.Set;
import java.util.UUID;
import org.springframework.dao.DuplicateKeyException;
import org.springframework.jdbc.core.JdbcTemplate;
import org.springframework.jdbc.core.RowMapper;
import org.springframework.jdbc.support.GeneratedKeyHolder;

/**
 * Founder, 16 December 2026: every night, what Ouimoon wrote down is compared with what the provider really did, in both
 * directions. It only reads the provider and only writes the differences it finds, each one once. No money moves and
 * nobody's balance changes: a person decides.
 *
 * <p>The last hour is left out (operations still under way). Each comparison goes back three days, or to a day before the
 * last successful one when that is longer, at most thirty days; the very first one, thirty days. A difference is asked
 * again to the provider, one by one, before it is written: a payment settled during the comparison is not a difference.
 * Either the whole list is read or the comparison counts as failed.
 */
public final class ProviderReconciliation {
    static final Duration SETTLED = Duration.ofHours(1), REACH = Duration.ofDays(3), FIRST_REACH = Duration.ofDays(30);
    /** Our clock and the provider's may differ a little at both ends of the period. */
    private static final Duration EDGE = Duration.ofMinutes(15);
    private static final int MAX_PAGES = 300;
    /** New differences written in one comparison; the next one writes the others. */
    static final int MAX_GAPS = 200;
    private static final int PAST_PAGES = 50;

    /** The kinds of difference, in the words of the administration's « Argent » page. */
    public enum Kind {
        /** Money came in or went out at the provider without any payment or withdrawal of Ouimoon. */
        UNKNOWN_IN, UNKNOWN_OUT,
        /** Received by the provider, never counted here; or counted here, never received by the provider. */
        RECEIVED_NOT_CREDITED, CREDITED_NOT_RECEIVED,
        /** A withdrawal paid by the provider and also given back; or marked as sent though the provider did not pay it. */
        SENT_AND_GIVEN_BACK, MARKED_SENT_NOT_SENT,
        AMOUNT_DIFFERS,
        /** A line of the ledger says money came from the provider, and no payment says so. */
        LEDGER_WITHOUT_OPERATION
    }
    /** {@code operations} compared, {@code gaps} written now; {@code complete} is false when some are left for the next one. */
    public record Result(int operations, int gaps, boolean complete) { }
    /** A comparison as this server wrote it down. */
    record Past(Instant to, Instant finishedAt, int operations) { }

    private record Gap(Kind kind, String reference, String itemKind, String itemId, Long ours, Long theirs, Instant at) { }
    private record Item(boolean payment, String id, String reference, String state, String provider, long amount, Instant at) { }
    private static final RowMapper<Item> PAYMENT = (rs, n) -> new Item(true, rs.getString("id"), rs.getString("provider_reference"), rs.getString("state"),
            rs.getString("provider"), rs.getLong("charged_xaf"), instant(rs.getObject("created_at", LocalDateTime.class)));
    private static final RowMapper<Item> WITHDRAWAL = (rs, n) -> new Item(false, rs.getString("id"), rs.getString("provider_reference"), rs.getString("state"),
            rs.getString("provider"), rs.getLong("amount_xaf"), instant(rs.getObject("created_at", LocalDateTime.class)));

    private final JdbcTemplate jdbc;
    private final String gate;
    private final PaymentProvider provider;
    private final Clock clock;

    public ProviderReconciliation(JdbcTemplate jdbc, String gate, PaymentProvider provider, Clock clock) {
        this.jdbc = Objects.requireNonNull(jdbc);
        this.gate = Objects.requireNonNull(gate);
        this.provider = Objects.requireNonNull(provider);
        this.clock = Objects.requireNonNull(clock);
    }

    String provider() { return provider.name(); }

    /** Null when the provider does not list its operations. One at a time; nothing is kept open in the database meanwhile. */
    public synchronized Result run() throws ProviderUnavailable {
        Instant to = clock.instant().truncatedTo(ChronoUnit.SECONDS).minus(SETTLED), from = from(to);
        Result result;
        try {
            result = compare(from, to);
        } catch (ProviderUnavailable | RuntimeException failure) {
            remember(from, to, "failed", 0, 0);
            throw failure;
        }
        if (result != null) remember(from, to, result.complete ? "ok" : "partial", result.operations, result.gaps);
        return result;
    }

    /** The latest comparison in this state, or the oldest one; null when there is none. One put by hand counts for nothing. */
    Past past(String state, boolean oldest) {
        record Row(long id, Past past) { }
        Long after = null;
        // Page after page: results put by hand in great number do not hide the real one.
        for (int page = 0; page < PAST_PAGES; page++) {
            var arguments = new ArrayList<Object>(List.of(gate, provider.name(), state));
            if (after != null) arguments.add(after);
            var rows = jdbc.query("SELECT id,to_at,finished_at,operations FROM provider_check WHERE gate_hash=? AND provider=? AND state=? "
                    + (after == null ? "" : oldest ? "AND id>? " : "AND id<? ") + "ORDER BY id " + (oldest ? "" : "DESC ") + "LIMIT 200",
                    (rs, n) -> new Row(rs.getLong(1), new Past(instant(rs.getObject(2, LocalDateTime.class)),
                    instant(rs.getObject(3, LocalDateTime.class)), rs.getInt(4))), arguments.toArray());
            var genuine = MoneySeals.genuine(jdbc, gate, MoneySeals.Kind.COMPARISON, rows.stream().map(row -> String.valueOf(row.id)).toList());
            for (Row row : rows) if (genuine.contains(String.valueOf(row.id))) return row.past;
            if (rows.size() < 200) return null;
            after = rows.getLast().id;
        }
        return null;
    }

    private Instant from(Instant to) {
        Past last = past("ok", false);
        Instant usual = to.minus(REACH), first = to.minus(FIRST_REACH);
        if (last == null) return first;
        Instant resumed = last.to.minus(Duration.ofDays(1));
        return resumed.isBefore(first) ? first : resumed.isBefore(usual) ? resumed : usual;
    }

    private Result compare(Instant from, Instant to) throws ProviderUnavailable {
        Map<String, Operation> theirs = list(from, to);
        if (theirs == null) return null;
        Map<String, Long> credited = credited(from, to);
        var gaps = new LinkedHashMap<String, Gap>();
        var compared = new HashSet<String>();
        boolean confirmedOutsideTheList = false;

        // 1. What we count as received or sent, and the provider does not list.
        for (Item ours : ours(from.plus(EDGE), to.minus(EDGE))) {
            boolean counted = "succeeded".equals(ours.state) || ours.payment && credited.getOrDefault("payment:" + ours.id, 0L) > 0;
            if (!counted || ours.reference != null && theirs.containsKey(ours.reference)) continue;
            compared.add(ours.id);
            Gap gap = confirm(ours, null);
            if (gap == null) confirmedOutsideTheList = true;
            add(gaps, gap);
        }
        // 2. What the provider lists, against our payments and withdrawals.
        int known = 0;
        for (Operation operation : theirs.values()) {
            Item ours = byReference(operation);
            if (ours != null) { known++; compared.add(ours.id); }
            if (gap(ours, operation.state(), operation.amountXaf(), operation) != null) add(gaps, confirm(ours, operation));
        }
        // The provider confirms our payments one by one and lists none of them: its list speaks of something else.
        if (confirmedOutsideTheList && known == 0 && !theirs.isEmpty()) throw new ProviderUnavailable("RECONCILIATION_LIST");
        // 3. The lines of the ledger saying that money came from the provider.
        for (String journal : credited.keySet()) {
            if (journal.startsWith(LedgerGuard.CORRECTION_JOURNAL)) continue;
            String id = journal.startsWith("payment:") ? journal.substring("payment:".length()) : null;
            if (id != null && compared.contains(id)) continue;
            Item ours = id == null ? null : first(trusted(jdbc.query("SELECT * FROM payment WHERE gate_hash=? AND id=?", PAYMENT, gate, id)));
            if (ours == null || !"succeeded".equals(ours.state) || !provider.name().equals(ours.provider)) {
                add(gaps, new Gap(Kind.LEDGER_WITHOUT_OPERATION, journal.length() > 100 ? journal.substring(0, 100) : journal,
                        ours == null ? null : "payment", ours == null ? null : ours.id, credited.get(journal), null, to));
            } else {
                add(gaps, confirm(ours, null));
            }
        }
        int written = 0;
        for (Gap gap : gaps.values()) {
            // The others are written by the next comparison, which starts from the same day.
            if (written >= MAX_GAPS) return new Result(theirs.size(), written, false);
            if (write(gap)) written++;
        }
        return new Result(theirs.size(), written, true);
    }

    /** The provider's whole list for the period, by reference, or null when it has none. */
    private Map<String, Operation> list(Instant from, Instant to) throws ProviderUnavailable {
        var all = new LinkedHashMap<String, Operation>();
        Set<String> read = new HashSet<>();
        String next = null;
        for (int page = 0; page < MAX_PAGES; page++) {
            var answer = provider.operations(from, to, next);
            if (answer == null) return null;
            for (Operation one : answer.operations()) all.putIfAbsent(one.reference(), one);
            next = answer.next();
            if (next == null) return all;
            if (!read.add(next)) break;
        }
        throw new ProviderUnavailable("RECONCILIATION_PAGES");
    }

    /** What the ledger says came from the provider during the period, by journal. */
    private Map<String, Long> credited(Instant from, Instant to) {
        var credited = new HashMap<String, Long>();
        LedgerGuard guard = LedgerGuard.of(gate);
        jdbc.query("SELECT journal,SUM(amount_xaf) FROM ledger_entry WHERE gate_hash=? AND debit_account=? AND id>? AND created_at BETWEEN ? AND ? GROUP BY journal",
                rs -> { credited.put(rs.getString(1), rs.getLong(2)); }, gate, "provider:" + provider.name(), guard == null ? 0 : guard.before(from),
                sql(from), sql(to));
        return credited;
    }

    private List<Item> ours(Instant from, Instant to) {
        var items = new ArrayList<>(jdbc.query("SELECT * FROM payment WHERE gate_hash=? AND provider=? AND created_at BETWEEN ? AND ?",
                PAYMENT, gate, provider.name(), sql(from), sql(to)));
        items.addAll(jdbc.query("SELECT * FROM withdrawal WHERE gate_hash=? AND provider=? AND created_at BETWEEN ? AND ?",
                WITHDRAWAL, gate, provider.name(), sql(from), sql(to)));
        return trusted(items);
    }
    /** The operation belongs to the one item the provider gave this reference for: the same one is never counted twice. */
    private Item byReference(Operation operation) {
        return first(trusted(operation.incoming()
                ? jdbc.query("SELECT * FROM payment WHERE gate_hash=? AND provider_reference=?", PAYMENT, gate, operation.reference())
                : jdbc.query("SELECT * FROM withdrawal WHERE gate_hash=? AND provider_reference=?", WITHDRAWAL, gate, operation.reference()))
                .stream().filter(item -> operation.reference().equals(item.reference)).toList());
    }
    /** A reference the provider did not give for the item is replaced by our own. */
    private List<Item> trusted(List<Item> items) {
        var genuine = new HashSet<String>();
        for (boolean payment : new boolean[] { true, false }) {
            genuine.addAll(MoneySeals.genuine(jdbc, gate, payment ? MoneySeals.Kind.PAYMENT_REFERENCE : MoneySeals.Kind.WITHDRAWAL_REFERENCE,
                    items.stream().filter(item -> item.payment == payment && item.reference != null).map(Item::id).toList()));
        }
        return items.stream().map(item -> item.reference == null || genuine.contains(item.id) ? item
                : new Item(item.payment, item.id, item.id, item.state, item.provider, item.amount, item.at)).toList();
    }

    /** The difference, if it is still there once our row is read again and the provider asked about this one alone. */
    private Gap confirm(Item before, Operation listed) throws ProviderUnavailable {
        Item ours = before == null ? byReference(listed) : first(trusted(jdbc.query("SELECT * FROM " + (before.payment ? "payment" : "withdrawal")
                + " WHERE gate_hash=? AND id=?", before.payment ? PAYMENT : WITHDRAWAL, gate, before.id)));
        String reference = listed != null ? listed.reference() : ours == null ? null : ours.reference;
        boolean incoming = listed != null ? listed.incoming() : ours != null && ours.payment;
        State state = listed == null ? State.PENDING : listed.state();
        Long amount = listed == null ? null : listed.amountXaf();
        if (reference != null) {
            Status now;
            try {
                now = incoming ? provider.payment(reference) : provider.transfer(reference);
            } catch (IllegalArgumentException unreadable) {
                now = new Status(State.FAILED, null, null); // no reference of this provider: somebody else wrote it
            } catch (ProviderUnavailable silent) {
                // An operation that is not ours (a top-up made at the provider's) may not be readable alone: its list is enough.
                if (ours != null) throw silent;
                now = new Status(State.PENDING, null, null);
            }
            if (now.state() != State.PENDING) { state = now.state(); amount = now.amountXaf() == null ? amount : now.amountXaf(); }
        }
        return gap(ours, state, amount, listed);
    }

    /** {@code ours} is null when the provider's operation belongs to no payment or withdrawal; {@code listed} then is not. */
    private Gap gap(Item ours, State state, Long theirs, Operation listed) {
        boolean done = state == State.SUCCEEDED;
        if (ours == null) {
            return !done || listed == null ? null : new Gap(listed.incoming() ? Kind.UNKNOWN_IN : Kind.UNKNOWN_OUT, listed.reference(), null, null, null,
                    theirs, listed.createdAt());
        }
        // Already in front of FINANCE: an amount that did not match, and nothing counted. The word alone, written by hand on a
        // payment already counted or on a withdrawal, hides nothing.
        if ("review".equals(ours.state) && ours.payment && received(ours.id) == 0) return null;
        Kind kind;
        long counted;
        if (ours.payment) {
            counted = received(ours.id);
            boolean claimed = counted > 0 || "succeeded".equals(ours.state);
            kind = done ? counted == 0 ? Kind.RECEIVED_NOT_CREDITED : theirs == null || theirs != counted ? Kind.AMOUNT_DIFFERS : null
                    : claimed ? Kind.CREDITED_NOT_RECEIVED : null;
        } else {
            counted = ours.amount;
            kind = done ? "failed".equals(ours.state) ? Kind.SENT_AND_GIVEN_BACK : theirs == null || theirs != counted ? Kind.AMOUNT_DIFFERS : null
                    : "succeeded".equals(ours.state) ? Kind.MARKED_SENT_NOT_SENT : null;
        }
        return kind == null ? null : new Gap(kind, ours.reference == null ? ours.id : ours.reference, ours.payment ? "payment" : "withdrawal", ours.id,
                counted, theirs, ours.at);
    }
    private long received(String payment) {
        Long sum = jdbc.queryForObject("SELECT COALESCE(SUM(amount_xaf),0) FROM ledger_entry WHERE gate_hash=? AND journal=? AND debit_account=?",
                Long.class, gate, "payment:" + payment, "provider:" + provider.name());
        return sum == null ? 0 : sum;
    }

    private static void add(Map<String, Gap> gaps, Gap gap) { if (gap != null) gaps.putIfAbsent(gap.kind + ":" + gap.reference, gap); }

    /** False when it was already known, whether somebody has closed it or not. */
    private boolean write(Gap gap) {
        try {
            jdbc.update("INSERT INTO provider_gap (gate_hash,id,provider,kind,reference,item_kind,item_id,ours_xaf,theirs_xaf,occurred_at,found_at) "
                    + "VALUES (?,?,?,?,?,?,?,?,?,?,?)", gate, UUID.randomUUID().toString(), provider.name(), gap.kind.name(), gap.reference, gap.itemKind,
                    gap.itemId, gap.ours, gap.theirs, sql(gap.at), sql(clock.instant().truncatedTo(ChronoUnit.MICROS)));
            return true;
        } catch (DuplicateKeyException known) { return false; }
    }
    private void remember(Instant from, Instant to, String state, int operations, int gaps) {
        var id = new GeneratedKeyHolder();
        jdbc.update(connection -> {
            var insert = connection.prepareStatement("INSERT INTO provider_check (gate_hash,provider,from_at,to_at,state,operations,new_gaps,finished_at) "
                    + "VALUES (?,?,?,?,?,?,?,?)", java.sql.Statement.RETURN_GENERATED_KEYS);
            Object[] values = { gate, provider.name(), sql(from), sql(to), state, operations, gaps, sql(clock.instant().truncatedTo(ChronoUnit.MICROS)) };
            for (int i = 0; i < values.length; i++) insert.setObject(i + 1, values[i]);
            return insert;
        }, id);
        MoneySeals.seal(jdbc, gate, MoneySeals.Kind.COMPARISON, String.valueOf(Objects.requireNonNull(id.getKey()).longValue()));
    }
    private static <T> T first(List<T> rows) { return rows.isEmpty() ? null : rows.getFirst(); }
    private static LocalDateTime sql(Instant value) { return LocalDateTime.ofInstant(value, ZoneOffset.UTC); }
    private static Instant instant(LocalDateTime value) { return value == null ? null : value.toInstant(ZoneOffset.UTC); }
    @Override public String toString() { return "ProviderReconciliation[REDACTED]"; }
}
