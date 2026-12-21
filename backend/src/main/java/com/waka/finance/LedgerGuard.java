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
import java.util.concurrent.ConcurrentHashMap;
import java.util.concurrent.atomic.AtomicLong;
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
 * It also keeps the server from being used to make such lines: the figures it writes from have seals of their own
 * ({@link MoneySeals}), and what does not carry one is written as a line without a seal ({@link Ledger#post}).
 *
 * It reads the ledger and only ever adds rows. Honest limits: it cannot tell what a removed line said (a backup can), and
 * whoever holds the server itself, not only its database, holds the key.
 */
public final class LedgerGuard {
    /** A line may be visible a little after a later one: a checkpoint only covers lines older than this. */
    static final Duration SETTLED = Duration.ofMinutes(10);
    /** Alarms written one by one; beyond, the count is enough. */
    static final int MAX_ALARMS = 50;
    private static final int MAX_POCKETS = 10_000;
    private static final int PAGE = 2000;
    /** The transaction that wrote a doubtful line is over by then: a check started later sees the line. */
    static final Duration DOUBT = Duration.ofMinutes(2);
    /** Who reviewed, when the person who holds the server asked for it at the start ({@link #open}). */
    static final String ROOT = "root ";
    static final String CORRECTION_JOURNAL = "correction:";

    public enum Reason { LINE_FORGED, HISTORY_CHANGED, CHECKPOINT_CHANGED, CHECKPOINT_MISSING }
    /** What a check found: the lines read, the suspicions, and the checkpoint written when there was none. */
    public record Check(long lines, int suspicions, Integer checkpoint) { }
    /** An alarm not answered yet. {@code pocket}: credit, earnings or other; amounts and dates only, never a person. */
    public record Alarm(long id, Reason reason, Instant raisedAt, Long entryId, Long amountXaf, String pocket, Instant entryAt) { }
    /**
     * {@code forgedXaf} and {@code forgedPockets}: what the lines without a seal bring, and to how many accounts.
     * {@code lastAlarm}: the number of the last alarm raised, given back to {@link #reopen} with the amount.
     */
    public record State(boolean paused, Instant lastCheckedAt, Long linesChecked, List<Alarm> alarms, long forgedXaf, int forgedPockets,
            long lastAlarm) { }
    /** A line of one journal, and whether the server wrote it. */
    record Written(int lineNo, Ledger.Line line, boolean genuine) { }

    private record Entry(long id, String journal, int lineNo, String debit, String credit, long amount, LocalDateTime at, byte[] seal) { }
    private record Suspicion(Reason reason, Long entryId) { }
    private record Checkpoint(int seq, String kind, long upTo, long lines, byte[] digest, long alarmId, int strangers, String by, LocalDateTime at, byte[] seal) { }
    private record Block(byte[] digest, long lines) { }
    private record Doubtful(long xaf, int pockets) { }
    /** CHANGED: the amount or the alarms are not those the person has read; nothing was done, the new ones are ready to be read. */
    public enum Reopening { DONE, NOTHING_WAITS, CHANGED }
    private static final RowMapper<Entry> ENTRY = (rs, n) -> new Entry(rs.getLong("id"), rs.getString("journal"), rs.getInt("line_no"),
            rs.getString("debit_account"), rs.getString("credit_account"), rs.getLong("amount_xaf"), rs.getObject("created_at", LocalDateTime.class),
            rs.getBytes("seal"));
    private static final RowMapper<Checkpoint> CHECKPOINT = (rs, n) -> new Checkpoint(rs.getInt("seq"), rs.getString("kind"), rs.getLong("up_to_id"),
            rs.getLong("line_count"), rs.getBytes("digest"), rs.getLong("alarm_id"), rs.getInt("strangers"), rs.getString("created_by"),
            rs.getObject("created_at", LocalDateTime.class), rs.getBytes("seal"));

    /** The guard of each namespace, set once when the server starts; without one, nothing is sealed nor checked. */
    private static final Map<String, LedgerGuard> OPEN = new ConcurrentHashMap<>();
    static LedgerGuard of(String gate) { return OPEN.get(gate); }

    private final JdbcTemplate jdbc;
    private final TransactionTemplate own;
    /** One picture of the database from its first reading to its last: what is sealed is what was read, not what came since. */
    private final TransactionTemplate whole;
    private final String gate;
    private final LedgerSeal seal;
    private final Clock clock;
    /** The last id seen at each passage of {@link #note}, oldest first. */
    private final Deque<long[]> seen = new ArrayDeque<>();
    /** Kept in memory too: rows removed from the database do not make the server forget them. */
    private volatile int lastSeq;
    private volatile long lastAlarm;
    /** When the server last met a figure or a line it did not write: the withdrawals wait for the next check. 0: never. */
    private final AtomicLong doubt = new AtomicLong();
    /** What was found and could not be written (database too slow): the withdrawals stay stopped, and {@link #note} tries again. */
    private final java.util.Set<Suspicion> unsaid = ConcurrentHashMap.newKeySet();
    /** What all the lines without a seal bring, as last read from the first line to the last one; null before that. */
    private volatile Doubtful doubtful;
    /** The last reading that found nothing, with or without a checkpoint. */
    private volatile Check verified;
    private volatile Instant verifiedAt;
    private Look beginning;
    private boolean resealRefused;

    private LedgerGuard(JdbcTemplate jdbc, PlatformTransactionManager manager, String gate, byte[] key, Clock clock) {
        this.jdbc = Objects.requireNonNull(jdbc);
        this.own = new TransactionTemplate(Objects.requireNonNull(manager));
        this.own.setPropagationBehavior(TransactionDefinition.PROPAGATION_REQUIRES_NEW);
        this.own.setIsolationLevel(TransactionDefinition.ISOLATION_READ_COMMITTED);
        this.whole = new TransactionTemplate(manager);
        this.whole.setPropagationBehavior(TransactionDefinition.PROPAGATION_REQUIRES_NEW);
        this.whole.setIsolationLevel(TransactionDefinition.ISOLATION_REPEATABLE_READ);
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
        return open(jdbc, manager, gate, key, clock, null);
    }

    /**
     * {@code reseal}: asked in the server's own settings by the person who holds the server, after a version without seals
     * has worked for a while or a backup was put back. What they have read ({@link #look}) is then sealed, and the
     * withdrawals open. Good once, only within a day of that hour, and only while there is nothing else to read.
     */
    public static LedgerGuard open(JdbcTemplate jdbc, PlatformTransactionManager manager, String gate, byte[] key, Clock clock, Reseal reseal) {
        var guard = new LedgerGuard(jdbc, manager, gate, key, clock);
        guard.start(reseal);
        OPEN.put(gate, guard);
        return guard;
    }

    /** {@code at}: when it was asked; {@code mark}: the {@link Look#mark} of what was read. */
    public record Reseal(LocalDateTime at, String mark) {
        /** As written in the settings: 2026-12-20T14:30/the mark. */
        public static Reseal parse(String text) {
            int slash = text.indexOf('/');
            String mark = slash < 0 ? "" : text.substring(slash + 1);
            if (!mark.matches("[0-9a-f]{32}")) throw new IllegalArgumentException("RESEAL_FORMAT");
            return new Reseal(LocalDateTime.parse(text.substring(0, slash)), mark);
        }
    }
    /** {@code told}: what the server did not write, line by line; {@code mark}: one value for all of it. */
    public record Look(List<String> told, String mark) { }
    /** What the base held the very first time, told once by the caller; null on any other start. */
    public Look beginning() { return beginning; }
    /** Asked for, and not done: something has changed since it was read. */
    public boolean resealRefused() { return resealRefused; }

    private void start(Reseal reseal) {
        var missing = new boolean[1];
        whole.executeWithoutResult(status -> {
            var genuine = checkpoints().stream().filter(this::genuine).toList();
            if (!genuine.isEmpty()) lastSeq = genuine.getLast().seq;
            String by = reseal == null || Duration.between(reseal.at, now()).abs().compareTo(Duration.ofDays(1)) > 0 ? null
                    : ROOT + reseal.at.truncatedTo(ChronoUnit.MINUTES);
            if (by != null && genuine.stream().noneMatch(one -> by.equals(one.by))) {
                if (look().mark.equals(reseal.mark)) { sealAll("reviewed", highestAlarm(), by); return; }
                resealRefused = true;
            }
            if (!genuine.isEmpty()) return;
            Integer sealed = jdbc.queryForObject("SELECT (SELECT COUNT(*) FROM ledger_entry WHERE gate_hash=? AND seal IS NOT NULL) "
                    + "+ (SELECT COUNT(*) FROM ledger_late_seal WHERE gate_hash=?) + (SELECT COUNT(*) FROM money_seal WHERE gate_hash=?) "
                    + "+ (SELECT COUNT(*) FROM ledger_checkpoint WHERE gate_hash=?)", Integer.class, gate, gate, gate, gate);
            if (sealed != null && sealed > 0) { missing[0] = true; return; }
            beginning = look(true);
            sealAll("start", 0, null);
        });
        if (missing[0]) raise(List.of(new Suspicion(Reason.CHECKPOINT_MISSING, null)));
    }

    /** Everything as it stands gets a seal, page by page, and the history starts from here. Inside the caller's transaction. */
    private void sealAll(String kind, long alarmId, String by) {
        long end = lastId();
        var scan = new Scan(List.of(end), 0);
        pages(end, page -> {
            var known = lateSeals(page.getFirst().id, page.getLast().id);
            sealLate(page.stream().filter(line -> !genuine(line, known)).toList());
            page.forEach(scan::count);
        });
        MoneySeals.everything(jdbc, gate, this, by == null);
        write(kind, end, scan.finish().getFirst(), alarmId, by);
    }

    LedgerSeal seal() { return seal; }

    /** Called every minute: remembers the last line, so that {@link #check} knows which ones are settled. */
    public synchronized void note() {
        long now = clock.millis();
        while (seen.size() > 1 && secondOldest()[0] <= now - SETTLED.toMillis()) seen.removeFirst();
        seen.addLast(new long[] { now, lastId() });
        if (!unsaid.isEmpty()) raise(List.of());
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
        long started = clock.millis(), doubted = doubt.get();
        long settled = settled();
        var found = new ArrayList<Suspicion>();
        var chain = chain(found);
        long last = chain.isEmpty() ? 0 : chain.getLast().upTo;
        var ends = new ArrayList<Long>(chain.stream().map(Checkpoint::upTo).toList());
        ends.add(Math.max(settled, last));
        var scan = new Scan(ends, MAX_ALARMS);
        pages(lastId(), scan);
        var blocks = scan.finish();
        doubtful = scan.doubtful();
        for (Entry forged : scan.forged) found.add(new Suspicion(Reason.LINE_FORGED, forged.id));
        compare(chain, blocks, found);
        if (!found.isEmpty()) raise(found);
        // Nothing found, or found and written as an alarm: the doubt is over, unless its transaction may still be open.
        if (doubted != 0 && started >= doubted + DOUBT.toMillis()) doubt.compareAndSet(doubted, 0);
        if (!found.isEmpty()) return new Check(scan.lines, found.size() + scan.more, null);
        verified = new Check(scan.lines, 0, null);
        verifiedAt = clock.instant();
        if (!keep || paused()) return verified; // reopened by the super administrator only
        var block = blocks.getLast();
        Integer seq = own.execute(status -> write("check", ends.getLast(), block, chain.getLast().alarmId, null));
        return new Check(scan.lines, 0, seq);
    }

    /** The history up to each checkpoint must still be the one it was written on. */
    private static void compare(List<Checkpoint> chain, List<Block> blocks, List<Suspicion> found) {
        for (int i = 0; i < chain.size(); i++) {
            if (Arrays.equals(blocks.get(i).digest, chain.get(i).digest) && blocks.get(i).lines == chain.get(i).lines) continue;
            found.add(new Suspicion(Reason.HISTORY_CHANGED, null));
            return;
        }
    }

    private List<Checkpoint> checkpoints() {
        return jdbc.query("SELECT * FROM ledger_checkpoint WHERE gate_hash=? ORDER BY seq", CHECKPOINT, gate);
    }

    /**
     * The server's own checkpoints from the last start or review. One added or changed by hand counts for nothing, whatever
     * its number, and is told once: the next review remembers how many there were.
     */
    private List<Checkpoint> chain(List<Suspicion> found) {
        var all = checkpoints();
        var ours = all.stream().filter(this::genuine).toList();
        int base = -1;
        for (int i = 0; i < ours.size(); i++) if (!"check".equals(ours.get(i).kind)) base = i;
        if (base < 0 || ours.getLast().seq < lastSeq) found.add(new Suspicion(Reason.CHECKPOINT_MISSING, null));
        if (base < 0) return List.of();
        var chain = ours.subList(base, ours.size());
        if (all.size() - ours.size() > chain.getFirst().strangers) found.add(new Suspicion(Reason.CHECKPOINT_CHANGED, null));
        return chain;
    }

    /** Whether the withdrawals are stopped: an alarm nobody has answered yet, or a doubt not checked yet. */
    public boolean paused() { return !unsaid.isEmpty() || doubted() || Math.max(lastAlarm, highestAlarm()) > answered(); }

    /** The server has just met something it did not write; to be checked without waiting for the next hour. */
    void doubt() { doubt.accumulateAndGet(clock.millis(), Math::max); }
    boolean doubted() { return doubt.get() != 0; }

    private long highestAlarm() {
        Long highest = jdbc.queryForObject("SELECT COALESCE(MAX(id),0) FROM ledger_alarm WHERE gate_hash=?", Long.class, gate);
        return highest == null ? 0 : highest;
    }
    private long answered() {
        for (Checkpoint reviewed : jdbc.query("SELECT * FROM ledger_checkpoint WHERE gate_hash=? AND kind='reviewed' ORDER BY seq DESC", CHECKPOINT, gate)) {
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
        var genuine = genuine(lines);
        return lines.stream().filter(line -> !genuine.contains(line)).map(Entry::id).toList();
    }

    /** What the server itself put on this account, all lines together; {@code except}: the lines from that account are left out. */
    long received(String account, String except) {
        return genuine(jdbc.query("SELECT * FROM ledger_entry WHERE gate_hash=? AND credit_account=?", ENTRY, gate, account))
                .stream().filter(line -> !line.debit.equals(except)).mapToLong(Entry::amount).sum();
    }

    /**
     * What the server itself left on this account: a line added by hand neither fills nor empties it. Once the super
     * administrator has undone one, it counts together with its opposite, sealed in the same transaction: nothing.
     */
    long held(String account) {
        return genuine(jdbc.query("SELECT * FROM ledger_entry WHERE gate_hash=? AND credit_account=? UNION ALL "
                + "SELECT * FROM ledger_entry WHERE gate_hash=? AND debit_account=?", ENTRY, gate, account, gate, account)).stream()
                .mapToLong(line -> line.credit.equals(account) ? line.amount : -line.amount).sum();
    }

    /** The genuine lines this account took part in, oldest first ({@link Ledger#movements}). */
    List<Ledger.Movement> movements(String account) {
        return genuine(jdbc.query("SELECT * FROM ledger_entry WHERE gate_hash=? AND credit_account=? UNION ALL "
                + "SELECT * FROM ledger_entry WHERE gate_hash=? AND debit_account=? ORDER BY id", ENTRY, gate, account, gate, account)).stream()
                .map(line -> new Ledger.Movement(line.journal, line.debit, line.credit, line.amount)).toList();
    }

    /** The lines of one journal, in order. */
    List<Written> journal(String journal) {
        var lines = jdbc.query("SELECT * FROM ledger_entry WHERE gate_hash=? AND journal=? ORDER BY line_no", ENTRY, gate, journal);
        var genuine = genuine(lines);
        return lines.stream().map(line -> new Written(line.lineNo, new Ledger.Line(line.debit, line.credit, line.amount), genuine.contains(line))).toList();
    }

    /** Of these lines, those that carry a genuine seal, their own or a late one. */
    private List<Entry> genuine(List<Entry> lines) {
        var doubtful = lines.stream().filter(line -> !LedgerSeal.same(line(line), line.seal)).toList();
        if (doubtful.isEmpty()) return lines;
        var late = new HashMap<Long, List<byte[]>>();
        for (int from = 0; from < doubtful.size(); from += PAGE) {
            var page = doubtful.subList(from, Math.min(doubtful.size(), from + PAGE));
            var arguments = new ArrayList<Object>(List.of(gate));
            page.forEach(line -> arguments.add(line.id));
            jdbc.query("SELECT entry_id,seal FROM ledger_late_seal WHERE gate_hash=? AND entry_id IN ("
                    + String.join(",", java.util.Collections.nCopies(page.size(), "?")) + ")",
                    rs -> { late.computeIfAbsent(rs.getLong(1), id -> new ArrayList<>()).add(rs.getBytes(2)); }, arguments.toArray());
        }
        return lines.stream().filter(line -> genuine(line, late)).toList();
    }

    public void alarm(List<Long> forged) {
        doubtful = null; // read again: what was found last time did not count these
        raise(forged.stream().map(id -> new Suspicion(Reason.LINE_FORGED, id)).toList());
    }

    /** Writes each suspicion once until it is answered. */
    private void raise(List<Suspicion> found) {
        found.stream().limit(MAX_ALARMS).forEach(unsaid::add);
        var waiting = List.copyOf(unsaid);
        own.executeWithoutResult(status -> {
            long answered = answered();
            int written = 0;
            for (Suspicion one : waiting) {
                if (written >= MAX_ALARMS) break;
                if (told(one, answered)) continue;
                jdbc.update("INSERT INTO ledger_alarm (gate_hash,reason,entry_id,raised_at) VALUES (?,?,?,?)", gate, one.reason.name(), one.entryId, now());
                written++;
            }
        });
        lastAlarm = Math.max(lastAlarm, highestAlarm());
        unsaid.removeAll(waiting);
    }

    private boolean told(Suspicion one, long answered) {
        Integer known = jdbc.queryForObject("SELECT COUNT(*) FROM ledger_alarm WHERE gate_hash=? AND id>? AND reason=? AND entry_id<=>?",
                Integer.class, gate, answered, one.reason.name(), one.entryId);
        return known != null && known > 0;
    }

    /** For the administration, whose caller has checked the right to read it. */
    public State state() {
        boolean paused = paused();
        long answered = paused ? answered() : 0;
        var last = checkpoints().stream().filter(this::genuine).reduce((before, after) -> after);
        List<Alarm> alarms = !paused ? List.of() : jdbc.query("SELECT a.id,a.reason,a.raised_at,a.entry_id,e.amount_xaf,e.credit_account,e.created_at "
                + "FROM ledger_alarm a LEFT JOIN ledger_entry e ON e.id=a.entry_id AND e.gate_hash=a.gate_hash WHERE a.gate_hash=? AND a.id>? ORDER BY a.id LIMIT 50",
                (rs, n) -> new Alarm(rs.getLong(1), Reason.valueOf(rs.getString(2)), instant(rs.getObject(3, LocalDateTime.class)),
                        rs.getObject(4, Long.class), rs.getObject(5, Long.class), pocket(rs.getString(6)), instant(rs.getObject(7, LocalDateTime.class))),
                gate, answered);
        Doubtful read = doubtful;
        long[] forged = !paused ? new long[2] : read != null ? new long[] { read.xaf, read.pockets } : jdbc.queryForObject("SELECT COALESCE(SUM(amount_xaf),0),COUNT(DISTINCT credit_account) FROM ledger_entry "
                + "WHERE gate_hash=? AND id IN (SELECT entry_id FROM ledger_alarm WHERE gate_hash=? AND id>? AND reason='LINE_FORGED')",
                (rs, n) -> new long[] { rs.getLong(1), rs.getLong(2) }, gate, gate, answered);
        Instant at = last.map(one -> instant(one.at)).orElse(null), later = verifiedAt;
        Long lines = last.map(Checkpoint::lines).orElse(null);
        boolean newer = later != null && (at == null || later.isAfter(at));
        return new State(paused, newer ? later : at, newer ? (Long) verified.lines : lines, alarms, forged[0], (int) forged[1],
                Math.max(lastAlarm, highestAlarm()));
    }

    /** When the server's last checkpoint was written; null when there is none. One put by hand counts for nothing. */
    Instant checkpointAt() {
        return checkpoints().stream().filter(this::genuine).map(one -> instant(one.at)).max(java.util.Comparator.naturalOrder()).orElse(null);
    }
    /** Every line written since that moment has a greater number than this one: the last days are read without the years before. */
    long before(Instant moment) {
        return checkpoints().stream().filter(this::genuine).filter(one -> !instant(one.at).isAfter(moment)).mapToLong(Checkpoint::upTo).max().orElse(0);
    }
    /** Whether some lines are old enough to be covered by a new checkpoint: ten minutes after the start. */
    synchronized boolean watching() { return !seen.isEmpty() && seen.getFirst()[0] <= clock.millis() - SETTLED.toMillis(); }

    /**
     * The super administrator has looked: the withdrawals open again. The lines without a genuine seal are either undone by
     * an opposite line ({@code undo}: an amount added by hand is worth nothing any more) or kept as they are. Nothing is
     * ever erased. {@code read} and {@code alarm}: the amount of those lines and the last alarm the person has in front of
     * them; what came since then is not decided for them. {@code afterwards} runs in the same transaction (the
     * administration's journal).
     */
    public Reopening reopen(String actor, boolean undo, long read, long alarm, Consumer<Integer> afterwards) {
        Objects.requireNonNull(actor);
        if (!paused()) return Reopening.NOTHING_WAITS;
        var found = new ArrayList<Suspicion>();
        Reopening done = own.execute(status -> {
            // Two clicks at once: both write the same number below, and the second one is cancelled whole. No lock here: the
            // server's own database account may only read this table and add to it.
            long answers = Math.max(lastAlarm, highestAlarm());
            long answered = answered();
            if (answers <= answered) return Reopening.NOTHING_WAITS;
            if (answers != alarm) return Reopening.CHANGED;
            // A new start: the history as it stands now. Only settled lines, as for any checkpoint.
            long last = lastId();
            long previous = checkpoints().stream().filter(this::genuine).mapToLong(Checkpoint::upTo).max().orElse(0);
            var chain = chain(found);
            var ends = new ArrayList<Long>(chain.stream().map(Checkpoint::upTo).toList());
            ends.add(Math.min(Math.max(settled(), previous), last));
            var scan = new Scan(ends, Integer.MAX_VALUE);
            pages(last, scan);
            var blocks = scan.finish();
            doubtful = scan.doubtful();
            // Something erased or changed that no alarm has told yet: it is told first, never taken with the rest.
            compare(chain, blocks, found);
            found.removeIf(one -> told(one, answered));
            if (!found.isEmpty() || scan.doubtful().xaf != read) return Reopening.CHANGED;
            // The corrections first, the late seals after: a line put by hand under the name of a correction never takes its place.
            if (undo) for (Entry line : scan.forged) {
                if (!Ledger.post(jdbc, gate, CORRECTION_JOURNAL + line.id, clock.instant(),
                        List.of(new Ledger.Line(line.credit, line.debit, line.amount)))) throw new IllegalStateException("LEDGER_CORRECTION");
            }
            sealLate(scan.forged);
            write("reviewed", ends.getLast(), blocks.getLast(), answers, actor);
            afterwards.accept(scan.forged.size());
            return Reopening.DONE;
        });
        if (done == Reopening.DONE) doubtful = null;
        else if (!found.isEmpty()) raise(found);
        return done;
    }

    /**
     * For the person who holds the server, before everything is sealed again ({@link #open}): what would be taken for true
     * although the server did not write it. Nothing is changed.
     */
    public Look look() { return look(false); }
    /** {@code first}: nothing has ever been sealed. */
    private Look look(boolean first) {
        var scan = new Scan(List.of(0L), 0);
        pages(lastId(), scan);
        var told = new ArrayList<String>();
        told.add("ARGENT lignes=" + scan.lines + " sans_sceau=" + scan.more + " montant_xaf=" + scan.doubtful().xaf + " comptes=" + scan.doubtful().pockets);
        told.addAll(MoneySeals.look(jdbc, gate, this, first, scan.strange::update));
        return new Look(List.copyOf(told), java.util.HexFormat.of().formatHex(scan.strange.digest(), 0, 16));
    }

    // ---- Reading, sealing ----

    private long lastId() {
        Long last = jdbc.queryForObject("SELECT COALESCE(MAX(id),0) FROM ledger_entry WHERE gate_hash=?", Long.class, gate);
        return last == null ? 0 : last;
    }

    /** Every line up to {@code end} in the order it was written, page by page: never the whole history in memory. */
    private void pages(long end, Consumer<List<Entry>> each) {
        long after = 0;
        while (true) {
            var page = jdbc.query("SELECT * FROM ledger_entry WHERE id>? AND id<=? AND gate_hash=? ORDER BY id LIMIT " + PAGE, ENTRY, after, end, gate);
            if (!page.isEmpty()) each.accept(page);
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
        return LedgerSeal.same(seal.checkpoint(one.seq, one.kind, one.upTo, one.lines, one.digest, one.alarmId, one.strangers, one.by, one.at), one.seal);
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

    /** Under the first free number after the server's own last one, whatever numbers were put by hand. */
    private int write(String kind, long upTo, Block block, long alarmId, String by) {
        LocalDateTime now = now();
        var all = checkpoints();
        var ours = all.stream().filter(this::genuine).toList();
        var used = new java.util.HashSet<>(all.stream().map(Checkpoint::seq).toList());
        int seq = Math.max(lastSeq, ours.isEmpty() ? 0 : ours.getLast().seq) + 1, strangers = all.size() - ours.size();
        while (used.contains(seq)) seq++;
        jdbc.update("INSERT INTO ledger_checkpoint (gate_hash,seq,kind,up_to_id,line_count,digest,alarm_id,strangers,created_by,created_at,seal) "
                + "VALUES (?,?,?,?,?,?,?,?,?,?,?)", gate, seq, kind, upTo, block.lines, block.digest, alarmId, strangers, by, now,
                seal.checkpoint(seq, kind, upTo, block.lines, block.digest, alarmId, strangers, by, now));
        lastSeq = seq;
        return seq;
    }

    private static void feed(MessageDigest digest, Entry line) {
        digest.update(LedgerSeal.bytes(line.id, line.journal, line.lineNo, line.debit, line.credit, line.amount, line.at));
    }

    /**
     * One pass: the seal of every line, and the digest of all the lines up to each end. Each one stands by itself: a
     * checkpoint changed by hand does not make the next ones look wrong.
     */
    private final class Scan implements Consumer<List<Entry>> {
        private final List<Long> ends;
        private final int limit;
        private final List<Block> blocks = new ArrayList<>();
        private final List<Entry> forged = new ArrayList<>();
        private final MessageDigest digest = sha256(), strange = sha256();
        private final java.util.Set<String> pockets = new java.util.HashSet<>();
        private long lines, xaf;
        private int more;

        Scan(List<Long> ends, int limit) { this.ends = ends; this.limit = limit; digest.update(new byte[LedgerSeal.BYTES]); }

        @Override public void accept(List<Entry> page) {
            var late = lateSeals(page.getFirst().id, page.getLast().id);
            for (Entry line : page) {
                count(line);
                if (genuine(line, late)) continue;
                xaf += line.amount;
                feed(strange, line);
                if (pockets.size() < MAX_POCKETS) pockets.add(line.credit);
                if (forged.size() < limit) forged.add(line); else more++;
            }
        }
        Doubtful doubtful() { return new Doubtful(xaf, pockets.size()); }
        void count(Entry line) {
            while (blocks.size() < ends.size() && line.id > ends.get(blocks.size())) close();
            if (blocks.size() < ends.size()) feed(digest, line);
            lines++;
        }
        private void close() {
            try { blocks.add(new Block(((MessageDigest) digest.clone()).digest(), lines)); }
            catch (CloneNotSupportedException impossible) { throw new IllegalStateException("SHA256"); }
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
