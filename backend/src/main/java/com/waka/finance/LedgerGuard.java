package com.waka.finance;

import java.security.MessageDigest;
import java.security.NoSuchAlgorithmException;
import java.time.Clock;
import java.time.Duration;
import java.time.Instant;
import java.time.LocalDateTime;
import java.time.ZoneOffset;
import java.time.temporal.ChronoUnit;
import java.util.ArrayDeque;
import java.util.ArrayList;
import java.util.Arrays;
import java.util.Deque;
import java.util.HashMap;
import java.util.List;
import java.util.Map;
import java.util.Objects;
import java.util.function.Consumer;
import org.springframework.jdbc.core.JdbcTemplate;
import org.springframework.jdbc.core.RowMapper;
import org.springframework.transaction.PlatformTransactionManager;
import org.springframework.transaction.TransactionDefinition;
import org.springframework.transaction.support.TransactionTemplate;

/**
 * Founder, 16 December 2026 (« Alerte, blocage si fraude »): watches the history of the money. Every line has a seal only
 * the server can make, and every night a checkpoint keeps the running digest of all the lines, sealed too. So a line
 * added, changed or removed by hand in the database is found by the nightly check, and a line added or changed in
 * somebody's pocket is found before any withdrawal from it. What is found is an alarm: the withdrawals stop (rides and
 * payments go on) until the super administrator has looked and reopens them.
 *
 * It reads the ledger and only ever adds rows. Honest limits: it does not see a change made elsewhere than in the ledger
 * (see {@link ProviderReconciliation}), and it cannot tell what a removed line said; a backup can.
 */
public final class LedgerGuard {
    /** A line may be visible a little after a later one: a checkpoint only covers lines older than this. */
    static final Duration SETTLED = Duration.ofMinutes(10);
    /** Alarms written one by one; beyond, the count is enough. */
    static final int MAX_ALARMS = 50;
    private static final int PAGE = 2000;
    static final String CORRECTION_JOURNAL = "correction:";

    public enum Reason { LINE_FORGED, HISTORY_CHANGED, CHECKPOINT_CHANGED, CHECKPOINT_MISSING }
    /** What a check found: the lines read, the suspicions, and the checkpoint written when there was none. */
    public record Check(long lines, int suspicions, Integer checkpoint) { }
    /** An alarm not answered yet. {@code pocket}: credit, earnings or other; amounts and dates only, never a person. */
    public record Alarm(long id, Reason reason, Instant raisedAt, Long entryId, Long amountXaf, String pocket, Instant entryAt) { }
    public record State(boolean paused, Instant lastCheckedAt, Long linesChecked, List<Alarm> alarms) { }

    private record Entry(long id, String journal, int lineNo, String debit, String credit, long amount, LocalDateTime at, byte[] seal) { }
    private record Suspicion(Reason reason, Long entryId) { }
    private record Checkpoint(int seq, String kind, long upTo, long lines, byte[] digest, long alarmId, String by, LocalDateTime at, byte[] seal) { }
    private record Block(byte[] digest, long lines) { }
    private static final RowMapper<Entry> ENTRY = (rs, n) -> new Entry(rs.getLong("id"), rs.getString("journal"), rs.getInt("line_no"),
            rs.getString("debit_account"), rs.getString("credit_account"), rs.getLong("amount_xaf"), rs.getObject("created_at", LocalDateTime.class),
            rs.getBytes("seal"));
    private static final RowMapper<Checkpoint> CHECKPOINT = (rs, n) -> new Checkpoint(rs.getInt("seq"), rs.getString("kind"), rs.getLong("up_to_id"),
            rs.getLong("line_count"), rs.getBytes("digest"), rs.getLong("alarm_id"), rs.getString("created_by"),
            rs.getObject("created_at", LocalDateTime.class), rs.getBytes("seal"));

    private final JdbcTemplate jdbc;
    private final TransactionTemplate own;
    private final String gate;
    private final LedgerSeal seal;
    private final Clock clock;
    /** The last id seen at each passage of {@link #note}, oldest first. */
    private final Deque<long[]> seen = new ArrayDeque<>();
    /** Kept in memory too: rows removed from the database do not make the server forget them. */
    private volatile int lastSeq;
    private volatile long lastAlarm;
    /** The last reading that found nothing, with or without a checkpoint. */
    private volatile Check verified;
    private volatile Instant verifiedAt;

    private LedgerGuard(JdbcTemplate jdbc, PlatformTransactionManager manager, String gate, byte[] key, Clock clock) {
        this.jdbc = Objects.requireNonNull(jdbc);
        this.own = new TransactionTemplate(Objects.requireNonNull(manager));
        this.own.setPropagationBehavior(TransactionDefinition.PROPAGATION_REQUIRES_NEW);
        this.own.setIsolationLevel(TransactionDefinition.ISOLATION_READ_COMMITTED);
        this.gate = Objects.requireNonNull(gate);
        this.seal = new LedgerSeal(key, gate);
        this.clock = Objects.requireNonNull(clock);
    }

    /**
     * To be called before anything can write to the ledger. From then on each line of this namespace is sealed. The very
     * first time, the lines written before the seals existed are sealed as they are and the first checkpoint is written;
     * sealed lines without any checkpoint mean somebody removed the checkpoints.
     */
    public static LedgerGuard open(JdbcTemplate jdbc, PlatformTransactionManager manager, String gate, byte[] key, Clock clock) {
        var guard = new LedgerGuard(jdbc, manager, gate, key, clock);
        guard.start();
        Ledger.sealWith(gate, guard.seal);
        return guard;
    }

    private void start() {
        var missing = new boolean[1];
        own.executeWithoutResult(status -> {
            Integer last = jdbc.queryForObject("SELECT MAX(seq) FROM ledger_checkpoint WHERE gate_hash=?", Integer.class, gate);
            if (last != null) { lastSeq = last; return; }
            Integer sealed = jdbc.queryForObject("SELECT (SELECT COUNT(*) FROM ledger_entry WHERE gate_hash=? AND seal IS NOT NULL) "
                    + "+ (SELECT COUNT(*) FROM ledger_late_seal WHERE gate_hash=?)", Integer.class, gate, gate);
            if (sealed != null && sealed > 0) { missing[0] = true; return; }
            long end = lastId();
            var all = new ArrayList<Entry>();
            read(end, all::add);
            sealLate(all);
            write(1, "start", end, digest(all), all.size(), 0, null);
        });
        if (missing[0]) raise(List.of(new Suspicion(Reason.CHECKPOINT_MISSING, null)));
    }

    /** Called every minute: remembers the last line, so that {@link #check} knows which ones are settled. */
    public synchronized void note() {
        long now = clock.millis();
        while (seen.size() > 1 && secondOldest()[0] <= now - SETTLED.toMillis()) seen.removeFirst();
        seen.addLast(new long[] { now, lastId() });
    }
    private long[] secondOldest() { var all = seen.iterator(); all.next(); return all.next(); }
    private synchronized long settled() {
        long limit = clock.millis() - SETTLED.toMillis(), id = 0;
        for (long[] at : seen) if (at[0] <= limit) id = at[1];
        return id;
    }

    /**
     * Reads the whole history again. Nothing suspicious: a new checkpoint when {@code keep} (once a night). Otherwise:
     * alarms, and the withdrawals stop.
     */
    public Check check(boolean keep) {
        long settled = settled();
        var found = new ArrayList<Suspicion>();
        var chain = chain(found);
        long last = chain.isEmpty() ? 0 : chain.getLast().upTo;
        var ends = new ArrayList<Long>(chain.stream().map(Checkpoint::upTo).toList());
        ends.add(Math.max(settled, last));
        var scan = new Scan(ends);
        read(lastId(), scan);
        var blocks = scan.finish();
        for (Entry forged : scan.forged) found.add(new Suspicion(Reason.LINE_FORGED, forged.id));
        for (int i = 0; i < chain.size(); i++) {
            if (!Arrays.equals(blocks.get(i).digest, chain.get(i).digest) || blocks.get(i).lines != chain.get(i).lines) {
                found.add(new Suspicion(Reason.HISTORY_CHANGED, null));
                break;
            }
        }
        if (!found.isEmpty()) {
            raise(found);
            return new Check(scan.lines, found.size() + scan.more, null);
        }
        verified = new Check(scan.lines, 0, null);
        verifiedAt = clock.instant();
        if (!keep || paused()) return verified; // reopened by the super administrator only
        int seq = chain.getLast().seq + 1;
        var block = blocks.getLast();
        own.executeWithoutResult(status -> write(seq, "check", ends.getLast(), block.digest, block.lines, chain.getLast().alarmId, null));
        return new Check(scan.lines, 0, seq);
    }

    /** The checkpoints from the last start or review, up to the first one that is missing or was changed. */
    private List<Checkpoint> chain(List<Suspicion> found) {
        var all = jdbc.query("SELECT * FROM ledger_checkpoint WHERE gate_hash=? ORDER BY seq", CHECKPOINT, gate);
        int base = -1;
        for (int i = 0; i < all.size(); i++) if (!"check".equals(all.get(i).kind) && genuine(all.get(i))) base = i;
        if (base < 0 || all.getLast().seq < lastSeq) found.add(new Suspicion(Reason.CHECKPOINT_MISSING, null));
        if (base < 0) return List.of();
        var chain = new ArrayList<Checkpoint>(List.of(all.get(base)));
        for (Checkpoint next : all.subList(base + 1, all.size())) {
            if (next.seq != chain.getLast().seq + 1 || next.upTo < chain.getLast().upTo || !genuine(next)) {
                found.add(new Suspicion(Reason.CHECKPOINT_CHANGED, null));
                break;
            }
            chain.add(next);
        }
        return chain;
    }

    /** Whether the withdrawals are stopped: an alarm nobody has answered yet. */
    public boolean paused() { return Math.max(lastAlarm, highestAlarm()) > answered(); }

    private long highestAlarm() {
        Long highest = jdbc.queryForObject("SELECT COALESCE(MAX(id),0) FROM ledger_alarm WHERE gate_hash=?", Long.class, gate);
        return highest == null ? 0 : highest;
    }
    private long answered() {
        for (Checkpoint reviewed : jdbc.query("SELECT * FROM ledger_checkpoint WHERE gate_hash=? AND kind='reviewed' ORDER BY seq DESC LIMIT 20",
                CHECKPOINT, gate)) {
            if (genuine(reviewed)) return reviewed.alarmId;
        }
        return 0;
    }

    /**
     * Inside the withdrawal's transaction, before any money leaves: the lines of this pocket that carry no genuine seal.
     * The caller refuses the withdrawal and gives them to {@link #alarm} once its transaction is over.
     */
    public List<Long> forgedLines(String pocket) {
        var lines = jdbc.query("SELECT * FROM ledger_entry WHERE gate_hash=? AND credit_account=? UNION ALL "
                + "SELECT * FROM ledger_entry WHERE gate_hash=? AND debit_account=?", ENTRY, gate, pocket, gate, pocket);
        var doubtful = lines.stream().filter(line -> !LedgerSeal.same(line(line), line.seal)).toList();
        var forged = new ArrayList<Long>();
        for (Entry line : doubtful) {
            if (jdbc.query("SELECT seal FROM ledger_late_seal WHERE gate_hash=? AND entry_id=?", (rs, n) -> rs.getBytes(1), gate, line.id)
                    .stream().noneMatch(late -> LedgerSeal.same(late(line), late))) forged.add(line.id);
        }
        return forged;
    }

    public void alarm(List<Long> forged) { raise(forged.stream().map(id -> new Suspicion(Reason.LINE_FORGED, id)).toList()); }

    /** Writes each suspicion once until it is answered. */
    private void raise(List<Suspicion> found) {
        long answered = answered();
        own.executeWithoutResult(status -> {
            int written = 0;
            for (Suspicion one : found) {
                if (written >= MAX_ALARMS) break;
                Integer known = jdbc.queryForObject("SELECT COUNT(*) FROM ledger_alarm WHERE gate_hash=? AND id>? AND reason=? AND entry_id<=>?",
                        Integer.class, gate, answered, one.reason.name(), one.entryId);
                if (known != null && known > 0) continue;
                jdbc.update("INSERT INTO ledger_alarm (gate_hash,reason,entry_id,raised_at) VALUES (?,?,?,?)", gate, one.reason.name(), one.entryId, now());
                written++;
            }
        });
        lastAlarm = Math.max(lastAlarm, highestAlarm());
    }

    /** For the administration, whose caller has checked the right to read it. */
    public State state() {
        boolean paused = paused();
        var last = jdbc.query("SELECT * FROM ledger_checkpoint WHERE gate_hash=? ORDER BY seq DESC LIMIT 1", CHECKPOINT, gate);
        List<Alarm> alarms = !paused ? List.of() : jdbc.query("SELECT a.id,a.reason,a.raised_at,a.entry_id,e.amount_xaf,e.credit_account,e.created_at "
                + "FROM ledger_alarm a LEFT JOIN ledger_entry e ON e.id=a.entry_id AND e.gate_hash=a.gate_hash WHERE a.gate_hash=? AND a.id>? ORDER BY a.id LIMIT 50",
                (rs, n) -> new Alarm(rs.getLong(1), Reason.valueOf(rs.getString(2)), instant(rs.getObject(3, LocalDateTime.class)),
                        rs.getObject(4, Long.class), rs.getObject(5, Long.class), pocket(rs.getString(6)), instant(rs.getObject(7, LocalDateTime.class))),
                gate, answered());
        Instant at = last.isEmpty() ? null : instant(last.getFirst().at), later = verifiedAt;
        Long lines = last.isEmpty() ? null : last.getFirst().lines;
        return later == null || at != null && !later.isAfter(at) ? new State(paused, at, lines, alarms) : new State(paused, later, verified.lines, alarms);
    }

    /** When the last checkpoint was written; null when there is none. */
    Instant checkpointAt() {
        return instant(jdbc.queryForObject("SELECT MAX(created_at) FROM ledger_checkpoint WHERE gate_hash=?", LocalDateTime.class, gate));
    }
    /** Whether some lines are old enough to be covered by a new checkpoint: ten minutes after the start. */
    synchronized boolean watching() { return !seen.isEmpty() && seen.getFirst()[0] <= clock.millis() - SETTLED.toMillis(); }

    /**
     * The super administrator has looked: the withdrawals open again. The lines without a genuine seal are either undone by
     * an opposite line ({@code undo}: an amount added by hand is worth nothing any more) or kept as they are. Nothing is
     * ever erased. {@code afterwards} runs in the same transaction (the administration's journal). False when nothing waited.
     */
    public boolean reopen(String actor, boolean undo, Consumer<Integer> afterwards) {
        Objects.requireNonNull(actor);
        if (!paused()) return false;
        Boolean done = own.execute(status -> {
            // Two clicks at once: both write the same number below, and the second one is cancelled whole. No lock here: the
            // server's own database account may only read this table and add to it.
            long answers = Math.max(lastAlarm, highestAlarm());
            if (answers <= answered()) return false;
            var all = new ArrayList<Entry>();
            read(lastId(), all::add);
            var known = lateSeals(0, Long.MAX_VALUE);
            var forged = all.stream().filter(line -> !genuine(line, known)).toList();
            sealLate(forged);
            if (undo) for (Entry line : forged) {
                Ledger.post(jdbc, gate, CORRECTION_JOURNAL + line.id, clock.instant(), List.of(new Ledger.Line(line.credit, line.debit, line.amount)));
            }
            // A new start: the history as it stands now. Only settled lines, as for any checkpoint.
            long previous = jdbc.queryForObject("SELECT COALESCE(MAX(up_to_id),0) FROM ledger_checkpoint WHERE gate_hash=?", Long.class, gate);
            long end = Math.min(Math.max(settled(), previous), all.isEmpty() ? 0 : all.getLast().id);
            var covered = all.stream().filter(line -> line.id <= end).toList();
            int seq = 1 + jdbc.queryForObject("SELECT COALESCE(MAX(seq),0) FROM ledger_checkpoint WHERE gate_hash=?", Integer.class, gate);
            write(Math.max(seq, lastSeq + 1), "reviewed", end, digest(covered), covered.size(), answers, actor);
            afterwards.accept(forged.size());
            return true;
        });
        return Boolean.TRUE.equals(done);
    }

    // ---- Reading, sealing ----

    private long lastId() {
        Long last = jdbc.queryForObject("SELECT COALESCE(MAX(id),0) FROM ledger_entry WHERE gate_hash=?", Long.class, gate);
        return last == null ? 0 : last;
    }

    /** Every line up to {@code end} in the order it was written, page by page: no long transaction. */
    private void read(long end, Consumer<Entry> each) {
        long after = 0;
        while (true) {
            var page = jdbc.query("SELECT * FROM ledger_entry WHERE id>? AND id<=? AND gate_hash=? ORDER BY id LIMIT " + PAGE, ENTRY, after, end, gate);
            if (each instanceof Scan scan && !page.isEmpty()) scan.late = lateSeals(page.getFirst().id, page.getLast().id);
            page.forEach(each);
            if (page.size() < PAGE) return;
            after = page.getLast().id;
        }
    }

    private Map<Long, List<byte[]>> lateSeals(long from, long to) {
        var late = new HashMap<Long, List<byte[]>>();
        jdbc.query("SELECT entry_id,seal FROM ledger_late_seal WHERE gate_hash=? AND entry_id BETWEEN ? AND ?",
                rs -> { late.computeIfAbsent(rs.getLong(1), id -> new ArrayList<>()).add(rs.getBytes(2)); }, gate, from, to);
        return late;
    }

    private byte[] line(Entry line) { return seal.line(line.journal, line.lineNo, line.debit, line.credit, line.amount, line.at); }
    private byte[] late(Entry line) { return seal.late(line.id, line.journal, line.lineNo, line.debit, line.credit, line.amount, line.at); }
    private boolean genuine(Entry line, Map<Long, List<byte[]>> late) {
        return LedgerSeal.same(line(line), line.seal) || late.getOrDefault(line.id, List.of()).stream().anyMatch(one -> LedgerSeal.same(late(line), one));
    }
    private boolean genuine(Checkpoint one) {
        return LedgerSeal.same(seal.checkpoint(one.seq, one.kind, one.upTo, one.lines, one.digest, one.alarmId, one.by, one.at), one.seal);
    }

    private void sealLate(List<Entry> lines) {
        LocalDateTime now = now();
        jdbc.batchUpdate("INSERT IGNORE INTO ledger_late_seal (gate_hash,entry_id,seal,created_at) VALUES (?,?,?,?)", lines, 500, (statement, line) -> {
            statement.setString(1, gate);
            statement.setLong(2, line.id);
            statement.setBytes(3, late(line));
            statement.setObject(4, now);
        });
    }

    private void write(int seq, String kind, long upTo, byte[] digest, long lines, long alarmId, String by) {
        LocalDateTime now = now();
        jdbc.update("INSERT INTO ledger_checkpoint (gate_hash,seq,kind,up_to_id,line_count,digest,alarm_id,created_by,created_at,seal) VALUES (?,?,?,?,?,?,?,?,?,?)",
                gate, seq, kind, upTo, lines, digest, alarmId, by, now, seal.checkpoint(seq, kind, upTo, lines, digest, alarmId, by, now));
        lastSeq = seq;
    }

    private static byte[] digest(List<Entry> lines) {
        var digest = sha256();
        digest.update(new byte[LedgerSeal.BYTES]);
        lines.forEach(line -> feed(digest, line));
        return digest.digest();
    }
    private static void feed(MessageDigest digest, Entry line) {
        digest.update(LedgerSeal.bytes(line.id, line.journal, line.lineNo, line.debit, line.credit, line.amount, line.at));
    }

    /** One pass: the seal of every line, and the digest of each block, chained to the one before. */
    private final class Scan implements Consumer<Entry> {
        private final List<Long> ends;
        private final List<Block> blocks = new ArrayList<>();
        private final List<Entry> forged = new ArrayList<>();
        private final MessageDigest digest = sha256();
        private Map<Long, List<byte[]>> late = Map.of();
        private long lines;
        private int more;

        Scan(List<Long> ends) { this.ends = ends; digest.update(new byte[LedgerSeal.BYTES]); }

        @Override public void accept(Entry line) {
            while (blocks.size() < ends.size() && line.id > ends.get(blocks.size())) close();
            if (blocks.size() < ends.size()) feed(digest, line);
            lines++;
            if (genuine(line, late)) return;
            if (forged.size() < MAX_ALARMS) forged.add(line); else more++;
        }
        private void close() {
            byte[] done = digest.digest();
            blocks.add(new Block(done, lines));
            digest.update(done);
        }
        List<Block> finish() {
            while (blocks.size() < ends.size()) close();
            return blocks;
        }
    }

    private static MessageDigest sha256() {
        try { return MessageDigest.getInstance("SHA-256"); }
        catch (NoSuchAlgorithmException impossible) { throw new IllegalStateException("SHA256"); }
    }
    private static String pocket(String account) {
        return account == null ? null : account.startsWith("acct:") ? "credit" : account.startsWith("earn:") ? "earnings" : "other";
    }
    private LocalDateTime now() { return LocalDateTime.ofInstant(clock.instant().truncatedTo(ChronoUnit.MICROS), ZoneOffset.UTC); }
    private static Instant instant(LocalDateTime at) { return at == null ? null : at.toInstant(ZoneOffset.UTC); }

    @Override public String toString() { return "LedgerGuard[REDACTED]"; }
}
